/// 封面缩略图的打包存储（0.2.93）。
///
/// ## 为什么换掉「一歌一文件」
///
/// 旧实现（0.2.59–0.2.92）一个缩略图一个文件，在安卓 SAF 上每读一张都是一次
/// 跨进程调用——920 首就是 920 次。实测单张 37.8KB，读盘开销远大于数据本身，
/// 这是「快速滑动来不及出图」的物理原因，调缓存策略治不了。
///
/// ## 新设计
///
/// - 所有缩略图存进**一个** `cover_pack.bin`（约 30MB / 900 首）；
/// - **启动时顺序读一次**进内存，建 `docId → 字节` 索引；
/// - 之后取任意一张都是**纯内存**操作（[peekOf]），零 IO；
/// - 文件布局见 [ThumbPackCodec]（纯逻辑，已有单测）。
///
/// 写入策略：内存里改了之后**防抖落盘**（默认 3 秒），用临时文件 + 改名保证
/// 原子性；进程被杀最多丢最近几秒的补图，不会写出半个坏文件。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/cover/thumb_pack.dart';
import '../core/log/log.dart';
import '../core/model/vfile.dart';

/// 打包版封面缩略图缓存（单例）。
class CoverPackStore {
  CoverPackStore._();

  static final CoverPackStore instance = CoverPackStore._();

  /// 单张缩略图最小字节数（小于它一律当坏图）。
  static const int _minBytes = 64;

  /// 防抖落盘间隔：连续补图时不要每张都重写 30MB 文件。
  static const Duration saveDebounce = Duration(seconds: 3);

  /// 内存索引：docId → 缩略图字节（全部缩略图常驻内存，约 30MB）。
  final Map<String, Uint8List> _blobs = <String, Uint8List>{};

  /// docId → 键（docId + size + mtime），判断新鲜度用。
  final Map<String, String> _keys = <String, String>{};

  /// docId → 键：**已确认没有封面**（2026-12-14）。
  ///
  /// 为什么不放进 `_blobs` 用空字节表示：`ThumbPackCodec.encode` 会跳过空字节
  /// 条目（现有单测明确要求「空字节的条目被跳过，不能污染索引」），
  /// 而且 `peekOf` 返回空字节与返回 null 语义混在一起会让调用方误判。
  /// 独立一张表最清楚。
  final Map<String, String> _noCover = <String, String>{};

  /// 是否已经从磁盘加载过（避免重复读 30MB）。
  bool _loaded = false;

  /// 目录拿不到时的**已失败次数**（0.2.94）。
  ///
  /// 旧版一旦失败就置 `_unavailable = true` 永久禁用——而 `Repo.init` 调
  /// `ensureLoaded()` 时机很早，`path_provider` 可能还没就绪，于是一次失败
  /// 就让**整个进程再也没有封面缓存**：重启后快滑全空白，慢滑一遍才补进内存。
  /// 现在改成「失败可重试」：只有连续失败 [maxDirFailures] 次才放弃。
  int _dirFailures = 0;

  static const int maxDirFailures = 3;

  File? _file;
  Timer? _saveTimer;
  bool _saving = false;
  bool _dirty = false;

  /// 当前内存里有多少张（界面 / 测试用）。
  int get entryCount => _blobs.length;

  /// 估算内存占用（测试用）。
  @visibleForTesting
  int get bytesUsed =>
      _blobs.values.fold<int>(0, (int s, Uint8List b) => s + b.lengthInBytes);

  /// 单测注入：缓存目录。null 表示禁用。
  @visibleForTesting
  static Future<Directory?> Function()? dirOverride;

  /// 单测之间复位。
  @visibleForTesting
  void resetForTest() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _blobs.clear();
    _keys.clear();
    _noCover.clear();
    _loaded = false;
    _dirFailures = 0;
    _file = null;
    _saving = false;
    _dirty = false;
  }

  Future<File?> _ensureFile() async {
    if (_file != null) return _file;
    if (_dirFailures >= maxDirFailures) return null;
    try {
      final Directory? base = dirOverride != null
          ? await dirOverride!()
          : await getApplicationSupportDirectory();
      if (base == null) {
        _dirFailures++;
        return null;
      }
      final Directory d =
          Directory('${base.path}${Platform.pathSeparator}cover_pack');
      if (!await d.exists()) await d.create(recursive: true);
      _file = File('${d.path}${Platform.pathSeparator}cover_pack.bin');
      _dirFailures = 0;
      Log.info('[CoverPack] 目录就绪 file=${_file!.path}');
      return _file;
    } catch (e) {
      _dirFailures++;
      Log.warn('[CoverPack] 目录获取失败($_dirFailures/$maxDirFailures) $e');
      return null;
    }
  }

  /// 加载整个打包文件进内存（幂等；**失败可重试**）。
  ///
  /// 这是新方案的关键：**一次顺序读**换掉过去 920 次小文件读。
  /// 返回加载到的条目数；文件不存在 / 损坏返回 0（不抛异常）。
  ///
  /// 0.2.94：只有「真正读成功了（或确认文件不存在）」才把 `_loaded` 置位。
  /// 旧版一进来就置 `_loaded = true`，导致启动早期拿不到目录时永久失败——
  /// 用户感受到的就是「重启后必须慢滑一遍才有封面」。
  Future<int> ensureLoaded() async {
    if (_loaded) return _blobs.length;
    final File? f = await _ensureFile();
    if (f == null) return 0; // 目录没就绪：不置 _loaded，下次还能重试
    try {
      if (!await f.exists()) {
        _loaded = true; // 确实没有缓存文件，之后 put 会逐步写入
        return 0;
      }
      final Uint8List bytes = await f.readAsBytes();
      final ThumbPack? pack = ThumbPackCodec.decode(bytes);
      if (pack == null) {
        // 格式不认识（老版本 / 损坏）：删掉重建，别让用户卡在坏缓存上。
        //
        // ## 2026-12-14 的升级代价（必须知道，不是意外）
        //
        // 这次把格式从 v1 升到 v2（加了「确认无封面」清单），所以**所有用户
        // 升级后第一次启动都会走到这里**：旧封面缓存被删，需要重新补一遍。
        //
        // 影响：有封面的曲库（几百首）第一次启动会慢一些（补图阶段回到
        // 秒级），之后永久受益（不再重读无封面的文件）。
        // 本机这个 122 首全无封面的曲库影响为 0 —— 它本来就没有封面可丢。
        //
        // 为什么接受这个代价：不加清单，那 122 首的 380ms 就要**每次启动**
        // 白付；加清单只付一次。长期看是净收益。
        try {
          await f.delete();
        } catch (_) {}
        _loaded = true;
        return 0;
      }
      for (final MapEntry<String, Uint8List> e in pack.entries.entries) {
        if (e.value.lengthInBytes < _minBytes) continue;
        _blobs[e.key] = e.value;
        _keys[e.key] = pack.keys[e.key] ?? '';
      }
      for (final MapEntry<String, String> e in pack.noCover.entries) {
        _noCover[e.key] = e.value;
      }
      _loaded = true;
      // 2026-12-14：把「无封面记录」也打出来。
      //
      // 旧版只打「加载 N 条」（有封面的），而这个曲库全是无封面记录，
      // 于是日志显示「加载 0 条」——看起来像缓存没生效，
      // 实际加载了 122 条无封面记录。日志误导排查。
      if (_noCover.isNotEmpty) {
        Log.info('[CoverPack] 另加载 ${_noCover.length} 条「确认无封面」记录');
      }
      return _blobs.length;
    } catch (_) {
      // 读失败（IO 抖动）：同样不置 _loaded，下次再试
      return 0;
    }
  }

  /// 取一张缩略图（**纯内存，零 IO**）；没有或已过期返回 null。
  ///
  /// 0.2.96：**不再因为一次失配就删除条目**（旧版自杀式逻辑：失配→删内存→
  /// 标脏→把空表写回磁盘，35MB 缓存被自己清空）。现在失配只返回 null，
  /// 条目保留；真正的清理交给下一次 `put` 覆盖。
  /// 失配原因记进诊断计数，方便真机核对。
  Uint8List? peekOf(VFile f) {
    final Uint8List? b = _blobs[f.docId];
    if (b == null) {
      _diagNoEntry++;
      return null;
    }
    if (_keys[f.docId] != ThumbPackCodec.keyOf(f)) {
      _diagStale++;
      if (_diagStale == 1) {
        // 只记第一条失配的细节，避免刷屏；用来判断是 size 还是 mtime 变了
        Log.warn('[CoverPack] 首个失配 docId=${_short(f.docId)} '
            '存=${_keys[f.docId]} 现=${ThumbPackCodec.keyOf(f)}');
      }
      return null;
    }
    return b;
  }

  int _diagNoEntry = 0;
  int _diagStale = 0;

  /// 诊断快照（界面 / 日志用）。
  String diagSummary() =>
      '包内 ${_blobs.length} 条、确认无封面 ${_noCover.length} 条；'
      '无条目 $_diagNoEntry 次，失配 $_diagStale 次';

  /// 排查用：某首歌当前的查找键、以及包里存的键（可能没有）。
  String debugKeyOf(VFile f) {
    final String now = ThumbPackCodec.keyOf(f);
    final String? stored = _keys[f.docId];
    return 'now=$now stored=${stored ?? '(无此docId)'}';
  }

  static String _short(String s) =>
      s.length <= 12 ? s : '${s.substring(0, 12)}…';

  /// 有没有这张（不看新鲜度，仅判断是否存过）。
  bool has(String docId) => _blobs.containsKey(docId);

  /// 放入一张缩略图（内存），并安排防抖落盘。
  void put(VFile f, Uint8List bytes) {
    if (bytes.lengthInBytes < _minBytes) return;
    _blobs[f.docId] = bytes;
    _keys[f.docId] = ThumbPackCodec.keyOf(f);
    // 有封面了，就把「确认无封面」的记录撤掉（否则两条记录会打架）
    _noCover.remove(f.docId);
    _markDirty();
  }

  /// 记录「已确认这个文件没有封面」（2026-12-14）。
  ///
  /// ## 它省下什么
  ///
  /// 实测（122 首全无封面的曲库）：每次启动都要重读全部 122 首的 512KB 头，
  /// **稳定 370~430ms**，而每次结论都是「没有封面」。23 次启动样本无一例外。
  ///
  /// 记下之后，下次启动直接跳过这些文件，这 380ms 就不再付了。
  ///
  /// ## 为什么键要带 size + mtime
  ///
  /// 用户给歌加了封面 / 换了文件 → 键变了 → 记录失效 → 下次会重新读。
  /// 不需要维护任何失效逻辑，文件一变就自动重试。
  void putNoCover(VFile f) {
    // 已经有封面的不要标「无封面」，否则会互相打架
    if (_blobs.containsKey(f.docId)) return;
    final String key = ThumbPackCodec.keyOf(f);
    if (_noCover[f.docId] == key) return; // 已经记过同一个键，不必标脏
    _noCover[f.docId] = key;
    _markDirty();
  }

  /// 是否「已确认没有封面且文件没变」→ 调用方可跳过重读。
  ///
  /// 返回 true 只代表**上次确认过**，不保证永远没有 —— 文件一变（键变）就返回 false。
  bool isKnownNoCover(VFile f) {
    final String? stored = _noCover[f.docId];
    return stored != null && stored == ThumbPackCodec.keyOf(f);
  }

  /// 已记录「确认无封面」的条数（诊断用）。
  int get noCoverCount => _noCover.length;

  /// 删掉一张（换封面时用）。
  void remove(VFile f) {
    final bool hadBlob = _blobs.remove(f.docId) != null;
    final bool hadNoCover = _noCover.remove(f.docId) != null;
    if (hadBlob || hadNoCover) {
      _keys.remove(f.docId);
      _markDirty();
    }
  }

  /// 只保留「属于这些曲库根目录」的条目，其余全部丢掉。
  ///
  /// ## 为什么需要（2026-12-10 实测的问题）
  ///
  /// 这个打包文件**从来不会自动瘦身**：`put` 只增不减，`remove` 只在「换封面」
  /// 时按单个 docId 调用。于是换过曲库之后，旧曲库的缩略图永久留在包里。
  ///
  /// 实测：包内 597 条全是**旧曲库** `<旧曲库根>/...` 下的路径，而当前曲库
  /// 是另一个根下的 87 首——**命中率 0%**（按文件名比也是 0/87）。
  /// 后果有两个，都很直观：
  /// 1. **启动慢**：每次启动都要把 25.9 MB 的包整个读进内存建索引，
  ///    而这 25.9 MB 里一条都用不上；
  /// 2. **每次启动都把封面重读一遍**：一条都不命中 → 87 首全部走
  ///    `no-cover-after-full`（每首读 512KB 头）→ 白费 IO。
  ///
  /// ## 为什么按「根目录前缀」而不是「本次扫到的文件列表」
  ///
  /// 最初写成收一个 `Set<String> liveDocIds`（本次扫到的文件），读码时发现
  /// 两个会**误删有效缓存**的场景：
  ///
  /// 1. **多目录**：用户登记了 A / B 两个曲库，这次 B 暂时读不到（移动硬盘
  ///    没插、SAF 授权抖动），扫描结果里只有 A 的文件 → 按文件集合剪枝会把
  ///    **B 下全部封面缓存删光**，下次插上硬盘等于从头补一遍；
  /// 2. **扫描未完成**：`files` 还是上一次的残缺状态时调用，同样会误删。
  ///
  /// 按根目录前缀判断就没这个问题：只要 B 还登记在 [rootDocIds] 里，
  /// B 下面所有条目都保留。代价是「用户在 B 里删掉的歌」其缩略图会留着，
  /// 但那是旧行为（本来就不删），不影响正确性。
  ///
  /// 比较前做与 `Repo._normPath` 相同的归一（`\`→`/` + 小写）：
  /// 桌面端根目录记的是 `/`、文档 docId 可能是 `\`，Windows 还大小写不敏感。
  ///
  /// 返回清掉的条数；为 0 时**不标脏**，避免无谓地重写整个包。
  int pruneToRoots(List<String> rootDocIds) {
    if (_blobs.isEmpty || rootDocIds.isEmpty) return 0;
    final List<String> prefixes = <String>[];
    for (final String raw in rootDocIds) {
      final String root = _normRoot(raw);
      if (root.isEmpty) continue;
      prefixes.add(root.endsWith('/') ? root : '$root/');
    }
    if (prefixes.isEmpty) return 0;

    final List<String> dead = <String>[
      for (final String id in _blobs.keys)
        if (!_underAnyRoot(id, prefixes)) id,
    ];
    final List<String> deadNoCover = <String>[
      for (final String id in _noCover.keys)
        if (!_underAnyRoot(id, prefixes)) id,
    ];
    if (dead.isEmpty && deadNoCover.isEmpty) return 0;
    for (final String id in dead) {
      _blobs.remove(id);
      _keys.remove(id);
    }
    for (final String id in deadNoCover) {
      _noCover.remove(id);
    }
    Log.info('[CoverPack] 清理不在曲库里的缩略图 ${dead.length} 条、'
        '无封面记录 ${deadNoCover.length} 条，'
        '剩余 ${_blobs.length} 条 / ${_noCover.length} 条');
    _markDirty();
    return dead.length + deadNoCover.length;
  }

  /// 路径归一：统一分隔符并小写（Windows 路径大小写不敏感）。
  static String _normRoot(String p) =>
      p.replaceAll('\\', '/').toLowerCase();

  /// [docId] 是否落在任一 [`root/` 前缀] 之下。
  ///
  /// 用「前缀必须带上分隔符」的写法，避免 `<根>/MP3` 误匹配 `<根>/MP3OLD`
  /// 这类只差后缀的兄弟目录。
  static bool _underAnyRoot(String docId, List<String> prefixes) {
    final String id = _normRoot(docId);
    for (final String p in prefixes) {
      if (id.startsWith(p)) return true;
    }
    return false;
  }

  /// 清空全部（设置里的「清理缓存」）。
  Future<void> clear() async {
    _blobs.clear();
    _keys.clear();
    _noCover.clear();
    _markDirty();
    await flush();
  }

  void _markDirty() {
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(saveDebounce, () {
      unawaited(flush());
    });
  }

  /// 立刻把内存内容写盘（原子：临时文件 → 改名）。
  ///
  /// 供「补图完成后」「退出前」显式调用；平时由防抖计时器触发。
  ///
  /// 0.2.94：写完再检查一次 `_dirty`——flush 期间如果又有 `put`，那批改动
  /// 不能等到下一次防抖（用户可能随时杀进程）。改成循环直到不再脏。
  Future<void> flush() async {
    if (_saving) return;
    _saving = true;
    try {
      while (_dirty) {
        final File? f = await _ensureFile();
        if (f == null) return; // 目录不可用：保留 _dirty，下次再试
        _dirty = false;
        File? tmp;
        try {
          final Uint8List packed =
              ThumbPackCodec.encode(keys: _keys, blobs: _blobs, noCover: _noCover);
          tmp = File('${f.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
          await tmp.writeAsBytes(packed, flush: true);
          await tmp.rename(f.path);
        } catch (_) {
          _dirty = true; // 下次再试
          try {
            await tmp?.delete();
          } catch (_) {}
          return;
        }
      }
    } finally {
      _saving = false;
    }
  }

  /// 打包文件当前大小（排查用；未落盘返回 -1）。
  Future<int> packFileSize() async {
    final File? f = await _ensureFile();
    if (f == null) return -1;
    try {
      return await f.exists() ? await f.length() : 0;
    } catch (_) {
      return -1;
    }
  }
}

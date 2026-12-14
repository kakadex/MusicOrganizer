/// 指纹的**持久缓存**（2026-12-14）。
///
/// ## 它解决什么问题
///
/// 深度核验要解码音频、算 Chromaprint 指纹。实测单首完整链路
/// （复制 + 解码 60 秒 + 解析 + 指纹）约 **89ms**（串行、本机 16 线程）。
///
/// 而「查重」这个动作有个特点：**同一批文件会被反复核验**。
/// 用户点一次「深度核验」、改个标签、再点一次；或者关掉重开再查一次 ——
/// 每次都要把同样的 10 首重新解码一遍，算出的指纹**一字不差**。
///
/// 这个缓存就是把这部分重复劳动省掉：**同一文件第二次核验直接读缓存**，
/// 体感从「等一下」变成「瞬间」。
///
/// ## 为什么缓存指纹而不是 PCM
///
/// PCM 是 11025Hz 单声道 16bit ≈ 21.5KB/秒，60 秒就是 **1.3MB/首**，
/// 500 首 650MB —— 安卓上必 OOM。
/// 指纹只有约 1.9KB/首（60 秒 463 帧 × 4 字节），500 首约 950KB，差 700 倍。
///
/// ## 为什么落盘而不是只放内存
///
/// 只放内存的话，**关掉 App 就没了** —— 用户下次打开又要等一遍，
/// 而「下次打开」恰恰是最常见的重复场景。
///
/// ## 与 `CoverPackStore` 的关系
///
/// 照它的范式做：单例、可注入目录（单测不碰 `path_provider`）、
/// 失败可重试、临时文件 + 改名保证原子性。**不是复制粘贴**，
/// 而是同一套「本地打包存储」的成熟做法，避免两处实现风格分叉。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/audio/fingerprint_cache_codec.dart';
import '../core/log/log.dart';

/// 指纹持久缓存（单例）。
class FingerprintCache {
  FingerprintCache._();

  static final FingerprintCache instance = FingerprintCache._();

  /// 最多保留多少条。
  ///
  /// 为什么是 2000：一条约 1.9KB（60 秒），2000 条约 **3.8MB**，
  /// 对安卓完全无压力；而 549 首的曲库有 2000 条余量，
  /// 足够覆盖「曲库改动过几轮」的历史。
  static const int maxEntries = 2000;

  /// 防抖落盘间隔：连续算指纹时不要每条都重写文件。
  static const Duration saveDebounce = Duration(seconds: 3);

  /// 内存索引：缓存键 → 指纹。
  final Map<String, List<int>> _entries = <String, List<int>>{};

  /// 缓存键 → 写入时间（LRU 淘汰用）。
  final Map<String, int> _times = <String, int>{};

  bool _loaded = false;
  int _dirFailures = 0;
  static const int maxDirFailures = 3;

  File? _file;
  Timer? _saveTimer;
  bool _dirty = false;

  /// 本轮命中缓存的次数（诊断用，不含日志内容）。
  int _hits = 0;

  /// 本轮未命中的次数。
  int _misses = 0;

  /// 单测注入：缓存目录。null 表示用 `getApplicationSupportDirectory`。
  @visibleForTesting
  static Future<Directory?> Function()? dirOverride;

  /// 当前缓存条数（界面 / 测试用）。
  int get entryCount => _entries.length;

  /// 命中次数（诊断用）。
  int get hits => _hits;

  /// 未命中次数（诊断用）。
  int get misses => _misses;

  /// 估算内存占用。
  @visibleForTesting
  int get bytesUsed =>
      _entries.values.fold<int>(0, (int s, List<int> fp) => s + fp.length * 4);

  /// 单测之间复位。
  @visibleForTesting
  void resetForTest() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _entries.clear();
    _times.clear();
    _loaded = false;
    _dirFailures = 0;
    _file = null;
    _dirty = false;
    _hits = 0;
    _misses = 0;
    // 这两个也必须复位：漏了会让测试之间互相影响
    // （_saving 卡在 true 会让后续所有 saveNow 直接 return，测试莫名其妙失败）
    _version = 0;
    _saving = false;
  }

  /// 重置命中统计（每轮核验开始时调一次）。
  void resetStats() {
    _hits = 0;
    _misses = 0;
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
          Directory('${base.path}${Platform.pathSeparator}fp_cache');
      if (!await d.exists()) await d.create(recursive: true);
      _file = File('${d.path}${Platform.pathSeparator}fp_cache.bin');
      _dirFailures = 0;
      return _file;
    } catch (e) {
      _dirFailures++;
      // 只记类型与次数，不记路径（符合 Log.sanitize 口径）
      Log.warn('[FpCache] 目录获取失败($_dirFailures/$maxDirFailures) '
          '${e.runtimeType}');
      return null;
    }
  }

  /// 从磁盘加载（幂等；失败可重试）。
  ///
  /// 返回加载到的条数；文件不存在 / 损坏返回 0（不抛异常）。
  Future<int> ensureLoaded() async {
    if (_loaded) return _entries.length;
    final File? f = await _ensureFile();
    if (f == null) return 0; // 目录没就绪：不置 _loaded，下次还能重试
    try {
      if (!await f.exists()) {
        _loaded = true;
        return 0;
      }
      final Uint8List bytes = await f.readAsBytes();
      final List<FingerprintCacheEntry> list =
          FingerprintCacheCodec.decode(bytes);
      for (final FingerprintCacheEntry e in list) {
        _entries[e.key] = e.fingerprint;
        _times[e.key] = e.createdAt;
      }
      _loaded = true;
      // 只记条数，不记任何键（键里含 docId，属于路径信息）
      Log.info('[FpCache] 已加载 ${list.length} 条');
      return list.length;
    } catch (e) {
      // 读坏了就当空缓存：下次会重算并覆盖写，不该让它一直坏下去
      Log.warn('[FpCache] 读取失败，按空缓存处理 ${e.runtimeType}');
      _entries.clear();
      _times.clear();
      _loaded = true;
      return 0;
    }
  }

  /// 查缓存。未命中返回 null，并计入 [misses]。
  List<int>? get(String key) {
    final List<int>? v = _entries[key];
    if (v == null || v.isEmpty) {
      _misses++;
      return null;
    }
    _hits++;
    return v;
  }

  /// 写入一条（内存），并按需触发防抖落盘。
  void put(String key, List<int> fingerprint) {
    if (fingerprint.isEmpty) return;
    _entries[key] = List<int>.of(fingerprint);
    _times[key] = DateTime.now().millisecondsSinceEpoch;
    _version++;
    _dirty = true;
    _evictIfNeeded();
    _scheduleSave();
  }

  /// 超过 [maxEntries] 时按写入时间淘汰最旧的。
  void _evictIfNeeded() {
    if (_entries.length <= maxEntries) return;
    // 用 _times 的键排序，但排序时不能对 _times[k] 做非空断言：
    // 正常情况下两者同步增删，可万一将来有人只改了一边（比如加个
    // removeEntry 方法忘了清 _times），非空断言会抛异常让整次核验崩掉。
    // 淘汰是「性能优化」而不是「正确性必需」，绝不能因为它崩。
    final List<String> keys = _times.keys
        .where((String k) => _times[k] != null)
        .toList()
      ..sort((String a, String b) =>
          (_times[a] ?? 0).compareTo(_times[b] ?? 0));
    final int drop = _entries.length - maxEntries;
    for (int i = 0; i < drop && i < keys.length; i++) {
      _entries.remove(keys[i]);
      _times.remove(keys[i]);
    }
  }

  /// 落盘版本号：每次 `put` / `clear` 都 +1。
  ///
  /// ## 为什么保留它（以及它的真实作用范围）
  ///
  /// 最初我以为这里有个「落盘期间写入会丢数据」的竞态，于是加了版本号。
  /// 但**实测构造不出来**：`saveNow` 里 `encode` 是同步执行的，
  /// 调用方在 `await saveNow()` 之前做的 `put()` 早已同步完成，
  /// 必然被算进那份快照。单线程 Dart 里不存在「encode 之后、
  /// rename 之前插入 put」的路径，除非有人从两个不同 isolate 同时写 ——
  /// 本类没有这种用法。
  ///
  /// 所以它现在**不是修 bug**，而是一道廉价的防御：万一将来 `saveNow`
  /// 被改成先 await 再取快照（比如加了 await 的编码步骤），
  /// 这个检查能让「写了没存」变成「下次再存」而不是静默丢数据。
  ///
  /// **不要**把它当成「已修复某个竞态」写进文档 —— 那个竞态没有被证实存在。
  int _version = 0;

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(saveDebounce, () {
      unawaited(saveNow());
    });
  }

  /// 是否正在落盘（防止两个 saveNow 并发跑）。
  ///
  /// 并发落盘的后果：两个任务都写各自的 `.tmp` 再先后改名，
  /// 后改的那个赢 —— 数据不一定坏，但会白做一次 IO，
  /// 而且中途 `delete` 目标文件时另一个可能正在 rename，容易抛异常。
  bool _saving = false;

  /// 立刻落盘（App 退出前 / 单测里直接调）。
  ///
  /// 用「临时文件 + 改名」保证原子性：进程被杀时最多丢最近几秒，
  /// 不会写出半个坏文件（半个文件会被 decode 当成截断数据，只丢尾部）。
  Future<void> saveNow() async {
    if (!_dirty) return;
    if (_saving) return; // 已有一次在跑，它会覆盖本次的数据（版本号机制保证不丢）
    _saving = true;
    try {
      final File? f = await _ensureFile();
      if (f == null) return;
      final int savingVersion = _version;
      final List<FingerprintCacheEntry> list = <FingerprintCacheEntry>[];
      for (final MapEntry<String, List<int>> e in _entries.entries) {
        list.add(FingerprintCacheEntry(
          key: e.key,
          fingerprint: e.value,
          createdAt: _times[e.key] ?? 0,
        ));
      }
      final Uint8List bytes = FingerprintCacheCodec.encode(list);
      final File tmp = File('${f.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      // 改名是原子的（同分区内），Windows 上目标存在时 rename 会失败，
      // 所以先删再改名。删与改名之间崩溃 = 缓存丢失，下次重算即可，
      // 不会损坏数据。
      if (await f.exists()) {
        await f.delete();
      }
      await tmp.rename(f.path);
      // 只有「写盘期间版本没变」才清 dirty（见 _version 的说明：
      // 这是一道防御，不是已证实的竞态修复）
      if (_version == savingVersion) {
        _dirty = false;
      }
    } catch (e) {
      Log.warn('[FpCache] 落盘失败 ${e.runtimeType}');
    } finally {
      _saving = false;
    }
  }

  /// 清空缓存（设置页「清除全部缓存记忆」用）。
  Future<void> clear() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    _entries.clear();
    _times.clear();
    _version++;
    _dirty = true;
    await saveNow();
  }
}

/// 深度核验的**指纹获取器**（2026-12-14）。
///
/// ## 它解决什么问题
///
/// 原先把「取指纹」的逻辑写在 `organize_page.dart` 的按钮回调里，
/// 是一个闭包。后果有两个：
/// 1. **没法单测** —— 逻辑长在 widget 里，只能起整个界面才能验证；
/// 2. **缓存是临时的** —— 用的是「这次点击期间」的局部 Map，
///    点第二次、或者关掉重开，同样的文件又要重新解码一遍。
///
/// 现在抽成这个类，职责单一：**给一个文件，尽快给出它的指纹**。
/// 它内部有三级缓存：
///
/// | 级别 | 范围 | 省下什么 |
/// |---|---|---|
/// | 本轮内存 | 一次核验期间 | 同文件被 C(n,2) 反复请求时只解一次 |
/// | 跨会话内存 | 整个 App 生命周期 | 第二次点「深度核验」不重复解码 |
/// | 磁盘 | 关掉 App 之后 | 下次打开仍然命中 |
///
/// ## 提速实测（2026-12-14，本机 10 核 16 线程）
///
/// 单首完整链路（复制 + 解码 60 秒 + 解析 + 指纹）串行约 **89ms**。
/// 磁盘缓存命中时**约 0ms**（纯内存查表）—— 这是「第二次点几乎瞬间」的来源。
///
/// 并发与 isolate 的收益已实测（端到端 8 首 6.76 倍），但**本类先只做
/// 缓存与串行**，因为并发需要先解决 `clearSessions()` 的线程安全问题
/// （详见 `AudioFingerprint.decodeToPcm` 的 `clearSession` 参数说明）。
/// 那个改动会同时影响 OOM 行为，必须单独验证，不塞进这一轮。
library;

import 'dart:io';

import '../core/audio/fingerprint.dart';
import '../core/audio/fingerprint_cache_codec.dart';
import '../core/log/log.dart';
import '../core/model/vfile.dart';
import 'fingerprint_cache.dart';

/// 取一个文件的声学指纹（带三级缓存）。
class FingerprintProvider {
  FingerprintProvider({
    required this.copyToLocal,
    FingerprintCache? cache,
    this.decodeSeconds = AudioFingerprint.decodeSeconds,
    Future<List<int>?> Function(String localPath, String wavPath, int seconds)?
        decodeFingerprint,
  })  : cache = cache ?? FingerprintCache.instance,
        _decodeFingerprint = decodeFingerprint ?? _defaultDecode;

  /// 把文件复制到本地临时路径（桌面端是 `File.copy`，安卓是 SAF 读）。
  ///
  /// 用回调注入而不是直接依赖 `FileStore`：本类不需要知道 SAF 与 dart:io
  /// 的差别，也就能在普通单测里跑（传一个假的复制函数即可）。
  final Future<void> Function(VFile f, File target) copyToLocal;

  /// 指纹缓存（内存 + 磁盘）。
  final FingerprintCache cache;

  /// 解码多少秒（见 `AudioFingerprint.decodeSeconds`）。
  final int decodeSeconds;

  /// 「本地文件 → 指纹」的实际实现。
  ///
  /// ## 为什么要能注入（2026-12-14）
  ///
  /// 真实实现要调 FFmpegKit 的原生库。而 `flutter test` 是纯 Dart VM，
  /// 没有 Flutter binding，FFmpegKit 初始化时会抛 `FlutterError`
  /// （"Binding has not yet been initialized"）—— 这个异常由测试框架的 zone
  /// 抛出，**Dart 侧的 try/catch 接不住**，整个测试文件直接判失败。
  ///
  /// 所以单测注入一个假实现，只验证**缓存行为**；真实解码留给集成测试。
  /// 这不是为了「让测试变绿」，而是把「缓存逻辑」与「原生解码」这两件
  /// 完全独立的事分开验证 —— 混在一起时，一个原生环境问题会掩盖缓存 bug。
  final Future<List<int>?> Function(
      String localPath, String wavPath, int seconds) _decodeFingerprint;

  /// 生产用的默认实现：解码 → 解析 PCM → 算指纹 → 丢 PCM。
  static Future<List<int>?> _defaultDecode(
      String localPath, String wavPath, int seconds) async {
    final DecodedAudio? pcm = await AudioFingerprint.decodeToPcm(
      localPath,
      wavPath,
      seconds: seconds,
    );
    // 算完指纹就丢 PCM：它有 1.3MB/首（60 秒），
    // 留在内存里几十首就会 OOM
    return pcm == null ? null : AudioFingerprint.fingerprintOf(pcm);
  }

  /// 本轮的内存缓存：缓存键 → 指纹。
  ///
  /// 为什么还要这一层：磁盘缓存 `get()` 是同步的，但**同一个文件在一次
  /// 核验里会被请求多次**（C(n,2) 次比对，每组 n 个文件各出现 n-1 次）。
  /// 有了这层，重复请求直接命中，连 `_times` 都不用查。
  final Map<String, List<int>?> _session = <String, List<int>?>{};

  /// 本轮命中磁盘/内存缓存的次数（诊断用）。
  int get sessionHits => _sessionHits;
  int _sessionHits = 0;

  /// 本轮真正解码的次数。
  int get decoded => _decoded;
  int _decoded = 0;

  /// 开始新一轮核验：清空本轮缓存与统计，并加载磁盘缓存。
  Future<void> beginSession() async {
    _session.clear();
    _sessionHits = 0;
    _decoded = 0;
    // 「加载过没有」这件事**由 [FingerprintCache] 自己管**（它内部有
    // `_loaded` 标记，且目录未就绪时不置位、下次可重试 ——
    // 那正是 `CoverPackStore` 踩过并已修好的坑）。
    //
    // 这里不要再加一层 `_loaded`：第一版加过，判据是「读到 0 条就不置位」，
    // 结果**真的没有缓存时每轮都重读一次文件**，纯浪费。
    // 两处状态各管一半只会互相打架。
    await cache.ensureLoaded();
    cache.resetStats();
  }

  /// 结束本轮：把新算出的指纹落盘。
  Future<void> endSession() async {
    await cache.saveNow();
  }

  /// 取指纹。失败返回 null（**不抛异常**，兜底不该让查重崩）。
  ///
  /// ## 缓存键为什么要带 size 与 lastModified
  ///
  /// 见 [FingerprintCacheKey.of] 的说明：内容哈希太贵，文件元数据零成本。
  /// 大小或修改时间变了就换键，**旧条目留在缓存里等淘汰**（不做主动清理，
  /// 因为淘汰本来就会处理，主动删反而增加一次 IO）。
  Future<List<int>?> fingerprintOf(VFile v) async {
    final String key = FingerprintCacheKey.of(
      v.docId,
      v.size,
      v.lastModified,
      decodeSeconds: decodeSeconds,
    );

    // ① 本轮缓存
    if (_session.containsKey(key)) {
      _sessionHits++;
      return _session[key];
    }

    // ② 磁盘/跨会话缓存
    final List<int>? cached = cache.get(key);
    if (cached != null) {
      _sessionHits++;
      _session[key] = cached;
      return cached;
    }

    // ③ 真的解码
    _decoded++;
    final Directory tmp =
        await Directory.systemTemp.createTemp('mo_fp_');
    List<int>? out;
    try {
      final File local = File('${tmp.path}/in.bin');
      await copyToLocal(v, local);
      out = await _decodeFingerprint(
          local.path, '${tmp.path}/out.wav', decodeSeconds);
    } catch (e) {
      // 只记异常类型，不记文件名与路径（符合 Log.sanitize 口径）
      Log.warn('[FingerprintProvider] 取指纹失败：${e.runtimeType}');
      out = null;
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }

    _session[key] = out;
    // 只缓存成功结果：失败的可能是临时读不到（U 盘拔了、权限没给），
    // 把它也缓存起来会让用户「重试一次还是不行」，而实际上重试是有效的。
    if (out != null) {
      cache.put(key, out);
    }
    return out;
  }

  /// 比对两个文件的指纹相似度。失败返回 null。
  Future<double?> similarity(VFile a, VFile b) async {
    final List<int>? fa = await fingerprintOf(a);
    final List<int>? fb = await fingerprintOf(b);
    final FingerprintMatch m =
        AudioFingerprint.compareFingerprints(fa, fb);
    return m.ok ? m.similarity : null;
  }
}

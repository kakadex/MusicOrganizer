/// 应用内更新：下载 APK（支持断点续传）+ SHA-256 校验 + 拉起安装（0.2.70）。
///
/// 纯 Dart，不依赖 flutter——方便单测。平台动作（下载目录、装包）通过
/// 注入的函数完成，测试里可以换成假的。
///
/// ## 为什么不用现成的 `Http.getBytes`
///
/// 那个是「整包读进内存」，19MB 的 APK 会占 19MB 峰值内存；而且它不管 302
/// 与 Range，做不到断点续传。
///
/// ## 两个来自加班记的实测结论（直接沿用，别重新踩）
///
/// 1. **不能依赖 HttpClient 自动跟 302**：跨主机跳转时 Dart 的 `HttpClient`
///    会不会保留自定义 Range 头不可靠（Dart 的实现与 JVM 不同，但同样
///    不属于我们可控范围）。这里**手动跟跳转**，每一跳都重新设 Range，
///    行为可预测。
/// 2. **有的源根本不支持续传**：Gitee 的 CDN 实测忽略 Range，照样回
///    200 + 完整长度。此时若把「已有字节数」当进度显示，用户会看到进度条
///    反复横跳。所以一旦发现「发了 Range 却回 200」，就记下该源不支持续传，
///    下次重试清空文件、进度归零重走——显示上永远是单调的 0→100。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../net/proxy_settings.dart';
import 'sha256.dart';

/// 下载进度。
class ApkProgress {
  const ApkProgress(this.received, this.total);

  /// 已下载字节数。
  final int received;

  /// 总字节数；0 表示服务器没给（界面显示「下载中…」）。
  final int total;

  /// 0..100；总量未知返回 -1。
  int get percent => total <= 0 ? -1 : (received * 100 ~/ total).clamp(0, 100);
}

/// 下载结果。
class ApkDownloadResult {
  const ApkDownloadResult({
    required this.ok,
    this.path = '',
    this.error = '',
    this.cancelled = false,
  });

  final bool ok;

  /// 下载好的 APK 绝对路径（ok 时有效）。
  final String path;

  /// 失败原因（用户可读的中文）。
  final String error;

  /// 用户主动取消。
  final bool cancelled;
}

/// 用真实 HttpClient 打开连接（应用内更新用）。
///
/// **一个下载任务共用一个 client**：之前每跳重定向都 new 一个 HttpClient，
/// 而 HttpClientResponse 从不关闭，重试累积下来的连接不会释放
/// （审查遗留项：成功路径 HttpClient 未 close）。现在由调用方持有 client，
/// 任务结束时统一 close(force: true)。
Future<HttpClientResponse> openHttpConnection(
    Uri url,
    Map<String, String> headers, {
    HttpClient? client,
  }) async {
  final HttpClient c = client ?? _newClient();
  try {
    final HttpClientRequest req = await c.getUrl(url);
    req.followRedirects = false; // 自己跟，保证每一跳都带 Range
    headers.forEach(req.headers.set);
    return await req.close();
  } catch (_) {
    // 自己建的 client 出错就地关掉；调用方传进来的由调用方负责
    if (client == null) c.close(force: true);
    rethrow;
  }
}

/// 建一个用于更新的 HttpClient（超时与代理口径统一）。
HttpClient newUpdateClient() => _newClient();

HttpClient _newClient() {
  return HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..idleTimeout = const Duration(seconds: 30)
    // 与「检查更新」走同一个代理配置：否则配了代理的用户
    // 检查更新通、下载不通（2026-11-27 审查 T-06）。
    ..findProxy = NetworkProxy.findProxy;
}

/// 把一个用不上的响应体读空并释放连接。
///
/// 跳转响应（3xx）与错误响应都没有正文价值，但不消费就会占着连接。
/// 读空后 Dart 才会归还 socket 给连接池。
Future<void> _drainResponse(HttpClientResponse resp) async {
  try {
    await resp.drain<void>();
  } catch (_) {
    // 对端提前断开等情况：连接已经废了，吞掉即可
  }
}

/// APK 下载器。
class ApkDownloader {
  ApkDownloader({
    required this.openConnection,
    required this.now,
  });

  /// 打开一个 HTTP 连接的注入点（测试替换用）。
  ///
  /// `client` 用于让整次下载的所有跳转复用同一个 HttpClient；
  /// 不传则每次新建（仅测试替身会这样用）。
  final Future<HttpClientResponse> Function(
    Uri url,
    Map<String, String> headers, {
    HttpClient? client,
  }) openConnection;

  /// 时钟注入（退避计算用，测试可跳过真实等待）。
  final Future<void> Function(Duration) now;

  static const int _bufferSize = 64 * 1024;

  /// 进度节流：累计这么多字节才回调一次，避免高频重建界面。
  static const int _progressStep = 128 * 1024;

  /// 单个地址最多重试几次。
  static const int maxRetries = 8;

  /// 手动跟跳转的次数上限（Gitee 要经两次 302）。
  static const int _maxRedirects = 5;

  /// 下载 [url] 到 [target]。
  ///
  /// [expectedSha256] 非空时会校验；不符直接删文件并返回失败——
  /// 「下载回来的东西不是官方那一份」绝不能拿去安装。
  ///
  /// [cancel] 返回 true 时尽快退出，已下部分保留（下次可续传）。
  Future<ApkDownloadResult> download({
    required String url,
    required File target,
    String expectedSha256 = '',
    int expectedSize = 0,
    void Function(ApkProgress)? onProgress,
    bool Function()? cancel,
  }) async {
    if (url.isEmpty) {
      return const ApkDownloadResult(ok: false, error: '没有可用的下载地址');
    }
    await target.parent.create(recursive: true);

    // 已存在的文件分两种情况（0.2.70）：
    //   - 大小正好等于期望 → 可能是上次已下完：校验通过就直接用；
    //     校验不过说明是坏包，删掉重下。
    //   - 大小不等 → 这是上次中断留下的半包，**保留它用于续传**，
    //     绝不能删（删了就等于每次都从头下，断点续传形同虚设）。
    if (await target.exists() && expectedSize > 0) {
      final int len = await target.length();
      if (len == expectedSize) {
        if (await _verify(target, expectedSha256)) {
          return ApkDownloadResult(ok: true, path: target.path);
        }
        // 大小对但哈希不对：坏包，删掉重下
        await _deleteQuietly(target);
      } else if (len > expectedSize) {
        // 比目标还大：一定是坏的（比如把旧版本残留当成了半包），删掉
        await _deleteQuietly(target);
      }
      // len < expectedSize 什么都不做：留给断点续传
    }

    String lastError = '下载失败，请检查网络后重试';
    bool noResume = false;
    for (int attempt = 0; attempt < maxRetries; attempt++) {
      if (cancel?.call() ?? false) {
        return const ApkDownloadResult(ok: false, cancelled: true);
      }
      try {
        final _AttemptResult r = await _downloadOnce(
          url: url,
          target: target,
          expectedSize: expectedSize,
          noResume: noResume,
          onProgress: onProgress,
          cancel: cancel,
        );
        if (r.cancelled) {
          return const ApkDownloadResult(ok: false, cancelled: true);
        }
        if (r.noResumeDetected) {
          // 该源不支持续传：清掉半包，下一轮从 0 开始
          noResume = true;
          await _deleteQuietly(target);
        }
        if (r.complete) {
          if (!await _verify(target, expectedSha256)) {
            await _deleteQuietly(target);
            return const ApkDownloadResult(
              ok: false,
              error: '下载的安装包校验不通过，已删除。请到发布页手动下载',
            );
          }
          return ApkDownloadResult(ok: true, path: target.path);
        }
        lastError = r.error.isEmpty ? lastError : r.error;
      } catch (e) {
        lastError = '下载中断：$e';
      }
      if (attempt < maxRetries - 1) {
        // 退避：1s、2s、3s…（切后台时这段等待会被系统挂起，回来继续）
        await now(Duration(seconds: attempt + 1));
      }
    }
    return ApkDownloadResult(ok: false, error: lastError);
  }

  /// 校验文件：大小对（调用方已查）+ 哈希对（清单给了才算）。
  Future<bool> _verify(File f, String expectedSha256) async {
    final String want = expectedSha256.trim().toLowerCase();
    if (want.isEmpty) return true; // 清单没给哈希，跳过
    try {
      final Uint8List bytes = await f.readAsBytes();
      return sha256Hex(bytes) == want;
    } catch (_) {
      return false;
    }
  }

  Future<void> _deleteQuietly(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {
      // 删不掉不影响下次覆盖写
    }
  }

  /// 单个地址的一次尝试。
  Future<_AttemptResult> _downloadOnce({
    required String url,
    required File target,
    required int expectedSize,
    required bool noResume,
    void Function(ApkProgress)? onProgress,
    bool Function()? cancel,
  }) async {
    final bool exists = await target.exists();
    int existing = (!noResume && exists) ? await target.length() : 0;
    // 重置进度基准：不支持续传时必须从 0 开始显示，否则进度条会往回跳
    if (noResume) existing = 0;

    final Map<String, String> headers = <String, String>{
      'User-Agent': 'MusicOrganizer-Update',
      'Accept': 'application/octet-stream',
      if (existing > 0) 'Range': 'bytes=$existing-',
    };

    final Uri uri = Uri.parse(url);
    // 本次尝试共用一个 client。所有退出路径（正常、异常、取消、跳转失败）
    // 都靠最外层 try/finally 关掉，避免「成功路径 HttpClient 未 close」累积连接。
    final HttpClient client = newUpdateClient();
    try {
    HttpClientResponse resp;
    try {
      resp = await openConnection(uri, headers);
    } catch (_) {
      rethrow;
    }

    // 手动跟 302/301/303/307/308，每一跳都重新带上 Range
    int redirects = 0;
    while (resp.isRedirect) {
      final String? loc = resp.headers.value(HttpHeaders.locationHeader);
      // 跳转响应也要吃掉并释放，否则每跳漏一个连接
      await _drainResponse(resp);
      if (loc == null || loc.isEmpty) {
        return const _AttemptResult(complete: false, error: '跳转地址缺失');
      }
      redirects++;
      if (redirects > _maxRedirects) {
        return const _AttemptResult(complete: false, error: '跳转次数过多');
      }
      final Uri next = uri.resolve(loc);
      // 跨主机防护：更新链路允许跳转（Gitee/GitHub 的 releases 会跳到 CDN），
      // 但只允许在「可信下载域」之间跳。不设这条时，用户把更新源改成任意地址后，
      // 对方可以 302 把下载引到任意主机（审查遗留项）。
      if (!isTrustedDownloadHost(next)) {
        return _AttemptResult(
          complete: false,
          error: '更新源跳转到了不受信任的主机：${next.host}',
        );
      }
      resp = await openConnection(next, headers, client: client);
    }

    bool noResumeDetected = false;
    int startOffset;
    int total;
    if (resp.statusCode == HttpStatus.partialContent) {
      // 206：服务器接受续传
      startOffset = existing;
      total = existing + (resp.contentLength > 0 ? resp.contentLength : 0);
    } else if (resp.statusCode == HttpStatus.ok) {
      // 200：整包返回。若我们发过 Range，说明这个源不支持续传。
      // **必须立刻中止本轮**：半包还在文件里，若继续往尾部追加整包内容，
      // 得到的是「半包 + 完整包」的垃圾，大小对不上、哈希更对不上。
      // 交给外层清空文件后重来（进度也从 0 重新显示，不会往回跳）。
      if (existing > 0) {
        return const _AttemptResult(
          complete: false,
          noResumeDetected: true,
          error: '该下载源不支持断点续传，正在重新下载',
        );
      }
      startOffset = 0;
      total = resp.contentLength > 0 ? resp.contentLength : expectedSize;
    } else {
      return _AttemptResult(
        complete: false,
        error: '服务器返回 ${resp.statusCode}',
        noResumeDetected: noResumeDetected,
      );
    }

    int lastReported = -1;
    void report(int got) {
      if (onProgress == null) return;
      if (lastReported >= 0 && (got - lastReported).abs() < _progressStep) {
        // 字节增量不够时，只在百分比跨档才刷新
        final int a = total > 0 ? lastReported * 100 ~/ total : -1;
        final int b = total > 0 ? got * 100 ~/ total : -1;
        if (a == b) return;
      }
      lastReported = got;
      onProgress(ApkProgress(got, total));
    }

    report(startOffset);

    RandomAccessFile? raf;
    int received = startOffset;
    try {
      // 续传时用 append（位置已在末尾）；从头下载时先截断，避免残留尾部字节
      if (startOffset > 0 && exists) {
        raf = await target.open(mode: FileMode.append);
      } else {
        raf = await target.open(mode: FileMode.write);
      }

      await for (final List<int> chunk in resp) {
        if (cancel?.call() ?? false) {
          await raf.close();
          return const _AttemptResult(complete: false, cancelled: true);
        }
        // 按 _bufferSize 分片写：HttpClientResponse 的 chunk 大小不保证，
        // 一次 writeFrom 大段会把内存峰值推高
        for (int i = 0; i < chunk.length; i += _bufferSize) {
          final int end =
              i + _bufferSize < chunk.length ? i + _bufferSize : chunk.length;
          await raf.writeFrom(chunk.sublist(i, end));
        }
        received += chunk.length;
        report(received);
      }
      await raf.flush();
      await raf.close();
      raf = null;
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }

    final int size = await target.length();
    final int wantSize = expectedSize > 0 ? expectedSize : total;
    final bool complete = wantSize > 0 && size == wantSize && size > 0;
    return _AttemptResult(
      complete: complete,
      error: complete ? '' : '下载不完整（$size / $wantSize 字节）',
      noResumeDetected: noResumeDetected,
    );
    } finally {
      // 无论成功、失败、取消、跳转被拒，都在这里释放连接池
      client.close(force: true);
    }
  }
}

/// 更新下载允许跳转到的主机（含本项目实际会用的发布域与其 CDN）。
///
/// 为什么不是「限同主机」：Gitee / GitHub 的 releases 下载地址本来就会
/// 302 到各自的 CDN 或对象存储，限同主机等于把正常更新掐死。
/// 所以改成**允许列表**：只认与本项目发布相关的域，其余一律拒绝。
///
/// **这份清单必须跟真实跳转链路对齐**（2026-11-29 实测）：
/// - Gitee：`gitee.com` → `gitee.com/attach_files/...` → **`foruda.gitee.com`**
/// - GitHub：`github.com` → `release-assets.githubusercontent.com` → 200
/// 漏一个域就等于把正常更新拦死。新增发布渠道时必须重测链路并补进来。
///
/// **教训（2026-11-29）**：这份清单第一版是凭印象写的（写了
/// `giteeusercontent.com`，漏了 `foruda.gitee.com`），结果**没配代理的普通用户
/// 下载更新会被自己的防护拦死**。防护类逻辑「误拦」比「不防」更糟：
/// 不防只是不安全，误拦是功能全废。规则定好后必须拿真实 URL 跑一遍跳转链路。
///
/// **加速器 / 代理不影响本判定**（实测）：
/// hosts 劫持、系统代理、应用内 HTTP 代理、TLS 隧道等都只改「怎么到达」，
/// 不改 URL 里的主机名文本；`Location` 头由目标服务器给出，代理通常不改写。
/// 唯一例外是透明网关把 Location 改写成自己的域名 —— 那种会被拒绝，
/// 但此时用户本来也拿不到正确的包，拦截是对的。
const Set<String> _trustedDownloadHosts = <String>{
  // 本项目发布页（同时覆盖其 CDN 子域：foruda.gitee.com 等）
  'gitee.com',
  'github.com',
  // GitHub Releases 与 raw 的实际承载（release-assets.githubusercontent.com 等）
  'githubusercontent.com',
  'githubappusercontent.com',
};

/// 判断跳转目标主机是否可信。
///
/// 用后缀匹配而非全等，因为 CDN 常见形态是 `foruda.gitee.com` /
/// `release-assets.githubusercontent.com` 这类多级子域；只对登记过的域做
/// `.` 边界判断，避免 `evilgitee.com` 这种「后缀看起来像」的绕过。
///
/// 本机回环（127.0.0.1 / localhost / ::1）放行且不限 https：
/// 单元测试的假服务器与用户本机自建源都是 http，卡在这里会把正常路径拒掉。
///
/// **代理不受影响**：这里判的是 URL 里的目标主机名（跳转目标），
/// 与实际走不走代理、走哪个代理解析出来的 IP 无关。用户配了 HTTP 代理时，
/// DNS 由代理解析，`url.host` 仍然是原始域名，所以判断口径不变。
bool isTrustedDownloadHost(Uri url) {
  final String h = url.host.toLowerCase();
  final bool loopback = h == '127.0.0.1' ||
      h == 'localhost' ||
      h == '::1' ||
      h == '[::1]';
  if (loopback) return true;
  // 公网只认 https：明文 http 的更新源可被中间人替换
  if (url.scheme != 'https') return false;
  for (final String base in _trustedDownloadHosts) {
    if (h == base || h.endsWith('.$base')) return true;
  }
  return false;
}

class _AttemptResult {
  const _AttemptResult({
    required this.complete,
    this.error = '',
    this.cancelled = false,
    this.noResumeDetected = false,
  });

  final bool complete;
  final String error;
  final bool cancelled;
  final bool noResumeDetected;
}

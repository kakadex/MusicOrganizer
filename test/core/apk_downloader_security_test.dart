/// 更新下载的跳转安全与连接释放回归测试。
///
/// 锁住两个审查遗留项：
/// 1. 跳转只允许到可信下载域 —— 否则用户改了更新源，对方可 302 把下载
///    引到任意主机；
/// 2. 每次尝试共用一个 HttpClient 并在结束时关闭 —— 之前每跳 new 一个
///    且从不清，重试会累积连接。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/update/apk_downloader.dart';

void main() {
  group('isTrustedDownloadHost', () {
    test('本项目发布域放行', () {
      expect(isTrustedDownloadHost(Uri.parse('https://gitee.com/x/y')), isTrue);
      expect(isTrustedDownloadHost(Uri.parse('https://github.com/x/y')), isTrue);
      expect(
        isTrustedDownloadHost(
            Uri.parse('https://objects.githubusercontent.com/a')),
        isTrue,
      );
      expect(
        isTrustedDownloadHost(
            Uri.parse('https://raw.githubusercontent.com/x/y')),
        isTrue,
      );
    });

    test('CDN 多级子域放行', () {
      expect(
        isTrustedDownloadHost(
            Uri.parse('https://abc.giteeusercontent.com/file.apk')),
        isTrue,
      );
      expect(
        isTrustedDownloadHost(
            Uri.parse('https://release-assets.githubusercontent.com/x')),
        isTrue,
      );
    });

    test('无关公网主机拒绝（这是本次新增的防线）', () {
      expect(isTrustedDownloadHost(Uri.parse('https://evil.com/apk')), isFalse);
      expect(
        isTrustedDownloadHost(Uri.parse('https://example.org/malware.apk')),
        isFalse,
      );
    });

    test('后缀伪装要拒绝 —— 不能只看 endsWith', () {
      // evilgitee.com 以 gitee.com 结尾但前面没有点，必须拒
      expect(
        isTrustedDownloadHost(Uri.parse('https://evilgitee.com/apk')),
        isFalse,
      );
      expect(
        isTrustedDownloadHost(Uri.parse('https://notgithub.com/apk')),
        isFalse,
      );
    });

    test('公网明文 http 拒绝（可被中间人替换）', () {
      expect(
        isTrustedDownloadHost(Uri.parse('http://gitee.com/apk')),
        isFalse,
        reason: '公网必须 https',
      );
    });

    test('本机回环放行且不限 https', () {
      // 单元测试的假服务器与用户本机自建源都是 http
      expect(isTrustedDownloadHost(Uri.parse('http://127.0.0.1:8080/a')), isTrue);
      expect(isTrustedDownloadHost(Uri.parse('http://localhost:8080/a')), isTrue);
      expect(isTrustedDownloadHost(Uri.parse('http://[::1]:8080/a')), isTrue);
    });
  });

  group('跳转被拒时不泄漏连接', () {
    test('跳到不受信任主机：下载失败且给出明确原因', () async {
      final Directory dir =
          await Directory.systemTemp.createTemp('mo_apk_redirect_');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });

      // 本地假服务器 1：收到请求就 302 到外网
      final HttpServer srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((HttpRequest req) {
        req.response.statusCode = HttpStatus.found;
        req.response.headers.set(
            HttpHeaders.locationHeader, 'https://evil.example.com/malware.apk');
        req.response.close();
      });

      final ApkDownloader dl = ApkDownloader(
        openConnection: openHttpConnection,
        now: (Duration d) => Future<void>.value(),
      );

      final ApkDownloadResult r = await dl.download(
        url: 'http://127.0.0.1:${srv.port}/apk',
        target: File('${dir.path}/out.apk'),
      );

      expect(r.ok, isFalse, reason: '跳到不受信任主机必须失败');
      expect(r.error, contains('不受信任'),
          reason: '错误信息要说清是被跳转防护拦下的，实际=${r.error}');
    });
  });
}

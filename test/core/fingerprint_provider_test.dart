// ignore_for_file: avoid_print

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/fingerprint_cache.dart';
import 'package:musicorganizer/app/fingerprint_provider.dart';
import 'package:musicorganizer/core/audio/fingerprint_cache_codec.dart';
import 'package:musicorganizer/core/model/vfile.dart';

/// `FingerprintProvider` 的单元测试（2026-12-14）。
///
/// ## 这个测试测的是什么（以及不测什么）
///
/// 测的是**缓存行为**：同样的文件请求两次，第二次不该再复制 / 解码。
/// 不测真实解码 —— 那需要 FFmpegKit 原生库，只能在集成测试里跑。
///
/// ## 期望值来源
///
/// 「解码次数」由 provider 自己计数（`decoded`），但**断言的是行为而不是
/// 内部变量**：用「复制函数被调用了几次」这个外部可观测的事实来判断。
/// 复制函数是测试注入的，计数完全由测试掌控，不依赖被测代码的实现细节。
void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mo_fpp_test_');
    FingerprintCache.dirOverride = () async => tmp;
    FingerprintCache.instance.resetForTest();
  });

  tearDown(() async {
    FingerprintCache.dirOverride = null;
    FingerprintCache.instance.resetForTest();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  /// 造一个测试文件。
  VFile makeFile(String name, {int size = 100, int mtime = 1000}) => VFile(
        docId: 'C:/music/$name',
        name: name,
        size: size,
        lastModified: mtime,
      );

  /// 造一个 provider：复制只计数，解码用假实现（不碰 FFmpegKit）。
  ///
  /// ## 为什么必须注入假解码（2026-12-14 实测踩到）
  ///
  /// 第一版直接调真实 `decodeToPcm`，在 `flutter test` 里报
  /// `Binding has not yet been initialized` —— 纯 Dart VM 没有 Flutter
  /// binding，FFmpegKit 初始化抛 `FlutterError`，**由测试框架的 zone 抛出，
  /// Dart 的 try/catch 接不住**，整个测试文件直接判失败。
  ///
  /// 注入假实现后，测的仍是「缓存行为」这个真正想验证的东西，
  /// 而真实解码由集成测试覆盖 —— 两件事分开验，互不掩盖。
  (FingerprintProvider, List<String>) makeProvider({
    List<int>? fakeFingerprint = const <int>[1, 2, 3],
    bool decodeFails = false,
  }) {
    final List<String> copied = <String>[];
    final FingerprintProvider p = FingerprintProvider(
      copyToLocal: (VFile f, File target) async {
        copied.add(f.docId);
        await target.writeAsBytes(<int>[0, 0, 0, 0]);
      },
      decodeFingerprint: (String local, String wav, int seconds) async {
        if (decodeFails) return null;
        return fakeFingerprint;
      },
    );
    return (p, copied);
  }

  group('同一文件只解码一次', () {
    test('连续请求同一个文件，复制只发生一次', () async {
      final (FingerprintProvider p, List<String> copied) = makeProvider();
      await p.beginSession();
      final VFile f = makeFile('a.mp3');

      await p.fingerprintOf(f);
      await p.fingerprintOf(f);
      await p.fingerprintOf(f);

      expect(copied.length, 1,
          reason: '本轮缓存应挡住重复请求。查重是 C(n,2) 次比对，'
              '同一文件会被请求 n-1 次，不缓存就要解码 n-1 遍');
    });

    test('不同文件各解码一次', () async {
      final (FingerprintProvider p, List<String> copied) = makeProvider();
      await p.beginSession();
      await p.fingerprintOf(makeFile('a.mp3'));
      await p.fingerprintOf(makeFile('b.mp3'));

      expect(copied.length, 2);
    });

    test('大小或修改时间变了就算新文件（缓存键含这两项）', () async {
      final (FingerprintProvider p, List<String> copied) = makeProvider();
      await p.beginSession();

      await p.fingerprintOf(makeFile('a.mp3', size: 100, mtime: 1000));
      // 大小变了
      await p.fingerprintOf(makeFile('a.mp3', size: 101, mtime: 1000));
      // 修改时间变了
      await p.fingerprintOf(makeFile('a.mp3', size: 100, mtime: 2000));

      expect(copied.length, 3,
          reason: '文件被改过就必须重算，不能拿旧指纹凑合');
    });

    test('beginSession 清空本轮内存缓存，但磁盘命中仍然生效', () async {
      final (FingerprintProvider p, List<String> copied) = makeProvider();
      final VFile f = makeFile('a.mp3');

      await p.beginSession();
      await p.fingerprintOf(f);
      expect(copied.length, 1);
      await p.endSession(); // 落盘

      // 新一轮：本轮内存缓存清了，但磁盘缓存还在 → 不该重新解码
      await p.beginSession();
      final List<int>? got = await p.fingerprintOf(f);
      expect(got, <int>[1, 2, 3]);
      expect(copied.length, 1,
          reason: '磁盘缓存跨轮次有效 —— 这正是「第二次点几乎瞬间」的来源');
    });
  });

  group('失败不缓存（重试仍然有效）', () {
    test('解码失败后再次请求会重试，不会永久记住失败', () async {
      final (FingerprintProvider p, List<String> copied) =
          makeProvider(decodeFails: true);
      await p.beginSession();
      final VFile f = makeFile('a.mp3');

      final List<int>? r1 = await p.fingerprintOf(f);
      expect(r1, isNull, reason: '解码失败应返回 null');

      // 同一轮内：本轮缓存记住了「这个键 → null」，所以不会重复复制
      await p.fingerprintOf(f);
      expect(copied.length, 1,
          reason: '同一轮内不该反复重试同一个坏文件（那会拖慢整批）');

      // 但下一轮必须重试 —— 坏文件可能是临时的（U 盘没插好）
      await p.beginSession();
      await p.fingerprintOf(f);
      expect(copied.length, 2, reason: '新一轮必须重试，不能永久放弃');
    });

    test('失败结果不写进磁盘缓存（否则重启后仍然拿不到）', () async {
      final (FingerprintProvider p, List<String> copied) =
          makeProvider(decodeFails: true);
      await p.beginSession();
      final VFile f = makeFile('a.mp3');
      await p.fingerprintOf(f);
      await p.endSession();

      // 模拟重启
      FingerprintCache.instance.resetForTest();
      final (FingerprintProvider p2, List<String> copied2) =
          makeProvider(decodeFails: false);
      await p2.beginSession();
      final List<int>? got = await p2.fingerprintOf(f);

      expect(got, <int>[1, 2, 3],
          reason: '上一轮的失败不该被缓存，这一轮应能正常算出指纹');
      expect(copied2.length, 1, reason: '必须真的重算一次');
    });
  });

  group('跨会话：磁盘缓存命中', () {
    test('上一轮成功的结果，下一轮直接命中不再复制', () async {
      // 先手动往磁盘缓存里塞一条「看起来成功」的记录，
      // 模拟「上一次核验算成功过」
      final FingerprintCache cache = FingerprintCache.instance;
      final VFile f = makeFile('hit.mp3', size: 555, mtime: 777);
      final String key = FingerprintCacheKeyForTest.of(
        f.docId,
        f.size,
        f.lastModified,
        decodeSeconds: 60,
      );
      cache.put(key, <int>[11, 22, 33]);
      await cache.saveNow();

      // 模拟进程重启：清内存、保留磁盘
      FingerprintCache.instance.resetForTest();

      final (FingerprintProvider p, List<String> copied) = makeProvider();
      await p.beginSession();
      final List<int>? got = await p.fingerprintOf(f);

      expect(got, <int>[11, 22, 33], reason: '应命中磁盘缓存');
      expect(copied.length, 0,
          reason: '命中缓存就不该再复制 / 解码 —— 这是「第二次点几乎瞬间」的来源');
    });

    test('缓存键里的解码时长必须与 provider 一致才会命中', () async {
      final FingerprintCache cache = FingerprintCache.instance;
      final VFile f = makeFile('dur.mp3', size: 100, mtime: 1000);
      // 用 120 秒的键写缓存
      final String key120 = FingerprintCacheKeyForTest.of(
        f.docId,
        f.size,
        f.lastModified,
        decodeSeconds: 120,
      );
      cache.put(key120, <int>[9, 9, 9]);
      await cache.saveNow();
      FingerprintCache.instance.resetForTest();

      // provider 用 60 秒（默认），键不同，不该命中
      final (FingerprintProvider p, List<String> copied) = makeProvider();
      await p.beginSession();
      await p.fingerprintOf(f);

      expect(copied.length, 1,
          reason: '解码时长不同意味着帧数不同，不能拿旧缓存凑合');
    });
  });

  group('统计', () {
    test('命中与解码次数分别可读', () async {
      final (FingerprintProvider p, List<String> copied) = makeProvider();
      await p.beginSession();
      final VFile f = makeFile('a.mp3');

      await p.fingerprintOf(f); // 解码 1 次
      await p.fingerprintOf(f); // 命中
      await p.fingerprintOf(f); // 命中

      expect(p.decoded, 1);
      expect(p.sessionHits, 2);
      expect(copied.length, 1);
    });
  });
}

/// 测试专用：直接调用被测的键构造函数。
///
/// 单独包一层而不是到处直接写：如果将来 `FingerprintCacheKey` 改名或挪位置，
/// 只需要改这一处，测试的其余部分不受影响。
abstract final class FingerprintCacheKeyForTest {
  static String of(String docId, int size, int lastModified,
      {required int decodeSeconds}) {
    return FingerprintCacheKey.of(docId, size, lastModified,
        decodeSeconds: decodeSeconds);
  }
}

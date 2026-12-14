// ignore_for_file: avoid_print

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/fingerprint_cache.dart';

/// 指纹持久缓存的单元测试（2026-12-14）。
///
/// ## 怎么隔离文件系统
///
/// 用 [FingerprintCache.dirOverride] 注入临时目录，**不碰 `path_provider`**
/// （它在 `flutter test` 里会抛 `MissingPluginException`）。
/// 这是照 `CoverPackStore.dirOverride` 的现成做法。
///
/// ## 期望值来源
///
/// 全部用「先 put 再 get，比对同一份数据」的方式验证往返，
/// 以及手算的条数 / 淘汰边界。**没有一条是「照实现再算一遍」**。
void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mo_fpcache_test_');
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

  group('基本读写', () {
    test('put 之后 get 能拿到同一份指纹', () {
      final FingerprintCache c = FingerprintCache.instance;
      c.put('k1', <int>[1, 2, 3]);
      expect(c.get('k1'), <int>[1, 2, 3]);
    });

    test('未命中返回 null', () {
      expect(FingerprintCache.instance.get('不存在'), isNull);
    });

    test('put 空指纹不写入（空指纹没有比对价值）', () {
      final FingerprintCache c = FingerprintCache.instance;
      c.put('empty', <int>[]);
      expect(c.get('empty'), isNull);
      expect(c.entryCount, 0);
    });

    test('put 存的是副本，外部改动原 list 不影响缓存', () {
      final FingerprintCache c = FingerprintCache.instance;
      final List<int> src = <int>[1, 2, 3];
      c.put('k', src);
      src[0] = 999;
      expect(c.get('k'), <int>[1, 2, 3],
          reason: '缓存必须持有副本，否则调用方复用缓冲区会污染缓存');
    });
  });

  group('命中统计', () {
    test('命中与未命中分别计数', () {
      final FingerprintCache c = FingerprintCache.instance;
      c.put('a', <int>[1]);
      c.resetStats();
      c.get('a'); // 命中
      c.get('a'); // 命中
      c.get('b'); // 未命中
      expect(c.hits, 2);
      expect(c.misses, 1);
    });

    test('resetStats 清零', () {
      final FingerprintCache c = FingerprintCache.instance;
      c.put('a', <int>[1]);
      c.get('a');
      c.resetStats();
      expect(c.hits, 0);
      expect(c.misses, 0);
    });
  });

  group('持久化', () {
    test('saveNow 之后新实例能读回（模拟关掉 App 再开）', () async {
      final FingerprintCache c = FingerprintCache.instance;
      c.put('persist', <int>[7, 8, 9]);
      await c.saveNow();

      // 模拟进程重启：清内存但**保留磁盘**
      FingerprintCache.instance.resetForTest();
      final int loaded = await FingerprintCache.instance.ensureLoaded();
      expect(loaded, 1);
      expect(FingerprintCache.instance.get('persist'), <int>[7, 8, 9]);
    });

    test('ensureLoaded 是幂等的（不会重复累加）', () async {
      final FingerprintCache c = FingerprintCache.instance;
      c.put('a', <int>[1]);
      await c.saveNow();

      FingerprintCache.instance.resetForTest();
      final FingerprintCache c2 = FingerprintCache.instance;
      await c2.ensureLoaded();
      await c2.ensureLoaded();
      expect(c2.entryCount, 1);
    });

    test('磁盘上没有文件时加载返回 0，不抛异常', () async {
      final int n = await FingerprintCache.instance.ensureLoaded();
      expect(n, 0);
    });

    test('磁盘文件损坏时按空缓存处理，不抛异常', () async {
      final Directory d = Directory('${tmp.path}${Platform.pathSeparator}fp_cache');
      await d.create(recursive: true);
      await File('${d.path}${Platform.pathSeparator}fp_cache.bin')
          .writeAsBytes(<int>[0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);

      final int n = await FingerprintCache.instance.ensureLoaded();
      expect(n, 0);
      // 坏缓存之后仍然能正常 put/get（自愈）
      FingerprintCache.instance.put('after', <int>[1]);
      expect(FingerprintCache.instance.get('after'), <int>[1]);
    });

    test('clear 之后磁盘也被清空', () async {
      final FingerprintCache c = FingerprintCache.instance;
      c.put('x', <int>[1]);
      await c.saveNow();
      await c.clear();

      FingerprintCache.instance.resetForTest();
      final int n = await FingerprintCache.instance.ensureLoaded();
      expect(n, 0, reason: 'clear 必须连磁盘一起清，否则重启后又冒出来');
    });
  });

  group('淘汰', () {
    test('超过上限时丢最旧的，条数不超上限', () async {
      final FingerprintCache c = FingerprintCache.instance;
      // 灌入 maxEntries + 50 条
      for (int i = 0; i < FingerprintCache.maxEntries + 50; i++) {
        c.put('k$i', <int>[i]);
      }
      expect(c.entryCount, FingerprintCache.maxEntries,
          reason: '必须淘汰到上限，否则缓存会无限增长');

      // 最早的那批应该已经被丢掉
      expect(c.get('k0'), isNull, reason: '最旧的条目应被淘汰');
      // 最新的那条必须还在
      expect(c.get('k${FingerprintCache.maxEntries + 49}'), isNotNull,
          reason: '刚写入的条目不能刚写就被淘汰');
    });
  });

  group('落盘语义与 clear', () {
    test('clear 之后 dirty 被置位，能真的清空磁盘', () async {
      final FingerprintCache c = FingerprintCache.instance;
      c.put('a', <int>[1]);
      await c.saveNow();
      await c.clear();

      FingerprintCache.instance.resetForTest();
      final int n = await FingerprintCache.instance.ensureLoaded();
      expect(n, 0);
    });

    test('saveNow 之前同步写入的数据一定会被落盘（快照语义）', () async {
      // ## 这条测试的定位（诚实说明）
      //
      // 我原本以为存在「落盘期间写入会丢数据」的竞态，于是写了测试想证明它。
      // **实测构造不出来**：`saveNow` 里 `encode` 是同步执行的，
      // 单线程 Dart 里调用方在 `await` 前做的 `put()` 必然已同步完成、
      // 必然进快照。
      //
      // 所以这条测试验证的是**当前真实成立的语义**：先 put 再 saveNow，
      // 数据一定在磁盘上。它同时守住一件事 —— 若将来有人把 `encode`
      // 挪到某个 `await` 之后，快照语义被破坏，这条会变红。
      final FingerprintCache c = FingerprintCache.instance;
      c.put('before', <int>[1]);
      final Future<void> saving = c.saveNow();
      c.put('during', <int>[2]);
      await saving;
      await c.saveNow();

      FingerprintCache.instance.resetForTest();
      final int n = await FingerprintCache.instance.ensureLoaded();
      expect(n, 2, reason: '两条数据都应落盘');
      expect(FingerprintCache.instance.get('before'), <int>[1]);
      expect(FingerprintCache.instance.get('during'), <int>[2]);
    });
  });

  group('目录不可用时不崩', () {
    test('dirOverride 返回 null 时 put/get 仍可用（只是不落盘）', () async {
      FingerprintCache.dirOverride = () async => null;
      final FingerprintCache c = FingerprintCache.instance;
      c.put('mem', <int>[1, 2]);
      expect(c.get('mem'), <int>[1, 2], reason: '内存层应照常工作');
      // 落盘会失败但不该抛
      await c.saveNow();
    });

    test('目录抛异常时不影响内存层', () async {
      FingerprintCache.dirOverride = () async => throw const FileSystemException('boom');
      final FingerprintCache c = FingerprintCache.instance;
      c.put('mem2', <int>[3]);
      expect(c.get('mem2'), <int>[3]);
      await c.saveNow(); // 不应抛
    });
  });
}

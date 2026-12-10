import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/fs/temp_name.dart';

/// 启动时临时目录清扫的回归测试。
///
/// ## 治的是什么
///
/// 2026-12-10 实测：本机 TEMP 里积了 **4263 个 `mo_` 前缀目录**。
///
/// 根因是 `sweepTemp` 第一行写了 `if (e is! File) continue;` ——
/// **所有目录被静默跳过**。而「读取音频参数」在安卓上创建的正是临时
/// **目录**（`createTemp('mo_meta_')`），正常路径会在 finally 里递归删掉，
/// 但进程被杀 / 崩溃 / 强退时不会执行，于是永久残留。
///
/// 这组用例钉住两件事：
/// 1. 过期目录**真的会被删掉**（且目录里有文件也能删）；
/// 2. **不碰别人的目录**（白名单前缀之外的必须原样保留）。
///
/// 第 2 条是安全边界：TEMP 是共享目录，误删别人正在用的临时目录是事故。
void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mo_sweep_test_');
  });

  tearDown(() async {
    try {
      if (root.existsSync()) await root.delete(recursive: true);
    } catch (_) {}
  });

  /// 造一个「很旧」的时间点（默认清理阈值是 6 小时）。
  DateTime old() => DateTime.now().subtract(const Duration(days: 1));

  test('过期的 mo_meta_ 临时目录会被删掉（目录非空也能删）', () async {
    final Directory meta = Directory('${root.path}/mo_meta_123456')..createSync();
    // 目录里放一个「音频副本」，模拟真实残留：非空目录才考验 recursive
    File('${meta.path}/p_0.mp3').writeAsBytesSync(<int>[1, 2, 3]);

    final int removed = sweepTemp(root, now: old().add(const Duration(days: 2)));

    expect(removed, 1, reason: '应删掉 1 个目录');
    expect(meta.existsSync(), isFalse, reason: 'mo_meta_ 目录必须被递归删掉');
  });

  test('过期的临时文件照旧会删（不能为了修目录把文件逻辑改坏）', () async {
    final File f = File('${root.path}/mo_tx_999.bin')..writeAsBytesSync(<int>[1]);
    final int removed = sweepTemp(root, now: old().add(const Duration(days: 2)));
    expect(removed, 1);
    expect(f.existsSync(), isFalse);
  });

  test('未过期的目录不删（保护正在跑的任务）', () async {
    final Directory meta = Directory('${root.path}/mo_meta_fresh')..createSync();
    // now 用默认值（现在）：刚创建的目录不该被当成过期
    final int removed = sweepTemp(root);
    expect(removed, 0, reason: '刚创建的目录不能删，否则会打断正在跑的任务');
    expect(meta.existsSync(), isTrue);
  });

  test('白名单之外的目录一律不碰（安全边界）', () async {
    final Directory other = Directory('${root.path}/other_app_cache')..createSync();
    File('${other.path}/data.bin').writeAsBytesSync(<int>[1]);
    final Directory moLike = Directory('${root.path}/mo_but_not_ours')..createSync();

    final int removed = sweepTemp(root, now: old().add(const Duration(days: 2)));

    expect(removed, 0, reason: '前缀不匹配的一个都不该删');
    expect(other.existsSync(), isTrue, reason: '别人的目录必须原样保留');
    expect(moLike.existsSync(), isTrue,
        reason: '形似但不是白名单前缀（mo_but_not_ours）也不能删');
  });

  test('多种前缀一起清，返回删除总数', () async {
    Directory('${root.path}/mo_tx_a').createSync();
    Directory('${root.path}/mo_lrc_b').createSync();
    Directory('${root.path}/mo_raw_c').createSync();
    Directory('${root.path}/mo_meta_d').createSync();
    File('${root.path}/mo_tx_e.bin').writeAsBytesSync(<int>[1]);

    final int removed = sweepTemp(root, now: old().add(const Duration(days: 2)));

    expect(removed, 5, reason: '4 个目录 + 1 个文件都该清掉');
  });
}

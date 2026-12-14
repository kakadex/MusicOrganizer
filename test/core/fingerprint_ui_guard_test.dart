// ignore_for_file: avoid_print

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 「只核验这一组」与核验日志的**源码守卫**（2026-12-14）。
///
/// ## 为什么用读源码而不是点界面
///
/// 这两件事都在「查重弹窗」里，而弹窗要构造完整的重复组 + 文件扫描结果，
/// 起一个 widget 测试的成本远高于它验证的东西。而它们的失效方式很具体：
///
/// - 「只核验这组」按钮**整个消失**（比如重构时被删）→ 用户回到必须等 11 秒；
/// - 核验日志**被删** → 用户点完看不到任何反馈，又变成「感觉不到提速」；
/// - 单组核验**不再走共用方法** → 两处逻辑分叉，改一处忘另一处。
///
/// 这三种都是「功能照常工作、只是体验退化」的静默失败，
/// 不会有任何行为测试变红。所以照 `fingerprint_decode_guard_test.dart`
/// 的做法扫源码。
///
/// ## 这条守卫防的是什么（实测数据）
///
/// 真实曲库 40 组 120 首：全量核验 10954ms，单组约 300ms。
/// 用户只想知道某一两首时，不该被迫等 11 秒。
void main() {
  File organizePage() => File('lib/feature/organize/organize_page.dart');

  group('源码守卫', () {
    test('源文件存在（防止路径写错导致守卫恒过）', () {
      expect(organizePage().existsSync(), isTrue,
          reason: '找不到 lib/feature/organize/organize_page.dart，守卫失效');
    });

    test('「只核验这组」按钮必须存在', () {
      final String src = organizePage().readAsStringSync();
      expect(src, contains('只核验这组'),
          reason: '单组核验按钮丢了。全量核验实测 40 组要 11 秒，'
              '用户只想确认一两首时被迫等 11 秒，体验很差。\n'
              '这个按钮消失不会有任何行为测试变红。');
    });

    test('单组核验必须走共用的 _runFingerprint（不能各写一遍）', () {
      final String src = organizePage().readAsStringSync();
      // 按钮的 onPressed 里应调用 _runFingerprint 且只传一个组
      final RegExp re = RegExp(r'await _runFingerprint\(<DuplicateGroup>\[g\]\)');
      expect(re.hasMatch(src), isTrue,
          reason: '单组核验没有走共用方法 _runFingerprint。\n'
              '两处各写一遍必然分叉（改缓存策略 / 改日志时漏一处）。');
    });

    test('核验结果必须写日志（否则用户感知不到缓存生效）', () {
      final String src = organizePage().readAsStringSync();
      expect(src, contains('[Fingerprint] 本轮核验完成'),
          reason: '核验日志丢了。此前零日志，用户点完看不到「命中几次、'
              '省了多少」，于是反馈「提速不明显」——\n'
              '而实际上第二轮是 74ms（第一轮 10954ms），148 倍。\n'
              '没有日志，这个提速对用户就是不可见的。');
      // 日志必须含这三个量：耗时 / 命中 / 解码
      expect(src, contains('耗时 \${watch.elapsedMilliseconds}ms'));
      expect(src, contains('命中缓存 \${provider.sessionHits} 次'));
      expect(src, contains('实际解码 \${provider.decoded} 次'));
    });

    test('日志不得包含文件名或路径（脱敏口径）', () {
      final String src = organizePage().readAsStringSync();
      // 找出 Fingerprint 日志那一行，确认没夹带 f.name / docId / path
      final RegExp re = RegExp(r"Log\.info\('\[Fingerprint\][^;]*;", dotAll: true);
      final RegExpMatch? m = re.firstMatch(src);
      expect(m, isNotNull, reason: '没找到指纹日志语句');
      final String logStmt = m!.group(0)!;
      expect(logStmt.contains('f.name'), isFalse,
          reason: '日志里不能出现文件名');
      expect(logStmt.contains('docId'), isFalse, reason: '日志里不能出现 docId');
      expect(logStmt.contains('.path'), isFalse, reason: '日志里不能出现路径');
    });
  });
}

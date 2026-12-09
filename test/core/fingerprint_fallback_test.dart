import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/audio/fingerprint.dart';
import 'package:musicorganizer/core/dedupe/content_sample.dart';
import 'package:musicorganizer/core/dedupe/duplicates.dart';
import 'package:musicorganizer/core/model/duplicate_group.dart';
import 'package:musicorganizer/core/model/vfile.dart';

/// 声学指纹兜底（B 方案）的回归测试。
///
/// ## 这个功能在解决什么
///
/// 原有内容核验是**逐字节相等**，所以「同一录音不同码率 / 改过标签」会被判成
/// `contentDiff`（只是名字像），用户不敢删。实测 549 首曲库里 5 组疑似重复
/// **全部**被误判，其中 4 组（80%）用指纹能确认是同一录音。
///
/// ## 测试策略
///
/// 指纹比对依赖真实音频解码，纯单测里不好构造。所以这里测的是**调度逻辑**：
/// `verifyContent` 什么时候调用指纹、结果怎么落到 `DuplicateGroup`。
///
/// 真实音频的端到端效果在探针里实测过（交接文档 §十），**不进单测**
/// （避免把 549 首真实曲库塞进 CI）。
void main() {
  /// 造一个「字节相同」的样本（所有文件共用）。
  ContentSample sameSample() => ContentSample(
        4096,
        Uint8List.fromList(List<int>.filled(64, 7)),
        Uint8List.fromList(List<int>.filled(64, 9)),
      );

  /// 造一个「字节不同」的样本（按文件名区分）。
  ContentSample diffSample(VFile f) => ContentSample(
        4096,
        Uint8List.fromList(List<int>.filled(64, f.docId.length & 0xFF)),
        Uint8List.fromList(List<int>.filled(64, f.docId.hashCode & 0xFF)),
      );

  group('verifyContent 的指纹兜底调度', () {
    test('不传 fingerprint 时行为与旧版一致（不跑指纹）', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = true;

      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async => diffSample(f),
      );

      expect(g.content, DuplicateGroup.contentDiff);
      expect(g.fingerprintScore, isNull);
    });

    test('字节相同 → 不调指纹，直接确认', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = true;
      int fpCalls = 0;

      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async => sameSample(),
        fingerprint: (VFile a, VFile b) async {
          fpCalls++;
          return 1.0;
        },
      );

      expect(fpCalls, 0, reason: '字节已经相同，不该浪费 489ms 去解码');
      expect(g.content, DuplicateGroup.contentSame);
      expect(g.suspect, isFalse);
      expect(g.fingerprintScore, isNull, reason: '没跑指纹就不该有分数');
    });

    test('字节不同 + 指纹高分 → 改判为同一录音', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = true;
      int fpCalls = 0;

      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async => diffSample(f),
        fingerprint: (VFile a, VFile b) async {
          fpCalls++;
          return 0.92;
        },
      );

      expect(fpCalls, 1, reason: '字节不同，应该跑一次指纹');
      expect(g.content, DuplicateGroup.contentSame,
          reason: '0.92 ≥ 0.5 → 同一录音');
      expect(g.suspect, isFalse);
      expect(g.fingerprintScore, closeTo(0.92, 0.001));
    });

    test('字节不同 + 指纹低分 → 维持「只是名字像」', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = true;

      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async => diffSample(f),
        fingerprint: (VFile a, VFile b) async => 0.12,
      );

      expect(g.content, DuplicateGroup.contentDiff,
          reason: '0.12 < 0.5 → 不是同一录音');
      expect(g.fingerprintScore, isNull, reason: '没确认就不该记分数');
    });

    test('指纹返回 null（解码失败）→ 维持原判定，不崩', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = true;

      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async => diffSample(f),
        fingerprint: (VFile a, VFile b) async => null,
      );

      expect(g.content, DuplicateGroup.contentDiff);
      expect(g.fingerprintScore, isNull);
    });

    test('指纹抛异常 → 维持原判定，不崩', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = true;

      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async => diffSample(f),
        fingerprint: (VFile a, VFile b) async => throw StateError('boom'),
      );

      expect(g.content, DuplicateGroup.contentDiff,
          reason: '兜底失败不该影响主流程');
    });

    test('非疑似组完全不碰（省 IO）', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = false; // 名字证据本来就强
      int sampleCalls = 0;
      int fpCalls = 0;

      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async {
          sampleCalls++;
          return sameSample();
        },
        fingerprint: (VFile a, VFile b) async {
          fpCalls++;
          return 1.0;
        },
      );

      expect(sampleCalls, 0, reason: '非疑似组连字节都不用读');
      expect(fpCalls, 0);
    });

    test('进度回调按组递增，最后到达 total', () async {
      final List<DuplicateGroup> gs = <DuplicateGroup>[
        _group(<String>['a1.mp3', 'b1.mp3']),
        _group(<String>['a2.mp3', 'b2.mp3']),
        _group(<String>['a3.mp3', 'b3.mp3']),
      ];
      for (final DuplicateGroup g in gs) {
        g.suspect = true;
      }
      final List<int> progress = <int>[];

      await Duplicates.verifyContent(
        gs,
        (VFile f) async => diffSample(f),
        fingerprint: (VFile a, VFile b) async => 0.9,
        onFingerprintProgress: (int done, int total) {
          progress.add(done);
        },
      );

      expect(progress.first, 0, reason: '第一组开始前应报 0');
      expect(progress.last, 3, reason: '结束时应报满');
      expect(progress.length, 4, reason: '3 组 + 最后收尾各一次');
    });
  });

  group('contentLabel 的三种文案要分开', () {
    test('逐字节一致 → 说「采样相同」', () {
      final DuplicateGroup g = _group(<String>['a.mp3']);
      g.content = DuplicateGroup.contentSame;
      expect(DuplicateGroup.contentLabel(g), contains('采样相同'));
      expect(DuplicateGroup.contentLabel(g), isNot(contains('指纹')));
    });

    test('指纹确认 → 说「同一录音」并带相似度', () {
      final DuplicateGroup g = _group(<String>['a.mp3']);
      g.content = DuplicateGroup.contentSame;
      g.fingerprintScore = 0.92;
      final String label = DuplicateGroup.contentLabel(g);
      expect(label, contains('同一录音'));
      expect(label, contains('92%'));
      expect(label, contains('字节不同'),
          reason: '要告诉用户这不是逐字节一致');
    });

    test('内容不同 → 维持原文案', () {
      final DuplicateGroup g = _group(<String>['a.mp3']);
      g.content = DuplicateGroup.contentDiff;
      expect(DuplicateGroup.contentLabel(g), contains('只是名字像'));
    });
  });

  group('相似度门槛', () {
    test('门槛 0.5 落在实测的误配与真匹配之间', () {
      // 实测数据（交接文档 §十）：
      //   不同歌误配最高 0.000
      //   同一录音最低 0.58
      expect(AudioFingerprint.sameRecordingThreshold, 0.5);
      expect(AudioFingerprint.sameRecordingThreshold, greaterThan(0.000),
          reason: '要高于误配');
      expect(AudioFingerprint.sameRecordingThreshold, lessThan(0.58),
          reason: '要低于真匹配最低值');
    });
  });
}

/// 造一个多文件的组。
DuplicateGroup _group(List<String> names) {
  final DuplicateGroup g = DuplicateGroup(names.isEmpty ? '' : names.first);
  for (final String n in names) {
    g.files.add(DuplicateItem(
      VFile(docId: n, name: n, size: 1024),
      n, // relative
      1024, // size
      null, // duration
    ));
  }
  return g;
}

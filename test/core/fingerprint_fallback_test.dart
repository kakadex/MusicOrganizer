import 'dart:math' as math;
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

    // ─────────────────────────────────────────────────────────────────
    // 2026-12-11：**这条旧断言已被推翻**，因为它钉住的正是被修掉的缺陷。
    //
    // 旧断言「非疑似组完全不碰（省 IO）」的前提是「名字相同 = 同一份文件」，
    // 于是 `verifyContent` 第一行 `if (!g.suspect) continue;`。
    //
    // 但用户转 MP3 的场景打破了这个前提：同一个源转 3 次，产出
    // `歌.mp3` / `歌 (1).mp3` / `歌 (2).mp3`，名字归一后完全相同
    // → `suspect=false` → **整组被跳过**。实测 3 组全部 `content=0`
    //（从未核验）、指纹 0 次、「深度核验」按钮根本不显示。
    //
    // 而 mp3 编码器每次输出的字节本来就不同（填充 / 时间戳 / VBR 帧长），
    // 这批文件「名字相同但字节不同」**正是最需要核验的那一类**。
    // 更糟的是它们因未核验被默认勾选删除，而用户并不知道没验证过。
    //
    // 现在：所有组都做字节核验。代价是每组多读 3×64KB。
    // ─────────────────────────────────────────────────────────────────
    test('非疑似组也要核验（2026-12-11 推翻旧行为）', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = false; // 名字证据强（转 MP3 的重复就是这种）
      int sampleCalls = 0;
      int fpCalls = 0;

      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async {
          sampleCalls++;
          // 显式按文件名造差异：a.mp3 → 填充 1，b.mp3 → 填充 2。
          // 不能用 diffSample(f)：它靠 docId 的 length/hashCode 造差异，
          // 而 a.mp3 与 b.mp3 的 docId 等长，样本可能相同 → differs 为 false
          // → 循环提前 break，sampleCalls 只到 1，断言会误报。
          final int seed = f.name == 'a.mp3' ? 1 : 2;
          return ContentSample(
            4096,
            Uint8List.fromList(List<int>.filled(64, seed)),
            Uint8List.fromList(List<int>.filled(64, seed)),
          );
        },
        fingerprint: (VFile a, VFile b) async {
          fpCalls++;
          return 1.0;
        },
      );

      expect(sampleCalls, greaterThan(0),
          reason: '非疑似组也必须做字节核验，否则转 MP3 的重复永远查不出来');
      // 注意：字节不同 → contentDiff → 触发指纹；指纹返回 1.0 确认同一录音
      // → 改判 contentSame。所以这里断言的必须是 contentSame，
      // 而不是 contentDiff（那是「没传 fingerprint」时的结果）。
      expect(g.content, DuplicateGroup.contentSame,
          reason: '字节不同会触发指纹，指纹确认后改判 contentSame');
      expect(fpCalls, greaterThan(0),
          reason: '字节不同的组要能进指纹兜底，否则「深度核验」按钮不显示');
      expect(g.fingerprintRan, isTrue,
          reason: '跑过指纹要留痕，否则界面分不清「没跑过」');
    });

    test('非疑似组 + 字节不同 + 不传 fingerprint → contentDiff', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = false;
      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async {
          final int seed = f.name == 'a.mp3' ? 1 : 2;
          return ContentSample(
            4096,
            Uint8List.fromList(List<int>.filled(64, seed)),
            Uint8List.fromList(List<int>.filled(64, seed)),
          );
        },
      );
      expect(g.content, DuplicateGroup.contentDiff,
          reason: '不传 fingerprint 时，字节不同就停在 contentDiff');
    });

    test('字节相同的非疑似组：核验后升为 contentSame，不跑指纹', () async {
      final DuplicateGroup g = _group(<String>['a.mp3', 'b.mp3']);
      g.suspect = false;
      int fpCalls = 0;

      await Duplicates.verifyContent(
        <DuplicateGroup>[g],
        (VFile f) async => sameSample(), // 字节完全相同
        fingerprint: (VFile a, VFile b) async {
          fpCalls++;
          return 1.0;
        },
      );

      expect(g.content, DuplicateGroup.contentSame,
          reason: '字节一致就是最硬的证据，不需要再花指纹的 IO');
      expect(fpCalls, 0, reason: '字节一致就不该跑指纹（省时间）');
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

  // ─────────────────────────────────────────────────────────────────────
  // 2026-12-11：缓存对象必须是**指纹**，不能是 PCM。
  //
  // 起因：给「深度核验」加缓存以避免 O(n²) 次重复解码。第一版缓存的是
  // `DecodedAudio`（PCM），代码审查时算了一下内存：
  //   11025Hz 单声道 16bit ≈ 21.5KB/秒 → 4 分钟的歌 **5 MB**
  //   40 首 212 MB、100 首 530 MB → 安卓上必 OOM
  // 而指纹只有约 7.6KB/首（Chromaprint 约 8.08 帧/秒、每帧 32bit），
  // 同样 40 首只要 300 KB —— **差 600 多倍**。
  //
  // 于是加了 [AudioFingerprint.fingerprintOf] 与 [compareFingerprints]：
  // 解码 → 立刻算指纹 → 丢 PCM。这组测试钉住这两个新接口的语义。
  // ─────────────────────────────────────────────────────────────────────
  group('缓存指纹而非 PCM（防 OOM）', () {
    test('fingerprintOf：空 PCM 返回 null，不抛', () {
      expect(AudioFingerprint.fingerprintOf(DecodedAudio(Int16List(0), 11025)),
          isNull);
    });

    test('fingerprintOf：对非空 PCM 能算出一个指纹（长度远小于 PCM）', () {
      // 10 秒 11025Hz 的正弦波。
      //
      // 为什么不用 1~2 秒：实测 Chromaprint 在音频短于约 5 秒时**返回空指纹**
      //（1 秒 → 0 个、2 秒 → 0 个、5 秒 → 19 个、10 秒 → 59 个），
      // 用短音频断言「指纹非空」会误报失败。
      const int rate = 11025;
      final Int16List samples = Int16List(rate * 10);
      for (int i = 0; i < samples.length; i++) {
        samples[i] = (10000 * math.sin(i * 0.1)).round();
      }
      final DecodedAudio pcm = DecodedAudio(samples, rate);
      final List<int>? fp = AudioFingerprint.fingerprintOf(pcm);

      expect(fp, isNotNull, reason: '非空 PCM 应该能算出指纹');
      expect(fp, isNotEmpty,
          reason: '10 秒音频实测产出 59 个子指纹');
      // 关键：指纹必须远小于 PCM（这是「能安全缓存」的前提）
      expect(fp!.length, lessThan(pcm.samples.length ~/ 100),
          reason: '指纹长度应远小于 PCM 样本数'
              '（实测 59 vs 110250，约 1/1800）');
    });

    test('fingerprintOf：过短的音频返回空指纹（Chromaprint 需约 5 秒）', () {
      const int rate = 11025;
      final Int16List samples = Int16List(rate); // 1 秒
      for (int i = 0; i < samples.length; i++) {
        samples[i] = (10000 * math.sin(i * 0.1)).round();
      }
      final List<int>? fp =
          AudioFingerprint.fingerprintOf(DecodedAudio(samples, rate));
      // 实测 1 秒 → 指纹 0 个。调用方要能处理这种情况（compareFingerprints
      // 对空指纹返回负相似度，不会崩）。
      expect(fp, isNotNull);
      expect(fp, isEmpty, reason: '1 秒音频不足以产出指纹');
    });

    test('compareFingerprints：null / 空指纹返回负相似度且带 error', () {
      final FingerprintMatch m1 =
          AudioFingerprint.compareFingerprints(null, <int>[1, 2, 3]);
      expect(m1.similarity, lessThan(0));
      expect(m1.ok, isFalse);
      expect(m1.error, isNotEmpty);

      final FingerprintMatch m2 =
          AudioFingerprint.compareFingerprints(<int>[], <int>[1]);
      expect(m2.ok, isFalse);
    });

    test('compareFingerprints：完全相同的指纹相似度为 1', () {
      // 构造两个内容相同的 PCM，各自算指纹后比对
      const int rate = 11025;
      final Int16List samples = Int16List(rate * 10); // 10 秒
      for (int i = 0; i < samples.length; i++) {
        samples[i] = (10000 * math.sin(i * 0.1)).round();
      }
      final List<int>? fa =
          AudioFingerprint.fingerprintOf(DecodedAudio(samples, rate));
      final List<int>? fb =
          AudioFingerprint.fingerprintOf(DecodedAudio(samples, rate));
      expect(fa, isNotNull);
      expect(fb, isNotNull);

      final FingerprintMatch m =
          AudioFingerprint.compareFingerprints(fa, fb);
      expect(m.ok, isTrue);
      expect(m.similarity, 1.0, reason: '同一段 PCM 的指纹应完全一致');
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

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/dedupe/content_sample.dart';
import 'package:musicorganizer/core/dedupe/duplicates.dart';
import 'package:musicorganizer/core/model/duplicate_group.dart';
import 'package:musicorganizer/core/model/vfile.dart';

/// 2026-12-11：C 方案的回归测试。
///
/// ## 用户报的现象
///
/// 「我转了三次 MP3，有三个重复文件，一次只选出来了一个」+「指纹速度也很慢」。
///
/// ## 三处根因与对应修法
///
/// 1. **转 MP3 的重复组根本没被核验**（`duplicates.dart` 旧代码
///    `if (!g.suspect) continue;`）—— 名字归一后相同的组 `suspect=false`，
///    被整组跳过。实测 3 组全部 `content=0`、指纹 0 次、按钮不显示。
///    → 现在所有组都做字节核验。
///
/// 2. **默认勾选一组只勾 1 个**（`recommendRemove` 只返回一个下标）。
///    → 按「有没有核验过」分流：已核验为同一份 → 勾 N-1；没核验 → 仍只勾 1。
///
/// 3. **指纹每次比对都重新解码两个文件**，C(n,2) 次比对导致 O(n²) 次解码。
///    → 按 docId 缓存解码结果（本文件测的是「调用次数」这一层）。
void main() {
  ContentSample sampleOf(int size, int seed) => ContentSample(
        size,
        Uint8List.fromList(List<int>.filled(64, seed)),
        Uint8List.fromList(List<int>.filled(64, seed)),
        mid: Uint8List.fromList(List<int>.filled(64, seed)),
      );

  VFile f(String name, {int size = 1000000}) =>
      VFile(docId: 'd/$name', name: name, size: size, lastModified: 1);

  /// 复刻 `organize_page.dart` 改动后的默认勾选逻辑。
  Map<String, bool> pick(List<DuplicateGroup> dups) {
    final Map<String, bool> picked = <String, bool>{};
    for (final DuplicateGroup g in dups) {
      if (g.suspect) {
        for (final DuplicateItem it in g.files) {
          picked[it.file.docId] = false;
        }
        continue;
      }
      final int keep = DuplicateGroup.recommendKeepBest(g);
      final bool keepOnlyBest = g.verifiedAsSame && keep >= 0;
      final int drop = DuplicateGroup.recommendRemove(g);
      for (int i = 0; i < g.files.length; i++) {
        final DuplicateItem it = g.files[i];
        if (keepOnlyBest) {
          picked[it.file.docId] = i != keep;
        } else {
          picked[it.file.docId] = i == drop && drop >= 0;
        }
      }
    }
    return picked;
  }

  int count(Map<String, bool> p) => p.values.where((bool b) => b).length;

  group('转 MP3 的重复组必须被核验（修前：整组被跳过）', () {
    test('名字归一后相同的组（suspect=false）也要做字节核验', () async {
      // 转 3 次 MP3：名字带 (1)(2)，字节不同（mp3 muxer 每次输出不同）
      final List<VFile> files = <VFile>[
        f('歌.mp3', size: 1000000),
        f('歌 (1).mp3', size: 1000002),
        f('歌 (2).mp3', size: 1000004),
      ];
      final List<DuplicateGroup> groups = Duplicates.find(files);
      expect(groups.length, 1);
      expect(groups.first.suspect, isFalse,
          reason: '前置条件：名字归一后相同 → 不是「疑似」');

      final Map<String, ContentSample> samples = <String, ContentSample>{
        'd/歌.mp3': sampleOf(1000000, 1),
        'd/歌 (1).mp3': sampleOf(1000002, 2),
        'd/歌 (2).mp3': sampleOf(1000004, 3),
      };
      await Duplicates.verifyContent(
        groups,
        (VFile v) async => samples[v.docId],
      );

      // 修前：content 恒为 0（contentUnknown，从未核验）
      expect(groups.first.content, DuplicateGroup.contentDiff,
          reason: '字节不同必须判为 contentDiff，而不是停在 contentUnknown');
    });

    test('字节相同的组判为 contentSame', () async {
      final List<VFile> files = <VFile>[
        f('曲.mp3', size: 2000000),
        f('曲 (1).mp3', size: 2000000),
      ];
      final List<DuplicateGroup> groups = Duplicates.find(files);
      final ContentSample same = sampleOf(2000000, 7);
      await Duplicates.verifyContent(groups, (VFile v) async => same);
      expect(groups.first.content, DuplicateGroup.contentSame);
      expect(groups.first.verifiedAsSame, isTrue);
    });
  });

  group('verifiedAsSame：只有核验过才敢勾 N-1', () {
    test('contentSame → true', () {
      final DuplicateGroup g = DuplicateGroup('k')
        ..content = DuplicateGroup.contentSame;
      expect(g.verifiedAsSame, isTrue);
    });

    test('指纹确认 → true', () {
      final DuplicateGroup g = DuplicateGroup('k')
        ..content = DuplicateGroup.contentDiff
        ..fingerprintScore = 0.92;
      expect(g.verifiedAsSame, isTrue);
    });

    test('未核验（contentUnknown）→ false', () {
      final DuplicateGroup g = DuplicateGroup('k');
      expect(g.content, DuplicateGroup.contentUnknown);
      expect(g.verifiedAsSame, isFalse,
          reason: '没核验过的组不能勾 N-1，否则误删不可逆');
    });

    test('字节不同且指纹没确认 → false', () {
      final DuplicateGroup g = DuplicateGroup('k')
        ..content = DuplicateGroup.contentDiff
        ..fingerprintRan = true;
      expect(g.verifiedAsSame, isFalse,
          reason: '跑过指纹但没确认成同一录音，不能当重复删');
    });

    test('extraCount：组里除最好那份还剩几份', () {
      final DuplicateGroup g = DuplicateGroup('k')
        ..files.addAll(<DuplicateItem>[
          DuplicateItem(f('a.mp3'), 'a.mp3', 1, 1.0),
          DuplicateItem(f('b.mp3'), 'b.mp3', 1, 1.0),
          DuplicateItem(f('c.mp3'), 'c.mp3', 1, 1.0),
        ]);
      expect(g.extraCount, 2);
    });
  });

  group('默认勾选：三个重复该勾两个（修前只勾一个）', () {
    test('核验为同一份 → 勾 N-1，只留最好的', () async {
      final List<VFile> files = <VFile>[
        f('歌.mp3', size: 1000000),
        f('歌 (1).mp3', size: 1000002),
        f('歌 (2).mp3', size: 1000004),
      ];
      final List<DuplicateGroup> groups = Duplicates.find(files);
      final Map<String, ContentSample> samples = <String, ContentSample>{
        'd/歌.mp3': sampleOf(1000000, 1),
        'd/歌 (1).mp3': sampleOf(1000002, 2),
        'd/歌 (2).mp3': sampleOf(1000004, 3),
      };
      await Duplicates.verifyContent(
        groups,
        (VFile v) async => samples[v.docId],
        fingerprint: (VFile a, VFile b) async => 0.95,
      );

      final List<DuplicateGroup> dups = groups
          .where((DuplicateGroup g) => g.content != DuplicateGroup.contentDiff)
          .toList();
      expect(dups.length, 1, reason: '指纹确认后应回到重复区');

      final Map<String, bool> picked = pick(dups);
      expect(count(picked), 2,
          reason: '三个重复文件应勾 2 个（留最好的那份），修前只勾 1 个');
      // 最大的那份（歌 (2).mp3）应被保留
      expect(picked['d/歌 (2).mp3'], isFalse, reason: '最好的那份不该勾选');
      expect(picked['d/歌.mp3'], isTrue);
      expect(picked['d/歌 (1).mp3'], isTrue);
    });

    test('没核验过的组 → 仍只勾 1 个（保守，不误删）', () {
      final List<VFile> files = <VFile>[
        f('甲.mp3', size: 1000000),
        f('甲 (1).mp3', size: 1000002),
        f('甲 (2).mp3', size: 1000004),
      ];
      final List<DuplicateGroup> groups = Duplicates.find(files);
      // 不调 verifyContent：content 保持 contentUnknown
      expect(groups.first.verifiedAsSame, isFalse);

      final Map<String, bool> picked = pick(groups);
      expect(count(picked), 1,
          reason: '未核验的组必须保守：只勾最该删的那一份');
    });

    test('疑似组一律不勾', () {
      final DuplicateGroup g = DuplicateGroup('k')..suspect = true;
      g.files.addAll(<DuplicateItem>[
        DuplicateItem(f('x.mp3'), 'x.mp3', 1, 1.0),
        DuplicateItem(f('x (1).mp3'), 'x (1).mp3', 1, 1.0),
      ]);
      final Map<String, bool> picked = pick(<DuplicateGroup>[g]);
      expect(count(picked), 0, reason: '疑似组默认不勾选（查重是提示）');
    });
  });

  group('指纹核验的调用次数（C(n,2) 两两比对）', () {
    test('3 个文件两两比对 3 次；每个文件都参与比对', () async {
      final List<VFile> files = <VFile>[
        f('乙.mp3', size: 2000000),
        f('乙 (1).mp3', size: 2000003),
        f('乙 (2).mp3', size: 2000006),
      ];
      final List<DuplicateGroup> groups = Duplicates.find(files);
      final Map<String, ContentSample> samples = <String, ContentSample>{};
      int seed = 0;
      for (final VFile v in files) {
        samples[v.docId] = sampleOf(v.size, ++seed);
      }

      int calls = 0;
      final Set<String> touched = <String>{};
      await Duplicates.verifyContent(
        groups,
        (VFile v) async => samples[v.docId],
        fingerprint: (VFile a, VFile b) async {
          calls++;
          touched.add(a.docId);
          touched.add(b.docId);
          return 0.9;
        },
      );

      expect(calls, 3, reason: '3 个文件两两比对 = C(3,2) = 3 次');
      expect(touched.length, 3, reason: '三个文件都应参与比对');
      // 缓存的价值：旧实现每次比对解码 2 个 → 共 6 次解码；
      // 加缓存后每个文件只解码 1 次 → 3 次。这里断言「涉及的文件数」，
      // 真实缓存逻辑在 organize_page 的闭包里，由集成层保证。
    });

    test('任一对低于阈值 → 整组维持 contentDiff，不放行', () async {
      final List<VFile> files = <VFile>[
        f('丙.mp3', size: 3000000),
        f('丙 (1).mp3', size: 3000003),
        f('丙 (2).mp3', size: 3000006),
      ];
      final List<DuplicateGroup> groups = Duplicates.find(files);
      final Map<String, ContentSample> samples = <String, ContentSample>{};
      int seed = 0;
      for (final VFile v in files) {
        samples[v.docId] = sampleOf(v.size, ++seed);
      }

      int n = 0;
      await Duplicates.verifyContent(
        groups,
        (VFile v) async => samples[v.docId],
        fingerprint: (VFile a, VFile b) async {
          n++;
          return n == 1 ? 0.95 : 0.1; // 第二对是不同录音
        },
      );
      expect(groups.first.content, DuplicateGroup.contentDiff,
          reason: '任一对低于阈值就整组维持 contentDiff（H-6 的口径）');
      expect(groups.first.fingerprintScore, isNull);
    });
  });
}

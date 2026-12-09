import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/match/text_util.dart';
import 'package:musicorganizer/core/source/offer_score.dart';

/// 标题装饰剥离（2026-12-08 新增）的回归测试。
///
/// ## 这条改动在解决什么
///
/// 实测（修复前）：
/// - `Song (feat. X)` 与 `Song` 的相似度只有 **0.867**
/// - `Song (Live)` 与 `Song` 是 **0.880**
/// - `Song 伴奏` 与 `Song` 是 **0.933**
///
/// 这些「合作艺人」与「版本标记」不属于歌名本体，却把分数拉低了。
/// 剥离后都到 **1.000**，只比较歌名本体。
///
/// ## 为什么剥离不会漏掉版本差异
///
/// `offerScore` 里 **`isVariant` 先判**：候选带版本词而本地不带，直接否决。
/// 剥离只影响「两边版本标记一致」时的标题相似度。这个先后顺序有测试钉住。
void main() {
  group('stripTitleDecorations 剥离装饰', () {
    test('合作艺人标记被剥离', () {
      const Map<String, String> cases = <String, String>{
        'Song (feat. X)': 'Song',
        'Song feat. X': 'Song',
        'Song ft. X': 'Song',
        'Song featuring X': 'Song',
        'Song (feat. A & B)': 'Song',
      };
      for (final MapEntry<String, String> e in cases.entries) {
        expect(TextUtil.stripTitleDecorations(e.key), e.value,
            reason: '「${e.key}」应剥离成「${e.value}」');
      }
    });

    test('版本标记被剥离', () {
      const Map<String, String> cases = <String, String>{
        'Song (Live)': 'Song',
        'Song (Remix)': 'Song',
        'Song (Instrumental)': 'Song',
        'Song (Acoustic)': 'Song',
        'Song 伴奏': 'Song',
        '歌曲（伴奏）': '歌曲',
        '歌曲（现场版）': '歌曲',
        'Song (Live at Wembley)': 'Song',
      };
      for (final MapEntry<String, String> e in cases.entries) {
        expect(TextUtil.stripTitleDecorations(e.key), e.value,
            reason: '「${e.key}」应剥离成「${e.value}」');
      }
    });

    test('普通歌名不被误伤（关键反证）', () {
      // 这些歌名里含 live / love / 版本词形态的片段，但不是版本标记。
      // 如果实现改成「含版本词就剥」，这里会红。
      const List<String> untouched = <String>[
        '晴天',
        'Live Forever',
        'Love Story',
        'Song of the Year',
        'Love (is all around)',
        'Yesterday Once More',
        '我们的爱',
        '海阔天空',
        'Heroes',
      ];
      for (final String s in untouched) {
        expect(TextUtil.stripTitleDecorations(s), s,
            reason: '「$s」是正常歌名，不该被改动');
      }
    });

    test('整个标题都是版本信息时退回原标题', () {
      // 极端情况：剥完变空。若返回空串，两首不同的「伴奏」会被算成同一首。
      expect(TextUtil.stripTitleDecorations('伴奏'), isNotEmpty);
      expect(TextUtil.stripTitleDecorations('Live'), isNotEmpty);
    });

    test('空值与 null', () {
      expect(TextUtil.stripTitleDecorations(null), '');
      expect(TextUtil.stripTitleDecorations(''), '');
    });
  });

  group('剥离后标题相似度提升', () {
    test('feat / live / 伴奏 都到 1.000', () {
      const List<List<String>> pairs = <List<String>>[
        <String>['Song (feat. X)', 'Song'],
        <String>['Song (Live)', 'Song'],
        <String>['Song 伴奏', 'Song'],
      ];
      for (final List<String> p in pairs) {
        final double s = TextUtil.smartSimilarity(
          TextUtil.normCompareForMatch(p[0]),
          TextUtil.normCompareForMatch(p[1]),
        );
        expect(s, greaterThanOrEqualTo(0.99),
            reason: '「${p[0]}」与「${p[1]}」剥离后应视为同一标题，实际 $s');
      }
    });
  });

  group('版本标记提取', () {
    test('能提出 live / 伴奏 / remix', () {
      expect(TextUtil.extractVersionTags('Song (Live)'), contains('live'));
      expect(TextUtil.extractVersionTags('Song 伴奏'), contains('伴奏'));
      expect(TextUtil.extractVersionTags('Song (Remix)'), contains('remix'));
    });

    test('普通歌名没有版本标记', () {
      expect(TextUtil.extractVersionTags('晴天'), isEmpty);
      expect(TextUtil.extractVersionTags('Love Story'), isEmpty);
    });
  });

  group('offerScore 的版本否决顺序（不能被剥离削弱）', () {
    test('候选带 live、本地不带 → 仍然否决', () {
      final OfferScore r = scoreDetail(
        localTitle: 'Song',
        localArtist: 'Artist',
        localDuration: 200,
        candidateTitle: 'Song (Live)',
        candidateArtist: 'Artist',
        candidateDuration: 200,
        source: 'netease',
        chinese: false,
      );
      expect(r.rejected, isTrue,
          reason: '剥离只用于算相似度，不能绕过 isVariant 的版本否决');
    });

    test('候选带伴奏、本地不带 → 仍然否决', () {
      final OfferScore r = scoreDetail(
        localTitle: 'Song',
        localArtist: 'Artist',
        localDuration: 200,
        candidateTitle: 'Song 伴奏',
        candidateArtist: 'Artist',
        candidateDuration: 200,
        source: 'netease',
        chinese: false,
      );
      expect(r.rejected, isTrue);
    });

    test('两边都带 live → 不算变体，正常打分', () {
      final OfferScore r = scoreDetail(
        localTitle: 'Song (Live)',
        localArtist: 'Artist',
        localDuration: 200,
        candidateTitle: 'Song (Live)',
        candidateArtist: 'Artist',
        candidateDuration: 200,
        source: 'netease',
        chinese: false,
      );
      expect(r.rejected, isFalse, reason: r.reason);
    });
  });
}

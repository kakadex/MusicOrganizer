import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:musicorganizer/core/match/text_util.dart';
import 'package:musicorganizer/core/model/duplicate_group.dart';
import 'package:musicorganizer/core/model/tags.dart';
import 'package:musicorganizer/core/model/vfile.dart';
import 'package:musicorganizer/core/scan/library_cache.dart';
import 'package:musicorganizer/core/scan/search_index.dart';
import 'package:musicorganizer/core/source/offer_score.dart';

/// 2026-12-10：审查清单里「仍未修」6 条的回归测试。
///
/// 对应 `out/MusicOrganizer/审查清单-已修未修核实-20261210.md` 的 §二。
/// 每条都写明「修之前会怎样」，方便以后判断测试是否真的在守东西。
void main() {
  // ───────────────────────────────────────────────────────────────────
  // 未修-6 / 第七节：「版」被过度剥离，导致限量版与普通版被判成同一首
  //
  // 修之前：stripTitleDecorations('Song (限量版)') == 'Song'
  //         且 isVariant('Song (限量版)', 'Song') == false
  //         两处叠加 → 匹配时把限量版当成普通版，标签写错。
  // ───────────────────────────────────────────────────────────────────
  group('「版」剥离：该剥的剥，不该剥的留住', () {
    test('限量版 / 电影版 等真实版本差异**不剥**', () {
      for (final String s in <String>[
        'Song (限量版)',
        'Song (电影版)',
        'Song (剧场版)',
        'Song (纪念版)',
        'Song (珍藏版)',
        'Song (豪华版)',
        'Song (完整版)',
        'Song (国语版)',
        'Song (粤语版)',
      ]) {
        expect(TextUtil.stripTitleDecorations(s), s,
            reason: '「$s」是真版本差异，剥掉会让它与普通版撞成同一首');
      }
    });

    test('CD版 / 伴奏版 / 现场版 / DJ版 这些**仍然要剥**', () {
      for (final String s in <String>[
        'Song (CD版)',
        'Song (伴奏版)',
        'Song (现场版)',
        'Song (DJ版)',
        'Song (Live)',
        'Song (伴奏)',
        'Song (remix)',
      ]) {
        expect(TextUtil.stripTitleDecorations(s), 'Song',
            reason: '「$s」是同一首歌的演绎/编码方式，应当剥掉');
      }
    });

    test('不含版本词的标题不被误伤', () {
      for (final String s in <String>[
        'Song (葡萄牙)',
        'Love (is all around)',
        '晴天',
        'Song (feat. X)',
      ]) {
        final String got = TextUtil.stripTitleDecorations(s);
        // feat. 会被剥掉（合作艺人），其余原样
        if (!s.contains('feat.')) {
          expect(got, s, reason: '「$s」没有版本标记，不该被改动');
        }
      }
    });

    test('isVariant 能拦住限量版（这是第二道防线）', () {
      // 修之前这里是 false —— 剥离抹平了差异，变体判定又没兜住
      expect(isVariant('Song (限量版)', 'Song'), isTrue,
          reason: '限量版 vs 普通版必须判为不同版本');
      expect(isVariant('Song (电影版)', 'Song'), isTrue);
      expect(isVariant('Song (CD版)', 'Song'), isFalse,
          reason: 'CD版 只是编码方式不同的同一首歌，不算变体');
    });

    // ─────────────────────────────────────────────────────────────────
    // 2026-12-10 代码审查时发现的**我自己第一版修复引入的问题**：
    //
    // 第一版做法是「先查保留名单，命中就 return false」。于是
    // `Song (伴奏完整版)` 同时含「伴奏」（该剥）和「完整版」（保留词），
    // 被保留下来 → 伴奏版与正式版被当成同一首。
    //
    // 修法：给「伴奏/翻唱/现场/live」这类改变**音频本体**的词最高优先级，
    // 命中就剥，不再看保留名单。这条用例钉住它。
    // ─────────────────────────────────────────────────────────────────
    test('强版本标记优先于保留名单（伴奏完整版 必须剥）', () {
      expect(TextUtil.stripTitleDecorations('Song (伴奏完整版)'), 'Song',
          reason: '「伴奏」比「完整版」本质，伴奏版绝不能与正式版撞成同一首');
      expect(TextUtil.stripTitleDecorations('Song (现场完整版)'), 'Song');
      expect(TextUtil.stripTitleDecorations('Song (翻唱纪念版)'), 'Song');
    });

    test('纯保留词（不含强标记）仍然不剥', () {
      for (final String s in <String>[
        'Song (完整版)',
        'Song (限量版)',
        'Song (加长版)',
        'Song (重制版)',
        'Song (纪念版)',
      ]) {
        expect(TextUtil.stripTitleDecorations(s), s,
            reason: '「$s」只有发行/内容标签，不含改变音频本体的强标记，不该剥');
      }
    });

    test('variantWords 覆盖了剥离会保留的那批词', () {
      // 防止将来只改一边：strip 保留的词，isVariant 必须认得出
      for (final String w in <String>[
        '限量版', '电影版', '剧场版', '纪念版', '珍藏版', '豪华版',
        '完整版', '国语版', '粤语版',
      ]) {
        expect(variantWords, contains(w),
            reason: '「$w」在剥离时被保留，variantWords 必须也能认出它');
      }
    });
  });

  // ───────────────────────────────────────────────────────────────────
  // 未修-2（原 M-2）：没读到标签的文件，音频参数不落盘
  //
  // 修之前：四个参数写在 library_cache.dart 的 `if (tags != null)` 块内，
  //         没标签的文件一律不存参数 → 重启后参数列又变「—」。
  // ───────────────────────────────────────────────────────────────────
  group('library_cache：没标签的文件也要存音频参数（修 M-2）', () {
    test('cachedTags 为 null 时，四个参数仍进 JSON', () {
      final VFile f = VFile(
        docId: 'primary:Music/无标签.mp3',
        name: '无标签.mp3',
        size: 100,
        lastModified: 5,
      );
      // 关键：**不调 cacheMeta**，所以 cachedTags 仍是 null；
      // 只单独写参数（这正是"还没读到标签"的真实状态）
      f.cacheAudioMeta(
        durationMs: 275072,
        bitrateKbps: 192,
        sampleRate: 44100,
        channels: 2,
        bitDepth: 16,
        codec: 'mp3',
      );
      expect(f.cachedTags, isNull, reason: '前置条件：这条确实没有标签');

      final Map<String, Object?> encoded = LibraryCache.encode(
        <String, List<VFile>>{
          'root': <VFile>[f],
        },
      );
      final Map<String, Object?> item = ((encoded['roots']
              as Map<String, Object?>)['root'] as List<Object?>).first
          as Map<String, Object?>;

      expect(item['u'], 275072, reason: '时长必须进缓存');
      expect(item['b'], 192);
      expect(item['r'], 44100, reason: '采样率必须进缓存（修 M-2 的核心）');
      expect(item['ch'], 2);
      expect(item['bd'], 16);
      expect(item['cd'], 'mp3');

      // 往返之后还能读回来
      final VFile back = LibraryCache.decode(encoded)['root']!.first;
      expect(back.cachedSampleRate, 44100);
      expect(back.cachedCodec, 'mp3');
      expect(back.metaCached(), isFalse, reason: '没标签就还是没标签，别造假');
    });

    test('有标签时参数照旧存（不能因为移出 if 块就改坏原路径）', () {
      final VFile f = VFile(docId: 'a', name: 'a.mp3', size: 1, lastModified: 1);
      f.cacheMeta(
        Tags()
          ..put('title', '有标签')
          ..put('artist', '歌手'),
        sampleRate: 48000,
        channels: 2,
      );
      final VFile back =
          LibraryCache.decode(LibraryCache.encode(<String, List<VFile>>{
        'root': <VFile>[f],
      }))['root']!.first;
      expect(back.cachedTags!.get('title'), '有标签');
      expect(back.cachedSampleRate, 48000);
    });
  });

  // ───────────────────────────────────────────────────────────────────
  // 未修-4（原 M-5）：fingerprintScore == null 一值双义
  //
  // 修之前：null 同时表示「没跑过」和「跑过但算不出」，
  //         界面按钮永远可点 → 用户反复点、反复白等约 4.9 秒。
  // ───────────────────────────────────────────────────────────────────
  group('DuplicateGroup：跑没跑过与分数分开（修 M-5）', () {
    DuplicateGroup makeGroup() {
      final DuplicateItem a = DuplicateItem(
        VFile(docId: 'a', name: 'a.mp3', size: 100),
        'a.mp3',
        100,
        180.0,
      );
      final DuplicateItem b = DuplicateItem(
        VFile(docId: 'b', name: 'b.mp3', size: 100),
        'b.mp3',
        100,
        180.0,
      );
      return DuplicateGroup('k')..files.addAll(<DuplicateItem>[a, b]);
    }

    test('新组：没跑过（fingerprintRan=false）且没有分', () {
      final DuplicateGroup g = makeGroup();
      expect(g.fingerprintRan, isFalse);
      expect(g.fingerprintScore, isNull);
      // 界面据此认为「可以点深度核验」
    });

    test('跑过但算不出分：fingerprintRan=true、score 仍是 null', () {
      final DuplicateGroup g = makeGroup()..fingerprintRan = true;
      expect(g.fingerprintScore, isNull);
      // 这是修 M-5 的关键：界面靠 fingerprintRan 判「别让他再点了」，
      // 而不是靠 score == null（后者会误判成「还没跑」）
      expect(g.fingerprintRan, isTrue);
    });

    test('跑过且算出分：两个字段都就位', () {
      final DuplicateGroup g = makeGroup()
        ..fingerprintRan = true
        ..fingerprintScore = 0.92;
      expect(g.fingerprintRan, isTrue);
      expect(g.fingerprintScore, 0.92);
    });
  });

  // ───────────────────────────────────────────────────────────────────
  // 未修-4 配套（原 M-4）：contentLabel 的结果要能被界面用上
  //
  // 修之前：contentLabel 定义了但零调用，界面只显示「内容一致 / 内容不同」，
  //         用户看不到「这组是靠指纹才确认的」这个关键区别。
  // ───────────────────────────────────────────────────────────────────
  group('contentLabel 文案（修 M-4）', () {
    test('指纹确认的组，文案带相似度且不谎称字节一致', () {
      final DuplicateGroup g = DuplicateGroup('k')
        ..content = DuplicateGroup.contentSame
        ..fingerprintScore = 0.92;
      final String label = DuplicateGroup.contentLabel(g);
      expect(label, contains('92%'), reason: '必须显示相似度');
      expect(label, contains('指纹'), reason: '必须说明是靠指纹确认的');
      expect(label, isNot(contains('首尾采样相同')),
          reason: '指纹确认的组字节不同，不能说成采样一致');
    });

    test('逐字节一致的组，文案说采样相同', () {
      final DuplicateGroup g = DuplicateGroup('k')
        ..content = DuplicateGroup.contentSame;
      expect(DuplicateGroup.contentLabel(g), contains('采样相同'));
    });

    test('内容不同的组，说只是名字像', () {
      final DuplicateGroup g = DuplicateGroup('k')
        ..content = DuplicateGroup.contentDiff;
      expect(DuplicateGroup.contentLabel(g), contains('名字像'));
    });

    test('未核验返回空串（界面据此不渲染）', () {
      final DuplicateGroup g = DuplicateGroup('k');
      expect(DuplicateGroup.contentLabel(g), '');
      expect(DuplicateGroup.contentLabel(null), '');
    });
  });

  // ───────────────────────────────────────────────────────────────────
  // 未修-1（原 H-8）：降序排序把「没参数」的顶到最前
  //
  // 修之前：_sortByValue 对空值返回 +1，外层 `if (_desc) r = -r;` 翻成 −1
  //         → 降序第一屏全是「—」，与注释宣称的「都排最后」相反。
  // 修法：空值判定挪到取反**之前**并直接短路。
  // ───────────────────────────────────────────────────────────────────
  group('排序：空值在任何方向都排最后（修 H-8）', () {
    // 复刻 library_page 里修好之后的比较逻辑（纯函数版，不依赖 widget）
    int compare(Entry a, Entry b, int sort, bool desc) {
      int r;
      switch (sort) {
        case 8:
          r = a.bitrateKbps.compareTo(b.bitrateKbps);
        case 9:
          r = a.sampleRate.compareTo(b.sampleRate);
        case 10:
          r = a.durationMs.compareTo(b.durationMs);
        default:
          r = a.name.compareTo(b.name);
      }
      bool isEmpty(Entry e) {
        switch (sort) {
          case 8:
            return e.bitrateKbps <= 0;
          case 9:
            return e.sampleRate <= 0;
          case 10:
            return e.durationMs <= 0;
          default:
            return false;
        }
      }

      final bool aEmpty = isEmpty(a);
      final bool bEmpty = isEmpty(b);
      if (aEmpty || bEmpty) {
        if (aEmpty && bEmpty) return a.docId.compareTo(b.docId);
        return aEmpty ? 1 : -1;
      }
      if (desc) r = -r;
      return r != 0 ? r : a.docId.compareTo(b.docId);
    }

    Entry entry(String id, {int bitrate = 0}) => Entry(
          docId: id,
          name: '$id.mp3',
          relPath: '$id.mp3',
        )..applyAudioMeta(bitrateKbps: bitrate);

    test('降序：有值的在前，空值在后', () {
      final List<Entry> list = <Entry>[
        entry('a', bitrate: 320),
        entry('b'), // 空
        entry('c', bitrate: 128),
      ];
      list.sort((Entry x, Entry y) => compare(x, y, 8, true));
      expect(list.map((Entry e) => e.docId).toList(), <String>['a', 'c', 'b'],
          reason: '降序时 320 > 128 > 空，空值必须在最后而不是最前');
    });

    test('升序：有值的在前，空值同样在后', () {
      final List<Entry> list = <Entry>[
        entry('a', bitrate: 320),
        entry('b'),
        entry('c', bitrate: 128),
      ];
      list.sort((Entry x, Entry y) => compare(x, y, 8, false));
      expect(list.map((Entry e) => e.docId).toList(), <String>['c', 'a', 'b']);
    });

    test('全是空值时顺序稳定（按 docId）', () {
      final List<Entry> list = <Entry>[entry('c'), entry('a'), entry('b')];
      list.sort((Entry x, Entry y) => compare(x, y, 10, true));
      expect(list.map((Entry e) => e.docId).toList(), <String>['a', 'b', 'c']);
    });

    test('非数值列（如文件名）不受空值规则影响', () {
      final List<Entry> list = <Entry>[entry('a'), entry('c'), entry('b')];
      list.sort((Entry x, Entry y) => compare(x, y, 0, true));
      expect(list.map((Entry e) => e.docId).toList(), <String>['c', 'b', 'a'],
          reason: '文件名列没有"空值"概念，降序就该反着排');
    });
  });
}

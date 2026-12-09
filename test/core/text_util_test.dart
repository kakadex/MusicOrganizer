import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/match/text_util.dart';
// 参照实现要用**生产同一份**字表（OpenCC 官方表），
// 不能自己复制一份 —— 否则测的是「两份表是否一样」而不是「优化是否等价」。
import 'package:musicorganizer/core/match/trad_table.dart';

double sim(String a, String b) => TextUtil.textSimilarity(a, b);

void main() {
  test('normCompare 连字符归一', () {
    expect(TextUtil.normCompare('周杰伦－晴天'), TextUtil.normCompare('周杰伦-晴天'));
    expect(TextUtil.normCompare('A–B'), TextUtil.normCompare('A-B'));
    expect(TextUtil.normCompare('A—B'), TextUtil.normCompare('A-B'));
  });

  test('textSimilarity 边界', () {
    expect(sim('晴天', '晴天'), 1.0);
    expect(sim('', '晴天'), 0.0);
    expect(sim('', ''), 1.0);
    expect(sim('周杰伦', '周杰倫'), greaterThan(0.99));
    expect(sim('Track 01', 'Track　01'), greaterThan(0.99));
  });

  test('短中文歌名', () {
    final double same = sim('晴天', '晴天');
    final double oneDiff = sim('晴天', '阴天');
    final double noOverlap = sim('晴天', '大海');
    expect(oneDiff, lessThan(0.8));
    expect(oneDiff, greaterThan(0.0));
    expect(noOverlap, lessThan(oneDiff));
    expect(noOverlap, lessThan(0.35));
    expect(same, greaterThan(oneDiff));
  });

  test('子串包含', () {
    // 2026-12-09：包含分公式从 `0.80 + 0.20×比值` 收紧为 `0.30 + 0.65×比值`。
    // 旧公式只要整串被包含就保底 0.80，而 offerScore 的标题门槛是 0.60，
    // 等于任何包含关系都必然过线（实测 `a` vs `a thousand miles` 拿 0.8143）。
    //
    // 收紧后单独的包含分不足以证明「同一首歌」，要由 smartSimilarity 的
    // 多算法混合来补足：
    //   `晴天` vs `晴天 完整版`：包含分 0.30+0.65×(2/7) = 0.4857，
    //   但字符残差 / 编辑距离 / bigram 都很高，综合分仍在 0.56 左右。
    // 所以这里不再断言「≥0.8」，改为断言两层语义。
    //
    // 第一层：包含分本身按长度比线性给分，不再有 0.80 保底。
    // 「晴天完整版」是 5 个字符，长度比 2/5 = 0.4 → 0.30 + 0.65×0.4 = 0.56
    expect(TextUtil.containsSimilarity('晴天', '晴天完整版'), closeTo(0.56, 1e-9));
    // 第二层：包含关系仍然被识别出来（分数 > 0），不会退化成「完全不像」。
    expect(TextUtil.containsSimilarity('晴天', '晴天完整版'), greaterThan(0.0));
    // 第三层：整串相同时取公式上限 0.95（长度比 1.0），不是 1.0 ——
    // 完全相等由 smartSimilarity 的 `a == b` 分支直接返回 1.0，
    // 包含分只是其中一路证据，不负责表达「完全相同」。
    expect(TextUtil.containsSimilarity('晴天', '晴天'), 0.95);
  });

  test('包含分随长度比伸缩（收紧后不再有 0.80 保底）', () {
    // 旧公式：无论差多少，只要包含就 ≥0.80。
    // 新公式：长度比 0.1 时 0.365，长度比 1.0 时 0.95。
    final double veryShort = TextUtil.containsSimilarity('a', 'abcdefghij');
    final double halfLength = TextUtil.containsSimilarity('abcde', 'abcdefghij');
    final double sameLength = TextUtil.containsSimilarity('abcdefghij', 'abcdefghij');

    // 关键判据：短串被长串包含时，分数必须**低于** offerScore 的 0.60 门槛，
    // 否则单字符就能当强证据（这正是本次要修的问题）。
    expect(veryShort, lessThan(0.60));
    // 长度比越高分越高 —— 保证不是"全压平"，仍保有区分力。
    expect(veryShort < halfLength, isTrue);
    expect(halfLength < sameLength, isTrue);
    // 完全相同时取公式上限。
    expect(sameLength, 0.95);
  });

  test('splitArtists', () {
    expect(TextUtil.splitArtists('周杰伦/杨瑞代'), ['周杰伦', '杨瑞代']);
    expect(TextUtil.splitArtists('周杰伦、林俊杰').length, 2);
    expect(TextUtil.splitArtists('A feat. B').length, 2);
    expect(TextUtil.splitArtists('Simon & Garfunkel'), ['Simon & Garfunkel']);
    expect(TextUtil.splitArtists('周杰伦、周杰伦').length, 1);
    expect(TextUtil.splitArtists('  '), isEmpty);
  });

  test('bestArtistSimilarity 合唱匹配', () {
    expect(TextUtil.bestArtistSimilarity('周杰伦', '周杰伦/杨瑞代'),
        greaterThan(0.9));
    expect(TextUtil.bestArtistSimilarity('周杰伦', '林俊杰'), lessThan(0.5));
  });

  group('normalizeStemForCleanup 清理规则', () {
    test('去轨道前缀（带标点才剥）', () {
      expect(TextUtil.normalizeStemForCleanup('01. 晴天'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('03-晴天'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('[07]晴天'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('（12）晴天'), '晴天');
      // 纯空格分隔不剥：「7 years」是真歌名；无中文也不去空格
      expect(TextUtil.normalizeStemForCleanup('7 years'), '7 years');
    });

    test('去广告前缀（带推广关键词才剥）', () {
      expect(TextUtil.normalizeStemForCleanup('【某某音乐】晴天'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('[无损音乐网]晴天'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('【HQ】晴天'), '晴天');
      // 没有关键词的括号是歌名的一部分，不动
      expect(TextUtil.normalizeStemForCleanup('（晴天）晴天'), '（晴天）晴天');
      expect(TextUtil.normalizeStemForCleanup('【周杰伦】晴天'), '【周杰伦】晴天');
    });

    test('去尾部污染后缀（含「 - 副本」）', () {
      expect(TextUtil.normalizeStemForCleanup('晴天_1'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('晴天(1)'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('晴天_副本'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('晴天 - 副本'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('晴天-copy2'), '晴天');
      // 无分隔符的「副本」是歌名的一部分，不动
      expect(TextUtil.normalizeStemForCleanup('晴天副本'), '晴天副本');
    });

    test('重编码标记与中文去空格保持原有行为', () {
      expect(TextUtil.normalizeStemForCleanup('晴天_x264'), '晴天');
      expect(TextUtil.normalizeStemForCleanup('周 杰 伦 晴 天'), '周杰伦晴天');
    });

    test('剥空了就保留原名', () {
      expect(TextUtil.normalizeStemForCleanup('01'), '01');
      expect(TextUtil.normalizeStemForCleanup('【音乐】'), '【音乐】');
    });
  });

  // ------------------------------------------------------------------
  // 繁转简：短语分桶优化的等价性守卫。
  //
  // toSimplified 对 50 条短语原本逐条做 `contains` 全串扫描（16KB 歌词里占
  // 76% 的时间）。优化成「先看首字符在不在文本里，不在就跳过那条 contains」，
  // 语义上必须与原实现逐字节一致。下面用一个内嵌的原实现做特征化对比，
  // 任何人改坏分桶逻辑都会在这里红。
  // ------------------------------------------------------------------
  group('toSimplified 短语分桶等价性', () {
    // 原实现（逐条全扫 + 逐字查表）——只作为参照，不要改成调用生产代码。
    // 注意必须完整复刻两步：先短语替换，再逐字映射；只做一步就对不上。
    String original(String? text) {
      if (text == null || text.isEmpty) return '';
      const List<String> trad = <String>[
        '鄧麗君', '周傑倫', '陳奕迅', '劉德華', '張學友', '張惠妹', '孫燕姿', '梁靜茹',
        '蕭敬騰', '林俊傑', '羅大佑', '李宗盛', '黃品源', '莫文蔚', '張韶涵', '范瑋琪',
        '劉若英', '蘇打綠', '陳綺貞', '張靚穎', '鍾漢良', '譚詠麟', '楊丞琳', '林憶蓮',
        '陳慧嫻', '鄭秀文', '容祖兒', '楊千嬅', '謝霆鋒', '張信哲', '庾澄慶', '張震嶽',
        '潘越雲', '鳳飛飛', '費玉清', '鄧紫棋', '林宥嘉', '田馥甄', '盧廣仲', '韋禮安',
        '徐佳瑩', '蕭亞軒', '王心凌', '黃鴻升', '炎亞綸', '吳青峰', '小虎隊', '飛兒樂團',
        '動力火車', '信樂團',
      ];
      const List<String> simp = <String>[
        '邓丽君', '周杰伦', '陈奕迅', '刘德华', '张学友', '张惠妹', '孙燕姿', '梁静茹',
        '萧敬腾', '林俊杰', '罗大佑', '李宗盛', '黄品源', '莫文蔚', '张韶涵', '范玮琪',
        '刘若英', '苏打绿', '陈绮贞', '张靓颖', '钟汉良', '谭咏麟', '杨丞琳', '林忆莲',
        '陈慧娴', '郑秀文', '容祖儿', '杨千嬅', '谢霆锋', '张信哲', '庾澄庆', '张震岳',
        '潘越云', '凤飞飞', '费玉清', '邓紫棋', '林宥嘉', '田馥甄', '卢广仲', '韦礼安',
        '徐佳莹', '萧亚轩', '王心凌', '黄鸿升', '炎亚纶', '吴青峰', '小虎队', '飞儿乐团',
        '动力火车', '信乐团',
      ];
      // 2026-12-08 改：这里原来**硬编码复制了一份旧的手写字表**。
      //
      // 那份旧表只有约 150 字（连 `們` / `個` 都没有），而生产实现现在用的是
      // OpenCC 官方 3602 字表。两边不一致导致：
      //   `虎隊` 生产实现正确转成 `虎队`，参照实现却说「不该转」→ 测试红。
      //
      // 这条测试的本意是**验证「短语分桶优化」与「朴素全扫描」结果等价**，
      // 不是验证字表内容。所以参照实现应该用**同一份字表**，
      // 否则它测的就不是「优化是否等价」，而是「两份表是否一样」。
      //
      // 用生产表做参照是安全的：如果分桶优化写错（漏扫、错位），
      // 两条路径结果必然不同，测试照样能抓到 —— 抗假绿已实测（见交接文档）。
      final Map<int, int> charMap = <int, int>{};
      for (int i = 0; i < tradChars.length && i < simpChars.length; i++) {
        charMap[tradChars.codeUnitAt(i)] = simpChars.codeUnitAt(i);
      }

      String s = text;
      for (int i = 0; i < trad.length; i++) {
        if (s.contains(trad[i])) s = s.replaceAll(trad[i], simp[i]);
      }
      final StringBuffer sb = StringBuffer();
      bool changed = false;
      for (final int c in s.codeUnits) {
        final int? m = charMap[c];
        if (m != null) {
          sb.writeCharCode(m);
          changed = true;
        } else {
          sb.writeCharCode(c);
        }
      }
      return changed ? sb.toString() : s;
    }

    test('50 条短语逐条与参照实现一致', () {
      const List<String> phrases = <String>[
        '鄧麗君', '周傑倫', '陳奕迅', '劉德華', '張學友', '張惠妹', '孫燕姿', '梁靜茹',
        '蕭敬騰', '林俊傑', '羅大佑', '李宗盛', '黃品源', '莫文蔚', '張韶涵', '范瑋琪',
        '劉若英', '蘇打綠', '陳綺貞', '張靚穎', '鍾漢良', '譚詠麟', '楊丞琳', '林憶蓮',
        '陳慧嫻', '鄭秀文', '容祖兒', '楊千嬅', '謝霆鋒', '張信哲', '庾澄慶', '張震嶽',
        '潘越雲', '鳳飛飛', '費玉清', '鄧紫棋', '林宥嘉', '田馥甄', '盧廣仲', '韋禮安',
        '徐佳瑩', '蕭亞軒', '王心凌', '黃鴻升', '炎亞綸', '吳青峰', '小虎隊', '飛兒樂團',
        '動力火車', '信樂團',
      ];
      for (final String p in phrases) {
        expect(TextUtil.toSimplified(p), original(p), reason: p);
      }
    });

    test('短语重复 / 相邻拼接 / 首字符残留，均与参照一致', () {
      const List<String> cases = <String>[
        '鄧麗君鄧麗君鄧麗君',
        '鄧麗君周傑倫陳奕迅劉德華',
        '小虎隊飛兒樂團動力火車信樂團',
        // 首字符在、但短语不完整：分桶会进桶，contains 仍应为 false
        '鄧麗', '麗君', '周傑', '傑倫', '張學', '學友', '小虎', '虎隊',
        '鄧', '麗', '君', '張', '學', '友',
        // 替换后可能产生新短语的构造
        '張學友', '張學', '學友',
        '后来 我们 電話 時間 無聲',
        '',
        'Love Me Tender 2026',
      ];
      for (final String c in cases) {
        expect(TextUtil.toSimplified(c), original(c), reason: c);
      }
    });

    test('随机串模糊对比（2000 条，含字表 / 短语 / 标点 / 英文）', () {
      // 固定种子：失败可复现，不会随机飘
      int seed = 20261104;
      int next(int mod) {
        seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
        return seed % mod;
      }

      const String simpPool = '我们都说好的幸福呢后来眼泪电话时间窗前明月光疑是地上霜举头望明月低头思故乡夜曲';
      const String tradChars =
          '張學劉華鄧麗傑倫陳齊瑋靜蕭騰楊許羅黃萬蘇綠綺貞靚穎鍾漢譚詠憶嫻葉鄭兒謝鋒趙傳慶嶽昇凱雲鳳飛費盧廣韋瑩亞軒吳綸樂團動車愛夢時間後來這裡為與無聲語說聽風電話讓給對錯過還會開關門問題實現發變樣點線緣願雙親寶貝媽爺鄉國際場東興陽陰紅藍顏歲紀懷戀氣畫詩書長馬龍龜齒鬥臺灣貓雞魚';
      const String punct = ' .,:;!?[]()（）「」【】·—-_';
      const String alpha = 'abcXYZ0123456789';
      const List<String> phrasePool = <String>['鄧麗君', '周傑倫', '小虎隊', '飛兒樂團', '動力火車'];

      for (int i = 0; i < 2000; i++) {
        final int len = next(50);
        final StringBuffer sb = StringBuffer();
        for (int j = 0; j < len; j++) {
          final int k = next(100);
          if (k < 30) {
            sb.write(simpPool[next(simpPool.length)]);
          } else if (k < 55) {
            sb.write(tradChars[next(tradChars.length)]);
          } else if (k < 75) {
            sb.write(phrasePool[next(phrasePool.length)]);
          } else if (k < 88) {
            sb.write(punct[next(punct.length)]);
          } else {
            sb.write(alpha[next(alpha.length)]);
          }
        }
        final String s = sb.toString();
        expect(TextUtil.toSimplified(s), original(s), reason: '随机串 #$i: "$s"');
      }
    });

    test('null 与空串', () {
      expect(TextUtil.toSimplified(null), '');
      expect(TextUtil.toSimplified(''), '');
    });

    // ------------------------------------------------------------------
    // 单字繁转简（2026-12-08 补）
    //
    // ## 为什么必须补这组
    //
    // 原来这里**只测短语等价性和空值**，没有一条测「单个繁体字能否转换」。
    // 于是手写表漏掉 `們` / `個` 这类最高频字时，测试全绿 —— 这是典型的
    // 「测得到但测不准」：测了转换函数，没测转换的正确性。
    //
    // 实测影响：`我們` 与 `我们` 的相似度只有 **0.400**，低于匹配阈值 0.60
    // 被直接淘汰，即带繁体字的歌名匹配不到。
    //
    // 现在表来自 OpenCC 官方字典（3602 个单字），这组用例钉住常用字。
    // ------------------------------------------------------------------
    group('单字繁转简（OpenCC 表）', () {
      const Map<String, String> common = <String, String>{
        // 最高频、原来手写表漏掉的两个
        '們': '们',
        '個': '个',
        // 常用繁体
        '時': '时',
        '間': '间',
        '愛': '爱',
        '後': '后',
        '來': '来',
        '這': '这',
        '說': '说',
        '給': '给',
        '話': '话',
        '夢': '梦',
        '無': '无',
        '聲': '声',
        '語': '语',
        '題': '题',
        '願': '愿',
        '雙': '双',
        '親': '亲',
        '寶': '宝',
        '貝': '贝',
        // 人名常用
        '張': '张',
        '學': '学',
        '劉': '刘',
        '華': '华',
        '陳': '陈',
        '鄧': '邓',
        '麗': '丽',
        '傑': '杰',
        '倫': '伦',
        '蕭': '萧',
        '敬': '敬',
        '騰': '腾',
        '蘇': '苏',
        '綠': '绿',
        '綺': '绮',
        '貞': '贞',
      };

      test('常用繁体单字逐个转换正确', () {
        final List<String> wrong = <String>[];
        for (final MapEntry<String, String> e in common.entries) {
          final String got = TextUtil.toSimplified(e.key);
          if (got != e.value) wrong.add('「${e.key}」→「$got」应为「${e.value}」');
        }
        expect(wrong, isEmpty, reason: '以下单字转换错误：\n${wrong.join('\n')}');
      });

      test('繁体词组的相似度必须满分（修复前 0.400）', () {
        // 这条直接对应「匹配不到」的用户可见症状：
        // 相似度低于 0.60 会被 offerScore 直接淘汰。
        const List<List<String>> pairs = <List<String>>[
          <String>['我們', '我们'],
          <String>['我們一起', '我们一起'],
          <String>['這個問題', '这个问题'],
          <String>['說給你的話', '说给你的话'],
          <String>['無聲的語言', '无声的语言'],
          <String>['夢想的翅膀', '梦想的翅膀'],
          <String>['周杰倫', '周杰伦'],
          <String>['張學友', '张学友'],
          <String>['陳奕迅', '陈奕迅'],
          <String>['鄧麗君', '邓丽君'],
        ];
        for (final List<String> p in pairs) {
          final double s = TextUtil.textSimilarity(p[0], p[1]);
          expect(s, greaterThanOrEqualTo(0.99),
              reason: '「${p[0]}」与「${p[1]}」应视为同一文本，实际相似度 $s'
                  '（低于 0.60 会被匹配直接淘汰）');
        }
      });

      test('简体与拉丁文本不被误改（防过度转换）', () {
        // 反证：繁简表只能「繁→简」，不能把简体或外文改坏。
        const List<String> untouched = <String>[
          '晴天',
          '我们的爱',
          '海阔天空',
          'café',
          'München',
          'Hello World',
          'AC/DC',
          'Song (Live)',
        ];
        for (final String s in untouched) {
          expect(TextUtil.toSimplified(s), s, reason: '「$s」不该被改动');
        }
      });
    });
  });
}

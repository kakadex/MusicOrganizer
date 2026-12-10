/// 通用文本工具（对应 Python core.py 通用工具部分）。
///
/// 包含：繁转简（数据来自 OpenCC 官方字典，见 trad_table.dart）、
/// 规范化比较、相似度、尾部污染后缀剥离、重编码标记剥离、文件名合法化、
/// 轨道前缀剥离、多艺人拆分。
library;

import 'trad_table.dart';

/// 通用文本工具（纯 Dart）。
abstract final class TextUtil {
  static const String unknownArtist = '未知歌手';
  static const String unrecognizedDir = '未识别';

  static const String illegalFilenameChars = '<>:"/\\|?*';

  // ------------------------------------------------------------------
  // 繁转简（OpenCC 官方字典 + 少量短语表）
  //
  // 2026-12-08 改：原来这里是一个**手写的约 150 字**对照表，覆盖极窄 ——
  // 实测 `們` / `個` 这类最高频的字都没收进去，于是「我們」与「我们」的
  // 相似度只有 **0.40**，低于匹配阈值 0.60 被直接淘汰（即匹配不到）。
  //
  // 现在改为引用 `trad_table.dart`（由 `tools/gen_trad_table.py` 从
  // **OpenCC 官方 `TSCharacters.txt`** 生成，Apache-2.0，4148 个单字条目）。
  //
  // 为什么不用 pub 上的成熟包（`flutter_opencc_plus` 等）：实测它依赖
  // `path_provider` + `rootBundle`，在 `flutter test` 里会永久挂起
  // （跑满 10 分钟超时）；项目有 900+ 条测试，不能引入这种依赖。
  // **用 OpenCC 的成熟数据，不引入它的 C 库** —— 数据同源、许可证相同，
  // 但零原生依赖、零联网、测试环境可用。
  // ------------------------------------------------------------------

  static const List<String> _tradPhrases = <String>[
    '鄧麗君', '周傑倫', '陳奕迅', '劉德華', '張學友', '張惠妹', '孫燕姿', '梁靜茹',
    '蕭敬騰', '林俊傑', '羅大佑', '李宗盛', '黃品源', '莫文蔚', '張韶涵', '范瑋琪',
    '劉若英', '蘇打綠', '陳綺貞', '張靚穎', '鍾漢良', '譚詠麟', '楊丞琳', '林憶蓮',
    '陳慧嫻', '鄭秀文', '容祖兒', '楊千嬅', '謝霆鋒', '張信哲', '庾澄慶', '張震嶽',
    '潘越雲', '鳳飛飛', '費玉清', '鄧紫棋', '林宥嘉', '田馥甄', '盧廣仲', '韋禮安',
    '徐佳瑩', '蕭亞軒', '王心凌', '黃鴻升', '炎亞綸', '吳青峰', '小虎隊', '飛兒樂團',
    '動力火車', '信樂團',
  ];
  static const List<String> _simpPhrases = <String>[
    '邓丽君', '周杰伦', '陈奕迅', '刘德华', '张学友', '张惠妹', '孙燕姿', '梁静茹',
    '萧敬腾', '林俊杰', '罗大佑', '李宗盛', '黄品源', '莫文蔚', '张韶涵', '范玮琪',
    '刘若英', '苏打绿', '陈绮贞', '张靓颖', '钟汉良', '谭咏麟', '杨丞琳', '林忆莲',
    '陈慧娴', '郑秀文', '容祖儿', '杨千嬅', '谢霆锋', '张信哲', '庾澄庆', '张震岳',
    '潘越云', '凤飞飞', '费玉清', '邓紫棋', '林宥嘉', '田馥甄', '卢广仲', '韦礼安',
    '徐佳莹', '萧亚轩', '王心凌', '黄鸿升', '炎亚纶', '吴青峰', '小虎队', '飞儿乐团',
    '动力火车', '信乐团',
  ];

  // 单字表来自 OpenCC 官方字典（见 trad_table.dart 文件头）。
  // 保留旧变量名，避免改动下面的调用点。
  static const String _tradChars = tradChars;
  static const String _simpChars = simpChars;

  static final Map<int, int> _tradCharMap = _buildTradCharMap();

  static Map<int, int> _buildTradCharMap() {
    final Map<int, int> m = <int, int>{};
    final List<int> t = _tradChars.codeUnits;
    final List<int> s = _simpChars.codeUnits;
    for (int i = 0; i < t.length && i < s.length; i++) {
      m[t[i]] = s[i];
    }
    return m;
  }

  /// 50 条短语的首字符集合（去重后最多 50 个）。
  ///
  /// 用来做「这个首字符到底在不在文本里」的快速判断：文本里没有这个字，
  /// 就不可能包含以它开头的短语，那条 [String.contains] 整串扫描可以直接省掉。
  static final Set<int> _phraseHeads = <int>{
    for (final String p in _tradPhrases) p.codeUnitAt(0),
  };

  /// 取文本里「出现过的短语首字符」。一遍扫描，只对 [_phraseHeads] 里的字做判断。
  static Set<int> _headsPresentIn(String s) {
    final Set<int> out = <int>{};
    for (final int c in s.codeUnits) {
      if (_phraseHeads.contains(c)) out.add(c);
    }
    return out;
  }

  /// 繁转简（短语优先，再逐字）。null 安全。
  ///
  /// **短语匹配为什么要分桶**：原实现对 50 条短语各做一次 `s.contains(短语)`，
  /// 每次都是一遍全串扫描。实测 16KB 歌词归一化里 76% 的时间花在这 50 次探针上，
  /// 而且跟文本是繁是简无关——纯简体文本也照样扫 50 遍。
  ///
  /// 这里先扫一遍记下「文本里出现过哪些首字符」，只有首字符真的出现过才去
  /// 做那条 `contains`。**语义与逐条全扫完全等价**：跳过的那些 `contains`
  /// 必定返回 false（首字符都不在，整串不可能在）。
  ///
  /// 注意 `replaceAll` 会改变字符串，可能让后面的短语从「不存在」变成「存在」，
  /// 所以**每次真正替换后都重算一次首字符集合**。正常情况下一次替换都没有，
  /// 这一遍是省下来的。
  static String toSimplified(String? text) {
    if (text == null || text.isEmpty) return '';
    String s = text;
    Set<int> heads = _headsPresentIn(s);
    for (int i = 0; i < _tradPhrases.length; i++) {
      if (!heads.contains(_tradPhrases[i].codeUnitAt(0))) continue;
      if (s.contains(_tradPhrases[i])) {
        s = s.replaceAll(_tradPhrases[i], _simpPhrases[i]);
        // 替换改变了内容：重新统计，保证后面几条短语的判断跟原实现一致
        heads = _headsPresentIn(s);
      }
    }
    final StringBuffer sb = StringBuffer();
    bool changed = false;
    for (final int c in s.codeUnits) {
      final int? m = _tradCharMap[c];
      if (m != null) {
        sb.writeCharCode(m);
        changed = true;
      } else {
        sb.writeCharCode(c);
      }
    }
    return changed ? sb.toString() : s;
  }

  // ------------------------------------------------------------------
  // 规范化与比较
  // ------------------------------------------------------------------

  static final RegExp _wsRe = RegExp(r'\s+');

  /// 连字符家族：半角、全角、短横、长破折号、减号等统一成 '-'。
  static final RegExp _dashRe = RegExp(
      r'[\-\u2010\u2011\u2012\u2013\u2014\u2015\u2212\ufe63\uff0d]');

  /// NFKC 近似：全角 → 半角（U+FF01..U+FF5E）+ 表意空格 U+3000 → 半角空格。
  ///
  /// Dart 标准库无 NFKC，本实现覆盖本应用匹配所需的「全半角归一」子集
  /// （等价改写；完整 NFKC 需 Unicode 表，不在此列）。
  static String _nfkc(String s) {
    final StringBuffer sb = StringBuffer();
    for (final int c in s.codeUnits) {
      if (c == 0x3000) {
        sb.writeCharCode(0x20);
      } else if (c >= 0xFF01 && c <= 0xFF5E) {
        sb.writeCharCode(c - 0xFEE0);
      } else {
        sb.writeCharCode(c);
      }
    }
    return sb.toString();
  }

  /// 等价 Python norm_compare：全半角归一 + 小写 + 连字符归一 + 去空白。
  static String normCompare(String? text) {
    if (text == null || text.isEmpty) return '';
    String n = _nfkc(text).toLowerCase();
    n = n.replaceAll(_dashRe, '-');
    n = n.replaceAll(_wsRe, '');
    return n;
  }

  static bool containsChinese(String? text) {
    if (text == null) return false;
    for (final int c in text.codeUnits) {
      if (c >= 0x4E00 && c <= 0x9FFF) return true;
    }
    return false;
  }

  static String safeStr(String? s) => s == null ? '' : s.trim();

  // ------------------------------------------------------------------
  // 相似度（bigram Dice + Levenshtein ratio 兜底）
  // ------------------------------------------------------------------

  static double levenshtein(String a, String b) {
    final int la = a.length;
    final int lb = b.length;
    if (la == 0) return lb.toDouble();
    if (lb == 0) return la.toDouble();
    List<int> prev = List<int>.generate(lb + 1, (int j) => j);
    List<int> cur = List<int>.filled(lb + 1, 0);
    for (int i = 1; i <= la; i++) {
      cur[0] = i;
      final int ca = a.codeUnitAt(i - 1);
      for (int j = 1; j <= lb; j++) {
        final int cost = ca == b.codeUnitAt(j - 1) ? 0 : 1;
        int v = cur[j - 1] + 1;
        if (prev[j] + 1 < v) v = prev[j] + 1;
        if (prev[j - 1] + cost < v) v = prev[j - 1] + cost;
        cur[j] = v;
      }
      final List<int> t = prev;
      prev = cur;
      cur = t;
    }
    return prev[lb].toDouble();
  }

  /// 近似 difflib.SequenceMatcher.ratio：1 - 距离/较长串。
  static double ratio(String a, String b) {
    final int max = a.length > b.length ? a.length : b.length;
    if (max == 0) return 1.0;
    return 1.0 - (levenshtein(a, b) / max);
  }

  /// 综合相似度：繁转简 + 归一后，用多算法混合。
  static double textSimilarity(String? left, String? right) {
    final String a = normCompare(toSimplified(left ?? ''));
    final String b = normCompare(toSimplified(right ?? ''));
    return smartSimilarity(a, b);
  }

  /// 多算法混合相似度。入参应已做归一（normCompare / toSimplified）。
  static double smartSimilarity(String a, String b) {
    if (a.isEmpty && b.isEmpty) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;
    if (a == b) return 1.0;
    final double charSim = charRemainderSimilarity(a, b);
    final double levSim = ratio(a, b);
    final double dice = bigramDice(a, b);
    final double contains = containsSimilarity(a, b);
    final int ca = codePointCount(a);
    final int cb = codePointCount(b);
    final int minLen = ca < cb ? ca : cb;
    final double blended = minLen <= 3
        ? 0.35 * charSim + 0.45 * levSim + 0.20 * dice
        : 0.50 * charSim + 0.30 * levSim + 0.20 * dice;
    return contains > blended ? contains : blended;
  }

  /// 字符残差相似度：两串公共字符（按 codePoint 多重集）占两串总字符的比例。
  static double charRemainderSimilarity(String a, String b) {
    if (a.isEmpty && b.isEmpty) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;
    final Map<int, int> ca = codePointCounts(a);
    final Map<int, int> cb = codePointCounts(b);
    int common = 0;
    for (final MapEntry<int, int> e in ca.entries) {
      final int? other = cb[e.key];
      if (other != null) {
        common += e.value < other ? e.value : other;
      }
    }
    final int total = codePointCount(a) + codePointCount(b);
    return total == 0 ? 0.0 : 2.0 * common / total;
  }

  /// 子串包含相似度：短串是长串的子串时给分，否则 0。
  ///
  /// 公式：`0.30 + 0.65 × (短串长 / 长串长)`，长度比 1.0 时 0.95。
  ///
  /// ## 为什么从 `0.80 + 0.20 × 比值` 改成这个（2026-12-09）
  ///
  /// 旧公式只要整串被包含就保底 **0.80**，与两者差多少完全无关。而
  /// `offerScore` 的标题门槛是 **0.60** —— 意味着任何包含关系都必然过线。
  /// 实测后果（549 首真实曲库）：
  /// - `a` / `a thousand miles` → **0.8143**（单字符也当强证据）
  /// - `爱` / `爱情转移` → **0.8500**
  /// - 曲库里「一个歌名被另一个整串包含」共 **31 对**，其中 **19 对**
  ///   长度比 < 0.5 却仍拿到 ≥0.60 的分数，全部能过匹配阈值。
  ///
  /// 新公式下同样几个例子：`a/a thousand miles` → 0.3464、
  /// `爱/爱情转移` → 0.4625、`love/love story` → 0.5889（均低于 0.60），
  /// 而 `晴天/晴天 完整版` → 0.5600 需要靠其它分量补足（见 [smartSimilarity]
  /// 的混合策略）。
  ///
  /// ## 为什么不再给「保底高分」
  ///
  /// 包含关系只说明「短串是长串的一部分」，这在**语义上不等于**「同一首歌」：
  /// `love` 是 `love story` 的子串，但它们是两首歌；`晴天` 是 `晴天 完整版`
  /// 的子串，而这就是同一首。两者的长度比几乎一样（0.44 vs 0.40），
  /// **单靠长度比区分不了**，所以不能让包含单独决定分数，必须交给多算法混合。
  static double containsSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    final String longer = a.length >= b.length ? a : b;
    final String shorter = a.length >= b.length ? b : a;
    if (longer.contains(shorter)) {
      return 0.30 + 0.65 * (shorter.length / longer.length);
    }
    return 0.0;
  }

  static double bigramDice(String a, String b) {
    if (a.length < 2 || b.length < 2) return ratio(a, b);
    final Map<String, int> gramsA = bigramCounts(a);
    final Map<String, int> gramsB = bigramCounts(b);
    int overlap = 0;
    int totalA = 0;
    int totalB = 0;
    for (final int n in gramsA.values) {
      totalA += n;
    }
    for (final int n in gramsB.values) {
      totalB += n;
    }
    for (final MapEntry<String, int> e in gramsA.entries) {
      final int? other = gramsB[e.key];
      if (other != null) {
        overlap += e.value < other ? e.value : other;
      }
    }
    return 2.0 * overlap / (totalA + totalB);
  }

  static int codePointCount(String s) => s.runes.length;

  static Map<int, int> codePointCounts(String s) {
    final Map<int, int> map = <int, int>{};
    for (final int cp in s.runes) {
      map[cp] = (map[cp] ?? 0) + 1;
    }
    return map;
  }

  static Map<String, int> bigramCounts(String s) {
    final Map<String, int> map = <String, int>{};
    for (int i = 0; i + 2 <= s.length; i++) {
      final String g = s.substring(i, i + 2);
      map[g] = (map[g] ?? 0) + 1;
    }
    return map;
  }

  // ------------------------------------------------------------------
  // 尾部污染后缀 / 重编码标记
  // ------------------------------------------------------------------

  /// _N / _N_N / (N) / （N） / _(N) / _副本 / 「 - 副本」等混合污染链。
  static final RegExp _trailingSuffixRe = RegExp(
      r'(?:_\d+(?:[~.\-、 _]\d+|[\s\u3000]*[（(]\s*\d+\s*[)）])*'
      r'|(?:[\s\u3000]*[-_][\s\u3000]*|[\s\u3000]+)(?:副本|拷贝|copy|複製|复制)\s*\d*'
      r'|[\s\u3000_]*[（(]\s*\d+\s*[)）])+$',
      caseSensitive: false);

  static String stripTrailingNumericSuffix(String? stem) {
    if (stem == null) return '';
    return stem.replaceFirst(_trailingSuffixRe, '');
  }

  static const List<String> _recodeKeywords = <String>[
    'h264_videotoolbox', 'hevc_videotoolbox', 'libx264', 'libx265',
    'h264_nvenc', 'hevc_nvenc', 'h264_qsv', 'hevc_qsv', 'h264_amf',
    'hevc_amf', 'h264_vaapi', 'hevc_vaapi',
    'x264', 'x265', 'h264', 'h265', 'hevc', 'av1', 'vp8', 'vp9',
    'recode', 'reencoded', 'encoded', 'ffmpeg', 'new',
  ];

  static final RegExp _crfRe =
      RegExp(r'_crf\s*\d+(?:\.\d+)?(?:_[a-z]+)*$', caseSensitive: false);
  static final RegExp _bracketRe =
      RegExp(r'_\[[^\]]+\]$|_\([^)]+\)$', caseSensitive: false);

  /// 剥离 FFmpegFreeUI / HandBrake 等重编码工具追加的标记（最多 10 轮）。
  static String stripRecodeMarker(String? stem) {
    if (stem == null || stem.isEmpty) return stem ?? '';
    String result = stem;
    for (int round = 0; round < 10; round++) {
      final String original = result;
      for (final String kw in _recodeKeywords) {
        result = result.replaceAll(
          RegExp('_${RegExp.escape(kw)}(?:\\s*\\d+(?:\\.\\d+)?)?\$',
              caseSensitive: false),
          '',
        );
      }
      result = result.replaceFirst(_crfRe, '');
      result = result.replaceFirst(_bracketRe, '');
      result = stripTrailingNumericSuffix(result);
      if (result == original) break;
    }
    return result.isEmpty ? stem : result;
  }

  static final RegExp _spaceCharsRe =
      RegExp(r'[\s\u3000\u00a0\u2000-\u200b\u202f\u205f]+');

  /// 清理归一化：去广告前缀 + 轨道前缀 + 重编码标记 + 污染后缀；
  /// 含中文则去全部空格。每一步都保守：拿不准就不动。
  static String normalizeStemForCleanup(String? stem) {
    if (stem == null || stem.isEmpty) return stem ?? '';
    String cleaned = _stripAdPrefix(stem);
    cleaned = _stripCleanupTrackPrefix(cleaned);
    cleaned = stripRecodeMarker(cleaned);
    if (containsChinese(cleaned)) {
      final String noSpace = cleaned.replaceAll(_spaceCharsRe, '');
      if (noSpace.isNotEmpty) cleaned = noSpace;
    }
    if (cleaned.trim().isEmpty) return stem;
    return cleaned;
  }

  // ------------------------------------------------------------------
  // 清理专用的前缀剥离（比匹配路径的剥法更保守）
  // ------------------------------------------------------------------

  /// 广告/来源前缀的关键词：括号内容带这些才认为是包装，否则不动 ——
  /// 【某某音乐】 / [无损音乐网] 削；（晴天） 这种歌名前缀是正文，不能削。
  static const List<String> _adPrefixKeywords = <String>[
    '音乐', '无损', '高清', '音质', '推荐', '分享', '下载', '试听',
    '官方', '资源', '网盘', '电台',
  ];

  /// 英文来源标记（带词边界，防止 Shadow 这类词被误伤）。
  static final RegExp _adPrefixEnRe = RegExp(
      r'\b(?:music|lossless|flac|mp3|wav|aac|320kbps|320|download|official|hq|sq)\b',
      caseSensitive: false);

  /// 开头连续的括号组：【…】 / […] / （…） / (…)，单组内容 ≤ 24 字符。
  static final RegExp _leadingBracketRe =
      RegExp(r'^\s*(?:[【\[（(][^【\[（(】\]）)]{0,24}[】\]）)]\s*)+');

  /// 去开头的广告/来源括号前缀：只有括号内容带推广关键词才削。
  static String _stripAdPrefix(String stem) {
    final Match? m = _leadingBracketRe.firstMatch(stem);
    if (m == null) return stem;
    final String head = m.group(0)!;
    bool promo = false;
    for (final String kw in _adPrefixKeywords) {
      if (head.contains(kw)) {
        promo = true;
        break;
      }
    }
    if (!promo) promo = _adPrefixEnRe.hasMatch(head);
    if (!promo) return stem;
    final String rest = stem.substring(m.end);
    return rest.trim().isEmpty ? stem : rest;
  }

  /// 清理用的轨道前缀：只认带标点/括号的「01. / 01- / (01) / [01]」，
  /// 纯空格分隔的「01 歌名」不剥 —— 「7 years」这类真歌名会被误伤。
  static final RegExp _cleanupTrackPrefixRe = RegExp(
      r'^\s*(?:\[\s*\d{1,4}\s*\]|\(\s*\d{1,4}\s*\)|（\s*\d{1,4}\s*）|\d{1,4}\s*[.．、_\-]\s*)(?=\S)');

  static String _stripCleanupTrackPrefix(String stem) {
    final String candidate = stem.replaceFirst(_cleanupTrackPrefixRe, '').trim();
    if (candidate.isEmpty || candidate == stem.trim()) return stem;
    // 剥完必须还剩文字（中文/字母/假名），防止把「01」这类整名剥空
    for (final int c in candidate.runes) {
      if ((c >= 0x41 && c <= 0x5A) ||
          (c >= 0x61 && c <= 0x7A) ||
          (c >= 0x4E00 && c <= 0x9FFF) ||
          (c >= 0x3040 && c <= 0x30FF)) {
        return candidate;
      }
    }
    return stem;
  }

  // ------------------------------------------------------------------
  // 文件名合法化 / 轨道前缀
  // ------------------------------------------------------------------

  static String sanitizeFilenameComponent(
      String? name, String fallback, int maxLength) {
    String text = _nfkc(name ?? '');
    text = text.replaceAll('\r', ' ').replaceAll('\n', ' ').replaceAll('\t', ' ');
    for (final int c in illegalFilenameChars.codeUnits) {
      text = text.replaceAll(String.fromCharCode(c), '_');
    }
    final StringBuffer sb = StringBuffer();
    for (final int c in text.codeUnits) {
      if (c >= 32) sb.writeCharCode(c);
    }
    text = sb.toString().trim();
    text = _stripDots(text);
    if (text.isEmpty) return fallback;
    if (text.length > maxLength) text = text.substring(0, maxLength);
    text = _stripDots(text);
    return text.isEmpty ? fallback : text;
  }

  static final RegExp _trackPrefixRe = RegExp(
      r'^\s*(?:\[(?:\d{1,4})\]|\((?:\d{1,4})\)|(?:\d{1,4})\s*[.．、_\-]\s*|(?:\d{1,4})\s+)(?=\S)');

  /// 剥离「01.」「(03)」「08 -」等轨道前缀，剥离结果必须含文字才采用。
  static String stripTrackPrefix(String? stem) {
    if (stem == null) return '';
    final String original = stem;
    final String candidate = stem.replaceFirst(_trackPrefixRe, '').trim();
    if (candidate.isNotEmpty && candidate != original) {
      if (RegExp(r'[-–—_]').hasMatch(candidate) || containsChinese(candidate)) {
        return candidate;
      }
      for (final int c in candidate.codeUnits) {
        if ((c >= 0x41 && c <= 0x5A) ||
            (c >= 0x61 && c <= 0x7A) ||
            (c >= 0x4E00 && c <= 0x9FFF)) {
          return candidate;
        }
      }
    }
    return original;
  }

  static String formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    double v = bytes.toDouble();
    const List<String> units = <String>['KB', 'MB', 'GB', 'TB'];
    for (final String unit in units) {
      v /= 1024.0;
      if (v < 1024.0 || unit == 'TB') {
        return '${v.toStringAsFixed(1)} $unit';
      }
    }
    return '$bytes B';
  }

  static String formatDuration(double? seconds) {
    if (seconds == null || seconds.isNaN || seconds.isInfinite || seconds <= 0) {
      return '--:--';
    }
    final int total = seconds.round();
    final int h = total ~/ 3600;
    final int m = (total % 3600) ~/ 60;
    final int s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String shortError(Object? t) {
    if (t == null) return '未知错误';
    final String msg = t.toString();
    final String text = msg.trim().isEmpty ? t.runtimeType.toString() : msg.trim();
    return text.length > 180 ? text.substring(0, 180) : text;
  }

  static String joinArtists(List<String> names, String sep) => names.join(sep);

  // ------------------------------------------------------------------
  // 多艺人拆分（按分隔符与括号提示切分）
  // ------------------------------------------------------------------

  /// 含分隔符的组合艺人名，不能被拆开（整串白名单，normCompare 后比对）。
  static const List<String> _noSplitArtists = <String>[
    'simon & garfunkel', 'earth, wind & fire', 'guns n\' roses',
    'crosby, stills, nash & young', 'a great big world',
    'fitz and the tantrums', 'twenty one pilots', 'boyz ii men',
  ];

  static final RegExp _artistSepRe = RegExp(
      r'\s*(?:/|／|、|;|；|,|，|&|＆|\bfeat\.?\b|\bft\.?\b|\bfeaturing\b)\s*',
      caseSensitive: false);

  /// 拆多艺人：按分隔符拆，白名单保护会被误拆的组合名，结果去空 + 去重。
  static List<String> splitArtists(String? raw) {
    final List<String> out = <String>[];
    if (raw == null || raw.trim().isEmpty) return out;
    final String key = normCompare(raw);
    for (final String noSplit in _noSplitArtists) {
      if (key == normCompare(noSplit)) {
        out.add(raw.trim());
        return out;
      }
    }
    for (final String part in raw.split(_artistSepRe)) {
      final String p = part.trim();
      if (p.isEmpty || _containsNorm(out, p)) continue;
      out.add(p);
    }
    return out.isEmpty ? <String>[raw.trim()] : out;
  }

  /// 多艺人最佳相似度：拆分双方，取「任一本地艺人 × 任一候选艺人」的最大相似度。
  static double bestArtistSimilarity(String a, String b) {
    final List<String> as = splitArtists(a);
    final List<String> bs = splitArtists(b);
    if (as.isEmpty || bs.isEmpty) return 0.0;
    double best = 0.0;
    for (final String x in as) {
      for (final String y in bs) {
        final double s = textSimilarity(x, y);
        if (s > best) best = s;
      }
    }
    return best;
  }

  /// 简易匹配工具：返回所有匹配组。
  static List<String> findAll(RegExp p, String text, [int group = 0]) {
    final List<String> out = <String>[];
    for (final Match m in p.allMatches(text)) {
      out.add(m.group(group)!);
    }
    return out;
  }

  static bool _containsNorm(List<String> list, String s) {
    final String key = normCompare(s);
    for (final String e in list) {
      if (normCompare(e) == key) return true;
    }
    return false;
  }

  static String _stripDots(String s) {
    int start = 0;
    int end = s.length;
    while (start < end && (s[start] == '.' || s[start] == ' ')) {
      start++;
    }
    while (end > start && (s[end - 1] == '.' || s[end - 1] == ' ')) {
      end--;
    }
    return s.substring(start, end);
  }

  // ------------------------------------------------------------------
  // 标题归一：剥离「合作艺人」与「版本标记」（2026-12-08 新增）
  //
  // ## 为什么要单独做这一步
  //
  // `Song (feat. X)` 与 `Song` 本来是同一首歌，但直接算字符串相似度只有
  // **0.867**（实测），`Song feat. X` 是 0.880 —— 都被 `feat.` 那一段拉低。
  // 版本标记同理：`Song` vs `Song (Live)` 有 **0.880**，高得危险。
  //
  // 现在靠 `offer_score.dart` 的 `variantWords` 词表兜底，但那是**事后否决**：
  // 词表没覆盖到的写法（新词、生僻写法）就漏过去了。
  // 正确做法是**事先剥离**：把「合作艺人」和「版本标记」从标题里摘出来，
  // 让标题相似度只比较「歌名本体」；版本差异由 `isVariant` 独立判定。
  //
  // ## 为什么不直接改 normCompare
  //
  // `normCompare` 被搜索、排序、去重等多处调用，改它会波及面太大。
  // 这里提供独立函数，只在「匹配打分」这条链路上用。
  // ------------------------------------------------------------------

  /// 合作艺人标记（feat. / ft. / featuring / with / 合唱 …）。
  /// 命中后连同后面的艺人名一起去掉。
  static final RegExp _collabRe = RegExp(
    r'\s*[\(\（\[\【]?\s*(?:feat\.?|ft\.?|featuring|with)\s+[^\)\）\]\】]*[\)\）\]\】]?',
    caseSensitive: false,
  );

  /// 版本标记词（括号内命中即整块剥离）。
  ///
  /// 注意：这些词**不是**丢掉就不管了 —— 调用方要拿它们做版本判定
  /// （见 [extractVersionTags]），否则 `Song` 与 `Song (Live)` 会被当成同一首。
  ///
  /// ## ⚠ 2026-12-10 修：单字 `版` 造成过度剥离
  ///
  /// 原来这里有一个单字 `'版'`，而 [_looksLikeVersionBlock] 用的是
  /// `low.contains(w)` —— 只要块里出现「版」就算命中。实测后果：
  ///
  /// | 输入 | 旧输出 | 对不对 |
  /// |---|---|---|
  /// | `Song (限量版)` | `Song` | ❌ 限量版是真版本差异，不该剥 |
  /// | `Song (电影版)` | `Song` | ❌ 同上 |
  /// | `Song (CD版)` | `Song` | ✅ 该剥 |
  ///
  /// 更糟的是 `offer_score.dart` 的 `variantWords` 里没有「版」，
  /// 所以 `isVariant('Song (限量版)', 'Song')` 返回 **false** ——
  /// 剥离把差异抹平、变体判定又没有兜住，**两处叠加导致限量版与普通版
  /// 被判成同一首，标签会被写错**。
  ///
  /// 现在把单字 `'版'` 从词表移除，改由 [_looksLikeVersionBlock] 里的
  /// [_genericVersionSuffixRe] 用「前置至少 1 字 + 整块 ≤ 6 字」判定：
  /// `CD版` / `伴奏版` / `现场版` 仍然剥，`限量版` / `电影版` 不再剥。
  static const List<String> versionWords = <String>[
    'live', '现场', '演唱会', 'remix', '混音', '伴奏', 'instrumental',
    'karaoke', 'ktv', 'cover', '翻唱', 'demo', 'acoustic', '不插电',
    'radio edit', 'extended', 'club mix', 'dj版', '片段', '铃声', '试听',
    '女声版', '男声版', '重制', 'remaster', 'remastered', 'mono', 'stereo',
    'edit', 'version',
  ];

  /// 「XX版」这类**短**版本块：`CD版` / `伴奏版` / `现场版` / `DJ版`。
  ///
  /// 判据刻意写成「前置至少 1 字 + 总长 ≤ 6」而不是「含『版』就剥」：
  /// - `CD版`（3 字）→ 命中，剥
  /// - `伴奏版`（3 字）→ 命中，剥
  /// - `限量版`（3 字）→ **也会命中**，所以下面还有一道排除名单
  /// - `电影版`（3 字）→ 同上
  ///
  /// 单靠长度分不开「该剥的 CD版」与「不该剥的 限量版」——两者都是 3 字。
  /// 真正能分开的是**语义**：限量版/电影版属于「不同录音/不同发行」，
  /// 是用户要区分的版本差异，不是需要被抹掉的装饰。
  static final RegExp _genericVersionSuffixRe = RegExp(r'^.+\s*版$');

  /// 「XX版」里**不该被当成装饰剥掉**的词（它们是真版本差异）。
  ///
  /// 这些词剥离后会与普通版撞成同一个标题，而 `isVariant` 又拦不住，
  /// 结果就是「把限量版的标签写到普通版头上」。宁可多留几个字，也不能剥错。
  ///
  /// 新增口径：只要某个「…版」表示**不同的录音 / 不同的发行 / 不同的内容**，
  /// 就应该加进来；只有表示**编码或演绎方式的同一首歌**才允许剥
  /// （CD版 / 伴奏版 / 现场版 / DJ版 这类）。
  static const List<String> _keepVersionSuffixWords = <String>[
    '限量版', '电影版', '电视剧版', '剧场版', '纪念版', '珍藏版', '豪华版',
    '特别版', '完整版', '加长版', '试听版', '预告版', '国语版', '粤语版',
    '英文版', '日语版', '韩语版', '重制版', '修复版', '数字版', '实体版',
  ];

  /// **强版本标记**：命中就意味着「这段音频本身不是同一份」。
  ///
  /// 它们比 [_keepVersionSuffixWords]（发行/语言标签）更本质，所以优先级更高。
  ///
  /// 为什么需要这一层（2026-12-10 审查时发现）：
  /// `Song (伴奏完整版)` 同时含「伴奏」（强标记，该剥）和「完整版」（保留词）。
  /// 旧逻辑先查保留词、用 `contains` 判断 → 整块被保留下来，于是
  /// **伴奏版与正式版会被当成同一首**（伴奏几乎必然不是用户要写标签的那一份）。
  ///
  /// 现在：只要块里出现强标记，就剥离，不再看保留词。
  static const List<String> _strongVariantMarks = <String>[
    '伴奏', '纯音乐', 'instrumental', 'karaoke', 'ktv', 'remix', '混音',
    '现场', 'live', 'cover', '翻唱', '清唱', 'acapella', 'a cappella',
  ];

  /// 括号包裹的整块（中英文圆括号、方括号、中文方头括号）。
  static final RegExp _bracketBlockRe =
      RegExp(r'[\(\（\[\【]([^\)\）\]\】]*)[\)\）\]\】]');

  /// 剥离标题里的「合作艺人」与「版本标记」，返回**歌名本体**。
  ///
  /// 例：
  /// - `Song (feat. X)`  → `Song`
  /// - `Song feat. X`    → `Song`
  /// - `Song (Live)`     → `Song`
  /// - `Song 伴奏`        → `Song`
  /// - `晴天`            → `晴天`（不变）
  ///
  /// **不剥离**：不含任何标记词的普通标题，原样返回（连空格都不动），
  /// 避免把「Live Forever」这种歌名里的 live 误当版本标记。
  static String stripTitleDecorations(String? title) {
    if (title == null || title.isEmpty) return '';
    String s = title;

    // ① 先剥合作艺人（可能在括号里，也可能裸写）
    s = s.replaceAll(_collabRe, ' ');

    // ② 再处理括号块：只有**整块内容命中版本词**才剥离。
    //    为什么要求「整块命中」而不是「块内含版本词」：
    //    `Song (Live at Wembley 1986)` 整块是版本信息，该剥；
    //    但 `Love (is all around)` 里没有版本词，不该剥。
    s = s.replaceAllMapped(_bracketBlockRe, (Match m) {
      final String inner = m.group(1) ?? '';
      return _looksLikeVersionBlock(inner) ? ' ' : m.group(0)!;
    });

    // ③ 括号外的裸版本词（如 `Song 伴奏`）：只在**尾部**剥离，
    //    避免 `Live Forever` 这种歌名被削成 `Forever`。
    for (final String w in versionWords) {
      final RegExp tail = RegExp(
        r'\s+' + RegExp.escape(w) + r'\s*$',
        caseSensitive: false,
      );
      s = s.replaceAll(tail, '');
    }

    // ④ 收拾残留的空白与空括号
    s = s.replaceAll(RegExp(r'[\(\（\[\【]\s*[\)\）\]\】]'), ' ');
    s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();

    // ⑤ 剥完变空（标题整个都是版本信息）→ 退回原标题，
    //    否则两首完全不同的「伴奏」会被算成同一首。
    return s.isEmpty ? title.trim() : s;
  }

  /// 括号内的内容是否「整块都是版本信息」。
  ///
  /// 2026-12-10 修：除了查 [versionWords]，还要处理「XX版」这种
  /// **词表里没有、但结构上像版本标记**的短块。判定顺序（**不能改**）：
  ///
  /// 1. **强版本标记优先**（[_strongVariantMarks]）：`伴奏` / `翻唱` / `现场`
  ///    这类意味着「音频本身不是同一份」，命中就剥，**不再看后面的保留名单**。
  ///    这一步必须排第一，否则 `Song (伴奏完整版)` 会被「完整版」保护住。
  /// 2. 再查保留名单（[_keepVersionSuffixWords]）：限量版 / 电影版 / 完整版…
  ///    这些是发行标签，剥了会让不同版撞车 → 返回 false，不剥。
  /// 3. 再查 [versionWords]（live/remix/…，已排除「版」字）→ 命中即剥。
  /// 4. 最后查 [_genericVersionSuffixRe]（`CD版`/`电台版` 这类短块）→ 命中即剥。
  static bool _looksLikeVersionBlock(String inner) {
    if (inner.trim().isEmpty) return false;
    final String low = inner.toLowerCase();
    final String trimmed = inner.trim();
    // 短块（≤ 24 字符）且含版本词 → 认为是版本标记
    // 长块通常是描述性文字（如歌词片段），不当版本信息剥
    if (inner.length > 24) return false;

    // ① 强版本标记：优先级最高，命中直接剥（见方法注释的 `伴奏完整版` 例子）
    for (final String w in _strongVariantMarks) {
      if (low.contains(w)) return true;
    }

    // ② 保留名单：这些是「不同发行/不同内容」，剥了会让它们与普通版撞车
    for (final String w in _keepVersionSuffixWords) {
      if (trimmed.contains(w)) return false;
    }

    // ③ 普通版本词表
    for (final String w in versionWords) {
      if (low.contains(w)) return true;
    }

    // ④ 「XX版」结构：前置至少 1 个非空字符 + 以「版」结尾，且整块不超过 6 字。
    //    6 字是为了挡住 `红楼梦主题曲钢琴演奏版` 这类描述性长块。
    if (trimmed.length <= 6 && _genericVersionSuffixRe.hasMatch(trimmed)) {
      return true;
    }
    return false;
  }

  /// 提取标题里的版本标记（供 `isVariant` 判定用）。
  ///
  /// 返回命中的版本词（小写、去重），空列表表示没有版本标记。
  static List<String> extractVersionTags(String? title) {
    if (title == null || title.isEmpty) return const <String>[];
    final String low = title.toLowerCase();
    final Set<String> hit = <String>{};
    for (final String w in versionWords) {
      if (low.contains(w)) hit.add(w);
    }
    return hit.toList()..sort();
  }

  /// 匹配打分专用的标题归一：先剥装饰，再走 [normCompare]。
  ///
  /// 只在 `offer_score.dart` 这类「判是不是同一首」的链路上用；
  /// 搜索/排序仍用 [normCompare]（那里要保留原始信息）。
  static String normCompareForMatch(String? title) =>
      normCompare(stripTitleDecorations(title));
}

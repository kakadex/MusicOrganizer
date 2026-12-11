/// 文件名查重（模型与纯逻辑部分）。
///
/// 完整分组算法（UnionFind + bigram 倒排，find()）在 ；这里先给出
/// DuplicateGroup / DuplicateItem 模型与归一键、建议保留、摘要等纯逻辑。
library;

import '../match/name_parser.dart';
import '../match/text_util.dart';
import 'vfile.dart';

/// 查重组里的一个文件条目。
class DuplicateItem {
  DuplicateItem(this.file, this.relative, this.size, this.duration);

  final VFile file;
  final String relative;
  final int size;
  double? duration;
}

/// 一组相似文件。
class DuplicateGroup {
  DuplicateGroup(this.key);

  final List<DuplicateItem> files = <DuplicateItem>[];
  final String key;

  /// 组内最高相似度（1.0 表示归一后完全相同）。
  double score = 1.0;

  /// 疑似：相似度落在 [0.90, 0.95) 或靠包含度命中但读不到时长。
  bool suspect = false;

  /// 内容核验结果（[contentUnknown] / [contentSame] / [contentDiff]）。
  int content = DuplicateGroup.contentUnknown;

  /// 声学指纹复核的相似度（0..1）；null 表示**没有可用的相似度数值**。
  ///
  /// 只在「深度核验」（用户手动触发）且字节比对判为不同时才会被填上。
  /// 有值说明这一组是**靠指纹**才确认成同一录音的 —— 界面上可以据此
  /// 显示「指纹确认」，让用户知道这不是逐字节一致。
  ///
  /// ⚠ 2026-12-10 修 M-5：**不要用 `== null` 判断「没跑过」**。
  /// 旧实现里 null 同时表示两件事：「深度核验没跑过」和「跑过但算不出分」，
  /// 界面据此判断按钮可用性 → 永远可点 → 用户反复点、反复白等约 4.9 秒。
  /// 现在「跑没跑过」看 [fingerprintRan]，「分数是多少」才看这个字段。
  double? fingerprintScore;

  /// 是否已经跑过深度核验（声学指纹）。
  ///
  /// 2026-12-10 新增（修 M-5）：把「跑没跑过」从 [fingerprintScore] 里拆出来。
  /// - `false`：没跑过 → 按钮可用，跑完置 `true`
  /// - `true` 且 [fingerprintScore] 有值 → 算出分了
  /// - `true` 且 [fingerprintScore] 为 null → 跑了但算不出（文件读不到等）
  ///
  /// 这样界面就能区分「还没跑（该让用户点）」与「跑过了没结果（别让他白等）」。
  bool fingerprintRan = false;

  /// 这一组最多能省多少空间（全部删掉只剩一个）。
  int wastedBytes() {
    int total = 0;
    for (final DuplicateItem it in files) {
      total += it.size;
    }
    final int keep = DuplicateGroup.recommendKeep(this);
    final int keepSize = keep >= 0 ? files[keep].size : 0;
    final int v = total - keepSize;
    return v < 0 ? 0 : v;
  }

  /// 「确证」档门槛。
  static const double highConfidence = 0.95;

  static const int contentUnknown = 0;
  static const int contentSame = 1;
  static const int contentDiff = 2;

  static final RegExp _copySuffixRe = RegExp(
      r'(?:\s*[（(]\s*\d+\s*[)）]|\s*[-_ ]\s*(?:副本|拷贝|copy|複製|复制)\s*\d*)*$',
      caseSensitive: false);
  static final RegExp _copyMarkRe = RegExp(
      r'[（(]\s*\d+\s*[)）]|[-_ ]\s*(?:副本|拷贝|copy|複製|复制)\s*\d*\s*$',
      caseSensitive: false);

  /// 只留字母数字的归一键。
  static String normalizeDuplicateKey(String? stem) {
    String text = TextUtil.stripTrailingNumericSuffix(stem ?? '');
    text = TextUtil.toSimplified(text).toLowerCase();
    text = text.replaceFirst(_copySuffixRe, '');
    text = text.replaceAll(RegExp(r'\s+'), '');
    final StringBuffer sb = StringBuffer();
    for (final int c in text.codeUnits) {
      if (_isLetterOrDigit(c)) sb.writeCharCode(c);
    }
    return sb.toString();
  }

  /// 只留歌名的归一键（「陈奕迅-十年」→「十年」）。
  static String titleKeyOf(String? stem) {
    final String s = stem ?? '';
    final NameSplit? split = NameParser.splitArtistTitle(s);
    final String title =
        split == null ? NameParser.stripNameNoise(s) : split.right;
    return normalizeDuplicateKey(title);
  }

  /// 只留艺人的归一键；解析不出艺人时返回空串。
  static String artistKeyOf(String? stem) {
    final NameSplit? split = NameParser.splitArtistTitle(stem ?? '');
    return split == null ? '' : normalizeDuplicateKey(split.left);
  }

  /// 建议保留哪一个（-1 表示没有明显更优的）。
  static int recommendKeep(DuplicateGroup? group) {
    if (group == null || group.files.isEmpty) return -1;
    int best = 0;
    double bestScore = -1;
    int maxSize = 1;
    for (final DuplicateItem it in group.files) {
      if (it.size > maxSize) maxSize = it.size;
    }
    for (int i = 0; i < group.files.length; i++) {
      final DuplicateItem it = group.files[i];
      double score = 0;
      if (!_copyMarkRe.hasMatch(it.file.stem())) score += 1.0;
      score += 0.40 * (it.size / maxSize);
      final double ratio = it.relative.length / 120.0;
      score -= 0.20 * (ratio > 1.0 ? 1.0 : ratio);
      if (score > bestScore) {
        bestScore = score;
        best = i;
      }
    }
    return best;
  }

  /// 组内「最该删的那一份」：时长最短 → 码率最低 → 体积最小。
  ///
  /// 为什么要按这个顺序：同一首歌的重复份里，被剪短过的、转码成低码率的、
  /// 存得最小的那份质量最差，留着最没意义 —— 默认就删它，其余留下。
  /// 某项数据读不到（没扫标签 / 格式不支持）就跳过这一项，接着比下一项。
  /// 返回 -1 表示组里不足两份，没有「多出来的那份」。
  static int recommendRemove(DuplicateGroup? group) {
    if (group == null || group.files.length < 2) return -1;
    int best = 0;
    for (int i = 1; i < group.files.length; i++) {
      if (_isWorse(group.files[i], group.files[best])) best = i;
    }
    return best;
  }

  /// 组内「最好的一份」（与 [recommendRemove] 相反）：时长最长 → 码率最高 →
  /// 体积最大。界面上标「建议保留」用。
  static int recommendKeepBest(DuplicateGroup? group) {
    if (group == null || group.files.length < 2) return -1;
    int best = 0;
    for (int i = 1; i < group.files.length; i++) {
      if (_isBetter(group.files[i], group.files[best])) best = i;
    }
    return best;
  }

  /// 这一组**是否已被核验为「同一份」**（可以放心只留一份）。
  ///
  /// ## 为什么需要（2026-12-11，用户报「转了三次 MP3 只勾选了一个」）
  ///
  /// 默认勾选的旧逻辑是「每组只勾 `recommendRemove` 那一项」，一组 N 个文件
  /// 永远只勾 1 个。对普通重复文件这是对的（万一其中有差异不至于全删），
  /// 但对**转 MP3 转出来的多份**就不合理：用户显然想留 1 份、删掉其余 N-1 份。
  ///
  /// 直接改成「勾 N-1 个」又太危险——那些**从未核验过**的组也会被多勾，
  /// 误删不可逆。所以把判断拆开：
  ///
  /// - **已核验为同一份**（字节一致，或指纹确认）→ 可以勾 N-1 个；
  /// - **没核验过 / 核验结果不确定** → 仍只勾 1 个，并在界面上提示还有几份。
  ///
  /// 判定口径：
  /// - `content == contentSame` → true（字节核验通过，最硬的证据）；
  /// - `fingerprintScore != null` → true（指纹确认同一录音）；
  /// - 其余（`contentUnknown` / `contentDiff`）→ false。
  bool get verifiedAsSame => content == contentSame || fingerprintScore != null;

  /// 组里「除最好那份之外还剩几份」；只用于界面提示。
  int get extraCount => files.length > 1 ? files.length - 1 : 0;

  /// a 是否比 b 更好（更值得留下）。
  static bool _isBetter(DuplicateItem a, DuplicateItem b) {
    final int ad = a.file.cachedDurationMs;
    final int bd = b.file.cachedDurationMs;
    if (ad > 0 && bd > 0 && ad != bd) return ad > bd;
    final int ab = a.file.cachedBitrateKbps;
    final int bb = b.file.cachedBitrateKbps;
    if (ab > 0 && bb > 0 && ab != bb) return ab > bb;
    return a.size > b.size;
  }

  /// a 是否比 b 更差（更该删）。
  static bool _isWorse(DuplicateItem a, DuplicateItem b) {
    final int ad = a.file.cachedDurationMs;
    final int bd = b.file.cachedDurationMs;
    if (ad > 0 && bd > 0 && ad != bd) return ad < bd;
    final int ab = a.file.cachedBitrateKbps;
    final int bb = b.file.cachedBitrateKbps;
    if (ab > 0 && bb > 0 && ab != bb) return ab < bb;
    return a.size < b.size;
  }

  /// 内容核验结果的一句话说明；未核验返回空串。
  ///
  /// 三种情况要分开说，因为**可信度不同**：
  /// - 逐字节一致：最硬的证据；
  /// - **指纹确认**：字节不同但声学指纹判定是同一录音（不同码率 / 改过标签），
  ///   可信但不如逐字节；文案里带上相似度让用户自己判断；
  /// - 内容不同：只是名字像。
  static String contentLabel(DuplicateGroup? group) {
    if (group == null) return '';
    final double? fp = group.fingerprintScore;
    if (group.content == contentSame) {
      // 有指纹分 = 靠指纹才确认的，不能说成「采样相同」
      if (fp != null) {
        return '同一录音（指纹相似度 ${(fp * 100).round()}%，'
            '字节不同但内容一致）';
      }
      return '内容一致（首尾采样相同）';
    }
    if (group.content == contentDiff) return '内容不同（只是名字像）';
    return '';
  }

  /// 摘要文案：「3 组 · 5 个多余文件 · 约 12.3 MB」。
  static String summary(List<DuplicateGroup>? groups) {
    if (groups == null || groups.isEmpty) return '没有发现相似文件';
    int wasted = 0;
    int extra = 0;
    int suspect = 0;
    int verified = 0;
    int differs = 0;
    for (final DuplicateGroup g in groups) {
      final int n = g.files.length - 1;
      extra += n > 0 ? n : 0;
      wasted += g.wastedBytes();
      if (g.suspect) suspect++;
      if (g.content == contentSame) {
        verified++;
      } else if (g.content == contentDiff) {
        differs++;
      }
    }
    final String head = suspect > 0
        ? '${groups.length} 组（其中 $suspect 组疑似）'
        : '${groups.length} 组';
    String tail = '';
    if (verified > 0) tail += ' · $verified 组已核验内容一致';
    if (differs > 0) tail += ' · $differs 组名字像但内容不同';
    return '$head · $extra 个多余文件 · 约 ${TextUtil.formatSize(wasted)}$tail';
  }

  /// 组内时长概览：「4:35 / 1:55 · 相差 2:40」；全都读不到时返回空串。
  static String durationSummary(DuplicateGroup? group) {
    if (group == null || group.files.isEmpty) return '';
    final StringBuffer text = StringBuffer();
    double min = double.infinity;
    double max = -1;
    for (final DuplicateItem it in group.files) {
      final double? d = it.duration;
      if (d == null || d <= 0) continue;
      final String one = TextUtil.formatDuration(d);
      if (one.isEmpty) continue;
      if (text.isNotEmpty) text.write(' / ');
      text.write(one);
      if (d < min) min = d;
      if (d > max) max = d;
    }
    if (text.isEmpty) return '';
    if (max > min) {
      final int diff = (max - min).round();
      if (diff >= 1) {
        text.write(' · 相差 ${TextUtil.formatDuration(diff.toDouble())}');
      }
    }
    int known = 0;
    for (final DuplicateItem it in group.files) {
      if (it.duration != null && it.duration! > 0) known++;
    }
    if (known < group.files.length) text.write('（部分未知）');
    return text.toString();
  }

  static bool _isLetterOrDigit(int c) {
    return (c >= 0x30 && c <= 0x39) ||
        (c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A) ||
        (c >= 0x4E00 && c <= 0x9FFF) ||
        (c >= 0x3040 && c <= 0x30FF) ||
        (c >= 0xAC00 && c <= 0xD7AF);
  }
}

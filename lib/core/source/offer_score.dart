/// 候选与本地曲目的匹配打分 的 offerScore（**唯一取舍点**）。
///
/// 纪律：**只有这里能决定「算不算同一首歌」**。各数据源只负责取候选，
/// 不许各自加权重、各自定义「像不像」。改阈值只改这一个文件。
///
/// 三道门槛（任一不过直接淘汰，返回 -1）：
/// 1. 标题相似度 ≥ 0.60；
/// 2. 艺人相似度 ≥ 0.50（任一方缺艺人时给 0.55，既不满分也不当证据）；
/// 3. 时长差在容差内（本地与候选都读到时长才算，缺一方给中间值）。
///
/// 时长容差按**比例**算，不再用固定 6 秒，原因见 [durationToleranceSeconds]。
library;

import '../match/text_util.dart';

/// 时长容差下限（秒）：短曲目再短也不会把容差压到比这更小。
const double durationFloorTolerance = 3.0;

/// 时长容差上限（秒）：长曲目再长也不会把容差放到比这更宽。
const double durationCeilTolerance = 12.0;

/// 时长差占本地时长的比例上限（见 [durationToleranceSeconds]）。
const double durationToleranceRatio = 0.015;

/// 判定「同一录音」的时长容差（秒），**按本地时长比例算**。
///
/// ## 为什么不再用固定 6 秒
///
/// 固定 6 秒对不同长度曲目的含义完全不同（2026-12-09 探针实测）：
/// - 30 秒的铃声 / 片段：6 秒 = **20%**，等于没有约束；
/// - 60 秒：6 秒 = **10%**，仍然很松；
/// - 300 秒：6 秒 = 2%，刚好合理；
/// - 600 秒（10 分钟）：6 秒 = **1%**，同一录音转码后的尾差就可能被否掉。
///
/// 也就是说，「折在 300 秒附近」这一个点合理，两侧都不合理：短曲目放纵、
/// 长曲目苛刻。改成比例后，容差随曲目长度伸缩，语义统一成「差 1.5%」。
///
/// ## 上下限为什么是 3 秒和 12 秒
///
/// - **下限 3 秒**：低于 3 秒会把同一录音的正常转码差异（首尾静音裁剪）
///   当成不同录音；3 秒也是 `aggregator.dart` 里多源判同的容差量级。
/// - **上限 12 秒**：再长的曲目也不该容忍超过 12 秒的差异，否则 10 分钟
///   的专辑版会和 11 分钟的现场版被判成同一录音。
///
/// 换算：3 秒下限对应 200 秒以下的曲目，12 秒上限对应 800 秒以上的曲目，
/// 中间段按 1.5% 线性伸缩（300 秒 → 4.5 秒，600 秒 → 9 秒）。
double durationToleranceSeconds(double? localDuration) {
  if (localDuration == null || localDuration <= 0) {
    // 本地读不到时长：返回下限。调用方在 `scoreDetail` 里另走「缺时长」分支，
    // 不会用到这个值，这里只是给一个明确、可预测的返回值。
    return durationFloorTolerance;
  }
  final double byRatio = localDuration * durationToleranceRatio;
  if (byRatio < durationFloorTolerance) return durationFloorTolerance;
  if (byRatio > durationCeilTolerance) return durationCeilTolerance;
  return byRatio;
}

/// 变体词：候选标题里有、本地标题里没有 → 判为不同版本（伴奏 / 现场 / remix …）。
///
/// ## 2026-12-10 补：把所有「…版」的版本差异词补进来
///
/// 原来只有 `女声版`/`男声版` 两个带「版」的词，**通用的「版」完全不在列**。
/// 而 `TextUtil.stripTitleDecorations` 过去会把 `Song (限量版)` 剥成 `Song`，
/// 两边一叠加 → `isVariant('Song (限量版)', 'Song')` 返回 false →
/// **限量版与普通版被判成同一首，标签会被写错**。
///
/// 剥离那边已经改成「限量版/电影版…不剥」，这里再补一道防线：
/// 即使将来剥离规则又改宽，`isVariant` 也要能把这些词认出来。
const List<String> variantWords = <String>[
  '伴奏', '纯音乐', 'instrumental', 'karaoke', 'ktv', 'remix', '现场', 'live',
  'cover', '翻唱', '片段', '铃声', '试听', '串烧', '抖音', '女声版', '男声版',
  // 「…版」里表示**不同录音 / 不同发行 / 不同内容**的词
  '限量版', '电影版', '电视剧版', '剧场版', '纪念版', '珍藏版', '豪华版',
  '特别版', '完整版', '加长版', '预告版', '国语版', '粤语版', '英文版',
  '日语版', '韩语版', '重制版', '修复版', '数字版', '实体版',
];

/// 打分结果。
class OfferScore {
  OfferScore(this.score, {this.reason = ''});

  /// 综合分；负数表示淘汰。
  final double score;

  /// 淘汰原因（空串表示通过）。
  final String reason;

  bool get rejected => score < 0;
}

/// 对一条候选打分：返回负数表示不是同一首歌。
///
/// [chinese] 为曲目语种，决定国内源加成（中文曲目偏国内源、外文曲目偏 LRCLIB）。
double offerScore({
  required String localTitle,
  required String localArtist,
  required double? localDuration,
  required String candidateTitle,
  required String candidateArtist,
  required double? candidateDuration,
  required String source,
  required bool chinese,
  bool hasTiming = false,
}) =>
    scoreDetail(
      localTitle: localTitle,
      localArtist: localArtist,
      localDuration: localDuration,
      candidateTitle: candidateTitle,
      candidateArtist: candidateArtist,
      candidateDuration: candidateDuration,
      source: source,
      chinese: chinese,
      hasTiming: hasTiming,
    ).score;

/// 同 [offerScore]，额外给出淘汰原因（界面提示用）。
OfferScore scoreDetail({
  required String localTitle,
  required String localArtist,
  required double? localDuration,
  required String candidateTitle,
  required String candidateArtist,
  required double? candidateDuration,
  required String source,
  required bool chinese,
  bool hasTiming = false,
  bool strictDuration = true,
}) {
  if (isVariant(candidateTitle, localTitle)) {
    return OfferScore(-1, reason: '候选是另一个版本（伴奏 / 现场 / remix …）');
  }
  // 2026-12-08：标题相似度**在剥离装饰后**计算。
  //
  // 为什么改这里：`Song (feat. X)` 与 `Song` 原本只有 0.867、`Song (Live)`
  // 是 0.880 —— `feat.` / `(Live)` 这些**不属于歌名本体**的字把分数拉低了。
  // 剥离后都是 1.000，只比较歌名本体。
  //
  // 为什么剥离不会漏掉版本差异：**上一行的 `isVariant` 已经先判过了**。
  // 版本词表命中就直接否决，走不到这里；能走到这里的，说明两边的版本
  // 标记一致（或都没有）。这个先后顺序是刻意保留的，别调换。
  final double ts = TextUtil.textSimilarity(
    TextUtil.stripTitleDecorations(TextUtil.safeStr(localTitle)),
    TextUtil.stripTitleDecorations(candidateTitle),
  );
  if (ts < 0.60) {
    return OfferScore(-1, reason: '标题差异过大');
  }
  final double as;
  final String a = TextUtil.safeStr(localArtist);
  final String b = TextUtil.safeStr(candidateArtist);
  if (a.isEmpty || b.isEmpty) {
    as = 0.55; // 缺一方信息：不给满分，也不当作反证
  } else {
    as = TextUtil.bestArtistSimilarity(a, b);
    if (as < 0.50) return OfferScore(-1, reason: '艺人对不上');
  }
  final double ds;
  if (localDuration == null || localDuration <= 0) {
    ds = 0.5;
  } else if (candidateDuration == null || candidateDuration <= 0) {
    ds = 0.4;
  } else {
    final double diff = (localDuration - candidateDuration).abs();
    // 2026-12-09：容差从「固定 6 秒」改成「按本地时长 1.5% 算，夹在 3~12 秒」。
    // 详见 [durationToleranceSeconds] 的说明与实测数据。
    final double tol = durationToleranceSeconds(localDuration);
    if (diff > tol) {
      // 严格模式：时长是「同一录音」的硬约束，差太多一律不算同一首。
      // 宽松模式（在线匹配 / 批量兜底）：标题与艺人都高度一致时放行 ——
      // 同一首歌的现场版、合辑剪辑版、转码被截断的版本能差几十秒，卡死
      // 时长会让这类文件一首也匹配不到（实测：4:17 的《一无所有》对 5:43
      // 的专辑版差 86 秒）。此时把时长分压到最低，只靠标题 / 艺人认歌。
      if (strictDuration || ts < 0.90 || as < 0.85) {
        return OfferScore(-1, reason: '时长差超过 ${tol.toStringAsFixed(1)} 秒');
      }
      ds = 0.05;
    } else {
      // 容差的 1/3 以内给满分，之后线性下降到 0：4:35 的歌容差 4.1 秒，
      // 差 1.4 秒内满分、差 4 秒约 0.33，比原来「2 秒内满分」更贴合比例语义。
      final double fullScore = tol / 3.0;
      final double raw =
          diff <= fullScore ? 1.0 : 1.0 - (diff - fullScore) / (tol - fullScore);
      ds = raw < 0 ? 0 : raw;
    }
  }
  double score = 0.45 * ts + 0.25 * as + 0.25 * ds + sourceBonus(source, chinese);
  if (hasTiming) score += 0.05;
  return OfferScore(score);
}

/// 源加成：中文曲目偏国内源（LRCLIB 也小幅加分），外文曲目偏 LRCLIB。
double sourceBonus(String source, bool chinese) {
  if (source == 'lrclib') return chinese ? 0.04 : 0.06;
  if (!chinese) return 0;
  if (source == 'netease' || source == 'kugou') return 0.06;
  if (source == 'qqmusic') return 0.05;
  return 0;
}

/// 候选标题含变体词、本地标题不含 → 不是同一版本。
bool isVariant(String candidate, String local) {
  final String c = TextUtil.normCompare(candidate);
  if (c.isEmpty) return true;
  final String l = TextUtil.normCompare(local);
  for (final String w in variantWords) {
    if (c.contains(TextUtil.normCompare(w)) && !l.contains(TextUtil.normCompare(w))) {
      return true;
    }
  }
  return false;
}

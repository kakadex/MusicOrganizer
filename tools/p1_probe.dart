// ignore_for_file: file_names, avoid_print

/// P1 两项匹配准确度缺陷的**现状量化探针**（只读，不改任何代码路径）。
///
/// 回答三个问题：
/// 1. 「子串包含」加分现在有多高？在真实曲库里造成多少高分冲突？
/// 2. 「时长绝对值 6 秒」对短曲目有多松、对长曲目有多紧？
/// 3. 两处改动各自会影响多少首歌？
///
/// 用法：
/// ```bash
/// dart run tools/p1_probe.dart --dir <曲库目录>
/// ```
///
/// 隐私：只输出序号 / 长度 / 分数，不输出文件名与路径。
library;

import 'dart:io';

import 'package:musicorganizer/core/match/text_util.dart';
import 'package:musicorganizer/core/source/offer_score.dart';

String? _arg(List<String> args, String key) {
  final int at = args.indexOf(key);
  if (at < 0 || at + 1 >= args.length) return null;
  return args[at + 1];
}

bool _isAudio(String path) {
  final String p = path.toLowerCase();
  return p.endsWith('.mp3') ||
      p.endsWith('.flac') ||
      p.endsWith('.m4a') ||
      p.endsWith('.ogg') ||
      p.endsWith('.opus') ||
      p.endsWith('.wav') ||
      p.endsWith('.wma') ||
      p.endsWith('.ape');
}

String f4(double v) => v.toStringAsFixed(4);

void main(List<String> args) {
  final String? dirArg = _arg(args, '--dir');
  if (dirArg == null || dirArg.isEmpty) {
    stderr.writeln('缺少 --dir。用法：dart run tools/p1_probe.dart --dir <曲库目录>');
    exitCode = 2;
    return;
  }

  print('=' * 80);
  print('第一部分：「子串包含」加分的现状（纯字符串，不读盘）');
  print('=' * 80);
  print('');

  final List<List<String>> cases = <List<String>>[
    <String>['love', 'love story'],
    <String>['晴天', '晴天 完整版'],
    <String>['hate', 'love hate'],
    <String>['想你', '想你 伴奏'],
    <String>['hey', 'hey jude'],
    <String>['the', 'the wall'],
    <String>['a', 'a thousand miles'],
    <String>['爱', '爱情转移'],
    <String>['ab', 'abc'],
  ];

  print('${'短串 / 长串'.padRight(30)}'
      '${'长度比'.padRight(10)}'
      '${'包含分'.padRight(12)}'
      '综合分');
  print('-' * 80);
  for (final List<String> c in cases) {
    final String a = TextUtil.normCompare(c[0]);
    final String b = TextUtil.normCompare(c[1]);
    final double ratio =
        a.length >= b.length ? b.length / a.length : a.length / b.length;
    final double contains = TextUtil.containsSimilarity(a, b);
    final double sim = TextUtil.smartSimilarity(a, b);
    print('${c[0]} / ${c[1]}'.padRight(30) +
        f4(ratio).padRight(10) +
        f4(contains).padRight(12) +
        f4(sim));
  }

  print('');
  // 2026-12-10 修 L-5：这里原写「0.80 + 0.20 × 长度比」，是**旧公式**。
  // 真实实现已改成 `0.30 + 0.65 × (短串长 / 长串长)`（`text_util.dart:280`），
  // 保底从 0.80 降到 0.30。后来人照旧文案读会得出完全错误的结论。
  print('当前公式：包含分 = 0.30 + 0.65 × (短串长 / 长串长)');
  print('含义：完全包含时长串得 0.95，长度差越大分越低（保底 0.30）。');
  print('对照：匹配阈值为 0.60，所以「包含但长度差得远」不再必然过线。');
  print('');

  print('=' * 80);
  print('第二部分：「时长绝对值 6 秒」对不同时长曲目的宽严差异');
  print('=' * 80);
  print('');
  print('${'本地时长'.padRight(14)}'
      '${'6 秒占比'.padRight(14)}'
      '${'按 2% 比例应容忍'.padRight(20)}'
      '按 1.5% 比例应容忍');
  print('-' * 80);
  for (final int d in <int>[30, 60, 90, 120, 180, 240, 300, 420, 600, 900]) {
    final String c1 = '${d}s'.padRight(14);
    final String c2 = '${(6 / d * 100).toStringAsFixed(1)}%'.padRight(14);
    final String c3 = '${(d * 0.02).toStringAsFixed(1)}s'.padRight(20);
    final String c4 = '${(d * 0.015).toStringAsFixed(1)}s';
    print('$c1$c2$c3$c4');
  }
  print('');
  print('读法：当前固定 6 秒，折在 300 秒附近最接近 2%。');
  print('  · 30 秒（铃声/片段）：6 秒 = 20%，松到几乎没有约束');
  print('  · 60 秒：6 秒 = 10%，同样很松');
  print('  · 600 秒（10 分钟）：6 秒 = 1%，同一录音的转码尾差就可能被否掉');
  print('');

  // ---------- 真实曲库 ----------
  final Directory root = Directory(dirArg);
  if (!root.existsSync()) {
    stderr.writeln('曲库不存在：$dirArg');
    exitCode = 2;
    return;
  }
  final List<File> files = root
      .listSync(recursive: true)
      .whereType<File>()
      .where((File f) => _isAudio(f.path))
      .toList()
    ..sort((File a, File b) => a.path.compareTo(b.path));

  print('=' * 80);
  print('第三部分：真实曲库 → ${files.length} 首');
  print('=' * 80);
  print('');

  // 按「艺人 - 歌名」拆出名段，收集歌名段
  final List<String> titles = <String>[];
  int parsed = 0;
  for (final File f in files) {
    final String name = f.uri.pathSegments.last;
    final String stem =
        name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
    final List<String> parts = stem.split(RegExp(r'\s*-\s*'));
    if (parts.length >= 2) {
      parsed++;
      final String title = parts.last.trim();
      if (title.isNotEmpty) titles.add(TextUtil.normCompare(title));
    }
  }
  print('可解析出「艺人 - 歌名」：$parsed 首，取得歌名段 ${titles.length} 条');
  print('');

  // 找出包含关系对，按「长度比」分档统计
  int contained = 0;
  final Map<String, int> bands = <String, int>{
    '<0.2': 0,
    '0.2~0.5': 0,
    '0.5~0.8': 0,
    '>=0.8': 0,
  };
  final List<List<double>> danger = <List<double>>[]; // [ratio, cs, i, j]
  final int n = titles.length;
  for (int i = 0; i < n; i++) {
    for (int j = i + 1; j < n; j++) {
      final String a = titles[i];
      final String b = titles[j];
      if (a.isEmpty || b.isEmpty || a == b) continue;
      if (TextUtil.containsSimilarity(a, b) <= 0) continue;
      contained++;
      final double r =
          a.length >= b.length ? b.length / a.length : a.length / b.length;
      if (r < 0.2) {
        bands['<0.2'] = bands['<0.2']! + 1;
      } else if (r < 0.5) {
        bands['0.2~0.5'] = bands['0.2~0.5']! + 1;
      } else if (r < 0.8) {
        bands['0.5~0.8'] = bands['0.5~0.8']! + 1;
      } else {
        bands['>=0.8'] = bands['>=0.8']! + 1;
      }
      final double cs = TextUtil.smartSimilarity(a, b);
      if (cs >= 0.60 && r < 0.5) {
        danger.add(<double>[r, cs, i.toDouble(), j.toDouble()]);
      }
    }
  }

  print('真实曲库里「一个歌名被另一个整串包含」的对数：$contained');
  print('');
  print('按长度比分档（长度比 = 短串长 / 长串长）：');
  for (final String k in bands.keys) {
    final String label = k.padRight(12);
    print('$label${bands[k]} 对');
  }
  print('');
  print('危险对（长度比 < 0.5 且综合分仍 ≥0.60，即必然过匹配阈值）：${danger.length} 对');
  print('');

  // 按长度比从低到高排序，打印前 8 对（只用序号）
  danger.sort((List<double> x, List<double> y) => x[0].compareTo(y[0]));
  print('最危险的 8 对（序号来自歌名列表，不输出文件名）：');
  print('  序号A  序号B  短串长  长串长  长度比   综合分');
  print('-' * 80);
  for (int k = 0; k < danger.length && k < 8; k++) {
    final List<double> d = danger[k];
    final int i = d[2].toInt();
    final int j = d[3].toInt();
    final String a = titles[i];
    final String b = titles[j];
    final int la = a.length;
    final int lb = b.length;
    final int shortLen = la < lb ? la : lb;
    final int longLen = la < lb ? lb : la;
    print('  ${'$i'.padRight(7)}${'$j'.padRight(7)}'
        '${'$shortLen'.padRight(8)}${'$longLen'.padRight(8)}'
        '${f4(d[0]).padRight(9)}${f4(d[1])}');
  }

  print('');
  print('=' * 80);
  print('第四部分：当前 offerScore 的时长处理实证（标题艺人完全一致，只变时长）');
  print('=' * 80);
  print('');

  void probeDuration(double local, double cand) {
    final OfferScore s = scoreDetail(
      localTitle: '晴天',
      localArtist: '周杰伦',
      localDuration: local,
      candidateTitle: '晴天',
      candidateArtist: '周杰伦',
      candidateDuration: cand,
      source: 'netease',
      chinese: true,
    );
    final String diffPct = ((local - cand).abs() / local * 100).toStringAsFixed(1);
    final String state =
        s.rejected ? '淘汰（${s.reason}）' : '通过 分=${f4(s.score)}';
    print('本地 ${local.toInt()}s，候选差 ${(local - cand).abs().toInt()}s'
            '（$diffPct%）'
        .padRight(46) +
        state);
  }

  print('--- 当前行为：只要差 ≤6 秒就一律通过（不看比例）---');
  for (final int d in <int>[30, 60, 120, 300, 600]) {
    probeDuration(d.toDouble(), (d + 5).toDouble());
  }
  print('');
  print('--- 超过 6 秒：严格模式一律淘汰 ---');
  probeDuration(300, 307);
  probeDuration(600, 607);
  print('');
  print('--- 宽松模式（strictDuration=false）下，标题艺人满分时会放行但压低分 ---');
  final OfferScore loose = scoreDetail(
    localTitle: '晴天',
    localArtist: '周杰伦',
    localDuration: 600,
    candidateTitle: '晴天',
    candidateArtist: '周杰伦',
    candidateDuration: 613,
    source: 'netease',
    chinese: true,
    strictDuration: false,
  );
  print('本地 600s，候选差 13s（2.2%），宽松模式 → '
      '${loose.rejected ? '淘汰' : '通过 分=${f4(loose.score)}'}');

  print('');
  print('=' * 80);
  print('探针结束（纯只读，未改任何文件）');
  print('=' * 80);
}

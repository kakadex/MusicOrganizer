// ignore_for_file: file_names, avoid_print

/// 真实曲库上的匹配能力回归（**离线**，不联网、不读文件名以外的隐私）。
///
/// 目的：证明收紧「包含加分」与「时长比例」后，**能匹配的仍然能匹配**，
/// 没有为了消掉误配而伤害主路径。
///
/// 四项实验（与交接文档 §六之三 四之二 的设计一致，便于直接对比）：
///   A. 自我匹配基线：每首与自己的标签比 → 必须全部通过
///   B. 繁简变形：简体标签 vs 繁体候选 → 必须全部通过
///   C. 装饰变形：加 (feat. X) 后分数应与完全一致相同
///   D. 负样本：不同歌两两组合 → 不能出现高分误判
///
/// 用法：
/// ```bash
/// dart run tools/match_regression.dart --dir D:/MP3X2026
/// ```
///
/// 隐私：只输出数量与分数，不输出任何文件名 / 路径 / 歌名。
library;

import 'dart:io';

import 'package:musicorganizer/core/match/name_parser.dart';
import 'package:musicorganizer/core/match/text_util.dart';
import 'package:musicorganizer/core/model/query.dart';
import 'package:musicorganizer/core/model/tags.dart';
import 'package:musicorganizer/core/source/offer_score.dart';
import 'package:musicorganizer/core/source/tag_source.dart';
import 'package:musicorganizer/core/tag/tag_io.dart';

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

/// 简 → 繁的逆映射样本：只取几个高频字，用于构造「本地简体 vs 候选繁体」。
const Map<String, String> _s2t = <String, String>{
  '们': '們',
  '个': '個',
  '这': '這',
  '爱': '愛',
  '时': '時',
  '间': '間',
  '乐': '樂',
  '声': '聲',
  '梦': '夢',
  '风': '風',
  '云': '雲',
  '来': '來',
};

String _toTrad(String s) {
  final StringBuffer sb = StringBuffer();
  for (final int c in s.codeUnits) {
    final String ch = String.fromCharCode(c);
    sb.write(_s2t[ch] ?? ch);
  }
  return sb.toString();
}

void main(List<String> args) {
  final String? dirArg = _arg(args, '--dir');
  if (dirArg == null || dirArg.isEmpty) {
    stderr.writeln('缺少 --dir。用法：dart run tools/match_regression.dart --dir <曲库目录>');
    exitCode = 2;
    return;
  }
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

  // 取「标题 / 艺人」——与 App 完全同一套口径：文件名解析候选 + 内嵌标签覆盖。
  //
  // 为什么必须走这条链路：本曲库 549 首**内嵌标签全为空**（实测读取零失败但
  // 无 title/artist），真实 App 里靠的就是文件名解析（`NameParser`）。
  // 只读内嵌标签会得到 0 首样本，等于没测。
  final List<Map<String, String>> tags = <Map<String, String>>[];
  int readFail = 0;
  int noParse = 0;
  for (final File f in files) {
    final String name = f.uri.pathSegments.last;
    final String stem =
        name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
    final String ext =
        name.contains('.') ? name.substring(name.lastIndexOf('.') + 1) : '';
    Tags t = Tags();
    try {
      t = TagIO.readLocal(f.readAsBytesSync(), ext);
    } catch (_) {
      readFail++;
    }
    final Query q = Query()
      ..filenameCandidates = NameParser.candidatePairs(stem)
      ..embeddedTags = t.toMap();
    final String title = TagQuery.title(q).trim();
    final String artist = TagQuery.artist(q).trim();
    if (title.isEmpty || artist.isEmpty) {
      noParse++;
      continue;
    }
    tags.add(<String, String>{'title': title, 'artist': artist});
  }

  print('曲库 ${files.length} 首，取得标题+艺人 ${tags.length} 首'
      '（读取失败 $readFail 首，文件名解析不出 $noParse 首）');
  print('');

  /// 打分（标题 / 艺人 完全一致，时长未知 → 走 ds=0.5 分支，与真实联网一致）
  double score(String lt, String la, String ct, String ca) => offerScore(
        localTitle: lt,
        localArtist: la,
        localDuration: null,
        candidateTitle: ct,
        candidateArtist: ca,
        candidateDuration: null,
        source: 'netease',
        chinese: true,
      );

  // ---------- A. 自我匹配基线 ----------
  int aPass = 0;
  int aFail = 0;
  for (final Map<String, String> t in tags) {
    final double s = score(t['title']!, t['artist']!, t['title']!, t['artist']!);
    if (s > 0) {
      aPass++;
    } else {
      aFail++;
    }
  }
  print('A. 自我匹配基线：$aPass 通过 / $aFail 失败');

  // ---------- B. 繁简变形 ----------
  int bPass = 0;
  int bFail = 0;
  for (final Map<String, String> t in tags) {
    final String trad = _toTrad(t['title']!);
    final double s = score(t['title']!, t['artist']!, trad, t['artist']!);
    if (s > 0) {
      bPass++;
    } else {
      bFail++;
    }
  }
  print('B. 繁简变形（本地简体 vs 候选繁体）：$bPass 通过 / $bFail 失败');

  // ---------- C. 装饰变形 ----------
  int cConsistent = 0;
  int cLower = 0;
  double cMin = 1.0;
  for (final Map<String, String> t in tags) {
    final String plain = t['title']!;
    final String decorated = '$plain (feat. 示例合作艺人)';
    final double base = score(plain, t['artist']!, plain, t['artist']!);
    final double deco = score(plain, t['artist']!, decorated, t['artist']!);
    final double diff = (base - deco).abs();
    if (diff < 0.001) {
      cConsistent++;
    } else {
      cLower++;
      if (deco < cMin) cMin = deco;
    }
  }
  print('C. 装饰变形（带 feat. 的分数应与完全同名一致）：'
      '$cConsistent 一致 / $cLower 偏低（最低分 ${cMin.toStringAsFixed(4)}）');

  // ---------- D. 负样本 ----------
  //
  // ## 为什么不能直接两两组合抽 300 对
  //
  // 第一版就是这么写的，结果**无论怎么改包含公式都报 0 误判** —— 因为它测
  // 不到包含分这条路径：随机两首不同歌的歌名几乎不可能互为子串，而且
  // `offerScore` 的艺人门槛（0.50）会先把不同歌手的组合全部淘汰成 -1。
  // 零误判是「构造上不可能失败」，属于假绿检查（2026-12-09 用对照实验发现）。
  //
  // 正确做法：**固定同一个艺人**，只让歌名不同，并且专门挑「一个歌名是另一个
  // 歌名的子串」这种最容易误配的组合 —— 只有这类组合才会走到包含分那条路。
  final Map<String, List<String>> byArtist = <String, List<String>>{};
  for (final Map<String, String> t in tags) {
    final String a = t['artist']!;
    if (a.length < 2) continue;
    byArtist.putIfAbsent(a, () => <String>[]).add(t['title']!);
  }

  int dPairs = 0;
  int dFalsePositive = 0;
  int dContainPairs = 0;
  final List<String> falseSamples = <String>[];
  for (final MapEntry<String, List<String>> e in byArtist.entries) {
    final List<String> titles = e.value;
    if (titles.length < 2) continue;
    for (int i = 0; i < titles.length && i < 12; i++) {
      for (int j = i + 1; j < titles.length && j < 12; j++) {
        final String t1 = titles[i];
        final String t2 = titles[j];
        if (t1 == t2) continue;
        dPairs++;
        // 记录这一对里有没有包含关系（包含分唯一可能起作用的情形）
        final bool hasContains =
            TextUtil.containsSimilarity(TextUtil.normCompare(t1),
                    TextUtil.normCompare(t2)) >
                0;
        if (hasContains) dContainPairs++;
        final double s = score(t1, e.key, t2, e.key);
        // 同艺人、不同歌名，若被判成「很像」就是误配。
        // 阈值取 0.75 与历史口径一致。
        if (s > 0.75) {
          dFalsePositive++;
          if (falseSamples.length < 3) {
            falseSamples.add('${s.toStringAsFixed(4)}（含包含关系=$hasContains）');
          }
        }
      }
    }
  }
  print('D. 同艺人不同歌名的负样本：$dPairs 对，其中含包含关系 $dContainPairs 对');
  print('   高分误判（>0.75）：$dFalsePositive 对'
      '${falseSamples.isEmpty ? '' : '  样本：${falseSamples.join('，')}'}');
  // 自证检查：如果这一批里连一对「包含关系」都没有，说明 D 项测不到
  // 本次改动的对象，结论不可用 —— 明确报出来，不假装通过。
  if (dContainPairs == 0) {
    print('   ⚠ 警告：本批样本里没有包含关系，D 项对包含分改动不敏感，'
        '不能作为「未退化」的证据');
  }

  print('');
  print('判据：A 全通过、B 全通过、C 全部一致、D 零误判 → 匹配能力未退化');
}

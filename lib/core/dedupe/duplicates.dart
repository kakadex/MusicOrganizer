/// 文件名查重（纯逻辑部分）。
///
/// 判定口径（改之前先跑 test/core/dedupe_test.dart）：
/// 1. 归一后整串相同直接并组（只差「(1)」「副本」这类尾巴的就是复制件）；
/// 2. 其余按 bigram 倒排取候选，用 [TextUtil.smartSimilarity] 同时比「整串」与
///    「只留歌名」两路：只看整串时「歌手-歌名」与「歌名」长度差太多，相似度到
///    不了门槛，等于「写了歌手就查不出重复」；
/// 3. 歌名一致时再比艺人：两边都解析得出且明显不同，视为翻唱 / 同名不同曲；
/// 4. 拿不准的一律标 [DuplicateGroup.suspect]，界面据此默认不勾选。
/// 不并入内容哈希链路：[DuplicateGroup.content] 恒为 [DuplicateGroup.contentUnknown]。
///
/// 与 Java 版一致：文件名没写艺人时，调用方可通过 [tagArtist] 传入内嵌标签里的艺人，
/// 用来区分「同名不同歌手（翻唱 / 重名）」与「真的是同一首」。不传则只靠文件名 + 时长。
library;

import 'dart:math' as math;

import '../log/log.dart';
import '../match/text_util.dart';
import '../model/duplicate_group.dart';
import '../model/vfile.dart';
import 'content_sample.dart';

abstract final class Duplicates {
  /// 成组相似度门槛：达到它才算「像同一首」。
  static const double similarityThreshold = 0.90;
  /// 两个艺人名算同一个人的门槛；低于它视为不同歌手（含翻唱）。
  static const double artistSame = 0.80;
  /// 整串比较前的长度比门槛：[find] 的 `threshold` 默认值即此（标题比较不走）。
  static const double minLenRatio = 0.58;
  /// 单个文件最多比较多少个候选 / 单个 bigram 最多取多少倒排项。
  static const int maxPerFile = 500;
  static const int maxPosting = 400;
  /// 占位艺人：等于没写，不能当成一个人去比对。
  static const Set<String> _placeholders = <String>{
    '群星', '合辑', '未知', '未知艺人', '佚名', '未识别',
    'various', 'variousartists', 'unknown', 'unknownartist', 'va', 'ost',
  };
  /// 查找相似文件名分组。
  ///
  /// [threshold] 是**整串比较前的长度比门槛**，不是相似度门槛（后者固定为
  /// [similarityThreshold]）。[durationOf] 返回时长（秒），读不到返回 0 或省略；
  /// 只在名字证据不足或靠包含度命中时调用，调用方应自行缓存。艺人只从文件名解析
  /// （本模块不读标签），解析不出就当信息不全，交给时长复核。
  ///
  /// [tagArtist] 返回内嵌标签里的艺人（归一后的键，空串表示读不到 / 没有）。文件名没写
  /// 艺人时，用它区分翻唱 / 重名 —— 这是「同名不同歌手」不被误判为重复的关键。调用方
  /// 应自行缓存（同一首只解析一次）。不传则只靠文件名 + 时长，与旧行为一致。
  static List<DuplicateGroup> find(List<VFile> files,
      {double threshold = minLenRatio,
      double Function(VFile)? durationOf,
      String Function(VFile)? tagArtist}) {
    final List<VFile> audio = <VFile>[];
    for (final VFile f in files) {
      if (!f.dir && f.audio()) audio.add(f);
    }
    final int total = audio.length;
    if (total == 0) return <DuplicateGroup>[];
    final List<String> keys = List<String>.filled(total, '');
    final List<String> titles = List<String>.filled(total, '');
    final List<String> artists = List<String>.filled(total, '');
    for (int i = 0; i < total; i++) {
      keys[i] = DuplicateGroup.normalizeDuplicateKey(audio[i].stem());
      titles[i] = DuplicateGroup.titleKeyOf(audio[i].stem());
      artists[i] = DuplicateGroup.artistKeyOf(audio[i].stem());
    }
    // 内嵌标签艺人（与文件名艺人互补）：文件名没写艺人时靠它区分翻唱 / 重名。
    // 只在「歌名一致但文件名没写艺人」这种最容易误判的分支用到。
    final List<String> tagArtists = List<String>.filled(total, '');
    if (tagArtist != null) {
      for (int i = 0; i < total; i++) {
        tagArtists[i] =
            _artistOf(DuplicateGroup.normalizeDuplicateKey(tagArtist(audio[i])));
      }
    }
    // 有效艺人：内嵌标签优先（标签比文件名可靠），文件名没有才用内嵌标签。
    // 文件名的「艺人」常常是解析反了的歌名（曲库常见「歌名-歌手」写法），
    // 拿它当唯一依据会把同一歌手的一整片歌错并成一组。
    String effArtist(int i) =>
        tagArtists[i].isNotEmpty ? tagArtists[i] : artists[i];
    final _UnionFind uf = _UnionFind(total);
    // 归一后整串相同：先并组，后面不必再两两算相似度。但同名且「已知艺人明确不同」
    // 的（翻唱 / 重名）不当重复 —— 文件名没写艺人时靠内嵌标签艺人补刀。byKey 簇很小，
    // 两两比对代价可忽略。
    final Map<String, List<int>> byKey = <String, List<int>>{};
    for (int i = 0; i < total; i++) {
      if (keys[i].isEmpty) continue;
      byKey.putIfAbsent(keys[i], () => <int>[]).add(i);
    }
    for (final MapEntry<String, List<int>> entry in byKey.entries) {
      final List<int> list = entry.value;
      for (int a = 0; a < list.length; a++) {
        for (int b = a + 1; b < list.length; b++) {
          final String ea = effArtist(list[a]);
          final String eb = effArtist(list[b]);
          if (ea.isNotEmpty &&
              eb.isNotEmpty &&
              TextUtil.smartSimilarity(ea, eb) < artistSame) {
            continue; // 同名不同歌手：不是同一首，不并组
          }
          uf.union(list[a], list[b]);
        }
      }
    }
    // bigram 倒排：只和共享至少一个二字组的文件比，避免 O(n²)。
    final Map<String, List<int>> inverted = <String, List<int>>{};
    for (int i = 0; i < total; i++) {
      if (keys[i].length < 2) continue;
      for (final String gram in _bigrams(keys[i])) {
        inverted.putIfAbsent(gram, () => <int>[]).add(i);
      }
    }
    final Set<int> compared = <int>{};
    final List<bool> unsure = List<bool>.filled(total, false);
    final Map<String, double> durCache = <String, double>{};
    for (int i = 0; i < total; i++) {
      if (keys[i].length < 2) continue;
      final Set<int> candidates = <int>{};
      for (final String gram in _bigrams(keys[i])) {
        candidates.addAll((inverted[gram] ?? const <int>[]).take(maxPosting));
      }
      final List<int> sorted = candidates.toList()..sort();
      int count = 0;
      for (final int other in sorted) {
        if (other == i) continue;
        final int pair = i < other ? i * total + other : other * total + i;
        if (!compared.add(pair)) continue;
        final String otherKey = keys[other];
        if (otherKey.isEmpty) continue;
        final String t1 = titles[i];
        final String t2 = titles[other];
        final bool bothTitles = t1.isNotEmpty && t2.isNotEmpty;
        bool matched;
        bool containsDriven = false;
        // 名字证据「强」：整串相同（复制尾巴）或歌名一致（只差歌手前缀）。
        bool strongName = false;
        // 艺人信息不全时名字不足以定论，必须靠时长。
        bool needDuration = false;
        if (keys[i] == otherKey) {
          // 归一后整串相同（复制尾巴）：默认当复制件；但两端都解析得出艺人且明显不同时，
          // 这是「同名不同歌手」，不当重复（文件名没写艺人时靠内嵌标签艺人补刀）。
          final String a1 = effArtist(i);
          final String a2 = effArtist(other);
          if (a1.isNotEmpty && a2.isNotEmpty) {
            matched = TextUtil.smartSimilarity(a1, a2) >= artistSame;
            strongName = matched;
          } else {
            matched = true;
            strongName = true;
          }
        } else if (bothTitles && t1 == t2) {
          final String a1 = effArtist(i);
          final String a2 = effArtist(other);
          if (a1.isNotEmpty && a2.isNotEmpty) {
            matched = TextUtil.smartSimilarity(a1, a2) >= artistSame;
            strongName = matched;
          } else {
            matched = true;
            strongName = true;
            needDuration = true;
          }
        } else {
          // 歌名相似只有在「两边确实是同一首歌/同一个歌手」时才作数。
          // 文件名的艺人段常常解析反了（曲库常见「歌名-歌手」写法），
          // 所以这里用「艺人段是否冲突」来给歌名相似度设闸：两边艺人段都解析得出
          // 且明显不同 → 不是同一首，歌名再像也不并组。
          final bool artistOk = artists[i].isEmpty ||
              artists[other].isEmpty ||
              TextUtil.smartSimilarity(artists[i], artists[other]) >= artistSame;
          double fullScore = 0;
          if (_lengthGateOk(keys[i], otherKey, threshold)) {
            fullScore = TextUtil.smartSimilarity(keys[i], otherKey);
          }
          final double titleScore =
              (bothTitles && artistOk) ? TextUtil.smartSimilarity(t1, t2) : 0;
          matched = math.max(fullScore, titleScore) >= similarityThreshold;
          if (matched) {
            // 哪一路分数高就按哪一路的包含度判定「证据是不是只靠包含度」
            containsDriven = (titleScore >= fullScore
                    ? TextUtil.containsSimilarity(t1, t2)
                    : TextUtil.containsSimilarity(keys[i], otherKey)) >=
                similarityThreshold;
          }
        }
        if (matched && (strongName || containsDriven || needDuration)) {
          // 同名同大小基本就是一份副本，不做 IO；其余都要拿时长复核：
          // 「歌名 (1)」完全可能是「前后各切掉一段」的剪辑版。
          final bool identicalCopy = strongName &&
              !needDuration &&
              audio[i].stem() == audio[other].stem() &&
              audio[i].size > 0 &&
              audio[i].size == audio[other].size;
          if (!identicalCopy) {
            final double d1 = _duration(durationOf, durCache, audio[i]);
            final double d2 = _duration(durationOf, durCache, audio[other]);
            if (d1 > 0 && d2 > 0) {
              final double tol = math.max(3.0, math.max(d1, d2) * 0.02);
              if ((d1 - d2).abs() > tol) {
                if (needDuration) {
                  matched = false; // 艺人信息不全、长度又不同 → 多半是翻唱
                } else if (strongName) {
                  unsure[i] = true; // 名字像但时长差很多：剪辑版，标疑似
                  unsure[other] = true;
                } else {
                  matched = false;
                }
              }
            } else {
              unsure[i] = true; // 读不到时长：列出来但不敢默认勾选
              unsure[other] = true;
            }
          }
        }
        if (matched) uf.union(i, other);
        if (++count >= maxPerFile) break;
      }
    }
    final Map<int, DuplicateGroup> clusters = <int, DuplicateGroup>{};
    for (int i = 0; i < total; i++) {
      final DuplicateGroup group =
          clusters.putIfAbsent(uf.find(i), () => DuplicateGroup(keys[i]));
      final VFile f = audio[i];
      group.files.add(DuplicateItem(f, f.pathAfterRoot(), f.size, null));
      if (unsure[i]) {
        group.suspect = true;
      }
    }
    final List<DuplicateGroup> out = <DuplicateGroup>[];
    for (final DuplicateGroup group in clusters.values) {
      if (group.files.length < 2) continue;
      for (final DuplicateItem it in group.files) {
        if (it.duration != null && it.duration! > 0) continue;
        final double d = _duration(durationOf, durCache, it.file);
        if (d > 0) it.duration = d;
      }
      group.score = _groupScore(group);
      // 相似度没到「确证」档的也标疑似：0.90~0.95 之间确实可能是不同版本
      group.suspect = group.suspect || group.score < DuplicateGroup.highConfidence;
      out.add(group);
    }
    // 稳定排序：文件多的在前，其次省得多，最后按名字，界面顺序不会每次乱跳
    out.sort((DuplicateGroup a, DuplicateGroup b) {
      final int byCount = b.files.length - a.files.length;
      if (byCount != 0) return byCount;
      final int w = b.wastedBytes() - a.wastedBytes();
      return w != 0 ? w : a.key.compareTo(b.key);
    });
    return out;
  }

  /// 疑似组的内容核验：拿不准的组去比对「大小 + 首尾各 64KB」。
  ///
  /// 文件名只给线索，内容才给结论：
  /// - 全部内容一致 → [DuplicateGroup.contentSame]，取消「疑似」，升为确证重复；
  /// - 内容对不上 → [DuplicateGroup.contentDiff]，说明只是名字像（不同版本 / 翻唱），
  ///   **不是同一份文件**，不能当重复删；
  /// - 有文件读不到 → [DuplicateGroup.contentUnknown]，维持「疑似」，交给用户判断。
  ///
  /// ## ⚠ 2026-12-11 修：原来只核验「疑似」组，转 MP3 的重复被整组跳过
  ///
  /// 旧实现第一行是 `if (!g.suspect) continue;`，本意是「名字证据本来就强的组
  /// 不必再花 IO」。但这个前提有个漏洞：**它假设了「名字相同 = 同一份文件」**。
  ///
  /// 用户转 MP3 的场景恰好打破这个假设——同一个源转 3 次，产出
  /// `歌.mp3` / `歌 (1).mp3` / `歌 (2).mp3`，名字归一后完全相同
  /// → `score=1.0` → **不算疑似** → 被 `continue` 整组跳过。
  /// 实测（探针复现）：3 组全部 `content=0`（从未核验），指纹比对 0 次，
  /// 「深度核验」按钮根本不显示。
  ///
  /// 而 mp3 编码器每次写出的字节**本来就不同**（填充 / 时间戳 / VBR 帧长），
  /// 也就是说这批文件「名字相同但字节不同」，**正是最需要核验的那一类**。
  ///
  /// 更糟的是：这些组因为没核验，`content` 保持 `contentUnknown`，
  /// 被界面归进「重复」区并**默认勾选删除**——用户并不知道它们其实从未被验证过。
  ///
  /// 现在：**所有组都做字节核验**。代价是每组多读 3×64KB
  /// （`ContentReader.sample`，小文件自动更少），换来「转 MP3 的重复能被真正核验」。
  ///
  /// ## 指纹兜底（[fingerprint] 参数，2026-12-09 新增）
  ///
  /// 字节比对是**逐字节相等**，所以「同一录音不同码率 / 改过标签」会被判成
  /// [DuplicateGroup.contentDiff] —— 用户看到「只是名字像」就不敢删，这是漏判。
  ///
  /// 实测（549 首真实曲库）：5 组疑似重复**全部**被判 contentDiff，
  /// 其中 **4 组（80%）** 用声学指纹复核后确认是同一录音。
  ///
  /// **但代价很大**：完整链路（解码 + 指纹）实测 **489ms/首**，
  /// 5 组 10 首要 **4.9 秒**（对比不做兜底的 117ms，慢 43 倍）。
  ///
  /// 所以这个参数**默认关闭**，由界面上的「深度核验」按钮显式开启。
  /// 传入时 [fingerprint] 返回相似度（0..1），≥[fingerprintThreshold] 视为同一录音。
  static Future<void> verifyContent(List<DuplicateGroup> groups,
      Future<ContentSample?> Function(VFile) sample,
      {Future<double?> Function(VFile a, VFile b)? fingerprint,
      double fingerprintThreshold = 0.5,
      void Function(int done, int total)? onFingerprintProgress}) async {
    // 先做字节核验，把「字节不同」的组收集起来（只有它们才值得跑指纹）
    final List<DuplicateGroup> needFingerprint = <DuplicateGroup>[];

    for (final DuplicateGroup g in groups) {
      // 2026-12-11：不再 `if (!g.suspect) continue;` —— 所有组都要核验。
      // 原因见方法注释：转 MP3 的重复组 `suspect=false` 却被整组跳过。
      ContentSample? first;
      bool anyMissing = false;
      bool differs = false;
      for (final DuplicateItem it in g.files) {
        final ContentSample? s = await sample(it.file);
        if (s == null) {
          anyMissing = true;
          continue;
        }
        if (first == null) {
          first = s;
        } else if (!first.sameAs(s)) {
          differs = true;
          break;
        }
      }
      if (differs) {
        g.content = DuplicateGroup.contentDiff;
        // 字节不同 → 候选兜底对象（调用方没给 fingerprint 就不做）
        if (fingerprint != null && g.files.length >= 2) needFingerprint.add(g);
      } else if (first != null && !anyMissing) {
        g.content = DuplicateGroup.contentSame;
        g.suspect = false; // 内容逐字节一致 → 确证
      } else {
        g.content = DuplicateGroup.contentUnknown;
      }
    }

    // 指纹兜底：只对「字节不同」的组跑，且逐组回调进度（界面要显示等待）
    if (needFingerprint.isEmpty) return;
    for (int i = 0; i < needFingerprint.length; i++) {
      final DuplicateGroup g = needFingerprint[i];
      onFingerprintProgress?.call(i, needFingerprint.length);
      try {
        // 2026-12-10 修 H-6：原来只比对 files[0] 与 files[1]。
        //
        // 一组可能有 3 个及以上文件（「歌名(1).mp3」/「歌名(2).mp3」/
        // 「歌名(3).mp3」）。只看前两个就下结论 → 第 3 个哪怕完全是另一首
        // （翻唱 / 现场 / 剪辑版），整组也被判成「内容一致」并搬进「重复」区，
        // 还会按 recommendRemove 自动勾选待删 —— 确认删除后不可逆。
        //
        // 现在改成两两全比：任意一对低于阈值就维持 contentDiff，不整组放行。
        // 代价是 n 个文件多跑 C(n,2) 次指纹（组一般只有两三个，可接受）。
        double? minSim;
        bool anyFailed = false;
        for (int a = 0; a < g.files.length && !anyFailed; a++) {
          for (int b = a + 1; b < g.files.length; b++) {
            final double? sim = await fingerprint!(g.files[a].file, g.files[b].file);
            if (sim == null) {
              // 有一个解不出来就不能给整组盖章
              anyFailed = true;
              break;
            }
            if (minSim == null || sim < minSim) minSim = sim;
            if (sim < fingerprintThreshold) {
              // 已确认这一对不是同一录音，整组维持 contentDiff
              anyFailed = true;
              break;
            }
          }
        }
        if (!anyFailed && minSim != null && minSim >= fingerprintThreshold) {
          // 所有两两组合都确认是同一录音：改判「内容一致」，取消「疑似」
          g.content = DuplicateGroup.contentSame;
          g.suspect = false;
          g.fingerprintScore = minSim;
        }
        // 有任一对低于阈值 / 解码失败：维持 contentDiff
        // 2026-12-10 修 M-5：跑过就要置 fingerprintRan，无论出没出结果。
        // 否则界面分不清「没跑过（可点）」与「跑过但没分（别让他白等）」。
        g.fingerprintRan = true;
      } catch (e) {
        // 2026-12-10 修 M-1：原来 catch (_) 完全吞掉，全失败时用户只看到
        // 「0 组确认」，无法区分「真的都不同」和「整批都崩了」。
        // 只记序号与异常类型，不记文件名/路径（符合 Log.sanitize 口径）。
        Log.warn('[Duplicates] 指纹复核第 ${i + 1} 组失败：${e.runtimeType}');
        // 2026-12-10 修 M-5：整组跑崩了也算「跑过」，否则用户会反复点。
        g.fingerprintRan = true;
      }
    }
    onFingerprintProgress?.call(needFingerprint.length, needFingerprint.length);
  }
  /// 组内最高相似度（组一般只有两三个文件，两两比较代价可忽略）。
  static double _groupScore(DuplicateGroup group) {
    double best = 0;
    for (int i = 0; i < group.files.length; i++) {
      final VFile fa = group.files[i].file;
      final String a = DuplicateGroup.normalizeDuplicateKey(fa.stem());
      final String ta = DuplicateGroup.titleKeyOf(fa.stem());
      for (int j = i + 1; j < group.files.length; j++) {
        final VFile fb = group.files[j].file;
        final String b = DuplicateGroup.normalizeDuplicateKey(fb.stem());
        final String tb = DuplicateGroup.titleKeyOf(fb.stem());
        if (a == b) return 1.0;
        // 只差艺人前缀按确证算；但两边艺人明确不同（翻唱 / 重名）不按确证
        if (ta.isNotEmpty && ta == tb) {
          final String aa = DuplicateGroup.artistKeyOf(fa.stem());
          final String ab = DuplicateGroup.artistKeyOf(fb.stem());
          final bool both = aa.isNotEmpty && ab.isNotEmpty;
          if (!both || TextUtil.smartSimilarity(aa, ab) >= artistSame) return 1.0;
        }
        final double s = math.max(TextUtil.smartSimilarity(a, b),
            TextUtil.smartSimilarity(ta, tb));
        if (s > best) best = s;
      }
    }
    return best;
  }
  static String _artistOf(String key) => _placeholders.contains(key) ? '' : key;
  static bool _lengthGateOk(String a, String b, double threshold) {
    final int min = math.min(a.length, b.length), max = math.max(a.length, b.length);
    return min > 0 && min / max >= threshold;
  }
  static Set<String> _bigrams(String text) {
    if (text.length < 2) return <String>{text};
    return <String>{
      for (int i = 0; i + 2 <= text.length; i++) text.substring(i, i + 2),
    };
  }
  /// 取时长（带缓存）；来源为 null 或读失败都按「未知」返回 0。
  static double _duration(
      double Function(VFile)? src, Map<String, double> cache, VFile file) {
    if (src == null) return 0;
    final String key = file.docId.isEmpty ? file.name : file.docId;
    final double? cached = cache[key];
    if (cached != null) return cached;
    double value = 0;
    try {
      value = src(file);
    } catch (_) {
      value = 0;
    }
    if (value.isNaN || value < 0) value = 0;
    cache[key] = value;
    return value;
  }
}
/// 并查集：只需合并与查根。
class _UnionFind {
  _UnionFind(int size) : _parent = List<int>.generate(size, (int i) => i);
  final List<int> _parent;
  int find(int x) => _parent[x] == x ? x : (_parent[x] = find(_parent[x]));

  void union(int a, int b) {
    final int ra = find(a);
    final int rb = find(b);
    if (ra != rb) _parent[rb] = ra;
  }
}

/// 标签文本解码的公共容错层。
///
/// ID3 / Vorbis Comment / MP4 atom 都规定文本用 UTF-8，但国产工具链实际写出的
/// 常常不是 UTF-8。这里兜住三类：GBK 冒充 UTF-8、双重编码、真 UTF-8 标 enc=0。
/// 判断依据是「严格 UTF-8 能否解码」+「解出来有没有汉字」，不是靠猜。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'big5_table.dart';
import 'gbk_table.dart';

/// 标签文本解码容错层（纯 Dart）。
abstract final class TagText {
  /// `encoding=3`（UTF-8）的解码，带 GBK 回退与双重编码反解。
  static String decodeUtf8(Uint8List? payload) {
    if (payload == null || payload.isEmpty) return '';
    final String? strict = strictUtf8(payload);
    if (strict != null) {
      final String? fixed = undoDoubleEncoding(strict);
      return stripNul(fixed ?? strict);
    }
    // 非法 UTF-8：多半是 GBK 冒充
    final String? gbk = tryGbk(payload);
    if (gbk != null) return stripNul(gbk);
    return stripNul(utf8.decode(payload, allowMalformed: true));
  }

  /// `encoding=0`（ISO-8859-1）的解码。
  static String decodeLatin1OrGbk(Uint8List? payload) {
    if (payload == null || payload.isEmpty) return '';
    // ① 有的工具把 UTF-8 文本写成 enc=0：严格 UTF-8 解出后判断它「像不像真人写的文本」。
    //
    // 为什么要判，而不是「能解就信」：GBK 汉字双字节 [C2..DF][80..BF] 恰好也是
    // 合法 UTF-8，解出来是 U+0080..U+07FF 的非 ASCII 字符。这类误解的产物有共同特征
    // —— 全是孤立的非 ASCII 码点，周围没有成串的 ASCII 字母。真人写的拉丁文本
    // （café / München / AC·DC）一定有连续 ASCII 字母。
    //
    // 也不能退回 HEAD 的「必须含 CJK 才信」：那样 café / München / Ångström
    // 全被当 GBK 解坏（实测 11/16 错）。
    final String? strict = strictUtf8(payload);
    if (strict != null && _looksLikeRealText(strict)) return stripNul(strict);
    final String latin = String.fromCharCodes(payload);
    if (!looksLikeGbk(payload)) return stripNul(latin);
    final String? gbk = tryGbk(payload);
    if (gbk != null) return stripNul(gbk);
    return stripNul(latin);
  }

  /// 判断「严格 UTF-8 解出来的东西」像不像真人写的文本。
  ///
  /// 用于区分两种撞车：
  /// - 真 UTF-8 的拉丁/中文文本（café、München、周杰伦·叶惠美）→ true
  /// - GBK 汉字被误当 UTF-8 解出的乱码（`小`=D0 A1 解成 `С`）→ false
  ///
  /// 判据（实测调优，见 tools 里的对照实验）：
  /// 1. 含 CJK → 真中文文本，接受；
  /// 2. 含真 C1 控制码（U+0080..U+009F）→ 不可能是自然语言，拒绝；
  /// 3. 有 ≥2 个连续 ASCII 字母 → 像自然语言，接受（café、AC·DC、Live）；
  /// 4. 否则（孤立非 ASCII 码点）→ 判为 GBK 误解，拒绝。
  ///
  /// 第 3 条是关键：GBK 误解出的全是孤立码点，凑不出连续字母串。
  static bool _looksLikeRealText(String s) {
    if (s.isEmpty) return false;
    if (containsCjk(s)) return true;
    int best = 0;
    int run = 0;
    bool hasCyrGreek = false;
    for (final int c in s.codeUnits) {
      // 真正的控制码（C1 区的 00-9F）—— 自然语言不用
      if (c >= 0x80 && c <= 0x9F) return false;
      // 西里尔 / 希腊字母：GBK 一级字区误解出来正好落这里
      if (c >= 0x0370 && c <= 0x04FF) hasCyrGreek = true;
      if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) {
        run++;
        if (run > best) best = run;
      } else {
        run = 0;
      }
    }
    // 有西里尔/希腊却凑不出连续字母 → GBK 误解
    if (hasCyrGreek && best < 2) return false;
    return best >= 2;
  }

  /// 反解「GBK → 当成 Latin-1 → 再编码成 UTF-8」这一层错；不像时返回 null。
  static String? undoDoubleEncoding(String s) {
    if (s.isEmpty || containsCjk(s)) return null;
    int high = 0;
    for (final int c in s.codeUnits) {
      if (c < 0x80) continue;
      if (c > 0xFF) return null;
      high++;
    }
    if (high < 2) return null;
    final Uint8List bytes = Uint8List.fromList(s.codeUnits);
    final String? gbk = tryGbk(bytes);
    if (gbk == null) return null;
    // 守卫：只在「反解结果确实更像中文」时才采纳。
    //
    // 为什么不能只看输入：真 UTF-8 重音文本（Ångström / Señor Muñoz / Mötley Crüe）
    // 同样满足「≥2 个非 ASCII 且全 ≤U+00FF」，反解后得到「舗gstr鰉」「Se駉r Mu駉z」
    // —— 看似含汉字，其实是零散单字夹在字母里，是误判。
    //
    // 为什么不能只看「有没有连续 ASCII 字母」：真实曲库里有
    // 「QQÒôÀÖ」（QQ音乐的 GBK 双重编码），前缀 QQ 是字母，会被误放过。
    //
    // 可靠判据（实测 8/8 全对）：反解结果出现 **≥2 个连续汉字**、
    // 而原文一个汉字都没有 —— 这是真中文标签才有的形态。
    // 真重音文本反解出的汉字是孤立的（每处只有 1 个），过不了这一关。
    if (_longestCjkRun(gbk) >= 2) return gbk;
    return null;
  }

  /// 最长连续汉字个数（用于区分「成片中文」与「零散单字」）。
  static int _longestCjkRun(String s) {
    int best = 0;
    int run = 0;
    for (final int c in s.codeUnits) {
      if (c >= 0x4E00 && c <= 0x9FFF) {
        run++;
        if (run > best) best = run;
      } else {
        run = 0;
      }
    }
    return best;
  }

  /// 严格 UTF-8 解码；非法返回 null。
  static String? strictUtf8(Uint8List payload) {
    try {
      return utf8.decode(payload, allowMalformed: false);
    } catch (_) {
      return null;
    }
  }

  /// 按 GBK 解码；结果没有汉字、或含替换字符时返回 null。
  static String? tryGbk(Uint8List payload) {
    if (payload.isEmpty) return null;
    final String gbk = decodeGbk(payload);
    if (containsCjk(gbk) && !gbk.contains('\uFFFD')) return gbk;
    return null;
  }

  /// GBK 字节 → Unicode（单字节 ASCII + 双字节区查表）。
  static String decodeGbk(Uint8List payload) {
    final StringBuffer sb = StringBuffer();
    int i = 0;
    while (i < payload.length) {
      final int b = payload[i];
      if (b < 0x80) {
        sb.writeCharCode(b);
        i++;
      } else if (i + 1 < payload.length &&
          b >= 0x81 &&
          b <= 0xFE &&
          payload[i + 1] >= 0x40 &&
          payload[i + 1] <= 0xFE &&
          payload[i + 1] != 0x7F) {
        final int trail = payload[i + 1];
        final int trailOff = trail - 0x40 - (trail > 0x7F ? 1 : 0);
        final int idx = (b - 0x81) * 190 + trailOff;
        sb.writeCharCode(gbkTable.codeUnitAt(idx));
        i += 2;
      } else {
        sb.writeCharCode(0xFFFD);
        i++;
      }
    }
    return sb.toString();
  }

  /// 按 Big5 解码（繁体中文旧工具链常用）；未映射位置给 U+FFFD。
  static String decodeBig5(Uint8List payload) {
    final StringBuffer sb = StringBuffer();
    int i = 0;
    while (i < payload.length) {
      final int b = payload[i];
      if (b < 0x80) {
        sb.writeCharCode(b);
        i++;
      } else if (i + 1 < payload.length &&
          b >= 0xA1 &&
          b <= 0xF9 &&
          ((payload[i + 1] >= 0x40 && payload[i + 1] <= 0x7E) ||
              payload[i + 1] >= 0xA1)) {
        final int trail = payload[i + 1];
        final int trailOff =
            trail <= 0x7E ? trail - 0x40 : trail - 0xA1 + 63;
        final int idx = (b - 0xA1) * 157 + trailOff;
        sb.writeCharCode(big5Table.codeUnitAt(idx));
        i += 2;
      } else {
        sb.writeCharCode(0xFFFD);
        i++;
      }
    }
    return sb.toString();
  }

  /// 按 Big5 解码；结果没有汉字、或含替换字符时返回 null。
  static String? tryBig5(Uint8List payload) {
    if (payload.isEmpty) return null;
    final String big5 = decodeBig5(payload);
    if (containsCjk(big5) && !big5.contains('\uFFFD')) return big5;
    return null;
  }

  static bool looksLikeGbk(Uint8List b) {
    for (int i = 0; i + 1 < b.length; i++) {
      final int h = b[i];
      final int l = b[i + 1];
      if (h >= 0x81 && h <= 0xFE && l >= 0x40 && l <= 0xFE && l != 0x7F) {
        return true;
      }
    }
    return false;
  }

  /// 是否含汉字（基本区）。
  static bool containsCjk(String? s) {
    if (s == null) return false;
    for (final int c in s.codeUnits) {
      if (c >= 0x4E00 && c <= 0x9FFF) return true;
    }
    return false;
  }

  /// 截断到第一个 NUL。
  static String stripNul(String? s) {
    if (s == null) return '';
    final int i = s.indexOf('\u0000');
    return i < 0 ? s : s.substring(0, i);
  }
}

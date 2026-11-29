/// TagText 文本解码判据的回归测试。
///
/// 锁住的三个历史问题：
/// - 高-1：GBK 汉字被当 UTF-8 解成拉丁/西里尔乱码（1856 个字）；
/// - 高-1：真 UTF-8 的符号文本被当 GBK 解坏；
/// - 高-2：真 UTF-8 重音文本被 undoDoubleEncoding 误反解成乱码。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/tag/tag_text.dart';

Uint8List bytesOf(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('decodeLatin1OrGbk（encoding=0 兜底）', () {
    test('GBK 汉字全部解对 —— 高-1 回归（抽样）', () {
      // 这四个曾被解成 С / һ / ʮ / ȥ
      expect(TagText.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xD0, 0xA1])), '小');
      expect(TagText.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xD2, 0xBB])), '一');
      expect(TagText.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xCA, 0xAE])), '十');
      expect(TagText.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xC8, 0xA5])), '去');
      expect(TagText.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xD1, 0xA9])), '雪');
      expect(TagText.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xD2, 0xB6])), '叶');
    });

    test('C2 段的 GBK 汉字不被解成 C1 符号 —— F-1 回归', () {
      expect(TagText.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xC2, 0xA5])), '楼');
      expect(TagText.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xC2, 0xA1])), '隆');
    });

    test('真 UTF-8 重音文本原样返回 —— T-09 回归', () {
      for (final String s in <String>[
        'café',
        'München',
        'Ångström',
        'Señor Muñoz',
        'Björk',
        'Zürich',
        'naïve',
      ]) {
        expect(TagText.decodeLatin1OrGbk(bytesOf(s)), s, reason: '应原样返回 $s');
      }
    });

    test('真 UTF-8 的符号文本原样返回 —— 高-1 回归', () {
      for (final String s in <String>[
        'AC·DC',
        '王菲 · 红豆',
        '周杰伦·叶惠美',
        '周杰伦 © 2003',
        '索尼音乐®',
        '陈奕迅 «Live»',
      ]) {
        expect(TagText.decodeLatin1OrGbk(bytesOf(s)), s, reason: '应原样返回 $s');
      }
    });

    test('纯 ASCII 不受影响', () {
      expect(TagText.decodeLatin1OrGbk(bytesOf('Hello')), 'Hello');
      expect(TagText.decodeLatin1OrGbk(bytesOf('Track 01')), 'Track 01');
      expect(TagText.decodeLatin1OrGbk(Uint8List(0)), '');
    });

    test('拉丁-1 单字节仍按 latin1 处理', () {
      // E9 单字节不是合法 UTF-8，也不是 GBK 双字节 → latin1 的 é
      expect(
        TagText.decodeLatin1OrGbk(Uint8List.fromList(<int>[0x63, 0x61, 0x66, 0xE9])),
        'café',
      );
    });
  });

  group('decodeUtf8（encoding=3）—— 高-2 回归', () {
    test('多重重音文本不被 undoDoubleEncoding 误反解', () {
      // 条件：≥2 个非 ASCII 且全 ≤U+00FF，曾触发 GBK 反解：
      // Ångström -> 舗gstr鰉、Señor Muñoz -> Se駉r Mu駉z、Mötley Crüe -> M鰐ley Cr黣
      for (final String s in <String>[
        'Ångström',
        'Señor Muñoz',
        'Mötley Crüe',
        'Ångström & Björk',
      ]) {
        expect(TagText.decodeUtf8(bytesOf(s)), s, reason: '应原样返回 $s');
      }
    });

    test('单个重音仍正常', () {
      for (final String s in <String>['café', 'München', 'Björk', 'Zürich']) {
        expect(TagText.decodeUtf8(bytesOf(s)), s);
      }
    });

    test('真正的双重编码仍能反解回来', () {
      // GBK「谢霆锋」= D0 BB F6 AA B7 E6 → 当 Latin-1 读 → 再 UTF-8 编码
      const List<int> gbk = <int>[0xD0, 0xBB, 0xF6, 0xAA, 0xB7, 0xE6];
      final String asLatin1 = String.fromCharCodes(gbk);
      final Uint8List doubleEncoded = bytesOf(asLatin1);
      expect(TagText.decodeUtf8(doubleEncoded), '谢霆锋');
    });

    test('带 ASCII 前缀的双重编码也要反解（真实曲库回归）', () {
      // 真实样本 Michael Jackson - Beat It.mp3 的 TCOP 帧：
      // 「QQ音乐」被双重编码成 "QQÒôÀÖ"。
      // 曾因「前缀 QQ 是连续 ASCII 字母」被误判成真人拉丁文本而放过，
      // 表现为用户看到 "QQÒôÀÖ"。
      const List<int> gbk = <int>[0x51, 0x51, 0xD2, 0xF4, 0xC0, 0xD6];
      expect(TagText.decodeUtf8(bytesOf(String.fromCharCodes(gbk))), 'QQ音乐');
    });

    test('带 ASCII 中缀与后缀的双重编码也要反解', () {
      // 真实样本 小曾-军中绿花.mp3 的 TOPE 帧：
      // 「中国士兵音乐网- www.5281.net」
      const List<int> gbk = <int>[
        0xD6, 0xD0, 0xB9, 0xFA, 0xCA, 0xBF, 0xB1, 0xF8, 0xD2, 0xF4, 0xC0, 0xD6,
        0xCD, 0xF8,
      ];
      final String withAscii =
          '${String.fromCharCodes(gbk)}- www.5281.net';
      expect(TagText.decodeUtf8(bytesOf(withAscii)),
          '中国士兵音乐网- www.5281.net');
    });

    test('GBK 冒充 UTF-8 仍能解出', () {
      expect(
        TagText.decodeUtf8(Uint8List.fromList(<int>[0xD0, 0xBB, 0xF6, 0xAA, 0xB7, 0xE6])),
        '谢霆锋',
      );
    });

    test('损坏字节不抛异常', () {
      expect(() => TagText.decodeUtf8(Uint8List.fromList(<int>[0x41, 0xFF, 0xFE, 0x42])),
          returnsNormally);
      expect(TagText.decodeUtf8(Uint8List(0)), '');
    });

    test('中文与 ASCII 回归', () {
      for (final String s in <String>['Hello', '周杰伦', '王菲 · 红豆', '周杰伦·叶惠美']) {
        expect(TagText.decodeUtf8(bytesOf(s)), s);
      }
    });
  });
}

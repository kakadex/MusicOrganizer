import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/tag/flac.dart';
import 'package:musicorganizer/core/tag/id3.dart';
import 'package:musicorganizer/core/tag/tag_io.dart';

import '../support/gen.dart';

void main() {
  test('MP3 没有 ID3 标签 —— 头部就够', () {
    final Uint8List plain =
        Uint8List.fromList(List<int>.filled(4096, 0xFF));
    expect(TagIO.tagFitsCopy(plain, '.mp3'), isTrue);
  });

  test('MP3 写好 ID3 —— 完整文件判定为够', () {
    Uint8List mp3 = Uint8List.fromList(List<int>.filled(4096, 0xFF));
    mp3 = Id3.rewrite(mp3, <String, String>{'title': '头部测试', 'artist': '测试歌手'});
    expect(TagIO.tagFitsCopy(mp3, '.mp3'), isTrue);
    expect(Id3.read(mp3).get('title'), '头部测试');
  });

  test('MP3 头部被截断在标签中间 —— 判为不够', () {
    Uint8List mp3 = Uint8List.fromList(List<int>.filled(4096, 0xFF));
    mp3 = Id3.rewrite(mp3, <String, String>{'title': '头部测试', 'artist': '测试歌手'});
    final int tagLen = mp3.length;
    final int n = (12 > (10 + (tagLen - 4096) ~/ 2)) ? 12 : (10 + (tagLen - 4096) ~/ 2);
    final Uint8List cut = Uint8List.fromList(mp3.sublist(0, n));
    expect(TagIO.tagFitsCopy(cut, '.mp3'), isFalse);
  });

  test('FLAC 有 Vorbis Comment —— 判定为够', () {
    Uint8List flac = concat(<Uint8List>[
      Uint8List.fromList(<int>[0x66, 0x4C, 0x61, 0x43]),
      Uint8List.fromList(<int>[0x80, 0, 0, 34]),
      Uint8List(34),
      Uint8List.fromList(List<int>.filled(8192, 0x11)),
    ]);
    flac = Flac.rewrite(flac, <String, String>{'title': 'FLAC 标题'});
    expect(TagIO.tagFitsCopy(flac, '.flac'), isTrue);
    expect(Flac.read(flac).get('title'), 'FLAC 标题');
  });

  test('FLAC 只留 6 字节 —— 判为不够', () {
    final Uint8List flac = Uint8List.fromList(<int>[0x66, 0x4C, 0x61, 0x43, 0x80, 0x00]);
    expect(TagIO.tagFitsCopy(flac, '.flac'), isFalse);
  });

  test('M4A/MP4 —— moov 可能在尾部，一律判为不够', () {
    final Uint8List plain =
        Uint8List.fromList(List<int>.filled(4096, 0xFF));
    expect(TagIO.tagFitsCopy(plain, '.m4a'), isFalse);
  });

  test('encoding=0 却存 GBK 的中文标签 —— 兜底解码', () {
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[208, 187, 246, 170, 183, 230])),
        '谢霆锋');
    expect(Id3.decodeLatin1OrGbk(ascii('Hello')), 'Hello');
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[0x63, 0x61, 0x66, 0xE9])), 'café');
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[187, 198, 213, 247])), '黄征');
  });

  test('encoding=0 的 UTF-8 重音文本不再被误判成 GBK（T-09）', () {
    // C3 A9 = é。旧实现要求 containsCjk 才采信 UTF-8，
    // 结果 C3 A9 落入 GBK 表被解成「茅」。
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[0x63, 0x61, 0x66, 0xC3, 0xA9])),
        'café');
    // München：C3 BC = ü（UTF-8 双字节）
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(
        <int>[0x4D, 0xC3, 0xBC, 0x6E, 0x63, 0x68, 0x65, 0x6E])), 'München');
    // 真 GBK 仍能回退（反向保护）
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[208, 187, 246, 170, 183, 230])),
        '谢霆锋');
    // GBK 汉字恰好是合法 UTF-8 时不能被误显示（OCR 审查 F-1）：
    // C2 A5 在 GBK 是「楼」，按 UTF-8 解是 ¥（C1 控制区前哨）。
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xC2, 0xA5])), '楼');
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xC2, 0xA1])), '隆');
  });

  test('GBK 汉字不能被误判成拉丁文（高-1 回归，1856 个字）', () {
    // 背景：曾用「严格 UTF-8 解出且不含 U+0080..U+00BF」作判据，
    // 只挡住 lead=0xC2 的 64 个，其余 1856 个常用字被解成乱码：
    // 小(D0 A1)→С、一(D2 BB)→һ、十(D2 BB)→ʮ。
    // 新判据是「有没有 ≥2 个连续 ASCII 字母」，全量 20902 字逐个验证过。
    // 这里锁住 4 个高频字。
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xD0, 0xA1])), '小');
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xD2, 0xBB])), '一');
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xCA, 0xAE])), '十');
    expect(Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[0xC8, 0xA5])), '去');
  });

  test('真 UTF-8 的符号与重音文本不能被当 GBK 解（高-1 回归）', () {
    // 这些曾全部解坏：周杰伦·叶惠美 -> 鍛ㄦ澃浼β峰彾鎯犵編
    expect(
      Id3.decodeLatin1OrGbk(
          Uint8List.fromList(<int>[0x41, 0x43, 0xC2, 0xB7, 0x44, 0x43])),
      'AC·DC',
    );
    // 「索尼音乐®」，® 是 U+00AE
    expect(
      Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[
        0xE7, 0xB4, 0xA2, 0xE5, 0xB0, 0xBC, 0xE9, 0x9F, 0xB3, 0xE4, 0xB9, 0x90,
        0xC2, 0xAE,
      ])),
      '索尼音乐®',
    );
    // 「周杰伦 © 2003」，© 是 U+00A9
    expect(
      Id3.decodeLatin1OrGbk(Uint8List.fromList(<int>[
        0xE5, 0x91, 0xA8, 0xE6, 0x9D, 0xB0, 0xE4, 0xBC, 0xA6, 0x20,
        0xC2, 0xA9, 0x20, 0x32, 0x30, 0x30, 0x33,
      ])),
      '周杰伦 © 2003',
    );
  });
}

/// DSF 边界校验回归测试。
///
/// 背景：`Dsf.rewrite` 里 `fmtSize` / `dataSize` 都来自文件头，
/// 畸形值会让偏移算出范围外，随后 `data[pos]` 与
/// `sublistView(data, audioStart, audioStart + dataSize)` 抛 RangeError。
/// RangeError 对上层是「未知崩溃」，FormatException 才是「这个文件不合格」。
/// 本测试锁住：畸形输入必须给出 FormatException，不能漏成 RangeError。
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/tag/dsf.dart';

void writeLe64(Uint8List b, int off, int v) {
  for (int i = 0; i < 8; i++) {
    b[off + i] = (v >> (8 * i)) & 0xFF;
  }
}

/// 造一个最小可用的 DSF：DSD 块(28) + fmt 块 + data 块头(12) + 音频。
Uint8List buildDsf({int fmtSize = 52, int audioLen = 100}) {
  final int total = 28 + fmtSize + 12 + audioLen;
  final Uint8List d = Uint8List(total);
  d[0] = 0x44; // D
  d[1] = 0x53; // S
  d[2] = 0x44; // D
  d[3] = 0x20;
  writeLe64(d, 4, 28);
  writeLe64(d, 12, total);
  writeLe64(d, 20, 28 + fmtSize + 12 + audioLen);
  // fmt 块
  d[28] = 0x66; // f
  d[29] = 0x6D; // m
  d[30] = 0x74; // t
  d[31] = 0x20;
  writeLe64(d, 32, fmtSize);
  // data 块
  final int p = 28 + fmtSize;
  d[p] = 0x64; // d
  d[p + 1] = 0x61; // a
  d[p + 2] = 0x74; // t
  d[p + 3] = 0x61; // a
  writeLe64(d, p + 4, 12 + audioLen);
  return d;
}

/// 断言「畸形输入给 FormatException，而不是 RangeError」。
void expectFormatException(String reason, Uint8List data) {
  try {
    Dsf.rewrite(data, <String, String>{'title': 'x'});
    fail('$reason：本该抛异常却成功了');
  } on FormatException {
    // 期望路径
  } on RangeError catch (e) {
    fail('$reason：抛了 RangeError（说明没做边界校验就取了脏数据）：$e');
  }
}

void main() {
  test('正常 DSF 能正常写入', () {
    final Uint8List out =
        Dsf.rewrite(buildDsf(), <String, String>{'title': '正常'});
    expect(out.length, greaterThan(0));
    expect(Dsf.isDsf(out), isTrue, reason: '输出仍应是合法 DSF');
  });

  test('fmtSize 虚大导致 data 块位置越界 —— 给 FormatException', () {
    final Uint8List bad = buildDsf();
    writeLe64(bad, 32, 999999);
    expectFormatException('fmtSize 虚大', bad);
  });

  test('dataSize 虚报超过文件长度 —— 给 FormatException', () {
    final Uint8List bad = buildDsf();
    writeLe64(bad, 28 + 52 + 4, 12 + 999999);
    expectFormatException('dataSize 虚报', bad);
  });

  test('dataSize 为负 —— 给 FormatException', () {
    final Uint8List bad = buildDsf();
    writeLe64(bad, 28 + 52 + 4, 5); // 5-12 = -7
    expectFormatException('dataSize 为负', bad);
  });

  test('文件过短 —— 给 FormatException', () {
    expectFormatException('只有 10 字节', Uint8List(10));
  });

  test('不是 DSF —— 给 FormatException', () {
    expectFormatException(
        '魔数不对', Uint8List.fromList(List<int>.filled(200, 0x41)));
  });
}

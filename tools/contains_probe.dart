// ignore_for_file: file_names, avoid_print

/// 「包含加分」收紧方案的候选公式对比（只读，纯计算）。
///
/// 目的：找出一个公式，能同时满足两条互相冲突的要求：
///   1. `offerScore`（阈值 0.60，无长度门限）不再被短串包含轻易拿下；
///   2. 查重（`duplicates.dart`，阈值 0.90，已有长度比门限）行为不倒退。
///
/// 用法：dart run tools/contains_probe.dart
library;

import 'dart:math' as math;

import 'package:musicorganizer/core/match/text_util.dart';

String f4(double v) => v.toStringAsFixed(4);

/// 当前实现：**直接调真实函数**，不再在这里手抄一份。
///
/// 2026-12-10 修 L-5：这个函数原来写死成 `0.80 + 0.20 * ratio`，而真实实现
/// 早就是 `0.30 + 0.65 * ratio`（`text_util.dart:280` 的 `containsSimilarity`）。
/// 于是「当前」那一列打印的是旧公式，看输出会得出错误结论。
///
/// 改成调用真实函数后，这份探针**不可能再与生产实现漂移**——比改数字更彻底。
double current(double ratio) {
  // 造两个长度比等于 ratio 的字符串：长的 100 个字符，短的 100×ratio 个，
  // 且短的必须是长的子串（整串重复同一字符即可）。
  final int longLen = 100;
  final int shortLen = (longLen * ratio).round().clamp(1, longLen);
  return TextUtil.containsSimilarity(
    'x' * longLen,
    'x' * shortLen,
  );
}

/// 方案 A：按长度比线性（0.30 → 0.95），比值越低分越少。
/// 注：这就是现在生产用的公式，保留作对照基线。
double planA(double ratio) => 0.30 + 0.65 * ratio;

/// 方案 B：用长度比的平方根，短串不至于掉太狠。
double planB(double ratio) => 0.30 + 0.65 * math.sqrt(ratio);

/// 方案 C：长度比不足一半就不给任何包含加分。
double planC(double ratio) => ratio < 0.5 ? 0.0 : 0.60 + 0.40 * ratio;

/// 方案 D：平方根式的温和收紧。
double planD(double ratio) => 0.80 * math.sqrt(ratio) + 0.15 * ratio;

void main() {
  print('=== 各方案在关键长度比上的取值 ===');
  print('');
  print('${'长度比'.padRight(10)}'
      '${'当前'.padRight(10)}'
      '${'A'.padRight(10)}'
      '${'B'.padRight(10)}'
      '${'C'.padRight(10)}'
      'D');
  print('-' * 66);
  for (final double r in <double>[
    0.05, 0.10, 0.20, 0.30, 0.40, 0.50, 0.60, 0.75, 0.90, 1.0
  ]) {
    print('${f4(r).padRight(10)}'
        '${f4(current(r)).padRight(10)}'
        '${f4(planA(r)).padRight(10)}'
        '${f4(planB(r)).padRight(10)}'
        '${f4(planC(r)).padRight(10)}'
        '${f4(planD(r))}');
  }
  print('');
  print('约束 1：offerScore 阈值 0.60 —— 包含分要能降到 0.60 以下才有区分力');
  print('约束 2：duplicates 阈值 0.90 —— 但那里有长度比门限与时长复核兜底');
  print('');

  print('=== 用真实形态检验：短串被长串包含时的综合分 ===');
  print('');
  final List<List<String>> cases = <List<String>>[
    <String>['a', 'a thousand miles'],
    <String>['爱', '爱情转移'],
    <String>['love', 'love story'],
    <String>['hey', 'hey jude'],
    <String>['晴天', '晴天 完整版'],
    <String>['ab', 'abc'],
  ];
  print('${'案例'.padRight(26)}'
      '${'长度比'.padRight(9)}'
      '${'当前'.padRight(9)}'
      '${'A'.padRight(9)}'
      '${'B'.padRight(9)}'
      'C');
  print('-' * 70);
  for (final List<String> c in cases) {
    final String a = TextUtil.normCompare(c[0]);
    final String b = TextUtil.normCompare(c[1]);
    final double r =
        a.length >= b.length ? b.length / a.length : a.length / b.length;
    print('${'${c[0]} / ${c[1]}'.padRight(26)}'
        '${f4(r).padRight(9)}'
        '${f4(current(r)).padRight(9)}'
        '${f4(planA(r)).padRight(9)}'
        '${f4(planB(r)).padRight(9)}'
        '${f4(planC(r))}');
  }
}

/// 时长容差按比例（而非固定 6 秒）的回归测试。
///
/// 背景：固定 6 秒对不同长度曲目的含义完全不同 —— 30 秒的铃声 6 秒 = 20%
/// （等于没约束），600 秒的歌 6 秒 = 1%（转码尾差就被否掉）。改成
/// 「本地时长的 1.5%，夹在 3~12 秒」后，语义统一成「差 1.5%」。
///
/// 本文件的作用是**钉住这个语义**：如果谁把容差改回固定值，这里必红。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/source/offer_score.dart';

/// 标题、艺人完全一致，只变时长 —— 排除其它门槛的干扰。
OfferScore _byDuration(double local, double cand, {bool strict = true}) =>
    scoreDetail(
      localTitle: '示例歌名',
      localArtist: '示例歌手',
      localDuration: local,
      candidateTitle: '示例歌名',
      candidateArtist: '示例歌手',
      candidateDuration: cand,
      source: 'netease',
      chinese: true,
      strictDuration: strict,
    );

void main() {
  group('durationToleranceSeconds 的形状', () {
    test('短曲目走 3 秒下限', () {
      expect(durationToleranceSeconds(30), 3.0);
      expect(durationToleranceSeconds(60), 3.0);
      expect(durationToleranceSeconds(120), 3.0);
      // 200 秒 × 1.5% = 3.0，正好是下限的边界
      expect(durationToleranceSeconds(200), 3.0);
    });

    test('中间段按 1.5% 线性伸缩', () {
      expect(durationToleranceSeconds(300), closeTo(4.5, 1e-9));
      expect(durationToleranceSeconds(400), closeTo(6.0, 1e-9));
      expect(durationToleranceSeconds(600), closeTo(9.0, 1e-9));
      // 800 秒 × 1.5% = 12.0，正好是上限的边界
      expect(durationToleranceSeconds(800), closeTo(12.0, 1e-9));
    });

    test('超长曲目走 12 秒上限', () {
      expect(durationToleranceSeconds(900), 12.0);
      expect(durationToleranceSeconds(1800), 12.0);
    });

    test('本地时长缺失或非法时返回下限，不抛异常', () {
      expect(durationToleranceSeconds(null), 3.0);
      expect(durationToleranceSeconds(0), 3.0);
      expect(durationToleranceSeconds(-5), 3.0);
    });

    test('容差随时长单调不减', () {
      double prev = 0;
      for (int d = 10; d <= 1200; d += 10) {
        final double t = durationToleranceSeconds(d.toDouble());
        expect(t >= prev, isTrue, reason: '$d 秒的容差回了头');
        prev = t;
      }
    });
  });

  group('时长判定换成比例后的实际行为', () {
    test('300 秒的曲目差 5 秒 → 淘汰（旧行为会通过）', () {
      // 旧固定 6 秒：5 ≤ 6 直接通过。
      // 新比例：300 × 1.5% = 4.5，5 > 4.5 → 淘汰。
      final OfferScore s = _byDuration(300, 305);
      expect(s.rejected, isTrue);
      expect(s.reason, contains('4.5'));
    });

    test('600 秒的曲目差 7 秒 → 通过（旧行为会淘汰）', () {
      // 旧固定 6 秒：7 > 6 → 淘汰。
      // 新比例：600 × 1.5% = 9，7 ≤ 9 → 通过。
      final OfferScore s = _byDuration(600, 607);
      expect(s.rejected, isFalse);
      expect(s.score > 0, isTrue);
    });

    test('60 秒的曲目差 5 秒 → 淘汰（旧行为会通过）', () {
      // 旧固定 6 秒：5 ≤ 6 通过，但那已经是 8.3% 的差异，明显不是同一录音。
      final OfferScore s = _byDuration(60, 65);
      expect(s.rejected, isTrue);
    });

    test('30 秒的曲目差 4 秒 → 淘汰（旧行为会通过）', () {
      // 旧固定 6 秒：4 ≤ 6 通过，但 4/30 = 13.3%，对铃声而言太宽松。
      final OfferScore s = _byDuration(30, 34);
      expect(s.rejected, isTrue);
    });

    test('差 1 秒在任何长度下都通过（不误伤正常转码差异）', () {
      for (final double d in <double>[30, 60, 120, 300, 600, 900]) {
        expect(_byDuration(d, d + 1).rejected, isFalse, reason: '$d 秒');
        expect(_byDuration(d, d - 1).rejected, isFalse, reason: '$d 秒');
      }
    });

    test('差在容差 1/3 以内给满分，超出后分数下降', () {
      // 300 秒：容差 4.5，1/3 = 1.5。差 1 秒满分，差 4 秒明显低于满分。
      final double near = _byDuration(300, 301).score;
      final double far = _byDuration(300, 304).score;
      expect(near > far, isTrue);
      // 差 1 秒仍给满分。满分算式（与 offer_score.dart 的权重一致）：
      //   0.45（标题满分） + 0.25（艺人满分） + 0.25（时长满分）
      //   + 0.06（netease 中文源加成） = 1.01
      expect(near, closeTo(1.01, 1e-9));
    });

    test('宽松模式仍然放行长差异，但压低时长分', () {
      final OfferScore strict = _byDuration(600, 640, strict: false);
      expect(strict.rejected, isFalse);
      // 时长分被压到 0.05 → 综合分远低于正常命中
      expect(strict.score < 0.8, isTrue);
    });
  });
}

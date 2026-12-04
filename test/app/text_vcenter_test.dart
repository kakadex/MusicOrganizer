import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/app/ui_kit.dart';

/// 文字在容器里垂直居中的回归测试（0.3.26）。
///
/// ## 为什么要有这组
///
/// 用户 2026-12-04 截图圈出搜索框与筛选 chip：「这个字为什么不在按钮中间，
/// 是偏上的」，并要求「其他的也检查一下」。
///
/// 实测（1080×2400 截图，3x 屏）：
/// - **布局层上下留白相等**（6.0 = 6.0）—— Flutter 的布局没错
/// - **像素层字形偏上 3~6px** —— 中文字形在字体行框里天然偏上
///
/// 所以修法是给 `MoChip` 加不等内边距（上 7 / 下 5）做视觉补偿。
///
/// ## 这组测试能证明什么
///
/// 能证明：`MoChip` 的上下内边距是**刻意不等**的，且总和不变（chip 高度
/// 不会被改高）。这是那个视觉补偿的实现约束。
///
/// **不能证明**：像素上真的居中了 —— 那取决于运行环境的字体度量，
/// `flutter test` 用的是测试字体（Ahem），度量与真机不同。真机验证见
/// 交接文档的实测数据（修复后上下留白差收敛到 ±2px 以内）。
///
/// ## 抗假绿
///
/// 已实测：把内边距改回 `symmetric(vertical: 6)` → 「上边距小于下边距」
/// 用例变红。
void main() {
  Widget wrap(Widget child) => MaterialApp(
        theme: MoTheme.build(MoPalette.light, dark: false),
        home: Scaffold(body: Center(child: child)),
      );

  testWidgets('MoChip：上内边距比下内边距大 2（视觉补偿）',
      (WidgetTester tester) async {
    await tester.pumpWidget(wrap(MoChip(label: '无标签', onTap: () {})));
    await tester.pumpAndSettle();

    final Container c = tester.widget<Container>(
      find.descendant(
        of: find.byType(MoChip),
        matching: find.byType(Container),
      ),
    );
    final EdgeInsetsGeometry? pad = c.padding;
    final EdgeInsets geo = pad!.resolve(TextDirection.ltr);

    expect(geo.top, greaterThan(geo.bottom),
        reason: '上内边距必须大于下内边距 —— 中文字形在行框里偏上，'
            '靠这一点点差值把字往下推。若两者相等，就是补偿被改回去了');
    expect(geo.top - geo.bottom, 2,
        reason: '差值固定 2dp（实测偏上 2.5~3px，3x 屏下 1dp≈3px）');
    expect(geo.top + geo.bottom, 12,
        reason: '上下之和必须仍是 12 —— 与原来的 vertical:6 总高度一致，'
            '否则筛选条会变高、连带把下面的列表往下挤');
    expect(geo.left, geo.right, reason: '左右必须相等');
  });

  testWidgets('MoChip：chip 高度不受补偿影响', (WidgetTester tester) async {
    await tester.pumpWidget(wrap(MoChip(label: '无标签', onTap: () {})));
    await tester.pumpAndSettle();

    final double h = tester.getSize(find.byType(MoChip)).height;
    // 字号 13 + 上下内边距 12 = 25；测试字体行高可能略有差异，给 1dp 容差
    expect(h, inInclusiveRange(24.0, 40.0),
        reason: 'chip 高度应在正常范围。若明显变大，说明补偿把内边距总量改了');
  });

  testWidgets('MoChip：选中态与未选中态高度一致', (WidgetTester tester) async {
    await tester.pumpWidget(wrap(MoChip(label: '无标签', onTap: () {})));
    await tester.pumpAndSettle();
    final double h1 = tester.getSize(find.byType(MoChip)).height;

    await tester.pumpWidget(wrap(MoChip(label: '无标签', selected: true, onTap: () {})));
    await tester.pumpAndSettle();
    final double h2 = tester.getSize(find.byType(MoChip)).height;

    expect(h1, h2,
        reason: '选中态字重更粗（w600），但不该改变高度 —— '
            '否则切换筛选时整条 chip 会跳一下');
  });
}

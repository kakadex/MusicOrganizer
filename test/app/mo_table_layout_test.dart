import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/desktop/mo_table_header.dart';

/// 表格列宽解算（`MoTableLayout`）的回归测试。
///
/// ## 为什么要单独测
///
/// 列宽解算是纯函数，但它是「表头与行不错位」的唯一真源：列表页把同一个
/// 结果同时喂给表头和每一行。一旦它算错，表现是**列对不上**——而这种
/// 视觉错位在单元测试里看不出来，只能靠对数值的断言兜住。
///
/// ## 抗假绿
///
/// 每条用例都写了「改坏什么会让它变红」：
/// - 「minWidth 真的生效」：把 `MoTableLayout.resolve` 第 3 步（抬到
///   minWidth）删掉，窗口很窄时第一列会小于 140 → 断言失败；
/// - 「override 优先」：把第 1 步（有 override 直接用）去掉 → 该列回到
///   flex 值 → 断言失败；
/// - 「总宽不超可用」：把第 3 步里「从最宽列扣减」的循环去掉 →
///   总宽会大于 available → 断言失败。
void main() {
  const List<MoTableColumn> cols = <MoTableColumn>[
    MoTableColumn(key: 1, label: '标题', flex: 30, minWidth: 140),
    MoTableColumn(key: 2, label: '歌手', flex: 18, minWidth: 80),
    MoTableColumn(key: 3, label: '专辑', flex: 20, minWidth: 90),
    MoTableColumn(key: 7, label: '格式', flex: 8, minWidth: 48),
    MoTableColumn(key: 4, label: '大小', flex: 10, minWidth: 62),
    MoTableColumn(key: 5, label: '修改时间', flex: 14, minWidth: 96),
  ];

  double sum(List<double> xs) => xs.fold<double>(0, (double a, double b) => a + b);

  test('宽窗口：按 flex 比例分配，总宽等于可用宽度', () {
    final MoTableLayout l = MoTableLayout.resolve(
      columns: cols,
      available: 900,
      overrides: const <int, double>{},
    );
    expect(l.widths.length, cols.length);
    expect(sum(l.widths), closeTo(900, 0.5),
        reason: '没有 override 时应恰好铺满，不留白也不溢出');
    // flex 30 / 100 * 900 = 270
    expect(l.widths[0], closeTo(270, 0.5), reason: '标题列 flex=30');
  });

  test('minWidth 真的生效：窗口极窄时不再把列压到最小值以下', () {
    // 100 远小于所有 minWidth 之和（140+80+90+48+62+96=516）
    final MoTableLayout l = MoTableLayout.resolve(
      columns: cols,
      available: 100,
      overrides: const <int, double>{},
    );
    for (int i = 0; i < cols.length; i++) {
      expect(l.widths[i], greaterThanOrEqualTo(cols[i].minWidth),
          reason: '第 $i 列（${cols[i].label}）不得小于其 minWidth '
              '${cols[i].minWidth}，实际 ${l.widths[i]}');
    }
  });

  test('override 优先：拖拽过的列用像素值，其余仍按 flex 分', () {
    final MoTableLayout l = MoTableLayout.resolve(
      columns: cols,
      available: 900,
      overrides: const <int, double>{1: 400},
    );
    expect(l.widths[0], closeTo(400, 0.5), reason: '标题列被拖到 400 应保持');
    // 剩余 500 按其余列的 flex(18+20+8+10+14=70) 分
    expect(l.widths[1], closeTo(500 * 18 / 70, 0.5));
    expect(sum(l.widths), closeTo(900, 0.5));
  });

  test('override 小于 minWidth 时被抬到 minWidth', () {
    final MoTableLayout l = MoTableLayout.resolve(
      columns: cols,
      available: 900,
      overrides: const <int, double>{1: 10}, // 拖到 10，远小于 minWidth 140
    );
    expect(l.widths[0], closeTo(140, 0.5),
        reason: '拖到比 minWidth 还小应被抬回 140，否则列名完全看不见');
  });

  test('可用宽度有限时总宽不超出（避免出现横向溢出）', () {
    final MoTableLayout l = MoTableLayout.resolve(
      columns: cols,
      available: 600,
      overrides: const <int, double>{},
    );
    expect(sum(l.widths), lessThanOrEqualTo(600.5),
        reason: '600 宽够放 516 的 minWidth 之和，应能压进 600 以内');
  });

  test('空列 / 零宽度不崩', () {
    expect(MoTableLayout.resolve(
            columns: const <MoTableColumn>[], available: 500, overrides: const <int, double>{})
        .widths
        .isEmpty, isTrue);
    final MoTableLayout z = MoTableLayout.resolve(
      columns: cols,
      available: 0,
      overrides: const <int, double>{},
    );
    // 放不下就接受溢出，但每列仍不得小于 minWidth（不能是 0 或 NaN）
    for (int i = 0; i < cols.length; i++) {
      expect(z.widths[i].isFinite, isTrue);
      expect(z.widths[i], greaterThanOrEqualTo(cols[i].minWidth));
    }
  });

  test('列显隐：过滤后列数变少，宽度按剩余列重新分配', () {
    final List<MoTableColumn> visible =
        cols.where((MoTableColumn c) => c.key != 3 && c.key != 7).toList();
    final MoTableLayout l = MoTableLayout.resolve(
      columns: visible,
      available: 800,
      overrides: const <int, double>{},
    );
    expect(l.widths.length, 4, reason: '隐藏两列后只剩四列');
    expect(sum(l.widths), closeTo(800, 0.5));
  });

  testWidgets('表头：显隐菜单能勾回被隐藏的列', (WidgetTester tester) async {
    // 这条防的是「隐藏后勾不回来」：菜单必须列出全部列（allColumns），
    // 而不是只列当前可见的。若把 allColumns 换成 columns，被隐藏的列
    // 就不会出现在菜单里 → 下面的断言失败。
    final Set<int> hidden = <int>{2};
    int? toggled;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MoTableHeader(
          columns: cols.where((MoTableColumn c) => !hidden.contains(c.key)).toList(),
          allColumns: cols,
          sortKey: -1,
          desc: false,
          onSort: (int _) {},
          hiddenKeys: hidden,
          onToggleColumn: (int k) => toggled = k,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 右键任意表头列（这里点「标题」）
    final TestGesture g = await tester.startGesture(
        tester.getCenter(find.text('标题')),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton);
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();

    // 被隐藏的「歌手」也要出现在菜单里（它当前不在 columns 中）
    expect(find.text('歌手'), findsOneWidget,
        reason: '被隐藏的列必须能在菜单里勾回来');
    expect(find.byType(CheckedPopupMenuItem<void>), findsNWidgets(cols.length));

    // 点一下被隐藏的「歌手」：回调应报告 key=2（证明勾选项真的接上了回调，
    // 而不是只画了个勾选框）
    await tester.tap(find.text('歌手'));
    await tester.pumpAndSettle();
    expect(toggled, 2, reason: '点被隐藏的列应回调它的 key，供调用方取消隐藏');
  });
}

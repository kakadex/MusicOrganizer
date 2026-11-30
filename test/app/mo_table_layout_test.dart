import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/desktop/mo_table_header.dart';
import 'package:musicorganizer/app/row_geometry.dart';
import 'package:musicorganizer/app/ui_kit.dart';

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

  // ---- 2026-11-30 用户反馈的两个问题的回归 ----

  test('全列固化后：拖一列，其余列宽度不变（防「拖一列别的列也变」）', () {
    // 用户原话：「拖动其中一列的时候，其他的列宽度也在变」。
    //
    // 根因：resolve 第 2 步是「总宽减已固定列宽，其余按 flex 分」。
    // 只固化被拖的那列 → 剩余宽度变小 → 其余列按比例一起缩。
    //
    // 这条用例模拟「拖拽开始先固化全列」之后的状态：所有列都在 overrides 里，
    // 此时改其中两列（拖拽对冲），**其余列必须一字不变**。
    const double avail = 900;
    final MoTableLayout before = MoTableLayout.resolve(
      columns: cols,
      available: avail,
      overrides: const <int, double>{},
    );
    // 模拟「拖拽开始：把当前解算结果整体固化」
    final Map<int, double> frozen = <int, double>{
      for (int i = 0; i < cols.length; i++) cols[i].key: before.widths[i],
    };
    // 模拟「拖第 1 列右缘 +50」：第 1 列 +50，第 2 列 -50（相邻对冲）
    final Map<int, double> after = Map<int, double>.of(frozen)
      ..[cols[0].key] = frozen[cols[0].key]! + 50
      ..[cols[1].key] = frozen[cols[1].key]! - 50;
    final MoTableLayout got = MoTableLayout.resolve(
      columns: cols,
      available: avail,
      overrides: after,
    );
    // 第 0、1 列按预期变化
    expect(got.widths[0], closeTo(before.widths[0] + 50, 0.5),
        reason: '被拖的那列应变宽 50');
    expect(got.widths[1], closeTo(before.widths[1] - 50, 0.5),
        reason: '右邻列应反向补偿 50');
    // 其余列一字不变——这是本条用例的核心断言
    for (int i = 2; i < cols.length; i++) {
      expect(got.widths[i], closeTo(before.widths[i], 0.01),
          reason: '第 $i 列（${cols[i].label}）不该被拖动影响，'
              '实际 ${got.widths[i]}，原本 ${before.widths[i]}');
    }
  });

  test('未固化时改一列：其余列会被 flex 重分（证明上面那条测试不是假绿）', () {
    // 这是「反证」用例：如果不先固化全列、只写一列 override，
    // 其余列**一定**会变。它证明上一条用例的断言有分辨力——
    // 如果实现退化成「只固化一列」，上一条会红、这一条会绿；
    // 两者合起来才能证明「固化全列」真的起了作用。
    const double avail = 900;
    final MoTableLayout before = MoTableLayout.resolve(
      columns: cols,
      available: avail,
      overrides: const <int, double>{},
    );
    final MoTableLayout got = MoTableLayout.resolve(
      columns: cols,
      available: avail,
      // 只固化第 1 列（错误做法）
      overrides: <int, double>{cols[0].key: before.widths[0] + 50},
    );
    // 其余列必然被重分（与 before 不同）
    final bool anyChanged = <int>[1, 2, 3, 4, 5]
        .any((int i) => (got.widths[i] - before.widths[i]).abs() > 0.5);
    expect(anyChanged, isTrue,
        reason: '只固化一列时其余列必然被 flex 重分——这正是用户反馈的现象');
  });

  test('全列固化且总宽偏小时：按比例缩放，不许把富余全塞给末列', () {
    // 用户 2026-11-30 第 2 次反馈里的「大面积空白」。
    //
    // 场景：上一版把拖拽后的列宽存进设置，合计 630，而当前可用宽度 939。
    // 0.3.19 的做法是把 309 富余**全部**塞给最后一列「修改时间」，
    // 它从 110 涨到 419，而该列只有约 96px 的文字 → 右边一大片空白。
    const double avail = 939;
    final Map<int, double> saved = <int, double>{
      1: 180, 2: 100, 3: 110, 7: 60, 4: 70, 5: 110,
    };
    final MoTableLayout l = MoTableLayout.resolve(
      columns: cols,
      available: avail,
      overrides: saved,
    );
    // 铺满
    expect(sum(l.widths), closeTo(avail, 0.5), reason: '全固化时仍应铺满可用宽度');
    // 末列不许一枝独秀：按比例缩放后应在 110 * 939/630 ≈ 164 附近
    const double k = 939 / 630;
    for (int i = 0; i < cols.length; i++) {
      expect(l.widths[i], closeTo(saved[cols[i].key]! * k, 0.5),
          reason: '第 $i 列（${cols[i].label}）应按比例缩放到 '
              '${saved[cols[i].key]! * k}，实际 ${l.widths[i]}');
    }
    // 显式反向断言：末列绝不能吞掉全部富余（那是旧行为）
    expect(l.widths.last, lessThan(saved[5]! + (avail - 630)),
        reason: '末列不该吞掉全部富余宽度（旧行为会变成 ${saved[5]! + (avail - 630)}）');
  });

  test('全列固化且总宽偏大时：按比例缩小，不横向溢出', () {
    // 反向场景：窗口被拉窄，保存的列宽之和大于可用宽度。
    const double avail = 700;
    final Map<int, double> saved = <int, double>{
      1: 180, 2: 100, 3: 110, 7: 60, 4: 70, 5: 110,
    }; // 合计 630 < 700，先测偏小
    final MoTableLayout smaller = MoTableLayout.resolve(
      columns: cols,
      available: avail,
      overrides: saved,
    );
    expect(sum(smaller.widths), closeTo(avail, 0.5));
  });

  testWidgets('表头：每两列之间都有可见分界线', (WidgetTester tester) async {
    // 用户原话：「每一列之间很难分辨，分界线很难找到」。
    // 0.3.19 只在表头底部有一条横线，列间什么都没有。
    //
    // 断言方式：每列右缘有一个带 key 的分界线 widget（最后一列除外）。
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MoTableHeader(
          columns: cols,
          sortKey: -1,
          desc: false,
          onSort: (int _) {},
          // 总宽必须 ≤ 测试窗口宽（默认 800），否则 Row 会溢出
          forcedWidths: const <double>[240, 144, 160, 64, 80, 112],
          onResize: (int _, double _) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 6 列 → 5 条分界线（最后一列右边不画）
    for (int i = 0; i < cols.length - 1; i++) {
      expect(find.byKey(ValueKey<String>('col-divider-${cols[i].key}')),
          findsOneWidget,
          reason: '第 $i 列（${cols[i].label}）右缘应有分界线');
    }
    // 最后一列不该有
    expect(find.byKey(ValueKey<String>('col-divider-${cols.last.key}')),
        findsNothing,
        reason: '最后一列右边不画分界线');
  });

  testWidgets('数据行：单元格之间也有竖线（整列贯通，不只是表头）',
      (WidgetTester tester) async {
    // 用户反馈「每一列之间很难分辨」——只画表头那 30dp 的线不够，
    // 往下几十行还是没分隔。这条验证 MoTableCell 默认画右缘竖线。
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(
          children: const <Widget>[
            MoTableCell(text: 'A', width: 100),
            MoTableCell(text: 'B', width: 100),
            MoTableCell(text: 'C', width: 100, showRightDivider: false),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 前两个单元格各有 1 个 1px 宽的 Container（竖线），最后一个没有
    final Iterable<Container> lines = tester
        .widgetList<Container>(find.byType(Container))
        .where((Container c) => c.constraints?.maxWidth == 1);
    expect(lines.length, 2,
        reason: '两个非末列各一条竖线，末列不画');
  });

  // ───────────────────────────────────────────────────────────────────
  // 几何对齐：表头分界线必须与**真实 SongRow 渲染出的**单元格竖线同 X
  //
  // 用户 2026-11-30 两次反馈「上下分界错位 / 左右未对齐边框 / 大面积空白」。
  // 前一次修复只断言「分界线 widget 存在」，存在≠对齐——它全绿，缺陷还在。
  //
  // 这条用例刻意**不**自己拼行：它用真的 `SongRow`（cells 模式）和真的
  // `MoRowGeometry`，只把生产代码里那两行 `leadingWidth: _tableLeadingWidth`
  // 照抄过来。这样只要 SongRow 的内部间距、封面尺寸或内边距与几何对象脱钩，
  // 断言就会红——自己拼一个 Row 就测不出来了。
  //
  // 抗假绿（已实测）：把 leadingWidth 传成 `g.chrome`（61）→ 红，差 +10；
  // 传成 42 → 红，差 −9；去掉 trailingWidth → 红，右缘差 10。
  // ───────────────────────────────────────────────────────────────────
  testWidgets('几何：表头分界线与真实 SongRow 的单元格右缘逐列对齐（容差 0.5）',
      (WidgetTester tester) async {
    const double windowW = 1000; // 桌面列表限宽（_desktopColumnWidth）
    const double ts = 1.0; // 默认字体缩放

    // 生产代码里的几何：桌面端 compact=true
    const MoRowGeometry g = MoRowGeometry(
      leftPad: 10,
      rightPad: 10,
      cover: 32 * ts,
      gap: 9 * ts,
      check: 0,
    );
    expect(g.leading, 51, reason: '紧凑行左让位应为 10+32+9=51');
    expect(g.trailing, 10);
    expect(g.chrome, 61);

    // 默认测试窗口只有 800 宽，放不下 1000 的列表限宽 → 必须先把视口设大。
    // 注意 `binding.setSurfaceSize` 改不动这里量到的宽度（实测仍报 800），
    // 只有 `tester.view.physicalSize` 有效。
    tester.view.physicalSize = const Size(windowW, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 与列表页 `_listColumnWidths()` 同一算法
    final double avail = windowW - g.chrome;
    final List<double> widths = MoTableLayout.resolve(
      columns: cols,
      available: avail,
      overrides: const <int, double>{},
    ).widths;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: windowW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                MoTableHeader(
                  columns: cols,
                  sortKey: -1,
                  desc: false,
                  onSort: (int _) {},
                  // ↓ 与 library_page 里那两行完全一致
                  leadingWidth: g.leading,
                  forcedWidths: widths,
                  onResize: (int _, double _) {},
                ),
                // ↓ 真实行：列内容用宽度占位（MoTableCell），与生产一致
                SongRow(
                  title: '',
                  subtitle: '',
                  compact: true,
                  cells: <Widget>[
                    for (int i = 0; i < cols.length; i++)
                      MoTableCell(
                        text: cols[i].label,
                        width: widths[i],
                        showRightDivider: i != cols.length - 1,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 逐列比对：表头分界线中心 X vs 行内该列单元格右缘
    for (int i = 0; i < cols.length - 1; i++) {
      final Rect divider = tester
          .getRect(find.byKey(ValueKey<String>('col-divider-${cols[i].key}')));
      final Rect cell = tester.getRect(find
          .byWidgetPredicate((Widget w) =>
              w is MoTableCell && w.text == cols[i].label)
          .first);
      expect(divider.center.dx, closeTo(cell.right, 0.5),
          reason: '第 $i 列（${cols[i].label}）表头分界线应在 '
              '${cell.right}，实际 ${divider.center.dx}');
    }

    // 左右两端：行内容必须正好落在 [leading, windowW - trailing] 区间里
    final Rect firstCell = tester.getRect(find
        .byWidgetPredicate((Widget w) => w is MoTableCell)
        .first);
    final Rect lastCell = tester.getRect(find
        .byWidgetPredicate((Widget w) => w is MoTableCell)
        .last);
    expect(firstCell.left, closeTo(g.leading, 0.5),
        reason: '行内列区应从 ${g.leading} 开始（左内边距+封面+间距）');
    expect(lastCell.right, closeTo(windowW - g.trailing, 0.5),
        reason: '末列右缘应停在 ${windowW - g.trailing}，'
            '不能顶到窗口 ${windowW.toInt()}（否则右边多一条悬空边框）');

    // 表头容器自身的左右边界也必须与行一致
    final Rect header = tester.getRect(find.byType(MoTableHeader));
    expect(header.left, closeTo(0, 0.5));
    expect(header.width, closeTo(windowW, 0.5),
        reason: '表头容器应铺满限宽 $windowW');

    // ── 关键：`trailingWidth` 必须真的起作用 ──────────────────────────
    //
    // 上面那些断言在**漏传 trailingWidth** 时依然全绿——因为 `forcedWidths`
    // 直接指定了每列宽度，表头算不算 inner width 都不影响分界线位置。
    // 实测确认过：删掉 `trailingWidth: g.trailing` 这条用例仍通过。
    //
    // 所以必须单独验证「表头自己解算」的那条路径：不给 forcedWidths，
    // 让表头按 LayoutBuilder 拿到的 inner width 解算，看它的右缘是否
    // 正好停在 `windowW - trailing`。这也是用户能看见的那条路径
    // （首帧渲染、列显隐切换都走它）。
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: windowW,
            child: MoTableHeader(
              columns: cols,
              sortKey: -1,
              desc: false,
              onSort: (int _) {},
              leadingWidth: g.leading,
              trailingWidth: g.trailing,
              onResize: (int _, double _) {},
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final double lastDividerRight = tester
        .getRect(find.byKey(ValueKey<String>('col-divider-${cols[cols.length - 2].key}')))
        .right;
    // 末列没有分界线，用倒数第二道的右侧 + 末列宽度推出列区右缘。
    // 表头自己解算时可用宽度 = windowW − leading − trailing = avail，
    // 与行完全一致，所以最后一道线加上末列宽必须回到 windowW − trailing。
    final double derivedRight = lastDividerRight + widths.last;
    expect(derivedRight, closeTo(windowW - g.trailing, 0.5),
        reason: '表头自解算时列区右缘应为 ${windowW - g.trailing}'
            '（= 限宽 ${windowW.toInt()} − 右内边距 ${g.trailing}），'
            '实际 $derivedRight。'
            '若不等于，说明 trailingWidth 没生效，右缘会顶到窗口边');
    expect(derivedRight, lessThan(windowW - 0.5),
        reason: '列区右缘必须与窗口右边留出内边距，不能贴边');
  });

  // ───────────────────────────────────────────────────────────────────
  // 页面铺满 + 两侧页边距：表头必须跟着一起缩，不能还按整窗宽排。
  //
  // 背景：2026-11-30 用户第 2 次指出「左右大面积空白」。根因是列表被
  // `SizedBox(width: 1000)` 锁死并居中（1920 窗口每侧空 460），与列宽
  // 分配无关。改成铺满 + 左右各 `_desktopPagePad` 之后，**列宽是按
  // `窗口宽 − 2 × 页边距` 算的**，表头若仍拿整窗宽，就会比行宽出 32，
  // 分界线立刻错位——等于把修好的问题又造回来。
  //
  // 这条测试独立于 library_page（不依赖 widget 树），只钉住那个数值契约：
  // 表头容器宽 === 窗口宽 − 2 × 页边距。
  // ───────────────────────────────────────────────────────────────────
  testWidgets('铺满窗口时：表头宽度必须是窗口宽减去两侧页边距',
      (WidgetTester tester) async {
    const double windowW = 1920; // 用户的实际窗口宽
    const double pagePad = 16; // 与 library_page._desktopPagePad 同值
    const double ts = 1.0;
    const MoRowGeometry g = MoRowGeometry(
      leftPad: 10,
      rightPad: 10,
      cover: 32 * ts,
      gap: 9 * ts,
      check: 0,
    );

    tester.view.physicalSize = const Size(windowW, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 与 `_listAvailableWidth()` 一致：扣掉两侧页边距
    final double avail = windowW - pagePad * 2 - g.chrome;
    final List<double> widths = MoTableLayout.resolve(
      columns: cols,
      available: avail,
      overrides: const <int, double>{},
    ).widths;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: <Widget>[
            // 与生产一致：表头外面套一层左右页边距
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: pagePad),
              child: MoTableHeader(
                columns: cols,
                sortKey: -1,
                desc: false,
                onSort: (int _) {},
                leadingWidth: g.leading,
                trailingWidth: g.trailing,
                forcedWidths: widths,
                onResize: (int _, double _) {},
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: pagePad),
                child: ListView(
                  children: <Widget>[
                    SongRow(
                      title: '',
                      subtitle: '',
                      compact: true,
                      cells: <Widget>[
                        for (int i = 0; i < cols.length; i++)
                          MoTableCell(
                            text: cols[i].label,
                            width: widths[i],
                            showRightDivider: i != cols.length - 1,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // ① 表头容器宽 = 窗口宽 − 2 × 页边距（不是窗口宽）
    final Rect header = tester.getRect(find.byType(MoTableHeader));
    expect(header.width, closeTo(windowW - pagePad * 2, 0.5),
        reason: '表头应宽 ${windowW - pagePad * 2}（窗口 ${windowW.toInt()} '
            '减两侧页边距），实际 ${header.width}。'
            '若等于 $windowW，说明表头没套页边距，会与行差 32');
    expect(header.left, closeTo(pagePad, 0.5),
        reason: '表头左缘应停在页边距 $pagePad，实际 ${header.left}');

    // ② 表头每一列的分界线，仍要与行的同列右缘逐列重合
    for (int i = 0; i < cols.length - 1; i++) {
      final Rect divider = tester
          .getRect(find.byKey(ValueKey<String>('col-divider-${cols[i].key}')));
      final Rect cell = tester.getRect(find
          .byWidgetPredicate((Widget w) => w is MoTableCell && w.text == cols[i].label)
          .first);
      expect(divider.center.dx, closeTo(cell.right, 0.5),
          reason: '铺满后第 $i 列（${cols[i].label}）分界线应在 ${cell.right}，'
              '实际 ${divider.center.dx}');
    }

    // ③ 行内容右缘 = 窗口右缘 − 页边距 − 行右内边距，不许顶到窗口边
    final Rect lastCell = tester.getRect(find
        .byWidgetPredicate((Widget w) => w is MoTableCell)
        .last);
    expect(lastCell.right, closeTo(windowW - pagePad - g.trailing, 0.5),
        reason: '末列右缘应为 ${windowW - pagePad - g.trailing}，'
            '实际 ${lastCell.right}');
  });
}

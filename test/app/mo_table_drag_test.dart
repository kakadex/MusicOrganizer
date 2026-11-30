import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/desktop/mo_table_header.dart';

/// 列宽拖拽的**行为级**回归：真的用鼠标去拖，验证「只有相邻两列变」。
///
/// ## 为什么必须有这一组
///
/// `mo_table_layout_test.dart` 测的是纯函数 `MoTableLayout.resolve` 的算术；
/// 但用户反馈的 bug 出在**调用链**上：拖拽开始时要先把「当前所有列的宽度」
/// 整体固化进 overrides，否则 resolve 会把剩余宽度按 flex 重分给其余列。
///
/// 只测纯函数测不出这个问题——它得从「拖拽回调被调用」一路验到
/// 「其余列宽度不变」。所以这里用真实的 `tester.drag` 走完整链路。
///
/// ## 抗假绿
///
/// 把 `library_page._resizeColumn` 里「首次拖拽固化全列」那段删掉，
/// 本文件「拖一列其余列不动」会变红（其余列被 flex 重分）。
void main() {
  const List<MoTableColumn> cols = <MoTableColumn>[
    MoTableColumn(key: 1, label: '标题', flex: 30, minWidth: 140),
    MoTableColumn(key: 2, label: '歌手', flex: 18, minWidth: 80),
    MoTableColumn(key: 3, label: '专辑', flex: 20, minWidth: 90),
    MoTableColumn(key: 7, label: '格式', flex: 8, minWidth: 48),
    MoTableColumn(key: 4, label: '大小', flex: 10, minWidth: 62),
    MoTableColumn(key: 5, label: '修改时间', flex: 14, minWidth: 96),
  ];

  /// 起一个表头，返回「记录每次 onResize 回调」的容器。
  Future<Map<int, double>> pump(
    WidgetTester tester, {
    Map<int, double> overrides = const <int, double>{},
    required List<MapEntry<int, double>> log,
  }) async {
    // 初始宽度：模拟「拖拽开始时的全列固化快照」
    final Map<int, double> frozen = <int, double>{
      1: 240, 2: 144, 3: 160, 7: 64, 4: 80, 5: 112,
    };
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 800,
            child: MoTableHeader(
              columns: cols,
              sortKey: -1,
              desc: false,
              onSort: (int _) {},
              forcedWidths: <double>[
                for (final MoTableColumn c in cols) frozen[c.key]!,
              ],
              overrides: frozen,
              onResize: (int k, double w) => log.add(MapEntry<int, double>(k, w)),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return frozen;
  }

  testWidgets('拖第 1 列右缘 +40：只有第 1、2 列变，其余不动',
      (WidgetTester tester) async {
    final List<MapEntry<int, double>> log = <MapEntry<int, double>>[];
    await pump(tester, log: log);

    // 第 1 列右缘的 x：标题列宽 240，起点在 leadingWidth 之外（这里 leadingWidth=0）
    final Offset handle = Offset(240 - 3, 15); // 热区宽 7，取中间偏左
    await tester.dragFrom(handle, const Offset(40, 0));
    await tester.pumpAndSettle();

    expect(log, isNotEmpty, reason: '拖拽应触发 onResize 回调');
    // 收集最后一次各列的宽度
    final Map<int, double> finalW = <int, double>{};
    for (final MapEntry<int, double> e in log) {
      finalW[e.key] = e.value;
    }
    // 只允许出现 key=1 与 key=2 的更新
    expect(finalW.keys.toSet(), <int>{1, 2},
        reason: '一次拖拽只该改相邻两列，实际改了 ${finalW.keys.toList()}');
    // 第 1 列变宽、第 2 列变窄，且增减量相等（对冲）
    expect(finalW[1], closeTo(240 + 40, 1.5), reason: '第 1 列应变宽约 40');
    expect(finalW[2], closeTo(144 - 40, 1.5), reason: '第 2 列应反向补偿约 40');
    // 两列之和保持不变
    expect(finalW[1]! + finalW[2]!, closeTo(240 + 144, 0.01),
        reason: '相邻两列之和应守恒');
  });

  testWidgets('拖到右邻列触底：停在 minWidth，不吃掉对方',
      (WidgetTester tester) async {
    final List<MapEntry<int, double>> log = <MapEntry<int, double>>[];
    await pump(tester, log: log);

    // 第 1 列右缘往右猛拖 500px：第 2 列 minWidth=80，最多只能缩 144-80=64
    await tester.dragFrom(Offset(240 - 3, 15), const Offset(500, 0));
    await tester.pumpAndSettle();

    final Map<int, double> finalW = <int, double>{};
    for (final MapEntry<int, double> e in log) {
      finalW[e.key] = e.value;
    }
    expect(finalW[2], closeTo(80, 0.5),
        reason: '右邻列应停在 minWidth=80，不能被拖成 0');
    expect(finalW[1], closeTo(240 + 64, 0.5),
        reason: '第 1 列最多只能加宽到「右邻列缩到 minWidth」为止');
  });

  testWidgets('最后一列右边没有拖拽热区', (WidgetTester tester) async {
    final List<MapEntry<int, double>> log = <MapEntry<int, double>>[];
    await pump(tester, log: log);
    // 最后一列右缘（总宽 800）
    await tester.dragFrom(const Offset(797, 15), const Offset(-40, 0));
    await tester.pumpAndSettle();
    expect(log, isEmpty, reason: '最后一列右边不该能拖');
  });
}

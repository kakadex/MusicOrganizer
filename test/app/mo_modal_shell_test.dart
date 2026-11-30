import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/app/ui_kit.dart';
import 'package:musicorganizer/core/tx/write_preview.dart';
import 'package:musicorganizer/feature/common/write_confirm_sheet.dart';

/// 桌面 / 手机两条外壳分支：同一份内容，形态必须不同。
///
/// **为什么必须显式覆盖 [sheetAsDialogOverride]**：widget 测试跑在桌面宿主上，
/// `Repo.isDesktop` 恒为 true，不覆盖就永远只测到桌面分支，手机那条会烂掉没人知道。
///
/// **为什么断言「居中卡片 vs 底部抽屉」而不是断言「用了哪个 API」**：断言
/// `showDialog` 被调用只是把实现抄一遍；断言几何位置才真正锁住用户看到的东西
/// ——面板在窗口中央还是贴着底边。
void main() {
  Future<void> pumpHost(
    WidgetTester tester,
    void Function(BuildContext) onOpen, {
    double w = 1280,
    double h = 800,
  }) {
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    return tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.light, dark: false),
      home: Scaffold(
        body: Builder(
          builder: (BuildContext ctx) => TextButton(
            onPressed: () => onOpen(ctx),
            child: const Text('打开'),
          ),
        ),
      ),
    ));
  }

  tearDown(() => sheetAsDialogOverride = null);

  group('桌面对话框分支', () {
    setUp(() => sheetAsDialogOverride = true);

    testWidgets('面板出现在窗口中央，不是贴着底边', (WidgetTester tester) async {
      await pumpHost(
        tester,
        (BuildContext ctx) => showMoSheet<void>(
          ctx,
          title: '删除文件',
          children: <Widget>[for (int i = 0; i < 30; i++) Text('行 $i')],
          footer: const Text('确认删除'),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      expect(find.text('删除文件'), findsOneWidget);
      expect(find.text('确认删除'), findsOneWidget);

      final Rect panel = tester.getRect(find.byType(MoSheetScaffold));
      // 居中：上下留白大致相等（允许 40dp 误差，因为内容高度自适应）
      final double topGap = panel.top;
      final double bottomGap = 800 - panel.bottom;
      expect((topGap - bottomGap).abs(), lessThan(40),
          reason: '桌面对话框应当上下居中，实测上留白 $topGap 下留白 $bottomGap');
      // 不贴满整屏宽：桌面要留出背景可见区
      expect(panel.width, lessThanOrEqualTo(moDialogMaxWidth));
      expect(panel.left, greaterThan(0), reason: '左右必须留白，不能铺满窗口');
    });

    testWidgets('高度上限生效：300 行不会长到屏幕外', (WidgetTester tester) async {
      await pumpHost(
        tester,
        (BuildContext ctx) => showMoSheet<void>(
          ctx,
          title: '长列表',
          children: <Widget>[for (int i = 0; i < 300; i++) Text('行 $i')],
          footer: const Text('底栏按钮'),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      final Rect panel = tester.getRect(find.byType(MoSheetScaffold));
      expect(panel.height, lessThanOrEqualTo(800 * 0.82 + 1));
      expect(panel.top, greaterThanOrEqualTo(0));
      // 关键判据：对话框不贴底边。抽屉的 maxHeight 也是 0.82×800=656，
      // 只断言高度的话抽屉同样能过 —— 必须同时锁住「底边不贴屏」。
      expect(panel.bottom, lessThan(800),
          reason: '桌面对话框不能贴底边，贴底就说明退化成手机抽屉了');
      // 底栏必须仍在屏内——这是「确认按钮点得到」的硬约束
      expect(tester.getRect(find.text('底栏按钮')).bottom,
          lessThanOrEqualTo(800));
      expect(tester.getRect(find.text('底栏按钮')).bottom,
          lessThanOrEqualTo(panel.bottom + 1));
    });

    testWidgets('不画下拉条（桌面上拖不动，画着会误导）', (WidgetTester tester) async {
      await pumpHost(
        tester,
        (BuildContext ctx) => showMoSheet<void>(
          ctx,
          title: '标题',
          children: <Widget>[const Text('一行')],
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      // 下拉条是那个 36x4 的圆角小条；桌面对话框不应出现
      final Iterable<Container> bars = tester
          .widgetList<Container>(find.byType(Container))
          .where((Container c) => c.constraints?.maxWidth == 36);
      expect(bars.where((Container c) => c.constraints?.maxHeight == 4),
          isEmpty,
          reason: '桌面对话框不该有下拉条');
      // 同时锁住外壳：对话框是居中的，抽屉贴底 —— 防止「下拉条没了但外壳还是抽屉」
      final Rect panel = tester.getRect(find.byType(MoSheetScaffold));
      expect(panel.bottom, lessThan(800),
          reason: '桌面对话框不贴底边，实测底边 ${panel.bottom}');
    });

    testWidgets('点遮罩能关掉，且返回 null', (WidgetTester tester) async {
      Object? got = 'sentinel';
      await pumpHost(tester, (BuildContext ctx) async {
        // 用 String 而不是 void：void 的返回值没法断言「是 null」
        got = await showMoSheet<String>(
          ctx,
          title: '标题',
          children: <Widget>[const Text('一行')],
        );
      });
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('标题'), findsOneWidget);

      // 点左上角空白（遮罩区）
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.text('标题'), findsNothing);
      expect(got, isNull, reason: '取消关闭必须返回 null，调用方据此判断「没选」');
    });
  });

  group('手机抽屉分支', () {
    setUp(() => sheetAsDialogOverride = false);

    testWidgets('面板贴着底边，不是浮在窗口中央', (WidgetTester tester) async {
      await pumpHost(
        tester,
        (BuildContext ctx) => showMoSheet<void>(
          ctx,
          title: '删除文件',
          children: <Widget>[for (int i = 0; i < 30; i++) Text('行 $i')],
          footer: const Text('确认删除'),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      final Rect panel = tester.getRect(find.byType(MoSheetScaffold));
      // 与桌面分支的唯一判据差别：底边贴屏、上方全是遮罩
      expect(panel.bottom, closeTo(800, 1),
          reason: '手机抽屉必须贴底，实测底边 ${panel.bottom}');
      expect(panel.top, greaterThan(0), reason: '上方要留遮罩区');
      // 宽度由 Material 3 的底部抽屉规范决定（大屏封顶 640 并居中），
      // 这里只锁「不溢出屏幕」，不硬编码 640 —— 那是框架的默认值，不是我们的契约
      expect(panel.width, lessThanOrEqualTo(1280));
      expect(find.text('确认删除'), findsOneWidget);
    });

    testWidgets('画下拉条（手机上可以往下拖走）', (WidgetTester tester) async {
      await pumpHost(
        tester,
        (BuildContext ctx) => showMoSheet<void>(
          ctx,
          title: '标题',
          children: <Widget>[const Text('一行')],
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      final Iterable<Container> bars = tester
          .widgetList<Container>(find.byType(Container))
          .where((Container c) => c.constraints?.maxWidth == 36);
      expect(bars.where((Container c) => c.constraints?.maxHeight == 4),
          isNotEmpty,
          reason: '手机抽屉必须保留下拉条');
    });
  });

  group('平台判定', () {
    testWidgets('覆盖为 null 时回落到 Repo.isDesktop', (WidgetTester tester) async {
      sheetAsDialogOverride = null;
      // 测试宿主是 win32，isDesktop 为 true
      expect(sheetAsDialog, isTrue);
      sheetAsDialogOverride = false;
      expect(sheetAsDialog, isFalse);
    });
  });

  group('真实面板在对话框里也成立（WriteConfirmSheet，14 个调用点的公共入口）', () {
    setUp(() => sheetAsDialogOverride = true);

    testWidgets('30 条变更时确认按钮在屏内且可点', (WidgetTester tester) async {
      final List<WriteTarget> targets = <WriteTarget>[
        for (int i = 0; i < 30; i++)
          WriteTarget(
            docId: 'r/$i.mp3',
            name: '示例曲目 $i.mp3',
            path: '示例歌手',
            kind: WriteKind.tag,
            note: '示例来源',
            lines: <WriteLine>[
              WriteLine(
                label: '标题',
                oldText: '旧名 $i',
                newText: '新名 $i',
                key: 'title',
              ),
            ],
          ),
      ];

      List<WriteTarget>? got;
      await pumpHost(tester, (BuildContext ctx) async {
        got = await WriteConfirmSheet.show(
          ctx,
          title: '确认写入',
          subtitle: '勾中的曲目会被写入',
          targets: targets,
          unit: '首',
        );
      });
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      // 注意：不能量 `Dialog` 本身 —— 它的渲染盒就是整个路由（整屏），
      // 量出来永远是 800，区分不了形态。改为量真实可见的内容边界。
      // 另外 WriteConfirmSheet 用的是**自己的外壳**（SafeArea + ConstrainedBox
      // + Column(min)），不是 MoSheetScaffold，所以也不能锚 MoSheetScaffold。
      final Rect title = tester.getRect(find.text('确认写入'));
      final Finder commit = find.text('写入 30 首');
      expect(commit, findsOneWidget);
      final Rect commitRect = tester.getRect(commit);

      // 判别「居中卡片 vs 贴底抽屉」的两条硬指标：
      // 面板上方有可见背景、底栏下方也有可见背景。贴底抽屉的底栏会紧贴 800。
      expect(title.top, greaterThan(40),
          reason: '面板上方必须留出背景，实测标题 top=${title.top}');
      expect(800 - commitRect.bottom, greaterThan(20),
          reason: '底栏不能贴屏幕底边，实测下方只留 ${800 - commitRect.bottom}');
      // 高度被 0.82 上限截住，不会长成整屏
      expect(commitRect.bottom - title.top, lessThanOrEqualTo(800 * 0.82),
          reason: '内容高度应被上限截住');
      expect(title.left, greaterThan(0), reason: '左右要留白，不铺满整窗');

      await tester.tap(commit);
      await tester.pumpAndSettle();
      expect(got, isNotNull);
      expect(got!.length, 30);
    });
  });
}

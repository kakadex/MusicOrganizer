import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/repo.dart';
import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/core/fs/file_store.dart';
import 'package:musicorganizer/core/fs/tree_ref.dart';
import 'package:musicorganizer/core/model/tags.dart' as mo;
import 'package:musicorganizer/core/model/vfile.dart';
import 'package:musicorganizer/core/scan/search_index.dart';
import 'package:musicorganizer/feature/library/library_page.dart';

/// 表格模式（Windows 带表头的列表）回归测试。
///
/// ## 为什么要单独一组
///
/// 表格模式是 2026-11-29 新增的：曲库列表在 Windows 上多一行表头，
/// 每行按「标题 / 歌手 / 专辑 / 格式 / 大小 / 修改时间」分列渲染。
///
/// 它和 `widget_library_test.dart` 是**互斥的两条渲染路径**：
/// 那组用例断言「标题 + 副标题两行」，用 `tableModeOverride = false` 关掉表格；
/// 本文件反过来用 `true` 强制打开，专门测表格。
///
/// ## 抗假绿
///
/// 已验证：把 `_tableMode` 改回恒 `false`（表格不生效），本文件的
/// 「表头六列」用例会变红。只报「通过」的测试等于没有测试。
void main() {
  setUpAll(() {
    // 单测环境没有 path_provider，不给注入点的话后台 saveLibraryCache
    // 会挂起 20ms 轮询 Timer，用例结束时报「Timer is still pending」。
    Repo.dataDirOverride =
        () async => Directory.systemTemp.createTemp('mo_table_test_');
  });

  VFile audio(String id, String name, {int size = 1024, int modified = 1}) =>
      VFile(docId: id, parentId: 'r', name: name, size: size, lastModified: modified);

  void seed(Repo repo) {
    repo.resetForTest();
    repo.store = _MemStore(<String, List<VFile>>{
      'r': <VFile>[
        audio('r/a.mp3', 'a.mp3', size: 1024 * 1024, modified: 1700000000000),
        audio('r/b.flac', 'b.flac', size: 3 * 1024 * 1024, modified: 1710000000000),
        audio('r/c.wav', 'c.wav', size: 512, modified: 1720000000000),
      ],
    });
    final VFile a = audio('r/a.mp3', 'a.mp3', size: 1024 * 1024,
        modified: 1700000000000);
    a.cacheMeta(mo.Tags()
      ..put('title', '示例歌名')
      ..put('artist', '示例歌手')
      ..put('album', '示例专辑'), cover: true);
    final VFile b = audio('r/b.flac', 'b.flac', size: 3 * 1024 * 1024,
        modified: 1710000000000);
    b.cacheMeta(mo.Tags()..put('title', '另一首'));
    final VFile c = audio('r/c.wav', 'c.wav', size: 512, modified: 1720000000000);

    repo.settings.set('filter', 0);
    repo.settings.set('sort_key', 0);
    repo.settings.set('sort_desc', false);
    repo.setRoots(<TreeRef>[const TreeRef(treeUri: 'file:///r', rootDocId: 'r')]);
    repo.files = <VFile>[a, b, c];
    repo.index.clear();
    for (final VFile f in repo.files) {
      final Entry e = Entry(
        docId: f.docId,
        name: f.name,
        relPath: f.name,
        size: f.size,
        modified: f.lastModified,
        file: f,
      );
      if (f.metaCached()) e.applyTags(f.cachedTags, f.cachedHasCover);
      repo.index.add(e);
    }
  }

  Future<void> pumpTable(WidgetTester tester) async {
    LibraryPage.tableModeOverride = true;
    addTearDown(() => LibraryPage.tableModeOverride = null);
    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.light, dark: false),
      home: const Scaffold(body: LibraryPage()),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('表格模式：出现表头，六列齐全', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    // 「标题/歌手/专辑」既是列名也可能出现在数据里，所以用 findsWidgets；
    // 「格式/大小/修改时间」只可能来自表头，用 findsOneWidget 更严格。
    expect(find.text('标题'), findsWidgets, reason: '表头应有「标题」列');
    expect(find.text('歌手'), findsWidgets, reason: '表头应有「歌手」列');
    expect(find.text('专辑'), findsWidgets, reason: '表头应有「专辑」列');
    expect(find.text('格式'), findsOneWidget, reason: '表头应有「格式」列');
    expect(find.text('大小'), findsOneWidget, reason: '表头应有「大小」列');
    expect(find.text('修改时间'), findsOneWidget, reason: '表头应有「修改时间」列');
  });

  // ───────────────────────────────────────────────────────────────────
  // 2026-12-10 用户反馈「桌面端没有时长显示」。
  //
  // 根因：`_tableColumns` 原来八列里**没有时长列**，`_tableCells` 也没有
  // 对应的 key，所以时长永远没地方显示——不是没读到，是根本没显示位。
  //
  // 这两条用例一起钉住「列头出现」+「值真的渲染出来」，
  // 只钉列头会漏掉「列在但值为空」这种假绿。
  // ───────────────────────────────────────────────────────────────────
  testWidgets('表格模式：表头有时长列', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    expect(find.text('时长'), findsOneWidget,
        reason: '桌面表格必须有「时长」列（用户 2026-12-10 要求）');
  });

  testWidgets('表格模式：时长列显示 mm:ss，没读到的显示「—」',
      (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    seed(repo);
    // 给第一首补上时长（275072ms = 4:35），其余两首保持 0（未读）
    final VFile a = repo.files.firstWhere((VFile f) => f.docId == 'r/a.mp3');
    a.cacheAudioMeta(durationMs: 275072);
    // 索引里的 Entry 也要同步（真实链路由 _rebuildIndex / loadMeta 负责）
    repo.index.find('r/a.mp3')?.applyAudioMeta(durationMs: 275072);

    await pumpTable(tester);

    expect(find.text('4:35'), findsWidgets,
        reason: '275072ms 应格式化成 4:35');
    expect(find.text('275072'), findsNothing, reason: '不应显示裸毫秒数');
    // 没读到时长的行显示「—」而不是 0:00
    expect(find.text('—'), findsWidgets,
        reason: '未读到时长应显示「—」，不能显示 0:00');
  });

  testWidgets('表格模式：点「时长」列头能排序且把值落盘',
      (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    seed(repo);
    final VFile a = repo.files.firstWhere((VFile f) => f.docId == 'r/a.mp3');
    a.cacheAudioMeta(durationMs: 100000);
    final VFile b = repo.files.firstWhere((VFile f) => f.docId == 'r/b.flac');
    b.cacheAudioMeta(durationMs: 300000);
    repo.index.find('r/a.mp3')?.applyAudioMeta(durationMs: 100000);
    repo.index.find('r/b.flac')?.applyAudioMeta(durationMs: 300000);

    await pumpTable(tester);
    await tester.tap(find.text('时长'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull, reason: '点时长列头不应崩');
    // 排序键 10 = 时长（`_sorts` 第 11 项，0 基下标 10）
    expect(repo.settings.get<int>('sort_key'), 10,
        reason: '排序键应落盘为 10（时长）');
  });

  testWidgets('表格模式：点表头「格式」能排序且不崩', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    await tester.tap(find.text('格式'));
    await tester.pumpAndSettle();

    // 排序后列表仍正常渲染
    expect(find.text('示例歌名'), findsWidgets);
    expect(tester.takeException(), isNull);
    // 排序键应落盘（设置里记成 7 = 格式）
    expect(Repo.instance.settings.get<int>('sort_key'), 7);
  });

  testWidgets('表格模式：大小列显示人读格式，不是裸字节数',
      (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    expect(find.text('1.0 MB'), findsWidgets,
        reason: '1024*1024 字节应格式化成 1.0 MB');
    expect(find.text('1048576'), findsNothing, reason: '不应显示裸字节数');
  });

  testWidgets('表格模式：关掉后表头消失（证明开关真的起作用）',
      (WidgetTester tester) async {
    seed(Repo.instance);
    LibraryPage.tableModeOverride = false;
    addTearDown(() => LibraryPage.tableModeOverride = null);
    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.light, dark: false),
      home: const Scaffold(body: LibraryPage()),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));

    // 关掉表格后「修改时间」这种只属于表头的列名不该出现
    expect(find.text('修改时间'), findsNothing,
        reason: '表格关闭时不应有表头列名');
    expect(find.text('示例歌手 · 示例专辑'), findsWidgets,
        reason: '关闭表格应回到「歌手 · 专辑」两行渲染');
  });

  // ───────────────────────────────────────────────────────────────────
  // 桌面端单击一行**不得**弹出详情窗口。
  //
  // 用户 2026-11-30 实测反馈：「桌面版单击不应该出现这个窗口」。
  // 桌面语义是「单击选中、双击打开」，单击就弹窗会抢掉双击的手势。
  //
  // 断言方式：点一行后表格仍在、且**没有**出现详情面板里的专属内容。
  // 详情面板的特征是出现「归类到歌手目录」按钮（只有详情里有）。
  // ───────────────────────────────────────────────────────────────────
  testWidgets('桌面端单击一行：只选中，不弹详情窗口', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    // 点第一行（列表里的「示例歌名」）
    await tester.tap(find.text('示例歌名').first);
    // **必须等过双击判定窗口**：InkWell 挂了 onDoubleTap 时，单击回调
    // 要等 kDoubleTapTimeout(300ms) 才由系统确认。早查会误判为「没弹窗」，
    // 那是假绿——实测过：tap 后立即查命中 0，等 500ms 后命中 1。
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    // 详情窗口里的专属按钮不该出现
    expect(find.text('归类到歌手目录'), findsNothing,
        reason: '单击不应弹出详情窗口——那是手机端语义，桌面上会抢掉双击');
    // 表格仍在（没被弹窗遮掉）
    expect(find.text('修改时间'), findsOneWidget,
        reason: '单击后表头应仍在，说明没有打开全屏/模态的详情页');
  });

  // ───────────────────────────────────────────────────────────────────
  // 单击必须**立刻**响应，不能等 300ms 的双击判定窗口。
  //
  // 守的是手感：InkWell 同挂 onTap + onDoubleTap 时 onTap 被延迟
  // kDoubleTapTimeout(300ms)。实测过：tap 后立即与 +100ms 都不触发，
  // +350ms 才触发。桌面上「单击=选中」若沿用 onTap 就是肉眼可见的迟钝，
  // 所以改走 Listener.onPointerDown（不参与手势竞技场，零延迟）。
  //
  // 断言方式：监听页面上是否出现过「选中态」。用 SongRow 的 selected 传参
  // 做观测点最直接——但它是内部状态，这里改用**行为等价**的观测：
  // onPointerDown 一旦触发就会 setState，于是下一次 pump 必定重绘。
  // 因此断言「30ms 内已经发生过一次重建」即可区分两条路径。
  // ───────────────────────────────────────────────────────────────────
  testWidgets('桌面端单击：行在 30ms 内就进入选中态（不被双击判定拖慢）',
      (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    // 点之前：该行不是选中态（没有复选框、背景无强调色）
    final Finder rowText = find.text('示例歌名').first;

    await tester.tap(rowText);
    // 只等 30ms —— 远小于 300ms 的双击窗口。
    // 走 onPointerDown 时这一帧就已 setState；走 onTap 时要等到 300ms 后。
    await tester.pump(const Duration(milliseconds: 30));

    // 选中态的表现：SongRow 收到 selected=true 时背景用 soft 色。
    // 用 Container 的 decoration 颜色判定，比找复选框稳（复选框只在多选态出现）。
    final Iterable<Widget> containers = tester.widgetList<Widget>(
      find.ancestor(of: rowText, matching: find.byType(Container)),
    );
    bool hasSelectedBg = false;
    for (final Widget w in containers) {
      if (w is Container) {
        final Decoration? d = w.decoration;
        if (d is BoxDecoration && d.color != null) hasSelectedBg = true;
      }
    }
    expect(hasSelectedBg, isTrue,
        reason: '30ms 内该行应已有选中背景（onPointerDown 零延迟）；'
            '若为 false 说明还走的是延迟 300ms 的 onTap');

    // 收尾：把双击判定的 300ms 定时器跑完，否则测试结束时报
    // 「A Timer is still pending even after the widget tree was disposed」。
    // 这是 InkWell 挂了 onDoubleTap 的固有行为，与被测逻辑无关。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  });

  // ───────────────────────────────────────────────────────────────────
  // **Tab 与方向键必须走同一条路径**（2026-12-01 用户第三次反馈）。
  //
  // 用户原话：「选中的目标和 TAB 选中的目标应该是统一的，颜色也应该是
  // 统一的，现在 TAB 选中深色斑马条还是看不到蓝色」。
  //
  // 根因（探针实测）：Tab 默认走 Flutter 的**焦点遍历**，在控件之间转移
  // focus，**根本不经过列表页的 `_current`**。所以我前两轮改的 `rowCurrent`
  // 蓝底对 Tab 完全无效——方向键能触发，Tab 一次都碰不到。
  //
  // 这条用例断言：按 Tab 后，当前行**必须出现与方向键相同的蓝底**。
  // ───────────────────────────────────────────────────────────────────
  testWidgets('按 Tab 也产生蓝底（与方向键同一条路径）',
      (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    /// 找某个标题所在行的背景色。
    Color? bgOf(String title) {
      final Iterable<Widget> cs = tester.widgetList<Widget>(
        find.ancestor(of: find.text(title), matching: find.byType(Container)),
      );
      for (final Widget w in cs) {
        if (w is Container) {
          final Decoration? d = w.decoration;
          if (d is BoxDecoration && d.color != null) return d.color;
        }
      }
      return null;
    }

    final Color selectedColor = MoPalette.light.rowSelected;

    // 按一次 Tab：应把「当前项」定位到第一行并给出蓝底
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    // 第一行（示例歌名）应变成选中蓝
    final Color? afterTab = bgOf('示例歌名');
    expect(afterTab, selectedColor,
        reason: '按 Tab 后第一行必须是选中蓝（$selectedColor），'
            '实际是 $afterTab。若为 null 或条纹色，说明 Tab 没走到 '
            '_current 这条路径——这正是用户说的「TAB 选中看不到蓝色」');

    // 再按一次：蓝底应移到第二行，第一行恢复
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(bgOf('示例歌名'), isNot(selectedColor),
        reason: 'Tab 移到下一行后，上一行不该还是选中蓝');
  });

  // ───────────────────────────────────────────────────────────────────
  // **单击选中 + Tab 选中，界面上只能有一个蓝底**（2026-12-01 用户反馈）。
  //
  // 用户原话：「单击选中一个目标后，TAB 选中一个目标，会出现两个目标，
  // 这两个应该是统一的，**以后选中的那个为准，不应该同时出现两个选中**」。
  //
  // 根因：`_selected`（点击）与 `_current`（键盘当前项）是**两个独立状态**，
  // 各自都画蓝底。点 A 再按 Tab，A 仍留在 `_selected` 里，B 进了 `_current`，
  // 于是两行同时亮。
  //
  // 修法：移动当前项时**同时把选中也移过去**（非多选态下永远只有一行选中）。
  // ───────────────────────────────────────────────────────────────────
  testWidgets('单击选中后再按 Tab：只能有一个蓝底，以后选中的为准',
      (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    Color? bgOf(String title) {
      final Iterable<Widget> cs = tester.widgetList<Widget>(
        find.ancestor(of: find.text(title), matching: find.byType(Container)),
      );
      for (final Widget w in cs) {
        if (w is Container) {
          final Decoration? d = w.decoration;
          if (d is BoxDecoration && d.color != null) return d.color;
        }
      }
      return null;
    }

    final Color selectedColor = MoPalette.light.rowSelected;

    // ① 先单击第一行 → 它应该是蓝
    await tester.tap(find.text('示例歌名').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(bgOf('示例歌名'), selectedColor, reason: '单击后该行应变蓝');

    // ② 再按 Tab 移到下一行
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    // ③ 关键断言：把界面上**所有**蓝底行数出来，必须恰好 1 行
    final int blueCount = tester
        .widgetList<Container>(find.byType(Container))
        .where((Container c) {
          final Decoration? d = c.decoration;
          return d is BoxDecoration && d.color == selectedColor;
        })
        .length;

    expect(blueCount, 1,
        reason: '界面上只能有 1 个蓝底。实际 $blueCount 个 —— '
            '若是 2，就是用户说的「单击选中一个、Tab 又选中一个，出现两个目标」');

    // ④ 而且必须是「以最后那次的为准」：蓝在第二行，不在第一行
    expect(bgOf('示例歌名'), isNot(selectedColor),
        reason: '按 Tab 后，之前单击选中的行必须让出蓝底（以后选中的为准）');
  });

  // ───────────────────────────────────────────────────────────────────
  // **点列表空白处清空选择**（2026-12-02 用户要求）。
  //
  // 曲目不满一屏时，最后一行下方是一大片空白。资源管理器 / iTunes 的通用
  // 习惯是「点空白 = 取消选择」，这里补齐。
  //
  // 关键：清空必须连 `_current`（键盘当前项）一起清——它与点击选中共用
  // 同一种蓝底，只清 `_selected` 会剩一条蓝，用户看到的仍是「还选着」。
  // ───────────────────────────────────────────────────────────────────

  /// 数出界面上所有「选中蓝底」的行数。0 = 没有任何选中。
  int blueRows(WidgetTester tester) => tester
      .widgetList<Container>(find.byType(Container))
      .where((Container c) {
        final Decoration? d = c.decoration;
        return d is BoxDecoration && d.color == MoPalette.light.rowSelected;
      })
      .length;

  /// 列表下方空白的一个点。
  ///
  /// 不用「最后一行的文本」定位：表格模式渲染的是标签标题，没标签的行显示
  /// 文件名，写死某个文本会脆。改用曲目 ListView 自身的矩形——3 首 × 44dp
  /// 远小于一屏，底边往上 30dp 必定落在空白区。
  ///
  /// 注意页面上有**两个** ListView（顶部筛选条是横向的那个），必须挑纵向的。
  Offset blankBelow(WidgetTester tester) {
    final Finder f = find.byWidgetPredicate(
      (Widget w) => w is ListView && w.scrollDirection == Axis.vertical,
    );
    final Rect r = tester.getRect(f);
    return Offset(r.center.dx, r.bottom - 30);
  }

  testWidgets('点列表下方空白：清空选择，一个蓝底都不剩',
      (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    // ① 先单击选中一行
    await tester.tap(find.text('示例歌名').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(blueRows(tester), 1, reason: '前提：单击后应有 1 行选中');

    // ② 点最后一行下方的空白
    await tester.tapAt(blankBelow(tester));
    await tester.pumpAndSettle();

    expect(blueRows(tester), 0,
        reason: '点空白后不该还有任何蓝底 —— 若剩 1 个，'
            '就是只清了 _selected 没清 _current（键盘当前项那条蓝）');
  });

  testWidgets('多选后点空白：退出多选，操作条消失', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    // Ctrl+A 全选进多选
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('已选 3'), findsOneWidget, reason: '前提：应已全选 3 首');

    await tester.tapAt(blankBelow(tester));
    await tester.pumpAndSettle();

    expect(find.textContaining('已选'), findsNothing,
        reason: '点空白应退出多选、收起底部操作条');
    expect(blueRows(tester), 0, reason: '多选清空后也不该剩蓝底');
  });

  testWidgets('点行不清空：空白判定不能误伤正常选中', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    await tester.tap(find.text('示例歌名').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // 再点另一行：应当换成那一行选中，而不是被「空白判定」清成 0
    await tester.tap(find.text('另一首').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(blueRows(tester), 1,
        reason: '点在行上必须正常选中。若为 0，说明空白判定把行也算成空白了');
  });

  testWidgets('右键点空白不清空：右键要留给上下文菜单', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    await tester.tap(find.text('示例歌名').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(blueRows(tester), 1);

    await tester.tapAt(blankBelow(tester), buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    expect(blueRows(tester), 1,
        reason: '右键不是「取消选择」手势，选中必须保留');
  });

  testWidgets('键盘 Tab 选中后点空白：同样清空', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(blueRows(tester), 1, reason: '前提：Tab 应产生一行蓝底');

    await tester.tapAt(blankBelow(tester));
    await tester.pumpAndSettle();

    expect(blueRows(tester), 0, reason: '键盘当前项也要能被点空白清掉');
  });

  testWidgets('点左侧页面边距那条空白带：同样清空', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpTable(tester);

    await tester.tap(find.text('示例歌名').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(blueRows(tester), 1);

    // 列表左缘再往左 8dp = 页面 16dp 内边距里，用户眼里也是空白。
    // 这条带没有任何子组件，Listener 必须是 opaque 才收得到事件。
    final Rect r = tester.getRect(find.byWidgetPredicate(
      (Widget w) => w is ListView && w.scrollDirection == Axis.vertical,
    ));
    await tester.tapAt(Offset(r.left - 8, r.center.dy));
    await tester.pumpAndSettle();

    expect(blueRows(tester), 0,
        reason: '左右页面边距也是空白，点它应清空。'
            '若仍为 1，说明 Listener 没设 opaque，那条竖带收不到指针事件');
  });
}

class _MemStore implements FileStore {
  _MemStore(this.tree);
  final Map<String, List<VFile>> tree;

  @override
  Future<List<VFile>> children(VFile dir) async =>
      tree[dir.docId] ?? const <VFile>[];

  @override
  Future<String?> openWithPlayer(VFile f) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

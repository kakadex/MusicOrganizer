import 'dart:io';

import 'package:flutter/material.dart';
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

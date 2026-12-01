import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/repo.dart';
import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/app/ui_kit.dart';
import 'package:musicorganizer/core/fs/file_store.dart';
import 'package:musicorganizer/core/fs/tree_ref.dart';
import 'package:musicorganizer/core/model/tags.dart' as mo;
import 'package:musicorganizer/core/model/vfile.dart';
import 'package:musicorganizer/core/scan/search_index.dart';
import 'package:musicorganizer/feature/library/detail_side_panel.dart';
import 'package:musicorganizer/feature/library/library_page.dart';

/// 右侧常驻详情栏（0.3.24）回归测试。
///
/// ## 为什么必须显式设窗口尺寸
///
/// 侧栏只在「窗口够宽」时显示（阈值 = 300 侧栏 + 620 列表 = 920dp）。
/// 而 `flutter test` 默认画布是 **800×600** —— 也就是说**默认环境里侧栏
/// 根本不会渲染**。
///
/// 这一点很关键：写完侧栏后先跑全量，894 条全绿，但那是**假绿**——
/// 测试压根没看到侧栏。所以这组用例必须 `setSurfaceSize(1280, 800)`，
/// 否则测的是「侧栏不出现」这条路径，功能坏了也不会红。
///
/// ## 抗假绿
///
/// 已实测：把 `_showDetailPanel` 改成恒 `false` → 本文件「侧栏出现」用例变红；
/// 把侧栏里的字段删掉 → 字段断言变红。
void main() {
  setUpAll(() {
    Repo.dataDirOverride =
        () async => Directory.systemTemp.createTemp('mo_panel_test_');
  });

  VFile audio(String id, String name) =>
      VFile(docId: id, parentId: 'r', name: name, size: 1024, lastModified: 1);

  void seed(Repo repo) {
    repo.resetForTest();
    final VFile a = audio('r/a.mp3', 'a.mp3');
    a.cacheMeta(mo.Tags()
      ..put('title', '示例歌名')
      ..put('artist', '示例歌手')
      ..put('album', '示例专辑')
      ..put('year', '2020')
      ..put('genre', '流行'), cover: true);
    final VFile b = audio('r/b.flac', 'b.flac');

    repo.store = _MemStore(<String, List<VFile>>{
      'r': <VFile>[a, b],
    });
    repo.settings.set('filter', 0);
    repo.settings.set('sort_key', 0);
    repo.settings.set('sort_desc', false);
    repo.setRoots(<TreeRef>[const TreeRef(treeUri: 'file:///r', rootDocId: 'r')]);
    repo.files = <VFile>[a, b];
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

  /// 在指定宽度下挂载曲库页。宽度决定侧栏是否显示。
  ///
  /// **必须用 `tester.view.physicalSize`，不能用 `setSurfaceSize`**：
  /// 实测（2026-12-02 探针）`setSurfaceSize(1280,800)` 之后
  /// `MediaQuery.size` 仍是 **800×600** —— 它改的是渲染表面，不喂给
  /// MediaQuery。而侧栏的显示判断读的正是 MediaQuery，于是无论怎么设，
  /// 侧栏都不出现、用例全红。
  ///
  /// `physicalSize` + `devicePixelRatio = 1.0` 才是能真正改到
  /// `MediaQuery.size` 的写法。
  Future<void> pumpAt(WidgetTester tester, double width) async {
    LibraryPage.tableModeOverride = true;
    addTearDown(() => LibraryPage.tableModeOverride = null);
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.light, dark: false),
      home: const Scaffold(body: LibraryPage()),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('窗口够宽（1280）：右侧详情栏出现', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpAt(tester, 1280);

    expect(find.byType(DetailSidePanel), findsOneWidget,
        reason: '1280 宽下侧栏必须出现。若不出现，说明阈值或布局分支写错了');
    // 未选歌时给指引文案，不是一块死白
    expect(find.textContaining('选中一首歌'), findsOneWidget,
        reason: '空态应给一句指引');
  });

  testWidgets('窗口太窄（800）：侧栏不出现，列表不被挤', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpAt(tester, 800);

    expect(find.byType(DetailSidePanel), findsNothing,
        reason: '800 宽下若仍显示侧栏，列表只剩 500dp，列会被压扁');
    expect(find.text('示例歌名'), findsWidgets, reason: '列表本身要正常显示');
  });

  testWidgets('选中一首歌：侧栏显示它的标签与文件信息',
      (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpAt(tester, 1280);

    // 单击第一行
    await tester.tap(find.text('示例歌名').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // 侧栏里应出现这首歌的字段值
    expect(find.text('示例歌手'), findsWidgets, reason: '侧栏应显示歌手');
    expect(find.text('示例专辑'), findsWidgets, reason: '侧栏应显示专辑');
    expect(find.text('2020'), findsWidgets, reason: '侧栏应显示年份');
    expect(find.text('流行'), findsWidgets, reason: '侧栏应显示流派');
  });

  testWidgets('切换选中：侧栏内容跟着换', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpAt(tester, 1280);

    await tester.tap(find.text('示例歌名').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('示例歌手'), findsWidgets);

    // 点第二首。**不用 `find.text('b.flac')` 定位**：表格模式下无标签的
    // 歌显示文件名，但列宽有限时会被 ellipsis 截断，文本查找不可靠。
    // 改用「列表里的第二行」这个几何位置。
    final Finder rows = find.byType(SongRow);
    expect(rows.evaluate().length, greaterThanOrEqualTo(2),
        reason: '前提：列表里应有两行');
    await tester.tap(rows.at(1));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // **断言必须限定在侧栏内部**：表格模式的「歌手」列本身也会显示
    // 「示例歌手」，全局查找会误判成「侧栏没更新」（实测踩到：点行1后
    // 全局仍能找到 1 处，那是列表的歌手列，不是侧栏）。
    final Finder panel = find.byType(DetailSidePanel);
    expect(
      find.descendant(of: panel, matching: find.text('示例歌手')),
      findsNothing,
      reason: '换到没有歌手的歌后，侧栏不该还留着上一首的歌手',
    );
    expect(
      find.descendant(of: panel, matching: find.text('b.flac')),
      findsWidgets,
      reason: '侧栏应显示新选中那首的文件名',
    );
  });

  testWidgets('侧栏三个操作按钮都在', (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpAt(tester, 1280);

    await tester.tap(find.text('示例歌名').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('编辑标签'), findsWidgets);
    expect(find.text('播放'), findsWidgets);
    expect(find.text('归类到歌手目录'), findsWidgets);
  });

  testWidgets('手机端不显示侧栏（只影响桌面）', (WidgetTester tester) async {
    seed(Repo.instance);
    // 强制关掉表格模式 = 模拟手机那条渲染路径
    LibraryPage.tableModeOverride = false;
    addTearDown(() => LibraryPage.tableModeOverride = null);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.light, dark: false),
      home: const Scaffold(body: LibraryPage()),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(DetailSidePanel), findsNothing,
        reason: '非表格模式（手机路径）不该有侧栏');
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

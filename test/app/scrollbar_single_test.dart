import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/repo.dart';
import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/core/fs/file_store.dart';
import 'package:musicorganizer/core/fs/tree_ref.dart';
import 'package:musicorganizer/core/model/vfile.dart';
import 'package:musicorganizer/core/scan/search_index.dart';
import 'package:musicorganizer/feature/library/library_page.dart';

/// 滚动条回归测试（0.3.25）。
///
/// ## 这个缺陷为什么必须单独锁一条
///
/// 用户 2026-12-01 截图反馈「鼠标滚轮上下滚动的时候出现两个滚动条」，能看到
/// 列表右缘有两条并排的竖条。
///
/// 根因：Flutter 在 Windows / macOS / Linux 下**会自动给竖直列表套一层
/// Scrollbar**（`material/app.dart` 的 `MaterialScrollBehavior.buildScrollbar`），
/// 而曲库页又手动包了一层 —— 两层同时画。
///
/// ## 为什么测试必须先显式设成 Windows 平台
///
/// `flutter test` 默认平台**不是** Windows，此时 Flutter 那层自动滚动条不会
/// 生效。实测：默认平台下 `Scrollbar` 只有 1 个（复现不出缺陷），显式
/// `platform: TargetPlatform.windows` 才有 2 个。
///
/// **所以下面这条用例必须带 `platform: TargetPlatform.windows`**，否则它是
/// 假绿 —— 看着通过，实际在真机上仍然是两条。
///
/// ## 抗假绿
///
/// 已实测：把 `ScrollConfiguration(scrollbars: false)` 去掉 → 本用例报
/// `Expected: <1> Actual: <2>`。
void main() {
  setUpAll(() {
    Repo.dataDirOverride =
        () async => Directory.systemTemp.createTemp('mo_scrollbar_test_');
  });

  VFile audio(String id, String name) =>
      VFile(docId: id, parentId: 'r', name: name, size: 1024, lastModified: 1);

  void seed(Repo repo) {
    repo.resetForTest();
    final VFile a = audio('r/a.mp3', 'a.mp3');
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
      repo.index.add(Entry(
          docId: f.docId,
          name: f.name,
          relPath: f.name,
          size: f.size,
          modified: f.lastModified,
          file: f));
    }
  }

  Future<void> pumpWin(WidgetTester tester, {required bool tableMode}) async {
    LibraryPage.tableModeOverride = tableMode;
    addTearDown(() => LibraryPage.tableModeOverride = null);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(MaterialApp(
      // **必须显式声明 Windows**，否则 Flutter 的自动滚动条不生效、测不出问题
      theme: MoTheme.build(MoPalette.light, dark: false)
          .copyWith(platform: TargetPlatform.windows),
      home: const Scaffold(body: LibraryPage()),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('表格模式：只能有 1 个 Scrollbar（不能两条）',
      (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpWin(tester, tableMode: true);

    final int count = find.byType(Scrollbar).evaluate().length;
    expect(count, 1,
        reason: '只能有 1 个滚动条。实际 $count 个 —— '
            '若是 2，就是用户截图里的「两个滚动条」：'
            'Flutter 在 Windows 下自动加了一层，曲库页又手动加了一层');
  });

  testWidgets('非表格模式（手机路径）也只有 1 个 Scrollbar',
      (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpWin(tester, tableMode: false);

    expect(find.byType(Scrollbar).evaluate().length, 1,
        reason: '两条渲染路径都不该出现双滚动条');
  });

  testWidgets('保留的那个是常显的（thumbVisibility=true）',
      (WidgetTester tester) async {
    seed(Repo.instance);
    await pumpWin(tester, tableMode: true);

    final Iterable<Scrollbar> bars = tester.widgetList<Scrollbar>(
      find.byType(Scrollbar),
    );
    expect(bars.length, 1);
    expect(bars.first.thumbVisibility, isTrue,
        reason: '留下的必须是「常显」那个（0.3.19 的需求）。'
            '若为 null，说明留下的是 Flutter 自带的「滚动才出现」那层，需求被改坏了');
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

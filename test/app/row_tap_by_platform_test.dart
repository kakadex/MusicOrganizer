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

/// 「点一首歌之后会发生什么」——按平台分开锁住（0.3.26）。
///
/// ## 为什么必须单独一组
///
/// 用户 2026-12-04 真机截图对比发现：安卓上点一首歌**只变蓝选中、不弹详情**，
/// 而他装的 v0.3.17 是弹的。
///
/// 根因：v0.3.21「桌面单击改 Windows 语义」把 `_onRowTapDesktop` 结尾的
/// `_showDetail(e)` 换成了 `_selectOnly(...)`。那次改动本意只针对桌面，但
/// **这个函数在手机端也会被调用** —— `_CoverRow` 的 `onTap` 是
/// `onDesktopTap != null ? ... : onPhoneTap`，而 `onDesktopTap` 无论桌面还是
/// 手机都传了，所以手机端永远走桌面分支、`onPhoneTap` 成了死代码。
///
/// ## 为什么 900 条测试没抓到
///
/// `flutter test` 在 Windows 上跑，`Repo.isDesktop` 恒为 true —— **手机分支
/// 在测试里根本走不到**。所以这组用例用 `Repo.isDesktopOverride` 把平台切到
/// 手机，否则它们也是假绿。
///
/// ## 抗假绿
///
/// 已实测：把 `_onRowTapDesktop` 里的 `if (!Repo.isDesktop) { _showDetail(e); return; }`
/// 删掉 → 「手机端点歌弹详情」用例变红。
void main() {
  setUpAll(() {
    Repo.dataDirOverride =
        () async => Directory.systemTemp.createTemp('mo_tap_test_');
  });

  tearDown(() {
    Repo.isDesktopOverride = null;
    LibraryPage.tableModeOverride = null;
  });

  VFile audio(String id, String name) =>
      VFile(docId: id, parentId: 'r', name: name, size: 1024, lastModified: 1);

  void seed(Repo repo) {
    repo.resetForTest();
    final VFile a = audio('r/a.mp3', 'a.mp3');
    a.cacheMeta(mo.Tags()
      ..put('title', '示例歌名')
      ..put('artist', '示例歌手')
      ..put('album', '示例专辑'));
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

  /// [phone] = true 时把平台切成手机，走手机那条渲染与点击路径。
  ///
  /// 宽度按平台给：手机 420（窄屏），桌面 1280（表格模式需要足够宽度，
  /// 420 装不下六列会触发 RenderFlex 溢出，那是测试环境限制、不是缺陷）。
  Future<void> pump(WidgetTester tester, {required bool phone}) async {
    Repo.isDesktopOverride = !phone;
    LibraryPage.tableModeOverride = phone ? false : true;
    tester.view.physicalSize = phone ? const Size(420, 900) : const Size(1280, 800);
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

  testWidgets('手机端：点一首歌弹出详情面板', (WidgetTester tester) async {
    seed(Repo.instance);
    await pump(tester, phone: true);

    await tester.tap(find.text('示例歌名').first);
    // 等过双击判定窗口（300ms），再等弹层动画
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // 手机端 `showMoModal` 走的是底部抽屉（BottomSheet），不是对话框。
    expect(find.byType(BottomSheet), findsOneWidget,
        reason: '手机端单击一行必须弹出详情面板 —— '
            '若这里找不到，就是 v0.3.21 那个回归又回来了：'
            '手机端点歌只变蓝、不弹详情');
    // 面板内容也在：详情里那几项标签
    expect(find.text('归类到歌手目录'), findsWidgets,
        reason: '详情面板底部三个按钮应齐全');
  });

  testWidgets('桌面端：点一首歌只选中，不弹详情弹窗', (WidgetTester tester) async {
    seed(Repo.instance);
    await pump(tester, phone: false);

    await tester.tap(find.text('示例歌名').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // **不能用 `find.text('编辑标签')` 判断**：0.3.24 加的右侧常驻详情栏里
    // 也有同名按钮，全局查找会误判成「弹窗弹出来了」（实测踩到）。
    //
    // 区分办法：弹窗是 ModalBottomSheet / Dialog 这类路由，侧栏是页面里的
    // 普通组件。这里直接查有没有弹层路由。
    expect(find.byType(BottomSheet), findsNothing,
        reason: '桌面端单击只选中，不该弹出详情弹窗（这是 0.3.21 要的 Windows 语义）');
    expect(find.byType(AlertDialog), findsNothing,
        reason: '桌面端不该弹对话框形式的详情');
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

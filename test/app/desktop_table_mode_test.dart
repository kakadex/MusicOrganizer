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

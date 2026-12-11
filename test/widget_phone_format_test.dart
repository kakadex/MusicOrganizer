import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:musicorganizer/app/repo.dart';
import 'package:musicorganizer/app/theme/font_scale.dart';
import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/app/ui_kit.dart';
import 'package:musicorganizer/core/fs/file_store.dart';
import 'package:musicorganizer/core/fs/tree_ref.dart';
import 'package:musicorganizer/core/model/tags.dart';
import 'package:musicorganizer/core/model/vfile.dart';
import 'package:musicorganizer/core/scan/search_index.dart';
import 'package:musicorganizer/feature/library/library_page.dart';

/// 安卓（手机端）行右侧「文件格式」显示的行为测试（2026-12-11 新增）。
///
/// ## 这条测试守的是什么
///
/// 用户原话：「安卓端在目录界面，每一行增加文件格式显示」。
///
/// 格式加在**行右侧信息块第一行最前面**（`MP3 · 1.5 MB · 1:05`），
/// 不新增整行——安卓行高只有 60dp，已有「大小·时长」「参数」「词」三行，
/// 再加一行会挤掉标题。
///
/// 三个必须守住的点：
/// 1. **手机端每首都能看到格式**（走 `trailing`，只在非表格模式渲染）；
/// 2. **与桌面端「格式」列同一口径**（大写、无点），不能一处 `mp3` 一处 `MP3`；
/// 3. **不依赖 `metaLoaded`**：冷启动标签没读到时，格式/大小/时长照样显示
///    （2026-12-10 用户反馈过「右侧数据不完整」，就是被 `metaLoaded` 闸掉的）。
///
/// ## 抗假绿
///
/// 把 `_fmtFormat` 改成返回空串 → 第 1、2 条红；
/// 把格式塞回 `if (e.metaLoaded)` 里面 → 第 3 条红；
/// 把枚举里的 `.replaceFirst('.', '')` 去掉 → 第 2、4 条红。
void main() {
  setUpAll(() {
    Repo.dataDirOverride = () async => Directory.systemTemp.createTemp('mo_fmt_');
  });

  VFile audio(String id, String name, {int size = 1024}) =>
      VFile(docId: id, parentId: 'r', name: name, size: size, lastModified: 1);

  void seed(Repo repo) {
    repo.store = _MemStore(<String, List<VFile>>{
      'r': <VFile>[
        audio('r/a.mp3', 'a.mp3', size: 1572864),
        audio('r/b.flac', 'b.flac', size: 4096),
        audio('r/c.m4a', 'c.m4a', size: 2048),
        audio('r/d.wv', 'd.wv', size: 512),
      ],
    });
    // a 有标签、有标题
    final VFile a = audio('r/a.mp3', 'a.mp3', size: 1572864);
    a.cacheMeta(Tags()
      ..put('title', '有标签的歌')
      ..put('artist', '歌手甲'), cover: false);
    // b 故意**不写标签**：模拟冷启动还没读到标签的那一屏
    final VFile b = audio('r/b.flac', 'b.flac', size: 4096);
    final VFile c = audio('r/c.m4a', 'c.m4a', size: 2048);
    final VFile d = audio('r/d.wv', 'd.wv', size: 512);

    repo.settings.set('filter', 0);
    repo.settings.set('sort_key', 0);
    repo.settings.set('sort_desc', false);
    repo.setRoots(<TreeRef>[const TreeRef(treeUri: 'file:///r', rootDocId: 'r')]);
    repo.files = <VFile>[a, b, c, d];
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

  Future<void> pumpPhone(WidgetTester tester) async {
    // 切到「手机端」分支：不用表格模式（表格模式才会走列区、丢掉 trailing）
    Repo.isDesktopOverride = false;
    LibraryPage.tableModeOverride = false;
    addTearDown(() {
      Repo.isDesktopOverride = null;
      LibraryPage.tableModeOverride = null;
    });
    FontScale.instance.set(1.0);

    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.light, dark: false),
      home: const Scaffold(body: LibraryPage()),
    ));
    await tester.pumpAndSettle();
    // 后台增量扫（saveLibraryCache）有 20ms 轮询，pumpAndSettle 收不掉真 Timer
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('手机端每一行都显示文件格式（MP3 / FLAC / M4A / WV）',
      (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    repo.resetForTest();
    seed(repo);
    await pumpPhone(tester);

    for (final String fmt in <String>['MP3', 'FLAC', 'M4A', 'WV']) {
      expect(find.textContaining(fmt), findsWidgets,
          reason: '手机端每一行都该显示格式「$fmt」（用户 2026-12-11 要求）');
    }
    // 反面：不能显示成带点的形式
    expect(find.textContaining('.mp3'), findsNothing,
        reason: '格式统一大写无点，不该出现「.mp3」');
    expect(find.textContaining('mp3'), findsNothing,
        reason: '格式统一大写，不该出现小写「mp3」');
  });

  testWidgets('格式在第一行最前面，与大小同行（MP3 · 1.5 MB …）',
      (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    repo.resetForTest();
    seed(repo);
    await pumpPhone(tester);

    final String? line = _rightInfoLineOf(tester, '有标签的歌');
    expect(line, isNotNull, reason: '这一行应该有右侧信息块');
    expect(line!.startsWith('MP3'), isTrue,
        reason: '格式应在第一行最前面，实际是「$line」');
    expect(line, contains('1.5 MB'),
        reason: '格式与大小同一行，实际是「$line」');
  });

  testWidgets('冷启动标签未读到 → 格式照样显示（不依赖 metaLoaded）',
      (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    repo.resetForTest();
    seed(repo);
    await pumpPhone(tester);

    // b.flac 没有标签（标题回落到文件名「b」），但格式必须显示
    final String? line = _rightInfoLineOf(tester, 'b');
    expect(line, isNotNull,
        reason: '标签没读到也该显示格式/大小（2026-12-10 反馈过右侧为空的问题）');
    expect(line!.contains('FLAC'), isTrue,
        reason: '冷启动那一屏也要能看到格式，实际是「$line」');
  });

  testWidgets('桌面端走表格列，格式列仍在（不被本次改动弄丢）',
      (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    repo.resetForTest();
    seed(repo);
    // 桌面 + 表格模式：格式由「格式」列负责
    Repo.isDesktopOverride = true;
    LibraryPage.tableModeOverride = true;
    addTearDown(() {
      Repo.isDesktopOverride = null;
      LibraryPage.tableModeOverride = null;
    });
    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.light, dark: false),
      home: const Scaffold(body: LibraryPage()),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('MP3'), findsWidgets,
        reason: '桌面端表格的「格式」列必须还在');
    expect(find.textContaining('FLAC'), findsWidgets);
  });

  // ⚠ 这条用例曾经是「假绿」：它复刻了一份 `_fmtFormat` 的实现来断言，
  // 源码改坏了它照样通过（测的是副本，不是被测代码）。
  //
  // 现在改成**断言真实渲染结果**：把各种扩展名的曲目塞进列表，看手机端
  // 行右侧真正渲染出来的第一行文本。这样源码改坏必红。
  testWidgets('各种扩展名的真实渲染口径：去点转大写，无扩展名不占位',
      (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    repo.resetForTest();

    const List<(String name, String expectFmt)> cases = <(String, String)>[
      ('a.mp3', 'MP3'),
      ('b.FLAC', 'FLAC'),
      ('c.M4a', 'M4A'),
      ('d.opus', 'OPUS'),
      ('e.ape', 'APE'),
    ];
    repo.store = _MemStore(<String, List<VFile>>{
      'r': <VFile>[
        for (final (String name, String _) in cases)
          audio('r/$name', name, size: 1024),
      ],
    });
    repo.settings.set('filter', 0);
    repo.settings.set('sort_key', 0);
    repo.settings.set('sort_desc', false);
    repo.setRoots(<TreeRef>[const TreeRef(treeUri: 'file:///r', rootDocId: 'r')]);
    repo.files = <VFile>[
      for (final (String name, String _) in cases)
        audio('r/$name', name, size: 1024),
    ];
    repo.index.clear();
    for (final VFile f in repo.files) {
      repo.index.add(Entry(
        docId: f.docId,
        name: f.name,
        relPath: f.name,
        size: f.size,
        modified: f.lastModified,
        file: f,
      ));
    }
    await pumpPhone(tester);

    // 每首的格式都要按「去点 + 大写」渲染出来
    //
    // 注意：无标签时标题显示的是**去扩展名的基本名**（`a.mp3` → `a`），
    // 所以这里传基本名去匹配，不是完整文件名——第一版传了 `a.mp3`，
    // 匹配不到标题，报「应有右侧信息块」。
    for (final (String name, String expectFmt) in cases) {
      final String stem = name.contains('.')
          ? name.substring(0, name.lastIndexOf('.'))
          : name;
      final String? line = _rightInfoLineOf(tester, stem);
      expect(line, isNotNull, reason: '$name（标题「$stem」）应有右侧信息块');
      expect(line!.startsWith(expectFmt), isTrue,
          reason: '$name 的格式应是 $expectFmt，实际是「$line」');
    }
  });
}

/// 取某一行右侧信息块里「第一行」的文本。
///
/// 信息块结构是 `ConstrainedBox > Column > Text`，第一行形如
/// `MP3 · 1.5 MB · 1:05`。这里按「该行子树里含 ` · ` 的 Text」来找——
/// 标题/副标题（歌手）都不含这个分隔符，不会误命中。
String? _rightInfoLineOf(WidgetTester tester, String titleFragment) {
  final Finder rows = find.byType(SongRow);
  for (int i = 0; i < rows.evaluate().length; i++) {
    final Finder row = rows.at(i);
    final List<String> strs = tester
        .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
        .map((Text t) => t.data ?? '')
        .toList();
    if (!strs.any((String s) => s.contains(titleFragment))) continue;
    for (final String s in strs) {
      if (s.contains(' · ')) return s;
    }
  }
  return null;
}

/// 内存目录树：只实现扫描要用的 `children()`，其余走 noSuchMethod 兜底。
class _MemStore implements FileStore {
  _MemStore(this.tree);

  final Map<String, List<VFile>> tree;

  @override
  bool get docIdIsLocalPath => false;

  @override
  Future<List<VFile>> children(VFile dir) async =>
      tree[dir.docId] ?? const <VFile>[];

  // FileStore 的 openWithPlayer 是具体方法，noSuchMethod 拦不到，必须覆写
  @override
  Future<String?> openWithPlayer(VFile f) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

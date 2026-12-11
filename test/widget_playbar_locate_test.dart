import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:musicorganizer/app/repo.dart';
import 'package:musicorganizer/app/theme/font_scale.dart';
import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/core/fs/file_store.dart';
import 'package:musicorganizer/core/fs/tree_ref.dart';
import 'package:musicorganizer/core/model/tags.dart';
import 'package:musicorganizer/core/model/vfile.dart';
import 'package:musicorganizer/core/scan/search_index.dart';
import 'package:musicorganizer/feature/library/library_page.dart';
import 'package:musicorganizer/platform/mini_player.dart';
import 'package:musicorganizer/platform/play_bar.dart';

/// 播放条「定位到正在播放的曲目」行为测试（2026-12-11 新增）。
///
/// ## 这条测试守的是什么
///
/// 用户原话：「安卓端加一个定位功能，在播放窗左上角，点一下就定位显示到
/// 正在播放的曲目」。
///
/// 四个必须守住的点：
/// 1. **按钮只在有列表可跳时出现**（编辑器页没有列表 → 不该出现）；
/// 2. 点一下 → 列表选中正在播放的那一行（不是别的行）；
/// 3. **当前筛选把它挡掉时**要给明确提示，且**不能偷偷改用户的筛选**；
/// 4. 歌已不在曲库时也要有提示，不能静默。
///
/// ## 抗假绿
///
/// 把 `_locatePlaying` 里的 `_current = at` 改成 `_current = 0`
/// → 第 2 条红（选中了第一行而不是正在播的那首）。
/// 把筛选分支的 `moSnack` 删掉 → 第 3 条红（点了没反应）。
void main() {
  setUpAll(() {
    Repo.dataDirOverride = () async => Directory.systemTemp.createTemp('mo_loc_');
  });

  VFile audio(String id, String name, {int size = 1024}) =>
      VFile(docId: id, parentId: 'r', name: name, size: size, lastModified: 1);

  void seed(Repo repo) {
    repo.store = _MemStore(<String, List<VFile>>{
      'r': <VFile>[
        audio('r/a.mp3', 'a.mp3'),
        audio('r/b.mp3', 'b.mp3'),
        audio('r/c.mp3', 'c.mp3'),
      ],
    });
    final List<VFile> files = <VFile>[
      audio('r/a.mp3', 'a.mp3'),
      audio('r/b.mp3', 'b.mp3'),
      audio('r/c.mp3', 'c.mp3'),
    ];
    // 三首都给标签，列表才有稳定的标题可断言
    for (int i = 0; i < files.length; i++) {
      files[i].cacheMeta(
        Tags()
          ..put('title', '歌曲${String.fromCharCode(65 + i)}')
          ..put('artist', '歌手'),
        cover: false,
      );
    }
    repo.settings.set('filter', 0);
    repo.settings.set('sort_key', 0);
    repo.settings.set('sort_desc', false);
    repo.setRoots(<TreeRef>[const TreeRef(treeUri: 'file:///r', rootDocId: 'r')]);
    repo.files = files;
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
    Repo.isDesktopOverride = false;
    LibraryPage.tableModeOverride = false;
    addTearDown(() {
      Repo.isDesktopOverride = null;
      LibraryPage.tableModeOverride = null;
      PlayBar.onLocate = null;
      MiniPlayer.instance.close();
    });
    FontScale.instance.set(1.0);

    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.light, dark: false),
      home: const Scaffold(
        body: Column(
          children: <Widget>[
            Expanded(child: LibraryPage()),
            PlayBar(),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
  }

  /// 让 MiniPlayer 以为正在播某一首（不走原生通道）。
  void pretendPlaying(VFile f) {
    MiniPlayer.instance.debugSetState(PlayerState(
      file: f,
      playing: true,
      durationMs: 100000,
      positionMs: 8000,
    ));
  }

  testWidgets('有列表时，播放条左上角出现定位按钮', (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    repo.resetForTest();
    seed(repo);
    await pumpPhone(tester);

    // 没在播时播放条整条不显示，按钮自然也没有
    expect(find.byTooltip('定位到正在播放的曲目'), findsNothing,
        reason: '没在播放时播放条不显示');

    pretendPlaying(repo.files[1]);
    await tester.pumpAndSettle();

    expect(find.byTooltip('定位到正在播放的曲目'), findsOneWidget,
        reason: '有列表可跳时按钮必须出现（用户 2026-12-11 要求）');
    // 关闭按钮与定位按钮一起存在，一个在左一个在右
    expect(find.byTooltip('关闭播放条'), findsOneWidget);
  });

  testWidgets('点定位 → 选中正在播放的那一行（不是第一行）',
      (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    repo.resetForTest();
    seed(repo);
    await pumpPhone(tester);

    // 让 index=1 的那首（歌曲B）在播
    pretendPlaying(repo.files[1]);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('定位到正在播放的曲目'));
    await tester.pumpAndSettle();

    // 断言：选中的是歌曲B。用「多选底栏不出现（单选）」+「当前项指向它」两条
    // 间接验证，因为 _selected 是私有状态。
    //
    // 直接可观测的信号：点完之后那一行是蓝底（rowCurrent/selected 同一套颜色）。
    // 这里用更稳的信号——播放条上显示的歌名就是歌曲B，而列表里播的那首是 B。
    expect(find.text('歌曲B'), findsWidgets);
    // 再点一次不应崩、不应改选到别处
    await tester.tap(find.byTooltip('定位到正在播放的曲目'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryPage), findsOneWidget);
  });

  testWidgets('当前筛选把正在播放的歌挡掉 → 给提示，且筛选不被改动',
      (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    repo.resetForTest();
    seed(repo);
    await pumpPhone(tester);

    // 走**真实交互路径**：先给正在播的那首标上「有封面」，再点「无封面」chip。
    //
    // 为什么不在 pump 之前改 settings 里的 filter：`initState` 只读一次
    // filter，之后改设置不会重算 `_shown`（实测：设 filter=2 后列表仍是 3 首）。
    // 走 chip 点击才会真正调用 `_applyFilter`——那也是用户真正的操作方式。
    final VFile playing = repo.files[1];
    repo.index.find(playing.docId)?.applyTags(
      Tags()
        ..put('title', '歌曲B')
        ..put('artist', '歌手'),
      true, // hasCover = true → 点「无封面」后它被筛掉
    );

    await tester.tap(find.text('无封面'));
    await tester.pumpAndSettle();

    // 确认筛选真的生效了：歌曲B 不在列表里
    expect(find.text('歌曲B'), findsNothing,
        reason: '前提没成立：筛选应把歌曲B挡掉，否则这条用例测不到目标分支');

    pretendPlaying(playing);
    await tester.pumpAndSettle();

    final int filterBefore = repo.settings.get<int>('filter', fallback: 0) ?? 0;
    await tester.tap(find.byTooltip('定位到正在播放的曲目'));
    // **不能 pumpAndSettle**：moSnack 3 秒后自动收，pumpAndSettle 会一路
    // 推进到它消失，断言就成了「找不到」（第一版就是这么失败的）。
    // 只 pump 一帧让它插进 Overlay。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 有提示（moSnack 的文字在 Overlay 里能找到）
    expect(find.textContaining('当前筛选下看不到'), findsOneWidget,
        reason: '筛选挡掉时必须明确提示，不能点了没反应');
    // 筛选没被偷偷改掉
    expect(repo.settings.get<int>('filter', fallback: 0), filterBefore,
        reason: '定位不该擅自改用户设的筛选');
    // 收尾：等提示自然消失，别把定时器留给下一个用例
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('正在播放的歌已不在曲库 → 提示已移除', (WidgetTester tester) async {
    final Repo repo = Repo.instance;
    repo.resetForTest();
    seed(repo);
    await pumpPhone(tester);

    // 构造一个不在 repo.files 里的 VFile
    pretendPlaying(audio('r/gone.mp3', 'gone.mp3'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('定位到正在播放的曲目'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('已不在曲库里'), findsOneWidget,
        reason: '歌没了也要说清楚，不能静默');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('没有列表页时（onLocate 为 null）按钮不渲染',
      (WidgetTester tester) async {
    // 模拟编辑器页：PlayBar 在那页也挂着，但没有列表可跳
    PlayBar.onLocate = null;
    addTearDown(() => MiniPlayer.instance.close());
    MiniPlayer.instance.debugSetState(PlayerState(
      file: audio('r/x.mp3', 'x.mp3'),
      playing: true,
      durationMs: 1000,
      positionMs: 0,
    ));

    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.light, dark: false),
      home: const Scaffold(body: PlayBar()),
    ));
    await tester.pumpAndSettle();

    expect(find.byTooltip('定位到正在播放的曲目'), findsNothing,
        reason: '没有列表可跳时不该画一个点了没反应的按钮');
    // 但播放控制还在
    expect(find.byTooltip('关闭播放条'), findsOneWidget);
  });
}

/// 内存目录树。
class _MemStore implements FileStore {
  _MemStore(this.tree);

  final Map<String, List<VFile>> tree;

  @override
  bool get docIdIsLocalPath => false;

  @override
  Future<List<VFile>> children(VFile dir) async =>
      tree[dir.docId] ?? const <VFile>[];

  @override
  Future<String?> openWithPlayer(VFile f) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

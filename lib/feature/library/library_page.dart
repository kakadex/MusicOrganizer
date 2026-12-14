import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../app/app_focus.dart';
import '../../app/desktop/mo_table_header.dart';
import '../../app/cover_cache.dart';
import '../../app/cover_pack_store.dart';
import '../../app/cover_thumb_cache.dart';
import '../../app/repo.dart';
import '../../app/repo_changes.dart';
import '../../app/row_geometry.dart';
import '../../app/ui_kit.dart';
import '../../core/match/match_queue.dart';
import '../../core/audio/audio_convert.dart';
import '../../core/audio/audio_meta_service.dart';
import '../../core/task/match_runner.dart';
import '../../core/source/aggregator.dart';
import '../../core/match/tag_plan.dart';
import '../../core/model/tags.dart';
import '../../core/model/task_control.dart';
import '../../core/model/partial_sink.dart';
import '../../core/model/vfile.dart';
import '../../core/organize/organizer.dart';
import '../../core/cover/folder_cover.dart';
import '../../core/cover/sidecar_cover.dart';
import '../../core/fs/file_store.dart';
import '../../core/fs/tree_ref.dart';
import '../settings/settings_page.dart';
import '../../core/scan/scanner.dart';
import '../../core/log/log.dart';
import '../../core/scan/search_index.dart';
import '../../core/scan/search_query.dart';
import '../../core/task/task_center.dart';
import '../covers/covers_page.dart';
import '../editor/editor_page.dart';
import '../../platform/mini_player.dart';
import '../../platform/play_bar.dart';
import '../../platform/reveal_in_explorer.dart';
import '../../core/fs/saf_file_store.dart';
import '../lyrics_batch/lyrics_batch_page.dart';
import '../../core/tx/write_preview.dart';
import '../common/write_confirm_sheet.dart';
import '../organize/rename_flow.dart';
import '../lyrics_batch/lyrics_tool_sheet.dart';
import '../tag_batch/batch_edit.dart';
import '../tag_batch/clear_all_tags.dart';
import '../tag_batch/zh_convert.dart';
import 'detail_side_panel.dart';
import 'preview_sheet.dart';

/// 曲库页：搜索 + 筛选 + 排序 + 多选 + 批量匹配。
///
/// 列表从 [Repo.index] 取（内存索引，字段预先归一），滚到哪读到哪；
/// 封面按需从文件头取，读不到就显示音符占位，绝不阻塞滚动。
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  /// 表格模式的测试开关（null = 按平台判断）。
  ///
  /// 只给 widget 测试用：测试宿主是桌面，默认会启用表格；而既有用例
  /// 断言的是「标题 + 副标题两行」的渲染。测试里设 false 即可保持原行为，
  /// 不用为了迁就测试去改真实功能。
  @visibleForTesting
  static bool? tableModeOverride;

  /// 通知栏「上一首/下一首」的选曲回调（shell 在 wire 时注册）。
  /// 由 [LibraryPageStateGuard.setCommandHandler] 注入，参数是命令名。
  static void Function(String cmd)? onPlayerCommand;

  /// 桌面菜单动作的挂载点（2026-12-11）。
  ///
  /// ## 为什么需要它
  ///
  /// 菜单栏在壳层（`shell.dart`）里构造，而「当前项 / 选中集」这套状态只在
  /// 曲库页的 `_LibraryPageState` 里。菜单项要能作用到当前行，就必须有一条
  /// 从壳层到页面的通道。
  ///
  /// 这与既有的 [onPlayerCommand] 是同一套做法（见 [LibraryPageStateGuard]）：
  /// 页面在 `initState` 注入，`dispose` 时置空；壳层调静态方法，静态方法再
  /// 转发。**不引入全局单例、不让壳层持有 State**，两边耦合最小。
  ///
  /// ## 每个回调的语义（菜单项的 `enabledWhen` 就按这张表判断）
  ///
  /// | 回调 | 作用对象 | 没有对象时 |
  /// |---|---|---|
  /// | [onEditCurrent] | 当前项 | 菜单项置灰 |
  /// | [onPlayCurrent] | 当前项 | 置灰 |
  /// | [onRevealCurrent] | 当前项 | 置灰 |
  /// | [onCopyPathCurrent] | 当前项 | 置灰 |
  /// | [onLyricsTool] | 当前项（工具只取第一首） | 置灰 |
  /// | [onClassifyCurrent] | 当前项 | 置灰 |
  /// | [onFillAudioMeta] | 选中集；没勾选就用当前筛选结果 | 曲库为空时置灰 |
  /// | [onConvertMp3] | 同上 | 同上 |
  /// | [onBatchTag] | 同上 | 同上 |
  /// | [onBatchCover] | 同上 | 同上 |
  /// | [onBatchLyrics] | 同上 | 同上 |
  /// | [onBatchEdit] | 同上 | 同上 |
  /// | [onConvertTagsZh] | 同上 | 同上 |
  /// | [onClearAllTags] | 同上 | 同上 |
  /// | [onRenameByTag] | 同上 | 同上 |
  /// | [onDeleteSelected] | 同上 | 同上 |
  static VoidCallback? onEditCurrent;
  static VoidCallback? onPlayCurrent;
  static VoidCallback? onRevealCurrent;
  static VoidCallback? onCopyPathCurrent;
  static VoidCallback? onLyricsTool;
  static VoidCallback? onClassifyCurrent;
  static VoidCallback? onFillAudioMeta;
  static VoidCallback? onConvertMp3;
  static VoidCallback? onBatchTag;
  static VoidCallback? onBatchCover;
  static VoidCallback? onBatchLyrics;
  static VoidCallback? onBatchEdit;
  static VoidCallback? onConvertTagsZh;
  static VoidCallback? onClearAllTags;
  static VoidCallback? onRenameByTag;

  /// 文件名清理（清理规则 / 模板两种模式，与「按标签改名」是同一套流程的
  /// 两个入口，菜单里分成两项是因为用户心智里它们不是一件事）。
  static VoidCallback? onRenameFiles;
  static VoidCallback? onDeleteSelected;

  /// 全选当前筛选结果（编辑菜单「全选」用，与 Ctrl+A 同一套）。
  static VoidCallback? onSelectAll;

  /// 清除全部缓存记忆（工具 → 维护；作用域是**全库**，不是选中集）。
  static VoidCallback? onClearMatchMemory;

  /// 表格列定义（视图菜单「显示列」要列全部列，含已隐藏的）。
  ///
  /// **单一真源**：`_tableColumns` 引用它，菜单也引用它。两处各写一份迟早
  /// 错位——列名改了菜单没改，或者顺序对不上导致勾错列。
  static const List<MoTableColumn> desktopColumns = <MoTableColumn>[
    MoTableColumn(key: 1, label: '标题', flex: 24, minWidth: 130),
    MoTableColumn(key: 2, label: '歌手', flex: 14, minWidth: 72),
    MoTableColumn(key: 3, label: '专辑', flex: 15, minWidth: 80),
    MoTableColumn(
        key: 7, label: '格式', flex: 7, minWidth: 46, align: TextAlign.center),
    MoTableColumn(
        key: 10, label: '时长', flex: 7, minWidth: 52, align: TextAlign.right),
    MoTableColumn(
        key: 8, label: '码率', flex: 8, minWidth: 58, align: TextAlign.right),
    MoTableColumn(
        key: 9, label: '采样率', flex: 8, minWidth: 60, align: TextAlign.right),
    MoTableColumn(
        key: 4, label: '大小', flex: 8, minWidth: 58, align: TextAlign.right),
    MoTableColumn(
        key: 5, label: '修改时间', flex: 9, minWidth: 82, align: TextAlign.right),
  ];

  /// 当前项是否存在（菜单项的 `enabledWhen` 用）。
  static bool Function()? currentAvailable;

  /// 当前是否有可处理的曲目（批量类菜单项的 `enabledWhen` 用）。
  static bool Function()? batchAvailable;

  /// 排序 / 筛选 / 列显隐 / 详情栏的读写通道（视图菜单用）。
  ///
  /// 这些状态都是曲库页私有的，菜单栏在壳层里够不到；用一对「读 getter +
  /// 写回调」把它暴露出来。**读与写必须成对注入**，否则菜单里的勾选标记
  /// 会与实际状态对不上（打勾错项比不打勾更糟）。
  static int Function()? sortKeyOf;
  static bool Function()? sortDescOf;
  static void Function(int key)? onSortTo;
  static int Function()? filterOf;
  static void Function(int index)? onFilterTo;
  static Set<int> Function()? hiddenColsOf;
  static void Function(int key)? onToggleColumn;
  static bool Function()? detailPanelOf;
  static VoidCallback? onToggleDetailPanel;

  /// 排序键的显示名（菜单与排序菜单共用一份，顺序即 [sortLabels] 的下标）。
  ///
  /// **必须与 `_sorts` 保持一致**：菜单里的序号直接当排序键用（见 `_sortBy`），
  /// 两边一旦错位，点「歌手」会按「专辑」排。
  static const List<String> sortLabels = <String>[
    '文件名', '标题', '歌手', '专辑', '大小', '修改时间', '标签完整度', '格式',
    '码率', '采样率', '时长',
  ];

  /// 筛选的显示名，顺序即 `_filter` 的下标。
  static const List<String> filterLabels = <String>['全部', '无标签', '无封面', '无歌词'];

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

/// 给 shell 一个不依赖私有 State 的挂载点（0.2.96 通知栏选曲用）。
class LibraryPageStateGuard {
  /// 通知栏按钮 → 按当前筛选结果选上一首/下一首。
  static void handlePlayerCommand(String cmd) {
    final handler = LibraryPage.onPlayerCommand;
    if (handler != null) handler(cmd);
  }
}

class _LibraryPageState extends State<LibraryPage> {
  /// 筛选维度。**单一真源在 [LibraryPage.filterLabels]**（桌面菜单要用同一份，
  /// 两处各写一遍迟早错位）。
  List<String> get _filters => LibraryPage.filterLabels;

  /// 排序维度。**单一真源在 [LibraryPage.sortLabels]**（同上）。
  List<String> get _sorts => LibraryPage.sortLabels;

  final TextEditingController _search = TextEditingController();
  List<Entry> _shown = <Entry>[];
  int _filter = 0;
  int _sort = 0;
  bool _desc = false;
  bool _selectMode = false;

  /// 排序按钮的位置（排序菜单贴在它下方展开）。
  final GlobalKey _sortKey = GlobalKey();

  /// 长按后是否处于「拖动连选」状态。
  bool _dragSelecting = false;

  /// 列表是否正在滚动：滚动中不读封面，停下再补。
  /// 快速下滑时每帧都会新建一屏新行，若同时去 SAF 读封面，主 isolate
  /// 会被 I/O 回调和图片解码挤满，表现就是一顿一顿；向上回看命中缓存所以不卡。
  bool _scrolling = false;

  /// 是否正在后台补封面缩略图（0.2.91）。同时只跑一轮。
  bool _fillingCovers = false;

  /// 列表滚动控制器：拖选时用「全局 Y → 列表内容 Y」换算行号。
  final ScrollController _scrollController = ScrollController();

  /// 列表自身的 key：拖选时用它的 RenderBox 做全局→局部坐标换算。
  final GlobalKey _listKey = GlobalKey();

  /// Shift+点击范围选的锚点行号（桌面端）：最后一次 Ctrl/普通点击的行。
  /// -1 表示还没点过，Shift 点击退化为普通单选。
  int _lastTapIndex = -1;

  /// 列表行高（dp）。与 [_row] 外层的固定高度、ListView 的 itemExtent 保持一致。
  ///
  /// 0.3.9 第二期起按平台分档：手机 60（拇指点得到），桌面 44（鼠标精确、
  /// 一屏多显示约 40%）。**再乘上用户设的字体倍率**——文字放大了行高不放，
  /// 大字会被固定行高裁掉（用户在 Windows 上反馈过字太小）。
  double get _rowExtent {
    final double scale =
        MediaQuery.maybeOf(context)?.textScaler.scale(100) ?? 100;
    return MoKit.rowExtentFor(
        desktop: Repo.isDesktop, textScale: scale / 100);
  }

  /// 桌面端紧凑密度开关（行内边距 / 封面 / 字号一起缩）。
  bool get _compact => Repo.isDesktop;

  final Set<String> _selected = <String>{};
  bool _busy = false;

  /// 顶部副标题的状态文案（「正在扫描…」「读取标签 320/900」…）。
  ///
  /// 用 [ValueNotifier] 而不是普通字段 + setState：读标签进度是**每首回调一次**
  /// （`repo.loadMeta` 的 onProgress），900 首就是 900 次 setState，每次都把
  /// 整个页面（头部 / 搜索框 / 筛选条 / ListView.builder 的 builder 闭包）
  /// 重建一遍。视觉上只有一行文字在变，代价却是整页。
  ///
  /// 改成 notifier 之后，只有订阅它的那个副标题 widget 会重建。
  final ValueNotifier<String> _status = ValueNotifier<String>('');
  String _query = '';
  /// 当前检索词（命中高亮用）。
  List<String> _terms = <String>[];

  /// 搜索框防抖计时器。
  ///
  /// 每敲一个键就重建整个列表太贵：5000 首的库一次全表过滤 + 排序要几十毫秒，
  /// 而且是同步跑在 UI 线程上，输入法联想没上屏时界面已经在忙。这里把连续
  /// 输入合并成一次，停顿 [_searchDebounceMs] 后才真正过滤。
  Timer? _searchDebounce;
  static const int _searchDebounceMs = 150;

  /// 曲库 / 标签两域的变化源（`loadMeta` 读回新标签后要靠它重建列表）。
  late final Listenable _repoChanges;

  /// 0.2.63：授权恢复前的一次性 root 等待监听（见 [_autoScan]）。
  Listenable? _rootWait;

  @override
  void initState() {
    super.initState();
    _filter = Repo.instance.settings.get<int>('filter', fallback: 0) ?? 0;
    _sort = Repo.instance.settings.get<int>('sort_key', fallback: 0) ?? 0;
    _desc = Repo.instance.settings.get<bool>('sort_desc', fallback: false) ?? false;
    // 列宽 / 列显隐（0.3.19）：从设置读回，没有就用 flex 默认。
    for (final MoTableColumn c in _tableColumns) {
      final double? w = Repo.instance.settings.get<double>('col_w:${c.key}');
      if (w != null && w > 0) _colWidths[c.key] = w;
    }
    final String hidden =
        Repo.instance.settings.get<String>('col_hidden', fallback: '') ?? '';
    for (final String s in hidden.split(',')) {
      final int? k = int.tryParse(s.trim());
      if (k != null) _hiddenCols.add(k);
    }
    // 至少留一列：设置文件被改坏（全隐藏）时自动回退，否则表头空白、没法恢复
    if (_hiddenCols.length >= _tableColumns.length) _hiddenCols.clear();
    // 详情栏三态（与 `theme_mode` 同一套做法）：`auto` / `show` / `hide`。
    //
    // **为什么必须是三态、不能是布尔**：
    // - `auto`（默认）→ 按窗口宽度判断，窗口够宽就显示；
    // - `show` → 用户明确要它，窗口再窄也显示；
    // - `hide` → 用户明确关掉，窗口再宽也不显示。
    //
    // 用布尔会丢掉「auto」这一态：宽窗口下用户点一下想关掉，存进去的
    // `false` 与「从没设过」无法区分，于是关不掉——正是本轮审查发现的坑。
    _detailPanelMode =
        Repo.instance.settings.get<String>('detail_panel', fallback: 'auto') ??
            'auto';
    // 曲目增删 / 标签读回后要重建列表：`loadMeta` 只是把新值写进 Entry 和
    // VFile，页面不重建就还是旧标题——删完标签得手动下拉一次才更新，就是这个。
    _repoChanges = Repo.instance.changes
        .of(<RepoDomain>[RepoDomain.library, RepoDomain.meta]);
    _repoChanges.addListener(_onRepoChanged);
    // 通知栏「上一首/下一首」：按当前筛选结果选曲（0.2.96）
    LibraryPage.onPlayerCommand = _handlePlayerCommand;
    // 桌面菜单：把「当前项 / 选中集」这条通道接到菜单栏（2026-12-11）
    _wireDesktopMenu();
    // 播放条左上角「定位到正在播放的曲目」（2026-12-11）。
    //
    // 与 `LibraryPage.onPlayerCommand` 同一套静态挂载：播放条在 shell 里，
    // 列表状态在本页，走静态回调耦合最小。离开本页时置空，播放条那边
    // 据此不渲染这个按钮（编辑器页就没有列表可跳）。
    PlayBar.onLocate = _locatePlaying;
    // 播完自动连播（0.3.5）：播完接当前筛选列表的下一首，到尾就停
    MiniPlayer.onNextTrack = _autoNextTrack;
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoScan());
  }

  /// 播完自动连播（0.3.5）：在当前筛选列表里找下一首；返回 false=没有下一首。
  Future<bool> _autoNextTrack() async {
    if (!mounted || _shown.isEmpty) return false;
    final PlayerState? st = MiniPlayer.instance.state;
    final String? cur = st?.file.docId;
    int idx = 0;
    if (cur != null) {
      final int at = _shown.indexWhere((Entry e) => e.file?.docId == cur);
      if (at >= 0) idx = at;
    }
    idx += 1;
    if (idx >= _shown.length) {
      Log.info('[Player] 自动连播：已到列表末尾 idx=$idx，停止');
      return false;
    }
    final VFile? next = _shown[idx].file;
    final store = Repo.instance.store;
    if (next == null || store == null) {
      Log.info('[Player] 自动连播：目标为空或 store 缺失 idx=$idx，停止');
      return false;
    }
    Log.info('[Player] 自动连播：切到 idx=$idx docId=${next.docId.hashCode}');
    MiniPlayer.instance.lastCover = CoverCache.instance.peek(next);
    unawaited(MiniPlayer.instance.play(
      next,
      saf: store is SafFileStore ? store : null,
      openExternal: store.openWithPlayer,
    ));
    if (mounted) setState(() {});
    return true;
  }

  /// 通知栏媒体卡的上/下一首：在当前筛选列表里移动一格。
  void _handlePlayerCommand(String cmd) {
    if (cmd != 'next' && cmd != 'prev') return;
    // 探针（0.3.5）：每次命令到达都记一条（命令名 + 列表长度 + 当前歌位置），
    // 用于对账「点了但没反应」时命令到底断在哪一层。无隐私内容。
    final PlayerState? st0 = MiniPlayer.instance.state;
    Log.info('[PlayerCmd] 到达 cmd=$cmd 列表=${_shown.length} '
        '当前=${st0?.file.docId.hashCode} mounted=$mounted');
    if (!mounted || _shown.isEmpty) return;
    final PlayerState? st = MiniPlayer.instance.state;
    final VFile? curFile = st?.file;
    final String? cur = curFile?.docId;
    int idx = 0;
    if (cur != null) {
      final int at = _shown.indexWhere((Entry e) => e.file?.docId == cur);
      if (at >= 0) idx = at;
    }
    idx = cmd == 'next' ? idx + 1 : idx - 1;
    if (idx < 0 || idx >= _shown.length) {
      // 到头/到尾就停（0.3.5 起记日志：区分「没反应=越界」与「命令丢了」）
      Log.info('[PlayerCmd] cmd=$cmd 越界 idx=$idx 列表=${_shown.length}，忽略');
      return;
    }
    final VFile? next = _shown[idx].file;
    final store = Repo.instance.store;
    if (next == null || store == null) {
      Log.info('[PlayerCmd] cmd=$cmd 目标为空或 store 缺失，忽略');
      return;
    }
    Log.info('[PlayerCmd] cmd=$cmd 执行切歌 idx=$idx');
    MiniPlayer.instance.lastCover = CoverCache.instance.peek(next);
    unawaited(MiniPlayer.instance.play(
      next,
      saf: store is SafFileStore ? store : null,
      openExternal: store.openWithPlayer,
    ));
    if (mounted) setState(() {});
  }

  /// 曲库 / 标签数据变化：重新过滤一遍（`_applyFilter` 内部 setState）。
  void _onRepoChanged() {
    if (!mounted) return;
    _applyFilter();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _rootWait?.removeListener(_onRootReady);
    _rootWait = null;
    _repoChanges.removeListener(_onRepoChanged);
    _status.dispose();
    _scrollController.dispose();
    _search.dispose();
    LibraryPage.onPlayerCommand = null;
    PlayBar.onLocate = null;
    _unwireDesktopMenu();
    MiniPlayer.onNextTrack = null;
    super.dispose();
  }

  // ---- 桌面菜单挂载（2026-12-11） ----
  //
  // 每个回调都只是「取当前状态 → 调既有私有方法」，**不复制任何业务逻辑**。
  // 菜单点「批量补标签」与右键点「批量补标签」走的是同一个 `_matchFiles`，
  // 这样以后改一处不会出现两个入口行为不一致。

  /// 批量类动作的作用对象：**有勾选就只处理勾中的，没勾选就处理当前筛选结果**
  /// （与 `_matchSelected` 的口径完全一致，见 `library_page.dart` 里那段注释）。
  List<VFile> _menuBatchFiles() {
    final List<VFile> out = <VFile>[];
    if (_selected.isEmpty) {
      for (final Entry e in _shown) {
        final VFile? f = e.file;
        if (f != null) out.add(f);
      }
      return out;
    }
    for (final Entry row in _shown) {
      final VFile? vf = row.file;
      if (vf != null && _selected.contains(row.docId)) out.add(vf);
    }
    return out;
  }

  void _wireDesktopMenu() {
    LibraryPage.currentAvailable = () => _currentEntry?.file != null;
    LibraryPage.batchAvailable = () => _menuBatchFiles().isNotEmpty;

    LibraryPage.onEditCurrent = () => unawaited(_openCurrent());
    LibraryPage.onPlayCurrent = () => unawaited(_playCurrent());
    LibraryPage.onRevealCurrent = () {
      final Entry? e = _currentEntry;
      if (e != null) unawaited(_revealEntry(e));
    };
    LibraryPage.onCopyPathCurrent = () {
      final Entry? e = _currentEntry;
      if (e != null) unawaited(_copyPath(e));
    };
    LibraryPage.onLyricsTool = () {
      final List<VFile> files = _menuBatchFiles();
      if (files.isNotEmpty) runLyricsTool(context, files);
    };
    LibraryPage.onClassifyCurrent = () {
      final VFile? f = _currentEntry?.file;
      if (f != null) unawaited(_classifyToArtist(f));
    };
    LibraryPage.onFillAudioMeta = () => unawaited(_fillAudioMeta(_menuBatchFiles()));
    LibraryPage.onConvertMp3 = () => unawaited(_convertToMp3(_menuBatchFiles()));
    LibraryPage.onBatchTag = () => unawaited(_matchFiles(_menuBatchFiles()));
    LibraryPage.onBatchCover = () {
      final List<VFile> files = _menuBatchFiles();
      if (files.isNotEmpty) _push(CoversPage(files: files));
    };
    LibraryPage.onBatchLyrics = () {
      final List<VFile> files = _menuBatchFiles();
      if (files.isNotEmpty) _push(LyricsBatchPage(files: files));
    };
    LibraryPage.onBatchEdit = () => runBatchEdit(context, _menuBatchFiles());
    LibraryPage.onConvertTagsZh =
        () => runConvertTagsToSimplified(context, _menuBatchFiles());
    LibraryPage.onClearAllTags = () => runClearAllTags(context, _menuBatchFiles());
    LibraryPage.onRenameByTag = () => runRenameFlow(context, _menuBatchFiles());
    LibraryPage.onRenameFiles = () => runRenameFlow(context, _menuBatchFiles());
    LibraryPage.onDeleteSelected =
        () => unawaited(_deleteSelected(_menuBatchFiles()));
    LibraryPage.onSelectAll = _selectAll;
    LibraryPage.onClearMatchMemory = () => unawaited(_clearMatchMemory());

    // 视图菜单的读写通道
    LibraryPage.sortKeyOf = () => _sort;
    LibraryPage.sortDescOf = () => _desc;
    LibraryPage.onSortTo = _sortByKey;
    LibraryPage.filterOf = () => _filter;
    LibraryPage.onFilterTo = _setFilterIndex;
    LibraryPage.hiddenColsOf = () => Set<int>.of(_hiddenCols);
    LibraryPage.onToggleColumn = _toggleColumnFromMenu;
    LibraryPage.detailPanelOf = () => _showDetailPanel;
    LibraryPage.onToggleDetailPanel = _toggleDetailPanel;
  }

  /// 菜单里点排序：与排序菜单、点列头走同一套状态与落盘（`sort_key`/`sort_desc`）。
  void _sortByKey(int key) {
    setState(() {
      if (_sort == key) {
        _desc = !_desc;
      } else {
        _sort = key;
        _desc = false;
      }
    });
    Repo.instance.setSetting('sort_key', _sort);
    Repo.instance.setSetting('sort_desc', _desc);
    _applyFilter();
  }

  /// 菜单里点筛选：与 chip 行走同一套状态与落盘（`filter`）。
  void _setFilterIndex(int index) {
    if (index < 0 || index >= LibraryPage.filterLabels.length) return;
    setState(() => _filter = index);
    Repo.instance.setSetting('filter', _filter);
    _applyFilter();
  }

  /// 菜单里点「显示列」：与右键表头勾选走同一套（含「至少保留一列」约束）。
  void _toggleColumnFromMenu(int key) {
    if (_hiddenCols.contains(key)) {
      setState(() => _hiddenCols.remove(key));
    } else {
      // 至少留一列：全隐藏后表头空白、用户没法再勾回来
      if (_hiddenCols.length + 1 >= _tableColumns.length) return;
      setState(() => _hiddenCols.add(key));
    }
    _persistColHidden();
  }

  void _persistColHidden() {
    Repo.instance.setSetting('col_hidden', _hiddenCols.join(','));
  }

  /// 详情栏的三态（视图菜单用）：`auto` / `show` / `hide`，落盘键 `detail_panel`。
  ///
  /// **要持久化**：与排序 / 筛选 / 列显隐保持一致。否则「列显隐能记住、
  /// 详情栏记不住」这种不一致会让人困惑。
  ///
  /// **必须是三态**：布尔会把「用户主动关了」和「从没管过」混成一种，
  /// 而宽窗口下这两者的期望行为完全不同（见 [initState] 里的说明）。
  String _detailPanelMode = 'auto';

  /// 只按窗口宽度判断是否该显示详情栏（不含用户覆盖）。
  bool get autoDetailPanel {
    if (!Repo.isDesktop) return false;
    if (!_tableMode) return false;
    final double w = MediaQuery.maybeOf(context)?.size.width ?? 0;
    return w >= DetailSidePanel.kDetailPanelWidth + 620;
  }

  /// 菜单里点「详情栏」：在当前实际状态上取反，并落盘成明确的三态值。
  ///
  /// **当前值取 [_showDetailPanel] 而不是 [autoDetailPanel]**：用户看到的
  /// 就是当前实际状态，点一下就该翻转它，而不是跟自动判断的结果打架。
  void _toggleDetailPanel() {
    final bool next = !_showDetailPanel;
    final String mode = next ? 'show' : 'hide';
    setState(() => _detailPanelMode = mode);
    Repo.instance.setSetting('detail_panel', mode);
  }

  void _unwireDesktopMenu() {
    LibraryPage.currentAvailable = null;
    LibraryPage.batchAvailable = null;
    LibraryPage.onEditCurrent = null;
    LibraryPage.onPlayCurrent = null;
    LibraryPage.onRevealCurrent = null;
    LibraryPage.onCopyPathCurrent = null;
    LibraryPage.onLyricsTool = null;
    LibraryPage.onClassifyCurrent = null;
    LibraryPage.onFillAudioMeta = null;
    LibraryPage.onConvertMp3 = null;
    LibraryPage.onBatchTag = null;
    LibraryPage.onBatchCover = null;
    LibraryPage.onBatchLyrics = null;
    LibraryPage.onBatchEdit = null;
    LibraryPage.onConvertTagsZh = null;
    LibraryPage.onClearAllTags = null;
    LibraryPage.onRenameByTag = null;
    LibraryPage.onRenameFiles = null;
    LibraryPage.onDeleteSelected = null;
    LibraryPage.onSelectAll = null;
    LibraryPage.onClearMatchMemory = null;
    LibraryPage.sortKeyOf = null;
    LibraryPage.sortDescOf = null;
    LibraryPage.onSortTo = null;
    LibraryPage.filterOf = null;
    LibraryPage.onFilterTo = null;
    LibraryPage.hiddenColsOf = null;
    LibraryPage.onToggleColumn = null;
    LibraryPage.detailPanelOf = null;
    LibraryPage.onToggleDetailPanel = null;
  }

  Future<void> _autoScan() async {
    final repo = Repo.instance;
    if (!repo.hasRoot) {
      // 0.2.63：首屏可能比授权恢复先出来（见 shell._boot），这时候没 root
      // 不能直接放弃——否则以后没人补扫，用户会停在空状态。挂一个一次性的
      // root 域监听，授权一恢复就自动扫一次。
      final Listenable wait = Repo.instance.changes
          .of(<RepoDomain>[RepoDomain.root]);
      _rootWait = wait;
      wait.addListener(_onRootReady);
      setState(() {});
      return;
    }
    if (repo.files.isNotEmpty) {
      // 列表已经用上次的缓存撑起来了：后台再增量扫一遍补差，不挡着界面。
      _applyFilter();
      unawaited(_scan(silent: true));
      return;
    }
    await _scan();
  }

  /// 授权恢复后第一次 root 通知：移除监听并开始扫描。
  void _onRootReady() {
    if (!mounted) return;
    final Listenable? wait = _rootWait;
    if (wait != null) {
      wait.removeListener(_onRootReady);
      _rootWait = null;
    }
    unawaited(_autoScan());
  }

  /// [silent] = 后台补扫：不动「正在扫描」状态、不弹提示，扫完静默刷新列表。
  Future<void> _scan({bool silent = false}) async {
    final repo = Repo.instance;
    setState(() {
      _busy = true;
      if (!silent) _status.value = '正在扫描…';
    });
    final ScanOutcome out = await repo.rescan();
    if (!mounted) return;
    if (!out.ok) {
      setState(() {
        _busy = false;
        _status.value = out.error;
      });
      return;
    }
    if (!silent) _status.value = '读取标签…';
    // 进度只更新 notifier，不 setState：每首一次 setState 会把整页重建 900 次。
    await repo.loadMeta(onProgress: (int done, int total) {
      if (!mounted || silent) return;
      _status.value = '读取标签 $done/$total';
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status.value = '';
    });
    _applyFilter();
    // 扫完之后把磁盘上已有的封面缩略图批量灌进内存（0.2.89）：之后滚动全程
    // 命中内存，不再「翻到哪加载到哪」。只读小图、不读音频文件头，后台跑。
    unawaited(_preloadCovers());
    // 扫完不弹任何提示：列表与顶部副标题就在眼前，数字变了自然看得到，
    // 每次都弹一条「多少首 / 待整理多少」只会挡视线。
  }

  /// 后台把整库封面准备好（0.2.93 重做）。
  ///
  /// 旧版两个毛病，这次都改掉：
  /// 1. 补图被 `shouldStop: () => _scrolling` **自己打断**——用户手指一碰屏幕
  ///    就停，而 `_fillingCovers` 又挡住重入，结果基本补不完；
  /// 2. 缩略图「一歌一文件」，安卓上每张一次跨进程调用，物理上就来不及。
  ///
  /// 现在：结果写进**单个打包文件**（一次读入内存），补图**不因滚动中断**，
  /// 只逐首让出事件循环保证滑动跟手；补完统一落盘一次。
  ///
  /// 0.2.96：**连续空转保护**——如果上一轮一首都没补成，就不许被
  /// `ScrollEnd` 反复触发重跑（旧版日志里能看到 1 秒刷一次、跑了十几次）。
  int _emptyRuns = 0;
  bool _emptyPauseLogged = false;
  bool _matchProbeLogged = false;
  static const int maxEmptyRuns = 2;

  Future<void> _preloadCovers() async {
    if (_fillingCovers) return;
    _fillingCovers = true;
    try {
      // 一次把打包文件读进内存（约 30MB，一次顺序读）
      await CoverPackStore.instance.ensureLoaded();
      final List<VFile> files = Repo.instance.files;
      if (!mounted || files.isEmpty) return;
      setState(() {}); // 已加载的立即可见

      final FileStore? store = Repo.instance.store;
      if (store == null) return;
      // 2026-12-10 修「换过曲库后封面包命中率 0%、每次启动重读全部封面」：
      //
      // 封面包只增不减（见 `CoverPackStore.pruneToRoots` 的说明）。实测本机
      // 包里 597 条全是旧曲库 `<旧曲库根>/...` 下的，而当前曲库是 87 首
      // 另一个根下的 —— 命中 0/87，于是每首封面每个启动周期都要重读
      // 512KB 头，25.9MB 的包也白读进内存。
      //
      // 这里在补图前先按**当前登记的曲库根目录**剪一次。
      // 刻意用根目录前缀而不是「本次扫到的文件」：多目录时某个根暂时读不到
      // （移动硬盘没插、SAF 抖动）不能把它的封面缓存删光。
      final List<TreeRef> roots = Repo.instance.roots;
      if (roots.isNotEmpty) {
        CoverPackStore.instance.pruneToRoots(
          <String>[for (final TreeRef r in roots) r.rootDocId],
        );
      }
      // 只补「打包里没有的」；有的话直接跳过（增量）
      //
      // 2026-12-14：再加一层——**已确认没有封面的也跳过**。
      //
      // 实测（122 首全无封面的曲库）：旧逻辑每次启动都重读全部 122 首的
      // 512KB 头，稳定 370~430ms（23 次启动样本），而每次结论都是「没有封面」。
      // 这个事实以前无法跨启动保存，所以每次白付这 380ms。
      //
      // 现在 `putNoCover` 会把它记进 cover_pack.bin，下次启动直接跳过。
      // 文件一变（size/mtime 变）键就变，记录自动失效并重读 —— 用户给歌加封面后
      // 下次启动仍然能显示出来。
      final List<VFile> missing = <VFile>[];
      int knownNoCover = 0;
      for (final VFile f in files) {
        if (CoverPackStore.instance.peekOf(f) != null) continue; // 已有封面
        if (CoverPackStore.instance.isKnownNoCover(f)) {
          knownNoCover++; // 上次确认过没封面，跳过
          continue;
        }
        missing.add(f);
      }
      // 0.2.99 决定性探针：打包里的 869 条，到底能不能对上当前列表的 docId？
      // 「大片没图」说明对不上——那就得看是 docId 变了还是 key 变了。
      if (!_matchProbeLogged && files.isNotEmpty) {
        _matchProbeLogged = true;
        final int hit = files.length - missing.length;
        final double pct = files.isEmpty ? 0 : hit * 100 / files.length;
        Log.info('[CoverMatch] 列表 ${files.length} 首，打包命中 $hit 首'
            '（${pct.toStringAsFixed(1)}%），缺 ${missing.length} 首；'
            '包内 ${CoverPackStore.instance.entryCount} 条');
        // 抽一条「缺的」和一条「命中的」，把两边 key 都打出来对比
        if (missing.isNotEmpty) {
          final VFile m = missing.first;
          Log.info('[CoverMatch] 缺例 docId=${m.docId} key=${CoverPackStore.instance.debugKeyOf(m)}');
        }
        for (final VFile ok in files.take(200)) {
          if (CoverPackStore.instance.peekOf(ok) != null) {
            Log.info('[CoverMatch] 命中例 docId=${ok.docId} key=${CoverPackStore.instance.debugKeyOf(ok)}');
            break;
          }
        }
      }
      if (missing.isEmpty) {
        _emptyRuns = 0;
        return;
      }
      // 连续两轮一首都没补成：别再被 ScrollEnd 反复触发（0.2.96）
      if (_emptyRuns >= maxEmptyRuns) {
        // 只在「刚进入暂停」时记一条，不要每次 ScrollEnd 都刷（0.2.97）
        if (!_emptyPauseLogged) {
          _emptyPauseLogged = true;
          Log.warn('[CoverPack] 连续 $_emptyRuns 轮零产出，暂停自动补图'
              '（还缺 ${missing.length} 首）；读封面失败原因：'
              '${Scanner.coverDiagSummary()}');
        }
        return;
      }
      _emptyPauseLogged = false;
      Scanner.resetCoverDiag();
      // 0.2.97 探针：这批「缺封面」的歌到底是什么情况（只记前几条样本）
      if (missing.isNotEmpty) {
        final List<String> sample = <String>[
          for (final VFile f in missing.take(3))
            '${f.name}(size=${f.size},ext=${f.ext()})',
        ];
        Log.info('[CoverPack] 缺封面样本 ${missing.length} 首：${sample.join(' | ')}');
      }

      int made = 0;
      int readNull = 0;
      int encodeNull = 0;
      int threw = 0;
      for (final VFile f in missing) {
        if (!mounted) break;
        // 本文件处理前的异常计数：用来判断「没封面」这个结论是否可信
        // （期间抛过异常 = 这次读失败，不能当成「它没有封面」）
        final int threwBeforeThisFile = threw;
        try {
          // 0.2.98：走**完整兜底链**——内嵌封面 → 同名图片 → 目录 cover.jpg。
          // 旧版这里只调 `Scanner.readCover`（只读内嵌），真机日志里 37 首
          // 永远 `no-cover-after-full`，而它们其实有旁挂图，慢滑时能看到。
          Uint8List? art = await Scanner.readCover(store, f);
          if (art == null || art.isEmpty) {
            try {
              art = await SidecarCover.find(store, f);
            } catch (_) {
              art = null;
              // 读失败要计数：否则会被误判成「确认没有封面」而永久跳过
              threw++;
            }
          }
          if (art == null || art.isEmpty) {
            final String? parentId = f.parentId;
            if (parentId != null && parentId.isNotEmpty) {
              try {
                art = await FolderCover.find(
                    store, VFile(docId: parentId, name: parentId, dir: true));
              } catch (_) {
                art = null;
                threw++;
              }
            }
          }
          if (art == null || art.isEmpty) {
            readNull++;
            // 2026-12-14：把「确认没有封面」记下来，下次启动直接跳过。
            //
            // ## 什么情况才记（重要，避免误判）
            //
            // 只在**三条兜底链都正常跑完、结论是「没有」**时记。
            // 若期间有异常（U 盘拔了、SAF 权限抖动、IO 抖动），`threw` 会 +1，
            // 此时**不能记** —— 那是「这次读失败」，不是「它没有封面」。
            // 记错了后果是：用户插回硬盘后，这些歌的封面**永远不再尝试读取**，
            // 因为记录里的键（size+mtime）没变，`isKnownNoCover` 会一直返回 true。
            //
            // 判据用 `threw` 的增量：本轮没抛异常才认为结论可信。
            final bool conclusionReliable = threw == threwBeforeThisFile;
            if (conclusionReliable) {
              CoverPackStore.instance.putNoCover(f);
            }
          } else {
            final Uint8List? small =
                await CoverThumbCache.instance.encodeSmall(art);
            if (small != null) {
              CoverPackStore.instance.put(f, small);
              _putMemory(f, small);
              made++;
            } else {
              encodeNull++;
            }
          }
        } catch (_) {
          threw++;
        }
        // 让出一帧：保证补图期间滑动依然跟手（但**不中断**补图）
        await Future<void>.delayed(Duration.zero);
        // 每 50 首落盘一次（0.2.94）：用户补到一半杀进程也不会全丢，
        // 下次启动能接着用已存的部分，而不是重新慢滑一遍。
        if (made > 0 && made % 50 == 0) {
          await CoverPackStore.instance.flush();
          if (mounted) setState(() {});
        }
      }
      // 补完落盘一次（原子写）
      await CoverPackStore.instance.flush();
      // 0.2.95 探针：补图结果写进日志，真机排查靠它判断「到底存下来没有」
      Log.info('[CoverPack] 补图完成 made=$made 共${missing.length}首缺'
          '（另有 $knownNoCover 首已确认无封面，本次跳过未读），'
          '读空=$readNull 缩图失败=$encodeNull 异常=$threw；'
          '${CoverPackStore.instance.diagSummary()}；'
          '读封面失败原因：${Scanner.coverDiagSummary()}；'
          '文件 ${await CoverPackStore.instance.packFileSize()} 字节');
      if (mounted && made > 0) setState(() {});
      _emptyRuns = made > 0 ? 0 : _emptyRuns + 1;
    } finally {
      _fillingCovers = false;
    }
  }

  /// 塞进统一内存缓存（列表行重建时同步可取）。
  void _putMemory(VFile f, Uint8List bytes) {
    CoverCache.instance.put(f, bytes);
  }

  /// 预热「当前可见 + 前后各一屏」的封面解码（0.2.101）。
  ///
  /// 只解内存里**已经拿到字节**的；没有字节的不去读盘（交给常规加载）。
  void _precacheVisible() {
    if (!mounted || _shown.isEmpty) return;
    final int first = _firstVisibleIndex();
    final int perScreen = (_rowExtent <= 0)
        ? 20
        : (MediaQuery.maybeOf(context)?.size.height ?? 800) ~/ _rowExtent;    final int from = (first - perScreen).clamp(0, _shown.length);
    final int to = (first + perScreen * 2).clamp(0, _shown.length);
    final List<Uint8List> picks = <Uint8List>[];
    for (int i = from; i < to; i++) {
      final VFile? f = _shown[i].file;
      if (f == null) continue;
      // 同步查内存/打包存储（都是纯内存，不会阻塞）
      final Uint8List? b = CoverCache.instance.peek(f);
      if (b != null) picks.add(b);
      if (picks.length >= 40) break;
    }
    if (picks.isEmpty) return;
    unawaited(CoverBox.precacheAll(context, picks));
  }

  /// 滚动过程中节流预热（0.2.101）：每滑过一定距离补一次，避免逐帧都算。
  int _lastPrecacheAt = 0;
  void _maybePrecacheOnScroll() {
    if (!mounted) return;
    final double off = _scrollController.hasClients ? _scrollController.offset : 0;
    if ((off - _lastPrecacheAt).abs() < _rowExtent * 8) return;
    _lastPrecacheAt = off.round();
    _precacheVisible();
  }

  /// 当前第一个可见行的序号（用滚动偏移 ÷ 行高估算，够预热用）。
  int _firstVisibleIndex() {
    if (!_scrollController.hasClients || _rowExtent <= 0) return 0;
    return (_scrollController.offset ~/ _rowExtent).clamp(0, _shown.length);
  }

  Future<void> _pickRoot() async {
    final repo = Repo.instance;
    final bool ok = await repo.pickRoot();
    if (!mounted) return;
    if (!ok) {
      if (repo.pickError != null) moSnack(context, repo.pickError!);
      return;
    }
    repo.files = <VFile>[];
    await _scan();
  }

  /// 搜索框输入变化：防抖后再过滤。
  ///
  /// [immediate] 用于「清空」「回车」这类明确动作——必须立刻生效，否则用户
  /// 打完字马上回车会拿到上一轮查询的结果（防抖期间列表还是旧的）。
  void _onQueryChanged(String v, {bool immediate = false}) {
    _query = v;
    _searchDebounce?.cancel();
    if (immediate) {
      _applyFilter();
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: _searchDebounceMs), () {
      if (mounted) _applyFilter();
    });
  }

  void _applyFilter() {
    final repo = Repo.instance;
    final SearchQuery q = SearchQuery.parse(_query);
    _terms = q.raw;
    final List<Entry> all = repo.index.search(q);
    final List<Entry> out = <Entry>[];
    for (final Entry e in all) {
      switch (_filter) {
        case 1:
          if (e.tagComplete()) continue;
        case 2:
          if (e.hasCover) continue;
        case 3:
          if (e.hasLyrics) continue;
        default:
          break;
      }
      out.add(e);
    }
    out.sort((Entry a, Entry b) {
      int r;
      switch (_sort) {
        case 1:
          r = a.displayTitle().toLowerCase().compareTo(b.displayTitle().toLowerCase());
        case 2:
          r = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
        case 3:
          r = a.album.toLowerCase().compareTo(b.album.toLowerCase());
        case 4:
          r = a.size.compareTo(b.size);
        case 5:
          r = a.modified.compareTo(b.modified);
        case 6:
          // 标签不完整的排前面（先补齐再收工）
          r = (a.tagComplete() ? 1 : 0) - (b.tagComplete() ? 1 : 0);
        case 7:
          // 按扩展名排序（表格「格式」列用）
          r = a.ext().toLowerCase().compareTo(b.ext().toLowerCase());
        case 8:
          // 按码率排序：没读到参数的（0）排最后，避免空值顶到前面
          r = _sortByValue(a.bitrateKbps, b.bitrateKbps);
        case 9:
          r = _sortByValue(a.sampleRate, b.sampleRate);
        case 10:
          // 按时长排序：口径与码率 / 采样率一致，没读到的（0）无论升降序都排最后
          r = _sortByValue(a.durationMs, b.durationMs);
        default:
          r = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      // 2026-12-10 修 H-8：**空值必须钉在末尾，不能被降序取反翻到最前**。
      //
      // 旧写法是「先排序 → 再 `if (_desc) r = -r;`」，而 `_sortByValue` 对
      // 空值返回 +1（意为「排后」）。降序时 +1 被翻成 −1 → 空值顶到**最前**，
      // 与 `_sortByValue` 注释宣称的「无论升降序都排最后」正好相反。
      //
      // 实测场景：曲库刚扫完时大部分歌的码率/采样率/时长都是 0，
      // 用户点「码率」列头切降序 → 第一屏全是「—」。
      //
      // 正确顺序：**先取反，再把空值钉到尾部**。这样升序降序都由最后这一步
      // 统一保证「空值在后」，取反只作用于「有效值之间」的相对顺序。
      final bool aEmpty = _isEmptySortValue(_sort, a);
      final bool bEmpty = _isEmptySortValue(_sort, b);
      if (aEmpty || bEmpty) {
        // 两个都空：按 docId 兜底保证顺序稳定
        if (aEmpty && bEmpty) return a.docId.compareTo(b.docId);
        // 一个空一个非空：空的那个永远排后（与升/降序无关）
        return aEmpty ? 1 : -1;
      }
      if (_desc) r = -r;
      // 同分时按 docId 兜底，避免每次刷新顺序乱跳
      return r != 0 ? r : a.docId.compareTo(b.docId);
    });
    setState(() => _shown = out);
  }

  /// 当前排序列下，这条记录的值是否算「空」（未读到）。
  ///
  /// 只有数值型的三个排序列（码率 8 / 采样率 9 / 时长 10）才有「空」的概念；
  /// 其余列（文件名、标题…）一律返回 false，走原来的比较逻辑。
  ///
  /// 抽成函数是为了让 [\_applyFilter] 里的排序闭包**不用逐个 case 分支判断**，
  /// 也让「哪些列有空值」这件事只有一处定义。
  static bool _isEmptySortValue(int sort, Entry e) {
    switch (sort) {
      case 8:
        return e.bitrateKbps <= 0;
      case 9:
        return e.sampleRate <= 0;
      case 10:
        return e.durationMs <= 0;
      default:
        return false;
    }
  }

  /// 数值排序：0 视为「没读到」，无论升降序都排最后。
  ///
  /// 为什么要这样：曲库刚扫完时大部分歌还没补音频参数（0），
  /// 若按普通数值比较，升序时这些 0 会占满第一屏，用户以为参数全是空的。
  ///
  /// 2026-12-10（修 H-8）：**光靠这里的 +1/−1 不够**。本函数的返回值会被
  /// 外层的 `if (_desc) r = -r;` 翻符号，降序时空值就跑到最前了。
  ///
  /// 现在 `_applyFilter` 的排序闭包里有 `_isEmptySortValue` 守卫，会在取反
  /// **之前**就把「有一个是空值」的情况短路掉并返回（空值排后）。
  /// 也就是说：**空值对不会走到这个函数的返回值**，这个函数实际只处理
  /// 「两边都有值」的比较。这里的空值分支保留作兜底 —— 万一将来有人在别处
  /// 直接调用它（绕过守卫），行为仍然是「空值排后」而不是瞎排。
  static int _sortByValue(int a, int b) {
    final bool aEmpty = a <= 0;
    final bool bEmpty = b <= 0;
    if (aEmpty && bEmpty) return 0;
    if (aEmpty) return 1;
    if (bEmpty) return -1;
    return a.compareTo(b);
  }

  void _toggleSelect(Entry e) {
    setState(() {
      if (!_selected.add(e.docId)) _selected.remove(e.docId);
      if (_selected.isEmpty) _selectMode = false;
    });
  }

  /// 清空选择的**唯一入口**（点空白 / Esc / 返回手势 / 底部「关闭」共用）。
  ///
  /// 必须同时清 `_current`：2026-12-01 起「键盘当前项」与「点击选中」合并成
  /// 一套视觉（都画 `rowSelected` 蓝底，见 SongRow）。只清 `_selected` 会
  /// 剩一条蓝底——用户看到的仍是「还选中着一行」。
  ///
  /// `_lastTapIndex` 也要归零：它是 Shift 范围选的锚点，留着会让下一次
  /// Shift+点击从一个早已取消选中的行开始拉范围。
  void _clearSelection() {
    if (_selected.isEmpty && _current < 0 && !_selectMode) return;
    setState(() {
      _selected.clear();
      _selectMode = false;
      _current = -1;
      _lastTapIndex = -1;
      _dragSelecting = false;
    });
  }

  /// 删除选中的文件（不可撤销，先确认再删）。
  Future<void> _deleteSelected(List<VFile> files) async {
    if (files.isEmpty) return;
    // 统一预览：逐个列出，用户可取消勾选不想删的
    final List<WriteTarget> targets = files
        .map(
          (VFile f) => WriteTarget(
            docId: f.docId,
            name: f.name,
            path: f.pathAfterRoot(),
            kind: WriteKind.delete,
            risky: true,
            lines: <WriteLine>[WriteLineX.delete(f.name)],
            file: f,
          ),
        )
        .toList();
    final List<WriteTarget>? picked = await WriteConfirmSheet.show(
      context,
      title: '删除文件',
      subtitle: '删除不可撤销，回收站也没有',
      warning: '确认前请核对：勾中的文件会直接从磁盘删除',
      targets: targets,
      commitLabel: '确认删除',
      unit: '个',
      verb: '删除',
      expandAll: true,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final FileStore? store = Repo.instance.store;
    if (store == null) {
      moSnack(context, '还没有准备好文件访问');
      return;
    }
    setState(() => _busy = true);
    int ok = 0;
    int fail = 0;
    for (final WriteTarget t in picked) {
      final VFile? f = t.file as VFile?;
      if (f == null) continue;
      if (await store.delete(f)) {
        ok++;
      } else {
        fail++;
      }
    }
    await Repo.instance.rescan();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selected.clear();
      _selectMode = false;
      // rescan 只刷新 repo.files / index，_shown 不重建的话删掉的歌还挂在列表里
      _applyFilter();
    });
    moSnack(context, '已删除 $ok 个${fail > 0 ? '，失败 $fail 个' : ''}');
  }

  /// 手动把一首歌搬到「歌手」目录（认不出歌手就不动）。
  Future<void> _classifyToArtist(VFile f) async {
    final repo = Repo.instance;
    final store = repo.store;
    final TreeRef? ref = repo.rootOf(f);
    if (store == null || ref == null) return;
    Tags tags = f.cachedTags ?? Tags();
    try {
      tags = await Scanner.readTags(store, f);
    } catch (_) {
      // 读不到就用缓存
    }
    final VFile probe = VFile(docId: f.docId, name: f.name, dir: false)
      ..cachedTags = tags;
    final List<MovePlan> plans = Organizer.plan(
      <VFile>[probe],
      rootDocId: ref.rootDocId,
      byAlbum: false,
      onlyUnorganized: false,
    );
    if (!mounted) return;
    if (plans.isEmpty) {
      moSnack(context, '认不出歌手（标签里没有艺术家，文件名也解析不出）');
      return;
    }
    final MovePlan p = plans.first;
    final List<WriteTarget>? picked = await WriteConfirmSheet.show(
      context,
      title: '归类到歌手目录',
      subtitle: '勾中后会把文件搬到下面这个位置',
      targets: <WriteTarget>[
        WriteTarget(
          docId: f.docId,
          name: f.name,
          path: repo.relPath(f),
          kind: WriteKind.move,
          note: p.conflict ? '同目录已有同名文件，会跳过' : p.reason,
          lines: <WriteLine>[
            WriteLine(
              label: '位置',
              oldText: repo.relPath(f),
              newText: '${p.targetPath}/${f.name}',
            ),
          ],
          file: f,
          data: p,
        ),
      ],
      commitLabel: '归类',
      unit: '首',
      verb: '移动',
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    if (p.conflict) {
      moSnack(context, '目标目录已有同名文件，没动');
      return;
    }
    TaskCenter.start('归类到歌手目录');
    try {
      final OrganizeResult r = await Organizer.execute(store, <MovePlan>[p]);
      if (!mounted) return;
      await repo.rescan();
      if (!mounted) return;
      setState(_applyFilter);
      moSnack(context, r.ok > 0
          ? '已归类到 ${p.targetPath}'
          : '没搬动：${r.errors.isNotEmpty ? r.errors.first : r.summary()}');
    } finally {
      TaskCenter.finish();
    }
  }

  Future<void> _matchSelected({bool ignoreMemory = false}) async {
    final List<VFile> files = <VFile>[];
    // 没有勾选任何条目时，把当前筛选结果整批交出去；勾了就只处理勾中的
    final bool byFilter = _selected.isEmpty;
    for (final Entry e in _shown) {
      final VFile? f = e.file;
      if (f == null) continue;
      if (byFilter || _selected.contains(e.docId)) files.add(f);
    }
    await _matchFiles(files, ignoreMemory: ignoreMemory);
  }

  /// 对指定的一批文件跑标签匹配（右键菜单「批量补标签」用）。
  ///
  /// 与 [_matchSelected] 共用 [_matchFiles]：右键单行时用户预期是
  /// 「处理这一首」，不是「处理当前筛选下的整屏」，所以不走勾选/筛选口径。
  Future<void> _matchSelectedFor(List<VFile> files) =>
      _matchFiles(files, ignoreMemory: false);

  /// 读取音频参数（时长 / 码率 / 采样率 / 声道 / 位深 / 编码）。
  ///
  /// 走任务中心：可取消、可看进度。每首约 33ms（桌面实测），
  /// 安卓要复制整个文件到临时目录，会更慢。
  Future<void> _fillAudioMeta(List<VFile> files) async {
    final repo = Repo.instance;
    final store = repo.store;
    if (store == null) {
      moSnack(context, '还没有准备好文件访问');
      return;
    }
    if (files.isEmpty) return;
    final RunningTask? task = TaskCenter.start('读取音频参数');
    if (task == null) {
      moSnack(context, '已有任务在跑，请等它结束');
      return;
    }
    final TaskControl control = task.control;
    try {
      final AudioMetaBatchResult r = await AudioMetaService.fill(
        store,
        files,
        control: control,
        onProgress: (int done, int total) {
          control.report(done, total, '读取音频参数');
        },
      );
      if (!mounted) return;
      moSnack(context, r.summary());
      // 参数写进了 VFile 缓存，但列表用的是 Entry 的字段，
      // 要同步过去再刷新，否则表格里还是「—」
      for (final VFile f in files) {
        final Entry? e = repo.index.find(f.docId);
        e?.applyAudioMeta(
          durationMs: f.cachedDurationMs,
          bitrateKbps: f.cachedBitrateKbps,
          sampleRate: f.cachedSampleRate,
          channels: f.cachedChannels,
          bitDepth: f.cachedBitDepth,
          codec: f.cachedCodec,
        );
      }
      // 2026-12-10 修「重启后读取的音频数据丢失」：
      //
      // 上面两次写入**都只在内存里**（VFile 缓存字段 + Entry 显示字段），
      // 而 `saveLibraryCache()` 全仓只有两个调用点——扫描结束
      // （repo.dart:830）与读标签途中每 300 首/2 秒（repo.dart:1048）。
      // 「读取音频参数」这条路径一个都没有，所以参数一退出进程就没了：
      // 下次启动 `_rebuildIndex` 从缓存里恢复出来的 sampleRate 全是 0，
      // 列表又变回一片「—」。
      //
      // 必须 await：不 await 的话用户读完参数立刻关窗口，写盘还没落
      // 就开始注销，等于白读。
      await repo.saveLibraryCache();
      if (!mounted) return;
      _applyFilter();
    } finally {
      TaskCenter.finish();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 把选中的文件转成 MP3。
  ///
  /// 纪律（见 `core/audio/audio_convert.dart`）：
  /// - 输出到原目录，文件名 = 原名 + `.mp3`，**绝不覆盖原文件**
  /// - 已经是 MP3 的自动跳过（有损转有损每转一次伤一次）
  ///
  /// 对话框有**两个步骤**：选码率 → 点「开始转换」确认。
  /// 早先版本点码率就立即开始，用户反馈「不符合操作逻辑」（2026-12-09），
  /// 因为选码率属于「调整参数」，不该顺带触发不可逆的批量动作。
  Future<void> _convertToMp3(List<VFile> files) async {
    final store = Repo.instance.store;
    if (store == null) {
      moSnack(context, '还没有准备好文件访问');
      return;
    }
    if (files.isEmpty) return;

    // 先统计一下有多少首会被跳过，写进确认文案，让人知道实际会转几首
    int willSkip = 0;
    for (final VFile f in files) {
      if (f.dir || !f.audio()) continue;
      if (f.ext() == AudioTargetFormat.mp3.dotExt) willSkip++;
    }
    final int willConvert = files.length - willSkip;

    final _ConvertOptions? opts = await showDialog<_ConvertOptions>(
      context: context,
      builder: (BuildContext ctx) => _ConvertDialog(
        count: files.length,
        willConvert: willConvert,
        willSkip: willSkip,
      ),
    );
    if (opts == null || !mounted) return;

    final RunningTask? task = TaskCenter.start('转换为 MP3');
    if (task == null) {
      moSnack(context, '已有任务在跑，请等它结束');
      return;
    }
    final TaskControl control = task.control;
    try {
      final ConvertBatchResult r = await AudioConvert.convertBatch(
        store,
        files,
        target: AudioTargetFormat.mp3,
        bitrateKbps: opts.bitrateKbps,
        control: control,
        onProgress: (int done, int total) {
          control.report(done, total, '转换为 MP3');
        },
      );
      if (!mounted) return;
      // 2026-12-10 修「点了开始转换什么也不发生」：原来只弹 `r.summary()`
      // （「转换成功 3 首」这种计数）。一旦全部失败，用户拿不到任何原因
      // ——真机上这就是「没反应」。现在失败时把**第一条具体原因**带出来。
      final String brief = r.summary();
      String? firstErr;
      for (final ConvertResult x in r.items) {
        if (!x.ok && !x.skipped && x.error.isNotEmpty) {
          firstErr = x.error;
          break;
        }
      }
      moSnack(
        context,
        firstErr == null ? brief : '$brief｜$firstErr',
      );
      // 失败也要记一行日志，便于用户导出日志时定位。
      //
      // 隐私：只记数量与错误原因，**不记文件名与路径**（错误串里只有返回码和
      // FFmpeg 输出的尾部，_tail 已截断到 200 字）。
      if (r.failed > 0) {
        Log.warn('[Convert] 失败 ${r.failed} 首，首个原因：${firstErr ?? '未记录'}');
      }
      // 产物是新文件，要让扫描把它们收进来
      if (r.ok > 0) await _scan();
    } finally {
      TaskCenter.finish();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 真正的匹配执行体：只认传进来的文件列表，不再自己决定处理谁。
  Future<void> _matchFiles(List<VFile> files,
      {bool ignoreMemory = false}) async {
    final repo = Repo.instance;
    final runner = repo.runner;
    if (runner == null) return;
    if (files.isEmpty) return;
    setState(() => _busy = true);
    // 边跑边存已完成的结果：中途暂停 / 取消时也能把「已获取的部分」拿出来看
    final PartialSink<FilePlan> partial = PartialSink<FilePlan>();
    final RunningTask? task = TaskCenter.start('匹配标签', partial: partial as PartialSink<Object>);
    final TaskControl? control = task?.control;
    final Map<String, int> indexOf = <String, int>{
      for (int i = 0; i < files.length; i++) files[i].docId: i,
    };
    if (ignoreMemory) {
      // 用户明确要重来：清掉这些文件的续跑条目，否则又会拿到上次的结论
      for (final VFile f in files) {
        runner.queue?.mark(f.docId, MatchQueue.skipped);
      }
      runner.queue?.clearFinished();
    }
    List<FilePlan> plans;
    try {
      plans = await runner.match(
        files,
        control: control,
        modes: repo.tagModes(),
        ignoreMemory: ignoreMemory,
        onPlan: (int done, int total, FilePlan plan) {
          partial.addAt(indexOf[plan.file.docId] ?? done, plan);
          control?.report(done, total, plan.file.name);
        },
      );
      // 被限流的（源在冷却、瞬间返回空）：不写「无命中」记忆，等冷却结束
      // 补跑这一批。不补的话用户看到的是「没有命中」，下一轮还会被记忆跳过。
      if (runner.throttledIds.isNotEmpty && !(control?.isCancelled() ?? false)) {
        final int wait = Aggregator.cooldownSecondsLeft();
        if (wait > 0) {
          control?.report(0, files.length,
              '联网被限流，等 ${wait}s 后补跑 ${runner.throttledIds.length} 首');
          await _sleepInterruptible(wait, control);
        }
        if (!(control?.isCancelled() ?? false)) {
          final Set<String> ids = Set<String>.of(runner.throttledIds);
          final List<VFile> retry = files
              .where((VFile f) => ids.contains(f.docId))
              .toList(growable: false);
          if (retry.isNotEmpty) {
            final List<FilePlan> again = await runner.match(
              retry,
              control: control,
              modes: repo.tagModes(),
              ignoreMemory: true,
              onPlan: (int done, int total, FilePlan plan) {
                partial.addAt(indexOf[plan.file.docId] ?? done, plan);
                control?.report(done, total, '重试：${plan.file.name}');
              },
            );
            final Map<String, FilePlan> fixed = <String, FilePlan>{
              for (final FilePlan p in again) p.file.docId: p,
            };
            plans = plans
                .map((FilePlan p) => fixed[p.file.docId] ?? p)
                .toList(growable: false);
          }
        }
      }
    } finally {
      TaskCenter.finish();
    }
    final bool stopped = control?.isCancelled() ?? false;
    if (!mounted) return;
    setState(() => _busy = false);
    // 中途停下来的：把已经拿到的部分交出来给用户，别让跑到一半的活儿白费
    final List<FilePlan> usable =
        plans.isNotEmpty ? plans : partial.snapshot().where((FilePlan p) => p.hasChange).toList();
    if (plans.isEmpty && usable.isNotEmpty) {
      final bool? go = await showMoSheet<bool>(
        context,
        title: stopped ? '已停止，先看已获取的部分' : '已暂停，先看已获取的部分',
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(MoKit.pagePad, 4, MoKit.pagePad, 8),
            child: Text('还剩 ${files.length - usable.length} 首没跑完；'
                '现在可以把这 ${usable.length} 首的结果先写进去。',
                style: TextStyle(fontSize: MoKit.fsBody, color: MoKit.sub(context))),
          ),
          Padding(
            padding: const EdgeInsets.all(MoKit.pagePad),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: MoButton('不要了', primary: false,
                      onPressed: () => Navigator.of(context).pop(false)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MoButton('查看这 ${usable.length} 首',
                      onPressed: () => Navigator.of(context).pop(true)),
                ),
              ],
            ),
          ),
        ],
      );
      if (go != true || !mounted) return;
      final bool? wrote = await PreviewSheet.show(context, usable);
      if (wrote == true && mounted) {
        setState(() => _selected.clear());
        _applyFilter();
      }
      return;
    }
    if (plans.isEmpty) {
      if (runner.errors.isNotEmpty) {
        final String why = runner.errors.values.first;
        moSnack(context,
            '联网匹配失败：$why。请检查网络连接或代理设置（设置 → 网络与并发）');
      } else {
        moSnack(context, '没有匹配结果（可能都已经是完整标签）');
      }
      return;
    }
    final bool? wrote = await PreviewSheet.show(context, plans);
    if (wrote == true && mounted) {
      setState(() => _selected.clear());
      _applyFilter();
    }
  }

  /// 清空三类任务的续跑队列与匹配记忆（标签 / 封面 / 歌词）。
  ///
  /// 只清缓存，不触发任何匹配——下次进批量流程时全部重新联网查。
  /// 与旧的「忽略上次结果」不同：不再针对选中批，是全局清空。
  ///
  /// ## 为什么要加确认框（2026-12-01）
  ///
  /// 这是个**不可撤销的破坏性操作**：清掉的是「哪些查过、查到了什么」的
  /// 记忆，没有备份、没有撤销入口。误点一次，下次批量补标签 / 补封面 /
  /// 补歌词会**从头联网重查**——几百首的曲库要多花几十分钟，而且平台
  /// 有速率限制，重查还可能触发冷却。
  ///
  /// 以前点一下就直接执行，只在事后弹一句「已清除」。同一菜单里
  /// 「删除文件」「移出曲库」都有确认，唯独这个没有，属于遗漏。
  ///
  /// **清理范围也比菜单标题写的大**：除了续跑队列与匹配记忆，还清了
  /// 专辑图缓存（[Repo.albumCovers]）。确认框里已如实写明，避免用户
  /// 以为「只清了查询记录」。
  Future<void> _clearMatchMemory() async {
    final bool? go = await showMoSheet<bool>(
      context,
      title: '清除全部缓存记忆？',
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(MoKit.pagePad, 4, MoKit.pagePad, 8),
          child: Text(
            '会清空以下三类任务的续跑队列与匹配记忆，以及专辑图缓存：\n\n'
            '· 标签（歌名 / 歌手 / 专辑的联网匹配结果）\n'
            '· 封面（哪些歌查过、查到哪张）\n'
            '· 歌词（同上）\n\n'
            '清完之后，下次批量处理会**从头重新联网查询**，'
            '曲库越大耗越久，还可能触发平台的速率限制。\n\n'
            '此操作无法撤销。',
            style: TextStyle(fontSize: MoKit.fsBody, color: MoKit.sub(context)),
          ),
        ),
      ],
      footer: Builder(
        builder: (BuildContext fctx) => Row(
          children: <Widget>[
            Expanded(
              child: MoButton('取消', primary: false,
                  onPressed: () => Navigator.of(fctx).pop(false)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MoButton('确认清除',
                  onPressed: () => Navigator.of(fctx).pop(true)),
            ),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;

    final MatchRunner? runner = Repo.instance.runner;
    runner?.queue?.clear();
    runner?.memory?.clear();
    Repo.instance.coverQueue?.clear();
    Repo.instance.lyricsQueue?.clear();
    Repo.instance.albumCovers?.clear();
    moSnack(context, '已清除标签 / 封面 / 歌词的全部缓存记忆（含专辑图缓存）');
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _escape,
        // 桌面键盘（0.3.18 P0）：Windows 资源管理器口径。
        // 只挂桌面——安卓没有物理键盘，挂上去也不会触发，但为了路径干净
        // 仍按平台收敛，避免以后有人以为手机端也有这些键。
        if (Repo.isDesktop) ...<ShortcutActivator, VoidCallback>{
          // ↑↓ 移动当前项（不是滚屏：焦点行跟随，列表再滚过去）
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _moveCurrent(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _moveCurrent(-1),
          // Home / End 跳首尾
          const SingleActivator(LogicalKeyboardKey.home): () => _jumpCurrent(0),
          const SingleActivator(LogicalKeyboardKey.end): () => _jumpCurrent(-1),
          // Tab / Shift+Tab 也移动当前项（2026-12-01 用户第三次反馈后统一）。
          //
          // **为什么之前 Tab 看不到蓝色**：Tab 默认走 Flutter 的**焦点遍历**
          // （在控件间转移 focus），根本不经过本页的 `_current` 状态，所以
          // `rowCurrent` 那套蓝底对 Tab 完全无效——我前两轮改的都是方向键
          // 那条路径，方向改了三次，Tab 一次都没碰到。
          //
          // 现在把 Tab 也接到同一个 `_moveCurrent`：两个键走**同一条路径、
          // 同一个状态、同一个蓝底**，用户看到的选中目标与颜色自然统一。
          //
          // 吞掉默认遍历（`CallbackShortcuts` 命中后不再冒泡），否则焦点还会
          // 同时跳走，出现「蓝在这一行、焦点在另一处」的双重状态。
          const SingleActivator(LogicalKeyboardKey.tab): () => _moveCurrent(1),
          const SingleActivator(LogicalKeyboardKey.tab, shift: true): () =>
              _moveCurrent(-1),
          // Enter = 打开编辑器（等同右键「编辑标签」）
          const SingleActivator(LogicalKeyboardKey.enter): _openCurrent,
          const SingleActivator(LogicalKeyboardKey.numpadEnter): _openCurrent,
          // 空格 = 试听 / 停止
          const SingleActivator(LogicalKeyboardKey.space): _playCurrent,
          // F2 = 按标签改名（Windows 通用语义）
          const SingleActivator(LogicalKeyboardKey.f2): _renameCurrent,
          // Delete = 移出曲库（不动文件，需确认）
          const SingleActivator(LogicalKeyboardKey.delete): _removeCurrent,
          // ⚠️ Ctrl+F / Ctrl+A 不在这里，见 [_LibraryShortcutHook]。
          // `CallbackShortcuts` 要求「焦点在本 widget 的后代」才生效，而
          // 壳层（shell.dart）也有一层 `Focus(autofocus: true)`，两层争焦点时
          // 这层绑定会整片失效——实测 Ctrl+F / Ctrl+A 真机完全没反应。
        },
      },
      // 整页先接住焦点，快捷键才能在没点任何控件时生效（点搜索框后仍向上冒泡）
      child: _LibraryShortcutHook(
        onFind: AppFocus.focusSearch,
        onSelectAll: _selectAll,
        child: Focus(autofocus: true, child: _build(context)),
      ),
    );
  }

  // ---- 桌面键盘：当前项 ----
  //
  // ## 为什么「当前项」与「选中」合并成一个状态（2026-12-01 用户反馈）
  //
  // 用户原话：「单击选中一个目标后，TAB 选中一个目标，会出现两个目标，
  // 这两个应该是统一的，**以后选中的那个为准，不应该同时出现两个选中**」。
  //
  // 原设计照搬 Windows 资源管理器的两套状态：
  // - `_current` = 键盘光标（画焦点框）
  // - `_selected` = 真正勾选的条目（画底色）
  // 资源管理器确实有「光标」和「选中」两个概念，靠**不同视觉**区分。
  //
  // 但本应用把两者的底色统一成了同一种蓝（§七、§八两轮改动），于是
  // **两个状态长得一模一样**，用户看到的就是「两个选中」。
  // 视觉已经统一，状态就不该再分两套 —— 这是本轮合并的直接原因。
  //
  // 现在的规则（唯一真源）：
  // - 移动当前项（↓ / ↑ / Tab / Shift+Tab / Home / End）→ **同时把选中也移过去**
  // - 单击一行 → 同上，两者一起定位
  // - Ctrl+点击 / Shift+点击 → 才进入真正的多选（多行同时选中）
  //
  // 也就是说：**非多选态下，永远只有一行是「选中」，不存在第二个蓝底**。

  /// 当前项在 `_shown` 里的下标（-1 = 还没定位）。
  int _current = -1;

  /// 移动当前项并让它可见。
  ///
  /// 多选态（Ctrl 已选多行）下**只移动光标、不改选择**：那时用户是在
  /// 已有的一批里调整落点，清掉他的多选会让人恼火。
  void _moveCurrent(int delta) {
    if (_shown.isEmpty) return;
    int next = _current < 0 ? (delta > 0 ? 0 : _shown.length - 1) : _current + delta;
    if (next < 0) next = 0;
    if (next >= _shown.length) next = _shown.length - 1;
    if (next == _current) return;
    setState(() {
      _current = next;
      // 非多选态：选中跟着走，界面上始终只有一个蓝底
      if (!_selectMode) {
        _lastTapIndex = next;
        _selected
          ..clear()
          ..add(_shown[next].docId);
      }
    });
    _scrollCurrentIntoView();
  }

  /// 定位到**正在播放的那一首**（2026-12-11 用户要求：播放条左上角按钮）。
  ///
  /// ## 行为
  ///
  /// 在**当前筛选结果**里找到正在播放的曲目 → 选中它 → 滚动到可见 → 给一句
  /// 提示。找不到时也要给明确提示，不能静默什么都不做。
  ///
  /// ## 三个必须处理的边界
  ///
  /// 1. **没有在播的歌**：播放条本身不显示，走不到这里；仍兜底一句提示。
  /// 2. **当前筛选下看不到那首**（例如筛选是「无封面」而它已经有封面）：
  ///    提示「当前筛选下看不到，先切回「全部」」。**不擅自改用户的筛选**——
  ///    那会让他莫名其妙丢掉自己设的视图。
  /// 3. **它本来就在可见范围内**：仍然选中并滚到中间，让用户一眼看到；
  ///    不能用「已经可见就什么都不做」，那样点了会像没反应。
  void _locatePlaying() {
    final PlayerState? st = MiniPlayer.instance.state;
    final VFile? playing = st?.file;
    if (playing == null) {
      moSnack(context, '当前没有正在播放的曲目');
      return;
    }
    final int at = _shown.indexWhere(
        (Entry e) => e.file?.docId == playing.docId);
    if (at < 0) {
      // 曲库里有这首、但被当前筛选挡掉了。区分开说，用户才知道该切筛选
      final bool inLibrary = Repo.instance.files
          .any((VFile f) => f.docId == playing.docId);
      moSnack(
        context,
        inLibrary
            ? '这首在当前筛选下看不到，先切回「全部」'
            : '正在播放的曲目已不在曲库里（可能被删除或改名）',
      );
      return;
    }
    setState(() {
      _current = at;
      _lastTapIndex = at;
      // 定位是「把注意力挪过去」，不是多选：清掉其它选中，只留这一行
      _selectMode = false;
      _selected
        ..clear()
        ..add(_shown[at].docId);
    });
    _scrollCurrentIntoView();
  }

  /// 跳到首/尾（[index] = 0 首，-1 尾）。
  void _jumpCurrent(int index) {
    if (_shown.isEmpty) return;
    final int next = index < 0 ? _shown.length - 1 : index;
    setState(() {
      _current = next;
      if (!_selectMode) {
        _lastTapIndex = next;
        _selected
          ..clear()
          ..add(_shown[next].docId);
      }
    });
    _scrollCurrentIntoView();
  }

  /// 把当前项滚进可视区（留一行余量，别贴边）。
  void _scrollCurrentIntoView() {
    if (!_scrollController.hasClients || _current < 0) return;
    final double rowH = _rowExtent;
    final double viewport = _scrollController.position.viewportDimension;
    final double top = _current * rowH;
    final double bottom = top + rowH;
    final double offset = _scrollController.offset;
    if (top < offset + rowH) {
      _scrollController.jumpTo((top - rowH).clamp(0, double.infinity));
    } else if (bottom > offset + viewport - rowH) {
      _scrollController.jumpTo(
          (bottom - viewport + rowH).clamp(0, double.infinity));
    }
  }

  /// 当前项对应的条目（没有返回 null）。
  Entry? get _currentEntry {
    if (_current < 0 || _current >= _shown.length) return null;
    return _shown[_current];
  }

  /// Enter：打开当前项的编辑器。
  Future<void> _openCurrent() async {
    final VFile? f = _currentEntry?.file;
    if (f == null) return;
    final bool? changed = await EditorPage.show(context, f);
    if (changed == true && mounted) _applyFilter();
  }

  /// 空格：试听 / 关闭当前项。
  Future<void> _playCurrent() async {
    final Entry? e = _currentEntry;
    if (e == null) return;
    final PlayerState? st = MiniPlayer.instance.state;
    if (st != null && st.file.docId == e.file?.docId && st.playing) {
      await MiniPlayer.instance.toggle();
      return;
    }
    await _playEntry(e);
  }

  /// F2：按标签改名（复用右键菜单同一条流程）。
  Future<void> _renameCurrent() async {
    final VFile? f = _currentEntry?.file;
    if (f == null) return;
    await runRenameFlow(context, <VFile>[f]);
  }

  /// Delete：删除当前项的文件。
  ///
  /// 为什么不是「仅从曲库移除」：项目里没有「移出列表但留文件」的接口
  /// （`Repo` 只有 `removeRoot`，没有单条移除），硬造一个会碰曲库索引与
  /// journal 的一致性，风险远大于收益。所以这里对齐 Windows 的
  /// **Delete = 删东西**，但**仍走既有的 `_deleteSelected` 确认流程**：
  /// 逐条列出、可取消勾选、二次确认——不可逆操作绝不靠一次按键就落地。
  Future<void> _removeCurrent() async {
    final VFile? f = _currentEntry?.file;
    if (f == null) return;
    await _deleteSelected(<VFile>[f]);
  }

  /// Ctrl+A：没进多选就先进入，然后把当前筛选结果全选。
  void _selectAll() {
    if (_shown.isEmpty) return;
    setState(() {
      _selectMode = true;
      _selected
        ..clear()
        ..addAll(_shown.map((Entry e) => e.docId));
    });
  }

  /// Esc：优先退多选，其次清空搜索。
  void _escape() {
    if (_selectMode || _selected.isNotEmpty || _current >= 0) {
      _clearSelection();
      return;
    }
    if (_query.isNotEmpty) {
      _search.clear();
      _query = '';
      _applyFilter();
      AppFocus.unfocusAll();
    }
  }

  Widget _build(BuildContext context) {
    final Repo repo = Repo.instance;
    // 桌面端最外层横向裁剪（0.3.9）：限宽居中后，如果某处子组件按内容宽度
    // 布局，会被画到限宽框外面、在窗口两侧露出半截文字（真机截图确认）。
    // 这里在页面根部裁一刀，任何越界绘制都不会漏到外面；手机端不加。
    final Widget inner = PopScope(
      // 多选时，返回键 / 左右边缘侧滑（系统返回手势）先退出多选，不要直接退出应用。
      // 主界面就是根路由，不拦的话一滑就回到桌面。
      canPop: !_selectMode,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop || !_selectMode) return;
        _clearSelection();
      },
      child: Column(
        children: <Widget>[
          PageHeader(
            title: '音乐库',
            centerTitle: true,
            // 左边排序、右边设置（2026-10-30 用户要求互换）：常用的是排序，
            // 放在右手拇指更容易够到的外侧。
            leading: _icon(Icons.sort, '排序', _showSort, key: _sortKey),
            // 副标题单独订阅 notifier：读标签进度变化时只重建这一行。
            subtitleWidget: repo.hasRoot
                ? ValueListenableBuilder<String>(
                    valueListenable: _status,
                    builder: (BuildContext c, String status, Widget? _) => Text(
                      '${_shown.length} 首${status.isEmpty ? '' : ' · $status'}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: MoKit.fsCaption, color: MoKit.sub(c)),
                    ),
                  )
                : Text('还没有选择曲库目录',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: MoKit.fsCaption, color: MoKit.sub(context))),
            actions: <Widget>[
              _icon(Icons.settings_outlined, '设置', () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                      builder: (BuildContext _) => const SettingsPage()),
                );
              }),
              // 重新扫描只保留下拉刷新：右上角再放一个按钮是重复的，
              // 两者做的事完全一样。
            ],
          ),
          if (repo.hasRoot) _desktopColumn(_searchBar()),
          if (repo.hasRoot) _desktopColumn(_chipRow()),
          Expanded(child: _body(repo)),
          if (_selectMode) _selectionBar(),
        ],
      ),
    );
    return Repo.isDesktop ? ClipRect(child: inner) : inner;
  }

  Widget _icon(IconData icon, String tip, VoidCallback? onTap, {Key? key}) {
    return IconButton(
      key: key,
      tooltip: tip,
      onPressed: onTap,
      // 图标从 20 放大到 36（设置齿轮 / 排序都是它画的），按钮本身保持 44 命中区
      iconSize: 36,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      icon: Icon(icon, size: 36, color: onTap == null ? MoKit.faint(context) : MoKit.text(context)),
    );
  }

  /// 桌面端页面左右内边距。
  ///
  /// 搜索框 / 筛选条 / 列表三者共用这一个值，保证它们左边界落在同一条竖线上。
  ///
  /// **以前这里是 `_desktopColumnWidth = 1000` 的硬上限 + 居中**——宽窗口下
  /// 两侧各留出 `(窗口宽 − 1000) ÷ 2` 的死白（1920 窗口 → 每侧 460），这正是
  /// 用户 2026-11-30 两次截图指出的「左右大面积空白」。
  ///
  /// 0.3.9 加这个上限的初衷是「别让文字横跨整个 4K 屏」，但拿整块列表居中
  /// 是错的手段：真要限制可读性，该限制的是**文字列**宽，不是把整个表格缩到
  /// 中间。Windows 资源管理器在 1920 下是铺满的。
  ///
  /// 现在改为**随窗口伸缩、只留页边距**（改造方案 §中-2 的原定做法）。
  static const double _desktopPagePad = 16;

  /// 桌面端给子项加页面左右内边距；手机端原样返回（手机有自己的内边距）。
  ///
  /// 注意：这里**只加内边距、不再限宽**。表头与行各自都会被套上同样一层，
  /// 因此两边的横向起点天然一致，不需要再往 `MoRowGeometry` 里叠这个数
  /// （叠了就是重复计算，等于回到「三处各算各的」老路）。
  Widget _desktopColumn(Widget child) {
    if (!Repo.isDesktop) return child;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _desktopPagePad),
      child: child,
    );
  }

  Widget _searchBar() {
    // 桌面端这里左右内边距为 0：外层 [_desktopColumn] 已经给了
    // [_desktopPagePad]，搜索框要撑满那层内边距之内的宽度，才能和下面的
    // 列表行左右两端都对齐。这里再加一次就是重复计算。
    //
    // 2026-11-29 实测踩到过：这里原来固定 16dp 内边距，导致搜索框比列表
    // 窄 32dp，宽窗口下右端明显比列表短一截（用户截图箭头指出）。
    // 手机端仍保留 16dp——手机上没有那层外层内边距，内边距就由它自己给。
    final double side = Repo.isDesktop ? 0 : MoKit.pagePad;
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 0, side, 8),
      child: Container(
        height: 40,
        decoration: BoxDecoration(
            color: MoKit.card(context), borderRadius: BorderRadius.circular(999)),
        child: Row(
          children: <Widget>[
            const SizedBox(width: 12),
            Icon(Icons.search, size: 18, color: MoKit.faint(context)),
            const SizedBox(width: 8),
            Expanded(
              // 下移 1dp：与 chip 同一个问题（中文字形在行框里偏上），
              // 实测搜索框文字上留白 35px、下留白 37px，偏上约 1px。
              // 用 Padding 下推而不是改 TextField 的 textAlignVertical ——
              // 后者只对多行生效，单行输入框上不起作用。
              child: Padding(
                padding: const EdgeInsets.only(top: 1),
                child: TextField(
                  controller: _search,
                  focusNode: AppFocus.search,
                  style: TextStyle(fontSize: MoKit.fsBody, color: MoKit.text(context)),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: '搜索歌名 / 歌手 / 专辑 / 路径',
                    hintStyle: TextStyle(fontSize: MoKit.fsBody, color: MoKit.faint(context)),
                  ),
                  onChanged: (String v) => _onQueryChanged(v),
                  onSubmitted: (String v) => _onQueryChanged(v, immediate: true),
                ),
              ),
            ),
            if (_query.isNotEmpty)
              IconButton(
                onPressed: () {
                  _search.clear();
                  _onQueryChanged('', immediate: true);
                },
                icon: Icon(Icons.close, size: 16, color: MoKit.faint(context)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _chipRow() {
    // 与 [_searchBar] 同一口径：桌面端这里左右不留内边距（外层
    // [_desktopColumn] 已给 [_desktopPagePad]），筛选条与列表左右对齐；
    // 手机端保留 16dp。
    final double side = Repo.isDesktop ? 0 : MoKit.pagePad;
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: side),
        itemCount: _filters.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (BuildContext c, int i) => MoChip(
          label: _filters[i],
          selected: _filter == i,
          onTap: () {
            setState(() => _filter = _filter == i ? 0 : i);
            Repo.instance.setSetting('filter', _filter);
            _applyFilter();
          },
        ),
      ),
    );
  }

  Widget _body(Repo repo) {
    if (!repo.hasRoot) {
      // 上次登记过、这次没恢复：要分清是「授权失效」还是「暂时读不到」，
      // 否则用户会以为曲库被吞了、或者白重新授权一次。
      final bool lost = repo.rootLost;
      final bool unavailable = repo.rootUnavailable;
      return EmptyState(
        icon: lost
            ? Icons.link_off
            : (unavailable ? Icons.sd_card_alert : Icons.folder_open),
        text: lost
            ? '上次的曲库目录授权已失效'
            : (unavailable ? '曲库目录暂时读不到' : '还没有选择曲库目录'),
        hint: lost
            ? '重新选一次同一个目录即可，曲库里的文件没有被改动、也没有被删除'
            : (unavailable
                ? '外置存储可能没插上、或目录被移走了。记录一直保留着，插上后重开应用即可'
                : (Repo.isDesktop
                    ? '选一个装着音乐的文件夹，所有读写都只在这个目录内进行'
                    : '用系统文件选择器授权一个文件夹，应用只在你授权的范围内读写')),
        action: MoButton(lost ? '重新选择目录' : '选择目录',
            icon: Icons.add, onPressed: _pickRoot),
      );
    }
    if (_shown.isEmpty && repo.rootUnavailable) {
      // 目录读不到（盘没插 / 被移走）：说清楚，别让用户以为曲库被吞了，
      // 也别引导他去重新授权（记录还在，恢复后重扫即可）
      return EmptyState(
        icon: Icons.sd_card_alert,
        text: '曲库目录暂时读不到',
        hint: '外置存储可能没插上、或目录被移走了。记录一直保留着，恢复后点「重新扫描」即可',
        action: MoButton('重新扫描', icon: Icons.refresh, onPressed: _scan),
      );
    }
    if (_shown.isEmpty) {
      final String status = _status.value;
      final bool failed = status.contains('失败') || status.contains('E_');
      return EmptyState(
        icon: failed ? Icons.error_outline : Icons.music_off,
        text: _busy ? '正在扫描…' : (failed ? status : '这个筛选下没有曲目'),
        hint: _busy
            ? null
            : (failed ? '目录授权可能已失效，重新选一次目录即可' : '换个筛选条件，或下拉重新扫描'),
        action: failed
            ? MoButton('重新选择目录', icon: Icons.folder_open, onPressed: _pickRoot)
            : null,
      );
    }
    final ListView list = ListView.builder(
      key: _listKey,
      controller: _scrollController,
      padding: const EdgeInsets.only(bottom: 12),
      // 行高固定：滚动时不用逐项测量，拖选也能用行高反查行号。
      itemExtent: _rowExtent,
      // 快速滑动优化：离屏行不再保活，避免一次性为大量行保留状态、触发过多封面 I/O。
      addAutomaticKeepAlives: false,
      // 预建范围（0.2.89）：240px 约 4 行，等于没有预取，滚到边上才开始
      // 加载，观感就是「翻到哪加载到哪」。放到约两屏，滚到之前封面已在内存。
      scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
      itemCount: _shown.length,
      itemBuilder: (BuildContext c, int i) => _row(_shown[i]),
    );
    final Widget content = NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification n) {
        if (n is ScrollStartNotification) {
          _scrolling = true;
          // 0.2.101：**滚动一开始就预热接下来的封面**。
          // 真机现象是「快速滚动空白、停下马上有图」——数据一直在内存里
          // （日志实测 29/30 命中、解码 0 失败），纯粹是解码来不及。
          // 这里提前把可见范围±一屏的图解码进 ImageCache，滚动时直接命中。
          _precacheVisible();
        } else if (n is ScrollUpdateNotification) {
          _maybePrecacheOnScroll();
        } else if (n is ScrollEndNotification) {
          _scrolling = false;
          // 停下来后重建一次，让可见行补读封面
          if (mounted) setState(() {});
          // 补图被滑动打断过：滑停后接着补（0.2.91）
          unawaited(_preloadCovers());
        }
        return false;
      },
      child: Listener(
        // 长按进入多选后，手指继续滑动即可连续勾选（Listener 不参与手势竞争，
        // 所以不会影响正常滚动）。
        onPointerMove: _onDragSelectMove,
        onPointerUp: (_) => _dragSelecting = false,
        onPointerCancel: (_) => _dragSelecting = false,
        child: list,
      ),
    );
    // 桌面端不包 RefreshIndicator：鼠标滚轮在列表顶部的「过度滚动下拉」
    // 是手机手势语义，桌面用 F5 重扫（快捷键已挂）。手机端保持原行为。
    if (!Repo.isDesktop) {
      return RefreshIndicator(onRefresh: _scan, child: content);
    }
    // 桌面宽窗口：列表区**铺满可用宽度**，只留页面内边距。
    //
    // 历史：0.3.9 这里是 `Center + SizedBox(width: 1000)`——列表锁 1000dp
    // 居中，1920 窗口两侧各空 460。那是「左右大面积空白」的直接原因，
    // 与列宽分配无关（用户 2026-11-30 第 2 次指出后查明）。
    //
    // 用 Padding 而不是 Center + SizedBox：不再有任何宽度上限，
    // 窗口多宽列表就多宽。
    final Widget clipped = Repo.isDesktop
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: _desktopPagePad),
            child: ClipRect(child: content),
          )
        : content;
    // 点空白清空选择（2026-12-02 用户要求）。
    //
    // **挂在页面内边距外面**：左右各 16dp 的边距也是用户眼里的「空白」，
    // 挂在里层（包 content）就漏掉这两条竖带。
    //
    // **必须 opaque**：列表内部的空白靠 Scrollable 自身的 opaque 手势层
    // 就能命中，但**左右各 16dp 的页面边距**没有任何子组件，deferToChild
    // 时那条竖带的事件到不了这里（实测：去掉 opaque 后边距用例变红）。
    // opaque 只改命中测试，不进手势竞技场，行的单击/双击/右键/长按不受影响。
    final Widget blankAware = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _onBlankTap,
      child: clipped,
    );
    // 表格模式（Windows）：列表上方加一行表头，点列头排序。
    //
    // 只补表头这一层，行内容仍是原来的 `_row`——不动已有的封面加载、
    // 拖选、多选、键盘当前项这些行为，避免把 826 条测试依赖的东西改坏。
    final Widget body = !_tableMode
        ? blankAware
        : Column(
            children: <Widget>[
              // 表头与列表**必须套同一层内边距**，否则左边界差 16dp、
              // 分界线立刻上下错位（上一轮的结构性问题就是这类"两边各算"）。
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: _desktopPagePad),
                child: MoTableHeader(
                  columns: _visibleColumns,
                  allColumns: _tableColumns,
                  sortKey: _sort,
                  desc: _desc,
                  onSort: _sortByColumn,
                  leadingWidth: _tableLeadingWidth,
                  trailingWidth: _tableTrailingWidth,
                  overrides: _colWidths,
                  onResize: _resizeColumn,
                  hiddenKeys: _hiddenCols,
                  onToggleColumn: _toggleColumn,
                  // 与行共用同一份列宽，避免表头与行错位
                  forcedWidths: _listColumnWidths(),
                ),
              ),
              Expanded(child: blankAware),
            ],
          );
    // 常显滚动条（0.3.19）。
    //
    // **必须包在列表容器外面**：包在里面（即包 `content`）时，滚动条会画在
    // 列表自身的右缘；历史上列表被 1000dp 限宽居中时，它就跑到了窗口中间
    // （2026-11-29 截图 09）。现在列表已铺满，但这条分层仍然保留——滚动条
    // 归外层管，列表内部不感知滚动条占位，以后再加限宽也不会重现那个问题。
    //
    // 用同一个 [_scrollController]：Scrollbar 自己不去找 ScrollPosition，
    // 它认的是 controller 上挂着的那个，换一个就变成「拖不动」。
    //
    // ## 为什么要关掉 Flutter 自带的滚动条（0.3.25）
    //
    // 用户 2026-12-01 截图反馈「鼠标滚轮上下滚动的时候出现两个滚动条」，并圈
    // 出列表右缘那两条并排的竖条。
    //
    // 根因：**Flutter 在 Windows / macOS / Linux 下会自动给竖直列表套一层
    // Scrollbar**（见 `material/app.dart` 的 `MaterialScrollBehavior
    // .buildScrollbar`：`case TargetPlatform.windows: return Scrollbar(...)`），
    // 而这里又手动包了一层 —— 两层同时画，就是两条。
    //
    // 探针实测（test/app 下临时用例，已删）：
    // - 测试默认平台 → `Scrollbar` 1 个（不会复现，因为默认平台不是 Windows）
    // - 显式 `platform: TargetPlatform.windows` → **2 个**
    //   （`thumbVisibility=true` 是这层，`thumbVisibility=null` 是 Flutter 那层）
    //
    // 保留这层、关掉自带那层：常显滚动条（`thumbVisibility: true`）是 0.3.19
    // 的用户需求，Flutter 自带那层是「滚动时才出现」的，留着反而多头管。
    final Widget scrollable = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Scrollbar(
        controller: _scrollController,
        thumbVisibility: true,
        child: body,
      ),
    );
    // 右侧常驻详情栏（0.3.24）。
    //
    // **必须包住「表头 + 列表」整块**：只包列表的话，表头仍按全宽铺开，
    // 而列表窄了 300dp，列头与数据行立刻错位 —— 这正是 0.3.20 修过的
    // 「表头与行各算一遍宽度」那类结构性问题，不能重犯。
    //
    // 窗口太窄时自动隐藏：1280 窗口扣掉 300 还剩 980，够用；但用户可能把
    // 窗口拖到很窄，那时侧栏会把列表挤到没法看，所以给一个下限。
    if (!_showDetailPanel) return scrollable;
    return Row(
      children: <Widget>[
        Expanded(child: scrollable),
        DetailSidePanel(
          entry: _currentEntry,
          onEditTags: _editTagsFromPanel,
          onPlay: _playEntry,
          onClassify: (Entry e) {
            final VFile? f = e.file;
            if (f != null) _classifyToArtist(f);
          },
        ),
      ],
    );
  }

  /// 是否显示右侧详情栏。
  ///
  /// 三态优先级（见 [_detailPanelMode]）：
  /// 1. `hide` → 不显示（哪怕窗口很宽）；
  /// 2. `show` → 显示（但**手机与列表模式仍然不显示**：那里根本没有
  ///    侧栏的位置，硬塞会把列表挤没）；
  /// 3. `auto` → 按窗口宽度自动判断（[autoDetailPanel]）。
  bool get _showDetailPanel {
    switch (_detailPanelMode) {
      case 'hide':
        return false;
      case 'show':
        return Repo.isDesktop && _tableMode;
      default:
        return autoDetailPanel;
    }
  }

  /// 是否用表格模式（带表头）。只有桌面开；手机保持原列表。
  ///
  /// 可被 [LibraryPage.tableModeOverride] 覆盖：widget 测试跑在桌面宿主上，
  /// 默认会走表格模式，而很多既有用例断言的是「标题 + 副标题两行」的旧渲染。
  /// 给测试一个显式开关，比让它们跟着表格改更稳（也避免为了迁就测试而
  /// 削弱真实功能）。
  bool get _tableMode => LibraryPage.tableModeOverride ?? Repo.isDesktop;

  /// 表格列定义。`key` 与 `_sort` 的序号一一对应（见 [_sorts]）。
  ///
  /// `flex` 之和 = 100，按窗口宽度等比分配；标题列最宽，其余按内容长度给。
  /// 用户拖拽过某列后，那列改用它保存的像素宽度（见 [_colWidths]）。
  ///
  /// ⚠ **加列时必须同时压 minWidth**：`MoTableLayout.resolve` 第 4 步是
  /// 「先抬到 minWidth，再从最宽的列扣」，扣到所有列都到下限就**接受溢出**。
  /// 所以 minWidth 之和是硬底线——超了窗口就横向溢出。
  ///
  /// 2026-12-10 实测：加入「时长」列后九列 minWidth 之和 = 698，而测试/窄窗口
  /// 的表头可用宽是 685，`RenderFlex overflowed by 13 pixels`（数字精确对上）。
  /// 故本版把各列下限整体收紧到 **658**（留 27px 余量），
  /// 新增 `test/app/mo_table_header_minwidth_test.dart` 钉住这条不变量。
  static const List<MoTableColumn> _tableColumns = LibraryPage.desktopColumns;

  /// 用户拖拽后的列宽（像素）。键为列 key，值为宽度。
  ///
  /// 持久化到设置（`col_w:<key>`），重启后保持。空 = 全部按 flex 分。
  final Map<int, double> _colWidths = <int, double>{};

  /// 被隐藏的列 key（右键表头勾选）。
  ///
  /// 持久化为 `col_hidden` = 逗号分隔的 key 列表。至少保留一列：
  /// 全隐藏后表头空掉，用户没法再勾回来。
  final Set<int> _hiddenCols = <int>{};

  /// 当前可见的列（按显隐过滤后的 [ _tableColumns ]）。
  List<MoTableColumn> get _visibleColumns =>
      _tableColumns.where((MoTableColumn c) => !_hiddenCols.contains(c.key)).toList();

  /// 列表里每一行能拿到的可用宽度。
  ///
  /// 桌面端列表铺满窗口宽、左右各留 [_desktopPagePad]，所以行的可用宽度
  /// 是 `窗口宽 − 2 × 页边距`。**这个 32 必须扣**：不扣的话列宽合计会比
  /// 实际可摆放的宽度多 32，末列被挤出右边界、表头与行又对不上。
  ///
  /// 表头用的是同一个函数，所以两边输入一致。
  ///
  /// **右侧详情栏（0.3.24）占掉的宽度也必须扣**：不扣的话列宽按全宽算出
  /// 来，而实际可摆放少了 300，整行溢出正好 300 像素（实测报
  /// `RenderFlex overflowed by 300 pixels`）。这条与上面那 32 是同一类错误
  /// ——「算宽度的地方不知道旁边还站着东西」。
  double _listAvailableWidth() {
    final double w = MediaQuery.maybeOf(context)?.size.width ?? 0;
    if (!Repo.isDesktop) return w;
    double inner = w - _desktopPagePad * 2;
    if (_showDetailPanel) inner -= DetailSidePanel.kDetailPanelWidth;
    return inner > 0 ? inner : 0;
  }

  /// 当前这一行的横向几何（唯一真源，见 `app/row_geometry.dart`）。
  ///
  /// 表头要的 `leadingWidth` / `trailingWidth`、列宽解算要扣的 `chrome`
  /// **全部从这里取**，不允许在本文件另写一份 32/9/10 之类的数字。
  /// 三处各算各的正是 2026-11-30「上下分界错位 + 左右边框未对齐」的根因。
  MoRowGeometry get _rowGeom {
    final double ts =
        (MediaQuery.maybeOf(context)?.textScaler.scale(100) ?? 100) / 100;
    return MoRowGeometry.of(
      compact: _compact,
      textScale: ts,
      selectionMode: _selectMode,
    );
  }

  /// 行内单元格用的像素宽度（与表头同一份解算结果）。
  ///
  /// 可用宽度 = 列区总宽 − 整行非列区宽度（`chrome` = 左内边距 + 封面 +
  /// 间距 + 勾选框 + 右内边距）。
  ///
  /// **不再是「行算一遍、表头算一遍，取较小值」**：那种写法只能让两边「都不
  /// 溢出」，却让两边的右缘差出 10dp。现在表头通过 `leadingWidth` +
  /// `trailingWidth` 让出**同样多**的两侧宽度，两边列区宽度天然相等。
  List<double> _listColumnWidths() {
    final double avail = _listAvailableWidth() - _rowGeom.chrome;
    return MoTableLayout.resolve(
      columns: _visibleColumns,
      available: avail,
      overrides: _colWidths,
    ).widths;
  }

  /// 拖动某列右缘：记录新宽度并落盘。
  ///
  /// **关键：第一次拖拽前先把「当前所有列的宽度」整体固化进 [_colWidths]。**
  ///
  /// 为什么：`MoTableLayout.resolve` 的规则是「总宽减去已固定列宽，其余按 flex
  /// 分」。若只把被拖的那列写进 overrides，剩余宽度变小，**其余所有列都会按
  /// 比例一起缩** —— 这正是用户 2026-11-30 反馈的「拖一列，别的列也在变」。
  ///
  /// 固化成像素后所有列都有显式值，`flexed` 为空，就不存在「按比例重分」；
  /// 拖拽只在相邻两列之间对冲（见 `MoTableHeader._dragSplit`）。
  void _resizeColumn(int key, double width) {
    setState(() {
      // 首次拖拽：把当前解算结果整体固化，之后各列互不牵连
      if (_colWidths.isEmpty) {
        final List<double> now = _listColumnWidths();
        final List<MoTableColumn> cols = _visibleColumns;
        for (int i = 0; i < cols.length && i < now.length; i++) {
          _colWidths[cols[i].key] = now[i];
        }
      }
      _colWidths[key] = width;
    });
    _persistColWidths();
  }

  Timer? _colWidthPersist;

  void _persistColWidths() {
    _colWidthPersist?.cancel();
    _colWidthPersist = Timer(const Duration(milliseconds: 400), () {
      for (final MapEntry<int, double> e in _colWidths.entries) {
        Repo.instance.setSetting('col_w:${e.key}', e.value);
      }
    });
  }

  /// 切换某列显隐。
  void _toggleColumn(int key) {
    setState(() {
      if (!_hiddenCols.remove(key)) {
        // 至少留一列：不让用户把最后一条可见列也关掉
        if (_visibleColumns.length <= 1) return;
        _hiddenCols.add(key);
      }
    });
    Repo.instance.setSetting('col_hidden', _hiddenCols.join(','));
  }

  /// 表头左侧让出的宽度 = 行内列区起点。取自共用几何，不另算。
  double get _tableLeadingWidth => _rowGeom.leading;

  /// 表头右侧让出的宽度 = 行右内边距。取自共用几何，不另算。
  ///
  /// **必须有这一项**：表头以前只让左侧，右边一直铺到限宽边界（1000），
  /// 而行内容右缘停在 990 —— 于是表头比行宽出 10dp，末列右侧出现一条
  /// 悬空的边框，也就是用户看到的「左右未对齐边框」。
  double get _tableTrailingWidth => _rowGeom.trailing;

  /// 点列头排序：点同一列切换升/降序，换列则从升序开始。
  void _sortByColumn(int key) {
    setState(() {
      if (_sort == key) {
        _desc = !_desc;
      } else {
        _sort = key;
        _desc = false;
      }
    });
    Repo.instance.setSetting('sort_key', _sort);
    Repo.instance.setSetting('sort_desc', _desc);
    _applyFilter();
  }

  Widget _row(Entry e) {
    final bool selected = _selected.contains(e.docId);
    final int rowIndex = _shown.indexOf(e);
    // 桌面键盘的「当前项」：画一圈焦点框，让用户看得见键盘光标在哪。
    // 与「选中」分开——Windows 里 ↓ 只移动光标，不改变选择。
    final bool current = Repo.isDesktop && rowIndex == _current;
    // 固定行高：与 ListView.itemExtent 一致。SongRow 自己渲染约 60dp，
    // 但封面异步回来前后的高度必须一样，拖选按行高反查才准。
    final Widget row = SizedBox(
      height: _rowExtent,
      child: _CoverRow(
        entry: e,
        terms: _terms,
        selected: selected,
        selectMode: _selectMode,
        paused: _scrolling,
        compact: _compact,
        table: _tableMode,
        // 表格列宽：与表头用同一份解算结果，否则行与表头会错位
        colWidths: _tableMode ? _listColumnWidths() : null,
        columns: _tableMode ? _visibleColumns : const <MoTableColumn>[],
        onDesktopTap: (bool ctrl, bool shift) {
          // 点一行同时把键盘光标也移过去：键盘与鼠标不该各指一行。
          _current = rowIndex;
          _onRowTapDesktop(e, rowIndex, ctrl: ctrl, shift: shift);
        },
        // 桌面端「按下即选中」：InkWell 的 onTap 会被双击判定延迟 300ms
        // （实测：0ms/100ms 都不触发，350ms 才触发），点一行要等三分之一秒
        // 才高亮，手感明显迟钝。Listener 不参与手势竞技场，按下瞬间就响应。
        //
        // 只处理「不按修饰键」的普通左键：带 Ctrl/Shift 时交给 onDesktopTap，
        // 否则会在多选状态下先清掉用户已经选好的一片。
        //
        // **多选态例外**（2026-12-09 修）：已经进入多选时，普通左键应该是
        // 「加选 / 减选这一行」，不能走 `_selectOnly` 把已选的全清掉——
        // 否则用户在桌面端长按进多选后，点第二行会把第一行取消，永远只能选 1 行。
        onPointerDown: Repo.isDesktop
            ? () {
                final HardwareKeyboard kb = HardwareKeyboard.instance;
                if (kb.isControlPressed || kb.isShiftPressed) return;
                _current = rowIndex;
                if (_selectMode) {
                  _toggleSelect(e);
                } else {
                  _selectOnly(e, rowIndex);
                }
              }
            : null,
        onPhoneTap: () {
          if (_selectMode) {
            _toggleSelect(e);
          } else {
            _showDetail(e);
          }
        },
        onLongPress: () {
          // 长按 = **进入多选并选中这一行**，桌面与手机同语义。
          //
          // 2026-12-10 用户明确要求：「长按应该是出来多选」。v0.3.30 那轮
          // 为了「安卓端看不到读取参数/转 MP3」把手机端长按改成了弹单首
          // 操作面板（`_showRowActionSheet`），结果长按退不出多选，用户
          // 判定「长按逻辑被改坏了」——功能可达性不该拿掉基础手势来换。
          //
          // 现在回到 v0.3.28 的语义，那两个功能改由「多选后点底栏
          // 【批量操作】」到达（见 `_moreForSelection`，里面已有
          // 读取音频参数 / 转换为 MP3，单首时同样可用）。
          setState(() {
            _selectMode = true;
            _selected.add(e.docId);
            _dragSelecting = true;
          });
        },
        onSecondaryTapUp: Repo.isDesktop
            ? (TapUpDetails d) {
                // 右键也定位光标：之后 F2 / Delete 才作用在「你右键的那一行」。
                setState(() => _current = rowIndex);
                _showRowContextMenu(e, d.globalPosition);
              }
            : null,
        onDoubleTap: Repo.isDesktop ? () => _playEntry(e) : null,
        // 交替行底色：只在表格模式下按行号奇偶给。手机端不启用。
        zebra: _tableMode && rowIndex.isOdd,
        // 键盘当前项：与单击选中用同一个蓝底（用户 2026-12-01 要求统一）。
        // 底色必须在 SongRow 内部画——它自己有不透明背景，外面套一层会被盖住。
        rowCurrent: current,
      ),
    );
    // ── 当前项不再额外画描边（2026-12-01 用户第三次反馈后彻底统一）──
    //
    // 演进过程（三次反馈，每次都在缩小差异）：
    // ① 最初：当前项只画 1.2px 边框、无底色 → 落在深色条纹上看不见
    // ② 上一轮：当前项也铺蓝底 + 保留描边 → 用户仍说「两个选中」
    // ③ 本轮：**状态合并**（移动当前项 = 移动选中），描边也去掉
    //
    // 为什么描边必须去掉：状态合并后，`current` 与 `selected` 永远指向
    // 同一行，再画一圈描边就变成「同一行上有两种标记」，视觉上仍是
    // 「两个东西」。用户要的是**完全统一**，所以只保留一个蓝底。
    //
    // 底色由 SongRow 内部的 `selected || rowCurrent` 统一画（见 ui_kit），
    // 这里不再叠加任何装饰。
    return row;
  }

  /// 桌面端行点击：普通点击 = **只选中**，Ctrl+点击 = 切换选中（自动进
  /// 多选态），Shift+点击 = 从锚点行到本行范围全选。锚点随每次点击更新。
  ///
  /// **普通单击不弹详情窗口**（2026-11-30 用户实测反馈：「桌面版单击不应该
  /// 出现这个窗口」）。这是 Windows 的通用语义——
  ///
  /// | 操作 | Windows 资源管理器 | 本应用 |
  /// |---|---|---|
  /// | 单击 | 选中这一行 | 选中 + 移动键盘光标 |
  /// | 双击 | 打开 / 播放 | 播放（[onDoubleTap] → [_playEntry]） |
  /// | 右键 | 上下文菜单 | 十项菜单 |
  /// | Enter | 打开 | `_openCurrent` → 编辑器 |
  /// | F2 | 重命名 | 按标签改名 |
  /// | Del | 删除 | 移出曲库（带确认） |
  ///
  /// 以前这里单击直接 `_showDetail(e)`，是**手机端的语义**（手机上单击
  /// 即"进入"）。搬到桌面后有两个坏处：① 和双击播放抢手势，单击就弹窗
  /// 让双击几乎没法用；② 桌面上想"先选一行看看"却被弹窗挡住。
  ///
  /// 详情窗口仍在，唯一入口是**右键 →「查看详情」**（见 [_showRowContextMenu]）。
  void _onRowTapDesktop(Entry e, int index, {required bool ctrl, required bool shift}) {
    if (ctrl) {
      setState(() {
        _selectMode = true;
        if (!_selected.add(e.docId)) _selected.remove(e.docId);
        _lastTapIndex = index;
      });
      return;
    }
    if (shift && _lastTapIndex >= 0 && _lastTapIndex < _shown.length) {
      final int a = index < _lastTapIndex ? index : _lastTapIndex;
      final int b = index < _lastTapIndex ? _lastTapIndex : index;
      setState(() {
        _selectMode = true;
        for (int i = a; i <= b; i++) {
          _selected.add(_shown[i].docId);
        }
      });
      return;
    }
    // 普通单击：**桌面与手机语义不同**，必须在这里分开。
    //
    // ## 手机端：单击 = 进入详情（v0.3.17 及以前的行为，0.3.26 恢复）
    //
    // 回归原因（2026-12-04 用户真机截图对比发现）：v0.3.21 把这里改成
    // 「只选中」时，本意是**桌面端**的 Windows 语义，但这个函数在手机端
    // 也会被调用 —— `_CoverRow` 的 `onTap` 是
    // `onDesktopTap != null ? ... : onPhoneTap`，而 `onDesktopTap` **无论
    // 桌面还是手机都传了**（见 `_row` 里给 `_CoverRow` 的参数），所以手机端
    // 永远走这条分支、`onPhoneTap` 成了死代码。
    //
    // 结果：安卓上点一首歌只变蓝、不弹详情，而用户装 v0.3.17 时是弹的。
    // 修法：在这里按平台分流，桌面保持「只选中」，手机恢复「弹详情」。
    if (!Repo.isDesktop) {
      _showDetail(e);
      return;
    }
    // 桌面端：只定位「当前项」并选中它。
    //
    // 选中它而不是什么都不做，是为了和 Windows 资源管理器一致：
    // 单击一行，那一行就高亮；按 F2 / Delete 时作用的就是它。
    _selectOnly(e, index);
  }

  /// 「单选这一行」：清掉其它选中，把当前项定位到它。
  ///
  /// 抽出来是因为有**两条入口**都要它：
  /// - [onPointerDown]（按下瞬间，绕过 300ms 双击判定）
  /// - [_onRowTapDesktop] 的普通单击分支（不带修饰键）
  ///
  /// 两条都调同一个实现，避免某一处改了、另一处忘改。
  ///
  /// **不置 `_selectMode`**：多选态只由 Ctrl/Shift 或长按进入。若在此处置
  /// true，行首会冒出复选框、底部弹出批量操作条——那是多选语义，不是单击。
  ///
  /// **同时更新 `_current`**（2026-12-01 合并状态）：单击与键盘当前项必须
  /// 指向同一行，否则点完 A 再按 Tab，B 会亮起来、A 还亮着——就是用户说的
  /// 「同时出现两个选中」。
  void _selectOnly(Entry e, int index) {
    setState(() {
      _lastTapIndex = index;
      _current = index;
      _selected
        ..clear()
        ..add(e.docId);
      _selectMode = false;
    });
  }

  /// 桌面端右键菜单（0.3.19 扩到 10 项，分三组）。
  /// 手机端没有右键，不进这条路。
  ///
  /// 分组口径（照 Windows 资源管理器）：
  /// 1. 播放 / 定位 / 复制路径——「这首在哪、怎么打开」；
  /// 2. 编辑标签 / 批量补标签 / 补封面 / 补歌词——「改这首或这批的内容」；
  /// 3. 加入多选 / 删除文件——「把它挑出来 / 处理掉」。
  ///
  /// 破坏性项（删除）单独放最后并标红，与上面的常用项拉开距离，
  /// 避免鼠标顺着往下滑时误点。
  Future<void> _showRowContextMenu(Entry e, Offset position) async {
    final bool hasFile = e.file != null;
    // 右键的是「已多选的行」时，下面这几项会作用于整批——文案要写出来，
    // 否则用户不知道点了会处理几首（2026-12-09 用户反馈「不能批量」后改）
    final bool batchMode = _selected.contains(e.docId) && _selected.length > 1;
    final String batchSuffix = batchMode ? '（选中的 ${_selected.length} 首）' : '';
    final String? picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
          position.dx, position.dy, position.dx + 1, position.dy + 1),
      items: <PopupMenuEntry<String>>[
        _ctxItem('play', '播放', Icons.play_arrow, shortcut: 'Enter'),
        _ctxItem('detail', '查看详情', Icons.info_outline),
        _ctxItem('reveal', '在资源管理器中显示', Icons.folder_open,
            shortcut: 'Ctrl+Shift+E', enabled: hasFile),
        _ctxItem('copy_path', '复制文件路径', Icons.link,
            shortcut: 'Ctrl+Shift+C', enabled: hasFile),
        const PopupMenuDivider(),
        _ctxItem('edit', '编辑标签…', Icons.edit_outlined, shortcut: 'F2'),
        _ctxItem('batch_tag', '批量补标签…$batchSuffix', Icons.auto_fix_high),
        _ctxItem('batch_cover', '批量补封面…$batchSuffix', Icons.image_outlined),
        _ctxItem('batch_lyrics', '批量补歌词…$batchSuffix', Icons.lyrics_outlined),
        const PopupMenuDivider(),
        _ctxItem('audio_meta', '读取音频参数…$batchSuffix', Icons.graphic_eq,
            enabled: hasFile),
        _ctxItem('convert', '转换为 MP3…$batchSuffix', Icons.swap_horiz,
            enabled: hasFile),
        const PopupMenuDivider(),
        _ctxItem('select', '加入多选', Icons.check_circle_outline),
        _ctxItem('delete', '删除文件…$batchSuffix', Icons.delete_outline,
            shortcut: 'Delete', danger: true, enabled: hasFile),
      ],
    );
    if (picked == null || !mounted) return;
    final VFile? f = e.file;

    /// 这批要处理谁：**已多选且右键的那行在选中集里** → 整批；否则只这一首。
    ///
    /// 为什么这样判断（2026-12-09 用户反馈「不能批量转换」后改）：
    /// 早先版本右键永远只作用于单首，用户在桌面端选了 20 首再右键，
    /// 结果只转了 1 首，得点 20 次。现在沿用 Windows 资源管理器的语义：
    /// 右键选中的一项 = 对整批操作；右键未选中的一项 = 只对它操作。
    List<VFile> targetFiles() {
      final bool inSelection = _selected.contains(e.docId);
      if (inSelection && _selected.length > 1) {
        final List<VFile> out = <VFile>[];
        for (final Entry row in _shown) {
          final VFile? vf = row.file;
          if (vf != null && _selected.contains(row.docId)) out.add(vf);
        }
        if (out.isNotEmpty) return out;
      }
      return f == null ? <VFile>[] : <VFile>[f];
    }

    switch (picked) {
      case 'play':
        await _playEntry(e);
      case 'detail':
        _showDetail(e);
      case 'reveal':
        await _revealEntry(e);
      case 'copy_path':
        await _copyPath(e);
      case 'edit':
        if (f != null) {
          final bool? changed = await EditorPage.show(context, f);
          if (changed == true && mounted) _applyFilter();
        }
      case 'batch_tag':
        await _matchSelectedFor(targetFiles());
      case 'batch_cover':
        if (f != null) _push(CoversPage(files: targetFiles()));
      case 'batch_lyrics':
        if (f != null) _push(LyricsBatchPage(files: targetFiles()));
      case 'audio_meta':
        await _fillAudioMeta(targetFiles());
      case 'convert':
        await _convertToMp3(targetFiles());
      case 'select':
        setState(() {
          _selectMode = true;
          _selected.add(e.docId);
        });
      case 'delete':
        await _deleteSelected(targetFiles());
    }
  }

  /// 右键菜单项：图标 + 文字 + 右侧快捷键提示。
  ///
  /// 用 [PopupMenuItem] 而不是自绘：菜单的定位、键盘导航、Esc 关闭都是
  /// Flutter 自带的，自己画要把这些全重写一遍（对比：菜单栏那层是自己写的，
  /// 因为框架在 Windows 上确实没有菜单栏）。
  PopupMenuItem<String> _ctxItem(
    String value,
    String label,
    IconData icon, {
    String? shortcut,
    bool danger = false,
    bool enabled = true,
  }) {
    final Color fg = danger
        ? const Color(0xFFD13438) // Windows 破坏性操作红
        : MoKit.text(context);
    final Color dim = MoKit.sub(context);
    return PopupMenuItem<String>(
      value: value,
      height: 34,
      enabled: enabled,
      child: Row(
        children: <Widget>[
          Icon(icon, size: 15, color: enabled ? fg : dim.withValues(alpha: 0.5)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: enabled ? fg : dim.withValues(alpha: 0.5),
              ),
            ),
          ),
          if (shortcut != null) ...<Widget>[
            const SizedBox(width: 16),
            Text(
              shortcut,
              style: TextStyle(
                fontSize: 11,
                color: dim.withValues(alpha: enabled ? 0.9 : 0.4),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 在资源管理器中定位并选中这一首。
  ///
  /// 走原生 `SHOpenFolderAndSelectItems`（见 [RevealInExplorer] 的说明：
  /// `explorer /select` 在本机实测不生效）。
  Future<void> _revealEntry(Entry e) async {
    final VFile? f = e.file;
    if (f == null) return;
    final bool ok = await RevealInExplorer.reveal(f.docId);
    if (!ok && mounted) {
      moSnack(context, '打不开资源管理器：文件可能已被移动或删除');
    }
  }

  /// 复制文件的完整路径到剪贴板。
  Future<void> _copyPath(Entry e) async {
    final VFile? f = e.file;
    if (f == null) return;
    await Clipboard.setData(ClipboardData(text: f.docId));
    if (mounted) moSnack(context, '已复制路径');
  }


  /// 播放一首（桌面双击 / 右键菜单共用）。逻辑与详情页「播放」按钮一致。
  Future<void> _playEntry(Entry e) async {
    final VFile? f = e.file;
    final store = Repo.instance.store;
    if (f == null || store == null) return;
    MiniPlayer.instance.lastCover = CoverCache.instance.peek(f);
    await MiniPlayer.instance.play(
      f,
      saf: store is SafFileStore ? store : null,
      openExternal: store.openWithPlayer,
    );
    if (mounted && MiniPlayer.instance.error != null) {
      moSnack(context, MiniPlayer.instance.error!);
      MiniPlayer.instance.clearError();
    }
  }

  /// 手指滑到哪一行就把哪一行勾上（长按进入多选后生效）。
  ///
  /// 0.2.64：从「遍历全表 + 每行 GlobalKey 命中测试」改成 O(1)。
  /// 原理：事件位置是全局坐标，用列表 RenderBox 转成列表内局部 Y，
  /// 加上滚动偏移就是「列表内容 Y」，除以固定行高直接得到行号。
  /// 不再需要给每行发 GlobalKey，也不存在「几千次 findRenderObject 白跑」。
  void _onDragSelectMove(PointerMoveEvent event) {
    if (!_dragSelecting || !_selectMode) return;
    if (_shown.isEmpty) return;
    final RenderBox? listBox =
        _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (listBox == null || !listBox.attached) return;
    final double localY =
        listBox.globalToLocal(event.position).dy + _scrollController.offset;
    if (localY < 0) return;
    final int index = (localY / _rowExtent).floor();
    if (index < 0 || index >= _shown.length) return;
    final Entry e = _shown[index];
    if (!_selected.contains(e.docId)) {
      setState(() => _selected.add(e.docId));
    }
  }

  /// 点击列表空白处 → 清空选择（2026-12-02 用户要求）。
  ///
  /// 「空白」= 最后一行下方那块没有条目的区域（曲目不满一屏时的下半屏）。
  /// 这是资源管理器 / iTunes 的通用习惯：点空白就是「取消选择」。
  ///
  /// ## 为什么用 Listener 而不是 GestureDetector
  ///
  /// 行用 `InkWell` 且同时挂了 `onTap` + `onDoubleTap`。在外面再套一个带
  /// `onTap` 的 GestureDetector 会进入**同一个手势竞技场**，把双击判定拖慢
  /// 甚至吃掉（这正是 0.3.x 反复踩过的坑）。`Listener` 不参与竞技场，
  /// 只旁观指针事件，行的单击 / 双击 / 右键 / 长按一个字都不受影响。
  ///
  /// ## 判定方式：反算行号，而不是看命中路径
  ///
  /// 与 [_onDragSelectMove] 用同一套几何（列表 RenderBox + 滚动偏移 ÷ 行高）。
  /// 行号越界即空白。**不能靠「命中路径里有没有行组件」判断**：InkWell 是
  /// deferToChild，行内的空白缝隙同样会漏到外层，那种判法会误清。
  ///
  /// 只认左键：右键要点出上下文菜单，不能顺手把选择清掉（菜单里的
  /// 「查看详情 / 编辑」正是针对当前选中行的）。
  void _onBlankTap(PointerDownEvent event) {
    if (event.buttons != kPrimaryButton) return;
    if (_selected.isEmpty && _current < 0 && !_selectMode) return;
    final RenderBox? listBox =
        _listKey.currentContext?.findRenderObject() as RenderBox?;
    if (listBox == null || !listBox.attached) return;
    final Offset local = listBox.globalToLocal(event.position);
    // 左右页面内边距（各 16dp）在列表框外，但用户眼里同样是空白 → 直接清。
    if (local.dx < 0 || local.dx >= listBox.size.width) {
      _clearSelection();
      return;
    }
    // 纵向越界（表头上方等）不属于列表区域，交给原主。
    if (local.dy < 0) return;
    final double contentY = local.dy + _scrollController.offset;
    final int index = (contentY / _rowExtent).floor();
    // 落在某一行上 → 什么都不做，让 InkWell 正常处理。
    if (index >= 0 && index < _shown.length) return;
    _clearSelection();
  }

  /// 选中操作条的整体内边距。
  ///
  /// 用户 2026-10-30 要求「向上调整 0.5CM」：加在下内边距上而不是把整条平移
  /// ——白底照样铺到屏幕最底边，条下面不会留出一条灰缝。
  /// 0.2.60：把写死的 32dp 换成「系统导航栏实际高度 + 余量」——部分机型
  /// 三键导航栏比手势条高，写死的值不够，按钮仍会被压掉半截（2026-10-31 实测）。
  /// 桌面端导航栏高度为 0，退化为原来的固定 8dp（+余量），不受影响。
  static const double _selectionBarLift = 4;

  Widget _selectionBar() {
    final double bottomInset = MediaQuery.of(context).padding.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(
          MoKit.pagePad, 8, MoKit.pagePad, 8 + _selectionBarLift + bottomInset),
      color: MoKit.card(context),
      child: Row(
        children: <Widget>[
          Text('已选 ${_selected.length}',
              style: TextStyle(
                  fontSize: MoKit.fsBody,
                  fontWeight: FontWeight.w600,
                  color: MoKit.primary(context))),
          const SizedBox(width: 12),
          TextButton(
            onPressed: () => setState(() {
              if (_selected.length == _shown.length) {
                _selected.clear();
              } else {
                _selected
                  ..clear()
                  ..addAll(_shown.map((Entry e) => e.docId));
              }
            }),
            child: Text(_selected.length == _shown.length ? '取消全选' : '全选'),
          ),
          const Spacer(),
          TextButton(
            onPressed: _clearSelection,
            child: const Text('关闭'),
          ),
          const SizedBox(width: 6),
          // 批量动作统一收进这个面板。
          //
          // 文案从「更多」改成「批量操作」（2026-12-09）：用户反馈安卓端
          // 「没看到对应的选项」——长按进多选后，底栏只有一个含糊的「更多」，
          // 不知道里面有读取音频参数 / 转 MP3。改成明确的入口名。
          MoButton('批量操作', busy: _busy,
              onPressed: _busy ? null : _moreForSelection),
        ],
      ),
    );
  }

  /// 选中后的操作面板（补参数 / 转 MP3 / 补标签封面歌词 / 改名 / 删除等）。
  ///
  /// 这是**手机端**的功能总入口：长按进多选后点底栏【批量操作】。
  /// 2026-12-10 用户要求「长按应该是出来多选」，原先挂在长按上的单首面板
  /// 不再出现，功能全部收到这里——只选中 1 行时，下面每一项就作用在那一首上。
  void _moreForSelection() {
    final List<VFile> files = <VFile>[];
    for (final Entry e in _shown) {
      final VFile? f = e.file;
      if (f != null && _selected.contains(e.docId)) files.add(f);
    }
    if (files.isEmpty) return;
    showMoSheet<void>(
      context,
      // 选中 1 行时说「对选中的 1 首」很别扭，单首直接报歌名范围
      title: files.length == 1 ? '这一首' : '对选中的 ${files.length} 首',
      children: <Widget>[
        MoTile(
          title: '读取音频参数',
          subtitle: '读出时长 / 码率 / 采样率 / 声道，显示到列表的「码率」「采样率」列',
          icon: Icons.graphic_eq,
          onTap: () {
            Navigator.of(context).pop();
            _fillAudioMeta(files);
          },
        ),
        MoTile(
          title: '转换为 MP3',
          subtitle: '输出到原目录，不覆盖原文件；已是 MP3 的自动跳过',
          icon: Icons.swap_horiz,
          onTap: () {
            Navigator.of(context).pop();
            _convertToMp3(files);
          },
        ),
        MoTile(
          title: '批量补标签',
          subtitle: '多源匹配，先预览再写入',
          icon: Icons.auto_fix_high,
          onTap: () {
            Navigator.of(context).pop();
            _matchSelected();
          },
        ),
        MoTile(
          title: '批量补封面',
          subtitle: '多源取图写入内嵌封面',
          icon: Icons.image_outlined,
          onTap: () {
            Navigator.of(context).pop();
            _push(CoversPage(files: files));
          },
        ),
        MoTile(
          title: '批量补歌词',
          subtitle: '五源并发，按打分取最优',
          icon: Icons.lyrics_outlined,
          onTap: () {
            Navigator.of(context).pop();
            _push(LyricsBatchPage(files: files));
          },
        ),
        MoTile(
          title: '清除全部缓存记忆',
          // 副标题必须如实写明范围：实际还清了专辑图缓存，
          // 只说「续跑队列与匹配记忆」会让人以为没动图片。
          subtitle: '清空标签 / 封面 / 歌词的匹配记忆与专辑图缓存，下次全部重新查；不可撤销',
          icon: Icons.refresh,
          onTap: () async {
            // 面板先关，再弹确认框。不先关的话确认框会叠在菜单上面，
            // 关掉确认框后菜单还停在那里，操作路径很别扭。
            Navigator.of(context).pop();
            await _clearMatchMemory();
          },
        ),
        MoTile(
          title: '歌词工具',
          subtitle: '清洗歌词、整体偏移时间轴、查看原词',
          icon: Icons.lyrics_outlined,
          onTap: () {
            Navigator.of(context).pop();
            runLyricsTool(context, files);
          },
        ),
        MoTile(
          title: '批量改标签',
          subtitle: '统一设专辑 / 流派 / 年份等，可重排音轨号',
          icon: Icons.edit_note_outlined,
          onTap: () {
            Navigator.of(context).pop();
            runBatchEdit(context, files);
          },
        ),
        MoTile(
          title: '删除全部封面、标签、歌词',
          subtitle: '清空选中文件的封面、标签与歌词（含同名 .lrc），先预览再删',
          icon: Icons.layers_clear_outlined,
          danger: true,
          onTap: () {
            Navigator.of(context).pop();
            runClearAllTags(context, files);
          },
        ),
        MoTile(
          title: '标签转简体',
          subtitle: '把标题 / 歌手 / 专辑等字段里的繁体统一转成简体，先预览再写',
          icon: Icons.translate,
          onTap: () {
            Navigator.of(context).pop();
            runConvertTagsToSimplified(context, files);
          },
        ),
        MoTile(
          title: '按标签改名',
          subtitle: '用标签里的歌名 / 艺人拼文件名，先出计划再动手',
          icon: Icons.drive_file_rename_outline,
          onTap: () {
            Navigator.of(context).pop();
            runRenameFlow(context, files);
          },
        ),
        MoTile(
          title: '删除选中的文件',
          subtitle: '不可撤销，删前会再确认一次',
          icon: Icons.delete_outline,
          danger: true,
          onTap: () {
            Navigator.of(context).pop();
            _deleteSelected(files);
          },
        ),
      ],
    );
  }

  /// 等 [seconds] 秒，每秒检查一次是否被停止；暂停时原地等。
  Future<void> _sleepInterruptible(int seconds, TaskControl? control) async {
    for (int i = 0; i < seconds; i++) {
      if (control?.isCancelled() ?? false) return;
      while (control != null && control.isPaused() && !control.isCancelled()) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  void _push(Widget page) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (BuildContext _) => page),
    );
  }

  /// 排序菜单：贴在左上角排序按钮下方展开，宽高都不超过屏幕一半。
  ///
  /// 原来是一个从底部升起的整屏面板——改个排序要占满整屏，视线还得上下跑。
  Future<void> _showSort() async {
    final RenderBox? box =
        _sortKey.currentContext?.findRenderObject() as RenderBox?;
    final Size screen = MediaQuery.of(context).size;
    final Offset origin =
        box == null ? const Offset(8, 70) : box.localToGlobal(Offset.zero);
    final RelativeRect position = RelativeRect.fromLTRB(
      origin.dx - 8,
      origin.dy + (box?.size.height ?? 40),
      8,
      0,
    );
    final int? picked = await showMenu<int>(
      context: context,
      position: position,
      color: MoKit.card(context),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MoKit.radiusRow)),
      constraints: BoxConstraints(
        // 宽高都不超过屏幕一半：菜单只放七行，不需要整屏
        minWidth: 150,
        maxWidth: screen.width * 0.5,
        maxHeight: screen.height * 0.5,
      ),
      items: <PopupMenuEntry<int>>[
        for (int i = 0; i < _sorts.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 40,
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _sorts[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: MoKit.fsBody,
                        color: _sort == i
                            ? MoKit.primary(context)
                            : MoKit.text(context)),
                  ),
                ),
                if (_sort == i)
                  Icon(_desc ? Icons.arrow_downward : Icons.arrow_upward,
                      size: 14, color: MoKit.primary(context)),
              ],
            ),
          ),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (_sort == picked) {
        _desc = !_desc;
      } else {
        _sort = picked;
        _desc = false;
      }
    });
    Repo.instance.setSetting('sort_key', _sort);
    Repo.instance.setSetting('sort_desc', _desc);
    _applyFilter();
  }

  /// 侧栏「编辑标签」：打开编辑器，回来若改过就刷新列表。
  ///
  /// 与弹窗版 `_showDetail` 里的同名按钮逻辑一致；抽出来是因为侧栏没有
  /// `BuildContext` 的 pop 语义，直接复用会多一层无用的 Navigator 调用。
  Future<void> _editTagsFromPanel(Entry e) async {
    final VFile? f = e.file;
    if (f == null) return;
    final bool? changed = await EditorPage.show(context, f);
    if (changed == true && mounted) _applyFilter();
  }

  void _showDetail(Entry e) {
    showMoSheet<void>(
      context,
      title: e.displayTitle(),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: MoKit.pagePad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _kv('歌手', e.artist),
              _kv('专辑', e.album),
              _kv('年份', e.year),
              _kv('流派', e.genre),
              _kv('文件', e.name),
              _kv('路径', e.relPath),
              _kv('大小', '${(e.size / 1024 / 1024).toStringAsFixed(2)} MB'),
              _kv('封面', e.hasCover ? '有' : '无'),
              _kv('歌词', e.hasLyrics ? '有' : '无'),
            ],
          ),
        ),
      ],
      // 固定底栏：信息再多也不用滚到底才能操作
      footer: Builder(
        builder: (BuildContext fctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(
              width: double.infinity,
              child: MoButton('编辑标签', icon: Icons.edit_outlined, onPressed: () async {
                final VFile? f = e.file;
                if (f == null) return;
                Navigator.of(fctx).pop();
                final bool? changed = await EditorPage.show(context, f);
                if (changed == true && mounted) _applyFilter();
              }),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: MoButton('播放', primary: false,
                  icon: Icons.play_arrow_outlined,
                  onPressed: () async {
                    final VFile? f = e.file;
                    if (f == null) return;
                    final store = Repo.instance.store;
                    if (store == null) return;
                    Navigator.of(fctx).pop();
                    // 通知栏媒体卡要显示封面：先把已缓存的小图带上
                    MiniPlayer.instance.lastCover =
                        CoverCache.instance.peek(f);
                    // 安卓：应用内迷你播放条；桌面：系统默认播放器
                    await MiniPlayer.instance.play(
                      f,
                      saf: store is SafFileStore ? store : null,
                      openExternal: store.openWithPlayer,
                    );
                    if (mounted && MiniPlayer.instance.error != null) {
                      moSnack(context, MiniPlayer.instance.error!);
                      MiniPlayer.instance.clearError();
                    }
                  }),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: MoButton('归类到歌手目录', primary: false,
                  icon: Icons.drive_file_move_outline,
                  onPressed: () async {
                final VFile? f = e.file;
                if (f == null) return;
                Navigator.of(fctx).pop();
                await _classifyToArtist(f);
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 56,
            child: Text(k, style: TextStyle(fontSize: MoKit.fsCaption, color: MoKit.sub(context))),
          ),
          Expanded(
            child: Text(v.isEmpty ? '（空）' : v,
                style: TextStyle(fontSize: MoKit.fsBody, color: MoKit.text(context))),
          ),
        ],
      ),
    );
  }
}

/// 一行曲目：封面异步加载 + 标题/副标题 + 时长。
class _CoverRow extends StatefulWidget {
  const _CoverRow({
    required this.entry,
    this.terms = const <String>[],
    required this.selected,
    required this.selectMode,
    required this.onPhoneTap,
    this.onDesktopTap,
    this.onPointerDown,
    this.zebra = false,
    this.rowCurrent = false,
    required this.onLongPress,
    this.onSecondaryTapUp,
    this.onDoubleTap,
    this.paused = false,
    this.compact = false,
    this.table = false,
    this.colWidths,
    this.columns = const <MoTableColumn>[],
  });

  final Entry entry;
  /// 检索命中词（高亮用）。
  final List<String> terms;
  final bool selected;
  final bool selectMode;
  /// 手机端点击（无修饰键概念）：进详情或多选切换。
  final VoidCallback onPhoneTap;
  /// 桌面端点击（0.3.7）：回调带 Ctrl/Shift 修饰键状态；null = 走手机路径。
  final void Function(bool ctrl, bool shift)? onDesktopTap;

  /// 桌面端「指针按下」（绕过双击判定的 300ms 延迟，见 `SongRow.onPointerDown`）。
  /// null = 不启用（手机端）。
  final VoidCallback? onPointerDown;

  /// 交替行底色（斑马纹）：表格模式下偶数行为 true，手机端 false。
  final bool zebra;

  /// 键盘「当前项」：与单击选中同一个蓝底（用户 2026-12-01 要求统一）。
  final bool rowCurrent;
  final VoidCallback onLongPress;
  /// 右键弹菜单（桌面端）；null = 无此行为（手机端）。
  final void Function(TapUpDetails details)? onSecondaryTapUp;
  /// 双击播放（桌面端）；null = 无此行为（手机端）。
  final VoidCallback? onDoubleTap;
  /// 列表正在滚动：先不读封面，等停下再补。
  final bool paused;
  /// 紧凑密度（桌面端 0.3.9）：透传给 SongRow。
  final bool compact;

  /// 表格模式（Windows）：按列渲染，而不是「标题 + 副标题」两行。
  final bool table;

  /// 表格每列的像素宽度（与表头同一份解算结果）。
  ///
  /// null = 还没解算出来（非表格模式 / 首帧），此时按 flex 均分兜底，
  /// 保证不会渲染成 0 宽。
  final List<double>? colWidths;

  /// 当前可见的列定义（与 [colWidths] 一一对应）。
  ///
  /// 列显隐后可见列会变少，行内容必须跟着变——否则会出现「表头三列、
  /// 行里六列」的错位。
  final List<MoTableColumn> columns;

  @override
  State<_CoverRow> createState() => _CoverRowState();
}

class _CoverRowState extends State<_CoverRow> {
  Uint8List? _cover;

  /// 0.2.100 探针：区分「行没拿到数据」和「拿到数据但显示不出来」。
  static int _rowInitHit = 0;
  static int _rowInitMiss = 0;
  static bool _rowProbeLogged = false;

  static void _probeRow(bool hit) {
    if (hit) {
      _rowInitHit++;
    } else {
      _rowInitMiss++;
    }
    if (!_rowProbeLogged && (_rowInitHit + _rowInitMiss) >= 30) {
      _rowProbeLogged = true;
      Log.info('[CoverRow] 前 ${_rowInitHit + _rowInitMiss} 行：'
          'initState 命中缓存 $_rowInitHit 次，未命中 $_rowInitMiss 次；'
          '${CoverBox.decodeErrorSummary()}');
    }
  }

  @override
  void initState() {
    super.initState();
    // 先同步取一次内存缓存：列表行被回收后重建很频繁（addAutomaticKeepAlives
    // 关闭 + 离屏即销毁），以前这里只能等 _load() 的异步结果，于是每翻到
    // 新位置都先闪一帧空占位。内存命中就直接有图，一帧都不闪。
    _cover = CoverCache.instance.peek(widget.entry.file ?? _never);
    _probeRow(_cover != null);
    _load();
  }

  /// 只用于 peek 的空对象（file 为 null 时必然不命中）。
  static final VFile _never = VFile(docId: '', name: '');

  @override
  void didUpdateWidget(covariant _CoverRow old) {
    super.didUpdateWidget(old);
    // 同一行的文件换了（重扫后 docId 不变但内容变了）：重新取封面
    if (old.entry.file?.docId != widget.entry.file?.docId) {
      _cover = CoverCache.instance.peek(widget.entry.file ?? _never);
      _load();
      return;
    }
    // 滚动结束：滚动中只走了便宜路径，这里补读文件头（0.2.90）
    if (old.paused && !widget.paused && _cover == null) _load();
  }

  Future<void> _load() async {
    final file = widget.entry.file;
    if (file == null) return;
    // 0.2.89：滚动中不再暂停加载——之前 paused 时直接 return，导致滚动经过的
    // 行全是空白，停下才开跑（用户感知就是「翻到哪加载到哪」）。现在内存里有
    // 就立刻显示，没有就照常异步补（有并发闸门，不会打爆 IO）。
    final Uint8List? hit = CoverCache.instance.peek(file);
    if (hit != null) {
      // 已有内存缓存：只在还没显示时才 setState（initState 已经同步取过一次）
      if (_cover != hit) setState(() => _cover = hit);
      return;
    }
    Uint8List? art;
    if (!CoverCache.instance.knownMiss(file)) {
      // 滚动中只走便宜路径（内存 + 磁盘小图）；滑停后 widget.paused 变 false，
      // 页面会重建这些行，那时再补读文件头（0.2.90）。
      art = await CoverCache.instance.load(file, allowExpensive: !widget.paused);
    }
    // 自己没有封面 → 找旁边的同名图片 → 再找专辑目录里的 cover.jpg
    // 0.2.88：这两步的结果也写回统一内存缓存——不然每行重建都要重查一遍
    // （旁挂缓存有 5 分钟 TTL、300 条上限，翻几屏就被挤掉了）。
    final FileStore? store = Repo.instance.store;
    if (art == null && store != null) {
      try {
        art = await SidecarCover.find(store, file);
      } catch (_) {
        art = null;
      }
    }
    if (art == null && store != null) {
      final String? parentId = file.parentId;
      if (parentId != null && parentId.isNotEmpty) {
        try {
          art = await FolderCover.find(
              store, VFile(docId: parentId, name: parentId, dir: true));
        } catch (_) {
          art = null;
        }
      }
    }
    if (art != null) {
      // 统一进内存缓存（已是缩图；旁挂缓存里的也保证是缩过的或可缩）
      CoverCache.instance.put(file, art);
      // 0.2.98：**旁挂封面（同名图 / 目录 cover.jpg）也要写进打包存储**。
      // 真机日志证实这是「重启后空白、慢滑一遍才恢复」的根因：
      // 这条兜底链以前只进内存，重启就丢，于是每次都得重新走一遍。
      unawaited(CoverThumbCache.instance.encodeSmall(art).then(
        (Uint8List? small) {
          if (small != null) CoverPackStore.instance.put(file, small);
        },
        onError: (Object _) {},
      ));
    }
    if (mounted && art != null) setState(() => _cover = art);
  }

  @override
  Widget build(BuildContext context) {
    final Entry e = widget.entry;
    final String sub = e.displaySub().isEmpty ? '未知歌手' : e.displaySub();
    return SongRow(
      title: e.displayTitle(),
      subtitle: sub,
      terms: widget.terms,
      cover: _cover,
      selected: widget.selected,
      selectionMode: widget.selectMode,
      highlight: !e.metaLoaded,
      // 表格模式（Windows）：按列给单元格，行高更矮、信息一屏更多。
      cells: widget.table ? _tableCells(context, e) : null,
      onTap: widget.onDesktopTap != null
          // 桌面端：把修饰键状态带回页面层（HardwareKeyboard 读当前按下状态）
          ? () => widget.onDesktopTap!(
              HardwareKeyboard.instance.isControlPressed,
              HardwareKeyboard.instance.isShiftPressed)
          : widget.onPhoneTap,
      onLongPress: widget.onLongPress,
      onPointerDown: widget.onPointerDown,
      zebra: widget.zebra,
      rowCurrent: widget.rowCurrent,
      onSecondaryTapUp: widget.onSecondaryTapUp,
      onDoubleTap: widget.onDoubleTap,
      compact: widget.compact,
      // 手机端右侧信息：文件大小 / 时长 / 音频参数。
      //
      // 2026-12-10 用户要求「要在目录页面右侧显示：文件大小、时长、参数」。
      //
      // 为什么手机端原来什么都没有：表格模式下信息全在「列」里（`cells`），
      // 而 `_tableMode = Repo.isDesktop` —— 手机端不走表格，`cells` 恒为
      // null，只剩一个「词」字。所以新加的码率/采样率两列在安卓上**永远
      // 看不到**，这也解释了用户反馈「安卓读取到的音频参数也看不到」。
      //
      // 这里给手机端一个两行信息块：
      //   第一行：大小 + 时长（这两个不依赖 FFprobe，扫描/播放就有）
      //   第二行：音频参数（码率 · 采样率 · 声道），没读到时整行不显示
      // 表格模式下 `trailing` 会被 SongRow 丢弃（见 ui_kit.dart:800），
      // 所以不会与列区冲突。
      trailing: _phoneTrailing(context, e),
    );
  }

  /// 手机端行右侧的信息块（格式 / 大小 / 时长 / 音频参数）。
  ///
  /// 只在非表格模式用；表格模式由列区负责，SongRow 会忽略它。
  ///
  /// ## 2026-12-10 用户反馈「右侧数据显示不完整」的两处根因
  ///
  /// 1. **原来第一行就冠了 `if (!e.metaLoaded) return null`** —— 标签还没读到
  ///    时整块返回 null，可「大小 / 时长」根本不依赖标签，于是冷启动那一屏
  ///    右侧是空的。用户看到的就是「数据不完整」。
  /// 2. **限宽 96dp 装不下参数行**。`192kbps · 44.1kHz · 立体声` 约 21 个
  ///    半角字符，96dp 下必然触发 ellipsis，末尾的「立体声」被吃掉。
  ///
  /// 改法：大小 / 时长与 `metaLoaded` 解耦（有就显示）；限宽按屏幕宽度算
  /// （窄屏 40%、封顶 150dp），保证参数行能完整放下；仍保留 ellipsis 兜底，
  /// 避免超长文本把标题挤没。
  ///
  /// ## 2026-12-11 用户要求「每一行增加文件格式显示」
  ///
  /// 加**第一行最前面**（`MP3 · 1.5 MB · 1:05`），不新增整行、不挤参数行：
  /// - 安卓行高只有 60dp，已有「大小·时长」「参数」「词」三行，再加一行会挤；
  /// - 格式是**不需要联网、不需要读标签**就能知道的（来自扩展名），
  ///   放在第一行与「大小/时长」同属「一眼可见的文件属性」，语义也一致；
  /// - 取值口径与桌面端「格式」列**完全一致**（`e.ext()` 去点转大写），
  ///   见 `_tableCells` 里 key=7 那一格。
  Widget? _phoneTrailing(BuildContext context, Entry e) {
    final Color dim = MoKit.sub(context);
    // 第一行：格式 + 大小 + 时长。
    //
    // 三者都不依赖标签/联网：格式来自扩展名、大小来自目录项、时长来自扫描。
    // 所以整行不受 `metaLoaded` 影响——冷启动那一屏也能看到格式。
    final String fmt = _fmtFormat(e);
    final List<String> line1 = <String>[
      if (fmt.isNotEmpty) fmt,
      if (e.size > 0) _fmtSize(e.size),
      if (e.durationMs > 0) _fmtDuration(e.durationMs),
    ];
    // 参数行：只在真的读到参数时才显示（避免一屏「—」）
    final String params = _fmtAudioParams(e);
    if (line1.isEmpty && params.isEmpty && !e.hasLyrics) return null;
    // 限宽：窄屏取屏宽 40%（360dp → 144dp），封顶 150dp，下限 96dp。
    // 参数行 `192kbps · 44.1kHz · 立体声` 在这种宽度下能整行放下。
    //
    // 加了格式后第一行变成 `MP3 · 1.5 MB · 1:05`（约 19 个半角字符），
    // 与参数行长度相当，仍在 144dp 内；超长的（如 `FLAC · 12.3 MB · 1:02:03`）
    // 由 ellipsis 兜底，不会把标题挤没。
    final double screenW = MediaQuery.maybeOf(context)?.size.width ?? 360;
    final double maxW = (screenW * 0.4).clamp(96.0, 150.0);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxW),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          if (line1.isNotEmpty)
            Text(
              line1.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                  fontSize: widget.compact ? 10 : MoKit.fsCaption,
                  color: dim),
            ),
          if (params.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                params,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontSize: widget.compact ? 9 : MoKit.fsCaption - 1,
                    color: dim),
              ),
            ),
          if (e.hasLyrics)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('词',
                  style: TextStyle(
                      fontSize: widget.compact ? 10 : MoKit.fsCaption,
                      color: dim)),
            ),
        ],
      ),
    );
  }

  /// 文件格式（扩展名大写）：`MP3` / `FLAC` / `M4A`。
  ///
  /// **与桌面端「格式」列同一口径**：`e.ext()` 去点转大写，见 `_tableCells`
  /// 里 key=7 那一格。两处各写一套格式化迟早不一致（一处 `mp3`、一处 `MP3`），
  /// 所以口径写在这一处，桌面列与手机行都从这里取语义。
  ///
  /// 取不到扩展名时返回空串（调用方据此不显示，不占位「—」——
  /// 手机端位置紧张，一个「—」比省略更浪费）。
  static String _fmtFormat(Entry e) {
    final String ext = e.ext();
    if (ext.isEmpty || ext == '.') return '';
    return ext.replaceFirst('.', '').toUpperCase();
  }

  /// 音频参数的单行摘要：`192kbps · 44.1k · 立体声`。
  ///
  /// 空的部分自动省略；全空返回空串（调用方据此不渲染这一行）。
  /// 编码名不放进手机端（位置太窄），桌面端表格的「格式」列有显示。
  static String _fmtAudioParams(Entry e) {
    final List<String> parts = <String>[
      if (e.bitrateKbps > 0) '${e.bitrateKbps}kbps',
      if (e.sampleRate > 0) _fmtSampleRate(e.sampleRate).replaceAll(' ', ''),
      if (e.channels > 0)
        e.channels == 1
            ? '单声道'
            : (e.channels == 2 ? '立体声' : '${e.channels}声道'),
    ];
    return parts.join(' · ');
  }

  /// 毫秒 → `4:35` 或 `1:02:03`。
  static String _fmtDuration(int ms) {
    if (ms <= 0) return '';
    final int totalSec = ms ~/ 1000;
    final int h = totalSec ~/ 3600;
    final int m = (totalSec % 3600) ~/ 60;
    final int s = totalSec % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  /// 组装表格一行的单元格。
  ///
  /// 顺序必须与 `_visibleColumns` 一致（表头也按它渲染）。宽度取
  /// [colWidths]——与表头同一份解算结果，所以拖拽列宽时行与表头一起变，
  /// 不会错位。
  List<Widget> _tableCells(BuildContext context, Entry e) {
    final Color text = MoKit.text(context);
    final Color dim = MoKit.sub(context);
    final List<double>? w = widget.colWidths;
    // 兜底：拿不到解算结果时按 flex 比例给一个合理值，绝不渲染 0 宽
    double widthAt(int i, int flex) =>
        (w != null && i < w.length) ? w[i] : (flex * 8.0);

    final List<MoTableColumn> cols = widget.columns;
    // 按列 key 组装内容，这样列显隐后顺序与内容仍然对得上
    final Map<int, Widget> byKey = <int, Widget>{
      1: MoTableCell(
        text: e.displayTitle(),
        width: 0,
        color: e.metaLoaded ? text : dim,
        bold: true,
      ),
      2: MoTableCell(
          text: e.artist.isEmpty ? '—' : e.artist, width: 0, color: text),
      3: MoTableCell(
          text: e.album.isEmpty ? '—' : e.album, width: 0, color: dim),
      7: MoTableCell(
        // **与手机端行右侧的格式同一口径**（都走 `_fmtFormat`）：
        // 两处各写一套 `replaceFirst('.', '').toUpperCase()` 迟早不一致。
        text: _fmtFormat(e),
        width: 0,
        align: TextAlign.center,
        color: dim,
      ),
      // 2026-12-10 新增：时长列。没读到时长显示「—」，
      // 与码率 / 采样率同一口径（0 表示「还没读过」，不是「时长为 0」）。
      10: MoTableCell(
        text: e.durationMs > 0 ? _fmtDuration(e.durationMs) : '—',
        width: 0,
        align: TextAlign.right,
        color: dim,
      ),
      // 码率 / 采样率：还没补参数时显示「—」（不是 0）
      8: MoTableCell(
        text: e.bitrateKbps > 0 ? '${e.bitrateKbps} kbps' : '—',
        width: 0,
        align: TextAlign.right,
        color: dim,
      ),
      9: MoTableCell(
        text: _fmtSampleRate(e.sampleRate),
        width: 0,
        align: TextAlign.right,
        color: dim,
      ),
      4: MoTableCell(
          text: _fmtSize(e.size), width: 0, align: TextAlign.right, color: dim),
      5: MoTableCell(
          text: _fmtDate(e.modified),
          width: 0,
          align: TextAlign.right,
          color: dim),
    };

    final List<Widget> out = <Widget>[];
    for (int i = 0; i < cols.length; i++) {
      final MoTableColumn c = cols[i];
      final Widget? cell = byKey[c.key];
      if (cell == null) continue;
      // 宽度按「这一列在可见列里的下标」取，与表头解算一一对应；
      // 最后一列不画右缘竖线（右边没有下一列，画了会在表格右缘多一条）
      out.add(_withWidth(
        cell,
        widthAt(i, c.flex),
        isLast: i == cols.length - 1,
      ));
    }
    return out;
  }

  /// 给单元格换上真实像素宽度（构造时还不知道，这里统一改）。
  Widget _withWidth(Widget cell, double width, {bool isLast = false}) {
    if (cell is MoTableCell) {
      return MoTableCell(
        text: cell.text,
        width: width,
        align: cell.align,
        color: cell.color,
        bold: cell.bold,
        showRightDivider: !isLast,
      );
    }
    return cell;
  }


  /// 采样率（Hz）→ `44.1 kHz` / `48 kHz`；0 显示「—」。
  static String _fmtSampleRate(int hz) {
    if (hz <= 0) return '—';
    if (hz % 1000 == 0) return '${hz ~/ 1000} kHz';
    return '${(hz / 1000).toStringAsFixed(1)} kHz';
  }

  /// 字节数 → 人读的大小（与资源管理器口径接近）。
  static String _fmtSize(int bytes) {
    if (bytes <= 0) return '—';
    if (bytes < 1024) return '$bytes B';
    final double kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
    final double mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
    return '${(mb / 1024).toStringAsFixed(2)} GB';
  }

  /// 毫秒时间戳 → `yyyy-MM-dd HH:mm`（0 显示 —）。
  static String _fmtDate(int ms) {
    if (ms <= 0) return '—';
    final DateTime d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}';
  }
}

/// 曲库页的**全局**快捷键钩子（Ctrl+F / Ctrl+A）。
///
/// ## 为什么不能只靠 `CallbackShortcuts`（2026-12-01 用户实测）
///
/// `CallbackShortcuts` 的文档写着「If a **descendant** of this widget has
/// focus, and a key is pressed...」——**依赖焦点落在它的后代上**。
///
/// 而本应用有两层 `Focus(autofocus: true)`：
/// - 壳层 `shell.dart` → 绑 Ctrl+O / Ctrl+Z / F5 / Ctrl+,
/// - 曲库页 → 绑 Ctrl+F / Ctrl+A / Esc / ↑↓ / Enter / F2 / Delete
///
/// 两层都要 autofocus 时互相抢，**实测两边会整片失效**：
///
/// | 结构 | 内层 Ctrl+F | 外层 Ctrl+O |
/// |---|---|---|
/// | 只有内层 | ✅ 触发 | — |
/// | 外层 + 内层 | ❌ 不触发 | ❌ 不触发 |
///
/// 用户实测反馈：「Ctrl+A 失效，没反应；Ctrl+F 无反应，多次也没反应」。
///
/// ## 为什么测试一直是绿的（假绿）
///
/// 既有用例 `widget_library_test.dart` 的「Ctrl+F 聚焦搜索框」只 pump 了
/// `LibraryPage`，**没有套壳层**——正好落在上表第一行「只有内层」的场景，
/// 所以它一直通过。**测试环境比真实环境少一层，这就是假绿的来源。**
///
/// ## 现在的做法
///
/// 照抄 `_DesktopKeyHook`（菜单栏 F10 / Alt 键）的成熟方案：
/// `HardwareKeyboard.instance.addHandler` **全局收，焦点在哪都收得到**。
///
/// 只处理 Ctrl+F 与 Ctrl+A；其余键一律 `return false` 放行，不干扰
/// `CallbackShortcuts` 里那些真正依赖焦点的绑定（↑↓ / Enter / F2 等）。
///
/// **输入框里不抢**：焦点在搜索框时，Ctrl+A 应该是「全选文本」，
/// 不该被抢去「全选曲目」——那是 Windows 的通用语义。
class _LibraryShortcutHook extends StatefulWidget {
  const _LibraryShortcutHook({
    required this.onFind,
    required this.onSelectAll,
    required this.child,
  });

  final VoidCallback onFind;
  final VoidCallback onSelectAll;
  final Widget child;

  @override
  State<_LibraryShortcutHook> createState() => _LibraryShortcutHookState();
}

class _LibraryShortcutHookState extends State<_LibraryShortcutHook> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// 焦点是否在一个可编辑文本里（输入框 / 搜索框）。
  ///
  /// 是的话，Ctrl+A 要留给「全选文本」，Ctrl+F 也不该抢（用户正在打字）。
  bool get _focusInTextField {
    final BuildContext? ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    // EditableText 会提供这个状态；找不到就说明不在输入框里
    return ctx.findAncestorStateOfType<EditableTextState>() != null;
  }

  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    if (!HardwareKeyboard.instance.isControlPressed) return false;
    // 带 Shift / Alt 的组合不是我们管的（Ctrl+Shift+A 等留给别人）
    if (HardwareKeyboard.instance.isShiftPressed ||
        HardwareKeyboard.instance.isAltPressed) {
      return false;
    }

    final LogicalKeyboardKey k = e.logicalKey;
    if (k == LogicalKeyboardKey.keyF) {
      // 正在输入框里打字时不抢 Ctrl+F：用户可能想用浏览器的查找语义，
      // 直接跳到搜索框反而打断他。放在外面按才是「我要找歌」。
      if (_focusInTextField) return false;
      widget.onFind();
      return true; // 吞掉，避免再冒泡到别处
    }
    if (k == LogicalKeyboardKey.keyA) {
      // **输入框里绝对不抢**：那里 Ctrl+A 必须全选文本。
      if (_focusInTextField) return false;
      widget.onSelectAll();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 「转换为 MP3」对话框的返回值。
class _ConvertOptions {
  const _ConvertOptions(this.bitrateKbps);
  final int bitrateKbps;
}

/// 「转换为 MP3」对话框：选码率 → 点「开始转换」确认。
///
/// ## 为什么要两步（2026-12-09 用户反馈后改）
///
/// 早先版本点一下码率 chip 就**立即开始转换**，用户指出「没有确认步骤，
/// 不符合操作逻辑」。确实如此：选码率是「调参数」，批量转换是「不可逆动作」，
/// 两者不该由同一个点击触发。
///
/// 现在：点 chip 只改选中态，必须再点「开始转换」才真正执行。
class _ConvertDialog extends StatefulWidget {
  const _ConvertDialog({
    required this.count,
    required this.willConvert,
    required this.willSkip,
  });

  /// 选中的文件总数。
  final int count;

  /// 实际会被转换的数量（排除已是 MP3 的）。
  final int willConvert;

  /// 会被跳过的数量（已是 MP3）。
  final int willSkip;

  @override
  State<_ConvertDialog> createState() => _ConvertDialogState();
}

class _ConvertDialogState extends State<_ConvertDialog> {
  int _bitrate = AudioConvert.defaultBitrate;

  @override
  Widget build(BuildContext context) {
    final Color dim = MoKit.sub(context);
    return AlertDialog(
      title: const Text('转换为 MP3'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 先讲清楚「会发生什么」，这是确认步骤该有的信息
          Text(
            '将把 ${widget.willConvert} 首转成 MP3，'
            '输出到各自原文件所在目录，文件名 = 原名 + .mp3。',
          ),
          if (widget.willSkip > 0) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '另有 ${widget.willSkip} 首已经是 MP3，会自动跳过'
              '（有损转有损每转一次伤一次）。',
              style: TextStyle(fontSize: 12, color: dim),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            '原文件不会被修改或删除。',
            style: TextStyle(fontSize: 12, color: dim),
          ),
          // 2026-12-10 修 H-1：原来只写「原文件不会被修改或删除」，
          // 但没提「同目录已有的同名 mp3 怎么办」。现在默认是自动改名
          // （歌名.mp3 → 歌名 (1).mp3），已有文件一个都不会被覆盖。
          const SizedBox(height: 4),
          Text(
            '若目录里已有同名 mp3，会自动改名为「(1)」「(2)」以免覆盖。',
            style: TextStyle(fontSize: 12, color: dim),
          ),
          const SizedBox(height: 16),
          const Text('码率：'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final int b in AudioConvert.bitrateOptions)
                ChoiceChip(
                  label: Text('$b kbps'),
                  selected: b == _bitrate,
                  // 只改选中态，不触发转换
                  onSelected: (_) => setState(() => _bitrate = b),
                ),
            ],
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        // 没有可转的就不给「开始」，避免点了什么也不发生
        FilledButton(
          onPressed: widget.willConvert <= 0
              ? null
              : () => Navigator.of(context)
                  .pop(_ConvertOptions(_bitrate)),
          child: const Text('开始转换'),
        ),
      ],
    );
  }
}

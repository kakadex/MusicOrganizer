import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'repo.dart';
import 'repo_changes.dart';
import 'theme/font_scale.dart';
import 'theme/theme_controller.dart';
import 'ui_kit.dart';
import 'app_focus.dart';
import 'desktop/desktop_chrome.dart';
import 'desktop/desktop_menu_bar.dart';
import 'desktop/desktop_menus.dart';
import '../core/organize/folder_template.dart';
import '../core/source/endpoints.dart';
import '../core/version.dart';
import '../feature/health/health_page.dart';
import '../feature/history/history_page.dart';
import '../feature/organize/organize_page.dart';
import '../feature/settings/about_page.dart';
import '../feature/settings/data_source_page.dart';
import '../feature/settings/folder_page.dart';
import '../feature/settings/license_page.dart';
import '../core/tx/journal.dart';
import '../platform/drop_channel.dart';
import '../platform/external_open.dart';
import '../platform/mini_player.dart';
import '../platform/play_bar.dart';
import '../platform/task_service.dart';
import '../core/tx/journal_history.dart';
import '../feature/history/undo_flow.dart';
import '../feature/library/library_page.dart';
import '../feature/settings/settings_page.dart';
import '../feature/settings/update_sheet.dart';
import 'silent_update.dart';

/// 主界面骨架：**只有音乐库一页** + 任务条。
///
/// 2026-10-30 改版：去掉底部三项导航。设置收紧成标题栏左上角的齿轮（点开是
/// 独立路由），原「整理」页整体收进设置里（设置 → 整理 → 扫描与整理 / 清理与查重）。
/// 标题「音乐库」居中放在顶部，右侧只留排序。
class MoShell extends StatefulWidget {
  const MoShell({super.key});

  @override
  State<MoShell> createState() => _MoShellState();
}

class _MoShellState extends State<MoShell> {
  bool _booted = false;
  String _bootError = '';

  @override
  void initState() {
    super.initState();
    // 拖放只在桌面生效（其他平台没有对端，注册是空操作）
    DropChannel.listen(_onDrop);
    // 长任务挂通知栏（安卓前台服务），退后台才不会被系统回收
    TaskService.attach();
    // 外部调起：文件管理器里「用本应用打开」音频
    ExternalOpen.listen(_onExternalUri);
    // 应用内迷你播放器：监听原生侧「播完 / 出错」事件 + 通知栏按钮命令
    MiniPlayer.instance.wire();
    MiniPlayer.onCommand = LibraryPageStateGuard.handlePlayerCommand;
    _boot();
  }

  Future<void> _boot() async {
    try {
      await Repo.instance.init();
    } catch (e) {
      _bootError = '$e';
    }
    // 0.2.63：首屏只等 init，不等授权恢复与缓存灌入。
    //
    // 原来的顺序是 init → restoreRoot → restoreLibraryCache 全部 await 完才
    // setState(_booted = true)。而 restoreRoot 在 SAF 通道抖动时自带
    // 300ms + 500ms 两段重试，restoreLibraryCache 还要把整库缓存解码并
    // _rebuildIndex（带歌词的大库这一下就是几百毫秒到几秒）。这段时间用户
    // 只看到「正在准备…」。
    //
    // 现在 init 一完成就放界面出来，授权恢复和缓存灌入丢到后台跑；
    // LibraryPage 会订阅 root / library 域的通知，恢复完成后自己补扫。
    if (mounted) setState(() => _booted = true);
    unawaited(_restore());
    // 启动时就带进来的文件（ACTION_EDIT / ACTION_VIEW）
    _takeInitialIntent();
    // 静默查更新（每天最多一次）：查到新版本就在底栏提示一句，不打断。
    _silentCheck();
  }

  /// 授权恢复 + 缓存灌入：后台跑，失败只记错误条，不挡首屏。
  Future<void> _restore() async {
    try {
      await Repo.instance.restoreRoot();
      await Repo.instance.restoreLibraryCache();
    } catch (e) {
      if (mounted) setState(() => _bootError = '$e');
    }
  }

  Future<void> _takeInitialIntent() async {
    final String? uri = await ExternalOpen.takeInitialIntent();
    if (uri == null || uri.isEmpty || !mounted) return;
    await ExternalOpen.handle(context, uri);
  }

  Future<void> _onExternalUri(String uri) async {
    if (!mounted) return;
    await ExternalOpen.handle(context, uri);
  }

  Future<void> _silentCheck() async {
    final release = await SilentUpdate.checkIfDue();
    if (release == null || !mounted) return;
    moSnack(context, '有新版本 ${release.version}',
        actionLabel: '去看看', onAction: () => UpdateSheet.show(context));
  }

  @override
  Widget build(BuildContext context) {
    if (!_booted) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text('正在准备…',
                  style: TextStyle(fontSize: MoKit.fsCaption, color: MoKit.sub(context))),
            ],
          ),
        ),
      );
    }
    return CallbackShortcuts(
      // 桌面快捷键：与「设置」「整理」里的同名动作走同一套代码，不另开分支
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): _pickRoot,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undoLast,
        const SingleActivator(LogicalKeyboardKey.f5): _rescan,
        // Ctrl+, 打开设置（桌面通用约定）；没有底部导航后就没法用数字键切页了
        const SingleActivator(LogicalKeyboardKey.comma, control: true):
            _openSettings,
      },
      child: Focus(
        autofocus: true,
        child: _scaffold(),
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (BuildContext _) => const SettingsPage()),
    );
  }

  /// 拖放：桌面把文件夹（或文件）拖进来就切到那个目录。
  Future<void> _onDrop(List<String> paths) async {
    final DropResult? r = DropAction.resolve(paths);
    if (r == null) {
      if (mounted) moSnack(context, '这些路径里没有可用的目录');
      return;
    }
    final bool ok = await Repo.instance.useDirectory(r.rootPath);
    if (!mounted) return;
    if (!ok) {
      moSnack(context, '目录不存在：${r.rootPath}');
      return;
    }
    moSnack(context, r.describe());
    await Repo.instance.rescan();
    await Repo.instance.loadMeta();
  }

  Future<void> _pickRoot() async {
    if (await Repo.instance.pickRoot() && mounted) setState(() {});
  }

  Future<void> _rescan() async {
    await Repo.instance.rescan();
    await Repo.instance.loadMeta();
  }

  /// 撤销最近一批（Ctrl+Z）：找不到批次就提示，不静默。
  Future<void> _undoLast() async {
    final Journal? journal = Repo.instance.journal;
    if (journal == null) return;
    final List<JournalBatch> batches = await journal.batches(1);
    if (!mounted) return;
    if (batches.isEmpty) {
      if (mounted) moSnack(context, '没有可撤销的写入记录');
      return;
    }
    final int? n = await undoBatchWithPreview(context, batchId: batches.first.key);
    if (n == null || !mounted) return;
    moSnack(context, n == 0 ? '没有可还原的改动' : '已撤销 $n 处改动');
  }

  Widget _scaffold() {
    final Widget body = Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            if (_bootError.isNotEmpty)
              Container(
                width: double.infinity,
                color: MoKit.err(context).withValues(alpha: 0.10),
                padding: const EdgeInsets.all(10),
                child: Text('初始化失败：$_bootError',
                    style: TextStyle(fontSize: MoKit.fsCaption, color: MoKit.err(context))),
              ),
            // 只有音乐库一页；页面常驻，切设置是独立路由（返回后列表状态不丢）。
            Expanded(
              child: const LibraryPage(),
            ),
            // 迷你播放条（单曲试听）：没在播时是零高度占位
            const PlayBar(),
            const TaskBar(),
          ],
        ),
      ),
    );
    // 桌面（Windows）：套一层菜单栏 + 工具栏 + 状态栏。
    //
    // **安卓不经过这里**：useDesktopChrome 为 false 时 DesktopMenuBar 内部
    // 直接 return child，一个键都不拦、一个像素都不加，渲染路径与改造前一致。
    if (!useDesktopChrome) return body;
    return _withDesktopChrome(body);
  }

  /// 桌面外壳：菜单栏（顶部）+ 工具栏 + 页面 + 状态栏（底部）。
  ///
  /// 菜单项全部复用手上已有的动作（`_pickRoot` / `_rescan` / `_openSettings`
  /// / `_undoLast`），不新开分支——桌面与手机点同一件事走同一套代码。
  ///
  /// 订阅 `RepoDomain.root`：启动时 `_boot()` 只等 `init`，授权恢复在后台
  /// （`_restore()`）跑完才有 `hasRoot`。不订阅的话外壳永远停在首帧的
  /// 「还没有选择曲库目录」，而列表已经刷出 549 首——实测踩到过。
  Widget _withDesktopChrome(Widget body) {
    return ListenableBuilder(
      listenable: Repo.instance.changes.of(<RepoDomain>[RepoDomain.root]),
      builder: (BuildContext context, Widget? _) => _desktopChrome(body),
    );
  }

  Widget _desktopChrome(Widget body) {
    final Repo repo = Repo.instance;
    return DesktopMenuBar(
      items: buildMenus(_menuHost(repo)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 2026-11-29 用户要求：删掉工具栏那一行。
          // 理由：它和菜单栏重复——「选择目录 / 重新扫描 / 设置 / 整理 /
          // 清理查重」这 5 个动作在「文件」「视图」「工具」菜单里都已有同名项，
          // 一屏里出现两遍纯属占地方。功能一个没少，全在菜单里。
          Expanded(child: body),
          DesktopStatusBar(
            left: repo.hasRoot
                ? '曲库：${repo.root?.rootDocId ?? ''}'
                : '还没有选择曲库目录',
            right: '版本 $kAppVersionFull',
          ),
        ],
      ),
    );
  }

  // ---- 六个一级菜单（2026-12-11 重做） ----
  //
  // **菜单结构已移到 `desktop_menus.dart`**：那边是纯函数 `buildMenus(host)`，
  // 只依赖 [MenuHost] 这一组回调，不碰任何全局状态。这样「所有功能都能在
  // 二级菜单点到」这件事可以直接写测试断言（见
  // `test/app/desktop_menu_structure_test.dart`），不用启动整个 App。
  //
  // 这里只负责把「壳层能做的事」打包成 [MenuHost] 交给它。

  /// 菜单项是否可点：当前项存在（来自曲库页注入的 `currentAvailable`）。
  bool _hasCurrent() => LibraryPage.currentAvailable?.call() ?? false;

  /// 菜单项是否可点：有可批量处理的曲目。
  bool _hasBatch() => LibraryPage.batchAvailable?.call() ?? false;

  /// 把壳层的动作打包成 [MenuHost]。
  ///
  /// **每个字段都指向一个既有方法**，不在这里写业务逻辑——菜单点「批量补标签」
  /// 与右键点「批量补标签」最终都落到曲库页的同一个 `_matchFiles`。
  MenuHost _menuHost(Repo repo) {
    return MenuHost(
      hasRoot: () => repo.hasRoot,
      hasCurrent: _hasCurrent,
      hasBatch: _hasBatch,
      themeModeOf: () => repo.themeController?.mode ?? ThemeMode.system,
      fontScaleOf: () => FontScale.instance.scale,
      sortKeyOf: () => LibraryPage.sortKeyOf?.call() ?? 0,
      filterOf: () => LibraryPage.filterOf?.call() ?? 0,
      hiddenColsOf: () => LibraryPage.hiddenColsOf?.call() ?? <int>{},
      detailPanelOf: () => LibraryPage.detailPanelOf?.call() ?? false,
      organizeTemplateOf: _organizeTemplateNow,
      // ---- 文件 ----
      pickRoot: _pickRoot,
      manageFolders: () => _pushPage(const FolderPage()),
      removeRoot: _confirmRemoveRoot,
      rescan: _rescan,
      quit: () => SystemNavigator.pop(),
      playCurrent: () => LibraryPage.onPlayCurrent?.call(),
      revealCurrent: () => LibraryPage.onRevealCurrent?.call(),
      copyPathCurrent: () => LibraryPage.onCopyPathCurrent?.call(),
      // ---- 编辑 ----
      undoLast: _undoLast,
      openHistory: () => _pushPage(const HistoryPage()),
      focusSearch: AppFocus.focusSearch,
      selectAll: () => LibraryPage.onSelectAll?.call(),
      editCurrent: () => LibraryPage.onEditCurrent?.call(),
      batchEdit: () => LibraryPage.onBatchEdit?.call(),
      convertTagsZh: () => LibraryPage.onConvertTagsZh?.call(),
      clearAllTags: () => LibraryPage.onClearAllTags?.call(),
      // ---- 视图 ----
      setThemeMode: (ThemeMode m) => unawaited(_setThemeMode(m)),
      setFontScale: (double v) => unawaited(_setFontScale(v)),
      sortTo: (int key) => LibraryPage.onSortTo?.call(key),
      filterTo: (int index) => LibraryPage.onFilterTo?.call(index),
      toggleColumn: (int key) => LibraryPage.onToggleColumn?.call(key),
      toggleDetailPanel: () => LibraryPage.onToggleDetailPanel?.call(),
      // ---- 整理 ----
      autoOrganize: () => _pushPage(const OrganizePage(
          section: OrganizeSection.organize, embedded: true)),
      setOrganizeTemplate: (String p) => unawaited(_setOrganizeTemplate(p)),
      renameFiles: () => LibraryPage.onRenameFiles?.call(),
      renameByTag: () => LibraryPage.onRenameByTag?.call(),
      dedupe: () => _pushPage(const OrganizePage(
          section: OrganizeSection.cleanup,
          embedded: true,
          autoRun: OrganizeAutoRun.dedupe)),
      flatten: () => _pushPage(const OrganizePage(
          section: OrganizeSection.cleanup,
          embedded: true,
          autoRun: OrganizeAutoRun.flatten)),
      emptyDirs: () => _pushPage(const OrganizePage(
          section: OrganizeSection.cleanup,
          embedded: true,
          autoRun: OrganizeAutoRun.emptyDirs)),
      junk: () => _pushPage(const OrganizePage(
          section: OrganizeSection.cleanup,
          embedded: true,
          autoRun: OrganizeAutoRun.junk)),
      classifyCurrent: () => LibraryPage.onClassifyCurrent?.call(),
      // ---- 工具 ----
      fillAudioMeta: () => LibraryPage.onFillAudioMeta?.call(),
      convertMp3: () => LibraryPage.onConvertMp3?.call(),
      batchTag: () => LibraryPage.onBatchTag?.call(),
      batchCover: () => LibraryPage.onBatchCover?.call(),
      batchLyrics: () => LibraryPage.onBatchLyrics?.call(),
      lyricsTool: () => LibraryPage.onLyricsTool?.call(),
      healthCsv: () => _pushPage(const HealthPage()),
      runLog: () =>
          _pushPage(const SettingsPage(openPanel: SettingsPanel.log)),
      dataSources: () => _pushPage(const DataSourcePage()),
      clearMatchMemory: () => LibraryPage.onClearMatchMemory?.call(),
      exportBackup: () =>
          _pushPage(const SettingsPage(openPanel: SettingsPanel.exportBackup)),
      importBackup: () =>
          _pushPage(const SettingsPage(openPanel: SettingsPanel.importBackup)),
      restoreDefaults: () => _pushPage(
          const SettingsPage(openPanel: SettingsPanel.restoreDefaults)),
      openSettings: _openSettings,
      // ---- 帮助 ----
      checkUpdate: () => UpdateSheet.show(context),
      about: () => _pushPage(const AboutPage()),
      license: () => _pushPage(const ProjectLicensePage()),
      homepage: () => unawaited(_openUrl(Endpoints.urlOf('gitee', 2))),
      feedback: () =>
          unawaited(_openUrl('${Endpoints.urlOf('update', 2)}/issues')),
      privacy: () => unawaited(
          _openUrl('${Endpoints.urlOf('gitee', 2)}/blob/main/PRIVACY.md')),
      giteeReleases: () => unawaited(_openUrl(Endpoints.urlOf('gitee', 1))),
      githubReleases: () => unawaited(_openUrl(Endpoints.urlOf('update', 1))),
    );
  }

  /// 当前归类目录规则（菜单打勾用）。
  String _organizeTemplateNow() {
    final String? saved = Repo.instance.settings.get<String>('organize_template');
    if (saved == null) return FolderTemplate.builtin.first.pattern;
    final bool known =
        FolderTemplate.builtin.any((FolderTemplate t) => t.pattern == saved);
    return known ? saved : FolderTemplate.builtin.first.pattern;
  }

  Future<void> _setOrganizeTemplate(String pattern) async {
    await Repo.instance.setSetting('organize_template', pattern);
    if (!mounted) return;
    moSnack(context, '归类规则已切换：${FolderTemplate.of(pattern).name}');
  }

  /// 菜单里切换字体大小（与设置页「外观」卡片同一个 key）。
  Future<void> _setFontScale(double v) async {
    FontScale.instance.set(v);
    await Repo.instance.setSetting('font_scale', v);
  }

  /// 移除当前曲库目录（菜单版，与设置页同一个确认文案）。
  Future<void> _confirmRemoveRoot() async {
    final String path = Repo.instance.root?.rootDocId ?? '';
    if (path.isEmpty) return;
    final bool? ok = await showMoSheet<bool>(
      context,
      title: '移除曲库目录？',
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(MoKit.pagePad),
          child: Text('只是从本应用里移除，不会删除任何文件。',
              style: TextStyle(fontSize: MoKit.fsBody, color: MoKit.text(context))),
        ),
        Padding(
          padding: const EdgeInsets.all(MoKit.pagePad),
          child: MoButton('确认移除', primary: false,
              onPressed: () => Navigator.of(context).pop(true)),
        ),
      ],
    );
    if (ok != true || !mounted) return;
    await Repo.instance.clearRoot();
    if (!mounted) return;
    moSnack(context, '已移除曲库目录');
  }

  Future<void> _openUrl(String url) async {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || url.isEmpty) {
      if (mounted) moSnack(context, '地址无效：$url');
      return;
    }
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) moSnack(context, '打不开浏览器，请手动复制：$url');
    }
  }

  /// 桌面菜单跳页（与页面内 `Navigator.push` 同一套）。
  void _pushPage(Widget page) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (BuildContext _) => page),
    );
  }

  /// 切换外观模式（桌面「视图」菜单用）。
  ///
  /// 与设置页「外观」卡片走**同一条路**：`controller.setMode` 改内存，
  /// `setSetting('theme_mode', ...)` 落盘。这样菜单里改完，设置页里也是
  /// 选中状态；重启后照样生效。不另开一套存储，避免两处各存一份对不上。
  Future<void> _setThemeMode(ThemeMode mode) async {
    final ThemeController? controller = Repo.instance.themeController;
    if (controller == null) return;
    controller.setMode(mode);
    await Repo.instance.setSetting('theme_mode', mode.name);
    if (!mounted) return;
    const Map<ThemeMode, String> names = <ThemeMode, String>{
      ThemeMode.system: '跟随系统',
      ThemeMode.light: '浅色',
      ThemeMode.dark: '深色',
    };
    moSnack(context, '外观已切换：${names[mode] ?? mode.name}');
  }
}

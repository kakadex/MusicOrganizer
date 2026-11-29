import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'repo.dart';
import 'repo_changes.dart';
import 'theme/theme_controller.dart';
import 'ui_kit.dart';
import 'app_focus.dart';
import 'desktop/desktop_chrome.dart';
import 'desktop/desktop_menu_bar.dart';
import '../core/version.dart';
import '../feature/history/history_page.dart';
import '../feature/organize/organize_page.dart';
import '../feature/settings/about_page.dart';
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
      items: <DesktopMenu>[
        DesktopMenu(
          title: '文件(F)',
          mnemonic: 'F',
          items: <DesktopMenuEntry>[
            DesktopMenuEntry.item(
              label: '选择曲库目录...',
              shortcut: 'Ctrl+O',
              onPressed: _pickRoot,
            ),
            DesktopMenuEntry.item(
              label: '重新扫描',
              shortcut: 'F5',
              onPressed: _rescan,
              enabled: repo.hasRoot,
            ),
            const DesktopMenuEntry.separator(),
            DesktopMenuEntry.item(
              label: '退出',
              shortcut: 'Alt+F4',
              onPressed: () => SystemNavigator.pop(),
            ),
          ],
        ),
        DesktopMenu(
          title: '编辑(E)',
          mnemonic: 'E',
          items: <DesktopMenuEntry>[
            DesktopMenuEntry.item(
              label: '撤销上一批写入',
              shortcut: 'Ctrl+Z',
              onPressed: _undoLast,
            ),
            // 2026-11-29 用户要求：「撤销历史」归到「编辑」下。
            // 语义上也对——撤销与历史是一伙的，都属「改坏了怎么退回」。
            DesktopMenuEntry.item(
              label: '撤销历史...',
              onPressed: () => _pushPage(const HistoryPage()),
            ),
            const DesktopMenuEntry.separator(),
            DesktopMenuEntry.item(
              label: '查找',
              shortcut: 'Ctrl+F',
              onPressed: AppFocus.focusSearch,
            ),
          ],
        ),
        DesktopMenu(
          title: '视图(V)',
          mnemonic: 'V',
          items: <DesktopMenuEntry>[
            // 2026-11-29 用户要求：主题切换加到「视图」里。
            // 三项与设置页「外观」卡片同一套语义（跟随系统 / 浅色 / 深色），
            // 落盘也走同一个 key（theme_mode），两边永远同步。
            //
            // 注意：「设置...」这一项已按用户要求删除——右上角齿轮已经能打开
            // 设置，菜单里再来一条是重复入口。视图菜单只留「改变看法」的事。
            DesktopMenuEntry.item(
              label: '外观：跟随系统',
              onPressed: () => _setThemeMode(ThemeMode.system),
            ),
            DesktopMenuEntry.item(
              label: '外观：浅色',
              onPressed: () => _setThemeMode(ThemeMode.light),
            ),
            DesktopMenuEntry.item(
              label: '外观：深色',
              onPressed: () => _setThemeMode(ThemeMode.dark),
            ),
          ],
        ),
        DesktopMenu(
          title: '工具(T)',
          mnemonic: 'T',
          items: <DesktopMenuEntry>[
            DesktopMenuEntry.item(
              label: '扫描与整理...',
              onPressed: () => _pushPage(const OrganizePage(
                  section: OrganizeSection.organize, embedded: true)),
              enabled: repo.hasRoot,
            ),
            DesktopMenuEntry.item(
              label: '清理与查重...',
              onPressed: () => _pushPage(const OrganizePage(
                  section: OrganizeSection.cleanup, embedded: true)),
              enabled: repo.hasRoot,
            ),
          ],
        ),
        DesktopMenu(
          title: '帮助(H)',
          mnemonic: 'H',
          items: <DesktopMenuEntry>[
            DesktopMenuEntry.item(
              label: '检查更新...',
              onPressed: () => UpdateSheet.show(context),
            ),
            DesktopMenuEntry.item(
              label: '关于...',
              onPressed: () => _pushPage(const AboutPage()),
            ),
          ],
        ),
      ],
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

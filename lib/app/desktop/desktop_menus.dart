import 'package:flutter/material.dart';

import 'desktop_menu_bar.dart';
import 'mo_table_header.dart';

/// 桌面菜单的**完整结构**（六个一级菜单 + 全部二级菜单）。
/// ## 为什么单独一个文件
///
/// 2026-12-11 之前，这六个菜单是硬写在 `shell.dart` 的 `_desktopChrome` 里
/// 的一串字面量。问题有两个：
///
/// 1. **没法测**：要断言「所有功能都能在菜单点到」，得先把整个 `MoShell`
///    （含 `Repo` 单例、真实磁盘）跑起来；
/// 2. **改一处要翻两百行**：新增功能时容易漏掉某个菜单，而漏掉不会报错，
///    只会「用户找不到那个功能」——正是本轮要解决的问题。
///
/// 抽出来之后，[buildMenus] 是一个**只依赖 [MenuHost] 的纯函数**：
/// 测试注入假 host 就能逐项断言菜单里有什么，不需要启动 App。
///
/// ## 分组口径（与设置页四组一致）
///
/// 设置页的分组标准是「操作对象」（见 `settings_page.dart` 里那段注释），
/// 菜单沿用同一标准，用户在两个地方看到的分类逻辑相同：
///
/// | 一级菜单 | 操作对象 | 对应设置页分组 |
/// |---|---|---|
/// | 文件 | 曲库目录、当前文件在哪 / 怎么打开 | 曲库与文件 |
/// | 编辑 | 标签元数据（文字 / 封面 / 歌词） | 标签与联网 |
/// | 视图 | 只改界面长相，不动任何数据 | 外观 |
/// | 整理 | 文件本身（搬、改名、删、清目录） | 曲库与文件 |
/// | 工具 | 一次性批处理与维护 | 标签与联网 + 数据与系统 |
/// | 帮助 | 关于这个软件 | 数据与系统（关于） |
///
/// **为什么「整理」是独立的一级菜单**：它是这个软件的主功能（软件名就叫
/// 音乐整理），7 个文件操作塞进「工具」会让「工具」变成二十多项的长菜单。

/// 菜单构建所需的全部外部依赖。
///
/// 每一项要么是「读当前状态」（`xxxOf`），要么是「执行动作」（动词）。
///
/// **为什么用具体字段而不是 `Map<String, VoidCallback>`**：字段名由编译器
/// 检查，拼错会编译失败；字符串 key 拼错只会在运行时静默失效——那正是
/// 「菜单点了没反应」这类问题的来源。
class MenuHost {
  const MenuHost({
    required this.hasRoot,
    required this.hasCurrent,
    required this.hasBatch,
    required this.themeModeOf,
    required this.fontScaleOf,
    required this.sortKeyOf,
    required this.filterOf,
    required this.hiddenColsOf,
    required this.detailPanelOf,
    required this.organizeTemplateOf,
    required this.pickRoot,
    required this.manageFolders,
    required this.removeRoot,
    required this.rescan,
    required this.quit,
    required this.playCurrent,
    required this.revealCurrent,
    required this.copyPathCurrent,
    required this.undoLast,
    required this.openHistory,
    required this.focusSearch,
    required this.selectAll,
    required this.editCurrent,
    required this.batchEdit,
    required this.convertTagsZh,
    required this.clearAllTags,
    required this.setThemeMode,
    required this.setFontScale,
    required this.sortTo,
    required this.filterTo,
    required this.toggleColumn,
    required this.toggleDetailPanel,
    required this.autoOrganize,
    required this.setOrganizeTemplate,
    required this.renameFiles,
    required this.renameByTag,
    required this.dedupe,
    required this.flatten,
    required this.emptyDirs,
    required this.junk,
    required this.classifyCurrent,
    required this.fillAudioMeta,
    required this.convertMp3,
    required this.batchTag,
    required this.batchCover,
    required this.batchLyrics,
    required this.lyricsTool,
    required this.healthCsv,
    required this.runLog,
    required this.dataSources,
    required this.clearMatchMemory,
    required this.exportBackup,
    required this.importBackup,
    required this.restoreDefaults,
    required this.openSettings,
    required this.checkUpdate,
    required this.about,
    required this.license,
    required this.homepage,
    required this.feedback,
    required this.privacy,
    required this.giteeReleases,
    required this.githubReleases,
  });

  // ---- 状态读取 ----
  final bool Function() hasRoot;
  final bool Function() hasCurrent;
  final bool Function() hasBatch;
  final ThemeMode Function() themeModeOf;
  final double Function() fontScaleOf;
  final int Function() sortKeyOf;
  final int Function() filterOf;
  final Set<int> Function() hiddenColsOf;
  final bool Function() detailPanelOf;
  final String Function() organizeTemplateOf;

  // ---- 文件 ----
  final VoidCallback pickRoot;
  final VoidCallback manageFolders;
  final VoidCallback removeRoot;
  final VoidCallback rescan;
  final VoidCallback quit;

  // ---- 当前项 ----
  final VoidCallback playCurrent;
  final VoidCallback revealCurrent;
  final VoidCallback copyPathCurrent;
  final VoidCallback editCurrent;
  final VoidCallback classifyCurrent;
  final VoidCallback lyricsTool;

  // ---- 编辑 ----
  final VoidCallback undoLast;
  final VoidCallback openHistory;
  final VoidCallback focusSearch;
  final VoidCallback selectAll;
  final VoidCallback batchEdit;
  final VoidCallback convertTagsZh;
  final VoidCallback clearAllTags;

  // ---- 视图 ----
  final void Function(ThemeMode mode) setThemeMode;
  final void Function(double v) setFontScale;
  final void Function(int key) sortTo;
  final void Function(int index) filterTo;
  final void Function(int key) toggleColumn;
  final VoidCallback toggleDetailPanel;

  // ---- 整理 ----
  final VoidCallback autoOrganize;
  final void Function(String pattern) setOrganizeTemplate;
  final VoidCallback renameFiles;
  final VoidCallback renameByTag;
  final VoidCallback dedupe;
  final VoidCallback flatten;
  final VoidCallback emptyDirs;
  final VoidCallback junk;

  // ---- 工具 ----
  final VoidCallback fillAudioMeta;
  final VoidCallback convertMp3;
  final VoidCallback batchTag;
  final VoidCallback batchCover;
  final VoidCallback batchLyrics;
  final VoidCallback healthCsv;
  final VoidCallback runLog;
  final VoidCallback dataSources;
  final VoidCallback clearMatchMemory;
  final VoidCallback exportBackup;
  final VoidCallback importBackup;
  final VoidCallback restoreDefaults;
  final VoidCallback openSettings;

  // ---- 帮助 ----
  final VoidCallback checkUpdate;
  final VoidCallback about;
  final VoidCallback license;
  final VoidCallback homepage;
  final VoidCallback feedback;
  final VoidCallback privacy;
  final VoidCallback giteeReleases;
  final VoidCallback githubReleases;
}

/// 排序维度的显示名（下标即排序键）。
///
/// **单一真源**：曲库页的排序菜单、表格列头排序、桌面菜单三处共用这一份。
/// 各写一遍迟早错位——点「歌手」按「专辑」排。
const List<String> kSortLabels = <String>[
  '文件名', '标题', '歌手', '专辑', '大小', '修改时间', '标签完整度', '格式',
  '码率', '采样率', '时长',
];

/// 筛选维度的显示名（下标即 `_filter` 的值）。
const List<String> kFilterLabels = <String>['全部', '无标签', '无封面', '无歌词'];

/// 表格列定义（视图菜单「显示列」要列**全部**列，含已隐藏的）。
const List<MoTableColumn> kTableColumns = <MoTableColumn>[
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

/// 归类目录规则（整理菜单「归类目录规则」子菜单用）。
const List<(String name, String pattern)> kOrganizeTemplates =
    <(String, String)>[
  ('歌手', '{artist}'),
  ('歌手 / 专辑', '{artist}/{album}'),
];

/// 字体大小档位（与设置页「外观」卡片同一套）。
const List<double> kFontScales = <double>[1.0, 1.25, 1.5];

/// 字体大小的显示名。
String fontScaleLabel(double v) => '${(v * 100).round()}%';

/// 构建完整的六个一级菜单。
///
/// 纯函数：只读 [MenuHost]，不碰任何全局状态。
List<DesktopMenu> buildMenus(MenuHost h) {
  return <DesktopMenu>[
    _fileMenu(h),
    _editMenu(h),
    _viewMenu(h),
    _organizeMenu(h),
    _toolsMenu(h),
    _helpMenu(h),
  ];
}

/// 统一构造「作用于当前项」的菜单项。
DesktopMenuEntry _currentItem({
  required String label,
  String? shortcut,
  required MenuHost h,
  required VoidCallback Function() action,
}) {
  return DesktopMenuEntry.item(
    label: label,
    shortcut: shortcut,
    enabledWhen: h.hasCurrent,
    onPressed: () => action()(),
  );
}

/// 统一构造「作用于选中集（没勾选则当前筛选全部）」的菜单项。
DesktopMenuEntry _batchItem({
  required String label,
  required MenuHost h,
  required VoidCallback action,
  bool danger = false,
}) {
  return DesktopMenuEntry.item(
    label: label,
    enabledWhen: h.hasBatch,
    danger: danger,
    onPressed: action,
  );
}

DesktopMenu _fileMenu(MenuHost h) {
  return DesktopMenu(
    title: '文件(F)',
    mnemonic: 'F',
    items: <DesktopMenuEntry>[
      DesktopMenuEntry.item(
        label: '选择曲库目录...',
        shortcut: 'Ctrl+O',
        onPressed: h.pickRoot,
      ),
      DesktopMenuEntry.item(
        label: '曲库目录管理...',
        onPressed: h.manageFolders,
      ),
      DesktopMenuEntry.item(
        label: '移除当前目录...',
        enabledWhen: h.hasRoot,
        onPressed: h.removeRoot,
      ),
      const DesktopMenuEntry.separator(),
      DesktopMenuEntry.item(
        label: '重新扫描',
        shortcut: 'F5',
        enabledWhen: h.hasRoot,
        onPressed: h.rescan,
      ),
      const DesktopMenuEntry.separator(),
      _currentItem(
          label: '播放', shortcut: 'Space', h: h, action: () => h.playCurrent),
      _currentItem(
          label: '在资源管理器中显示',
          shortcut: 'Ctrl+Shift+E',
          h: h,
          action: () => h.revealCurrent),
      _currentItem(
          label: '复制文件路径',
          shortcut: 'Ctrl+Shift+C',
          h: h,
          action: () => h.copyPathCurrent),
      const DesktopMenuEntry.separator(),
      DesktopMenuEntry.item(
        label: '退出',
        shortcut: 'Alt+F4',
        onPressed: h.quit,
      ),
    ],
  );
}

DesktopMenu _editMenu(MenuHost h) {
  return DesktopMenu(
    title: '编辑(E)',
    mnemonic: 'E',
    items: <DesktopMenuEntry>[
      DesktopMenuEntry.item(
        label: '撤销上一批写入',
        shortcut: 'Ctrl+Z',
        onPressed: h.undoLast,
      ),
      DesktopMenuEntry.item(
        label: '撤销历史...',
        onPressed: h.openHistory,
      ),
      const DesktopMenuEntry.separator(),
      DesktopMenuEntry.item(
        label: '查找',
        shortcut: 'Ctrl+F',
        onPressed: h.focusSearch,
      ),
      DesktopMenuEntry.item(
        label: '全选',
        shortcut: 'Ctrl+A',
        enabledWhen: h.hasRoot,
        onPressed: h.selectAll,
      ),
      const DesktopMenuEntry.separator(),
      _currentItem(
          label: '编辑标签...',
          shortcut: 'Enter',
          h: h,
          action: () => h.editCurrent),
      _batchItem(label: '批量改标签...', h: h, action: h.batchEdit),
      _batchItem(label: '标签转简体...', h: h, action: h.convertTagsZh),
      // 破坏性项单独放最后并标红（与右键菜单同一口径）
      _batchItem(
          label: '删除全部封面、标签、歌词...',
          h: h,
          action: h.clearAllTags,
          danger: true),
    ],
  );
}

DesktopMenu _viewMenu(MenuHost h) {
  return DesktopMenu(
    title: '视图(V)',
    mnemonic: 'V',
    items: <DesktopMenuEntry>[
      DesktopMenuEntry.submenu(
        label: '外观',
        children: <DesktopMenuEntry>[
          for (final (ThemeMode mode, String name) in <(ThemeMode, String)>[
            (ThemeMode.system, '跟随系统'),
            (ThemeMode.light, '浅色'),
            (ThemeMode.dark, '深色'),
          ])
            DesktopMenuEntry.item(
              label: name,
              checkedWhen: () => h.themeModeOf() == mode,
              onPressed: () => h.setThemeMode(mode),
            ),
        ],
      ),
      DesktopMenuEntry.submenu(
        label: '字体大小',
        children: <DesktopMenuEntry>[
          for (final double v in kFontScales)
            DesktopMenuEntry.item(
              label: fontScaleLabel(v),
              checkedWhen: () => (h.fontScaleOf() - v).abs() < 0.01,
              onPressed: () => h.setFontScale(v),
            ),
        ],
      ),
      const DesktopMenuEntry.separator(),
      DesktopMenuEntry.submenu(
        label: '排序',
        children: <DesktopMenuEntry>[
          for (int i = 0; i < kSortLabels.length; i++)
            DesktopMenuEntry.item(
              label: kSortLabels[i],
              checkedWhen: () => h.sortKeyOf() == i,
              onPressed: () => h.sortTo(i),
            ),
        ],
      ),
      DesktopMenuEntry.submenu(
        label: '筛选',
        children: <DesktopMenuEntry>[
          for (int i = 0; i < kFilterLabels.length; i++)
            DesktopMenuEntry.item(
              label: kFilterLabels[i],
              checkedWhen: () => h.filterOf() == i,
              onPressed: () => h.filterTo(i),
            ),
        ],
      ),
      DesktopMenuEntry.submenu(
        label: '显示列',
        children: <DesktopMenuEntry>[
          for (final MoTableColumn c in kTableColumns)
            DesktopMenuEntry.item(
              label: c.label,
              checkedWhen: () => !h.hiddenColsOf().contains(c.key),
              onPressed: () => h.toggleColumn(c.key),
            ),
        ],
      ),
      const DesktopMenuEntry.separator(),
      DesktopMenuEntry.item(
        label: '详情栏',
        checkedWhen: h.detailPanelOf,
        onPressed: h.toggleDetailPanel,
      ),
    ],
  );
}

DesktopMenu _organizeMenu(MenuHost h) {
  return DesktopMenu(
    title: '整理(R)',
    mnemonic: 'R',
    items: <DesktopMenuEntry>[
      DesktopMenuEntry.item(
        label: '自动整理...',
        enabledWhen: h.hasRoot,
        onPressed: h.autoOrganize,
      ),
      DesktopMenuEntry.submenu(
        label: '归类目录规则',
        enabledWhen: h.hasRoot,
        children: <DesktopMenuEntry>[
          for (final (String name, String pattern) in kOrganizeTemplates)
            DesktopMenuEntry.item(
              label: name,
              checkedWhen: () => h.organizeTemplateOf() == pattern,
              onPressed: () => h.setOrganizeTemplate(pattern),
            ),
        ],
      ),
      const DesktopMenuEntry.separator(),
      _batchItem(label: '文件名清理...', h: h, action: h.renameFiles),
      _batchItem(label: '按标签改名...', h: h, action: h.renameByTag),
      const DesktopMenuEntry.separator(),
      DesktopMenuEntry.item(
        label: '重复文件筛选...',
        enabledWhen: h.hasRoot,
        onPressed: h.dedupe,
      ),
      DesktopMenuEntry.item(
        label: '扁平化文件夹...',
        enabledWhen: h.hasRoot,
        onPressed: h.flatten,
      ),
      DesktopMenuEntry.item(
        label: '清理空文件夹...',
        enabledWhen: h.hasRoot,
        onPressed: h.emptyDirs,
      ),
      DesktopMenuEntry.item(
        label: '垃圾文件...',
        enabledWhen: h.hasRoot,
        onPressed: h.junk,
      ),
      const DesktopMenuEntry.separator(),
      _currentItem(
          label: '归类到歌手目录',
          h: h,
          action: () => h.classifyCurrent),
    ],
  );
}

DesktopMenu _toolsMenu(MenuHost h) {
  return DesktopMenu(
    title: '工具(T)',
    mnemonic: 'T',
    items: <DesktopMenuEntry>[
      DesktopMenuEntry.submenu(
        label: '音频',
        children: <DesktopMenuEntry>[
          _batchItem(label: '读取音频参数...', h: h, action: h.fillAudioMeta),
          _batchItem(label: '转换为 MP3...', h: h, action: h.convertMp3),
        ],
      ),
      DesktopMenuEntry.submenu(
        label: '联网',
        children: <DesktopMenuEntry>[
          _batchItem(label: '批量补标签...', h: h, action: h.batchTag),
          _batchItem(label: '批量补封面...', h: h, action: h.batchCover),
          _batchItem(label: '批量补歌词...', h: h, action: h.batchLyrics),
          _currentItem(
              label: '歌词工具...', h: h, action: () => h.lyricsTool),
        ],
      ),
      const DesktopMenuEntry.separator(),
      DesktopMenuEntry.submenu(
        label: '维护',
        children: <DesktopMenuEntry>[
          DesktopMenuEntry.item(
            label: '体检 / CSV...',
            enabledWhen: h.hasRoot,
            onPressed: h.healthCsv,
          ),
          DesktopMenuEntry.item(label: '运行日志...', onPressed: h.runLog),
          DesktopMenuEntry.item(
              label: '数据源设置...', onPressed: h.dataSources),
          _batchItem(label: '清除全部缓存记忆...', h: h, action: h.clearMatchMemory),
          // 设置备份三项**直接放在「维护」下**，不再套一层「设置备份」子菜单。
          //
          // 为什么：套一层就变成三级菜单（工具 → 维护 → 设置备份 → 导出），
          // 而用户的硬要求是「所有功能在**二级**菜单能点到」。三项拆平后
          // 仍然是二级，只是多了条分隔线区分「备份类」。
          const DesktopMenuEntry.separator(),
          DesktopMenuEntry.item(
              label: '导出设置...', onPressed: h.exportBackup),
          DesktopMenuEntry.item(
              label: '导入设置...', onPressed: h.importBackup),
          DesktopMenuEntry.item(
              label: '恢复默认设置...', onPressed: h.restoreDefaults),
        ],
      ),
      const DesktopMenuEntry.separator(),
      DesktopMenuEntry.item(
        label: '设置...',
        shortcut: 'Ctrl+,',
        onPressed: h.openSettings,
      ),
    ],
  );
}

DesktopMenu _helpMenu(MenuHost h) {
  return DesktopMenu(
    title: '帮助(H)',
    mnemonic: 'H',
    items: <DesktopMenuEntry>[
      DesktopMenuEntry.item(label: '检查更新...', onPressed: h.checkUpdate),
      DesktopMenuEntry.item(label: '关于...', onPressed: h.about),
      const DesktopMenuEntry.separator(),
      DesktopMenuEntry.item(label: '开源许可...', onPressed: h.license),
      DesktopMenuEntry.item(label: '项目主页', onPressed: h.homepage),
      DesktopMenuEntry.item(label: '问题反馈', onPressed: h.feedback),
      DesktopMenuEntry.item(label: '隐私说明', onPressed: h.privacy),
      DesktopMenuEntry.submenu(
        label: '发布页',
        children: <DesktopMenuEntry>[
          DesktopMenuEntry.item(
              label: 'Gitee 发布页', onPressed: h.giteeReleases),
          DesktopMenuEntry.item(
              label: 'GitHub 发布页', onPressed: h.githubReleases),
        ],
      ),
    ],
  );
}

/// 把菜单树摊平成「一级 / 二级 / 三级 ...」的路径列表（测试与自检用）。
///
/// 返回形如 `文件(F) > 播放`、`工具(T) > 音频 > 转换为 MP3...` 的路径。
/// **这是「所有功能都能在二级菜单点到」这句话的可验证形式**：把它跟功能
/// 清单对一遍，缺哪个一眼看得出来。
List<String> flattenMenuPaths(List<DesktopMenu> menus) {
  final List<String> out = <String>[];
  void walk(String prefix, List<DesktopMenuEntry> entries) {
    for (final DesktopMenuEntry e in entries) {
      if (e.kind == DesktopEntryKind.separator) continue;
      final String path = '$prefix > ${e.label}';
      out.add(path);
      if (e.children.isNotEmpty) walk(path, e.children);
    }
  }

  for (final DesktopMenu m in menus) {
    out.add(m.title);
    walk(m.title, m.items);
  }
  return out;
}

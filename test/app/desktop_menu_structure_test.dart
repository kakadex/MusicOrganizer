import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicorganizer/app/desktop/desktop_menu_bar.dart';
import 'package:musicorganizer/app/desktop/desktop_menus.dart';
import 'package:musicorganizer/feature/library/library_page.dart';

/// 桌面菜单**结构完整性**测试（2026-12-11 新增）。
///
/// ## 这条测试守的是什么
///
/// 用户 2026-12-11 的原话：「桌面端所有功能要在二级菜单能点到」。
///
/// 这句话没法直接测，但可以拆成三条可断言的：
///
/// 1. **每个功能都在菜单树的某个节点上**（[kRequiredFeatures] 逐条断言）；
/// 2. **最多两层**（一级菜单 → 二级项；不允许三级以下，否则「二级菜单能点到」
///    就不成立了）；
/// 3. **每个叶子项都真的挂了动作**（`onPressed != null`）——挂漏了不会报错，
///    只会点了没反应。
///
/// ## 抗假绿
///
/// 把 `desktop_menus.dart` 里任意一项删掉 → 第 1 条会精确点名缺哪个功能；
/// 把某个 `onPressed` 改成 null → 第 3 条会点名。
void main() {
  /// 一个「全都有」的假 host：所有回调都是空动作。
  MenuHost host({
    bool hasRoot = true,
    bool hasCurrent = true,
    bool hasBatch = true,
    ThemeMode theme = ThemeMode.dark,
    double fontScale = 1.25,
    int sortKey = 2,
    int filter = 1,
    Set<int> hidden = const <int>{4},
    bool detail = true,
    String template = '{artist}/{album}',
  }) {
    void noop() {}
    return MenuHost(
      hasRoot: () => hasRoot,
      hasCurrent: () => hasCurrent,
      hasBatch: () => hasBatch,
      themeModeOf: () => theme,
      fontScaleOf: () => fontScale,
      sortKeyOf: () => sortKey,
      filterOf: () => filter,
      hiddenColsOf: () => hidden,
      detailPanelOf: () => detail,
      organizeTemplateOf: () => template,
      pickRoot: noop,
      manageFolders: noop,
      removeRoot: noop,
      rescan: noop,
      quit: noop,
      playCurrent: noop,
      revealCurrent: noop,
      copyPathCurrent: noop,
      undoLast: noop,
      openHistory: noop,
      focusSearch: noop,
      selectAll: noop,
      editCurrent: noop,
      batchEdit: noop,
      convertTagsZh: noop,
      clearAllTags: noop,
      setThemeMode: (_) {},
      setFontScale: (_) {},
      sortTo: (_) {},
      filterTo: (_) {},
      toggleColumn: (_) {},
      toggleDetailPanel: noop,
      autoOrganize: noop,
      setOrganizeTemplate: (_) {},
      renameFiles: noop,
      renameByTag: noop,
      dedupe: noop,
      flatten: noop,
      emptyDirs: noop,
      junk: noop,
      classifyCurrent: noop,
      fillAudioMeta: noop,
      convertMp3: noop,
      batchTag: noop,
      batchCover: noop,
      batchLyrics: noop,
      lyricsTool: noop,
      healthCsv: noop,
      runLog: noop,
      dataSources: noop,
      clearMatchMemory: noop,
      exportBackup: noop,
      importBackup: noop,
      restoreDefaults: noop,
      openSettings: noop,
      checkUpdate: noop,
      about: noop,
      license: noop,
      homepage: noop,
      feedback: noop,
      privacy: noop,
      giteeReleases: noop,
      githubReleases: noop,
    );
  }

  /// 用户可见的**全部功能**（本轮清点出的 73 项里，能上菜单的那些）。
  ///
  /// 每一条写「一级菜单 > 二级项（> 三级项）」，与 [flattenMenuPaths] 的
  /// 输出格式一致，方便直接对比。
  ///
  /// **这份清单就是「所有功能都能在二级菜单点到」的可执行定义**：
  /// 以后新增功能时往这里加一行，删功能时删一行；菜单里漏了就会红。
  const List<String> kRequiredFeatures = <String>[
    // ---- 文件（曲库目录 + 当前文件） ----
    '文件(F) > 选择曲库目录...',
    '文件(F) > 曲库目录管理...',
    '文件(F) > 移除当前目录...',
    '文件(F) > 重新扫描',
    '文件(F) > 播放',
    '文件(F) > 在资源管理器中显示',
    '文件(F) > 复制文件路径',
    '文件(F) > 退出',
    // ---- 编辑（标签元数据） ----
    '编辑(E) > 撤销上一批写入',
    '编辑(E) > 撤销历史...',
    '编辑(E) > 查找',
    '编辑(E) > 全选',
    '编辑(E) > 编辑标签...',
    '编辑(E) > 批量改标签...',
    '编辑(E) > 标签转简体...',
    '编辑(E) > 删除全部封面、标签、歌词...',
    // ---- 视图（只改看法） ----
    '视图(V) > 外观 > 跟随系统',
    '视图(V) > 外观 > 浅色',
    '视图(V) > 外观 > 深色',
    '视图(V) > 字体大小 > 100%',
    '视图(V) > 字体大小 > 125%',
    '视图(V) > 字体大小 > 150%',
    '视图(V) > 排序 > 文件名',
    '视图(V) > 排序 > 标题',
    '视图(V) > 排序 > 歌手',
    '视图(V) > 排序 > 专辑',
    '视图(V) > 排序 > 大小',
    '视图(V) > 排序 > 修改时间',
    '视图(V) > 排序 > 标签完整度',
    '视图(V) > 排序 > 格式',
    '视图(V) > 排序 > 码率',
    '视图(V) > 排序 > 采样率',
    '视图(V) > 排序 > 时长',
    '视图(V) > 筛选 > 全部',
    '视图(V) > 筛选 > 无标签',
    '视图(V) > 筛选 > 无封面',
    '视图(V) > 筛选 > 无歌词',
    '视图(V) > 显示列 > 标题',
    '视图(V) > 显示列 > 歌手',
    '视图(V) > 显示列 > 专辑',
    '视图(V) > 显示列 > 格式',
    '视图(V) > 显示列 > 时长',
    '视图(V) > 显示列 > 码率',
    '视图(V) > 显示列 > 采样率',
    '视图(V) > 显示列 > 大小',
    '视图(V) > 显示列 > 修改时间',
    '视图(V) > 详情栏',
    // ---- 整理（动文件） ----
    '整理(R) > 自动整理...',
    '整理(R) > 归类目录规则 > 歌手',
    '整理(R) > 归类目录规则 > 歌手 / 专辑',
    '整理(R) > 文件名清理...',
    '整理(R) > 按标签改名...',
    '整理(R) > 重复文件筛选...',
    '整理(R) > 扁平化文件夹...',
    '整理(R) > 清理空文件夹...',
    '整理(R) > 垃圾文件...',
    '整理(R) > 归类到歌手目录',
    // ---- 工具（批处理 + 维护） ----
    '工具(T) > 音频 > 读取音频参数...',
    '工具(T) > 音频 > 转换为 MP3...',
    '工具(T) > 联网 > 批量补标签...',
    '工具(T) > 联网 > 批量补封面...',
    '工具(T) > 联网 > 批量补歌词...',
    '工具(T) > 联网 > 歌词工具...',
    '工具(T) > 维护 > 体检 / CSV...',
    '工具(T) > 维护 > 运行日志...',
    '工具(T) > 维护 > 数据源设置...',
    '工具(T) > 维护 > 清除全部缓存记忆...',
    '工具(T) > 维护 > 导出设置...',
    '工具(T) > 维护 > 导入设置...',
    '工具(T) > 维护 > 恢复默认设置...',
    '工具(T) > 设置...',
    // ---- 帮助 ----
    '帮助(H) > 检查更新...',
    '帮助(H) > 关于...',
    '帮助(H) > 开源许可...',
    '帮助(H) > 项目主页',
    '帮助(H) > 问题反馈',
    '帮助(H) > 隐私说明',
    '帮助(H) > 发布页 > Gitee 发布页',
    '帮助(H) > 发布页 > GitHub 发布页',
  ];

  test('每个功能都在菜单树的某个节点上（缺一个就点名）', () {
    final List<String> paths = flattenMenuPaths(buildMenus(host()));
    final Set<String> set = paths.toSet();
    final List<String> missing =
        kRequiredFeatures.where((String f) => !set.contains(f)).toList();
    expect(missing, isEmpty,
        reason: '这些功能在菜单里找不到：\n${missing.join('\n')}');
  });

  test('一级菜单正好 6 个，且名称与顺序符合预期', () {
    final List<DesktopMenu> menus = buildMenus(host());
    expect(
      menus.map((DesktopMenu m) => m.title).toList(),
      <String>['文件(F)', '编辑(E)', '视图(V)', '整理(R)', '工具(T)', '帮助(H)'],
    );
    // 每个一级菜单都要有助记字母（Alt + 字母直达）
    for (final DesktopMenu m in menus) {
      expect(m.mnemonic, isNotNull, reason: '${m.title} 缺助记字母');
    }
  });

  test('菜单深度不超过 2 层（「二级菜单能点到」的硬约束）', () {
    final List<String> deep = <String>[];
    void walk(String prefix, List<DesktopMenuEntry> entries, int depth) {
      for (final DesktopMenuEntry e in entries) {
        if (e.kind == DesktopEntryKind.separator) continue;
        if (depth > 2) {
          deep.add('$prefix > ${e.label}（第 $depth 层）');
          continue;
        }
        if (e.children.isNotEmpty) walk('$prefix > ${e.label}', e.children, depth + 1);
      }
    }

    for (final DesktopMenu m in buildMenus(host())) {
      walk(m.title, m.items, 1);
    }
    expect(deep, isEmpty,
        reason: '这些项超过 2 层，用户在二级菜单里点不到：\n${deep.join('\n')}');
  });

  test('每个叶子项都挂了动作（没挂的点了不会报错，只会没反应）', () {
    final List<String> dead = <String>[];
    void walk(String prefix, List<DesktopMenuEntry> entries) {
      for (final DesktopMenuEntry e in entries) {
        if (e.kind == DesktopEntryKind.separator) continue;
        final String path = '$prefix > ${e.label}';
        if (e.kind == DesktopEntryKind.submenu) {
          expect(e.children, isNotEmpty, reason: '子菜单 $path 是空的');
          walk(path, e.children);
        } else if (e.onPressed == null) {
          dead.add(path);
        }
      }
    }

    for (final DesktopMenu m in buildMenus(host())) {
      walk(m.title, m.items);
    }
    expect(dead, isEmpty, reason: '这些菜单项没挂动作：\n${dead.join('\n')}');
  });

  test('有根目录 / 无根目录时，「重新扫描」等项的可用性会跟着变', () {
    final List<DesktopMenu> withRoot = buildMenus(host(hasRoot: true));
    final List<DesktopMenu> withoutRoot = buildMenus(host(hasRoot: false));

    bool enabledOf(List<DesktopMenu> menus, String menuTitle, String label) {
      final DesktopMenu m =
          menus.firstWhere((DesktopMenu x) => x.title == menuTitle);
      final DesktopMenuEntry e =
          m.items.firstWhere((DesktopMenuEntry x) => x.label == label);
      return e.isEnabled;
    }

    expect(enabledOf(withRoot, '文件(F)', '重新扫描'), isTrue);
    expect(enabledOf(withoutRoot, '文件(F)', '重新扫描'), isFalse,
        reason: '没曲库目录时不该能重扫');
    expect(enabledOf(withoutRoot, '整理(R)', '自动整理...'), isFalse);
    // 「体检 / CSV」在「工具 → 维护」子菜单里，要下钻一层
    final DesktopMenu tools = withoutRoot
        .firstWhere((DesktopMenu m) => m.title == '工具(T)');
    final DesktopMenuEntry maintain = tools.items
        .firstWhere((DesktopMenuEntry e) => e.label == '维护');
    final DesktopMenuEntry health = maintain.children
        .firstWhere((DesktopMenuEntry e) => e.label == '体检 / CSV...');
    expect(health.isEnabled, isFalse, reason: '没曲库目录时不该能体检');
  });

  test('没有当前项时，「编辑标签 / 播放」等项置灰', () {
    final List<DesktopMenu> menus = buildMenus(host(hasCurrent: false));
    final DesktopMenu file =
        menus.firstWhere((DesktopMenu m) => m.title == '文件(F)');
    final DesktopMenuEntry play =
        file.items.firstWhere((DesktopMenuEntry e) => e.label == '播放');
    expect(play.isEnabled, isFalse, reason: '没当前项时不该能播放');

    final DesktopMenu edit =
        menus.firstWhere((DesktopMenu m) => m.title == '编辑(E)');
    final DesktopMenuEntry editTag =
        edit.items.firstWhere((DesktopMenuEntry e) => e.label == '编辑标签...');
    expect(editTag.isEnabled, isFalse, reason: '没当前项时不该能编辑标签');
  });

  test('打勾状态跟着注入的状态走（单选组只勾一个）', () {
    final List<DesktopMenu> menus =
        buildMenus(host(theme: ThemeMode.light, sortKey: 2, filter: 1));
    final DesktopMenu view =
        menus.firstWhere((DesktopMenu m) => m.title == '视图(V)');

    DesktopMenuEntry sub(String label) =>
        view.items.firstWhere((DesktopMenuEntry e) => e.label == label);

    final List<DesktopMenuEntry> themes = sub('外观').children;
    final List<String> checkedThemes = themes
        .where((DesktopMenuEntry e) => e.isChecked)
        .map((DesktopMenuEntry e) => e.label)
        .toList();
    expect(checkedThemes, <String>['浅色'],
        reason: '外观单选组只应勾「浅色」');

    final List<String> checkedSorts = sub('排序')
        .children
        .where((DesktopMenuEntry e) => e.isChecked)
        .map((DesktopMenuEntry e) => e.label)
        .toList();
    expect(checkedSorts, <String>['歌手'], reason: 'sortKey=2 应对应「歌手」');

    final List<String> checkedFilters = sub('筛选')
        .children
        .where((DesktopMenuEntry e) => e.isChecked)
        .map((DesktopMenuEntry e) => e.label)
        .toList();
    expect(checkedFilters, <String>['无标签'], reason: 'filter=1 应对应「无标签」');

    // 显示列：注入的 hidden = {4}（大小），它应显示为「未勾选」
    final List<DesktopMenuEntry> cols = sub('显示列').children;
    final DesktopMenuEntry sizeCol =
        cols.firstWhere((DesktopMenuEntry e) => e.label == '大小');
    expect(sizeCol.isChecked, isFalse, reason: '被隐藏的列不该打勾');
    final DesktopMenuEntry titleCol =
        cols.firstWhere((DesktopMenuEntry e) => e.label == '标题');
    expect(titleCol.isChecked, isTrue, reason: '可见的列应打勾');
  });

  test('排序项的数量与排序键数量一致（防止两边错位）', () {
    // 这条守的是「点歌手按专辑排」那类错位：菜单项数必须等于排序键数量。
    //
    // 注意这里引用的是 LibraryPage.sortLabels 而不是本地常量——菜单与曲库页
    // 共用同一份，正是本轮审查修掉的问题（原先两处各写一份，迟早错位）。
    expect(LibraryPage.sortLabels.length, 11);
    final DesktopMenu view =
        buildMenus(host()).firstWhere((DesktopMenu m) => m.title == '视图(V)');
    final DesktopMenuEntry sortEntry =
        view.items.firstWhere((DesktopMenuEntry e) => e.label == '排序');
    expect(sortEntry.children.length, LibraryPage.sortLabels.length);
    // 逐项比对文案，防止「数量对但顺序错」
    for (int i = 0; i < LibraryPage.sortLabels.length; i++) {
      expect(sortEntry.children[i].label, LibraryPage.sortLabels[i]);
    }
  });

  test('显示列的项数与表格列定义一致，且顺序相同', () {
    final DesktopMenu view =
        buildMenus(host()).firstWhere((DesktopMenu m) => m.title == '视图(V)');
    final DesktopMenuEntry cols =
        view.items.firstWhere((DesktopMenuEntry e) => e.label == '显示列');
    expect(cols.children.length, LibraryPage.desktopColumns.length);
    for (int i = 0; i < LibraryPage.desktopColumns.length; i++) {
      expect(cols.children[i].label, LibraryPage.desktopColumns[i].label,
          reason: '第 $i 列名字对不上，菜单勾选会错位');
    }
  });

  test('筛选项与 filterLabels 一一对应', () {
    final DesktopMenu view =
        buildMenus(host()).firstWhere((DesktopMenu m) => m.title == '视图(V)');
    final DesktopMenuEntry f =
        view.items.firstWhere((DesktopMenuEntry e) => e.label == '筛选');
    expect(f.children.length, LibraryPage.filterLabels.length);
    for (int i = 0; i < LibraryPage.filterLabels.length; i++) {
      expect(f.children[i].label, LibraryPage.filterLabels[i]);
    }
  });

  test('破坏性项被标红，且只有它一个', () {
    final List<DesktopMenuEntry> dangerous = <DesktopMenuEntry>[];
    void walk(List<DesktopMenuEntry> entries) {
      for (final DesktopMenuEntry e in entries) {
        if (e.danger) dangerous.add(e);
        if (e.children.isNotEmpty) walk(e.children);
      }
    }

    for (final DesktopMenu m in buildMenus(host())) {
      walk(m.items);
    }
    expect(dangerous.map((DesktopMenuEntry e) => e.label).toList(),
        <String>['删除全部封面、标签、歌词...'],
        reason: '破坏性项应只有「删除全部封面、标签、歌词」一个');
  });
}

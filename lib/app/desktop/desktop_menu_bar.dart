import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluent_ui/fluent_ui.dart' as f;

/// 桌面（Windows）菜单栏 —— **补上 fluent_ui 缺失的键盘层**。
///
/// ## 为什么要自己写这一层（2026-11-29 实测）
///
/// 1. Flutter 自带 `PlatformMenuBar` **在 Windows 上不存在**：
///    SDK 源码 `platform_menu_bar.dart:885-909` 对 windows 直接 `return false`；
/// 2. Material `MenuBar` 能点，但 **Alt / F10 / Tab 都呼不出来**；
/// 3. `fluent_ui` 的 `MenuBar` 外观最像 Windows 11、能点，但**一按方向键菜单就关**
///    —— 该包 `menu_bar.dart`(584 行) 与 `menu_flyout.dart`(846 行) 一行键盘处理都没有。
///
/// 所以「Alt 呼出 + 方向键选菜单项」这块市面确实没有现成轮子。
///
/// ## 架构（为什么不直接用 fluent_ui 的 MenuFlyout）
///
/// fluent_ui 的 `FlyoutTarget` 没有公开的「编程式展开」接口（只有内部
/// `_FlyoutTargetState`），键盘驱动不了它。所以：
/// - **外观**：配色、字体全部取 `f.FluentTheme`（仍是 fluent_ui 的样子）；
/// - **展开/收起/键盘**：用 `Overlay` 自己管，焦点完全可控。
///
/// ## 只管桌面
///
/// [enabled] 为 false（安卓）时整层原样返回 child，**一个键都不拦**，
/// 安卓的键盘与手势路径与改动前完全一致。
class DesktopMenuBar extends StatefulWidget {
  const DesktopMenuBar({
    super.key,
    required this.items,
    required this.child,
    this.enabled = true,
  });

  final List<DesktopMenu> items;
  final Widget child;
  final bool enabled;

  @override
  State<DesktopMenuBar> createState() => _DesktopMenuBarState();
}

/// 一个顶层菜单（如「文件(F)」）。
class DesktopMenu {
  const DesktopMenu({
    required this.title,
    required this.items,
    this.mnemonic,
  });

  final String title;

  /// 助记字母（Alt + 该字母直接展开）。null = 不支持助记。
  final String? mnemonic;
  final List<DesktopMenuEntry> items;
}

/// 菜单项：普通项 / 分隔线 / 子菜单。
///
/// ## 三个「动态」能力（2026-12-11 加）
///
/// 1. [checked] / [checkedWhen] —— 单选组与勾选项的标记（视图菜单的
///    「外观 3 选 1」「排序 11 选 1」都靠它表示当前选的是哪个）；
/// 2. [enabledWhen] —— **每次渲染时求值**的启用条件。菜单项是否可点取决于
///    「当前有没有选中一行」，而选中状态随时在变；用固定 bool 会在菜单
///    构造的那一刻就定死，打开时永远停在旧状态；
/// 3. [children] —— 子菜单。
///
/// **为什么用回调而不是让外壳重建菜单**：`MoShell` 构造 items 的时机与
/// 用户打开菜单的时机不一致（前者在 build、后者在点击）。用回调求值，
/// 打开那一刻拿到的就是最新状态，不用给菜单加一层监听。
class DesktopMenuEntry {
  const DesktopMenuEntry.item({
    required this.label,
    this.shortcut,
    this.onPressed,
    this.enabled = true,
    this.enabledWhen,
    this.checked = false,
    this.checkedWhen,
    this.danger = false,
  })  : kind = DesktopEntryKind.item,
        children = const <DesktopMenuEntry>[];

  const DesktopMenuEntry.separator()
      : kind = DesktopEntryKind.separator,
        label = '',
        shortcut = null,
        onPressed = null,
        enabled = false,
        enabledWhen = null,
        checked = false,
        checkedWhen = null,
        danger = false,
        children = const <DesktopMenuEntry>[];

  const DesktopMenuEntry.submenu({
    required this.label,
    required this.children,
    this.enabled = true,
    this.enabledWhen,
  })  : kind = DesktopEntryKind.submenu,
        shortcut = null,
        onPressed = null,
        checked = false,
        checkedWhen = null,
        danger = false;

  final DesktopEntryKind kind;
  final String label;
  final String? shortcut;
  final VoidCallback? onPressed;

  /// 静态启用开关（与 [enabledWhen] 是「与」关系）。
  final bool enabled;

  /// 动态启用条件；null = 恒按 [enabled]。
  final bool Function()? enabledWhen;

  /// 静态勾选标记。
  final bool checked;

  /// 动态勾选条件；null = 恒按 [checked]。
  final bool Function()? checkedWhen;

  /// 是否是破坏性操作（红色显示，与右键菜单「删除文件…」同一口径）。
  final bool danger;

  final List<DesktopMenuEntry> children;

  /// 实际是否可点（静态与动态取「与」）。
  bool get isEnabled => enabled && (enabledWhen?.call() ?? true);

  /// 实际是否打勾。
  bool get isChecked => checkedWhen?.call() ?? checked;
}

enum DesktopEntryKind { item, separator, submenu }

class _DesktopMenuBarState extends State<DesktopMenuBar> {
  /// 当前展开的菜单索引（-1 = 未展开）。
  int _open = -1;

  final List<GlobalKey> _buttonKeys = <GlobalKey>[];

  OverlayEntry? _panel;

  /// 面板的焦点节点。
  ///
  /// **为什么必须主动 requestFocus**：实测（2026-11-29）把面板插进 Overlay 后
  /// 只用 `autofocus: true` 完全不管用——页面里 `LibraryPage` 的 `Focus(autofocus)`
  /// 先抢到了焦点，方向键被列表吃掉（表现为**按 ↓ 是滚动歌曲列表，菜单项不动**）。
  /// 所以插入后用 postFrameCallback 主动把焦点交给这个节点，
  /// 并用 `FocusScope` 把焦点锁在面板内，Esc / 方向键才会先到面板。
  FocusNode? _panelFocus;

  /// 打开面板前的焦点，关闭时还回去。
  FocusNode? _previousFocus;

  @override
  void initState() {
    super.initState();
    _syncKeys();
  }

  @override
  void didUpdateWidget(covariant DesktopMenuBar old) {
    super.didUpdateWidget(old);
    if (old.items.length != widget.items.length) _syncKeys();
  }

  void _syncKeys() {
    while (_buttonKeys.length < widget.items.length) {
      _buttonKeys.add(GlobalKey());
    }
    while (_buttonKeys.length > widget.items.length) {
      _buttonKeys.removeLast();
    }
  }

  @override
  void dispose() {
    _removePanel();
    super.dispose();
  }

  // ---- 展开 / 收起 ----

  void _openMenu(int index) {
    if (index < 0 || index >= widget.items.length) return;
    _removePanel();
    setState(() => _open = index);
    final OverlayState? overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final RenderBox? box =
        _buttonKeys[index].currentContext?.findRenderObject() as RenderBox?;
    final Offset origin =
        box == null ? const Offset(0, 32) : box.localToGlobal(Offset.zero);

    _previousFocus = FocusManager.instance.primaryFocus;
    _panelFocus = FocusNode(debugLabel: 'mo-menu-panel-$index');

    final OverlayEntry entry = OverlayEntry(
      // 面板位置跟着「当前展开的菜单」走：注意用 setState 里的 index 而不是
      // 每次都读 origin——左右键切换菜单时若还用上一次的坐标，面板会停在
      // 旧菜单下面（实测踩到：切到「编辑」面板还挂在「文件」的位置）。
      builder: (BuildContext ctx) {
        final RenderBox? b =
            _buttonKeys[index].currentContext?.findRenderObject() as RenderBox?;
        // 这里读不到时退回第一次算的 origin，保证面板不会飘到 (0,0)。
        final Offset panelOrigin =
            b == null ? origin : b.localToGlobal(Offset.zero);
        final double panelTop =
            panelOrigin.dy + (b?.size.height ?? (box?.size.height ?? 28));
        return Stack(
          children: <Widget>[
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _closeMenu,
              ),
            ),
            Positioned(
              left: panelOrigin.dx,
              top: panelTop,
              child: _MenuPanel(
                focusNode: _panelFocus ?? FocusNode(),
                entries: widget.items[index].items,
                onClose: _closeMenu,
                onSwitchMenu: _moveHorizontal,
              ),
            ),
          ],
        );
      },
    );
    overlay.insert(entry);
    _panel = entry;
    // 插完等一帧再抢焦点：此刻页面已重建完，不会再被它的 autofocus 覆盖。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _panel != null) _panelFocus?.requestFocus();
    });
  }

  void _removePanel() {
    _panel?.remove();
    _panel = null;
    _panelFocus?.dispose();
    _panelFocus = null;
  }

  void _closeMenu() {
    _removePanel();
    // 焦点还回打开菜单之前的位置：不还的话按 Esc 后焦点悬空，
    // 后续的 Ctrl+F / F5 之类的全局快捷键会失效一帧。
    final FocusNode? back = _previousFocus;
    _previousFocus = null;
    if (back != null && back.canRequestFocus) back.requestFocus();
    if (!mounted) return;
    setState(() => _open = -1);
  }

  // ---- 键盘 ----

  void _toggleKeyboardActive() {
    if (_open >= 0) {
      _closeMenu();
    } else {
      _openMenu(0);
    }
  }

  void _activateByMnemonic(String letter) {
    final String up = letter.toUpperCase();
    final int idx = widget.items.indexWhere(
        (DesktopMenu mm) => (mm.mnemonic ?? '').toUpperCase() == up);
    if (idx < 0) return;
    _openMenu(idx);
  }

  /// 左右移动：在顶层菜单之间切换（Windows 行为）。
  void _moveHorizontal(int delta) {
    if (_open < 0 || widget.items.isEmpty) return;
    int next = (_open + delta) % widget.items.length;
    if (next < 0) next += widget.items.length;
    _openMenu(next);
  }

  @override
  Widget build(BuildContext context) {
    // 安卓：整层透明，一个键都不拦。
    if (!widget.enabled) return widget.child;

    // 用**原始按键监听**而不是 `CallbackShortcuts` 接 F10 / Alt+字母。
    //
    // 为什么：`CallbackShortcuts` 的文档明确要求「a descendant of this widget
    // has focus」才生效。而菜单键的本质是「焦点在页面任意处都能用」——
    // 焦点在搜索框里、在列表里、甚至在弹窗里，F10 都该管用。
    // 挂在父层靠冒泡指望不上（实测：widget 测试里焦点不在它下面时 F10 直接
    // 不响应，而真机能用，说明可用性取决于当时焦点在哪，太脆）。
    // 这里统一走 `HardwareKeyboard` 全局监听，焦点在哪都收得到。
    return _DesktopKeyHook(
      items: widget.items,
      onActivate: _toggleKeyboardActive,
      onMnemonic: _activateByMnemonic,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _menuStrip(),
          Expanded(child: widget.child),
        ],
      ),
    );
  }

  Widget _menuStrip() {
    final f.FluentThemeData t = desktopFluentTheme(context);
    return Container(
      decoration: BoxDecoration(
        color: t.micaBackgroundColor,
        border: Border(
          bottom: BorderSide(
            color: t.inactiveColor.withValues(alpha: 0.55),
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < widget.items.length; i++)
            _topButton(widget.items[i], i, t),
          const Spacer(),
          if (_open >= 0)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Text(
                '← → 切换菜单 · Esc 关闭',
                style: TextStyle(fontSize: 11, color: t.typography.caption?.color),
              ),
            ),
        ],
      ),
    );
  }

  Widget _topButton(DesktopMenu menu, int index, f.FluentThemeData t) {
    final bool hot = _open == index;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: _buttonKeys[index],
        behavior: HitTestBehavior.opaque,
        onTap: () => _open == index ? _closeMenu() : _openMenu(index),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          color: hot ? t.accentColor.withValues(alpha: 0.18) : null,
          child: Text(
            menu.title,
            // 显式禁用下划线。用户 2026-11-29 截图反馈菜单文字下有黄线；
            // 本组件自己没设 decoration，但 TextStyle 会从祖先主题继承，
            // 这里写死 none 把继承来源彻底切断（黄线若不是这来的，
            // 关掉它也不会造成任何视觉副作用）。
            style: TextStyle(
              fontSize: 13,
              color: t.typography.body?.color,
              decoration: TextDecoration.none,
              decorationColor: Colors.transparent,
            ),
          ),
        ),
      ),
    );
  }


}

/// 桌面菜单的全局按键钩子。
///
/// ## 为什么用原始事件监听，而不是 `CallbackShortcuts` / `Shortcuts`
///
/// `CallbackShortcuts` 的文档明确写着「If a **descendant** of this widget has
/// focus, and a key is pressed...」——依赖焦点所在位置。菜单键恰恰要求
/// 「焦点在页面任意处都能用」：焦点在搜索框、在列表、在弹窗里都得管用。
/// 实测（2026-11-29）：widget 测试里焦点不在它下面时 F10 直接不响应，
/// 而真机偏偏能用——说明行为取决于当时焦点在哪，这种「看运气」的实现不能要。
///
/// 这里改用 `HardwareKeyboard.instance.addHandler`：全局收，焦点在哪都收得到。
///
/// ## 它负责三件事
///
/// 1. **F10** —— Windows 标准菜单键；
/// 2. **Alt 单击** —— Windows 用户的肌肉记忆（`SingleActivator` 断言禁止
///    把修饰键自身当触发键，所以只能自己判「按下→抬起且中间没按别的键」）；
/// 3. **Alt + 助记字母** —— 如 Alt+F 直接展开「文件」。
class _DesktopKeyHook extends StatefulWidget {
  const _DesktopKeyHook({
    required this.items,
    required this.onActivate,
    required this.onMnemonic,
    required this.child,
  });

  final List<DesktopMenu> items;
  final VoidCallback onActivate;
  final void Function(String letter) onMnemonic;
  final Widget child;

  @override
  State<_DesktopKeyHook> createState() => _DesktopKeyHookState();
}

class _DesktopKeyHookState extends State<_DesktopKeyHook> {
  bool _altDown = false;
  bool _otherPressed = false;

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

  bool _isAlt(LogicalKeyboardKey k) =>
      k == LogicalKeyboardKey.altLeft ||
      k == LogicalKeyboardKey.altRight ||
      k == LogicalKeyboardKey.alt;

  bool _onKey(KeyEvent e) {
    if (e is KeyDownEvent) {
      if (e.logicalKey == LogicalKeyboardKey.f10) {
        widget.onActivate();
        return true; // 吞掉：不应该再让 F10 冒泡去做别的事
      }
      if (_isAlt(e.logicalKey)) {
        _altDown = true;
        _otherPressed = false;
        return false;
      }
      if (_altDown) {
        // Alt 按着又按了别的键 → 组合键。
        _otherPressed = true;
        // Alt + 助记字母：直接展开对应菜单（若该字母对应某个菜单）。
        widget.onMnemonic(e.logicalKey.keyLabel);
      }
      return false;
    }

    if (e is KeyUpEvent && _isAlt(e.logicalKey)) {
      final bool tap = _altDown && !_otherPressed;
      _altDown = false;
      _otherPressed = false;
      if (tap) widget.onActivate();
      return false;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 下拉面板（自绘，配色取自 FluentTheme）。
///
/// ## 子菜单怎么实现（2026-12-11）
///
/// 一级面板里遇到 [DesktopEntryKind.submenu] 的项时：
/// - 鼠标悬停 / → 键 → 在**右侧再插一个 [OverlayEntry]**，内容是同一个
///   [_MenuPanel]（递归），只是 [isSub] 为 true（不锁焦点、不画外层阴影）；
/// - ← 键 / Esc → 先关子面板；子面板已关时 Esc 才关整个菜单。
///
/// **为什么不自己算坐标**：二级面板要贴着父项的右缘 + 该项的垂直位置。
/// 用该项自己的 `GlobalKey` 取 RenderBox 换算，与一级面板取按钮位置的
/// 做法完全一致（见 `_openMenu` 里的 `box.localToGlobal`）。
class _MenuPanel extends StatefulWidget {
  const _MenuPanel({
    required this.focusNode,
    required this.entries,
    required this.onClose,
    required this.onSwitchMenu,
    this.isSub = false,
  });

  final FocusNode focusNode;
  final List<DesktopMenuEntry> entries;
  final VoidCallback onClose;
  final void Function(int delta) onSwitchMenu;

  /// 是否是二级面板：二级不 autofocus、不画外层圆角阴影叠层。
  final bool isSub;

  @override
  State<_MenuPanel> createState() => _MenuPanelState();
}

class _MenuPanelState extends State<_MenuPanel> {
  /// 键盘高亮项（-1 = 无）。
  int _hot = -1;

  /// 当前展开的子菜单对应的父项下标（-1 = 没展开）。
  int _subOpen = -1;

  /// 每个可展开子菜单的父项一个 key，用来算二级面板的位置。
  final Map<int, GlobalKey> _itemKeys = <int, GlobalKey>{};

  /// 二级面板（OverlayEntry）+ 它自己的焦点节点。
  OverlayEntry? _subPanel;
  FocusNode? _subFocus;

  /// 是否已经 dispose：`dispose()` 期间 `mounted` 仍为 true，此时再 setState
  /// 会抛 `setState() called after dispose()`，必须单独记一个标志。
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _hot = _firstSelectable();
  }

  @override
  void dispose() {
    _disposed = true;
    _subPanel?.remove();
    _subPanel = null;
    _subFocus?.dispose();
    _subFocus = null;
    super.dispose();
  }

  int _firstSelectable() {
    for (int i = 0; i < widget.entries.length; i++) {
      if (_selectable(widget.entries[i])) return i;
    }
    return -1;
  }

  /// **必须用 [DesktopMenuEntry.isEnabled] 而不是 `e.enabled`**：
  /// 动态条件（有没有当前行 / 有没有选中）在每次求值时才算得出真值。
  bool _selectable(DesktopMenuEntry e) =>
      e.kind != DesktopEntryKind.separator && e.isEnabled;

  bool _hasSub(DesktopMenuEntry e) =>
      e.kind == DesktopEntryKind.submenu && e.children.isNotEmpty;

  GlobalKey _keyFor(int i) => _itemKeys.putIfAbsent(i, () => GlobalKey());

  void _safeSetState(VoidCallback fn) {
    if (_disposed || !mounted) return;
    setState(fn);
  }

  void _move(int delta) {
    if (widget.entries.isEmpty) return;
    int i = _hot;
    for (int guard = 0; guard < widget.entries.length; guard++) {
      i = (i + delta) % widget.entries.length;
      if (i < 0) i += widget.entries.length;
      if (_selectable(widget.entries[i])) {
        _safeSetState(() => _hot = i);
        // 键盘移动到带子菜单的项时，自动展开它（Windows 行为）；
        // 移到普通项时收起子面板。
        if (_hasSub(widget.entries[i])) {
          _openSub(i);
        } else {
          _removeSub();
        }
        return;
      }
    }
  }

  void _activate() {
    if (_hot < 0 || _hot >= widget.entries.length) return;
    final DesktopMenuEntry e = widget.entries[_hot];
    if (!_selectable(e)) return;
    // 子菜单项：回车/空格 = 展开（而不是触发一个不存在的动作）。
    if (_hasSub(e)) {
      _openSub(_hot);
      return;
    }
    e.onPressed?.call();
    widget.onClose();
  }

  // ---- 子菜单展开 / 收起 ----

  void _openSub(int index) {
    if (_disposed || index < 0 || index >= widget.entries.length) return;
    final DesktopMenuEntry e = widget.entries[index];
    if (!_hasSub(e)) return;
    if (_subOpen == index && _subPanel != null) return; // 已展开，别重建
    _removeSub();
    final OverlayState? overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    final GlobalKey key = _keyFor(index);
    // 只有一级面板才需要给二级面板一个焦点节点；二级面板本身不锁焦点。
    final FocusNode subFocus = FocusNode(debugLabel: 'mo-menu-sub-$index');

    final OverlayEntry entry = OverlayEntry(
      builder: (BuildContext ctx) {
        final RenderBox? box =
            key.currentContext?.findRenderObject() as RenderBox?;
        // 取不到时退回「一级面板左上角右下一点」，保证不会飘到 (0,0)。
        final Offset origin =
            box?.localToGlobal(Offset.zero) ?? const Offset(200, 40);
        final double left = origin.dx + (box?.size.width ?? 210) - 4;
        final double top = origin.dy - 4;
        return Positioned(
          left: left,
          top: top,
          child: _MenuPanel(
            focusNode: subFocus,
            entries: e.children,
            onClose: widget.onClose,
            onSwitchMenu: (_) {}, // 二级面板里左右键不切一级菜单
            isSub: true,
          ),
        );
      },
    );
    overlay.insert(entry);
    _subPanel = entry;
    _subFocus = subFocus;
    _subOpen = index;
    _safeSetState(() {});
  }

  void _removeSub() {
    if (_subPanel == null && _subOpen == -1) return;
    _subPanel?.remove();
    _subPanel = null;
    _subFocus?.dispose();
    _subFocus = null;
    _subOpen = -1;
    _safeSetState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final f.FluentThemeData t = desktopFluentTheme(context);
    final Widget panel = Material(
      color: Colors.transparent,
      child: Container(
        constraints: const BoxConstraints(minWidth: 210, maxWidth: 380),
        decoration: BoxDecoration(
          color: t.menuColor,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: t.inactiveColor, width: 0.6),
          boxShadow: widget.isSub
              ? null
              : <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.28),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int i = 0; i < widget.entries.length; i++)
              _row(widget.entries[i], i, t),
          ],
        ),
      ),
    );

    // 二级面板不锁焦点：焦点留在父面板，方向键由父面板统一处理。
    if (widget.isSub) return panel;

    return FocusScope(
      // 把焦点锁在面板内：不锁的话方向键会冒泡出去被曲库列表吃掉。
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: true,
        onKeyEvent: (FocusNode node, KeyEvent e) {
          if (e is! KeyDownEvent) return KeyEventResult.ignored;
          final LogicalKeyboardKey k = e.logicalKey;
          if (k == LogicalKeyboardKey.arrowDown) {
            _move(1);
            return KeyEventResult.handled;
          }
          if (k == LogicalKeyboardKey.arrowUp) {
            _move(-1);
            return KeyEventResult.handled;
          }
          // → 在带子菜单的项上 = 展开子菜单；否则切下一个一级菜单。
          if (k == LogicalKeyboardKey.arrowRight) {
            if (_hot >= 0 && _hasSub(widget.entries[_hot])) {
              _openSub(_hot);
            } else {
              _removeSub();
              widget.onSwitchMenu(1);
            }
            return KeyEventResult.handled;
          }
          // ← 子面板开着就只收子面板（Windows 行为：逐级退出）。
          if (k == LogicalKeyboardKey.arrowLeft) {
            if (_subPanel != null) {
              _removeSub();
            } else {
              widget.onSwitchMenu(-1);
            }
            return KeyEventResult.handled;
          }
          if (k == LogicalKeyboardKey.enter ||
              k == LogicalKeyboardKey.numpadEnter ||
              k == LogicalKeyboardKey.space) {
            _activate();
            return KeyEventResult.handled;
          }
          if (k == LogicalKeyboardKey.escape) {
            // 逐级退出：先关子菜单，再关整个菜单。
            if (_subPanel != null) {
              _removeSub();
            } else {
              widget.onClose();
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: panel,
      ),
    );
  }

  Widget _row(DesktopMenuEntry e, int i, f.FluentThemeData t) {
    if (e.kind == DesktopEntryKind.separator) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        child: Container(height: 1, color: t.inactiveColor),
      );
    }
    final bool hot = _hot == i;
    final bool dim = !e.isEnabled;
    final bool checked = e.isChecked;
    final bool sub = _hasSub(e);
    final bool subOpen = sub && _subOpen == i;
    return MouseRegion(
      cursor: dim ? SystemMouseCursors.basic : SystemMouseCursors.click,
      // 悬停即高亮 + 展开子菜单（Windows 资源管理器口径）；
      // 悬停到普通项时收起别人的子菜单。
      onEnter: dim
          ? null
          : (_) {
              _safeSetState(() => _hot = i);
              if (sub) {
                _openSub(i);
              } else {
                _removeSub();
              }
            },
      child: GestureDetector(
        key: _keyFor(i),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (dim) return;
          if (sub) {
            _openSub(i);
            return; // 子菜单项点击只展开，不关整个菜单
          }
          e.onPressed?.call();
          widget.onClose();
        },
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: (hot || subOpen) ? t.accentColor.withValues(alpha: 0.22) : null,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            children: <Widget>[
              // 勾选位：固定 18dp 宽，不打勾时也占位，保证所有项文字左对齐。
              SizedBox(
                width: 18,
                child: checked
                    ? Icon(Icons.check,
                        size: 14,
                        color: dim
                            ? t.typography.caption?.color
                            : t.accentColor)
                    : null,
              ),
              Expanded(
                child: Text(
                  e.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: dim
                        ? t.typography.caption?.color
                        // 破坏性项用 Windows 的破坏性红（与右键菜单
                        // 「删除文件…」的 0xFFD13438 同一口径）
                        : (e.danger ? const Color(0xFFD13438) : t.typography.body?.color),
                  ),
                ),
              ),
              if (e.shortcut != null)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Text(
                    e.shortcut!,
                    style: TextStyle(
                        fontSize: 11, color: t.typography.caption?.color),
                  ),
                ),
              if (sub)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(Icons.chevron_right,
                      size: 15, color: t.typography.caption?.color),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 是否启用桌面外壳（菜单/工具栏/状态栏）。安卓走 false。
bool get useDesktopChrome =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux ||
    defaultTargetPlatform == TargetPlatform.macOS;

/// 取一份 fluent_ui 的深/浅主题，**不依赖祖先 FluentApp**。
///
/// ## 为什么不能用 `FluentTheme.of(context)`
///
/// 实测（2026-11-29）：本应用的根是 `MaterialApp`（`mo_app.dart:21`），树里
/// **没有** `FluentTheme` 祖先。而 fluent_ui 的实现是
/// `context.dependOnInheritedWidgetOfExactType<_FluentTheme>()!.data`
/// —— 末尾那个 `!` 直接空断言，真机启动就崩：
/// `Null check operator used on a null value`
/// （日志里堆栈指向 `FluentTheme.of / _DesktopMenuBarState._menuStrip`）。
///
/// 所以这里自己按当前 Material 主题的明暗，构造一份对应的 Fluent 主题。
/// 好处是不用为了几个桌面组件把整个 App 换成 `FluentApp`——那会把安卓
/// 一起改掉，正是我们明确要避免的。
f.FluentThemeData desktopFluentTheme(BuildContext context) {
  final bool dark = Theme.of(context).brightness == Brightness.dark;
  return f.FluentThemeData(
    brightness: dark ? f.Brightness.dark : f.Brightness.light,
  );
}

import 'package:flutter/material.dart';
import 'package:fluent_ui/fluent_ui.dart' as f;

import 'desktop_menu_bar.dart';

/// 表格列定义。
///
/// 曲库列表在 Windows 上改成「带表头的表格」，列宽用 flex 分配：
/// 窗口变宽时按比例伸展，不需要手动算像素。
///
/// 0.3.19 起支持**列宽拖拽**与**列显隐**：
/// - 拖拽：每列右缘有一条 5dp 热区，按住左右拖即改该列宽度；
/// - 显隐：右键表头弹出勾选菜单。
///
/// 拖拽后的宽度是**像素**（[width]），不再是 flex。两者并存的处理见
/// [MoTableLayout.resolve]：用户手动调过的那列用固定像素，其余按 flex 分。
class MoTableColumn {
  const MoTableColumn({
    required this.key,
    required this.label,
    required this.flex,
    this.align = TextAlign.start,
    this.minWidth = 60,
  });

  /// 排序键（与列表页的 `_sort` 序号对应，-1 = 该列不支持排序）。
  final int key;
  final String label;
  final int flex;
  final TextAlign align;

  /// 最小宽度（像素）。
  ///
  /// **0.3.18 的坑**：这个字段当时填了值却从来没被读过——列宽全靠
  /// `Expanded(flex:)` 按比例分，窗口拉窄时列会被压得比设定的最小值还窄，
  /// 表头文字挤成省略号。0.3.19 起由 [MoTableLayout.resolve] 真正生效。
  final double minWidth;
}

/// 列宽解算结果：每列一个确定的像素宽度。
///
/// 抽成独立类型是为了让「拖拽后的像素」与「按 flex 分」两套逻辑能分别测，
/// 不用起整个表格。
class MoTableLayout {
  const MoTableLayout(this.widths);

  /// 与传入的列一一对应的像素宽度。
  final List<double> widths;

  /// 解算每列宽度。
  ///
  /// [available] 是留给所有列的总宽度（已扣掉表头左侧预留）。
  /// [overrides] 是用户拖拽后保存的像素宽度，键为列 key。
  ///
  /// 规则：
  /// 1. 有 override 的列直接用它的像素值（但仍不得小于该列 minWidth）；
  /// 2. 剩下的宽度按 flex 比例分给其余列；
  /// 3. 分完后若某列低于 minWidth，先把它抬到 minWidth，再从「最宽的列」
  ///    逐次扣减（保证总宽不溢出，避免出现横向滚动条）。
  ///
  /// 若连 minWidth 都放不下（窗口极窄），允许总宽超出——此时由外层滚动
  /// 承担，比把文字压成看不见更合理。
  static MoTableLayout resolve({
    required List<MoTableColumn> columns,
    required double available,
    required Map<int, double> overrides,
  }) {
    if (columns.isEmpty) return const MoTableLayout(<double>[]);
    final double total = available.isFinite && available > 0 ? available : 0;

    final List<double> widths = List<double>.filled(columns.length, 0);
    final List<int> flexed = <int>[];

    // 1. 已拖拽过的列：固定像素
    double used = 0;
    for (int i = 0; i < columns.length; i++) {
      final double? o = overrides[columns[i].key];
      if (o != null) {
        final double w = o < columns[i].minWidth ? columns[i].minWidth : o;
        widths[i] = w;
        used += w;
      } else {
        flexed.add(i);
      }
    }

    // 2. 其余按 flex 分剩下的
    final int flexSum =
        flexed.fold<int>(0, (int s, int i) => s + columns[i].flex);
    final double rest = total - used;
    if (flexed.isNotEmpty) {
      if (flexSum <= 0 || rest <= 0) {
        // 没有可分的宽度：至少给 minWidth，交给外层滚动
        for (final int i in flexed) {
          widths[i] = columns[i].minWidth;
        }
      } else {
        for (final int i in flexed) {
          widths[i] = rest * columns[i].flex / flexSum;
        }
      }
    }

    // 3. 全部列都是显式像素（拖过列宽 / 上次会话保留下来的）时，
    //    **按比例**缩放到当前可用宽度。
    //
    // 为什么必须缩放：拖拽会把所有列固化成像素（见 splitter 的说明），
    // 此后 `flexed` 为空，第 2 步不再分配任何宽度。窗口一变，各列之和就跟
    // 可用宽度对不上——偏小时右侧留一条空白（「表格没铺满」），偏大时溢出。
    //
    // 为什么按比例、而不是「把富余全塞给最后一列」（0.3.19 的做法）：
    // 实测 1409 宽窗口下，上一版把 309px 富余全塞给「修改时间」，它从
    // 110 涨到 419，而该列只有约 96px 的文字——右边一大片空白，
    // 正是用户 2026-11-30 反馈的「大面积空白」。
    // 按比例缩放让每列各涨一点，文字与留白一起变宽，不突兀。
    //
    // 这不会重新引入「拖一列，别的列跟着动」：拖拽只在相邻两列间对冲，
    // 各列之和恒等于当时的可用宽度，缩放因子恒为 1，本步不触发。
    // 只有「窗口宽度变了」才会缩放——那时所有列一起变本来就是对的。
    if (flexed.isEmpty && widths.isNotEmpty && total > 0) {
      final double sum = widths.fold<double>(0, (double a, double b) => a + b);
      if (sum > 0.5 && (total - sum).abs() > 0.5) {
        final double k = total / sum;
        for (int i = 0; i < widths.length; i++) {
          widths[i] *= k;
        }
      }
    }

    // 4. 抬到 minWidth，再从最宽的那列扣
    for (int i = 0; i < columns.length; i++) {
      final double need = columns[i].minWidth;
      if (widths[i] >= need) continue;
      double deficit = need - widths[i];
      widths[i] = need;
      // 从当前最宽的列（不含自己）里扣，扣到不低于它的 minWidth 为止
      while (deficit > 0.01) {
        int widest = -1;
        double widestW = 0;
        for (int j = 0; j < columns.length; j++) {
          if (j == i) continue;
          final double slack = widths[j] - columns[j].minWidth;
          if (slack > widestW) {
            widestW = slack;
            widest = j;
          }
        }
        if (widest < 0 || widestW <= 0.01) break; // 都到下限了，接受溢出
        final double cut = deficit < widestW ? deficit : widestW;
        widths[widest] -= cut;
        deficit -= cut;
      }
    }

    return MoTableLayout(List<double>.unmodifiable(widths));
  }
}

/// Windows 表格表头。
///
/// ## 为什么自己做而不是引 `data_table_2`
///
/// 实测结论（2026-11-29）：
/// 1. 本页的列表是**已有实现**（`ListView.builder` + 固定 `itemExtent` +
///    封面异步加载 + 拖选 + Ctrl/Shift 多选 + 键盘当前项），换成第三方
///    `DataTable` 要把它整段重写，而现有 826 条测试里有依赖这些行为的用例；
/// 2. 真正缺的只是**表头那一行**（列名 + 排序箭头 + 点击排序），
///    行内容沿用现有渲染即可——引包是「用大炮打蚊子」。
///
/// 0.3.19 补上列宽拖拽与列显隐后，这个判断仍然成立：需要的是「在已有
/// ListView 上叠一层可调宽的表头」，而不是「换一套表格控件」。
///
/// 0.3.20 改成 [StatefulWidget]：拖拽过程中要持有「起始宽度快照」与
/// 「累计位移」两项状态，否则无法做「相邻两列对冲」（见 [_dragSplit]）。
class MoTableHeader extends StatefulWidget {
  const MoTableHeader({
    super.key,
    required this.columns,
    required this.sortKey,
    required this.desc,
    required this.onSort,
    this.leadingWidth = 0,
    this.trailingWidth = 0,
    this.overrides = const <int, double>{},
    this.onResize,
    this.hiddenKeys = const <int>{},
    this.onToggleColumn,
    this.allColumns,
    this.forcedWidths,
  });

  /// 当前显示的列（调用方已按显隐过滤）。
  final List<MoTableColumn> columns;

  /// 当前排序列（-1 = 无）。
  final int sortKey;
  final bool desc;
  final void Function(int key) onSort;

  /// 左侧预留宽度（给封面 / 复选框列对齐用）。
  ///
  /// 必须等于数据行里「行左缘 → 列区起点」的距离（即 `MoRowGeometry.leading`），
  /// 否则列的分界线与行内的单元格竖线错位。别在这里另写数字，从共用几何取。
  final double leadingWidth;

  /// 右侧预留宽度（数据行的右内边距）。
  ///
  /// **少了这一项，表头右缘就会比行内容右缘多出一条**：表头铺满整个限宽，
  /// 行内容却停在右内边距处，末列右边出现一条悬空竖线——用户 2026-11-30
  /// 反馈的「左右未对齐边框」。
  ///
  /// 必须等于 `MoRowGeometry.trailing`。
  final double trailingWidth;

  /// 用户拖拽后的列宽（像素），键为列 key。
  final Map<int, double> overrides;

  /// 拖拽结束回调：报告某列的新宽度。
  ///
  /// 一次拖拽会调用**两次**（本列 + 右邻列），调用方应合并成一次状态更新。
  final void Function(int key, double width)? onResize;

  /// 被隐藏的列 key（右键菜单用）。
  final Set<int> hiddenKeys;

  /// 切换某列显隐；null = 不支持（不显示右键菜单里的勾选项）。
  final void Function(int key)? onToggleColumn;

  /// 全部列（含隐藏的）。
  ///
  /// 列显隐菜单必须能列出**被隐藏的列**，否则一旦隐藏就再也勾不回来；
  /// 而 [columns] 只含可见列。不传时退化为 [columns]。
  final List<MoTableColumn>? allColumns;

  /// 外部算好的列宽（与列表行共用同一份）。
  ///
  /// 传了就用它，不再自己按 `LayoutBuilder` 的可用宽度解算。
  ///
  /// **为什么需要这个**：表头与行的左侧留白不同（表头只有 42/58 的
  /// leadingWidth，行里还有封面、间距、左右 padding）。两边各自解算必然
  /// 算出不同的列宽，表现为「表头与行错位」。由调用方统一算一次、两边共用，
  /// 是唯一不会错的做法。
  final List<double>? forcedWidths;

  @override
  State<MoTableHeader> createState() => _MoTableHeaderState();
}

class _MoTableHeaderState extends State<MoTableHeader> {
  /// 最近一次布局的可用宽度（给 [snapshotWidths] 用）。
  double _lastAvailable = 0;

  /// 拖拽开始时的全列宽度快照（拖拽结束后清空）。
  ///
  /// 拖拽期间所有列都必须有显式像素值，否则 `resolve` 会按 flex 重分剩余宽度，
  /// 表现为「动一列，别的列跟着动」。见 [snapshotWidths] 的说明。
  Map<int, double>? _dragSnapshot;

  /// 拖拽起始时被拖列与右邻列的宽度（对冲基准）。
  double _dragBaseLeft = 0;
  double _dragBaseRight = 0;

  /// 本次拖拽累计位移。
  ///
  /// **必须累加**：`onHorizontalDragUpdate` 给的是**每帧增量** `delta.dx`。
  /// 若直接用 `base + dx`，拖 10px 分成 10 帧（每帧 1px）只会变成 base+1，
  /// 而不是 base+10——手一慢就「拖不动」。
  double _dragAccum = 0;

  /// 把当前解算出的各列宽度「固化」成像素快照，返回给调用方保存。
  ///
  /// **为什么拖拽前必须先固化**：`MoTableLayout.resolve` 的 flex 分配规则是
  /// 「总宽减去已固定列宽，其余按 flex 分」。如果只把被拖的那一列写进
  /// overrides，剩余宽度变小，**其余所有列都会按比例一起缩**——这正是
  /// 用户 2026-11-30 反馈的「拖一列，别的列也在变」。
  ///
  /// 固化成像素后，所有列都在 overrides 里，`flexed` 为空，就没有「按比例
  /// 重分」这回事了；拖拽只在相邻两列之间对冲。
  Map<int, double> snapshotWidths() {
    final Map<int, double> out = <int, double>{};
    final List<double> w = widget.forcedWidths ??
        MoTableLayout.resolve(
          columns: widget.columns,
          available: _lastAvailable,
          overrides: widget.overrides,
        ).widths;
    for (int i = 0; i < widget.columns.length && i < w.length; i++) {
      out[widget.columns[i].key] = w[i];
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final f.FluentThemeData t = desktopFluentTheme(context);
    return Container(
      height: 30,
      decoration: BoxDecoration(
        color: t.micaBackgroundColor,
        border: Border(
          bottom: BorderSide(color: t.inactiveColor.withValues(alpha: 0.6)),
        ),
      ),
      padding: EdgeInsets.only(
        left: widget.leadingWidth,
        right: widget.trailingWidth,
      ),
      child: LayoutBuilder(
        builder: (BuildContext c, BoxConstraints cons) {
          _lastAvailable = cons.maxWidth;
          // 外部给了宽度就照用（与列表行共用），否则自己按可用宽度解算
          final List<double> widths = widget.forcedWidths ??
              MoTableLayout.resolve(
                columns: widget.columns,
                available: cons.maxWidth,
                overrides: widget.overrides,
              ).widths;
          return ClipRect(
            child: Row(
              children: <Widget>[
                for (int i = 0; i < widget.columns.length; i++)
                  SizedBox(
                    width: i < widths.length ? widths[i] : 0,
                    child: _cell(c, widget.columns[i], t,
                        i < widths.length ? widths[i] : 0, i, widths),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _cell(BuildContext ctx, MoTableColumn c, f.FluentThemeData t,
      double width, int index, List<double> allWidths) {
    final bool active = widget.sortKey == c.key && c.key >= 0;
    final bool canSort = c.key >= 0;
    final Color color =
        active ? t.accentColor : (t.typography.caption?.color ?? Colors.grey);
    // 分界线颜色：按「表头底色是深还是浅」直接算，保证对比度够。
    //
    // **为什么不直接用 `t.inactiveColor`**：那是 fluent 的「非活动描边」色，
    // 本身已经很淡，再乘透明度就更看不见——用户 2026-11-30 反馈「分界线
    // 很难找到」。这里改成：深色底用亮线、浅色底用暗线，对比度固定。
    final Color base = t.micaBackgroundColor;
    final bool darkBg =
        ThemeData.estimateBrightnessForColor(base) == Brightness.dark;
    final Color divider =
        darkBg ? Colors.white.withValues(alpha: 0.22) : Colors.black.withValues(alpha: 0.18);
    final bool isLast = index >= widget.columns.length - 1;
    return Stack(
      children: <Widget>[
        MouseRegion(
          cursor: canSort ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: canSort ? () => widget.onSort(c.key) : null,
            // 右键表头 = 列显隐菜单（只在这一列上响应，避免整条表头都弹）
            onSecondaryTapUp: widget.onToggleColumn == null
                ? null
                : (TapUpDetails d) => _showColumnMenu(ctx, d, c),
            child: Container(
              // 右侧留 1px 给分界线，文字区不再贴到线边上
              padding: EdgeInsets.only(
                left: 8,
                right: isLast ? 8 : 9,
              ),
              alignment: switch (c.align) {
                TextAlign.center => Alignment.center,
                TextAlign.right || TextAlign.end => Alignment.centerRight,
                _ => Alignment.centerLeft,
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      c.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: color,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  if (active)
                    Padding(
                      padding: const EdgeInsets.only(left: 3),
                      child: Icon(
                        widget.desc ? Icons.arrow_downward : Icons.arrow_upward,
                        size: 11,
                        color: color,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        // 列分界线（0.3.20）：1px 竖线，画在每列右缘（最后一列不画）。
        //
        // **为什么必须画**：0.3.19 只在表头底部有一条横线，列与列之间
        // 什么都没有，用户反馈「分界线很难找到」。Windows 资源管理器的
        // 表头每列之间都有竖线，这是用户判断「哪里能拖」的唯一线索。
        if (!isLast)
          Positioned(
            top: 6,
            bottom: 6,
            right: 0,
            width: 1,
            child: IgnorePointer(
              // key 供测试断言「每列之间确实画了分界线」用（见
              // test/app/mo_table_layout_test.dart）
              key: ValueKey<String>('col-divider-${c.key}'),
              child: Container(color: divider),
            ),
          ),
        // 拖拽热区：贴在本列右缘，宽 7dp（0.3.19 是 5dp，用户反馈难抓）。
        // 热区比线宽得多，鼠标容易命中；线本身仍只有 1px。
        // 最后一列不放（右边没有下一列，拖它只会让总宽溢出）。
        if (widget.onResize != null && !isLast)
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: 7,
            child: _ResizeHandle(
              onDrag: (double dx) => _dragSplit(index, dx),
              onDragStart: _endDrag,
              onDragEnd: _endDrag,
            ),
          ),
      ],
    );
  }

  /// 拖动第 [index] 列右缘 [dx] 像素：本列增减，**右邻列反向补偿**。
  ///
  /// 这是 Windows 资源管理器的行为：拖「标题」的右缘，「标题」变宽多少，
  /// 「歌手」就变窄多少，其余列纹丝不动。
  ///
  /// 两端都有 minWidth 兜底：任一方触底就停在边界，不做「吃掉对方」的处理，
  /// 否则一列会被拖到 0 宽、用户没法再拖回来。
  void _dragSplit(int index, double dx) {
    final void Function(int, double)? cb = widget.onResize;
    if (cb == null) return;
    if (index + 1 >= widget.columns.length) return;

    // 首帧建立快照与基准
    if (_dragSnapshot == null) {
      _dragSnapshot = snapshotWidths();
      final int lk = widget.columns[index].key;
      final int rk = widget.columns[index + 1].key;
      _dragBaseLeft = _dragSnapshot![lk] ?? 0;
      _dragBaseRight = _dragSnapshot![rk] ?? 0;
      _dragAccum = 0;
      if (_dragBaseLeft <= 0 || _dragBaseRight <= 0) return;
    }

    _dragAccum += dx;

    final double leftMin = widget.columns[index].minWidth;
    final double rightMin = widget.columns[index + 1].minWidth;
    // 累计位移夹在「本列不能被拖窄到 minWidth 以下」与
    // 「右邻列不能被拖窄到 minWidth 以下」之间
    final double lo = leftMin - _dragBaseLeft; // 最大可负（变窄）
    final double hi = _dragBaseRight - rightMin; // 最大可正（变宽）
    double d = _dragAccum;
    if (d < lo) d = lo;
    if (d > hi) d = hi;

    cb(widget.columns[index].key, _dragBaseLeft + d);
    cb(widget.columns[index + 1].key, _dragBaseRight - d);
  }

  /// 拖拽结束：清空快照，下次拖拽重新取基准。
  void _endDrag() {
    _dragSnapshot = null;
    _dragAccum = 0;
  }

  /// 右键表头：勾选显示哪些列。
  Future<void> _showColumnMenu(
      BuildContext ctx, TapUpDetails d, MoTableColumn tapped) async {
    final void Function(int)? toggle = widget.onToggleColumn;
    if (toggle == null) return;
    final RenderBox overlay =
        Overlay.of(ctx).context.findRenderObject() as RenderBox;
    await showMenu<void>(
      context: ctx,
      position: RelativeRect.fromRect(
        Rect.fromPoints(d.globalPosition, d.globalPosition),
        Offset.zero & overlay.size,
      ),
      items: <PopupMenuEntry<void>>[
        // 用 CheckedPopupMenuItem：勾选状态就是「这一列现在显示着」
        for (final MoTableColumn c in _allColumns)
          CheckedPopupMenuItem<void>(
            checked: !widget.hiddenKeys.contains(c.key),
            // 至少留一列：最后一列不允许取消，否则整张表空了没法恢复
            enabled: !widget.hiddenKeys.contains(c.key) || _visibleCount > 1,
            onTap: () => toggle(c.key),
            child: Text(c.label, style: const TextStyle(fontSize: 13)),
          ),
      ],
    );
  }

  /// 菜单里要列出**全部**列（含被隐藏的），否则隐藏后勾不回来。
  List<MoTableColumn> get _allColumns => widget.allColumns ?? widget.columns;

  int get _visibleCount => widget.columns.length;
}

/// 列宽拖拽热区。
///
/// 用 [GestureDetector] 的 `onHorizontalDragUpdate` 而不是 `MouseRegion` +
/// 监听原生消息：拖拽期间的指针捕获由框架管，拖出热区也不会中断。
///
/// 0.3.20：新增 `onDragStart` / `onDragEnd`。拖拽开始时要把当时的全列宽度
/// 固化成快照，否则「只写被拖的那一列」会导致其余列按 flex 重分（用户反馈
/// 「拖一列，别的列也在变」）。
class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({
    required this.onDrag,
    this.onDragStart,
    this.onDragEnd,
  });

  /// 每次移动的水平增量（像素）。
  final void Function(double dx) onDrag;

  /// 拖拽开始（用于固化宽度快照）。
  final VoidCallback? onDragStart;

  /// 拖拽结束（用于清空快照）。
  final VoidCallback? onDragEnd;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      // 悬停时把分界线点亮：用户需要知道「这里能拖」。
      // 只改颜色不改宽度，避免鼠标一经过表头就抖动。
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => widget.onDragStart?.call(),
        onHorizontalDragUpdate: (DragUpdateDetails d) => widget.onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) => widget.onDragEnd?.call(),
        onHorizontalDragCancel: () => widget.onDragEnd?.call(),
        child: Stack(
          children: <Widget>[
            // 悬停高亮：一条 2px 的强调色竖线，盖在 1px 分界线上
            if (_hover)
              Positioned(
                top: 4,
                bottom: 4,
                right: 0,
                width: 2,
                child: IgnorePointer(
                  child: Container(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 单元格文字（等宽对齐、超长省略）。
///
/// 与表头用同一套宽度，保证列能对上。
class MoTableCell extends StatelessWidget {
  const MoTableCell({
    super.key,
    required this.text,
    required this.width,
    this.align = TextAlign.start,
    this.color,
    this.bold = false,
    this.showRightDivider = true,
  });

  final String text;

  /// 像素宽度（由 [MoTableLayout] 解算后传入，与表头同一份）。
  final double width;
  final TextAlign align;
  final Color? color;
  final bool bold;

  /// 是否在本单元格右缘画一条竖线（与表头的分界线对齐）。
  ///
  /// **为什么数据行也要画**：只画表头那 30dp 高的线，往下几十行又变成
  /// 一片没有分隔的色块，用户还是分不清「这一列到哪结束」。整列贯通才
  /// 像一张表。最后一列传 false（右边没有下一列）。
  ///
  /// 颜色比表头那条更淡：数据行重复几十次，太深会显得脏。
  final bool showRightDivider;

  @override
  Widget build(BuildContext context) {
    final Color base =
        f.FluentTheme.maybeOf(context)?.micaBackgroundColor ?? Colors.white;
    final bool darkBg =
        ThemeData.estimateBrightnessForColor(base) == Brightness.dark;
    final Color line = darkBg
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);
    return SizedBox(
      width: width,
      child: Row(
        children: <Widget>[
          Expanded(
            child: Padding(
              // 右侧 9（与表头一致：8 内容 + 1 留给线）
              padding: EdgeInsets.only(left: 8, right: showRightDivider ? 9 : 8),
              child: Align(
                alignment: switch (align) {
                  TextAlign.center => Alignment.center,
                  TextAlign.right || TextAlign.end => Alignment.centerRight,
                  _ => Alignment.centerLeft,
                },
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: bold ? FontWeight.w500 : FontWeight.w400,
                    color: color ??
                        f.FluentTheme.maybeOf(context)
                            ?.typography
                            .body
                            ?.color ??
                        Colors.black87,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          ),
          if (showRightDivider) Container(width: 1, color: line),
        ],
      ),
    );
  }
}

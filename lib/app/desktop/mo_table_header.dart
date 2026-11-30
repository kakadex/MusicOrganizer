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

    // 3. 抬到 minWidth，再从最宽的那列扣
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
class MoTableHeader extends StatelessWidget {
  const MoTableHeader({
    super.key,
    required this.columns,
    required this.sortKey,
    required this.desc,
    required this.onSort,
    this.leadingWidth = 0,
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
  final double leadingWidth;

  /// 用户拖拽后的列宽（像素），键为列 key。
  final Map<int, double> overrides;

  /// 拖拽结束回调：报告某列的新宽度。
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
      padding: EdgeInsets.only(left: leadingWidth),
      child: LayoutBuilder(
        builder: (BuildContext c, BoxConstraints cons) {
          // 外部给了宽度就照用（与列表行共用），否则自己按可用宽度解算
          final List<double> widths = forcedWidths ??
              MoTableLayout.resolve(
                columns: columns,
                available: cons.maxWidth,
                overrides: overrides,
              ).widths;
          return Row(
            children: <Widget>[
              for (int i = 0; i < columns.length; i++)
                SizedBox(
                  width: i < widths.length ? widths[i] : 0,
                  child: _cell(c, columns[i], t,
                      i < widths.length ? widths[i] : 0, i),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _cell(BuildContext ctx, MoTableColumn c, f.FluentThemeData t,
      double width, int index) {
    final bool active = sortKey == c.key && c.key >= 0;
    final bool canSort = c.key >= 0;
    final Color color =
        active ? t.accentColor : (t.typography.caption?.color ?? Colors.grey);
    return Stack(
      children: <Widget>[
        MouseRegion(
          cursor: canSort ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: canSort ? () => onSort(c.key) : null,
            // 右键表头 = 列显隐菜单（只在这一列上响应，避免整条表头都弹）
            onSecondaryTapUp: onToggleColumn == null
                ? null
                : (TapUpDetails d) => _showColumnMenu(ctx, d, c),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8),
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
                        desc ? Icons.arrow_downward : Icons.arrow_upward,
                        size: 11,
                        color: color,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        // 拖拽热区：贴在本列右缘，宽 5dp。最后列不放（右边没有下一列，
        // 拖它只会让总宽溢出）。
        if (onResize != null && index < columns.length - 1)
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: 5,
            child: _ResizeHandle(
              onDrag: (double dx) {
                // 最小宽度兜底：拖到比 minWidth 还小就不再变（否则拖成 0
                // 之后列名完全看不见，用户没法再拖回来）
                final double next = width + dx;
                if (next < c.minWidth) {
                  onResize!(c.key, c.minWidth);
                } else {
                  onResize!(c.key, next);
                }
              },
            ),
          ),
      ],
    );
  }

  /// 右键表头：勾选显示哪些列。
  Future<void> _showColumnMenu(
      BuildContext ctx, TapUpDetails d, MoTableColumn tapped) async {
    final void Function(int)? toggle = onToggleColumn;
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
            checked: !hiddenKeys.contains(c.key),
            // 至少留一列：最后一列不允许取消，否则整张表空了没法恢复
            enabled: !hiddenKeys.contains(c.key) || _visibleCount > 1,
            onTap: () => toggle(c.key),
            child: Text(c.label, style: const TextStyle(fontSize: 13)),
          ),
      ],
    );
  }

  /// 菜单里要列出**全部**列（含被隐藏的），否则隐藏后勾不回来。
  List<MoTableColumn> get _allColumns => allColumns ?? columns;

  int get _visibleCount => columns.length;
}

/// 列宽拖拽热区。
///
/// 用 [GestureDetector] 的 `onHorizontalDragUpdate` 而不是 `MouseRegion` +
/// 监听原生消息：拖拽期间的指针捕获由框架管，拖出热区也不会中断。
class _ResizeHandle extends StatelessWidget {
  const _ResizeHandle({required this.onDrag});

  /// 每次移动的水平增量（像素）。
  final void Function(double dx) onDrag;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (DragUpdateDetails d) => onDrag(d.delta.dx),
        child: Center(
          child: Container(
            width: 1,
            color: Colors.transparent,
          ),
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
  });

  final String text;

  /// 像素宽度（由 [MoTableLayout] 解算后传入，与表头同一份）。
  final double width;
  final TextAlign align;
  final Color? color;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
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
                  f.FluentTheme.maybeOf(context)?.typography.body?.color ??
                  Colors.black87,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:fluent_ui/fluent_ui.dart' as f;

import 'desktop_menu_bar.dart';

/// 表格列定义。
///
/// 曲库列表在 Windows 上改成「带表头的表格」，列宽用 flex 分配：
/// 窗口变宽时按比例伸展，不需要手动算像素。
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
  final double minWidth;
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
/// 所以这里只补表头这一层，行还是原来的行。等以后真要「列宽可拖拽 /
/// 列显隐」时再考虑引包，那时才值得动。
class MoTableHeader extends StatelessWidget {
  const MoTableHeader({
    super.key,
    required this.columns,
    required this.sortKey,
    required this.desc,
    required this.onSort,
    this.leadingWidth = 0,
  });

  final List<MoTableColumn> columns;

  /// 当前排序列（-1 = 无）。
  final int sortKey;
  final bool desc;
  final void Function(int key) onSort;

  /// 左侧预留宽度（给封面 / 复选框列对齐用）。
  final double leadingWidth;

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
      child: Row(
        children: <Widget>[
          for (final MoTableColumn c in columns)
            Expanded(
              flex: c.flex,
              child: _cell(c, t),
            ),
        ],
      ),
    );
  }

  Widget _cell(MoTableColumn c, f.FluentThemeData t) {
    final bool active = sortKey == c.key && c.key >= 0;
    final bool canSort = c.key >= 0;
    final Color color =
        active ? t.accentColor : (t.typography.caption?.color ?? Colors.grey);
    return MouseRegion(
      cursor: canSort ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: canSort ? () => onSort(c.key) : null,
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
    );
  }
}

/// 单元格文字（等宽对齐、超长省略）。
///
/// 与表头用同一套 flex，保证列能对上。
class MoTableCell extends StatelessWidget {
  const MoTableCell({
    super.key,
    required this.text,
    required this.flex,
    this.align = TextAlign.start,
    this.color,
    this.bold = false,
  });

  final String text;
  final int flex;
  final TextAlign align;
  final Color? color;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      flex: flex,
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
              color: color ?? f.FluentTheme.maybeOf(context)
                      ?.typography.body?.color ??
                  Colors.black87,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
    );
  }
}

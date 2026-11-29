import 'package:flutter/material.dart';
import 'package:fluent_ui/fluent_ui.dart' as f;

import 'desktop_menu_bar.dart';

/// 桌面状态栏（Windows）。
///
/// 常驻显示「曲库路径」，右侧显示版本号。
/// 没有状态栏时，用户不知道当前曲库指向哪个目录、跑的是哪个版本。
///
/// 注：工具栏（`DesktopToolBar`）已于 2026-11-29 按用户要求删除——
/// 它的 5 个动作（选择目录 / 重新扫描 / 设置 / 整理 / 清理查重）在
/// 菜单栏里都有同名项，一屏出现两遍是重复。**功能没有减少**。
class DesktopStatusBar extends StatelessWidget {
  const DesktopStatusBar({
    super.key,
    required this.left,
    this.right,
  });

  final String left;
  final String? right;

  @override
  Widget build(BuildContext context) {
    final f.FluentThemeData t = desktopFluentTheme(context);
    return Container(
      height: 26,
      decoration: BoxDecoration(
        color: t.micaBackgroundColor,
        border: Border(
          top: BorderSide(color: t.inactiveColor.withValues(alpha: 0.55)),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              left,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: t.typography.caption?.color),
            ),
          ),
          if (right != null)
            Text(
              right!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: t.typography.caption?.color),
            ),
        ],
      ),
    );
  }
}

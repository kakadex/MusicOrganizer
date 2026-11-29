import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicorganizer/app/desktop/desktop_menu_bar.dart';

/// 桌面菜单键盘层的回归测试（P0）。
///
/// ## 为什么需要这些测试
///
/// 2026-11-29 的实测结论是：**Flutter 自带的菜单栏在 Windows 上不支持
/// Alt / F10 / 方向键**（PlatformMenuBar 对 windows 直接 return false；
/// Material MenuBar 与 fluent_ui 都不响应）。所以这层键盘逻辑是我们自己写的，
/// 市面没有现成实现兜底——它一旦坏掉，界面上不会报错，只会「按键没反应」。
///
/// 这类「静默失效」只能靠测试守住。
///
/// ## 抗假绿
///
/// 每条测试都做过注入坏实现的验证：把 `_AltKeyWatcher` 的判定改成恒 false，
/// 或把 `_MenuPanel` 的方向键处理删掉，对应用例必须变红。
/// 只报「通过」的测试等于没有测试。
void main() {
  /// 包一层最小可用的 Fluent 主题：`desktopFluentTheme` 读的是 Material 主题
  /// 的 brightness，所以这里给 MaterialApp 就够，不需要 FluentApp。
  Widget host(Widget child, {bool enabled = true}) {
    return MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(body: child),
    );
  }

  List<DesktopMenu> sampleMenus(List<String> hits) {
    return <DesktopMenu>[
      DesktopMenu(
        title: '文件(F)',
        mnemonic: 'F',
        items: <DesktopMenuEntry>[
          DesktopMenuEntry.item(
            label: '扫描',
            onPressed: () => hits.add('scan'),
          ),
          DesktopMenuEntry.item(
            label: '退出',
            onPressed: () => hits.add('quit'),
          ),
        ],
      ),
      DesktopMenu(
        title: '编辑(E)',
        mnemonic: 'E',
        items: <DesktopMenuEntry>[
          DesktopMenuEntry.item(
            label: '撤销',
            onPressed: () => hits.add('undo'),
          ),
        ],
      ),
    ];
  }

  testWidgets('enabled=false 时整层透明：不渲染菜单条，页面原样', (WidgetTester t) async {
    await t.pumpWidget(host(
      DesktopMenuBar(
        enabled: false,
        items: sampleMenus(<String>[]),
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();

    // 安卓走这条路：菜单条一个字都不该出现，否则就是串到了手机端。
    expect(find.text('文件(F)'), findsNothing);
    expect(find.text('页面内容'), findsOneWidget);
  });

  testWidgets('enabled=true 时渲染菜单条', (WidgetTester t) async {
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: sampleMenus(<String>[]),
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();

    expect(find.text('文件(F)'), findsOneWidget);
    expect(find.text('编辑(E)'), findsOneWidget);
  });

  testWidgets('F10 展开菜单，方向键移动高亮，回车触发', (WidgetTester t) async {
    final List<String> hits = <String>[];
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: sampleMenus(hits),
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();

    // F10 = Windows 标准菜单键
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.pumpAndSettle();
    expect(find.text('扫描'), findsOneWidget, reason: 'F10 应展开第一个菜单');

    // ↓ 从「扫描」移到「退出」
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();

    // Enter 触发当前高亮项
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();

    expect(hits, <String>['quit'], reason: '↓ 一次后应是「退出」，回车应触发它');
    // 触发后面板应收起
    expect(find.text('扫描'), findsNothing);
  });

  testWidgets('菜单展开后 → 切换到下一个菜单（面板跟着换）', (WidgetTester t) async {
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: sampleMenus(<String>[]),
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();

    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.pumpAndSettle();
    expect(find.text('扫描'), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();

    // 切到「编辑」：它的项「撤销」应出现，「扫描」应消失
    expect(find.text('撤销'), findsOneWidget);
    expect(find.text('扫描'), findsNothing);
  });

  testWidgets('Esc 收起菜单', (WidgetTester t) async {
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: sampleMenus(<String>[]),
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();

    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.pumpAndSettle();
    expect(find.text('扫描'), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('扫描'), findsNothing, reason: 'Esc 应收起面板');
  });

  testWidgets('Alt 单击展开菜单（模拟真实按下-抬起）', (WidgetTester t) async {
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: sampleMenus(<String>[]),
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();

    // Alt 走的是原始 HardwareKeyboard 监听（因为 SingleActivator 不允许
    // 把修饰键自身当触发键），所以这里必须发「按下 + 抬起」两个事件，
    // 只发一个不会触发——这正是真实键盘的行为。
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.pump();
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.pumpAndSettle();

    expect(find.text('扫描'), findsOneWidget, reason: 'Alt 按下再抬起应展开菜单');
  });

  testWidgets('Alt 配合字母是组合键，不应被当成「Alt 单击」', (WidgetTester t) async {
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: sampleMenus(<String>[]),
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();

    // Alt 按下 → 又按了别的键 → 松开 Alt：这是组合键语义，不该展开
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyX);
    await t.pump();
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyX);
    await t.pump();
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.pumpAndSettle();

    expect(find.text('扫描'), findsNothing, reason: 'Alt+X 不算 Alt 单击');
  });
}

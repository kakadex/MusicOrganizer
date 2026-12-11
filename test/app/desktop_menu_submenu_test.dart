import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicorganizer/app/desktop/desktop_menu_bar.dart';

/// 桌面菜单的**子菜单 / 打勾 / 动态启用**能力测试（2026-12-11 新增）。
///
/// ## 为什么必须有这些测试
///
/// 这三项能力是「所有功能都能在二级菜单点到」的前提：
/// - 没有子菜单 → 73 个功能平铺进 5 个一级菜单，菜单会长到没法看；
/// - 没有打勾 → 排序 11 选 1、筛选 4 选 1 无法表示当前选的是哪个；
/// - 没有动态启用 → 没选中任何曲目时「编辑标签」也能点，点了报错或静默失败。
///
/// 三者坏掉都**不会报错**，只会「点了没反应」或「勾错项」——只能靠测试守。
///
/// ## 抗假绿（本轮实测）
///
/// 每条用例都做过注入验证，见各用例末尾的 `// 注入验证：` 注释。
void main() {
  Widget host(Widget child) {
    return MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(body: child),
    );
  }

  /// 一个带子菜单的最小菜单集。
  List<DesktopMenu> submenuMenus(List<String> hits) {
    return <DesktopMenu>[
      DesktopMenu(
        title: '工具(T)',
        mnemonic: 'T',
        items: <DesktopMenuEntry>[
          DesktopMenuEntry.submenu(
            label: '音频',
            children: <DesktopMenuEntry>[
              DesktopMenuEntry.item(
                label: '读取音频参数...',
                onPressed: () => hits.add('meta'),
              ),
              DesktopMenuEntry.item(
                label: '转换为 MP3...',
                onPressed: () => hits.add('mp3'),
              ),
            ],
          ),
          DesktopMenuEntry.item(
            label: '设置...',
            onPressed: () => hits.add('settings'),
          ),
        ],
      ),
    ];
  }

  Future<void> openFirstMenu(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.pumpAndSettle();
  }

  testWidgets('子菜单：展开一级后点带箭头的项，二级面板出现', (WidgetTester t) async {
    final List<String> hits = <String>[];
    await t.pumpWidget(host(
      DesktopMenuBar(items: submenuMenus(hits), child: const Text('页面内容')),
    ));
    await t.pumpAndSettle();
    await openFirstMenu(t);

    // 一级面板里能看到「音频」，但看不到它的子项
    expect(find.text('音频'), findsOneWidget);
    expect(find.text('读取音频参数...'), findsNothing,
        reason: '子菜单没展开前，子项不该出现');

    // 点「音频」→ 展开二级面板
    await t.tap(find.text('音频'));
    await t.pumpAndSettle();

    expect(find.text('读取音频参数...'), findsOneWidget);
    expect(find.text('转换为 MP3...'), findsOneWidget);
    expect(hits, isEmpty, reason: '点父项只展开，不应触发任何动作');

    // 点二级项 → 触发 + 整个菜单收起
    await t.tap(find.text('转换为 MP3...'));
    await t.pumpAndSettle();
    expect(hits, <String>['mp3']);
    expect(find.text('音频'), findsNothing, reason: '触发后菜单应收起');
  });

  // 注入验证：把 `_openSub` 改成空函数 → 上面三条 findsOneWidget 全红。

  testWidgets('子菜单：键盘 → 展开、← 逐级退回、Esc 逐级关闭', (WidgetTester t) async {
    final List<String> hits = <String>[];
    await t.pumpWidget(host(
      DesktopMenuBar(items: submenuMenus(hits), child: const Text('页面内容')),
    ));
    await t.pumpAndSettle();
    await openFirstMenu(t);

    // 高亮默认在「音频」（第一个可选项），→ 应展开子菜单
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(find.text('读取音频参数...'), findsOneWidget, reason: '→ 应展开子菜单');

    // ← 只收子菜单，一级面板还在
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(find.text('读取音频参数...'), findsNothing, reason: '← 应收起子菜单');
    expect(find.text('音频'), findsOneWidget, reason: '← 不该连一级面板一起收');

    // 再 → 展开，Esc 先收子菜单
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(find.text('读取音频参数...'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('读取音频参数...'), findsNothing);
    expect(find.text('音频'), findsOneWidget, reason: 'Esc 第一次只收子菜单');

    // Esc 第二次才收整个菜单
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('音频'), findsNothing, reason: 'Esc 第二次收一级面板');
  });

  // 注入验证：把 ← 分支里的 `if (_subPanel != null) _removeSub()` 删掉
  // （改成永远 `onSwitchMenu(-1)`）→ 「一级面板还在」那条会红。

  testWidgets('子菜单：↓ 移到带子菜单的项时自动展开，移走时收起', (WidgetTester t) async {
    final List<String> hits = <String>[];
    await t.pumpWidget(host(
      DesktopMenuBar(items: submenuMenus(hits), child: const Text('页面内容')),
    ));
    await t.pumpAndSettle();
    await openFirstMenu(t);

    // 高亮在「音频」→ 先 ↓ 到「设置...」，此时不该有子面板
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(find.text('读取音频参数...'), findsNothing,
        reason: '移到普通项时应收起子面板');

    // ↑ 回到「音频」→ 自动展开
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pumpAndSettle();
    expect(find.text('读取音频参数...'), findsOneWidget,
        reason: '移到带子菜单的项应自动展开（Windows 行为）');
  });

  testWidgets('打勾：checkedWhen 为真时显示勾选图标', (WidgetTester t) async {
    bool isLight = true;
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: <DesktopMenu>[
          DesktopMenu(
            title: '视图(V)',
            mnemonic: 'V',
            items: <DesktopMenuEntry>[
              DesktopMenuEntry.submenu(
                label: '外观',
                children: <DesktopMenuEntry>[
                  DesktopMenuEntry.item(
                    label: '跟随系统',
                    checkedWhen: () => !isLight,
                    onPressed: () {},
                  ),
                  DesktopMenuEntry.item(
                    label: '浅色',
                    checkedWhen: () => isLight,
                    onPressed: () {},
                  ),
                ],
              ),
            ],
          ),
        ],
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();
    await openFirstMenu(t);
    await t.tap(find.text('外观'));
    await t.pumpAndSettle();

    // 「浅色」那一行有勾，且全菜单只有 1 个勾（单选组）
    expect(find.byIcon(Icons.check), findsOneWidget,
        reason: '单选组里只应有一个勾');
    // 勾应在「浅色」这一行内
    final Finder lightRow = find.ancestor(
      of: find.text('浅色'),
      matching: find.byType(Row),
    );
    expect(
      find.descendant(of: lightRow.first, matching: find.byIcon(Icons.check)),
      findsOneWidget,
      reason: '勾应该打在「浅色」这一行',
    );
  });

  // 注入验证：把 `checked` 恒设 false → findsOneWidget 变 findsNothing（红）。
  // 把 checkedWhen 改成恒 true → 「只应有一个勾」变 findsNWidgets(2)（红）。

  testWidgets('动态启用：enabledWhen 为 false 时该项不可点、点了不触发', (WidgetTester t) async {
    final List<String> hits = <String>[];
    bool hasCurrent = false;
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: <DesktopMenu>[
          DesktopMenu(
            title: '编辑(E)',
            mnemonic: 'E',
            items: <DesktopMenuEntry>[
              DesktopMenuEntry.item(
                label: '编辑标签...',
                enabledWhen: () => hasCurrent,
                onPressed: () => hits.add('edit'),
              ),
            ],
          ),
        ],
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();
    await openFirstMenu(t);

    // 没当前项：点了不触发
    await t.tap(find.text('编辑标签...'));
    await t.pumpAndSettle();
    expect(hits, isEmpty, reason: 'enabledWhen=false 时点击不应触发');

    // 模拟「选中了一行」：enabledWhen 是每次渲染求值，重开菜单就该变可点。
    // 注意必须先 Esc 关掉（点灰项不会关菜单），否则 F10 是「切换」会把菜单关掉。
    hasCurrent = true;
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('编辑标签...'), findsNothing, reason: 'Esc 应收起菜单');

    await openFirstMenu(t);
    await t.tap(find.text('编辑标签...'));
    await t.pumpAndSettle();
    expect(hits, <String>['edit'],
        reason: 'enabledWhen 变真后应可点——这正是「用固定 bool 会停在旧状态」的反面');
  });

  // 注入验证：把 `_selectable` 从 `e.isEnabled` 改回 `e.enabled`
  // → 第二条 hits 仍是空（红），因为 enabled 恒为 true 时第一条会误触发。
  //
  // ⚠ 实测发现：只靠鼠标点击的那版用例**抓不住**这个注入（注入后 7 条全绿）。
  // 原因：鼠标路径的 `onTap` 里自己判了 `dim`，与 `_selectable` 无关。
  // 所以下面补了一条**纯键盘**用例，专打 `_selectable` 这条路径。

  testWidgets('动态启用（键盘路径）：灰项不能被方向键选中、回车不触发', (WidgetTester t) async {
    final List<String> hits = <String>[];
    bool hasCurrent = false;
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: <DesktopMenu>[
          DesktopMenu(
            title: '编辑(E)',
            mnemonic: 'E',
            items: <DesktopMenuEntry>[
              DesktopMenuEntry.item(
                label: '编辑标签...',
                enabledWhen: () => hasCurrent,
                onPressed: () => hits.add('edit'),
              ),
            ],
          ),
        ],
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();
    await openFirstMenu(t);

    // 唯一一项是灰的 → `_firstSelectable` 应返回 -1，高亮不存在。
    // 此时回车什么都不该发生（如果 _selectable 判错，回车会触发）。
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(hits, isEmpty,
        reason: '灰项不该被回车触发——这条专打 _selectable 用错字段');

    // 变可点后，重开菜单，回车应触发
    hasCurrent = true;
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await openFirstMenu(t);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(hits, <String>['edit'], reason: '可点后回车应触发');
  });

  testWidgets('破坏性项：danger=true 用红色，普通项不用', (WidgetTester t) async {
    await t.pumpWidget(host(
      DesktopMenuBar(
        items: <DesktopMenu>[
          DesktopMenu(
            title: '编辑(E)',
            mnemonic: 'E',
            items: <DesktopMenuEntry>[
              DesktopMenuEntry.item(label: '普通项', onPressed: () {}),
              DesktopMenuEntry.item(
                label: '删除全部封面、标签、歌词...',
                danger: true,
                onPressed: () {},
              ),
            ],
          ),
        ],
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();
    await openFirstMenu(t);

    Color? colorOf(String label) {
      final Text w = t.widget<Text>(find.text(label));
      return w.style?.color;
    }

    expect(colorOf('删除全部封面、标签、歌词...'), const Color(0xFFD13438),
        reason: '破坏性项必须用 Windows 破坏性红');
    expect(colorOf('普通项'), isNot(const Color(0xFFD13438)),
        reason: '普通项不该被染红');
  });

  testWidgets('Android 隔离：enabled=false 时子菜单也不该出现', (WidgetTester t) async {
    final List<String> hits = <String>[];
    await t.pumpWidget(host(
      DesktopMenuBar(
        enabled: false,
        items: submenuMenus(hits),
        child: const Text('页面内容'),
      ),
    ));
    await t.pumpAndSettle();

    // 安卓走这条路：菜单条一个字都不该出现
    expect(find.text('工具(T)'), findsNothing);
    expect(find.text('音频'), findsNothing);
    expect(find.text('页面内容'), findsOneWidget);
  });
}

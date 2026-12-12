/// 真机（模拟器）上验证「歌词预览能看到全文」的集成测试。
///
/// ## 为什么要有这个文件（单元测试不够吗）
///
/// `test/widget_write_confirm_fulltext_test.dart` 已经在真实 widget 树上
/// 验证了完整逻辑（点箭头 → 展开 → 点入口 → 看到正文）。但那是**宿主测试**，
/// 触摸由 `WidgetTester` 直接投递，绕过了安卓的真实触摸链路。
///
/// 2026-12-11 我踩过一次：定位按钮的逻辑单测全绿，但用 `adb input tap`
/// 在模拟器上怎么都点不出来（后来查明是底部抽屉的手势层吞了事件）。
/// 所以这类「用户点了没反应」的问题，必须在真机上再过一遍。
///
/// 这个文件用 `integration_test` 在真实设备上跑，触摸走真实链路。
///
/// 跑法：
///   flutter test integration_test/write_confirm_fulltext_test.dart -d <设备>
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/core/tx/write_preview.dart';
import 'package:musicorganizer/feature/common/write_confirm_sheet.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // 模拟「批量歌词 → 确认写入」里的一条歌词变更：摘要 + 完整歌词在 payload
  WriteTarget lyricsTarget() {
    const String body = '[00:00.480]站在光里三个星期\n'
        '[00:04.120]你走过的路我都记得\n'
        '[00:08.900]风把名字吹散了\n'
        '[00:12.300]我还站在原处';
    return WriteTarget(
      docId: 'r/a.mp3',
      name: 'a.mp3',
      path: 'a.mp3',
      kind: WriteKind.lyrics,
      note: '网易云 · 带时间轴 · 置信度 95%',
      lines: <WriteLine>[
        WriteLine(
          label: '内嵌歌词',
          oldText: '（空）',
          newText: '[00:00.480]站在光里三个星期 …（共 4 行）',
          key: 'lyrics',
          payload: body,
        ),
      ],
    );
  }

  testWidgets('真机：点箭头展开卡片 → 点入口看到完整歌词', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.dark, dark: true),
      home: Scaffold(
        body: Builder(
          builder: (BuildContext ctx) => Center(
            child: TextButton(
              onPressed: () => WriteConfirmSheet.show(
                ctx,
                title: '确认写入歌词',
                targets: <WriteTarget>[lyricsTarget()],
                commitLabel: '写入',
                unit: '首',
              ),
              child: const Text('打开确认面板'),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开确认面板'));
    await tester.pumpAndSettle();

    // ① 卡片默认收起：应看到 expand_more 箭头
    expect(find.byIcon(Icons.expand_more), findsOneWidget,
        reason: '卡片默认应收起');

    // ② 点箭头展开（这是用户报「点不开」时最可能点的位置）
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.expand_less), findsOneWidget,
        reason: '真机上点箭头必须能展开');

    // ③ 出现「点开看全文」入口
    expect(find.textContaining('点开看内嵌歌词全文'), findsOneWidget,
        reason: '展开后应有查看完整歌词的入口');

    // ④ 点入口 → 看到正文里摘要没有的那几行
    await tester.tap(find.textContaining('点开看内嵌歌词全文'));
    await tester.pumpAndSettle();

    expect(find.textContaining('风把名字吹散了'), findsOneWidget,
        reason: '点开后必须能看到完整歌词正文（用户 2026-12-12 的核心诉求）');
    expect(find.textContaining('我还站在原处'), findsOneWidget);

    // ⑤ 再点收起
    await tester.tap(find.textContaining('收起内嵌歌词'));
    await tester.pumpAndSettle();
    expect(find.textContaining('风把名字吹散了'), findsNothing,
        reason: '收起后不该还留着全文');

    // ignore: avoid_print
    print('[lyrics-fulltext] 真机验证通过：箭头可点 / 全文可见 / 可收起');
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/core/tx/write_preview.dart';
import 'package:musicorganizer/feature/common/write_confirm_sheet.dart';

/// 「写入确认面板」的歌词全文查看能力（2026-12-12 新增）。
///
/// ## 这条测试守的是什么
///
/// 用户原话：「歌词预览点不开，看不到歌词内容」。
///
/// 查到两个真问题：
/// 1. **界面从没读过 `payload`**：`oldText`/`newText` 在构造时就被压成一行
///    摘要（`作词：一往无前 …（共 4 行）`），完整歌词只存在 `payload` 里，
///    而 `_line` 只渲染 `oldShown → newShown`。所以就算展开了卡片，
///    看到的也永远是一行摘要。
/// 2. **点展开箭头没反应**：`InkWell` 只包住中间那段文字，右侧的
///    `expand_more` 箭头在它外面。用户很可能是点的箭头。
///
/// ## 抗假绿
///
/// 把 `_fullTextOf` 改成恒返回空串 → 第 2、3 条红；
/// 把箭头挪回 `InkWell` 外面 → 第 4 条红（点箭头后断言不通过）。
void main() {
  /// 造一个歌词写入项：oldText/newText 是摘要，payload 是全文。
  WriteTarget lyricsTarget({String full = ''}) {
    const String body = '[00:00.480]站在光里三个星期\n'
        '[00:04.120]你走过的路我都记得\n'
        '[00:08.900]风把名字吹散了\n'
        '[00:12.300]我还站在原处';
    final String text = full.isEmpty ? body : full;
    return WriteTarget(
      docId: 'r/a.mp3',
      name: 'a.mp3',
      path: 'a.mp3',
      kind: WriteKind.lyrics,
      note: '网易云 · 带时间轴 · 置信度 95%',
      lines: <WriteLine>[
        WriteLine(
          label: '内嵌歌词',
          // 与真实调用方一致：摘要只留头一行 + 行数
          oldText: '（空）',
          newText: '[00:00.480]站在光里三个星期 …（共 4 行）',
          key: 'lyrics',
          payload: text,
        ),
      ],
    );
  }

  Future<void> pumpSheet(WidgetTester tester, List<WriteTarget> targets,
      {bool expandAll = false}) async {
    await tester.pumpWidget(MaterialApp(
      theme: MoTheme.build(MoPalette.dark, dark: true),
      home: Scaffold(
        body: Builder(
          builder: (BuildContext ctx) => TextButton(
            onPressed: () => WriteConfirmSheet.show(
              ctx,
              title: '确认写入歌词',
              targets: targets,
              commitLabel: '写入',
              unit: '首',
              expandAll: expandAll,
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  testWidgets('展开后能看到「点开看完整歌词」入口', (WidgetTester tester) async {
    final List<WriteTarget> t = <WriteTarget>[lyricsTarget()];
    await pumpSheet(tester, t, expandAll: true);

    // 卡片已展开（expandAll），应出现全文入口
    expect(find.textContaining('点开看内嵌歌词全文'), findsOneWidget,
        reason: '必须有查看完整歌词的入口（用户 2026-12-12 反馈看不到内容）');
    // 入口要写明行数，让用户知道有多长
    expect(find.textContaining('4 行'), findsWidgets);
  });

  testWidgets('点入口 → 展开完整歌词（能看到正文，不只是一行摘要）',
      (WidgetTester tester) async {
    final List<WriteTarget> t = <WriteTarget>[lyricsTarget()];
    await pumpSheet(tester, t, expandAll: true);

    // 展开前：正文不应出现（只显示摘要里那一行 + 省略号）
    expect(find.textContaining('风把名字吹散了'), findsNothing,
        reason: '未展开时不该渲染全文');

    await tester.tap(find.textContaining('点开看内嵌歌词全文'));
    await tester.pumpAndSettle();

    // 展开后：能看到正文的**其它行**（摘要里没有的）
    expect(find.textContaining('风把名字吹散了'), findsOneWidget,
        reason: '展开后必须能看到完整歌词，这是用户要的');
    expect(find.textContaining('我还站在原处'), findsOneWidget);
    // 按钮变成「收起」
    expect(find.textContaining('收起内嵌歌词'), findsOneWidget);
  });

  testWidgets('再点一下能收起', (WidgetTester tester) async {
    final List<WriteTarget> t = <WriteTarget>[lyricsTarget()];
    await pumpSheet(tester, t, expandAll: true);

    await tester.tap(find.textContaining('点开看内嵌歌词全文'));
    await tester.pumpAndSettle();
    expect(find.textContaining('风把名字吹散了'), findsOneWidget);

    await tester.tap(find.textContaining('收起内嵌歌词'));
    await tester.pumpAndSettle();
    expect(find.textContaining('风把名字吹散了'), findsNothing,
        reason: '收起后不该还留着全文');
  });

  testWidgets('点卡片右侧的展开箭头也能展开（原来点它没反应）',
      (WidgetTester tester) async {
    // 不 expandAll：卡片默认收起
    final List<WriteTarget> t = <WriteTarget>[lyricsTarget()];
    await pumpSheet(tester, t);

    // 收起时是 expand_more，且卡片内容（歌词行）不渲染
    expect(find.byIcon(Icons.expand_more), findsOneWidget);
    expect(find.textContaining('内嵌歌词'), findsNothing);

    // **点箭头本身**——这正是用户会点的位置
    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.expand_less), findsOneWidget,
        reason: '点箭头应该真的能展开（2026-12-12 修的 bug）');
    expect(find.textContaining('点开看内嵌歌词全文'), findsOneWidget,
        reason: '展开后应有全文入口');
  });

  testWidgets('没有 payload 的行不出现全文入口（如 .lrc 标记行）',
      (WidgetTester tester) async {
    final WriteTarget t = WriteTarget(
      docId: 'r/b.mp3',
      name: 'b.mp3',
      kind: WriteKind.lyrics,
      lines: <WriteLine>[
        WriteLine(
          label: '同名 .lrc',
          oldText: '（随内嵌歌词一起写）',
          newText: '写入 b.lrc',
          key: '__lrc',
          // 无 payload
        ),
      ],
    );
    await pumpSheet(tester, <WriteTarget>[t], expandAll: true);

    expect(find.textContaining('点开看'), findsNothing,
        reason: '没有全文的行不该画入口（点了也没东西看）');
    // 这一行本身正常显示。
    //
    // **注意用 RichText 找，不能用 find.textContaining**：`_line` 用
    // RichText 渲染「标签：旧值 → 新值」，它的内容不在 Text 里，
    // `textContaining` 匹配不到（第一版就是这么失败的，加探针才看清）。
    final bool shown = tester
        .widgetList<RichText>(find.byType(RichText))
        .any((RichText r) => r.text.toPlainText().contains('同名 .lrc'));
    expect(shown, isTrue, reason: '这一行应该正常渲染出来');
  });

  testWidgets('payload 是二进制（封面）时不误判为文本',
      (WidgetTester tester) async {
    final WriteTarget t = WriteTarget(
      docId: 'r/c.mp3',
      name: 'c.mp3',
      kind: WriteKind.cover,
      lines: <WriteLine>[
        WriteLine(
          label: '封面',
          oldText: '（空）',
          newText: '新封面 120 KB',
          payload: <int>[1, 2, 3, 4, 5],
        ),
      ],
    );
    await pumpSheet(tester, <WriteTarget>[t], expandAll: true);

    expect(find.textContaining('点开看'), findsNothing,
        reason: '封面字节不是文本，不该出现「查看全文」入口');
  });
}

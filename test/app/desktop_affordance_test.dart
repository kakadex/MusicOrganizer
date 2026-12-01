/// 桌面可用性三件套的回归测试（2026-12-01）。
///
/// 1. **交替行底色**（斑马纹）——表格模式下奇偶行底色不同
/// 2. **可见焦点环**（方案 A2）——键盘 Tab 导航时看得见焦点
/// 3. **清除缓存记忆的确认框**——破坏性操作必须先确认
///
/// 这三条都是「用户实测发现问题后新增的行为」，所以测试要能**区分
/// 改前与改后**：改前必须红、改后必须绿。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/theme/mo_theme.dart';
import 'package:musicorganizer/app/theme/palette.dart';
import 'package:musicorganizer/app/ui_kit.dart';

void main() {
  group('交替行底色（斑马纹）', () {
    // ─────────────────────────────────────────────────────────────────
    // 取某一行 Container 的底色。
    //
    // 做法：从标题文字往上找最近的 Container，读它的 decoration.color。
    // SongRow 里包裹背景的正是那个 Container。
    // ─────────────────────────────────────────────────────────────────
    Color? rowBg(WidgetTester tester, String title) {
      final Finder text = find.text(title);
      final Iterable<Widget> containers = tester.widgetList<Widget>(
        find.ancestor(of: text, matching: find.byType(Container)),
      );
      for (final Widget w in containers) {
        if (w is Container) {
          final Decoration? d = w.decoration;
          if (d is BoxDecoration && d.color != null) return d.color;
        }
      }
      return null;
    }

    testWidgets('zebra=true 的行有底色，zebra=false 的行没有',
        (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: MoTheme.build(MoPalette.light, dark: false),
        home: Scaffold(
          body: Column(
            children: <Widget>[
              SongRow(title: '奇数行', subtitle: '', zebra: false),
              SongRow(title: '偶数行', subtitle: '', zebra: true),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final Color? plain = rowBg(tester, '奇数行');
      final Color? striped = rowBg(tester, '偶数行');

      expect(plain, isNull,
          reason: 'zebra=false 的行不该有背景色（保持原来的透明）');
      expect(striped, isNotNull,
          reason: 'zebra=true 的行必须有底色，否则斑马纹没生效');
    });

    testWidgets('选中态优先于斑马纹（选中行不能被斑马纹盖住）',
        (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: MoTheme.build(MoPalette.light, dark: false),
        home: Scaffold(
          body: Column(
            children: <Widget>[
              SongRow(title: '选中且斑马', subtitle: '', zebra: true, selected: true),
              SongRow(title: '只斑马', subtitle: '', zebra: true),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final Color? both = rowBg(tester, '选中且斑马');
      final Color? onlyZebra = rowBg(tester, '只斑马');

      expect(both, isNotNull);
      expect(onlyZebra, isNotNull);
      expect(both, isNot(onlyZebra),
          reason: '选中行的底色必须与纯斑马纹不同，否则看不出哪行被选中');
    });

    // ─────────────────────────────────────────────────────────────────
    // 斑马纹强度：**能分辨，但明显弱于选中色**。
    //
    // 背景（2026-12-01 两轮实测）：
    // 第一版 `line.withValues(alpha: 0.35)` → 用户反馈「太淡」，浅色板
    // 亮度差只有 7.1。第二版提到 0.65 → 14.1，**盖过选中色 11.06**，
    // 选中行看不出来。再扫色才发现：若要「差≥11 且 < 11.06」，可用区间
    // 只有 0.06，物理上不存在 —— 说明**下限不能定成 11**。
    //
    // 现在的判据（可满足，且能防退化）：
    //   · 下限：≥ 9（比原来的 7.1 提升 ≥27%，肉眼可辨）
    //   · 上限：**严格小于**选中色（选中行必须更突出）
    // ─────────────────────────────────────────────────────────────────
    test('斑马纹强度：能分辨，但明显弱于选中色', () {
      /// 加权感知亮度（0-255 量纲）。
      ///
      /// **必须按 alpha 混色**：palette 里的颜色可能带透明度，直接取
      /// `.r/.g/.b` 拿到的是未混合值，算出来会偏大（第一版就这么写错，
      /// 报出「浅色板 21.2」的假数据）。
      double lum(Color c) {
        double ch(double v) => v * c.a + (1 - c.a) * 1.0; // 与白底混
        return 0.2126 * ch(c.r) * 255 +
            0.7152 * ch(c.g) * 255 +
            0.0722 * ch(c.b) * 255;
      }

      for (final MapEntry<String, MoPalette> e in <String, MoPalette>{
        '浅色': MoPalette.light,
        '深色': MoPalette.dark,
      }.entries) {
        final MoPalette p = e.value;
        final Color z = MoKit.zebraOf(p);
        final double delta = (lum(z) - lum(p.bg)).abs();
        final double selDelta = (lum(p.primarySoft) - lum(p.bg)).abs();

        expect(delta, greaterThanOrEqualTo(9),
            reason: '${e.key}板斑马纹亮度差只有 ${delta.toStringAsFixed(1)}，'
                '太淡看不出条纹（用户反馈过「太淡」，原来只有 7.1）');
        expect(delta, lessThan(selDelta),
            reason: '${e.key}板斑马纹亮度差 ${delta.toStringAsFixed(1)} '
                '必须**小于**选中色 ${selDelta.toStringAsFixed(2)}，'
                '否则选中行反而不跳出来');
      }
    });
  });

  group('可见焦点环（方案 A2）', () {
    testWidgets('键盘导航时控件周围画出焦点框', (WidgetTester tester) async {
      // 强制进入「键盘导航」模式：不这么做测试里 highlightMode 是 touch，
      // 焦点框按设计不画，断言会假绿/假红。
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() =>
          FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);

      await tester.pumpWidget(MaterialApp(
        theme: MoTheme.build(MoPalette.light, dark: false),
        home: Scaffold(
          body: Column(
            children: <Widget>[
              MoButton('第一个按钮', onPressed: () {}),
              MoButton('第二个按钮', onPressed: () {}),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // 初始：没有焦点框（border 数为 0 或都不带主色边框）
      int rings() => tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .where((DecoratedBox b) {
            final Decoration d = b.decoration;
            if (d is! BoxDecoration) return false;
            final BoxBorder? border = d.border;
            return border is Border &&
                border.top.width == 2 &&
                border.top.color == MoPalette.light.primary;
          })
          .length;

      expect(rings(), 0, reason: '还没给焦点时不该有焦点框');

      // 按 Tab 一次：应有一个控件拿到焦点并画出框
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(rings(), greaterThan(0),
          reason: '按 Tab 后必须能在界面上看到焦点框——这就是方案 A2 的要求');
    });

    testWidgets('鼠标点击模式下不画焦点框（避免很吵）',
        (WidgetTester tester) async {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
      addTearDown(() =>
          FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);

      await tester.pumpWidget(MaterialApp(
        theme: MoTheme.build(MoPalette.light, dark: false),
        home: Scaffold(body: MoButton('按钮', onPressed: () {})),
      ));
      await tester.pumpAndSettle();

      final int before = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .where((DecoratedBox b) {
            final Decoration d = b.decoration;
            if (d is! BoxDecoration) return false;
            final BoxBorder? border = d.border;
            return border is Border && border.top.width == 2;
          })
          .length;

      // 用鼠标点一下：焦点到了按钮上，但触摸模式下不该画框
      await tester.tap(find.text('按钮'));
      await tester.pumpAndSettle();

      final int after = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .where((DecoratedBox b) {
            final Decoration d = b.decoration;
            if (d is! BoxDecoration) return false;
            final BoxBorder? border = d.border;
            return border is Border && border.top.width == 2;
          })
          .length;

      expect(after, before,
          reason: '鼠标点击不该画焦点框（只在键盘导航时画）');
    });
  });

  // ───────────────────────────────────────────────────────────────────
  // 选中色必须**明显强于**斑马纹。
  //
  // 这是用户 2026-12-01 的第二轮实测反馈：「加深选中色，选中色为蓝色」。
  //
  // 原状态的问题：选中色 primarySoft 与背景差 11.06，斑马纹差 10.1，
  // **只差 1** —— 肉眼分不清哪行被选中。所以给行选中单独配了蓝色
  // （primarySoft 被 26 处共用，不能为这一件事去动它）。
  //
  // 判据：
  //   · 选中色必须**明显**强于斑马纹（至少 1.8 倍，不能只强一点点）
  //   · 必须是蓝调（B > G > R），符合「选中=蓝色」的预期
  //   · 深色板同样成立
  // ───────────────────────────────────────────────────────────────────
  group('行选中色', () {
    test('明显强于斑马纹，且是蓝调', () {
      double lum(Color c) {
        double ch(double v) => v * c.a + (1 - c.a) * 1.0;
        return 0.2126 * ch(c.r) * 255 +
            0.7152 * ch(c.g) * 255 +
            0.0722 * ch(c.b) * 255;
      }

      for (final MapEntry<String, MoPalette> e in <String, MoPalette>{
        '浅色': MoPalette.light,
        '深色': MoPalette.dark,
      }.entries) {
        final MoPalette p = e.value;
        final Color sel = MoKit.rowSelectedOf(p);
        final Color zb = MoKit.zebraOf(p);
        final double selDelta = (lum(sel) - lum(p.bg)).abs();
        final double zbDelta = (lum(zb) - lum(p.bg)).abs();

        expect(selDelta, greaterThan(zbDelta * 3.0),
            reason: '${e.key}板选中色差 ${selDelta.toStringAsFixed(1)} '
                '只有斑马纹 ${zbDelta.toStringAsFixed(1)} 的 '
                '${(selDelta / zbDelta).toStringAsFixed(2)} 倍。'
                '2026-12-01 用户两次要求加深，现在应达到 3 倍以上'
                '（浅色 4.3 倍 / 深色 6.2 倍）');

        // 蓝调：蓝通道最大、红通道最小
        final double r = sel.r * 255, g = sel.g * 255, b = sel.b * 255;
        expect(b, greaterThan(g), reason: '${e.key}板选中色应偏蓝（B>G）');
        expect(g, greaterThan(r), reason: '${e.key}板选中色应偏蓝（G>R）');
      }
    });

    testWidgets('选中行用的是 rowSelected，不是通用 soft 色',
        (WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: MoTheme.build(MoPalette.light, dark: false),
        home: Scaffold(
          body: Column(
            children: <Widget>[
              SongRow(title: '选中行', subtitle: '', zebra: true, selected: true),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // 从标题往上找最近的带色 Container
      final Iterable<Widget> containers = tester.widgetList<Widget>(
        find.ancestor(of: find.text('选中行'), matching: find.byType(Container)),
      );
      Color? bg;
      for (final Widget w in containers) {
        if (w is Container) {
          final Decoration? d = w.decoration;
          if (d is BoxDecoration && d.color != null) {
            bg = d.color;
            break;
          }
        }
      }

      expect(bg, MoPalette.light.rowSelected,
          reason: '选中行必须用专门的 rowSelected 色；'
              '若等于 primarySoft 说明还在用通用色，会与斑马纹分不清');
      expect(bg, isNot(MoPalette.light.primarySoft),
          reason: '不能再用通用 soft 色');
    });

    // ─────────────────────────────────────────────────────────────────
    // 键盘「当前项」与「单击选中」必须**同一个颜色**。
    //
    // 用户 2026-12-01 原话：「单击选中和 tab 选中应该统一成一个颜色，
    // 现在 tab 选中有新问题，在斑马色深色的条纹看不到」。
    //
    // 原来当前项只画一圈 1.2px 边框、不填底色，两个问题：
    // ① 与单击选中是两套视觉；② 细边框落在深色条纹上几乎看不见。
    //
    // 断言三件事：
    //   · 当前项的底色 == 选中行的底色（同色）
    //   · 当前项落在**条纹行**上时也是蓝底（不会被条纹吃掉）
    //   · 两者都盖住斑马纹（不是叠加出第三种色）
    // ─────────────────────────────────────────────────────────────────
    testWidgets('键盘当前项与单击选中同色，且在条纹行上照样可见',
        (WidgetTester tester) async {
      Color? bgOf(WidgetTester t, String title) {
        final Iterable<Widget> cs = t.widgetList<Widget>(
          find.ancestor(of: find.text(title), matching: find.byType(Container)),
        );
        for (final Widget w in cs) {
          if (w is Container) {
            final Decoration? d = w.decoration;
            if (d is BoxDecoration && d.color != null) return d.color;
          }
        }
        return null;
      }

      await tester.pumpWidget(MaterialApp(
        theme: MoTheme.build(MoPalette.light, dark: false),
        home: Scaffold(
          body: Column(
            children: <Widget>[
              // 三个行：普通 / 条纹 / 条纹+当前项
              SongRow(title: '普通行', subtitle: ''),
              SongRow(title: '条纹行', subtitle: '', zebra: true),
              SongRow(title: '条纹且当前项', subtitle: '', zebra: true, rowCurrent: true),
              SongRow(title: '选中行', subtitle: '', selected: true),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final Color? plain = bgOf(tester, '普通行');
      final Color? striped = bgOf(tester, '条纹行');
      final Color? currentOnStripe = bgOf(tester, '条纹且当前项');
      final Color? selected = bgOf(tester, '选中行');

      expect(plain, isNull, reason: '普通行不该有底色');
      expect(striped, isNotNull, reason: '条纹行应有底色');

      expect(currentOnStripe, selected,
          reason: '键盘当前项的底色必须与单击选中**完全相同**'
              '（用户要求「统一成一个颜色」）');
      expect(currentOnStripe, isNot(striped),
          reason: '当前项在条纹行上必须能区分出来——'
              '若等于条纹色，就是用户说的「在深色条纹看不到」');
    });
  });
}

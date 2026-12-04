import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';

import '../core/log/log.dart';
import '../core/model/task_control.dart';
import '../core/task/task_center.dart';
import 'repo.dart';
import 'row_geometry.dart';
import 'theme/mo_colors.dart';
import 'theme/palette.dart';

/// 设计常量与通用组件。
///
/// 三条视觉纪律（改版就是照这三条改）：
/// 1. **不靠描边分层**：卡片用比页面更亮的底色 + 大圆角，不用 1px 边框（满屏灰线最显廉价）；
/// 2. **字号只有 5 档**：11 辅助 / 13 正文 / 15 标题 / 17 页标题 / 22 大标题；
/// 3. **主色只给主操作与选中态**，其余一律次级文字色。
abstract final class MoKit {
  // ---- 尺寸 ----
  static const double radiusCard = 16;
  static const double radiusRow = 12;
  static const double gap = 12;
  static const double pagePad = 16;
  static const double rowHeight = 64;

  // ---- 桌面密度（0.3.9 第二期）----
  //
  // 手机行高 60dp（拇指点得到、看得到），桌面行高 44dp（鼠标精确、一屏多显示
  // 约 40%）。所有依赖行高的地方都从 [rowExtent] 取，不要写死数字。
  static const double phoneRowExtent = 60;
  static const double desktopRowExtent = 44;

  /// 当前平台的行高。
  static double rowExtentFor({required bool desktop, double textScale = 1.0}) =>
      (desktop ? desktopRowExtent : phoneRowExtent) * textScale;

  /// 曲目封面的显示边长（桌面缩到 34，手机保持 46）。
  static double coverSizeFor({required bool desktop}) => desktop ? 34 : 46;

  /// 曲目行内边距（桌面更紧凑）。
  static EdgeInsets rowPaddingFor({required bool desktop}) => desktop
      ? const EdgeInsets.symmetric(horizontal: 10, vertical: 4)
      : const EdgeInsets.symmetric(horizontal: 8, vertical: 7);

  // ---- 字阶 ----
  static const double fsCaption = 11;
  static const double fsBody = 13;
  static const double fsTitle = 15;
  static const double fsPage = 17;
  static const double fsHuge = 22;

  // ---- 颜色 ----
  //
  // 0.3.17：全部取自当前主题的色板（`MoColors` extension），不再用
  // `withValues(alpha:)` 或写死色值。原因有两条：
  // 1. 透明色叠在不同底色上对比度不可控（亮色下 faint 只有 2.4:1，正文级的
  //    `sub` 也只有 4.4:1，用户在桌面端看 11px 辅助字发虚）；
  // 2. 硬编码的 ok / warn 不随深浅切换（暗底上偏灰），而且三套配色时代没人
  //    记得改这三处。
  //
  // 取不到 extension 时（个别测试直接 `MaterialApp` 起页面）退回按明暗选固定
  // 色板，不让它变成 `!` 空断言崩溃。
  static MoPalette _palette(BuildContext c) {
    final MoColors? ext = Theme.of(c).extension<MoColors>();
    if (ext != null) return ext.palette;
    return Theme.of(c).brightness == Brightness.dark
        ? MoPalette.dark
        : MoPalette.light;
  }

  static Color bg(BuildContext c) => _palette(c).bg;
  static Color card(BuildContext c) => _palette(c).card;
  static Color text(BuildContext c) => _palette(c).text;
  static Color body(BuildContext c) => _palette(c).body;
  static Color primary(BuildContext c) => _palette(c).primary;

  /// 文字 / 图标上的强调色（暗底上比 [primary] 更亮，对比度达标）。
  static Color primaryOnSurface(BuildContext c) =>
      _palette(c).onSurfacePrimary;
  static Color sub(BuildContext c) => _palette(c).sub;

  /// 第三级弱化（占位 / 禁用）；实色，对底色 ≥3:1。
  static Color faint(BuildContext c) => _palette(c).faint;
  static Color line(BuildContext c) => _palette(c).line;

  /// 主色的浅底容器（胶囊 / 选中态）。
  static Color soft(BuildContext c) => _palette(c).primarySoft;

  /// 交替行底色（斑马纹）。
  ///
  /// 取自 [MoPalette.zebra]（专门的字段，**不是**拿 [MoPalette.line] 调透明度）。
  ///
  /// ## 为什么改成了独立字段（2026-12-01，两轮实测）
  ///
  /// 第一版：`line.withValues(alpha: 0.35)` → 用户反馈「**太淡**」。
  /// 补算实际渲染值：浅色板亮度差仅 **7.1**，比选中色（11.1）还淡。
  ///
  /// 第二版：alpha 提到 0.65 → 浅色板 14.1，**反而盖过选中色 11.1**，
  /// 选中行看不出。再扫一遍发现浅色板根本没有可用区间：
  ///
  /// | alpha | 浅色板亮度差 | 判定 |
  /// |---|---|---|
  /// | 0.35 | 7.1 | 偏淡 |
  /// | 0.50 | 10.2 | 偏淡 |
  /// | **0.55** | **11.9** | **已盖过选中色 11.1** |
  ///
  /// 根因：`line` 在浅色板只比背景深一点点（#DFE3EC vs #F7F8FB），
  /// 动态范围不够；而且它的职责注释写着「装饰用，不承担分层职责」，
  /// 拿它做行分层本来就是误用。
  ///
  /// 所以改成**独立的中性灰字段**，明暗两套各自取值（见 palette.dart）。
  static Color zebra(BuildContext c) => zebraOf(_palette(c));

  /// 交替行底色的**纯函数**形态（不依赖 BuildContext）。
  ///
  /// 拆出来是为了可测：`zebra(context)` 只能在 widget 树里调，
  /// 而「这个颜色与背景的亮度差够不够」是纯算术，不该为了断言它
  /// 去搭一棵树。测试直接用调色板调这个。
  static Color zebraOf(MoPalette p) => p.zebra;

  /// 曲目行选中底色（桌面表格专用）。
  ///
  /// 与 [soft] 的区别：`soft`（primarySoft）被 26 处共用（按钮禁用、
  /// chip、滑块轨道、文字选区…），不能为「行选中看不清」这一件事
  /// 去动它。行选中单独一个色，见 [MoPalette.rowSelected]。
  static Color rowSelected(BuildContext c) => _palette(c).rowSelected;

  /// 纯函数形态，便于测试直接断言色值关系。
  static Color rowSelectedOf(MoPalette p) => p.rowSelected;

  static Color ok(BuildContext c) => _palette(c).ok;
  static Color warn(BuildContext c) => _palette(c).warn;
  static Color err(BuildContext c) => _palette(c).err;
}

/// 页面标题（大标题 + 一行说明）。
///
/// [leading] 放左侧入口（设置齿轮 / 返回箭头）；[centerTitle] 让标题居中 ——
/// 主界面用它把「音乐库」摆到顶部正中，左右各留一个按钮位保证不偏。
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleWidget,
    this.actions,
    this.leading,
    this.centerTitle = false,
  });

  final String title;
  final String? subtitle;

  /// 副标题用 widget 给（优先于 [subtitle]）。
  ///
  /// 用于「只有副标题一行在变」的高频刷新场景（读标签进度）：传一个
  /// `ValueListenableBuilder` 进来，进度变化只重建这一行，不会连带把
  /// 整个头部（标题 / 图标按钮）重建一遍。
  final Widget? subtitleWidget;
  final List<Widget>? actions;
  final Widget? leading;
  final bool centerTitle;

  @override
  Widget build(BuildContext context) {
    final Widget? sub = subtitleWidget ??
        ((subtitle != null && subtitle!.isNotEmpty)
            ? Text(subtitle!,
                textAlign: centerTitle ? TextAlign.center : TextAlign.start,
                style: TextStyle(
                    fontSize: MoKit.fsCaption, color: MoKit.sub(context)))
            : null);
    final Widget titleBlock = Column(
      crossAxisAlignment:
          centerTitle ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(title,
            textAlign: centerTitle ? TextAlign.center : TextAlign.start,
            style: TextStyle(
                fontSize: MoKit.fsHuge,
                fontWeight: FontWeight.w600,
                color: MoKit.text(context))),
        if (sub != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: sub,
          ),
      ],
    );

    return Padding(
      // 顶部只留 4：主界面标题要贴近状态栏，上面留 14 会显得空
      padding: const EdgeInsets.fromLTRB(MoKit.pagePad, 4, MoKit.pagePad, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          if (leading != null)
            leading!
          else if (centerTitle)
            const SizedBox(width: 52),
          Expanded(
            child: centerTitle ? Center(child: titleBlock) : titleBlock,
          ),
          if (actions != null)
            ...actions!
          else if (centerTitle)
            const SizedBox(width: 52),
        ],
      ),
    );
  }
}

/// 卡片：无描边、大圆角、可选标题与右侧动作。
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    this.title,
    this.subtitle,
    this.trailing,
    required this.children,
    this.padding = const EdgeInsets.all(14),
  });

  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(MoKit.pagePad, 0, MoKit.pagePad, MoKit.gap),
      padding: padding,
      decoration: BoxDecoration(
        color: MoKit.card(context),
        borderRadius: BorderRadius.circular(MoKit.radiusCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (title != null)
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(title!,
                          style: TextStyle(
                              fontSize: MoKit.fsTitle,
                              fontWeight: FontWeight.w600,
                              color: MoKit.text(context))),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(subtitle!,
                              style: TextStyle(
                                  fontSize: MoKit.fsCaption,
                                  color: MoKit.sub(context))),
                        ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
          if (title != null) const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

/// 给可聚焦控件套一圈**可见焦点框**（2026-12-01，方案 A2）。
///
/// ## 为什么要自己画
///
/// `ThemeData.focusColor` 只作用于 Material 的**水波纹叠色**——按钮本身是
/// 填充色时，那层叠色几乎看不出来；`MoTile` / `MoChip` 更是自绘容器。
/// 方案验收标准 A2 要求「按 3 次 Tab，每个焦点都要**肉眼可见**」，
/// 光靠主题色达不到。
///
/// ## 行为
///
/// 只在**键盘导航**时显示（`FocusManager.instance.highlightMode ==
/// FocusHighlightMode.traditional`）：鼠标点击控件也会让它获得焦点，
/// 那时画框会显得很吵（Windows 资源管理器同样只在键盘操作时画框）。
///
/// 边框画在**外面**（`Stack` + `Positioned.fill`），不占布局空间，
/// 套上去不会把原有尺寸撑大、不会引起错位。
class MoFocusRing extends StatelessWidget {
  const MoFocusRing({
    super.key,
    required this.child,
    this.radius = 12,
    this.focusNode,
  });

  final Widget child;

  /// 框的圆角，应与被包裹控件的圆角一致。
  final double radius;

  /// 可选的焦点节点：控件自己已有 FocusNode 时传进来，避免嵌套两层。
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final Color c = MoKit.primary(context);
    Widget ring(BuildContext ctx, Widget? inner) {
      final bool focused = Focus.of(ctx).hasFocus;
      // 只在键盘导航模式下画，鼠标点击不画
      final bool keyboard =
          FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
      if (!focused || !keyboard) return inner ?? const SizedBox.shrink();
      return Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          ?inner,
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: c, width: 2),
                  borderRadius: BorderRadius.circular(radius),
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (focusNode != null) {
      return Focus(
        focusNode: focusNode,
        child: Builder(builder: (BuildContext ctx) => ring(ctx, child)),
      );
    }
    // 不传节点时：包一个 Focus，让整个控件成为一个可 Tab 到达的目标。
    return Focus(
      child: Builder(builder: (BuildContext ctx) => ring(ctx, child)),
    );
  }
}

/// 一行设置项：图标 + 标题 + 副标题 + 右侧。
class MoTile extends StatelessWidget {
  const MoTile({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleWidget,
    this.icon,
    this.trailing,
    this.onTap,
    this.danger = false,
  });

  final String title;
  final String? subtitle;

  /// 副标题用 widget 给（优先于 [subtitle]）。
  ///
  /// 用于「只有副标题一行在变」的高频刷新场景（垃圾扫描进度）：传一个
  /// `ValueListenableBuilder` 进来，进度变化只重建这一行。
  final Widget? subtitleWidget;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final Color fg = danger ? MoKit.err(context) : MoKit.text(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(MoKit.radiusRow),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: <Widget>[
            if (icon != null)
              Container(
                width: 34,
                height: 34,
                margin: const EdgeInsets.only(right: 12),
                decoration: BoxDecoration(
                  color: danger ? MoKit.err(context).withValues(alpha: 0.10) : MoKit.soft(context),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: danger ? MoKit.err(context) : MoKit.primary(context)),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title,
                      style: TextStyle(
                          fontSize: MoKit.fsTitle, fontWeight: FontWeight.w500, color: fg)),
                  if (subtitleWidget != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: subtitleWidget!,
                    )
                  else if (subtitle != null && subtitle!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle!,
                          style: TextStyle(fontSize: MoKit.fsCaption, color: MoKit.sub(context))),
                    ),
                ],
              ),
            ),
            ?trailing,
            if (onTap != null)
              Icon(Icons.chevron_right, size: 18, color: MoKit.faint(context)),
          ],
        ),
      ),
    );
  }
}

/// 封面方块（48dp，圆角 8，无图时显示音符占位）。
class CoverBox extends StatelessWidget {
  /// 解码失败诊断（0.2.100）：只记前若干条，避免滚屏时刷爆日志。
  static int _decodeErrShown = 0;
  static int _decodeErrCount = 0;
  static void _logDecodeError(int bytesLen, Object e) {
    _decodeErrCount++;
    if (_decodeErrShown < 8) {
      _decodeErrShown++;
      Log.info('[CoverDecode] 解码失败 #$_decodeErrCount '
          'bytes=$bytesLen err=${e.runtimeType}: $e');
    }
  }

  /// 解码失败汇总（排查用）。
  static String decodeErrorSummary() =>
      '解码失败 $_decodeErrCount 次（已显示 $_decodeErrShown 条）';
  const CoverBox({super.key, this.bytes, this.size = 46});

  final Uint8List? bytes;
  final double size;

  /// 预热用的 provider 缓存（0.2.101）。
  ///
  /// **为什么需要**：真机现象是「快速滚动空白、停下马上有图」，日志已证明
  /// 数据在内存、解码也不报错——纯属**解码需要时间，滚动时来不及**。
  /// `Image.memory` 每次 build 都会新建一个 provider，滚动时每行重建都
  /// 重新走一遍异步解码，一屏十几行根本赶不上。
  ///
  /// 这里按「字节实例 + 解码尺寸」缓存 provider，并提前 [precacheImage]：
  /// 图片解码好之后进 Flutter 的 ImageCache，滚动时直接命中位图，不再等待。
  static final Map<String, ImageProvider> _providerCache =
      <String, ImageProvider>{};
  static const int _providerCacheMax = 1500;

  static ImageProvider providerFor(Uint8List bytes, int cachePx) {
    final String key = '${identityHashCode(bytes)}|$cachePx';
    final ImageProvider? hit = _providerCache[key];
    if (hit != null) return hit;
    if (_providerCache.length > _providerCacheMax) {
      _providerCache.clear(); // 简单粗暴但有效：曲库不会真的需要几千张
    }
    // 注意：`scale` 不是「解码尺寸」，它是逻辑像素比例（会改变显示大小）。
    // 这里必须用默认 scale=1，解码尺寸靠 [ResizeImage] 控制。
    final ImageProvider p = ResizeImage(
      MemoryImage(bytes),
      width: cachePx,
      height: cachePx,
      policy: ResizeImagePolicy.fit,
      allowUpscaling: false,
    );
    _providerCache[key] = p;
    return p;
  }

  /// 提前解码一批封面（在 buildContext 可用的地方调用，如列表页）。
  ///
  /// 只解前 [limit] 张已经拿到字节的图；失败无所谓（滚动时仍会按需解码）。
  static Future<void> precacheAll(
    BuildContext context,
    Iterable<Uint8List> images, {
    int size = 46,
    int limit = 40,
  }) async {
    final double dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
    final int cachePx = (size * dpr).round().clamp(1, 4096).toInt();
    int n = 0;
    for (final Uint8List b in images) {
      if (n >= limit) break;
      n++;
      try {
        await precacheImage(providerFor(b, cachePx), context);
      } catch (_) {
        // 单张失败跳过
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 按实际显示尺寸解码：封面原图常见 500~1000px，若按全分辨率解到 46dp 的格子里，
    // 快速滑动时会反复分配大块内存触发 GC，是卡顿的主因。这里给定 cacheWidth/Height，
    // 让引擎只解到「显示像素」大小（含设备像素比）。
    final double dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
    final int cachePx = (size * dpr).round().clamp(1, 4096).toInt();
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: size,
        height: size,
        color: MoKit.line(context),
        child: bytes == null
            ? Icon(Icons.music_note, size: size * 0.42, color: MoKit.faint(context))
            // 0.2.101：改用**稳定复用的 provider**（而不是 `Image.memory`
            // 每次新建 provider）。同一个字节实例 + 同一尺寸 → 同一个 provider →
            // Flutter 的 ImageCache 能命中已解码位图，滚动时不再等解码。
            : Image(
                image: providerFor(bytes!, cachePx),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                // 字节只保证「来自文件」，不保证是合法图片：
                // 损坏的 cover.jpg 或写坏的 APIC 会让 Image 抛错，不兜底就整屏红
                errorBuilder: (BuildContext c, Object e, StackTrace? st) {
                  // 0.2.100 探针：解码失败以前**完全静默**，界面上只是一片音符
                  // 占位，看不出是"没数据"还是"数据解不开"。这里记日志区分。
                  _logDecodeError(bytes!.length, e);
                  return Icon(
                      Icons.music_note,
                      size: size * 0.42,
                      color: MoKit.faint(c));
                }),
      ),
    );
  }
}

/// 带命中高亮的文本：检索词用主色加粗标出（没命中就按原样显示）。
///
/// [terms] 是原始检索词（大小写不敏感）。高亮只影响显示，不影响匹配。
Widget highlightText(
  String text,
  List<String> terms,
  TextStyle style, {
  required Color highlightColor,
  FontWeight? highlightWeight,
}) {
  if (text.isEmpty || terms.isEmpty) {
    return Text(text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style);
  }
  final String lower = text.toLowerCase();
  final List<bool> hit = List<bool>.filled(text.length, false);
  for (final String raw in terms) {
    final String term = raw.trim().toLowerCase();
    if (term.isEmpty) continue;
    int from = 0;
    while (true) {
      final int idx = lower.indexOf(term, from);
      if (idx < 0) break;
      for (int i = idx; i < idx + term.length && i < hit.length; i++) {
        hit[i] = true;
      }
      from = idx + term.length;
    }
  }
  if (!hit.any((bool b) => b)) {
    return Text(text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style);
  }
  final Color hl = highlightColor;
  final List<InlineSpan> spans = <InlineSpan>[];
  // 按「连续命中 / 连续未命中」切段：每段用它自己的状态决定样式
  // （不能用当前位置的状态 —— 整段命中时末尾那次判定会取到 false）。
  int start = 0;
  bool cur = hit[0];
  for (int i = 1; i <= hit.length; i++) {
    final bool on = i < hit.length && hit[i];
    if (i == hit.length || on != cur) {
      final String part = text.substring(start, i);
      spans.add(cur
          ? TextSpan(
              text: part,
              style: style.copyWith(
                  color: hl, fontWeight: highlightWeight ?? FontWeight.w700))
          : TextSpan(text: part, style: style));
      start = i;
      cur = on;
    }
  }
  return Text.rich(TextSpan(children: spans),
      maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
}

/// 曲目行：封面 + 两行文字 + 右侧尾部控件（默认显示时长）。
class SongRow extends StatelessWidget {
  const SongRow({
    super.key,
    required this.title,
    required this.subtitle,
    this.cover,
    this.trailing,
    this.onTap,
    this.onPointerDown,
    this.onLongPress,
    this.selected = false,
    this.selectionMode = false,
    this.zebra = false,
    this.rowCurrent = false,
    this.highlight = false,
    this.terms = const <String>[],
    this.onSecondaryTapUp,
    this.onDoubleTap,
    this.compact = false,
    this.cells,
  });

  /// 表格模式的列内容（Windows 专用）。
  ///
  /// 传了就按「封面 + 一串单元格」渲染，**不传就是原来的两行文字**。
  /// 这样手机端（不传）的渲染路径一个字都没变，只是多了一个分支。
  final List<Widget>? cells;

  final String title;
  final String subtitle;
  final Uint8List? cover;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// 指针按下（**不受双击判定延迟影响**）。
  ///
  /// ## 为什么需要它（2026-11-30 实测）
  ///
  /// `InkWell` 同时挂 `onTap` 与 `onDoubleTap` 时，Flutter 必须等
  /// `kDoubleTapTimeout`（**300ms**）过了才能确定「这是单击、不是双击的第一下」，
  /// 所以 `onTap` 乃至 `onTapUp` 都会被**延迟 300ms** 才触发。实测数据：
  ///
  /// | 时刻 | onTap 是否已触发 |
  /// |---|---|
  /// | tap 后立即 | 否 |
  /// | +100ms | 否 |
  /// | **+350ms** | **是** |
  ///
  /// 桌面端把「单击 = 选中」后，这 300ms 变成肉眼可见的迟钝：点一行要等
  /// 三分之一秒才高亮。
  ///
  /// `Listener` **不参与手势竞技场**，`onPointerDown` 在按下瞬间就回调，
  /// 实测零延迟，且不影响 `onDoubleTap` 正常识别（双击时它触发 2 次，
  /// 但「选中同一行」是幂等操作，无副作用）。
  ///
  /// 手机端不传，行为不变。
  final VoidCallback? onPointerDown;

  final VoidCallback? onLongPress;
  final bool selected;
  final bool selectionMode;

  /// 交替行底色（斑马纹）：表格模式下奇数行为 true。
  ///
  /// 只在表格模式传，手机端不传（false）→ 渲染路径与以前完全一致。
  /// 1920 宽时一行横跨半个屏幕，没有底纹很容易看错行。
  final bool zebra;

  /// 键盘「当前项」（桌面方向键 / Tab 移动到的行）。
  ///
  /// **与 [selected] 用同一个蓝底**（2026-12-01 用户要求统一）：
  /// 「单击选中和 tab 选中应该统一成一个颜色」。原来当前项只画一圈
  /// 1.2px 边框，落在深色条纹行上几乎看不见。
  ///
  /// 优先级：[selected] > [rowCurrent] > [zebra]。三者都是蓝/灰底，
  /// 选中与当前项**同色**，所以「单击选中的行」与「键盘停的行」
  /// 看起来一致；当前项额外有一圈描边（在列表页加）作区分。
  final bool rowCurrent;

  /// 标题未命中标签时用次级色（一眼看出哪些还没整理）。
  final bool highlight;

  /// 检索命中词（为空不高亮）。
  final List<String> terms;

  /// 右键（Windows 桌面）：弹上下文菜单。回调收到菜单弹出位置（全局坐标）。
  /// 手机端无右键，不传即无此行为。
  final void Function(TapUpDetails details)? onSecondaryTapUp;

  /// 双击（Windows 桌面）：直接播放。手机端双击无语义，不传即无此行为。
  final VoidCallback? onDoubleTap;

  /// 紧凑模式（桌面端，0.3.9 第二期）：行内边距更小、封面更小、字号更紧，
  /// 一屏多显示约 40%。手机端 false（保持原观感）。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    // 字体缩放（0.4.1）：CoverBox 等「非文字」元素不会跟着 textScaler 放大，
    // 150% 时会出现「大字配小封面」的比例失调（用户反馈「部分字体显示不协调」）。
    // 这里按当前缩放倍率同步放大封面与间距，让整行比例保持一致。
    //
    // **横向几何不在这里算**：内边距 / 封面 / 间距 / 勾选框全部取自
    // `MoRowGeometry`，因为表格模式下表头必须和这一行落在同一个 X 上。
    // 各算各的正是 2026-11-30「分界线上下错位」的根因。
    final double ts = (MediaQuery.maybeOf(context)?.textScaler.scale(100) ?? 100) / 100;
    final MoRowGeometry g = MoRowGeometry.of(
      compact: compact,
      textScale: ts,
      selectionMode: selectionMode,
    );
    // 桌面端「单击立即选中」要绕过双击判定的 300ms 延迟（见 [onPointerDown]）。
    // Listener 不参与手势竞技场，所以包在 InkWell 外面不会抢掉它的双击。
    final Widget ink = InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      onDoubleTap: onDoubleTap,
      onSecondaryTapUp: onSecondaryTapUp,
      borderRadius: BorderRadius.circular(MoKit.radiusRow),
      child: Container(
        padding: EdgeInsets.only(
          left: g.leftPad,
          right: g.rightPad,
          top: compact ? 3 : 7,
          bottom: compact ? 3 : 7,
        ),
        decoration: BoxDecoration(
          // 行的底色优先级：选中 > 键盘当前项 > 斑马纹。
          //
          // **选中与当前项用同一个蓝色**（`rowSelected`）：2026-12-01
          // 用户要求「单击选中和 tab 选中统一成一个颜色」。原来当前项
          // 只画一圈 1.2px 边框，落在深色条纹行上根本看不见。
          //
          // 两者都盖住斑马纹：否则蓝底与条纹叠加会变成另一种色，
          // 反而与「纯选中」不一致。
          color: (selected || rowCurrent)
              ? MoKit.rowSelected(context)
              : (zebra ? MoKit.zebra(context) : null),
          borderRadius: BorderRadius.circular(MoKit.radiusRow),
        ),
        child: Row(
          children: <Widget>[
            if (selectionMode)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: compact ? 16 : 20,
                  color: selected ? MoKit.primary(context) : MoKit.faint(context),
                ),
              ),
            CoverBox(bytes: cover, size: g.cover),
            SizedBox(width: g.gap),
            // 表格模式：把「标题 + 副标题」那两行换成一行列单元格。
            //
            // `cells` 由列表页按 [_tableColumns] 的 flex 组装好传进来，
            // 这里只负责摆位置；手机端不传，走下面的老分支，渲染完全不变。
            if (cells != null)
              ...cells!
            else
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    highlightText(
                      title,
                      terms,
                      TextStyle(
                        // 桌面紧凑模式不再缩字号（0.3.9 用户反馈「字太小」）：
                        // 密度靠行高和内边距赚，字保持原大小；要更大用设置里的
                        // 「字体大小」全局放大。
                        fontSize: MoKit.fsTitle,
                        fontWeight: FontWeight.w500,
                        color: highlight ? MoKit.sub(context) : MoKit.text(context),
                      ),
                      highlightColor: MoKit.primary(context),
                    ),
                    SizedBox(height: compact ? 1 : 2),
                    highlightText(
                      subtitle,
                      terms,
                      TextStyle(
                          fontSize: MoKit.fsCaption,
                          color: MoKit.sub(context)),
                      highlightColor: MoKit.primary(context),
                    ),
                  ],
                ),
              ),
            // 表格模式下 [trailing] 必须丢掉：列区已按「整行宽 − chrome」
            // 精确铺满，再塞一个尾部控件进去会把 Row 撑出 10dp 溢出，
            // 表现为右缘多出一小截、和表头对不上。
            if (cells == null) ?trailing,
          ],
        ),
      ),
    );
    // 桌面端：按下即选中，不等双击判定。
    // 不传 onPointerDown（手机端）时原样返回，渲染路径一个字没变。
    if (onPointerDown == null) return ink;
    return Listener(
      onPointerDown: (PointerDownEvent e) {
        // **只认主键（左键）**。右键也会触发 onPointerDown，若在这里 setState，
        // 整个行会重建、InkWell 的手势识别器被换掉，紧接着的右键 TapUp 就
        // 落不到原来的对象上——表现为「右键菜单弹不出来」（实测踩到：
        // 上下文菜单用例 0 个「播放」）。触摸（PointerDeviceKind.touch）
        // 没有 buttons 概念，按位数判断即可。
        if (e.buttons != kPrimaryButton) return;
        onPointerDown!();
      },
      child: ink,
    );
  }
}

/// 筛选 chip（选中 = 主色底，未选 = 次级底）。
///
/// ## 为什么上下内边距不相等（2026-12-04 用户截图反馈「字偏上」）
///
/// 用户圈出搜索框与筛选 chip，说「这个字为什么不在按钮中间，是偏上的」。
///
/// 实测（1080×2400 截图，3x 屏）：
/// - 布局层：`vertical: 6` 上下相等，Flutter 量出上留白 6.0 = 下留白 6.0
/// - 像素层：字形上留白 25~28px、下留白 31px，**字确实偏上 3~6px**
///
/// 也就是说**布局没错，是字形在字体行框里天然偏上**：Flutter 的 Text 按
/// 字体 ascent/descent 排版，而中文字形只占行框中偏下的位置，ascent 的
/// 留白比 descent 多。试过 `height: 1.0` 与 `textHeightBehavior` 两种写法，
/// 布局层的上下留白都还是 6.0/6.0，**治不了**。
///
/// 修法：把上下内边距做成不等（**上 7 / 下 5**），把字形往下推 1dp。
/// 1dp ≈ 3px（3x 屏），正好抵消实测的 2.5~3px 偏移。
///
/// **方向别搞反**（2026-12-04 第一次改错过）：字偏上 = 上方留白少，要
/// **增加上方**内边距。第一版写成「上 5 / 下 7」，实测上留白从 26 掉到 23、
/// 下留白从 31 涨到 34，偏得更多（差 +12px）。
class MoChip extends StatelessWidget {
  const MoChip({super.key, required this.label, this.selected = false, this.onTap});

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        // 上 7 / 下 5：把偏上的字形往下推（见类注释）。
        // 上下之和仍是 12，与原来的 `vertical: 6` 总高度一致，chip 高度不变。
        padding: const EdgeInsets.fromLTRB(12, 7, 12, 5),
        decoration: BoxDecoration(
          color: selected ? MoKit.primary(context) : MoKit.card(context),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: MoKit.fsBody,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected
                    ? Theme.of(context).colorScheme.onPrimary
                    : MoKit.sub(context))),
      ),
    );
  }
}

/// 主按钮 / 次按钮。
class MoButton extends StatelessWidget {
  const MoButton(this.label,
      {super.key, this.onPressed, this.primary = true, this.icon, this.busy = false});

  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final IconData? icon;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onPressed != null && !busy;
    final Color fg = primary ? Theme.of(context).colorScheme.onPrimary : MoKit.text(context);
    // 禁用时把底色也压暗：只把字变浅仍然像「可点」，用户会反复戳。
    final Color bg = enabled
        ? (primary ? MoKit.primary(context) : MoKit.soft(context))
        : MoKit.soft(context);
    return MoFocusRing(
      radius: 12,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            height: 42,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (busy)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(fg)),
                  )
                else if (icon != null)
                  Icon(icon, size: 17, color: fg),
                if (busy || icon != null) const SizedBox(width: 7),
                Text(label,
                    style: TextStyle(
                        fontSize: MoKit.fsBody,
                        fontWeight: FontWeight.w600,
                        color: enabled ? fg : fg.withValues(alpha: 0.5))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 空状态：图标 + 一行原因 + 可选主操作。
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.text,
    this.hint,
    this.action,
  });

  final IconData icon;
  final String text;
  final String? hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 44, color: MoKit.faint(context)),
            const SizedBox(height: 12),
            Text(text,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: MoKit.fsTitle, color: MoKit.text(context))),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(hint!,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: MoKit.fsCaption, color: MoKit.sub(context))),
              ),
            if (action != null)
              Padding(padding: const EdgeInsets.only(top: 16), child: action!),
          ],
        ),
      ),
    );
  }
}

/// 底部面板的统一骨架：标题 + 可滚动内容 + 固定底栏。
///
/// **底栏不参与滚动**，永远贴在面板底部——确认按钮绝不能被内容顶出屏幕
/// （条目一多，按钮跑到屏幕外，用户就没法确认了）。
class MoSheetScaffold extends StatelessWidget {
  const MoSheetScaffold({
    super.key,
    required this.title,
    required this.content,
    this.footer,
    this.actionLabel,
    this.onAction,
    this.maxHeightFactor = 0.9,
    this.showGrabber = true,
  });

  final String title;
  final List<Widget> content;

  /// 固定在面板底部的操作区（不随内容滚动）。
  final Widget? footer;
  final String? actionLabel;
  final VoidCallback? onAction;
  final double maxHeightFactor;

  /// 顶部那条「下拉条」是否显示。
  ///
  /// 它提示「这个面板可以往下拖走」，是手机手势的产物。桌面对话框不能拖，
  /// 画着会误导用户去拖一个拖不动的东西，所以 [showMoDialog] 传 false。
  final bool showGrabber;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * maxHeightFactor),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (showGrabber)
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 10, bottom: 8),
                decoration: BoxDecoration(
                    color: MoKit.line(context),
                    borderRadius: BorderRadius.circular(2)),
              )
            else
              const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.fromLTRB(MoKit.pagePad, 4, MoKit.pagePad, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(title,
                        style: TextStyle(
                            fontSize: MoKit.fsPage,
                            fontWeight: FontWeight.w600,
                            color: MoKit.text(context))),
                  ),
                  if (actionLabel != null)
                    TextButton(onPressed: onAction, child: Text(actionLabel!)),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.only(bottom: footer == null ? 16 : 8),
                children: content,
              ),
            ),
            if (footer != null)
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: MoKit.bg(context),
                  border: Border(top: BorderSide(color: MoKit.line(context))),
                ),
                padding:
                    const EdgeInsets.fromLTRB(MoKit.pagePad, 8, MoKit.pagePad, 10),
                child: footer,
              ),
          ],
        ),
      ),
    );
  }
}

/// 底部抽屉 / 桌面对话框的**统一出口（最底层原语）**。
///
/// 全仓所有「从窗口下方升起的面板」都必须走这里。**不要在业务代码里直接调
/// `showModalBottomSheet`**——那样会绕过平台分叉，桌面端又变回手机抽屉。
/// 自定义 body（不是 `title + children` 那种）就传 [builder]。
///
/// 两种外壳的外形差异全部收敛在这里：
/// - 桌面：窗口中央的模态卡片（可点遮罩关闭、Esc 关闭），宽度上限 [maxWidth]
/// - 手机：从底部升起的抽屉（可下滑关闭），顶部画下拉条
Future<T?> showMoModal<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double maxWidth = moDialogMaxWidth,
}) {
  if (sheetAsDialog) {
    return showDialog<T>(
      context: context,
      builder: (BuildContext ctx) => Dialog(
        backgroundColor: MoKit.bg(ctx),
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MoKit.radiusCard),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxWidth,
            maxHeight: MediaQuery.of(ctx).size.height * 0.82,
          ),
          child: builder(ctx),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: MoKit.bg(context),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: builder,
  );
}

/// 底部面板（统一圆角与拖拽条）。
///
/// 需要固定确认按钮时传 [footer]；它会被放在滚动区外，条目再多也点得到。
///
/// **平台分叉（0.3.20 / P2）**：桌面端不开底部抽屉，改成窗口中央的模态对话框
/// ——抽屉是手机的手势产物（从底部上滑、下拉关掉），鼠标用户既不容易发现
/// 它从哪来，也不习惯被遮住半屏。分叉在 [showMoModal] 里，判断走
/// [sheetAsDialog]，它可被测试覆盖。
Future<T?> showMoSheet<T>(
  BuildContext context, {
  required String title,
  required List<Widget> children,
  Widget? footer,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  return showMoModal<T>(
    context,
    builder: (BuildContext ctx) => MoSheetScaffold(
      title: title,
      content: children,
      footer: footer,
      actionLabel: actionLabel,
      onAction: onAction,
      maxHeightFactor: 0.82,
      showGrabber: !sheetAsDialog,
    ),
  );
}

/// [showMoSheet] / [showMoModal] 是否走桌面对话框分支。
///
/// 可在测试里覆盖：widget 测试跑在桌面宿主上，`Repo.isDesktop` 恒为 true，
/// 想验手机那条分支就必须能关掉它（同 `LibraryPage.tableModeOverride` 的口径）。
bool? sheetAsDialogOverride;

/// 当前是否把底部面板渲染成桌面对话框。
bool get sheetAsDialog => sheetAsDialogOverride ?? Repo.isDesktop;

/// 桌面对话框的默认最大宽度。
///
/// 560 是实测取值：表格六列加起来约 620dp，560 能让「确认写入 203 首」这类
/// 列表在一屏里排得下 4 列，同时不至于在 1920 宽的窗口里横成一条线。
const double moDialogMaxWidth = 560;

/// 桌面对话框（`title + children + footer` 形态的便捷写法）。
///
/// 与 [MoSheetScaffold] 共用同一套契约，只是外壳换成居中卡片。
/// **不要套 `IntrinsicHeight`**：内容用的是 `ListView`，它没有固有高度，套上会
/// 直接 `RenderFlex does not support returning intrinsic dimensions` 断言崩掉
/// （已实测）。`ConstrainedBox` 的 maxHeight 足够让短内容自适应、长内容被截住。
Future<T?> showMoDialog<T>(
  BuildContext context, {
  required String title,
  required List<Widget> children,
  Widget? footer,
  String? actionLabel,
  VoidCallback? onAction,
  double maxWidth = moDialogMaxWidth,
}) {
  return showMoModal<T>(
    context,
    maxWidth: maxWidth,
    builder: (BuildContext ctx) => MoSheetScaffold(
      title: title,
      content: children,
      footer: footer,
      actionLabel: actionLabel,
      onAction: onAction,
      showGrabber: false,
    ),
  );
}

/// 加载面板守卫：记录面板是否已被用户提前关掉。
///
/// 用法：showMoSheet 的 Future 不能丢——用户手势/返回键关掉面板后，
/// Future 会以 null 完成；调用方联网结束后若还去 Navigator.pop()，
/// 关掉的就不是面板而是父页面（编辑器会丢未保存修改）。
/// 用 Completer.isCompleted 同步可读，面板一旦关闭立刻置位。
class MoSheetGuard {
  final Completer<void> _closed = Completer<void>();

  /// 面板是否已经被用户关闭（手势下滑 / 返回键 / 点遮罩）。
  bool get closed => _closed.isCompleted;

  /// 把 showMoSheet 返回的 Future 接进来。
  void track(Future<dynamic> sheetFuture) {
    sheetFuture.whenComplete(_closed.complete);
  }

  /// 只有面板还在时才 pop；面板已被用户关掉就什么都不做。
  void popIfOpen(BuildContext context) {
    if (!closed && context.mounted) Navigator.of(context).pop();
  }
}

/// 轻提示：顶部横幅，固定 3 秒自动消失，点一下也能收掉。
///
/// 为什么不放底部：浮动提示会压住底部导航栏 / 任务条上的按钮，用户得先等它
/// 自己走才能点（实测反馈）。放顶部只遮内容、不遮底部操作区，且 3 秒必收。
/// 为什么用 root overlay 而不是 ScaffoldMessenger：从底部面板 / 弹窗里弹完提示
/// 立刻 pop 时，SnackBar 会跟着那条路由一起没掉；带操作按钮的 SnackBar 在部分
/// 时序 / 无障碍模式下还会不启动倒计时，一直停在屏幕上。
OverlayEntry? _snackEntry;
Timer? _snackTimer;
int _snackSeq = 0;

/// 提示停留时长（用户口径：3 秒）。
const Duration _snackLife = Duration(seconds: 3);

void moSnack(BuildContext context, String message,
    {String? actionLabel, VoidCallback? onAction}) {
  if (!context.mounted) return;
  final OverlayState? overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return; // 还没挂上 Overlay：提示丢了不影响主流程

  // 只留一条：新提示直接顶掉旧的，连点不会叠成一摞
  final int seq = ++_snackSeq;
  _dismissSnack();

  final Color bg = MoKit.card(context);
  final Color fg = MoKit.text(context);
  final Color accent = MoKit.primary(context);

  final OverlayEntry entry = OverlayEntry(
    builder: (BuildContext ctx) {
      // 落在标题栏下方：标题栏右侧通常有批量 / 排序 / 刷新这类按钮，
      // 贴到状态栏下面会把它们盖住，所以让出约一行标题的高度。
      final double top = MediaQuery.of(ctx).padding.top + 72;
      final Widget body = Semantics(
        liveRegion: true,
        container: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _dismissSnack(seq),
          child: Container(
            padding: EdgeInsets.fromLTRB(
                14, actionLabel == null ? 12 : 4, 8, actionLabel == null ? 12 : 4),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(MoKit.radiusRow),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    message,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: MoKit.fsBody, color: fg),
                  ),
                ),
                if (actionLabel != null)
                  TextButton(
                    onPressed: () {
                      _dismissSnack(seq);
                      onAction?.call();
                    },
                    child: Text(actionLabel,
                        style: TextStyle(fontSize: MoKit.fsBody, color: accent)),
                  )
                else
                  const SizedBox(width: 6),
              ],
            ),
          ),
        ),
      );
      return Positioned(
        top: top,
        left: 12,
        right: 12,
        child: Material(
          color: Colors.transparent,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            builder: (BuildContext c, double t, Widget? child) => Opacity(
              opacity: t,
              child: Transform.translate(
                  offset: Offset(0, (1 - t) * -10), child: child),
            ),
            child: body,
          ),
        ),
      );
    },
  );

  try {
    overlay.insert(entry);
    _snackEntry = entry;
  } catch (_) {
    return; // overlay 已销毁：提示丢了就丢了
  }
  _snackTimer = Timer(_snackLife, () => _dismissSnack(seq));
}

/// 收起当前提示；带 [seq] 时只收自己那条，旧定时器不会误伤新提示。
void _dismissSnack([int? seq]) {
  if (seq != null && seq != _snackSeq) return;
  _snackTimer?.cancel();
  _snackTimer = null;
  final OverlayEntry? entry = _snackEntry;
  _snackEntry = null;
  if (entry == null) return;
  try {
    entry.remove();
  } catch (_) {
    // 已经被 overlay 收走了
  }
}

/// 任务条：**只在有任务时出现**，结束 1.2 秒后自动隐藏。
///
/// 只在有任务时出现：常驻一条「就绪」会白占 40dp，还会让列表跟着抖。
class TaskBar extends StatefulWidget {
  const TaskBar({super.key});

  @override
  State<TaskBar> createState() => _TaskBarState();
}

class _TaskBarState extends State<TaskBar> {
  Timer? _timer;
  RunningTask? _task;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 300), (_) => _poll());
  }

  void _poll() {
    final RunningTask? t = TaskCenter.current();
    if (!mounted) return;
    if (t != null) {
      setState(() {
        _task = t;
        _visible = true;
      });
    } else if (_visible) {
      // 任务刚结束：留一小会儿让人看到结果，然后收起
      setState(() => _visible = false);
      _task = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final RunningTask? t = _task;
    if (!_visible || t == null) return const SizedBox.shrink();
    final TaskControl c = t.control;
    final int pct = c.percent();
    // 安卓上系统导航栏（三键 / 手势条）盖在应用最底部：这里不躲开的话
    // 「暂停 / 停止」按钮会被压掉半截（用户 2026-10-31 实测部分机型）。
    // 桌面端 padding.bottom = 0，行为不变。
    final double bottomInset = MediaQuery.of(context).padding.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(
          MoKit.pagePad, 8, MoKit.pagePad, 8 + bottomInset),
      color: MoKit.card(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 第一行只放任务名和按钮：进度文字（「52/85 · 正在清除 xxx」）另起一行
          // 占满整宽，否则会被右侧的「暂停 / 停止」挤掉半截，看不到正在处理哪首。
          Row(
            children: <Widget>[
              Expanded(
                child: Text(t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: MoKit.fsCaption, color: MoKit.sub(context))),
              ),
              _tiny(context, c.isPaused() ? '继续' : '暂停', () {
                TaskCenter.togglePause();
              }),
              const SizedBox(width: 6),
              _tiny(context, '停止', () {
                TaskCenter.cancel();
              }),
            ],
          ),
          if (c.summary().trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(c.summary(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: MoKit.fsCaption, color: MoKit.text(context))),
              ),
            ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: pct < 0 ? null : pct / 100.0,
              minHeight: 3,
              backgroundColor: MoKit.line(context),
            ),
          ),
        ],
      ),
    );
  }

  /// 任务条右侧的小胶囊按钮（暂停/继续、停止）。
  ///
  /// 原来 padding 10×4、字号 11，在桌面大屏上太小不好点，整体放大一倍。
  Widget _tiny(BuildContext context, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        decoration: BoxDecoration(
            color: MoKit.soft(context), borderRadius: BorderRadius.circular(999)),
        child: Text(label,
            style: TextStyle(
                fontSize: MoKit.fsTitle,
                fontWeight: FontWeight.w600,
                color: MoKit.primary(context))),
      ),
    );
  }
}

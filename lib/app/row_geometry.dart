/// 一行（`SongRow`）里「不属于列」的横向几何 —— **全项目唯一真源**。
///
/// ## 为什么要有这个文件（2026-11-30 第 2 次修复同一问题）
///
/// 表格模式下「表头」和「数据行」是两块独立渲染的 widget：
///
/// - 行由 `SongRow` 画：`padding` + 封面 + 间距 + 多选框 + 列区 + `padding`；
/// - 表头由 `MoTableHeader` 画：`leadingWidth` + 列区 + `trailingWidth`。
///
/// 两边的列区**必须落在同一个 X、同一个宽度**上，否则分界线上下错位。
/// 以前的写法是在两边各写一份数字（行里写 32/9/10，列表页另抄一份算术），
/// 两份一漂移就错位；更糟的是改错一处、另一处看起来「对了」，现象还会回来。
///
/// 现在只有这里算数字：`SongRow` 拿它排版，列表页拿它算列宽、再作为
/// `leadingWidth` / `trailingWidth` 交给表头。三处读同一份，结构上不存在
/// 「两边算出不同结果」的可能。
///
/// ## 三个量必须分清（实测各踩过一次）
///
/// - [leading]：行左缘 → 列区起点（左内边距 + 封面 + 间距 + 多选框）。
///   表头的 `leadingWidth` 必须是它。
/// - [trailing]：列区右缘 → 行右缘（就是右内边距）。
///   表头的 `trailingWidth` 必须是它。
/// - [chrome]：两者之和 = 整行里「不属于列」的总宽，用来从行宽里扣出列区宽。
///
/// 早先把 [chrome] 当 `leading` 用（多算右侧内边距），分界线整体偏 10dp；
/// 把 [leading] 当 `chrome` 用（少算右侧内边距），表头比行宽出 10dp。
/// 因此这里把三者做成**不同名字的独立 getter**，从命名上就不给人混用的机会。
library;

/// 一行里「不属于列」的横向尺寸。
///
/// 纯数据、纯计算，不依赖 Flutter —— 表头层（`lib/app/desktop/`）与
/// 列表层（`lib/feature/library/`）都能直接 import，不必互相依赖。
class MoRowGeometry {
  const MoRowGeometry({
    required this.leftPad,
    required this.rightPad,
    required this.cover,
    required this.gap,
    required this.check,
  });

  /// 按当前环境算出一行的几何。
  ///
  /// [textScale] 是系统字体缩放倍率：封面与间距跟着放大（避免「大字配小
  /// 封面」），内边距与勾选框**不**跟着放大（它们不是文字）。
  /// [selectionMode] 为真时右侧多出勾选框，[check] 因此不为 0。
  factory MoRowGeometry.of({
    required bool compact,
    required double textScale,
    required bool selectionMode,
  }) {
    final double ts = textScale.isFinite && textScale > 0 ? textScale : 1.0;
    // 勾选框 = 图标 + 右侧 6 的间距；不受字体缩放影响。
    // 6 这个数和 ui_kit 里 `Padding(right: 6)` 是同一个值，改要一起改。
    final double check = selectionMode ? (compact ? 16 : 20) + 6 : 0;
    return MoRowGeometry(
      leftPad: compact ? 10 : 8,
      rightPad: compact ? 10 : 8,
      cover: (compact ? 32 : 46) * ts,
      gap: (compact ? 9 : 12) * ts,
      check: check,
    );
  }

  /// 左内边距。
  final double leftPad;

  /// 右内边距。
  final double rightPad;

  /// 封面边长（已乘字体缩放）。
  final double cover;

  /// 封面与列区之间的间距（已乘字体缩放）。
  final double gap;

  /// 勾选框占宽（图标 + 右间距）；非多选态为 0。
  final double check;

  /// 行左缘 → 列区起点。表头的 `leadingWidth` 用它。
  double get leading => leftPad + cover + gap + check;

  /// 列区右缘 → 行右缘。表头的 `trailingWidth` 用它。
  double get trailing => rightPad;

  /// 整行「不属于列」的总宽度，从行宽里扣掉才是列区可用宽度。
  double get chrome => leading + trailing;

  @override
  String toString() =>
      'MoRowGeometry(leftPad: $leftPad, rightPad: $rightPad, cover: $cover, '
      'gap: $gap, check: $check) → leading: $leading, trailing: $trailing, '
      'chrome: $chrome';
}

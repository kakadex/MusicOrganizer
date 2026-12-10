import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/desktop/mo_table_header.dart';

/// 表格列宽预算的不变量测试。
///
/// ## 为什么单独一个文件
///
/// `MoTableLayout.resolve` 的第 4 步是「把低于 minWidth 的列抬到 minWidth，
/// 再从最宽的列扣减**它的富余**」。一旦所有列都降到自己的 minWidth，
/// 就 `break` —— 算法**接受溢出**（源码注释写明「允许总宽超出，由外层滚动
/// 承担」）。也就是说：
///
/// > **各列 minWidth 之和就是硬底线，超了可用宽度就一定横向溢出。**
///
/// 2026-12-10 真实翻车：给曲库表格加「时长」列后，九列 minWidth 之和
/// = 698，而窄窗口/测试环境表头可用宽 685，Flutter 直接报
/// `RenderFlex overflowed by 13 pixels`（698 − 685 = 13，数字精确对上）。
///
/// 这类缺陷**不会**被「列头有没有出现」那种存在性断言抓到——列都在、
/// 值也都渲染了，只是整行超宽。所以必须单独钉住预算。
void main() {
  /// 曲库页当前九列的 minWidth（与 `library_page.dart` 的 `_tableColumns`
  /// 一一对应；改那边的值必须同步改这里，否则本测试失去意义）。
  ///
  /// 对照顺序：标题 / 歌手 / 专辑 / 格式 / 时长 / 码率 / 采样率 / 大小 / 修改时间
  const List<double> mins = <double>[130, 72, 80, 46, 52, 58, 60, 58, 82];

  /// 最窄的真实使用宽度：1280 窗口下扣页边距、行内 chrome 后的列区宽度
  /// （约 685，与 desktop_table_mode_test 的测试视口一致）。
  const double narrowest = 685;

  test('九列 minWidth 之和必须小于最窄窗口下的列区宽度', () {
    final double sum = mins.reduce((double a, double b) => a + b);
    expect(sum, lessThan(narrowest),
        reason: 'minWidth 之和 $sum 超过可用宽 $narrowest 就会横向溢出'
            '（2026-12-10 就是这么溢出 13px 的）');
    // 留一点余量，别卡在临界值上：窗口再缩一点、字体再放大一点都会吃掉余量
    expect(narrowest - sum, greaterThanOrEqualTo(20),
        reason: '应至少留 20px 余量，实测余量 ${narrowest - sum}');
  });

  test('反证：把 minWidth 抬回加时长列之前的旧值，预算必然超', () {
    // 这是「故意留错」的对照：旧值 140/80/90/48/62/64/62/96 加上新的时长 56
    const List<double> oldMins = <double>[140, 80, 90, 48, 56, 62, 64, 62, 96];
    final double oldSum = oldMins.reduce((double a, double b) => a + b);
    expect(oldSum, equals(698),
        reason: '旧 minWidth 之和应为 698（这是实测值）');
    expect(oldSum, greaterThan(narrowest),
        reason: '旧值必须超预算，否则说明本测试的判据太松、抓不到真问题');
  });

  test('resolve 在 minWidth 之和超预算时确实会溢出（证明这条不变量有用）', () {
    // 直接用真实解算函数验证：给一个比 minWidth 之和还小的可用宽度，
    // 解算结果之和必然大于可用宽度 —— 这正是「溢出」的定义。
    const List<double> overBudget = <double>[140, 80, 90, 48, 56, 62, 64, 62, 96];
    final List<MoTableColumn> cols = <MoTableColumn>[
      for (int i = 0; i < overBudget.length; i++)
        MoTableColumn(
          key: i + 1,
          label: '列$i',
          flex: 10,
          minWidth: overBudget[i],
        ),
    ];
    final MoTableLayout layout = MoTableLayout.resolve(
      columns: cols,
      available: narrowest,
      overrides: const <int, double>{},
    );
    final double sum = layout.widths.reduce((double a, double b) => a + b);
    expect(sum, greaterThan(narrowest),
        reason: '算法在都到下限时接受溢出，所以解算总宽会超过可用宽');
    expect(sum, closeTo(698, 0.5),
        reason: '应等于各列 minWidth 之和 698');
  });
}

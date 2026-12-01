import 'package:flutter/material.dart';

import '../../app/ui_kit.dart';
import '../../core/scan/search_index.dart';

/// 右侧常驻详情栏（桌面端）。
///
/// ## 为什么单独一个文件
///
/// 曲库页已经 2800 多行，再往里塞一块 300 行的 UI 只会更难读。这里只做
/// 「把一首歌的信息画出来 + 三个按钮」，状态（当前选中哪首）由曲库页持有，
/// 组件本身无状态 —— 好测、也好复用。
///
/// ## 与原来的「查看详情」弹窗什么关系
///
/// 内容完全一致（同样的字段、同样的三个按钮），只是从「弹出窗口」改成
/// 「常驻在右侧」。弹窗入口**保留**：手机端仍走弹窗，桌面端右键菜单里的
/// 「查看详情」也仍在（有些用户习惯点它）。
class DetailSidePanel extends StatelessWidget {
  const DetailSidePanel({
    super.key,
    required this.entry,
    required this.onEditTags,
    required this.onPlay,
    required this.onClassify,
    this.width = kDetailPanelWidth,
  });

  /// 当前选中的曲目；null = 还没选任何歌，显示占位提示。
  final Entry? entry;

  /// 三个操作的回调。由曲库页实现（它才有 store / 播放器 / 导航）。
  final void Function(Entry e) onEditTags;
  final void Function(Entry e) onPlay;
  final void Function(Entry e) onClassify;

  final double width;

  /// 侧栏标准宽度。列表与表头都要按它让位。
  static const double kDetailPanelWidth = 300;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: MoKit.card(context),
          border: Border(
            // 只画左边一条竖线：与列表分开，又不额外占视觉空间。
            left: BorderSide(color: MoKit.line(context), width: 1),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Text(
                '详情',
                style: TextStyle(
                  fontSize: MoKit.fsCaption,
                  fontWeight: FontWeight.w600,
                  color: MoKit.sub(context),
                ),
              ),
            ),
            Expanded(child: _body(context)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final Entry? e = entry;
    if (e == null) {
      // 空态：不选歌时给一句指引，别让右侧变成一块死白。
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Text(
          '选中一首歌，这里会显示它的标签、文件信息。',
          style: TextStyle(fontSize: MoKit.fsBody, color: MoKit.sub(context)),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: <Widget>[
        Text(
          e.displayTitle(),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: MoKit.fsTitle,
            fontWeight: FontWeight.w600,
            color: MoKit.text(context),
          ),
        ),
        const SizedBox(height: 12),
        _kv(context, '歌手', e.artist),
        _kv(context, '专辑', e.album),
        _kv(context, '年份', e.year),
        _kv(context, '流派', e.genre),
        _kv(context, '文件', e.name),
        _kv(context, '路径', e.relPath),
        _kv(context, '大小', '${(e.size / 1024 / 1024).toStringAsFixed(2)} MB'),
        _kv(context, '封面', e.hasCover ? '有' : '无'),
        _kv(context, '歌词', e.hasLyrics ? '有' : '无'),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: MoButton('编辑标签',
              icon: Icons.edit_outlined, onPressed: () => onEditTags(e)),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: MoButton('播放',
              primary: false,
              icon: Icons.play_arrow_outlined,
              onPressed: () => onPlay(e)),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: MoButton('归类到歌手目录',
              primary: false,
              icon: Icons.drive_file_move_outline,
              onPressed: () => onClassify(e)),
        ),
      ],
    );
  }

  Widget _kv(BuildContext context, String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 44,
            child: Text(k,
                style: TextStyle(
                    fontSize: MoKit.fsCaption, color: MoKit.sub(context))),
          ),
          Expanded(
            child: Text(
              v.isEmpty ? '（空）' : v,
              style:
                  TextStyle(fontSize: MoKit.fsBody, color: MoKit.text(context)),
            ),
          ),
        ],
      ),
    );
  }
}

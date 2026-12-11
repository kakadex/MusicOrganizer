// ignore_for_file: avoid_print

import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// FFprobe 读音频参数的**代价实测**（决定「扫描时自动补」还是「手动触发」）。
///
/// 必须在桌面 App 环境跑：
/// ```powershell
/// $env:MO_TEST_LIBRARY = '<你的曲库目录>'
/// flutter test integration_test/ffprobe_bench_test.dart -d windows
/// ```
///
/// 隐私：只打印序号、耗时、参数值，不打印文件名与路径。
///
/// ## 2026-12-11 修（隐私）：曲库路径不再写死在源码里
///
/// 原来这里硬编码了一个**开发机上的真实曲库目录**，会随源码一起推到
/// GitHub / Gitee 公开，违反「对外材料不得含用户曲库路径」的最高规则。
/// 交接文档把这条记为「H-2 已修」，但当时只改了 `tools/` 下的两个探针，
/// `integration_test/` 里的 4 处漏了。
///
/// 现在改为从环境变量 `MO_TEST_LIBRARY` 读：不设就跳过，行为与原来
/// 「目录不存在则跳过」完全一致。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('FFprobe 单文件耗时（真实曲库 10 首）', (WidgetTester tester) async {
    final String lib = Platform.environment['MO_TEST_LIBRARY'] ?? '';
    if (lib.isEmpty) {
      print('未设置 MO_TEST_LIBRARY，跳过（不打印任何路径）');
      return;
    }
    final Directory root = Directory(lib);
    if (!root.existsSync()) {
      print('曲库不存在，跳过');
      return;
    }
    final List<File> files = root
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.mp3'))
        .take(10)
        .toList();
    if (files.isEmpty) {
      print('无 mp3，跳过');
      return;
    }

    final sw = Stopwatch()..start();
    int ok = 0;
    for (int i = 0; i < files.length; i++) {
      final Stopwatch one = Stopwatch()..start();
      final session = await FFprobeKit.getMediaInformation(files[i].path);
      final info = session.getMediaInformation();
      one.stop();
      if (info == null) {
        print('  第${i + 1}首：读不到');
        continue;
      }
      ok++;
      final st = info.getStreams().isEmpty ? null : info.getStreams().first;
      print('  第${i + 1}首：${one.elapsedMilliseconds}ms | '
          '时长=${info.getDuration()} '
          '码率=${info.getBitrate()} '
          '采样率=${st?.getSampleRate()} '
          '声道布局=${st?.getChannelLayout()} '
          '采样格式=${st?.getSampleFormat()} '
          'codec=${st?.getCodec()}');
    }
    sw.stop();
    print('总计：$ok/${files.length} 成功，'
        '总耗时 ${sw.elapsedMilliseconds}ms，平均 ${sw.elapsedMilliseconds ~/ files.length}ms/首');
    expect(ok, files.length);
  }, timeout: const Timeout(Duration(minutes: 10)));
}

// ignore_for_file: avoid_print

import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// FFprobe 读音频参数的**代价实测**（决定「扫描时自动补」还是「手动触发」）。
///
/// 必须在桌面 App 环境跑：
/// ```powershell
/// flutter test integration_test/ffprobe_bench_test.dart -d windows
/// ```
///
/// 隐私：只打印序号、耗时、参数值，不打印文件名与路径。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('FFprobe 单文件耗时（真实曲库 10 首）', (WidgetTester tester) async {
    const String lib = r'D:\MP3X2026';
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

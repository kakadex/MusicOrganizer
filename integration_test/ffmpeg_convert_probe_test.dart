// ignore_for_file: avoid_print

import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/media_information.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// 「MP4 / AAC 抽流转 MP3」能力实测（Windows 桌面集成测试）。
///
/// 必须在桌面 App 环境跑（`flutter test -d windows integration_test/...`），
/// 纯 `flutter test` 会因为缺平台通道报 MissingPluginException。
///
/// 本文件只写临时目录，不碰用户曲库，不联网。
///
/// 隐私：只打印格式名、大小、时长，不打印路径与文件名。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('ffconv_');
  });

  tearDownAll(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<bool> run(String cmd) async {
    final s = await FFmpegKit.execute(cmd);
    final rc = await s.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) {
      final out = await s.getOutput() ?? '';
      print('    命令失败，输出尾部：');
      for (final l in out.split('\n').reversed.take(6)) {
        print('      $l');
      }
    }
    return ReturnCode.isSuccess(rc);
  }

  /// 读媒体信息。
  ///
  /// 为什么要包一层：`FFprobeKit.getMediaInformation()` 返回的是
  /// **`MediaInformationSession`（Future）**，要再调它自己的同步方法
  /// `getMediaInformation()` 才拿到 `MediaInformation`。直接对后者加 `await`
  /// 会触发 `await_only_futures` 警告（实测踩过）。
  Future<MediaInformation?> probeMedia(String path) async {
    final session = await FFprobeKit.getMediaInformation(path);
    return session.getMediaInformation();
  }

  /// 造一段 3 秒的立体声测试音频（避免依赖外部素材）。
  Future<String> makeWav(String name) async {
    final String out = '${tmp.path}/$name';
    await run('-f lavfi -i "sine=frequency=440:duration=3" '
        '-ac 2 -ar 44100 -y "$out"');
    return out;
  }

  String sizeKb(String p) {
    final f = File(p);
    if (!f.existsSync()) return '（文件不存在）';
    return '${(f.lengthSync() / 1024).toStringAsFixed(1)} KB';
  }

  testWidgets('① AAC（m4a 容器）抽流转 MP3', (WidgetTester tester) async {
    print('');
    print('=== ① AAC → MP3 ===');
    final String wav = await makeWav('src.wav');
    final String m4a = '${tmp.path}/aac_src.m4a';
    final String mp3 = '${tmp.path}/out_from_aac.mp3';

    // 先造一个真正的 AAC(m4a) 源
    final bool made =
        await run('-i "$wav" -c:a aac -b:a 128k -y "$m4a"');
    print('  造 AAC 源(m4a)：${made ? "成功" : "失败"} ${sizeKb(m4a)}');
    expect(made, isTrue, reason: '造不出 AAC 源，后续无法验证');

    // 核心：抽流转 MP3。这就是用户问的「AAC 抽流转换成 MP3」
    final bool ok =
        await run('-i "$m4a" -vn -c:a libmp3lame -b:a 192k -y "$mp3"');
    print('  AAC → MP3：${ok ? "成功" : "失败"} ${sizeKb(mp3)}');
    expect(ok, isTrue, reason: 'AAC 转 MP3 失败');

    // 验证产物真的是 MP3（不能只看"命令成功"）
    final info = await probeMedia(mp3);
    expect(info, isNotNull);
    final stream = info!.getStreams().first;
    print('  产物校验：格式=${info.getFormat()} codec=${stream.getCodec()} '
        '采样率=${stream.getSampleRate()} 声道=${stream.getChannelLayout()}');
    expect(stream.getCodec(), 'mp3');
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('② MP4（带视频）抽音轨转 MP3 —— 关键场景', (WidgetTester tester) async {
    print('');
    print('=== ② MP4(有视频) → 只抽音频转 MP3 ===');
    final String wav = await makeWav('vsrc.wav');
    final String mp4 = '${tmp.path}/video_src.mp4';

    // 造一个真带视频流的 MP4：合成测试图案 + 音频
    final bool made = await run(
        '-f lavfi -i "testsrc=size=160x120:rate=10:duration=3" '
        '-i "$wav" -c:v mpeg4 -c:a aac -b:a 128k -shortest -y "$mp4"');
    print('  造 MP4(含视频)：${made ? "成功" : "失败"} ${sizeKb(mp4)}');
    expect(made, isTrue, reason: '造不出带视频的 MP4');

    // 确认源里确实有视频流
    final srcInfo = await probeMedia(mp4);
    final srcTypes =
        srcInfo!.getStreams().map((s) => s.getType()).toList();
    print('  源 MP4 的流：$srcTypes');

    // 核心：-vn 丢掉视频，只把音频转 MP3
    final String mp3 = '${tmp.path}/out_from_mp4.mp3';
    final bool ok =
        await run('-i "$mp4" -vn -c:a libmp3lame -b:a 192k -y "$mp3"');
    print('  MP4 → MP3(-vn 抽音频)：${ok ? "成功" : "失败"} ${sizeKb(mp3)}');
    expect(ok, isTrue, reason: 'MP4 抽音轨转 MP3 失败');

    // 校验：产物应只有音频、没有视频流
    final info = await probeMedia(mp3);
    expect(info, isNotNull);
    final types = info!.getStreams().map((s) => s.getType()).toList();
    print('  产物流的类型：$types（应只有 audio）');
    final codec = info.getStreams().first.getCodec();
    print('  产物 codec=$codec 时长=${info.getDuration()}');
    expect(types, contains('audio'));
    expect(types.contains('video'), isFalse,
        reason: '产物里还残留视频流，抽流没生效');
    expect(codec, 'mp3');
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('③ 只抽音频不转码（remux，最快）', (WidgetTester tester) async {
    print('');
    print('=== ③ MP4 → M4A 只抽流不重编码 ===');
    final String wav = await makeWav('rsrc.wav');
    final String mp4 = '${tmp.path}/remux_src.mp4';
    await run('-f lavfi -i "testsrc=size=160x96:rate=10:duration=2" '
        '-i "$wav" -c:v mpeg4 -c:a aac -shortest -y "$mp4"');

    final String m4a = '${tmp.path}/out_remux.m4a';
    final bool ok = await run('-i "$mp4" -vn -c:a copy -y "$m4a"');
    print('  MP4 → M4A(-c:a copy 不重编码)：${ok ? "成功" : "失败"} ${sizeKb(m4a)}');
    expect(ok, isTrue, reason: 'remux 失败');
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('④ 批量：一次转多首（决定能不能做批量功能）',
      (WidgetTester tester) async {
    print('');
    print('=== ④ 连续转 5 首（看耗时，判断批量可行性）===');
    final String wav = await makeWav('bsrc.wav');
    final String m4a = '${tmp.path}/b_src.m4a';
    await run('-i "$wav" -c:a aac -y "$m4a"');

    final sw = Stopwatch()..start();
    int okCount = 0;
    for (int i = 0; i < 5; i++) {
      final bool ok = await run(
          '-i "$m4a" -vn -c:a libmp3lame -b:a 192k -y "${tmp.path}/b_$i.mp3"');
      if (ok) okCount++;
    }
    sw.stop();
    print('  5 首全部转完：成功 $okCount/5，总耗时 ${sw.elapsedMilliseconds}ms，'
        '平均 ${sw.elapsedMilliseconds ~/ 5}ms/首');
    expect(okCount, 5);
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('⑤ 转码时保留/写入标签', (WidgetTester tester) async {
    print('');
    print('=== ⑤ 转 MP3 时能不能写标签 ===');
    final String wav = await makeWav('tsrc.wav');
    final String tagged = '${tmp.path}/t_out.mp3';
    final bool ok = await run(
        '-i "$wav" -c:a libmp3lame -b:a 128k '
        '-metadata title="测试标题" -metadata artist="测试艺人" '
        '-metadata album="测试专辑" -y "$tagged"');
    print('  转码+写标签：${ok ? "成功" : "失败"}');
    expect(ok, isTrue);

    final info = await probeMedia(tagged);
    final tags = info!.getTags();
    print('  读回标签：title=${tags?["title"]} artist=${tags?["artist"]} '
        'album=${tags?["album"]}');
    // 中文标签必须能正确写进并读回（这是编码正确性的关键）
    expect(tags?['title'], '测试标题');
    expect(tags?['artist'], '测试艺人');
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('⑥ 真实曲库文件转 MP3（合成音频不能代表真实场景）',
      (WidgetTester tester) async {
    print('');
    print('=== ⑥ 真实 MP3 → MP3 重转（验证真实文件的编码参数）===');
    // 只在曲库存在时跑；不存在就明确跳过，不假装通过
    //
    // 2026-12-11 修（隐私）：曲库路径改从环境变量读。
    // 原来这里硬编码了一个开发机上的真实曲库目录，会随源码推到
    // GitHub / Gitee 公开。
    final String lib = Platform.environment['MO_TEST_LIBRARY'] ?? '';
    if (lib.isEmpty) {
      print('  未设置 MO_TEST_LIBRARY，跳过（这条未验证，不打印任何路径）');
      return;
    }
    final Directory root = Directory(lib);
    if (!root.existsSync()) {
      print('  曲库不存在，跳过（这条未验证）');
      return;
    }
    final List<File> mp3s = root
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.mp3'))
        .take(3)
        .toList();
    if (mp3s.isEmpty) {
      print('  曲库无 mp3，跳过');
      return;
    }

    final sw = Stopwatch()..start();
    int ok = 0;
    for (int i = 0; i < mp3s.length; i++) {
      final String out = '${tmp.path}/real_$i.mp3';
      final bool r = await run(
          '-i "${mp3s[i].path}" -vn -c:a libmp3lame -b:a 192k -y "$out"');
      if (r) ok++;
      // 只打印序号与大小，不打印文件名（隐私）
      print('  第${i + 1}首：${r ? "成功" : "失败"} '
          '源 ${(mp3s[i].lengthSync() / 1024 / 1024).toStringAsFixed(1)}MB → '
          '产物 ${sizeKb(out)}');
    }
    sw.stop();
    print('  真实文件 $ok/${mp3s.length} 成功，'
        '平均 ${sw.elapsedMilliseconds ~/ mp3s.length}ms/首');
    expect(ok, mp3s.length, reason: '真实曲库文件转码失败');
  }, timeout: const Timeout(Duration(minutes: 10)));
}

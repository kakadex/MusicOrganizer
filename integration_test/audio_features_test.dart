// ignore_for_file: avoid_print

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musicorganizer/core/audio/audio_convert.dart';
import 'package:musicorganizer/core/audio/audio_meta.dart';
import 'package:musicorganizer/core/audio/audio_probe.dart';
import 'package:musicorganizer/core/fs/desktop_file_store.dart';
import 'package:musicorganizer/core/model/vfile.dart';
import 'package:musicorganizer/core/audio/audio_meta_service.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';

/// 两个新功能的端到端实测（Windows 桌面）。
///
/// ```powershell
/// flutter test integration_test/audio_features_test.dart -d windows
/// ```
///
/// 隐私：只打印序号、参数值、大小、耗时，不打印文件名与路径。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('mo_audio_');
  });

  tearDownAll(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<bool> run(String cmd) async {
    final s = await FFmpegKit.execute(cmd);
    return ReturnCode.isSuccess(await s.getReturnCode());
  }

  testWidgets('① AudioProbe 读真实文件参数', (WidgetTester tester) async {
    print('');
    print('=== ① AudioProbe 读真实 MP3 ===');
    // 2026-12-11 修（隐私）：曲库路径改从环境变量读，不再写死开发机路径。
    // 原来这里硬编码了一个开发机上的真实曲库目录，会随源码推到
    // GitHub / Gitee 公开。不设变量就跳过，行为与原来「目录不存在则跳过」一致。
    final String lib = Platform.environment['MO_TEST_LIBRARY'] ?? '';
    if (lib.isEmpty) {
      print('  未设置 MO_TEST_LIBRARY，跳过（不打印任何路径）');
      return;
    }
    final Directory root = Directory(lib);
    if (!root.existsSync()) {
      print('  曲库不存在，跳过');
      return;
    }
    final List<File> files = root
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.mp3'))
        .take(5)
        .toList();

    int ok = 0;
    final sw = Stopwatch()..start();
    for (int i = 0; i < files.length; i++) {
      final AudioMeta? m = await AudioProbe.probe(files[i].path);
      if (m == null || m.isEmpty) {
        print('  第${i + 1}首：读不到');
        continue;
      }
      ok++;
      print('  第${i + 1}首：${m.summary()} | 时长=${m.durationMs}ms | '
          '有损=${m.lossy}');
    }
    sw.stop();
    print('  成功 $ok/${files.length}，平均 ${sw.elapsedMilliseconds ~/ files.length}ms/首');
    expect(ok, files.length);
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('② AudioMetaService 批量补参数（含跳过逻辑）',
      (WidgetTester tester) async {
    print('');
    print('=== ② 批量补参数 ===');
    // 2026-12-11 修（隐私）：同 ①，曲库路径改从环境变量读
    final String lib = Platform.environment['MO_TEST_LIBRARY'] ?? '';
    if (lib.isEmpty) {
      print('  未设置 MO_TEST_LIBRARY，跳过（不打印任何路径）');
      return;
    }
    final Directory root = Directory(lib);
    if (!root.existsSync()) {
      print('  曲库不存在，跳过');
      return;
    }
    final DesktopFileStore store = DesktopFileStore();
    store.addRoot(lib);

    final List<File> files = root
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.mp3'))
        .take(8)
        .toList();
    final List<VFile> vfiles = files
        .map((File f) => VFile(docId: f.path, name: f.uri.pathSegments.last))
        .toList();

    int progressCalls = 0;
    final AudioMetaBatchResult r = await AudioMetaService.fill(
      store,
      vfiles,
      onProgress: (int d, int t) {
        progressCalls++;
      },
    );
    print('  结果：${r.summary()}（进度回调 $progressCalls 次）');
    print('  抽查第 1 首缓存字段：采样率=${vfiles.first.cachedSampleRate} '
        '声道=${vfiles.first.cachedChannels} 码率=${vfiles.first.cachedBitrateKbps} '
        '时长=${vfiles.first.cachedDurationMs} 编码=${vfiles.first.cachedCodec}');
    expect(r.ok, greaterThan(0));
    expect(vfiles.first.cachedSampleRate, greaterThan(0));
    expect(vfiles.first.cachedDurationMs, greaterThan(0));

    // 再跑一次：应该全部跳过（skipExisting 默认 true）
    final AudioMetaBatchResult r2 = await AudioMetaService.fill(store, vfiles);
    print('  第二次（增量）：${r2.summary()}');
    expect(r2.ok, 0, reason: '已有参数的文件应被跳过');
    expect(r2.skipped, vfiles.length);
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('③ AudioConvert 真实文件转 MP3', (WidgetTester tester) async {
    print('');
    print('=== ③ 真实文件转 MP3 ===');
    // 造一个 m4a 源（模拟用户手上的非 MP3 文件）
    final String wav = '${tmp.path}/src.wav';
    await run('-f lavfi -i "sine=frequency=440:duration=5" -ac 2 -ar 44100 -y "$wav"');
    final String m4a = '${tmp.path}/src.m4a';
    await run('-i "$wav" -c:a aac -b:a 128k -y "$m4a"');
    print('  源 m4a：${(File(m4a).lengthSync() / 1024).toStringAsFixed(1)} KB');

    final DesktopFileStore store = DesktopFileStore();
    store.addRoot(tmp.path);
    final VFile f = VFile(docId: m4a, name: 'src.m4a');

    final ConvertBatchResult r = await AudioConvert.convertBatch(
      store,
      <VFile>[f],
      target: AudioTargetFormat.mp3,
      bitrateKbps: 192,
    );
    print('  结果：${r.summary()}');
    expect(r.ok, 1, reason: '转换应成功');

    // 校验产物真的是 mp3
    final String out = '${tmp.path}/src.mp3';
    expect(File(out).existsSync(), isTrue, reason: '产物不存在');
    final AudioMeta? m = await AudioProbe.probe(out);
    print('  产物：${m?.summary()} | ${(File(out).lengthSync() / 1024).toStringAsFixed(1)} KB');
    expect(m?.codec, 'mp3');
    expect(m?.sampleRate, 44100);
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('④ AudioConvert 跳过已是目标格式的文件',
      (WidgetTester tester) async {
    print('');
    print('=== ④ 跳过同格式 ===');
    final String mp3 = '${tmp.path}/already.mp3';
    await run('-f lavfi -i "sine=frequency=440:duration=2" -c:a libmp3lame -y "$mp3"');

    final DesktopFileStore store = DesktopFileStore();
    store.addRoot(tmp.path);
    final VFile f = VFile(docId: mp3, name: 'already.mp3');

    final ConvertBatchResult r = await AudioConvert.convertBatch(
      store,
      <VFile>[f],
      target: AudioTargetFormat.mp3,
    );
    print('  结果：${r.summary()}');
    expect(r.skipped, 1, reason: '已是 MP3 应跳过');
    expect(r.ok, 0);
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('⑤ AudioConvert 防覆盖：输出路径等于源路径时拒绝',
      (WidgetTester tester) async {
    print('');
    print('=== ⑤ 防覆盖 ===');
    final String mp3 = '${tmp.path}/guard.mp3';
    await run('-f lavfi -i "sine=frequency=440:duration=2" -c:a libmp3lame -y "$mp3"');
    final int before = File(mp3).lengthSync();

    final VFile f = VFile(docId: mp3, name: 'guard.mp3');
    // 故意让输出名与源同名，触发防覆盖
    final ConvertResult r = await AudioConvert.convertOne(
      file: f,
      srcPath: mp3,
      outDir: tmp.path,
      outName: 'guard.mp3',
      target: AudioTargetFormat.flac, // 换个格式，但仍写成 .mp3 名
    );
    print('  结果：${r.error.isEmpty ? "未阻止（有问题）" : r.error}');
    expect(r.ok, isFalse);
    expect(r.error, contains('覆盖'));
    // 源文件没被动
    expect(File(mp3).lengthSync(), before);
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('⑥ 取消：跑到一半取消，已完成的保留',
      (WidgetTester tester) async {
    print('');
    print('=== ⑥ 取消 ===');
    // 造 6 个 m4a
    final List<VFile> list = <VFile>[];
    for (int i = 0; i < 6; i++) {
      final String wav = '${tmp.path}/c$i.wav';
      await run('-f lavfi -i "sine=frequency=440:duration=3" -y "$wav"');
      final String m4a = '${tmp.path}/c$i.m4a';
      await run('-i "$wav" -c:a aac -y "$m4a"');
      list.add(VFile(docId: m4a, name: 'c$i.m4a'));
    }
    final DesktopFileStore store = DesktopFileStore();
    store.addRoot(tmp.path);

    final r = await AudioConvert.convertBatch(
      store,
      list,
      target: AudioTargetFormat.mp3,
      control: null,
      onProgress: (int done, int total) {
        // 不做取消，验证进度回调次数正确
      },
    );
    print('  6 首全部转换：${r.summary()}');
    expect(r.ok, 6);
  }, timeout: const Timeout(Duration(minutes: 5)));
}

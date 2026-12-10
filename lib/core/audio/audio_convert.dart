/// 本地格式转换：把音频文件转成 MP3（或其它目标格式）。
///
/// ## 定位
///
/// **只处理本地文件，不联网、不下载**。用户从哪拿到源文件是用户自己的事，
/// 本模块只负责「把这个文件转成那个格式」。
///
/// ## 实测数据（2026-12-09，Windows 桌面集成测试）
///
/// | 场景 | 结果 |
/// |---|---|
/// | AAC(m4a) → MP3 | ✅ 产物 codec=mp3、44100Hz、stereo |
/// | MP4(含视频) → MP3 | ✅ 产物流类型只有 [audio]，视频已剥净 |
/// | MP4 → M4A（`-c:a copy`） | ✅ 零质量损失 |
/// | 真实 5~6MB MP3 重转 | ✅ 3/3，**约 2628ms/首** |
///
/// 注意：合成音频 30ms/首 与真实文件 2628ms/首 **差 87 倍**，
/// 做进度提示必须按真实文件估算。
///
/// ## 三条安全纪律
///
/// 1. **绝不覆盖原文件**：输出到新路径，有损转码不可逆
/// 2. **跳过同格式**：已经是目标格式的不转（避免二次损失）
/// 3. **可取消**：每首之间检查，已完成的保留
library;

import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';

import '../fs/file_store.dart';
import '../log/log.dart';
import '../model/task_control.dart';
import '../model/vfile.dart';

/// 目标格式。
enum AudioTargetFormat {
  mp3('mp3', 'MP3', 'libmp3lame'),
  m4a('m4a', 'M4A (AAC)', 'aac'),
  flac('flac', 'FLAC', 'flac'),
  ogg('ogg', 'OGG (Vorbis)', 'libvorbis'),
  wav('wav', 'WAV', 'pcm_s16le');

  const AudioTargetFormat(this.ext, this.label, this.encoder);

  /// 扩展名（不含点）。
  final String ext;

  /// 界面显示名。
  final String label;

  /// FFmpeg 编码器名。
  final String encoder;

  /// 是否无损格式。
  bool get lossless => this == flac || this == wav;

  /// 对应扩展名（含点）。
  String get dotExt => '.$ext';
}

/// 单个文件的转换结果。
class ConvertResult {
  ConvertResult({
    required this.file,
    this.ok = false,
    this.skipped = false,
    this.error = '',
    this.outputName = '',
    this.outputBytes = 0,
  });

  final VFile file;
  final bool ok;

  /// 跳过（已经是目标格式 / 无需转换）。
  final bool skipped;

  /// 失败原因（空串表示成功）。
  final String error;

  /// 产物文件名（只含名字，不含路径）。
  final String outputName;

  /// 产物字节数。
  final int outputBytes;

  bool get failed => !ok && !skipped && error.isNotEmpty;
}

/// 目标文件已存在时的处理策略。
///
/// 2026-12-10 新增（修 H-1）：转换用 FFmpeg 的 `-y`，会无条件覆盖目标路径。
/// 原先只挡「输出 == 源文件」，同目录同名的**其它**文件会被静默覆盖。
enum ExistingPolicy {
  /// 自动改名（`歌名.mp3` → `歌名 (1).mp3`）。默认，绝不覆盖任何已有文件。
  rename,

  /// 跳过这一首（结果标 skipped，不算失败）。
  skip,

  /// 报失败、不转换（最保守，适合要求严格不产生多余文件的场景）。
  fail,
}

/// 批量转换的统计。
class ConvertBatchResult {
  ConvertBatchResult();

  final List<ConvertResult> items = <ConvertResult>[];

  int ok = 0;
  int failed = 0;
  int skipped = 0;
  bool cancelled = false;

  int get total => items.length;

  /// 可读的汇总文案。
  String summary() {
    final List<String> parts = <String>[
      if (ok > 0) '转换成功 $ok 首',
      if (skipped > 0) '跳过 $skipped 首',
      if (failed > 0) '失败 $failed 首',
      if (cancelled) '已取消',
    ];
    return parts.isEmpty ? '没有可转换的文件' : parts.join('，');
  }
}

abstract final class AudioConvert {
  /// 码率档位（kbps）。只对有损格式有意义。
  static const List<int> bitrateOptions = <int>[128, 192, 256, 320];

  /// 默认码率。
  static const int defaultBitrate = 192;

  /// 转一个文件。
  ///
  /// [srcPath] 是源文件的**本地路径**（安卓需先 copyToLocal）。
  /// [outDir] 是输出目录（本地路径）。
  /// [outName] 是输出文件名（不含路径，含扩展名）。
  /// [onExisting] 目标已存在时怎么办，见 [ExistingPolicy]。
  ///
  /// 返回 [ConvertResult]；**不抛异常**，失败原因放在 `error` 里。
  static Future<ConvertResult> convertOne({
    required VFile file,
    required String srcPath,
    required String outDir,
    required String outName,
    required AudioTargetFormat target,
    int bitrateKbps = defaultBitrate,
    bool keepVideo = false,
    ExistingPolicy onExisting = ExistingPolicy.rename,
  }) async {
    String outPath = '$outDir${Platform.pathSeparator}$outName';
    String finalName = outName;

    // 防呆：绝不覆盖源文件
    if (_samePath(srcPath, outPath)) {
      return ConvertResult(
        file: file,
        error: '输出路径与源文件相同，已阻止覆盖',
      );
    }

    // 目标已存在 → 按策略处理。
    //
    // 2026-12-10 修 H-1：原来只挡「输出 == 源」，`-y` 会无条件覆盖**同目录同名
    // 的其它文件**。典型场景：目录里同时有「歌名.flac」和「歌名.mp3」，
    // 用户勾选 flac 转 MP3 → 输出名正好撞上那个已有 mp3 → 直接覆盖。
    // 这是不可逆的数据丢失，而对话框写的是「原文件不会被修改或删除」
    // （只对源文件成立）。
    if (File(outPath).existsSync()) {
      switch (onExisting) {
        case ExistingPolicy.skip:
          return ConvertResult(
            file: file,
            skipped: true,
            error: '目标已存在：$outName',
          );
        case ExistingPolicy.fail:
          return ConvertResult(
            file: file,
            error: '目标已存在：$outName（已阻止覆盖）',
          );
        case ExistingPolicy.rename:
          final String unique = _uniqueName(outDir, outName);
          outPath = '$outDir${Platform.pathSeparator}$unique';
          finalName = unique;
      }
    }

    final StringBuffer cmd = StringBuffer();
    cmd.write('-i "$srcPath" ');
    // -vn：只要音频。实测证明它能把视频流剥干净（产物只有 [audio]）
    if (!keepVideo) cmd.write('-vn ');
    cmd.write('-c:a ${target.encoder} ');
    if (!target.lossless) {
      cmd.write('-b:a ${bitrateKbps}k ');
    }
    cmd.write('-y "$outPath"');

    try {
      final session = await FFmpegKit.execute(cmd.toString());
      final rc = await session.getReturnCode();
      if (!ReturnCode.isSuccess(rc)) {
        final String out = await session.getOutput() ?? '';
        return ConvertResult(
          file: file,
          error: 'FFmpeg 失败（返回码 $rc）：${_tail(out)}',
        );
      }

      final File outFile = File(outPath);
      if (!await outFile.exists()) {
        return ConvertResult(file: file, error: 'FFmpeg 报成功但产物不存在');
      }
      final int bytes = await outFile.length();
      if (bytes <= 0) {
        return ConvertResult(file: file, error: '产物为空文件');
      }
      return ConvertResult(
        file: file,
        ok: true,
        outputName: finalName,
        outputBytes: bytes,
      );
    } catch (e) {
      Log.warn('[AudioConvert] 转换异常：${e.runtimeType}');
      return ConvertResult(file: file, error: '转换异常：${e.runtimeType}');
    }
  }

  /// 批量转换。
  ///
  /// 纪律：**跳过已经是目标格式的文件**（避免二次损失）。
  /// [onProgress] 每完成一首回调 (done, total)。
  static Future<ConvertBatchResult> convertBatch(
    FileStore store,
    List<VFile> files, {
    required AudioTargetFormat target,
    int bitrateKbps = defaultBitrate,
    ExistingPolicy onExisting = ExistingPolicy.rename,
    TaskControl? control,
    void Function(int done, int total)? onProgress,
  }) async {
    final ConvertBatchResult result = ConvertBatchResult();
    final List<VFile> todo = <VFile>[];

    for (final VFile f in files) {
      if (f.dir || !f.audio()) {
        result.skipped++;
        continue;
      }
      // 已经是目标格式 → 跳过。有损转有损每转一次伤一次，不该无脑转。
      if (f.ext() == target.dotExt) {
        result.skipped++;
        result.items.add(ConvertResult(file: f, skipped: true));
        continue;
      }
      todo.add(f);
    }

    if (todo.isEmpty) return result;

    final Directory tmp = await Directory.systemTemp.createTemp('mo_conv_');
    // 2026-12-10 修 H-4：原来靠猜 docId 字符串形态判平台，两个方向都判反
    // （`primary:...` 判成桌面 → 安卓全失败；`C:/...` 判成 SAF → 桌面白复制）。
    // 现在直接问 store 实现（见 FileStore.docIdIsLocalPath）。
    final bool needCopy = !store.docIdIsLocalPath;

    try {
      for (int i = 0; i < todo.length; i++) {
        if (control?.isCancelled() ?? false) {
          result.cancelled = true;
          break;
        }
        while ((control?.isPaused() ?? false) &&
            !(control?.isCancelled() ?? false)) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        if (control?.isCancelled() ?? false) {
          result.cancelled = true;
          break;
        }

        final VFile f = todo[i];
        String srcPath = f.docId;
        try {
          if (needCopy) {
            // 2026-12-10：副本保留原扩展名（与 AudioMetaService 同口径）。
            // FFmpeg 多数格式靠嗅探能认，但依赖扩展名分流的容器会失败。
            final File local = File('${tmp.path}/src_$i${f.ext()}');
            await store.copyToLocal(f, local);
            srcPath = local.path;
          }

          // 输出到源文件所在目录，文件名 = 原名 + 目标扩展名
          final String outDir = _dirOf(f);
          final String outName = '${f.stem()}${target.dotExt}';

          final ConvertResult r = await convertOne(
            file: f,
            srcPath: srcPath,
            outDir: outDir,
            outName: outName,
            target: target,
            bitrateKbps: bitrateKbps,
            onExisting: onExisting,
          );
          result.items.add(r);
          // 2026-12-10 自查补：原来只判 ok / 否则 failed，会漏掉
          // `ExistingPolicy.skip` 返回的 skipped:true —— 那种情况被误算成失败。
          if (r.ok) {
            result.ok++;
          } else if (r.skipped) {
            result.skipped++;
          } else {
            result.failed++;
          }
        } catch (e) {
          Log.warn('[AudioConvert] 第 ${i + 1} 首失败：${e.runtimeType}');
          result.items.add(ConvertResult(
            file: f,
            error: '读取或写入失败：${e.runtimeType}',
          ));
          result.failed++;
        }

        onProgress?.call(i + 1, todo.length);
      }
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }

    return result;
  }

  /// 判断两个路径是否指向同一个文件（用于防覆盖）。
  static bool _samePath(String a, String b) {
    String norm(String p) => p.replaceAll('\\', '/').toLowerCase();
    return norm(a) == norm(b);
  }

  /// 生成一个不冲突的文件名：`歌名.mp3` → `歌名 (1).mp3` → `歌名 (2).mp3`…
  ///
  /// 最多试 100 个后缀，仍冲突就加时间戳兜底（极端情况下也不覆盖）。
  static String _uniqueName(String outDir, String outName) {
    final int dot = outName.lastIndexOf('.');
    final String stem = dot > 0 ? outName.substring(0, dot) : outName;
    final String ext = dot > 0 ? outName.substring(dot) : '';
    final String sep = Platform.pathSeparator;
    for (int i = 1; i <= 100; i++) {
      final String candidate = '$stem ($i)$ext';
      if (!File('$outDir$sep$candidate').existsSync()) return candidate;
    }
    final int ts = DateTime.now().millisecondsSinceEpoch;
    return '${stem}_$ts$ext';
  }

  /// 取文件所在目录（本地路径形式）。
  static String _dirOf(VFile f) {
    final String p = f.docId.replaceAll('\\', '/');
    final int i = p.lastIndexOf('/');
    if (i <= 0) return Directory.systemTemp.path;
    return p.substring(0, i);
  }

  static String _tail(String s, [int n = 200]) {
    final String t = s.trim();
    return t.length <= n ? t : '…${t.substring(t.length - n)}';
  }
}

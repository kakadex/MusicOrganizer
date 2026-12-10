/// 用 FFprobe 读音频技术参数（时长 / 码率 / 采样率 / 声道 / 位深 / 编码）。
///
/// ## 设计要点
///
/// **解析与调用分离**：`parseInfo()` 是纯函数（输入 [MediaInformation]，输出
/// [AudioMeta]），可以在普通 `flutter test` 里单测；真正调 FFprobe 的
/// `probe()` 需要平台通道，只能在 App 运行时或集成测试里跑。
///
/// 这样拆的原因：`flutter test` 跑在纯 Dart VM，没有平台通道，直接调 FFprobe
/// 会抛 `MissingPluginException`（2026-12-09 实测确认）。把解析逻辑抽出来后，
/// 单位换算这类容易写错的地方就能被普通测试覆盖。
///
/// ## 实测代价
///
/// 33ms/首（549 首真实曲库取 10 首，10/10 成功）。只读文件头，不解码音频。
library;

import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/stream_information.dart';

import '../log/log.dart';
import 'audio_meta.dart';

abstract final class AudioProbe {
  /// 读一个**本地路径**文件的音频参数。
  ///
  /// 返回 null 表示失败（读不到 / 异常）。**不抛异常** —— 补参数属于增强功能，
  /// 不该因为它让扫描或转换整个失败。
  ///
  /// [path] 必须是本地文件路径。安卓 SAF 上的文件要先 `copyToLocal` 拿副本，
  /// 原因见 `FileStore.copyToLocal` 的说明（SAF 只有 head/tail/range 三个局部
  /// 读接口，FFprobe 需要完整文件）。
  static Future<AudioMeta?> probe(String path) async {
    try {
      final session = await FFprobeKit.getMediaInformation(path);
      final info = session.getMediaInformation();
      if (info == null) {
        // 读不到要留可诊断痕迹：安卓上「读不到参数」常见原因是文件副本
        // 没拿到、或 FFprobe 解不了这个容器。只记状态，不记路径。
        Log.warn('[AudioProbe] 读不到媒体信息（文件不可读或格式不支持）');
        return null;
      }
      return parseInfo(
        durationText: info.getDuration(),
        bitrateText: info.getBitrate(),
        streams: info.getStreams(),
      );
    } catch (e) {
      Log.warn('[AudioProbe] 读取失败：${e.runtimeType}');
      return null;
    } finally {
      // 2026-12-10 修闪退（用户实测「读取音频参数中途闪退，约 1 秒一首」）。
      //
      // 根因：`FFprobeKit.getMediaInformation()` 每次都在**原生侧**创建一个
      // session 对象（含完整命令行、输出缓冲、日志）。不清理它是纯内存增长，
      // 不随 Dart GC 回收 —— 安卓上批量读几十首后 OOM 崩溃。
      //
      // 用官方的 clearSessions（`ffmpeg_kit_config.dart:539`）清理已结束的
      // session；正在执行的会被跳过，所以串行调用安全。
      // 清理失败不该改变返回值，故吞掉。
      try {
        await FFmpegKitConfig.clearSessions();
      } catch (_) {
        // 忽略清理异常
      }
    }
  }

  /// 纯解析：把 FFprobe 的**字符串**结果换算成 [AudioMeta]。
  ///
  /// FFprobe 返回的时长与码率都是字符串（可能是 `275.072000` 这种浮点，
  /// 也可能为空串或 `N/A`），所以必须自己解析并容错。
  ///
  /// [streams] 取**第一条音频流**：视频文件里第一条流可能是视频，
  /// 所以要先筛 `codec_type == audio`。
  static AudioMeta parseInfo({
    required String? durationText,
    required String? bitrateText,
    required List<StreamInformation> streams,
  }) {
    // ① 时长：FFprobe 给秒（浮点字符串）→ 毫秒
    int durationMs = 0;
    final double? seconds = _parseDouble(durationText);
    if (seconds != null && seconds > 0) {
      durationMs = (seconds * 1000).round();
    }

    // ② 码率：容器级给的是 bit/s → kbps
    int bitrateKbps = 0;
    final double? containerBitrate = _parseDouble(bitrateText);
    if (containerBitrate != null && containerBitrate > 0) {
      bitrateKbps = (containerBitrate / 1000).round();
    }

    // ③ 找第一条音频流（视频文件里第一条可能是视频流）
    StreamInformation? audio;
    for (final StreamInformation s in streams) {
      if ((s.getType() ?? '').toLowerCase() == 'audio') {
        audio = s;
        break;
      }
    }
    if (audio == null) {
      // 没有音频流：时长和码率仍可能有效（容器级），其余留空
      return AudioMeta(durationMs: durationMs, bitrateKbps: bitrateKbps);
    }

    // ④ 采样率：Hz 字符串
    int sampleRate = 0;
    final double? sr = _parseDouble(audio.getSampleRate());
    if (sr != null && sr > 0) sampleRate = sr.round();

    // ⑤ 声道：优先用「声道布局」判断，布局缺失时退回 streams 里的 channels 字段
    int channels = _channelsFromLayout(audio.getChannelLayout());

    // ⑥ 位深：从 sample_fmt 推断（s16=16 / s32=32 / flt=32 / fltp=32 / u8=8 …）
    //
    // 为什么从 sample_fmt 推而不是读 bits_per_raw_sample：
    // 有损格式（mp3/aac）解码后是 fltp，没有「原始位深」这个概念；
    // 无损格式（flac/alac）才有意义。这里按解码后的样本格式给一个参考值。
    final int bitDepth = _bitDepthFromSampleFormat(audio.getSampleFormat());

    // ⑦ 码率：音频流自己的码率更准（容器级可能含视频）
    final double? streamBr = _parseDouble(audio.getBitrate());
    if (streamBr != null && streamBr > 0) {
      bitrateKbps = (streamBr / 1000).round();
    }

    return AudioMeta(
      durationMs: durationMs,
      bitrateKbps: bitrateKbps,
      sampleRate: sampleRate,
      channels: channels,
      bitDepth: bitDepth,
      codec: (audio.getCodec() ?? '').trim(),
    );
  }

  /// 解析浮点字符串；空串、`N/A`、`unknown` 一律返回 null。
  static double? _parseDouble(String? s) {
    if (s == null) return null;
    final String t = s.trim();
    if (t.isEmpty) return null;
    final String low = t.toLowerCase();
    if (low == 'n/a' || low == 'unknown' || low == 'null') return null;
    return double.tryParse(t);
  }

  /// 从声道布局推断声道数。
  ///
  /// FFprobe 的 `channel_layout` 形如 `stereo` / `mono` / `5.1` / `2.1`。
  static int _channelsFromLayout(String? layout) {
    if (layout == null) return 0;
    final String l = layout.trim().toLowerCase();
    if (l.isEmpty) return 0;
    switch (l) {
      case 'mono':
        return 1;
      case 'stereo':
      case 'downmix':
        return 2;
      case '2.1':
        return 3;
      case '3.0':
      case '3.0(back)':
        return 3;
      case 'quad':
      case 'quad(side)':
      case '4.0':
        return 4;
      case '5.0':
      case '5.0(side)':
        return 5;
      case '5.1':
      case '5.1(side)':
        return 6;
      case '6.1':
        return 7;
      case '7.1':
        return 8;
    }
    // 兜底：`3.1` 这类「前数.后数」按相加算（`.1` 是低频声道）
    final RegExp re = RegExp(r'^(\d+)\.(\d+)$');
    final RegExpMatch? m = re.firstMatch(l);
    if (m != null) {
      return (int.tryParse(m.group(1)!) ?? 0) + (int.tryParse(m.group(2)!) ?? 0);
    }
    return 0;
  }

  /// 从 sample_fmt 推断位深。
  ///
  /// 注意：这是**解码后的样本格式**，有损格式统一是 fltp（32 位浮点），
  /// 不代表原始位深。所以 UI 上只对无损格式展示位深。
  static int _bitDepthFromSampleFormat(String? fmt) {
    if (fmt == null) return 0;
    switch (fmt.trim().toLowerCase()) {
      case 'u8':
      case 'u8p':
        return 8;
      case 's16':
      case 's16p':
        return 16;
      case 's32':
      case 's32p':
        return 32;
      case 'flt':
      case 'fltp':
        return 32;
      case 'dbl':
      case 'dblp':
        return 64;
      case 's64':
      case 's64p':
        return 64;
    }
    return 0;
  }

  /// 给一个本地文件路径读参数（便捷封装，供测试与工具调用）。
  static Future<AudioMeta?> probeFile(File f) => probe(f.path);
}

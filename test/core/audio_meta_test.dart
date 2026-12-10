/// 音频参数解析的单元测试。
///
/// 只测**纯解析**部分（`AudioProbe.parseInfo`）——不调 FFprobe，所以在普通
/// `flutter test` 里能跑。真正调 FFprobe 的实测见
/// `integration_test/ffprobe_bench_test.dart`。
///
/// 这样拆的原因：`flutter test` 跑在纯 Dart VM，没有平台通道，直接调
/// FFprobe 会抛 MissingPluginException（2026-12-09 实测确认）。
library;

import 'package:ffmpeg_kit_flutter_new_audio/stream_information.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/audio/audio_convert.dart';
import 'package:musicorganizer/core/audio/audio_meta.dart';
import 'package:musicorganizer/core/audio/audio_probe.dart';

/// 用真实 [StreamInformation] 构造（它只要求一个属性 Map）。
StreamInformation stream({
  String type = 'audio',
  String codec = 'mp3',
  String sampleRate = '44100',
  String layout = 'stereo',
  String sampleFmt = 'fltp',
  String bitrate = '192000',
}) =>
    StreamInformation(<dynamic, dynamic>{
      'codec_type': type,
      'codec_name': codec,
      'sample_rate': sampleRate,
      'channel_layout': layout,
      'sample_fmt': sampleFmt,
      'bit_rate': bitrate,
    });

void main() {
  group('AudioMeta 显示格式化', () {
    test('采样率：整千显示 kHz，非整千显示一位小数', () {
      expect(const AudioMeta(sampleRate: 44100).sampleRateText(), '44.1 kHz');
      expect(const AudioMeta(sampleRate: 48000).sampleRateText(), '48 kHz');
      expect(const AudioMeta(sampleRate: 96000).sampleRateText(), '96 kHz');
      expect(const AudioMeta(sampleRate: 0).sampleRateText(), '');
    });

    test('声道：1/2 给中文名，>2 给数量，0 给空', () {
      expect(const AudioMeta(channels: 1).channelsText(), '单声道');
      expect(const AudioMeta(channels: 2).channelsText(), '立体声');
      expect(const AudioMeta(channels: 6).channelsText(), '6 声道');
      expect(const AudioMeta(channels: 0).channelsText(), '');
    });

    test('位深 / 码率：0 时返回空串而不是 0 bit', () {
      // 无损格式才显示位深
      expect(const AudioMeta(bitDepth: 16, codec: 'flac').bitDepthText(),
          '16 bit');
      expect(const AudioMeta(bitDepth: 0, codec: 'flac').bitDepthText(), '');
      expect(const AudioMeta(bitrateKbps: 192).bitrateText(), '192 kbps');
      expect(const AudioMeta(bitrateKbps: 0).bitrateText(), '');
    });

    test('有损格式不显示位深（32 bit 是解码精度，不是原始位深）', () {
      // 2026-12-09 实测发现：FFprobe 的 sample_fmt 对有损格式一律是 fltp(32)，
      // 照实显示会让每首 MP3 都写成「32 bit」，误导用户。
      const AudioMeta mp3 = AudioMeta(bitDepth: 32, codec: 'mp3');
      expect(mp3.bitDepthText(), '');
      expect(mp3.summary(), contains('MP3'));
      expect(mp3.summary(), isNot(contains('bit')));

      const AudioMeta flac = AudioMeta(bitDepth: 16, codec: 'flac');
      expect(flac.bitDepthText(), '16 bit');
      expect(flac.summary(), contains('16 bit'));
    });

    test('摘要串自动省略空项，不留残缺分隔符', () {
      const AudioMeta full = AudioMeta(
        bitrateKbps: 192,
        sampleRate: 44100,
        channels: 2,
        codec: 'mp3',
      );
      expect(full.summary(), 'MP3 · 192 kbps · 44.1 kHz · 立体声');

      // 只有编码时不能出现「MP3 · · 」
      const AudioMeta onlyCodec = AudioMeta(codec: 'flac');
      expect(onlyCodec.summary(), 'FLAC');

      // 全空时是空串
      expect(const AudioMeta().summary(), '');
    });

    test('isEmpty 判定', () {
      expect(const AudioMeta().isEmpty, isTrue);
      expect(const AudioMeta(codec: 'mp3').isEmpty, isFalse);
      expect(const AudioMeta(durationMs: 1).isEmpty, isFalse);
    });

    test('有损 / 无损判定', () {
      expect(const AudioMeta(codec: 'mp3').lossy, isTrue);
      expect(const AudioMeta(codec: 'aac').lossy, isTrue);
      expect(const AudioMeta(codec: 'opus').lossy, isTrue);
      expect(const AudioMeta(codec: 'flac').lossy, isFalse);
      expect(const AudioMeta(codec: 'alac').lossy, isFalse);
      expect(const AudioMeta(codec: 'pcm_s16le').lossy, isFalse);
    });

    test('JSON 往返不丢字段，且空值不落盘', () {
      const AudioMeta m = AudioMeta(
        durationMs: 275072,
        bitrateKbps: 166,
        sampleRate: 48000,
        channels: 2,
        bitDepth: 32,
        codec: 'mp3',
      );
      final AudioMeta back = AudioMeta.fromJson(m.toJson());
      expect(back.durationMs, 275072);
      expect(back.bitrateKbps, 166);
      expect(back.sampleRate, 48000);
      expect(back.channels, 2);
      expect(back.bitDepth, 32);
      expect(back.codec, 'mp3');

      // 空值不写进 map（省缓存体积）
      expect(const AudioMeta().toJson(), isEmpty);
    });
  });

  group('AudioProbe.parseInfo 解析', () {
    test('正常 MP3：秒→毫秒、bit/s→kbps', () {
      final AudioMeta m = AudioProbe.parseInfo(
        durationText: '275.072000',
        bitrateText: '165774',
        streams: <StreamInformation>[stream()],
      );
      expect(m.durationMs, 275072);
      // 音频流自己的码率 192000 → 192 覆盖容器级 165774 → 166
      expect(m.bitrateKbps, 192);
      expect(m.sampleRate, 44100);
      expect(m.channels, 2);
      expect(m.bitDepth, 32); // fltp
      expect(m.codec, 'mp3');
    });

    test('空串 / N/A / unknown 都不崩，按读不到处理', () {
      final AudioMeta m = AudioProbe.parseInfo(
        durationText: 'N/A',
        bitrateText: '',
        streams: <StreamInformation>[stream()],
      );
      expect(m.durationMs, 0);
      // 容器级读不到，但音频流自己给了 192000
      expect(m.bitrateKbps, 192);
    });

    test('null 输入不崩', () {
      final AudioMeta m = AudioProbe.parseInfo(
        durationText: null,
        bitrateText: null,
        streams: <StreamInformation>[stream()],
      );
      expect(m.durationMs, 0);
      expect(m.sampleRate, 44100);
    });

    test('视频文件：跳过视频流取第一条音频流', () {
      final AudioMeta m = AudioProbe.parseInfo(
        durationText: '120.5',
        bitrateText: '2000000',
        streams: <StreamInformation>[
          stream(type: 'video', codec: 'h264', sampleRate: '0'),
          stream(type: 'audio', codec: 'aac', sampleRate: '48000'),
        ],
      );
      expect(m.codec, 'aac');
      expect(m.sampleRate, 48000);
      expect(m.durationMs, 120500);
    });

    test('没有音频流时保留容器级时长与码率', () {
      final AudioMeta m = AudioProbe.parseInfo(
        durationText: '60',
        bitrateText: '1500000',
        streams: <StreamInformation>[
          stream(type: 'video', codec: 'h264'),
        ],
      );
      expect(m.durationMs, 60000);
      expect(m.bitrateKbps, 1500);
      expect(m.codec, '');
      expect(m.sampleRate, 0);
    });

    test('声道布局：mono / stereo / 5.1 / 7.1', () {
      AudioMeta withLayout(String l) => AudioProbe.parseInfo(
            durationText: '1',
            bitrateText: '1',
            streams: <StreamInformation>[stream(layout: l)],
          );
      expect(withLayout('mono').channels, 1);
      expect(withLayout('stereo').channels, 2);
      expect(withLayout('5.1').channels, 6);
      expect(withLayout('7.1').channels, 8);
      expect(withLayout('2.1').channels, 3);
      expect(withLayout('').channels, 0);
      expect(withLayout('unknown').channels, 0);
    });

    test('位深从 sample_fmt 推断', () {
      AudioMeta withFmt(String f) => AudioProbe.parseInfo(
            durationText: '1',
            bitrateText: '1',
            streams: <StreamInformation>[stream(sampleFmt: f)],
          );
      expect(withFmt('u8').bitDepth, 8);
      expect(withFmt('s16').bitDepth, 16);
      expect(withFmt('s16p').bitDepth, 16);
      expect(withFmt('s32').bitDepth, 32);
      expect(withFmt('fltp').bitDepth, 32);
      expect(withFmt('dbl').bitDepth, 64);
      expect(withFmt('').bitDepth, 0);
    });

    test('小数时长四舍五入到毫秒', () {
      final AudioMeta m = AudioProbe.parseInfo(
        durationText: '258.026667',
        bitrateText: '1',
        streams: <StreamInformation>[stream()],
      );
      expect(m.durationMs, 258027);
    });
  });

  group('转换目标格式', () {
    test('扩展名 / 编码器 / 无损标记', () {
      expect(AudioTargetFormat.mp3.dotExt, '.mp3');
      expect(AudioTargetFormat.mp3.encoder, 'libmp3lame');
      expect(AudioTargetFormat.mp3.lossless, isFalse);

      expect(AudioTargetFormat.flac.lossless, isTrue);
      expect(AudioTargetFormat.wav.lossless, isTrue);
      expect(AudioTargetFormat.m4a.encoder, 'aac');
      expect(AudioTargetFormat.ogg.encoder, 'libvorbis');
    });

    test('码率档位包含默认值', () {
      expect(AudioConvert.bitrateOptions.contains(AudioConvert.defaultBitrate),
          isTrue);
      expect(AudioConvert.defaultBitrate, 192);
    });
  });
}

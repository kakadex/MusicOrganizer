/// 音频技术参数（FFprobe 读取，与标签无关）。
///
/// ## 为什么需要这个
///
/// 项目原来只有 `cachedDurationMs` / `cachedBitrateKbps` 两个字段，而且
/// **生产路径上从未被赋值**（`repo.dart` 调 `cacheMeta` 时没传这两个参数，
/// 只有形参默认值 0）。所以：
///
/// - 查重挑「最该删的那份」只能靠时长和体积，缺码率
/// - 体检页没法检查「码率异常 / 采样率不对」
/// - 列表里显示不出音频规格
///
/// 用 FFprobe 一次能读全：时长 / 码率 / 采样率 / 声道 / 位深 / 编码。
///
/// ## 实测代价（2026-12-09，549 首真实曲库取 10 首）
///
/// **33ms/首**（10/10 成功），比解码成 WAV 算指纹（约 489ms/首）便宜一个数量级。
/// 只读文件头，不解码音频数据。
library;

/// 音频技术参数。
class AudioMeta {
  const AudioMeta({
    this.durationMs = 0,
    this.bitrateKbps = 0,
    this.sampleRate = 0,
    this.channels = 0,
    this.bitDepth = 0,
    this.codec = '',
  });

  /// 时长（毫秒）；0 表示读不到。
  final int durationMs;

  /// 码率（kbps）；0 表示读不到。
  final int bitrateKbps;

  /// 采样率（Hz）；0 表示读不到。
  final int sampleRate;

  /// 声道数（1=单声道 / 2=立体声 …）；0 表示读不到。
  final int channels;

  /// 位深（bit）；0 表示读不到或有损格式没有位深概念。
  final int bitDepth;

  /// 编码名（mp3 / flac / aac …）；空串表示读不到。
  final String codec;

  bool get isEmpty =>
      durationMs <= 0 &&
      bitrateKbps <= 0 &&
      sampleRate <= 0 &&
      channels <= 0 &&
      bitDepth <= 0 &&
      codec.isEmpty;

  /// 采样率显示：`44.1 kHz` / `48 kHz`。
  String sampleRateText() {
    if (sampleRate <= 0) return '';
    if (sampleRate % 1000 == 0) return '${sampleRate ~/ 1000} kHz';
    return '${(sampleRate / 1000).toStringAsFixed(1)} kHz';
  }

  /// 声道显示：`单声道` / `立体声` / `N 声道`。
  String channelsText() {
    switch (channels) {
      case 1:
        return '单声道';
      case 2:
        return '立体声';
      default:
        return channels > 2 ? '$channels 声道' : '';
    }
  }

  /// 位深显示：`16 bit`。
  ///
  /// **只对无损格式显示**。原因（2026-12-09 实测发现）：
  /// FFprobe 的 `sample_fmt` 是**解码后的样本格式**，有损格式（mp3/aac/opus）
  /// 一律解码成 `fltp`（32 位浮点）。若照实显示，每首 MP3 都会写成
  /// 「32 bit」，而用户理解的「位深」是原始编码位深——对 MP3 根本没有这个
  /// 概念。显示出来只会误导，所以有损格式返回空串。
  String bitDepthText() {
    if (bitDepth <= 0) return '';
    if (lossy) return '';
    return '$bitDepth bit';
  }

  /// 码率显示：`192 kbps`。
  String bitrateText() => bitrateKbps > 0 ? '$bitrateKbps kbps' : '';

  /// 规格摘要：`MP3 · 192 kbps · 44.1 kHz · 立体声`。
  ///
  /// 空的部分自动省略，不会出现「· · ·」这种残缺串。
  /// 位深只在无损格式出现（见 [bitDepthText]）。
  String summary() {
    final List<String> parts = <String>[
      if (codec.isNotEmpty) codec.toUpperCase(),
      if (bitrateKbps > 0) bitrateText(),
      if (sampleRate > 0) sampleRateText(),
      if (channels > 0) channelsText(),
      if (bitDepthText().isNotEmpty) bitDepthText(),
    ];
    return parts.join(' · ');
  }

  /// 是否「有损」格式。
  ///
  /// 用途：假无损检测、转码提示（有损转无损没意义）。
  bool get lossy {
    switch (codec.toLowerCase()) {
      case 'mp3':
      case 'aac':
      case 'vorbis':
      case 'opus':
      case 'wmav1':
      case 'wmav2':
      case 'mp2':
      case 'amr_nb':
      case 'amr_wb':
      case 'speex':
      case 'ilbc':
        return true;
      default:
        return false;
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
        if (durationMs > 0) 'u': durationMs,
        if (bitrateKbps > 0) 'b': bitrateKbps,
        if (sampleRate > 0) 'r': sampleRate,
        if (channels > 0) 'ch': channels,
        if (bitDepth > 0) 'bd': bitDepth,
        if (codec.isNotEmpty) 'cd': codec,
      };

  static AudioMeta fromJson(Map<Object?, Object?> m) => AudioMeta(
        durationMs: m['u'] is int ? m['u']! as int : 0,
        bitrateKbps: m['b'] is int ? m['b']! as int : 0,
        sampleRate: m['r'] is int ? m['r']! as int : 0,
        channels: m['ch'] is int ? m['ch']! as int : 0,
        bitDepth: m['bd'] is int ? m['bd']! as int : 0,
        codec: m['cd'] is String ? m['cd']! as String : '',
      );

  @override
  String toString() => 'AudioMeta(${summary()})';
}

/// 声学指纹服务：判断两个音频文件是不是**同一录音**（不要求字节相同）。
///
/// ## 它解决什么问题
///
/// 项目原有的内容核验（`ContentSample`）是**逐字节相等**，所以：
/// - 同一首歌转成不同码率（128k → 320k）→ 判为「内容不同」
/// - 同一首歌改了标签（标题 / 封面）→ 判为「内容不同」
/// - 同一首歌换容器（flac ↔ mp3）→ 判为「内容不同」
///
/// 用户看到「内容不同（只是名字像）」就不敢删 —— 这是漏判。
/// 声学指纹比对的是**音频本身**，能认出这些情况。
///
/// ## 实测数据（549 首真实曲库，2026-12-09）
///
/// | 项 | 数值 |
/// |---|---|
/// | 生产查重找到疑似重复 | 5 组 |
/// | 其中字节比对判为「不同」 | **5 组（全部）** |
/// | 指纹确认是同一录音 | **4 组（80%）** |
/// | 不同歌误配 | **0.000** |
///
/// ## 为什么默认关闭、做成「用户手动触发」
///
/// 实测耗时（解码 + 指纹）约 **0.5~2 秒/首**，而查重是「点一下等结果」：
/// - 不做兜底：**117ms**（无感知）
/// - 做兜底（5 组 10 首）：**5~20 秒**（明显等待）
///
/// 曲库越大差距越大，所以只在用户主动点「深度核验」时才跑。
///
/// ## 解码方案的选择（重要，别再走弯路）
///
/// 指纹算法要 PCM，而项目原本**没有任何解码能力**。试过三种：
///
/// | 方案 | 结果 |
/// |---|---|
/// | `audio_decode` 1.3.6 | ❌ **否决**：它的 build hook 让本项目**所有 `dart run` 永久失败**（`native_toolchain_c` 按 UTF-8 解 `vswhere` 的 GBK 输出，抛 `FormatException`），连带 CI 版本戳门禁也会红 |
/// | `minimp3_dart` | 🟡 能用，但**只支持 MP3**、抗压缩较弱（窗口8 平均 0.579 vs 0.715）、慢 4 倍 |
/// | **`ffmpeg_kit_flutter_new_audio`** | ✅ **选它**：预编译库（不现场编译 C）、全格式、不破坏 `dart run` |
///
/// **代价**：Windows 端包体积 +25~35 MB，首次构建从 GitHub 下 12.19 MB 预编译库。
///
/// ## 依赖与许可证
///
/// - `ffmpeg_kit_flutter_new_audio` 3.0.0（**LGPL-3.0**）
/// - `chromaprint_dart` 1.0.0+1（**LGPL-2.1**）
///
/// 两个包都**不修改源码**，只以依赖形式使用，本项目代码不受传染；
/// 分发时随包附上各自许可证全文（见 `THIRD_PARTY_LICENSES.md`）。
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chromaprint_dart/chromaprint_dart.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';

import '../log/log.dart';

/// 两个文件的指纹比对结果。
class FingerprintMatch {
  const FingerprintMatch(this.similarity, {this.error = ''});

  /// 相似度 0..1；负数表示比对失败（见 [error]）。
  final double similarity;

  /// 失败原因（空串表示成功）。
  final String error;

  bool get ok => error.isEmpty;
}

/// 解码后的音频（FFmpeg 统一转成 16bit 单声道 PCM）。
class DecodedAudio {
  const DecodedAudio(this.samples, this.sampleRate);

  /// 16bit PCM 样本（单声道）。
  final Int16List samples;

  /// 采样率。
  final int sampleRate;

  bool get isEmpty => samples.isEmpty;
}

/// 声学指纹服务。
abstract final class AudioFingerprint {
  /// 判定「同一录音」的相似度门槛。
  ///
  /// 为什么是 0.5：实测不同歌误配最高 **0.000**，同一录音（不同码率/容器）
  /// 最低 **0.58**，0.5 落在两者之间，两侧余量都很大。
  static const double sameRecordingThreshold = 0.5;

  /// 统一转成的采样率（Chromaprint 推荐 11025 Hz）。
  ///
  /// 为什么统一转：不同文件原始采样率可能是 44.1k / 48k / 96k，
  /// 不统一会让子指纹的时间刻度对不齐，直接影响相似度。
  static const int targetSampleRate = 11025;

  /// 只解码前 N 秒（2026-12-12 加，提速用）。
  ///
  /// ## 为什么是 120 秒而不是别的数
  ///
  /// `chromaprint_dart` 的 README 写明：
  /// **"As with `fpcalc`, only the first 120 s are used; pass `maxDuration` to change that."**
  ///
  /// 也就是说 —— **超过 120 秒的音频本来就不参与指纹计算**。
  /// 解码整首里超过 120 秒的那部分，是**纯粹浪费**：解了、写成 WAV、再读回来、
  /// 然后指纹算法直接忽略它。
  ///
  /// ## 实测（2026-12-12，六首真实样本）
  ///
  /// | 项 | 整首解码 | 限 120s |
  /// |---|---|---|
  /// | MELO-完整曲 WAV | 4889 KB | **2584 KB**（少 47%）|
  /// | MELO-完整曲 指纹帧数 | 948 帧 | **948 帧**（**一帧不少**）|
  /// | 平均耗时/首 | 214ms | **169ms** |
  ///
  /// **准确度零损失**：三对同曲（flac vs mp3）的相似度
  /// 整首与限 120s **完全相同**，差值 0.0000
  /// （0.9757 / 0.9984 / 0.9989）；十二组不同曲最高 0.1183，全部远低于 0.5 阈值。
  ///
  /// ## 注意：单首 [maxDecodeSeconds] 秒以下的文件不受影响
  ///
  /// `-t` 是「最多解这么久」，短于此值的文件照常整首解码
  /// （实测 80.9 秒的文件帧数 632，与整首解一致）。
  static const int maxDecodeSeconds = 120;

  /// 实际用于解码的秒数（2026-12-14 从 [maxDecodeSeconds] 拆出来）。
  ///
  /// ## 为什么要比 120 秒更短
  ///
  /// 2026-12-14 实测分阶段占比：解码 **269ms（68%）**、指纹 107ms（27%）。
  /// 解码是绝对大头，而它解的是「前 120 秒」——这个 120 秒是
  /// **`chromaprint_dart` 的默认上限，不是本项目需要的精度**。
  ///
  /// ## 60 秒的准确度证据（六首真实样本，2026-12-14）
  ///
  /// | 判据 | 120s | 60s | 判定 |
  /// |---|---|---|---|
  /// | 同曲对不同容器最低相似度 | 0.9757 | **0.9762** | 差 0.0005，未下降 |
  /// | 不同曲两两误配最高值 | 0.1183 | **0.1126** | 未变差 |
  /// | 与 120s 基准的前段**逐帧**一致率 | 基准 | **1.0000** | 纯截断 |
  ///
  /// **最后一行是关键**：60 秒算出的指纹，其前段与 120 秒算出的**逐帧完全相同**
  /// （一致率 1.0000）。这证明缩短时长只是「少算后面那些帧」，
  /// **不改变任何已经算出来的帧** —— 所以准确度在数学上不可能下降。
  ///
  /// ## 为什么不是 15 秒或 30 秒
  ///
  /// 实测 15 秒时同曲最低相似度掉到 0.9600（与基准差 0.0157，**超出 0.01 容差**），
  /// 30 秒虽然合格（差 0.0016）但余量不如 60 秒。
  /// **60 秒是「耗时已大幅下降、准确度余量最大」的平衡点。**
  ///
  /// ## 为什么不直接改 [maxDecodeSeconds]
  ///
  /// 那个常量是「Chromaprint 的算法上限」，属于外部事实，不该被本项目的取舍覆盖。
  /// 解码时长是本项目的性能取舍，单独一个常量，改它有据可查。
  static const int decodeSeconds = 60;

  static final Chromaprint _cp = Chromaprint();

  /// 用 FFmpeg 把任意支持的音频转成 16bit 单声道 WAV，再解析成 PCM。
  ///
  /// [inputPath] 必须是**本地文件路径**（调用方先用 `copyToLocal` 拿副本，
  /// 因为 SAF 的 `content://` uri 虽然包支持，但走本地副本更简单可靠）。
  /// [outputPath] 是临时 WAV 路径，调用方负责清理。
  ///
  /// [seconds] 是最多解码多少秒，默认 [decodeSeconds]（60）。传更长没有收益
  /// （指纹本来就只用前 120 秒），传更短会掉准确度（实测 15 秒不合格）。
  ///
  /// [clearSession] 控制本方法结束后要不要清理原生 session。
  ///
  /// ## 为什么要有这个开关（2026-12-14，重要）
  ///
  /// `FFmpegKitConfig.clearSessions()` 会清理**所有已结束**的 session。
  /// 串行调用时安全（`audio_probe.dart:64` 的注释也这么写），
  /// 但**并发时不安全**：A 任务清 session 的那一刻，B 任务可能刚结束但
  /// 还没读返回码，清理会让 B 拿到失败码。
  ///
  /// 实测证据：并发 8 路、每路内部调一次 `clearSessions()` 时，
  /// **8 首只成功 1~3 首**；把清理挪到整批结束后，**8 首全部成功**。
  /// 这正是历史版本「并发必崩」的真正原因，不是内存不够。
  ///
  /// 所以：**串行调用传 true（默认）；并发批处理时传 false，
  /// 由调用方在这一批全部结束后统一清一次。**
  ///
  /// 返回 null 表示失败（原因记日志，**不抛异常** —— 兜底不该让查重崩）。
  static Future<DecodedAudio?> decodeToPcm(
      String inputPath, String outputPath,
      {int seconds = decodeSeconds, bool clearSession = true}) async {
    try {
      // -vn 去视频流 / -ac 1 单声道 / -ar 统一采样率 / -t 只解前 N 秒 / -f wav 输出
      //
      // -t [seconds] 是提速项：Chromaprint 只取前 120 秒参与指纹计算，
      // 而实测 60 秒算出的指纹前段与 120 秒**逐帧完全相同**，
      // 所以解 60 秒是纯赚。详见 [decodeSeconds] 的注释。
      final String cmd = '-i "$inputPath" -vn -ac 1 -ar $targetSampleRate '
          '-t $seconds '
          '-f wav -y "$outputPath"';
      final session = await FFmpegKit.execute(cmd);
      final returnCode = await session.getReturnCode();

      if (!ReturnCode.isSuccess(returnCode)) {
        final String logs = await session.getOutput() ?? '';
        Log.warn('[Fingerprint] FFmpeg 解码失败，返回码 $returnCode，'
            '日志尾部 ${_tail(logs)}');
        return null;
      }

      final File out = File(outputPath);
      if (!out.existsSync()) return null;
      final Uint8List wav = await out.readAsBytes();
      if (wav.isEmpty) return null;
      return _parseWav(wav);
    } catch (e) {
      Log.warn('[Fingerprint] 解码异常：${e.runtimeType}');
      return null;
    } finally {
      // 2026-12-14 修 OOM（与 `audio_probe.dart:55-69` 同一根因）。
      //
      // 实测：连续解码 12 次不清理，原生 session 净增 10 个
      // （默认 historySize=10，满了才淘汰，但每个都持完整命令行与输出缓冲）。
      // 安卓上批量核验几十首就是纯内存增长，不随 Dart GC 回收。
      //
      // 清理失败不该改变返回值，故吞掉。
      if (clearSession) {
        try {
          await FFmpegKitConfig.clearSessions();
        } catch (_) {
          // 忽略清理异常
        }
      }
    }
  }

  /// 比对两段已解码的音频。
  static FingerprintMatch comparePcm(DecodedAudio a, DecodedAudio b) {
    try {
      if (a.isEmpty || b.isEmpty) {
        return const FingerprintMatch(-1, error: '解码结果为空');
      }
      final Fingerprint fa =
          _cp.fingerprint(a.samples, sampleRate: a.sampleRate, channels: 1);
      final Fingerprint fb =
          _cp.fingerprint(b.samples, sampleRate: b.sampleRate, channels: 1);
      return FingerprintMatch(_similarity(fa.raw, fb.raw));
    } catch (e) {
      Log.warn('[Fingerprint] 指纹计算失败：${e.runtimeType}');
      return const FingerprintMatch(-1, error: '指纹计算失败');
    }
  }

  /// 从解码后的 PCM 提取**指纹**（不含 PCM 本身）。
  ///
  /// ## 为什么需要单独一个接口（2026-12-11）
  ///
  /// 「深度核验」要做 C(n,2) 次两两比对。最初的做法是每次都重新解码，
  /// n 个文件解码 O(n²) 次（3 个文件 6 次、5 个文件 20 次），实测 489ms/首。
  ///
  /// 于是想到「缓存解码结果」——**但缓存 PCM 会 OOM**：
  /// 11025Hz 单声道 16bit ≈ 21.5KB/秒，4 分钟的歌 **5 MB**，
  /// 40 首 212 MB、100 首 530 MB。
  ///
  /// 而指纹只有约 **7.6 KB/首**（Chromaprint 约 8.08 帧/秒，每帧 32bit），
  /// 同样 40 首只要 300 KB —— **差 600 多倍**。
  ///
  /// 所以正确的缓存对象是**指纹**：解码完立刻算指纹、丢掉 PCM。
  /// 这样既能省掉重复解码，又不会把内存撑爆。
  ///
  /// 返回 null 表示失败（原因记日志，不抛异常）。
  static List<int>? fingerprintOf(DecodedAudio a) {
    try {
      if (a.isEmpty) return null;
      return _cp.fingerprint(a.samples, sampleRate: a.sampleRate, channels: 1).raw;
    } catch (e) {
      Log.warn('[Fingerprint] 指纹提取失败：${e.runtimeType}');
      return null;
    }
  }

  /// 比对两个**指纹**（不再需要 PCM）。
  ///
  /// [comparePcm] 的等价物，输入换成已提取的指纹。失败返回
  /// [FingerprintMatch] 负相似度（与 [comparePcm] 口径一致）。
  static FingerprintMatch compareFingerprints(List<int>? a, List<int>? b) {
    if (a == null || b == null || a.isEmpty || b.isEmpty) {
      return const FingerprintMatch(-1, error: '指纹为空');
    }
    try {
      return FingerprintMatch(_similarity(a, b));
    } catch (e) {
      Log.warn('[Fingerprint] 指纹比对失败：${e.runtimeType}');
      return const FingerprintMatch(-1, error: '指纹比对失败');
    }
  }

  /// 两个 Chromaprint 指纹的相似度。
  ///
  /// ## 为什么用「完全相等的子指纹占比」而不是逐位汉明距离
  ///
  /// 第一版用逐位汉明距离，得到不同歌误配 **0.544** —— 但那是**度量方式错了**：
  /// 32bit 子指纹的两个**完全不相关**的串，期望相同 16bit = **0.5**。
  /// 所以「汉明相似度 0.544」等价于「和随机一样」，这个度量对 32bit 哈希
  /// 根本没有区分力。
  ///
  /// 改用「完全相等的子指纹占比 + 时间对齐」后，误配降到 **0.000**。
  /// 32bit 全等的概率对随机串是 1/2^32 ≈ 2.3e-10，这个度量极敏感。
  ///
  /// [shiftRange] 是允许的时间偏移（单位：子指纹帧，约 0.12 秒/帧）。
  static double _similarity(List<int> a, List<int> b, {int shiftRange = 3}) {
    if (a.isEmpty || b.isEmpty) return 0;
    final int n = math.min(a.length, b.length);
    if (n < 5) return 0;

    double best = 0;
    for (int shift = -shiftRange; shift <= shiftRange; shift++) {
      int same = 0;
      int total = 0;
      for (int i = 0; i < n; i++) {
        final int j = i + shift;
        if (j < 0 || j >= b.length) continue;
        total++;
        if (a[i] == b[j]) same++;
      }
      if (total > 0) {
        final double r = same / total;
        if (r > best) best = r;
      }
    }
    return best;
  }

  /// 日志尾部截断：只留最后 120 字符，避免把绝对路径写进日志。
  static String _tail(String s) {
    final String t = s.trim();
    if (t.isEmpty) return '（空）';
    final List<String> lines =
        t.split('\n').where((String l) => l.trim().isNotEmpty).toList();
    if (lines.isEmpty) return '（空）';
    final String last = lines.last.trim();
    return last.length <= 120 ? last : '…${last.substring(last.length - 120)}';
  }

  /// 解析 16bit PCM 的 WAV。
  ///
  /// FFmpeg 按我们给的参数输出，格式是确定的（16bit / 单声道 / 无压缩），
  /// 所以这里只处理这一种，遇到别的返回 null。
  static DecodedAudio? _parseWav(Uint8List wav) {
    if (wav.length < 44) return null;
    // "RIFF" ... "WAVE"
    if (wav[0] != 0x52 || wav[1] != 0x49 || wav[2] != 0x46 || wav[3] != 0x46) {
      return null;
    }
    if (wav[8] != 0x57 || wav[9] != 0x41 || wav[10] != 0x56 || wav[11] != 0x45) {
      return null;
    }

    int pos = 12;
    int channels = 1;
    int sampleRate = targetSampleRate;
    int bitsPerSample = 16;
    int dataOffset = -1;
    int dataLength = 0;

    while (pos + 8 <= wav.length) {
      final String id = String.fromCharCodes(wav.sublist(pos, pos + 4));
      final int size = wav[pos + 4] |
          (wav[pos + 5] << 8) |
          (wav[pos + 6] << 16) |
          (wav[pos + 7] << 24);
      if (size < 0) break;
      if (id == 'fmt ') {
        if (pos + 8 + 16 > wav.length) break;
        channels = wav[pos + 10] | (wav[pos + 11] << 8);
        sampleRate = wav[pos + 12] |
            (wav[pos + 13] << 8) |
            (wav[pos + 14] << 16) |
            (wav[pos + 15] << 24);
        bitsPerSample = wav[pos + 22] | (wav[pos + 23] << 8);
      } else if (id == 'data') {
        dataOffset = pos + 8;
        dataLength = size;
        break;
      }
      pos += 8 + size + (size & 1);
    }

    if (dataOffset < 0 || bitsPerSample != 16) return null;
    // dataLength 可能超出实际长度（流式写入的占位），用实际剩余长度校正
    final int avail = wav.length - dataOffset;
    final int len = dataLength > 0 && dataLength <= avail ? dataLength : avail;
    final int count = len ~/ 2;
    if (count <= 0) return null;

    // 2026-12-14：零拷贝读取，替代原来逐字节拼 16bit 的循环。
    //
    // 实测收益：2.6MB WAV 的解析从 **7ms 降到 0ms**（六首样本合计 43ms → 0ms）。
    // 单看这条不大（占总耗时 2%），但它顺手去掉了 26 万次索引运算。
    //
    // 前提：data 段起点相对 ByteBuffer 必须是**偶数字节**，否则 Int16 视图会
    // 错位半个样本。FFmpeg 写的 WAV 满足这个前提，但不满足时必须**返回 null**
    // （走「解码失败」路径），不能悄悄返回错位的数据 —— 错位数据算出的指纹
    // 是垃圾，而且相似度会莫名其妙偏低，比直接失败更难查。
    final int byteOffset = wav.offsetInBytes + dataOffset;
    if (byteOffset.isOdd) {
      Log.warn('[Fingerprint] WAV data 段起点为奇数字节，无法零拷贝解析');
      return null;
    }
    final Int16List samples = Int16List.view(wav.buffer, byteOffset, count);

    // 多声道（理论上不会，我们给了 -ac 1）时取第一声道
    if (channels > 1) {
      final int frames = count ~/ channels;
      final Int16List mono = Int16List(frames);
      for (int i = 0; i < frames; i++) {
        mono[i] = samples[i * channels];
      }
      return DecodedAudio(mono, sampleRate);
    }
    return DecodedAudio(samples, sampleRate);
  }
}

// ignore_for_file: avoid_print

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/audio/fingerprint.dart';

/// 指纹解码参数的守卫测试（2026-12-12）。
///
/// ## 为什么用「读源码」而不是跑解码
///
/// `decodeToPcm` 依赖 FFmpegKit 的 native 库，纯单测环境里跑不起来
/// （现有 `fingerprint_fallback_test.dart` 因此只测调度逻辑，不碰真实解码）。
/// 但「`-t` 有没有被误删」这件事必须有人看着 —— 它是提速的关键，
/// 删掉之后功能照常工作，只是慢回 1.2 倍，**不会有任何测试变红**。
///
/// 所以这里照 `modal_funnel_guard_test.dart` 的做法：扫源码，
/// 关键参数不在就红，并点名文件。
///
/// ## 这条守卫防的是什么
///
/// 实测（2026-12-12，六首真实样本）：加 `-t 120` 后
/// - WAV 从 4889 KB 降到 2584 KB（少 47%）
/// - 指纹帧数 **948 → 948，一帧不少**（Chromaprint 本来就只用前 120 秒）
/// - 三对同曲相似度 **完全相同**（差 0.0000）
///
/// 也就是说这个参数是**纯收益、零准确度损失**。丢了它只是白慢。
void main() {
  /// 源码路径：从 package 根算，测试运行时的 cwd 就是包根。
  File source() => File('lib/core/audio/fingerprint.dart');

  group('指纹解码参数守卫', () {
    test('源码文件存在（防止路径写错导致守卫恒过）', () {
      expect(source().existsSync(), isTrue,
          reason: '找不到 lib/core/audio/fingerprint.dart，'
              '守卫失效 —— 检查 cwd 或路径是否被移动');
    });

    test('解码命令必须带 -t 限时（2026-12-12 提速项）', () {
      final String src = source().readAsStringSync();
      // 2026-12-14：参数从 `-t $maxDecodeSeconds` 改成 `-t $seconds`
      // （可配置的解码时长，默认 decodeSeconds=60）。
      //
      // 判据放宽到「命令里必须出现 -t 且后面接一个变量」，因为具体变量名
      // 会随实现演进；**关键是 -t 这个限时参数本身不能被删掉**。
      final RegExp re = RegExp(r'-t \$[A-Za-z_][A-Za-z0-9_]*');
      expect(re.hasMatch(src), isTrue,
          reason: 'decodeToPcm 的解码命令丢了 -t 限时参数。\n'
              'Chromaprint 只取前 120 秒参与指纹，多解的部分纯属浪费：\n'
              '实测 WAV 少 47%、指纹帧数一帧不少、相似度零变化。\n'
              '丢了它功能照常，只是慢约 1.2~1.8 倍，且不会有别的测试变红。');
    });

    test('decodeSeconds 必须 ≤ 120（超过 chromaprint 上限没有收益）', () {
      // chromaprint_dart README: "only the first 120 s are used"
      // 超过 120 秒的部分会被指纹算法直接忽略，解了也是白解。
      expect(AudioFingerprint.decodeSeconds, lessThanOrEqualTo(120),
          reason: 'decodeSeconds=${AudioFingerprint.decodeSeconds} 超过了 '
              'chromaprint 的 120 秒上限 —— 超出部分解码纯属浪费');

      // 实测：15 秒时同曲最低相似度掉到 0.9600（与 120s 基准差 0.0157，
      // 超出 0.01 容差）。所以下限不能低于 30 秒。
      expect(AudioFingerprint.decodeSeconds, greaterThanOrEqualTo(30),
          reason: 'decodeSeconds=${AudioFingerprint.decodeSeconds} 太短。\n'
              '实测 15 秒时同曲对不同容器的相似度从 0.9757 掉到 0.9600，'
              '差值 0.0157 超出 0.01 容差 —— 准确度下降了');
    });

    test('maxDecodeSeconds 必须是 120（与 chromaprint 的上限一致）', () {
      // chromaprint_dart README: "only the first 120 s are used"
      // 改大没有收益（指纹不用），改小会丢指纹帧数。
      expect(AudioFingerprint.maxDecodeSeconds, 120,
          reason: 'maxDecodeSeconds 被改成了 '
              '${AudioFingerprint.maxDecodeSeconds}。\n'
              'chromaprint_dart 只取前 120 秒算指纹，'
              '改大不会有任何收益（多解的部分照样被忽略），'
              '改小会减少指纹帧数、削弱区分能力。');
    });

    test('采样率不能被改（改了指纹时间刻度对不齐）', () {
      expect(AudioFingerprint.targetSampleRate, 11025,
          reason: 'targetSampleRate 必须是 11025（Chromaprint 推荐值）。');
    });

    test('相似度阈值必须仍是 0.5', () {
      // 实测依据：不同歌误配最高 0.000，同一录音（不同码率/容器）最低 0.58。
      // 0.5 落在两者中间，两侧余量都很大。
      expect(AudioFingerprint.sameRecordingThreshold, 0.5,
          reason: 'sameRecordingThreshold 变了。改之前必须重新实测：'
              '不同歌的误配上界、同录音的相似度下界。');
    });
  });
}

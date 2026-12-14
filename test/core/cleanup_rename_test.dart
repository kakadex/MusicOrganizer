// ignore_for_file: avoid_print

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/match/text_util.dart';

/// **文件名清理（去污染后缀）能力验证**（2026-12-14）。
///
/// ## 为什么写这个测试
///
/// 用户报「文件名清理污染后缀功能去哪里了，现在怎么只有按照规则改名了」。
///
/// 查代码发现：`Cleaner.planCleanup`（去污染后缀的核心）**全仓没有任何单元测试**
/// ——`test/` 下 grep `planCleanup` 零命中。也就是说这个功能从上线到现在
/// 没有任何自动化验证过它到底能不能工作。
///
/// 这个测试补上这块空白，并用**用户真实曲库里的文件名**做样本。
///
/// ## 期望值来源
///
/// 不是「照实现算一遍」，而是**人工判断什么才是干净的文件名**。
/// 比如 `《A迪嘎嘎》 (1).mp3` 该变成 `《A迪嘎嘎》.mp3` —— 这个期望
/// 来自「(1) 是 Windows 复制文件时加的后缀，不属于歌名」这个事实，
/// 不是从代码里读出来的。
void main() {
  group('去污染后缀：(N) 形式', () {
    test('《A迪嘎嘎》 (1) → 《A迪嘎嘎》', () {
      // 用户曲库里真实存在的文件名（2026-12-14 实测，41 个这种副本）
      expect(TextUtil.normalizeStemForCleanup('《A迪嘎嘎》 (1)'), '《A迪嘎嘎》');
    });

    test('《主力在哪里》 (2) → 《主力在哪里》', () {
      expect(TextUtil.normalizeStemForCleanup('《主力在哪里》 (2)'), '《主力在哪里》');
    });

    test('半角与全角括号都要处理', () {
      // 半角
      expect(TextUtil.normalizeStemForCleanup('歌曲 (3)'), '歌曲');
      // 全角
      expect(TextUtil.normalizeStemForCleanup('歌曲（3）'), '歌曲');
      // 括号内带空格
      expect(TextUtil.normalizeStemForCleanup('歌曲 ( 3 )'), '歌曲');
    });
  });

  group('去污染后缀：_N 形式', () {
    test('song_1 → song', () {
      expect(TextUtil.normalizeStemForCleanup('song_1'), 'song');
    });

    test('song_12 → song', () {
      expect(TextUtil.normalizeStemForCleanup('song_12'), 'song');
    });

    test('混合链 song_1_2 → song', () {
      expect(TextUtil.normalizeStemForCleanup('song_1_2'), 'song');
    });
  });

  group('去污染后缀：副本 / copy 形式', () {
    test('song - 副本 → song', () {
      expect(TextUtil.normalizeStemForCleanup('song - 副本'), 'song');
    });

    test('song - 副本 (2) → song', () {
      expect(TextUtil.normalizeStemForCleanup('song - 副本 (2)'), 'song');
    });

    test('song copy → song', () {
      expect(TextUtil.normalizeStemForCleanup('song copy'), 'song');
    });

    test('song - Copy 2 → song', () {
      expect(TextUtil.normalizeStemForCleanup('song - Copy 2'), 'song');
    });
  });

  group('重编码标记', () {
    test('song_x264 → song', () {
      expect(TextUtil.normalizeStemForCleanup('song_x264'), 'song');
    });

    test('song_hevc → song', () {
      expect(TextUtil.normalizeStemForCleanup('song_hevc'), 'song');
    });

    test('song_crf23 → song', () {
      expect(TextUtil.normalizeStemForCleanup('song_crf23'), 'song');
    });

    test('song_ffmpeg → song', () {
      expect(TextUtil.normalizeStemForCleanup('song_ffmpeg'), 'song');
    });
  });

  group('组合污染链', () {
    test('song_x264_副本 (1) → song（多轮剥离）', () {
      expect(TextUtil.normalizeStemForCleanup('song_x264_副本 (1)'), 'song');
    });

    test('song_crf23_1 → song', () {
      expect(TextUtil.normalizeStemForCleanup('song_crf23_1'), 'song');
    });
  });

  group('中文去空格', () {
    test('中文名里的空格要去掉', () {
      // 中文文件名里的空格通常是复制/转码时引入的噪音
      expect(TextUtil.normalizeStemForCleanup('歌 曲 名'), '歌曲名');
    });

    test('纯英文名保留空格（英文空格是正常的词分隔）', () {
      expect(TextUtil.normalizeStemForCleanup('Song Name'), 'Song Name');
    });
  });

  group('不能误伤（这条最重要）', () {
    // 「拿不准就不动」是设计原则。下面这些**不该被改**，
    // 改了就是误伤 —— 把用户正常的文件名改坏，比不改更糟。

    test('歌名本身带数字结尾的不动', () {
      // 《七里香》不含数字；但「1984」这种是真歌名
      expect(TextUtil.normalizeStemForCleanup('1984'), '1984');
    });

    test('括号里不是数字的不动（但中文名会去空格，见下一条）', () {
      // (Live) / (Remix) 是版本信息，不是复制后缀 —— 括号内容必须保留。
      //
      // 但注意：含中文的文件名会走「去全部空格」这一步，
      // 所以 `歌曲 (Live)` 会变成 `歌曲(Live)` —— **括号内容没丢，
      // 只是空格被去掉了**。这是 `normalizeStemForCleanup` 的既有设计
      // （注释写明「含中文则去全部空格」），不是本测试要改的行为。
      expect(TextUtil.normalizeStemForCleanup('歌曲 (Live)'), '歌曲(Live)',
          reason: '括号里的 Live 必须保留（不能当污染后缀剥掉），'
              '但中文名的空格会被去掉 —— 这是设计如此');
      expect(TextUtil.normalizeStemForCleanup('歌曲 (Remix)'), '歌曲(Remix)');

      // 纯英文名不走去空格，所以原样保留
      expect(TextUtil.normalizeStemForCleanup('Song (Live)'), 'Song (Live)');
      expect(TextUtil.normalizeStemForCleanup('Song (Remix)'), 'Song (Remix)');
    });

    test('本来就干净的名字不变', () {
      expect(TextUtil.normalizeStemForCleanup('《A迪嘎嘎》'), '《A迪嘎嘎》');
      expect(TextUtil.normalizeStemForCleanup('《十年套牢》'), '《十年套牢》');
    });

    test('空串与 null 安全', () {
      expect(TextUtil.normalizeStemForCleanup(''), '');
      expect(TextUtil.normalizeStemForCleanup(null), '');
    });

    test('全部都是后缀时不能返回空（保守：不动）', () {
      // " (1)" 剥完是空串 —— 这时应返回原值，不能变成空文件名
      final String r = TextUtil.normalizeStemForCleanup(' (1)');
      expect(r.isNotEmpty, isTrue,
          reason: '剥完为空时必须保留原名，否则会生成空文件名');
    });
  });
}

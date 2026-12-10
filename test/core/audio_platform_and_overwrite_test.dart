/// 平台分支判定 + 转换目标已存在的回归测试。
///
/// 覆盖 2026-12-10 审查发现的四道阻断项中的三条：
/// - **H-4 平台判定**：原来靠正则猜 `docId` 形态，两个方向都判反
/// - **H-1 同名覆盖**：原来 `-y` 会覆盖同目录同名文件
/// - **H-11 缺测试**：`AudioConvert` / `AudioMetaService` 此前零测试
///
/// 全部是纯 Dart 单元测试，不需要 FFmpeg 平台通道。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/audio/audio_convert.dart';
import 'package:musicorganizer/core/fs/desktop_file_store.dart';
import 'package:musicorganizer/core/fs/saf_file_store.dart';
import 'package:musicorganizer/core/model/vfile.dart';

/// 造一个最小 VFile。
VFile _vf(String path, String name) => VFile(docId: path, name: name);

void main() {
  group('H-4 平台判定：由实现给出，不靠猜字符串', () {
    test('桌面实现 → true（docId 就是文件路径）', () {
      expect(DesktopFileStore().docIdIsLocalPath, isTrue,
          reason: '桌面 docId 是 _canonicalize(path) 的产物，可直接交给 FFmpeg');
    });

    test('SAF 实现 → false（必须先 copyToLocal）', () {
      expect(SafFileStore().docIdIsLocalPath, isFalse,
          reason: '安卓 SAF 的 docId 是 primary:Music/a.mp3 这类文档 id');
    });

    test('关键反证：旧的正则判据两个方向都错', () {
      // 复刻修前的实现，钉住「为什么不能靠字符串猜平台」
      bool oldIsDesktopPath(String id) {
        if (id.startsWith('content://')) return false;
        final RegExp safLike = RegExp(r'^[0-9A-Fa-f\-]+:');
        if (safLike.hasMatch(id)) return false;
        return id.contains(':') || id.startsWith('/');
      }

      // 安卓内部存储（绝大多数用户）：primary 不是纯十六进制 → 判成桌面
      expect(oldIsDesktopPath('primary:Music/a.mp3'), isTrue,
          reason: '旧判据把 primary: 判成桌面 → 安卓把 SAF id 当路径交给 FFprobe，必然失败');
      // 桌面 Windows 盘符：C 恰好是十六进制字符 → 判成 SAF
      expect(oldIsDesktopPath('C:/Music/a.mp3'), isFalse,
          reason: '旧判据把 C:/ 判成 SAF → 桌面每首白复制一遍整个文件');
      // 两条一起说明：这个正则不可救，必须换成问实现
    });
  });

  group('H-1 目标已存在时不覆盖', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('mo_existing_');
    });

    tearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('fail 策略：转码前就拒绝，已有文件一个字节都不动', () async {
      final File src = File('${tmp.path}/a.flac');
      await src.writeAsBytes(<int>[1, 2, 3]);
      final File existing = File('${tmp.path}/a.mp3');
      await existing.writeAsBytes(<int>[9, 9, 9]);

      final ConvertResult r = await AudioConvert.convertOne(
        file: _vf(src.path, 'a.flac'),
        srcPath: src.path,
        outDir: tmp.path,
        outName: 'a.mp3',
        target: AudioTargetFormat.mp3,
        onExisting: ExistingPolicy.fail,
      );

      expect(r.ok, isFalse);
      expect(r.error, contains('已存在'));
      expect(existing.readAsBytesSync(), <int>[9, 9, 9],
          reason: 'H-1 核心：已有文件绝不能被动');
    });

    test('skip 策略：标 skipped 而非 failed，文件不动', () async {
      final File src = File('${tmp.path}/b.flac');
      await src.writeAsBytes(<int>[1, 2, 3]);
      final File existing = File('${tmp.path}/b.mp3');
      await existing.writeAsBytes(<int>[7, 7]);

      final ConvertResult r = await AudioConvert.convertOne(
        file: _vf(src.path, 'b.flac'),
        srcPath: src.path,
        outDir: tmp.path,
        outName: 'b.mp3',
        target: AudioTargetFormat.mp3,
        onExisting: ExistingPolicy.skip,
      );

      expect(r.skipped, isTrue, reason: 'skip 不算失败');
      expect(existing.readAsBytesSync(), <int>[7, 7]);
    });

    test('输出路径 == 源路径 → 任何策略都拒绝（原有防呆）', () async {
      final File src = File('${tmp.path}/c.mp3');
      await src.writeAsBytes(<int>[1, 2, 3]);

      final ConvertResult r = await AudioConvert.convertOne(
        file: _vf(src.path, 'c.mp3'),
        srcPath: src.path,
        outDir: tmp.path,
        outName: 'c.mp3',
        target: AudioTargetFormat.mp3,
        onExisting: ExistingPolicy.rename,
      );

      expect(r.ok, isFalse);
      expect(r.error, contains('覆盖'));
      expect(src.readAsBytesSync(), <int>[1, 2, 3]);
    });
  });

  group('批量转换统计口径', () {
    test('空列表：三项都是 0，不崩', () async {
      final DesktopFileStore store = DesktopFileStore();
      final ConvertBatchResult r = await AudioConvert.convertBatch(
        store,
        <VFile>[],
        target: AudioTargetFormat.mp3,
      );
      expect(r.ok, 0);
      expect(r.failed, 0);
      expect(r.skipped, 0);
      expect(r.cancelled, isFalse);
    });

    test('已是目标格式的计 skipped，不产生 todo', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('mo_batch_');
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });
      final File mp3 = File('${tmp.path}/x.mp3');
      await mp3.writeAsBytes(<int>[1]);
      final DesktopFileStore store = DesktopFileStore();
      store.addRoot(tmp.path);

      final ConvertBatchResult r = await AudioConvert.convertBatch(
        store,
        <VFile>[_vf(mp3.path, 'x.mp3')],
        target: AudioTargetFormat.mp3,
      );
      expect(r.skipped, 1);
      expect(r.ok, 0);
      expect(r.failed, 0);
    });
  });
}

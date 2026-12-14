// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/cover_pack_store.dart';
import 'package:musicorganizer/core/cover/thumb_pack.dart';
import 'package:musicorganizer/core/model/vfile.dart';

/// 「确认无封面」记录的测试（2026-12-14）。
///
/// ## 为什么需要这个功能
///
/// 实测（122 首全无封面的曲库）：每次启动都要重读全部 122 首的 512KB 头，
/// **稳定 370~430ms**（23 次启动样本），而每次结论都是「没有封面」。
///
/// 旧实现只记「有封面的」，不记「确认没封面的」，所以这个事实无法跨启动保存，
/// 每次白付 380ms。这个测试守住修复。
///
/// ## 期望值来源
///
/// 全部是「先写后读、比对同一份数据」或手算的边界条件，
/// **没有一条是照实现再算一遍**。
void main() {
  VFile song(String docId, {int size = 100, int mtime = 1000}) => VFile(
        docId: docId,
        name: docId.split('/').last,
        size: size,
        lastModified: mtime,
      );

  group('打包格式：无封面清单往返', () {
    test('空清单往返仍为空', () {
      final Uint8List packed = ThumbPackCodec.encode(
          keys: <String, String>{}, blobs: <String, Uint8List>{});
      final ThumbPack? p = ThumbPackCodec.decode(packed);
      expect(p, isNotNull);
      expect(p!.noCoverCount, 0);
    });

    test('单条无封面记录往返：docId 与键都要一致', () {
      final VFile f = song('a/x.mp3');
      final String key = ThumbPackCodec.keyOf(f);
      final Uint8List packed = ThumbPackCodec.encode(
        keys: <String, String>{},
        blobs: <String, Uint8List>{},
        noCover: <String, String>{f.docId: key},
      );
      final ThumbPack p = ThumbPackCodec.decode(packed)!;
      expect(p.noCoverCount, 1);
      expect(p.noCover[f.docId], key);
      expect(p.count, 0, reason: '无封面记录不能混进有封面条目');
    });

    test('有封面与无封面可以共存，互不干扰', () {
      final VFile withCover = song('a/has.mp3');
      final VFile noCover = song('a/none.mp3');
      final Uint8List art = Uint8List.fromList(List<int>.filled(500, 0x11));
      final Uint8List packed = ThumbPackCodec.encode(
        keys: <String, String>{withCover.docId: ThumbPackCodec.keyOf(withCover)},
        blobs: <String, Uint8List>{withCover.docId: art},
        noCover: <String, String>{
          noCover.docId: ThumbPackCodec.keyOf(noCover)
        },
      );
      final ThumbPack p = ThumbPackCodec.decode(packed)!;
      expect(p.count, 1);
      expect(p.noCoverCount, 1);
      expect(p.entries[withCover.docId]!.length, 500);
      expect(p.noCover.containsKey(noCover.docId), isTrue);
      // 关键：有封面的那条**不能**出现在无封面清单里
      expect(p.noCover.containsKey(withCover.docId), isFalse);
    });

    test('中文 docId 的无封面记录能往返', () {
      final VFile f = song('primary:音乐/歌.mp3');
      final String key = ThumbPackCodec.keyOf(f);
      final Uint8List packed = ThumbPackCodec.encode(
        keys: <String, String>{},
        blobs: <String, Uint8List>{},
        noCover: <String, String>{f.docId: key},
      );
      final ThumbPack p = ThumbPackCodec.decode(packed)!;
      expect(p.noCover[f.docId], key);
    });

    test('空键的无封面记录被跳过（没键判断不了过期，存了也没用）', () {
      final Uint8List packed = ThumbPackCodec.encode(
        keys: <String, String>{},
        blobs: <String, Uint8List>{},
        noCover: <String, String>{'a/x.mp3': ''},
      );
      expect(ThumbPackCodec.decode(packed)!.noCoverCount, 0);
    });
  });

  group('过期判定：文件变了必须重读', () {
    test('大小变了 → isKnownNoCover 为 false（要给新封面机会）', () {
      final VFile orig = song('a/x.mp3', size: 100);
      final Uint8List packed = ThumbPackCodec.encode(
        keys: <String, String>{},
        blobs: <String, Uint8List>{},
        noCover: <String, String>{orig.docId: ThumbPackCodec.keyOf(orig)},
      );
      final ThumbPack p = ThumbPackCodec.decode(packed)!;
      expect(p.isKnownNoCover(orig), isTrue);
      expect(p.isKnownNoCover(song('a/x.mp3', size: 999)), isFalse,
          reason: '文件大小变了，可能加了封面，必须重读');
    });

    test('修改时间变了 → isKnownNoCover 为 false', () {
      final VFile orig = song('a/x.mp3', mtime: 1000);
      final Uint8List packed = ThumbPackCodec.encode(
        keys: <String, String>{},
        blobs: <String, Uint8List>{},
        noCover: <String, String>{orig.docId: ThumbPackCodec.keyOf(orig)},
      );
      final ThumbPack p = ThumbPackCodec.decode(packed)!;
      expect(p.isKnownNoCover(song('a/x.mp3', mtime: 2000)), isFalse);
    });

    test('没记录过的文件 → isKnownNoCover 为 false', () {
      final Uint8List packed = ThumbPackCodec.encode(
          keys: <String, String>{}, blobs: <String, Uint8List>{});
      final ThumbPack p = ThumbPackCodec.decode(packed)!;
      expect(p.isKnownNoCover(song('a/never.mp3')), isFalse);
    });
  });

  group('版本升级：旧格式被识别为不认识', () {
    test('版本号必须是 2（v2 加了无封面清单）', () {
      expect(ThumbPackCodec.version, 2,
          reason: 'v1 没有无封面清单字段，按 v2 解析会错位');
    });

    test('v1 格式的文件返回 null（调用方会删掉重建）', () {
      // 手工构造一个 v1 头：magic + version=1 + count=0
      final List<int> v1 = <int>[
        ...ThumbPackCodec.magic,
        0, 0, 0, 1, // version 1
        0, 0, 0, 0, // count 0
      ];
      expect(ThumbPackCodec.decode(Uint8List.fromList(v1)), isNull,
          reason: 'v1 文件必须被当「格式不认识」，否则会按 v2 硬解出错位数据');
    });

    test('截断的无封面清单返回 null，不崩溃', () {
      final VFile f = song('a/x.mp3');
      final Uint8List full = ThumbPackCodec.encode(
        keys: <String, String>{},
        blobs: <String, Uint8List>{},
        noCover: <String, String>{f.docId: ThumbPackCodec.keyOf(f)},
      );
      for (final int cut in <int>[21, 25, full.length - 1]) {
        if (cut <= 0 || cut >= full.length) continue;
        expect(ThumbPackCodec.decode(Uint8List.sublistView(full, 0, cut)), isNull,
            reason: '截断到 $cut 字节时应判损坏');
      }
    });
  });

  group('CoverPackStore：记录与查询', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mo_cp_test_');
      CoverPackStore.dirOverride = () async => tmp;
      CoverPackStore.instance.resetForTest();
    });

    tearDown(() async {
      CoverPackStore.dirOverride = null;
      CoverPackStore.instance.resetForTest();
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });

    test('记录后 isKnownNoCover 为 true', () {
      final CoverPackStore s = CoverPackStore.instance;
      final VFile f = song('a/x.mp3');
      expect(s.isKnownNoCover(f), isFalse);
      s.putNoCover(f);
      expect(s.isKnownNoCover(f), isTrue);
    });

    test('落盘后新实例能读回（模拟关掉重开）', () async {
      final CoverPackStore s = CoverPackStore.instance;
      final VFile f = song('a/x.mp3');
      s.putNoCover(f);
      await s.flush();

      // 模拟进程重启：清内存但保留磁盘
      CoverPackStore.instance.resetForTest();
      final CoverPackStore s2 = CoverPackStore.instance;
      await s2.ensureLoaded();
      expect(s2.isKnownNoCover(f), isTrue,
          reason: '这是整个修复的核心 —— 重启后仍然知道「它没封面」，'
              '否则下次启动又要白读一遍');
    });

    test('put 封面时撤掉无封面记录（两条记录不能打架）', () {
      final CoverPackStore s = CoverPackStore.instance;
      final VFile f = song('a/x.mp3');
      s.putNoCover(f);
      expect(s.isKnownNoCover(f), isTrue);

      s.put(f, Uint8List.fromList(List<int>.filled(500, 0x22)));
      expect(s.isKnownNoCover(f), isFalse,
          reason: '有封面了就不该再标「无封面」');
      expect(s.peekOf(f), isNotNull);
    });

    test('putNoCover 对有封面的文件无效（不能覆盖已有封面）', () {
      final CoverPackStore s = CoverPackStore.instance;
      final VFile f = song('a/x.mp3');
      s.put(f, Uint8List.fromList(List<int>.filled(500, 0x33)));
      s.putNoCover(f);
      expect(s.isKnownNoCover(f), isFalse);
      expect(s.peekOf(f), isNotNull, reason: '已有封面不能被「无封面」记录顶掉');
    });

    test('同一个键重复 putNoCover 不重复标脏', () {
      final CoverPackStore s = CoverPackStore.instance;
      final VFile f = song('a/x.mp3');
      s.putNoCover(f);
      final int before = s.noCoverCount;
      s.putNoCover(f);
      expect(s.noCoverCount, before, reason: '同一个键不该重复记');
    });

    test('clear 之后无封面记录也被清空', () async {
      final CoverPackStore s = CoverPackStore.instance;
      s.putNoCover(song('a/x.mp3'));
      await s.clear();
      expect(s.noCoverCount, 0);
    });

    test('resetForTest 清空无封面记录（防测试间泄漏）', () {
      final CoverPackStore s = CoverPackStore.instance;
      s.putNoCover(song('a/x.mp3'));
      s.resetForTest();
      expect(s.noCoverCount, 0);
    });
  });
}

// ignore_for_file: avoid_print

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/audio/fingerprint_cache_codec.dart';

/// 指纹缓存编解码的单元测试（2026-12-14）。
///
/// ## 期望值来源（不照代码再算一遍）
///
/// 所有字节级断言用的都是**手算的常量**，不是「调一次 encode 再比」——
/// 后者是循环论证，encode 写错了它也照样通过。
///
/// 例：键 `"ab"` + 时间 `1` + 2 帧 `[2, 3]` 的记录，手算字节是
/// `02 00 | 61 62 | 01 00 00 00 00 00 00 00 | 02 00 00 00 | 02 00 00 00 | 03 00 00 00`
void main() {
  group('缓存键', () {
    test('同样的输入得到同样的键（可重复）', () {
      final String a = FingerprintCacheKey.of('C:/m/a.mp3', 100, 200,
          decodeSeconds: 60);
      final String b = FingerprintCacheKey.of('C:/m/a.mp3', 100, 200,
          decodeSeconds: 60);
      expect(a, b);
    });

    test('大小或修改时间任一不同，键就不同', () {
      final String base =
          FingerprintCacheKey.of('C:/m/a.mp3', 100, 200, decodeSeconds: 60);
      expect(
          FingerprintCacheKey.of('C:/m/a.mp3', 101, 200, decodeSeconds: 60),
          isNot(base));
      expect(
          FingerprintCacheKey.of('C:/m/a.mp3', 100, 201, decodeSeconds: 60),
          isNot(base));
    });

    test('解码时长必须进键：改了时长不能复用旧缓存', () {
      // 这条防的是「改了 decodeSeconds 常量，旧缓存被当成有效数据继续用」，
      // 后果是准确度静默改变、且没有任何测试会红。
      final String s60 =
          FingerprintCacheKey.of('C:/m/a.mp3', 100, 200, decodeSeconds: 60);
      final String s120 =
          FingerprintCacheKey.of('C:/m/a.mp3', 100, 200, decodeSeconds: 120);
      expect(s60, isNot(s120),
          reason: '不同解码时长算出不同帧数（60s=463帧 / 120s=842帧），'
              '键相同会导致拿 60 秒的指纹去比 120 秒的判定');
    });

    test('分隔符不会被文件名拼出碰撞', () {
      // 用普通字符（如 | 或 :）作分隔符时，"a|b" + 1 + 2 与 "a" + "b|1" + 2
      // 会拼出同一个键 —— 两个不同文件共用一份缓存，指纹串味。
      //
      // 这里验证：把内容从「路径」挪到「后面的数字」时键会变，
      // 说明分隔符把字段边界固定住了。
      final String k1 =
          FingerprintCacheKey.of('a|b', 1, 2, decodeSeconds: 60);
      final String k2 =
          FingerprintCacheKey.of('a', 1, 2, decodeSeconds: 60);
      expect(k1, isNot(k2));

      // 真正的碰撞构造：docId 里含分隔符，且字段被挪位
      final String collideA =
          FingerprintCacheKey.of('x\u00011', 2, 3, decodeSeconds: 60);
      final String collideB =
          FingerprintCacheKey.of('x', 1, 2, decodeSeconds: 60);
      expect(collideA, isNot(collideB),
          reason: 'docId 含分隔符时不能与字段挪位后的键相同');
    });
  });

  group('编解码往返', () {
    test('空列表往返仍为空', () {
      final Uint8List bytes = FingerprintCacheCodec.encode(
          <FingerprintCacheEntry>[]);
      expect(bytes.length, FingerprintCacheCodec.headerSize);
      expect(FingerprintCacheCodec.decode(bytes), isEmpty);
    });

    test('单条记录往返：键、时间、指纹都要一模一样', () {
      final List<FingerprintCacheEntry> src = <FingerprintCacheEntry>[
        FingerprintCacheEntry(
            key: 'k1', fingerprint: <int>[1, 2, 3], createdAt: 1000),
      ];
      final List<FingerprintCacheEntry> got =
          FingerprintCacheCodec.decode(FingerprintCacheCodec.encode(src));
      expect(got.length, 1);
      expect(got[0].key, 'k1');
      expect(got[0].createdAt, 1000);
      expect(got[0].fingerprint, <int>[1, 2, 3]);
    });

    test('多条记录按写入时间升序读回（旧的在前，便于淘汰）', () {
      final List<FingerprintCacheEntry> src = <FingerprintCacheEntry>[
        FingerprintCacheEntry(key: 'new', fingerprint: <int>[9], createdAt: 300),
        FingerprintCacheEntry(key: 'old', fingerprint: <int>[7], createdAt: 100),
        FingerprintCacheEntry(key: 'mid', fingerprint: <int>[8], createdAt: 200),
      ];
      final List<FingerprintCacheEntry> got =
          FingerprintCacheCodec.decode(FingerprintCacheCodec.encode(src));
      expect(got.map((FingerprintCacheEntry e) => e.key).toList(),
          <String>['old', 'mid', 'new']);
    });

    test('32bit 负数与高位值能原样还原（指纹是 uint32 存进 int）', () {
      // Chromaprint 的子指纹是 32bit 无符号，但 Dart 的 List<int> 是有符号的。
      // 0xFFFFFFFF 与 0x80000000 是两个最容易写错的边界值。
      final List<FingerprintCacheEntry> src = <FingerprintCacheEntry>[
        FingerprintCacheEntry(
            key: 'edge',
            fingerprint: <int>[0x7FFFFFFF, -0x80000000, -1, 0],
            createdAt: 1),
      ];
      final List<FingerprintCacheEntry> got =
          FingerprintCacheCodec.decode(FingerprintCacheCodec.encode(src));
      expect(got[0].fingerprint, <int>[0x7FFFFFFF, -0x80000000, -1, 0]);
    });

    test('中文键能原样还原（UTF-8 / codeUnit 边界）', () {
      // 键里含 docId，安卓 SAF 的 docId 可能带中文目录名
      final List<FingerprintCacheEntry> src = <FingerprintCacheEntry>[
        FingerprintCacheEntry(
            key: 'primary:音乐/歌.mp3\u0001100\u0001200\u000160',
            fingerprint: <int>[5],
            createdAt: 9),
      ];
      final List<FingerprintCacheEntry> got =
          FingerprintCacheCodec.decode(FingerprintCacheCodec.encode(src));
      expect(got[0].key, 'primary:音乐/歌.mp3\u0001100\u0001200\u000160');
    });
  });

  group('字节布局（手算常量，不用 encode 反推）', () {
    test('头部：魔数 + 版本 1 + 条数 0', () {
      final Uint8List bytes =
          FingerprintCacheCodec.encode(<FingerprintCacheEntry>[]);
      // 手算期望：4D 4F 46 50 | 01 00 | 00 00 00 00
      expect(bytes.length, 10);
      expect(bytes.sublist(0, 4), <int>[0x4D, 0x4F, 0x46, 0x50]);
      expect(bytes[4], 0x01, reason: '版本号小端低字节');
      expect(bytes[5], 0x00, reason: '版本号小端高字节');
      expect(bytes.sublist(6, 10), <int>[0, 0, 0, 0], reason: '条数 0');
    });

    test('单条记录逐字节符合约定布局', () {
      final Uint8List bytes = FingerprintCacheCodec.encode(<FingerprintCacheEntry>[
        FingerprintCacheEntry(
            key: 'ab', fingerprint: <int>[2, 3], createdAt: 1),
      ]);
      // 手算：头 10 + (2 键长 + 2 键 + 8 时间 + 4 帧数 + 8 指纹) = 34
      expect(bytes.length, 34);

      // 记录区从偏移 10 开始
      expect(bytes.sublist(10, 12), <int>[0x02, 0x00], reason: '键长 2，小端');
      expect(bytes.sublist(12, 14), <int>[0x61, 0x62], reason: '"ab" 的 ASCII');
      expect(bytes.sublist(14, 22),
          <int>[1, 0, 0, 0, 0, 0, 0, 0], reason: '时间 1，int64 小端');
      expect(bytes.sublist(22, 26), <int>[2, 0, 0, 0], reason: '帧数 2，uint32 小端');
      expect(bytes.sublist(26, 30), <int>[2, 0, 0, 0], reason: '帧值 2，int32 小端');
      expect(bytes.sublist(30, 34), <int>[3, 0, 0, 0], reason: '帧值 3，int32 小端');
    });
  });

  group('损坏数据不抛异常（缓存坏了只该慢，不该崩）', () {
    test('空字节返回空列表', () {
      expect(FingerprintCacheCodec.decode(Uint8List(0)), isEmpty);
    });

    test('不足头部长度返回空列表', () {
      expect(FingerprintCacheCodec.decode(Uint8List.fromList(<int>[1, 2, 3])),
          isEmpty);
    });

    test('魔数不对返回空列表（不是我们的文件）', () {
      final Uint8List bad = Uint8List.fromList(<int>[
        0x00, 0x00, 0x00, 0x00, // 魔数错
        0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
      ]);
      expect(FingerprintCacheCodec.decode(bad), isEmpty);
    });

    test('版本号不认识返回空列表（绝不按当前格式硬解）', () {
      // ## 第一版这条测试是假绿（2026-12-14 变异注入抓到）
      //
      // 第一版构造的是「版本 99 + 条数 0」。条数是 0 时解码循环一次都不进，
      // 无论版本校验在不在，返回值都是空列表 —— **删掉版本校验它照样通过**。
      //
      // 现在必须让「条数 > 0 且带一条完整可解记录」：这样版本校验失效时，
      // 解码器会真的解出一条记录来，返回值非空，测试才会红。
      final Uint8List real = FingerprintCacheCodec.encode(<FingerprintCacheEntry>[
        FingerprintCacheEntry(key: 'a', fingerprint: <int>[7], createdAt: 1),
      ]);
      final Uint8List bad = Uint8List.fromList(real);
      // 只改版本号（偏移 4），其余保持「可被成功解析」的状态
      bad[4] = 99;
      bad[5] = 0;

      expect(FingerprintCacheCodec.decode(bad), isEmpty,
          reason: '版本号不认识时必须整体丢弃。若这里解出了记录，'
              '说明版本校验被删了或失效了 —— 格式升级后旧文件会被当成新格式硬解');
    });

    test('记录被截断时只丢尾部，不抛异常', () {
      final Uint8List full = FingerprintCacheCodec.encode(<FingerprintCacheEntry>[
        FingerprintCacheEntry(key: 'a', fingerprint: <int>[1], createdAt: 1),
        FingerprintCacheEntry(key: 'b', fingerprint: <int>[2], createdAt: 2),
      ]);
      // 砍掉最后 5 字节，第二条记录必不完整
      final Uint8List cut = Uint8List.sublistView(full, 0, full.length - 5);
      final List<FingerprintCacheEntry> got = FingerprintCacheCodec.decode(cut);
      expect(got.length, 1, reason: '第一条完整应保留，第二条残缺应丢弃');
      expect(got[0].key, 'a');
    });

    test('帧数被写成一个巨大值时不崩溃（越界检查）', () {
      // 构造：头部 1 条 + 键长 0 + 时间 + 帧数 0xFFFFFFFF，后面没数据
      final Uint8List evil = Uint8List.fromList(<int>[
        0x4D, 0x4F, 0x46, 0x50,
        0x01, 0x00,
        0x01, 0x00, 0x00, 0x00, // 条数 1
        0x00, 0x00, // 键长 0
        0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // 时间 1
        0xFF, 0xFF, 0xFF, 0xFF, // 帧数 4294967295
      ]);
      final List<FingerprintCacheEntry> got = FingerprintCacheCodec.decode(evil);
      expect(got, isEmpty, reason: '声明 42 亿帧但没数据，应安全丢弃而不是 OOM');
    });
  });

  group('字节占用估算', () {
    test('每帧 4 字节', () {
      const FingerprintCacheEntry e =
          FingerprintCacheEntry(key: 'k', fingerprint: <int>[1, 2, 3], createdAt: 0);
      expect(e.bytes, 12);
    });
  });
}

/// 指纹缓存的**纯逻辑**部分：键的计算与文件格式的编解码。
///
/// ## 为什么单独拆出来
///
/// 缓存本身要碰文件系统（`getApplicationSupportDirectory` 在 `flutter test`
/// 里会抛 `MissingPluginException`），但**键怎么算、字节怎么排**这两件事
/// 完全可以纯函数化 —— 它们才是「缓存会不会串味」的关键，
/// 必须能在普通单测里反复验证，不用起整个 App。
///
/// 存储层见 `app/fingerprint_cache.dart`。
///
/// ## 缓存键为什么是「大小 + 修改时间」而不是内容哈希
///
/// 内容哈希要**读整个文件**才能算（一首 FLAC 24MB，比解码还贵），
/// 那就本末倒置了：缓存是为了省时间，算键本身不能花时间。
///
/// 大小 + 修改时间是文件系统本来就有的元数据（`VFile.size` /
/// `VFile.lastModified`），**零 IO 就能拿到**。
///
/// 代价是「同大小 + 同修改时间但内容不同」会误命中。这种情况要同时满足：
/// 文件被替换、大小一字节不差、修改时间还被改回原值 —— 实际不会发生。
/// 而且**任何一次标签写入都会更新修改时间**（项目里 `clearMeta()` 的约定
/// 就是「写盘后必须清缓存」），所以误命中的窗口更小。
library;

import 'dart:convert';
import 'dart:typed_data';

/// 键的**字节编码**：UTF-8。
///
/// ## 为什么必须是 UTF-8 而不是 `codeUnits`
///
/// 第一版用 `key.codeUnits` 写、`String.fromCharCodes` 读，看起来对称，
/// **实际是错的**：`codeUnits` 给的是 UTF-16 码元，一个中文字符占 1 个码元
/// 但写进 `Uint8List` 时会被截成低 8 位。
///
/// 实测后果（单测抓到）：键 `primary:音乐/歌.mp3` 写进去读出来变成
/// `primary:óP/L.mp3` —— **两个中文各剩半个字节，还少了一个字符**。
///
/// 安卓的 SAF docId 里带中文目录名是常态，所以这条不是理论风险。
/// 现在写用 `utf8.encode`、读用 `utf8.decode`，长度也用字节长度。
List<int> encodeKey(String key) => utf8.encode(key);

/// 解码键（见 [encodeKey] 的说明）。
String decodeKey(List<int> bytes) => utf8.decode(bytes, allowMalformed: true);

/// 一条指纹缓存记录。
class FingerprintCacheEntry {
  const FingerprintCacheEntry({
    required this.key,
    required this.fingerprint,
    required this.createdAt,
  });

  /// 缓存键（见 [FingerprintCacheKey.of]）。
  final String key;

  /// Chromaprint 原始子指纹（32bit × N 帧）。
  final List<int> fingerprint;

  /// 写入时间（毫秒时间戳），用于 LRU 淘汰。
  final int createdAt;

  /// 估算字节占用（内存核算用）。
  int get bytes => fingerprint.length * 4;
}

/// 缓存键的构造规则。
abstract final class FingerprintCacheKey {
  /// 由「文档标识 + 大小 + 修改时间」拼出缓存键。
  ///
  /// [docId] 参与计算是必要的：同目录下两个不同文件可能恰好大小与修改时间
  /// 都相同（批量转码出来的文件很常见），只用 size+mtime 会互相串味。
  ///
  /// [decodeSeconds] 也必须进键：解码时长变了，算出的指纹帧数就变了
  /// （实测 120s 是 842 帧、60s 是 463 帧）。不把它进键的话，
  /// 改了常量之后**旧缓存会被当成有效数据继续用**，准确度静默改变。
  static String of(String docId, int size, int lastModified,
      {required int decodeSeconds}) {
    // 用 \u0001 作分隔符：文件路径里不可能出现这个字符，
    // 避免「a|b」与「a」+「|b」拼出同一个键（分隔符碰撞）。
    return '$docId\u0001$size\u0001$lastModified\u0001$decodeSeconds';
  }
}

/// 缓存文件的二进制格式（纯逻辑，可单测）。
///
/// ## 为什么要二进制而不是 JSON
///
/// 一首歌的指纹约 463 帧 × 4 字节 ≈ 1.9KB（60 秒解码）。
/// 500 首就是约 950KB。用 JSON 存要写十进制数字符串，
/// 体积膨胀 3~4 倍，解析还要走一遍 JSON 语法分析。
///
/// 二进制格式：**定长头 + 逐条记录**，读的时候顺序扫一遍即可。
///
/// ## 布局
///
/// ```
/// 偏移 0   : 4 字节  魔数 "MOFP"
/// 偏移 4   : 2 字节  格式版本（小端 uint16）
/// 偏移 6   : 4 字节  记录条数（小端 uint32）
/// 偏移 10  : 记录区
/// ```
///
/// 每条记录：
/// ```
/// 2 字节  键长度 L（小端 uint16）
/// L 字节  键（UTF-8）
/// 8 字节  写入时间（小端 int64，毫秒）
/// 4 字节  指纹帧数 N（小端 uint32）
/// 4N 字节 指纹（每帧小端 int32）
/// ```
///
/// ## 为什么头部要带版本号
///
/// 格式将来若改（比如加字段），旧文件必须能被**识别为旧格式并整体丢弃**，
/// 而不是按新格式硬解出一堆垃圾。魔数负责「这是不是我们的文件」，
/// 版本号负责「这是第几代格式」。
abstract final class FingerprintCacheCodec {
  /// 魔数：`MOFP`（MusicOrganizer FingerPrint）。
  static const List<int> magic = <int>[0x4D, 0x4F, 0x46, 0x50];

  /// 当前格式版本。
  static const int version = 1;

  /// 头部字节数。
  static const int headerSize = 10;

  /// 单条记录的最小字节数（空键 + 无指纹）。
  static const int minRecordSize = 2 + 8 + 4;

  /// 编码为字节。
  ///
  /// 顺序按 [createdAt] 升序写，读回来时天然是「旧的在前」，
  /// 淘汰时从头部丢即可。
  static Uint8List encode(List<FingerprintCacheEntry> entries) {
    final List<FingerprintCacheEntry> sorted = List<FingerprintCacheEntry>.of(entries)
      ..sort((FingerprintCacheEntry a, FingerprintCacheEntry b) =>
          a.createdAt.compareTo(b.createdAt));

    // 先算总长度，一次分配，避免边写边扩容
    int total = headerSize;
    final List<Uint8List> keyBytes = <Uint8List>[];
    for (final FingerprintCacheEntry e in sorted) {
      final Uint8List kb = Uint8List.fromList(encodeKey(e.key));
      keyBytes.add(kb);
      total += 2 + kb.length + 8 + 4 + e.fingerprint.length * 4;
    }

    final Uint8List out = Uint8List(total);
    final ByteData bd = ByteData.view(out.buffer);
    int pos = 0;

    out.setRange(0, 4, magic);
    pos = 4;
    bd.setUint16(pos, version, Endian.little);
    pos += 2;
    bd.setUint32(pos, sorted.length, Endian.little);
    pos += 4;

    for (int i = 0; i < sorted.length; i++) {
      final FingerprintCacheEntry e = sorted[i];
      final Uint8List kb = keyBytes[i];
      bd.setUint16(pos, kb.length, Endian.little);
      pos += 2;
      out.setRange(pos, pos + kb.length, kb);
      pos += kb.length;
      bd.setInt64(pos, e.createdAt, Endian.little);
      pos += 8;
      bd.setUint32(pos, e.fingerprint.length, Endian.little);
      pos += 4;
      for (final int v in e.fingerprint) {
        bd.setInt32(pos, v, Endian.little);
        pos += 4;
      }
    }
    return out;
  }

  /// 从字节解码。
  ///
  /// **任何异常都返回空列表，不抛** —— 缓存损坏的后果应该是「这次慢一点」，
  /// 而不是「查重直接崩」。
  ///
  /// 但**不静默**：调用方可以比较「期望条数」与实际解码条数来发现损坏。
  static List<FingerprintCacheEntry> decode(Uint8List bytes) {
    final List<FingerprintCacheEntry> out = <FingerprintCacheEntry>[];
    if (bytes.length < headerSize) return out;

    final ByteData bd = ByteData.view(bytes.buffer, bytes.offsetInBytes,
        bytes.lengthInBytes);

    // 魔数校验：不是我们的文件就当空的
    for (int i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return out;
    }
    final int ver = bd.getUint16(4, Endian.little);
    // 版本不认识就整体丢弃，绝不按当前格式硬解
    if (ver != version) return out;

    final int count = bd.getUint32(6, Endian.little);
    int pos = headerSize;

    for (int i = 0; i < count; i++) {
      // 每读一个字段都先查边界，越界就停止（截断的文件只丢尾部）
      if (pos + 2 > bytes.length) break;
      final int keyLen = bd.getUint16(pos, Endian.little);
      pos += 2;
      if (pos + keyLen + 8 + 4 > bytes.length) break;
      final String key = decodeKey(bytes.sublist(pos, pos + keyLen));
      pos += keyLen;
      final int createdAt = bd.getInt64(pos, Endian.little);
      pos += 8;
      final int frames = bd.getUint32(pos, Endian.little);
      pos += 4;
      if (pos + frames * 4 > bytes.length) break;

      final List<int> fp = List<int>.filled(frames, 0);
      for (int k = 0; k < frames; k++) {
        fp[k] = bd.getInt32(pos, Endian.little);
        pos += 4;
      }
      out.add(FingerprintCacheEntry(
          key: key, fingerprint: fp, createdAt: createdAt));
    }
    return out;
  }
}

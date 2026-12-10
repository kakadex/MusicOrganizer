import 'package:flutter_test/flutter_test.dart' hide Tags;
import 'package:musicorganizer/core/model/tags.dart';
import 'package:musicorganizer/core/model/vfile.dart';
import 'package:musicorganizer/core/scan/library_cache.dart';

VFile audio(String id, {int size = 100, int mtime = 5}) => VFile(
      docId: id,
      parentId: 'root',
      name: '$id.mp3',
      mime: 'audio/mpeg',
      size: size,
      lastModified: mtime,
    );

void main() {
  test('往返：标签 / 封面 / 时长全部保住', () {
    final VFile f = audio('a');
    f.cacheMeta(
      Tags()
        ..put('title', '晴天')
        ..put('artist', '周杰伦')
        ..put(Tags.lyrics, '[00:01.00]歌词'),
      cover: true,
      lyrics: true,
      durationMs: 269000,
      bitrateKbps: 320,
    );
    final Map<String, List<VFile>> back =
        LibraryCache.decode(LibraryCache.encode(<String, List<VFile>>{
      'root': <VFile>[f],
    }));

    expect(back.length, 1);
    final VFile g = back['root']!.first;
    expect(g.docId, 'a');
    expect(g.name, 'a.mp3');
    expect(g.size, 100);
    expect(g.lastModified, 5);
    expect(g.metaCached(), isTrue);
    expect(g.cachedTags!.get('title'), '晴天');
    expect(g.cachedTags!.get('artist'), '周杰伦');
    expect(g.cachedTags!.get(Tags.lyrics), '[00:01.00]歌词');
    expect(g.cachedHasCover, isTrue);
    expect(g.cachedHasLyrics, isTrue);
    expect(g.cachedDurationMs, 269000);
    expect(g.cachedBitrateKbps, 320);
    // 恢复出来的条目要能被增量扫描判定为「没变过」
    expect(g.size == f.size && g.lastModified == f.lastModified, isTrue);
  });

  // ─────────────────────────────────────────────────────────────────────
  // 2026-12-10：音频技术参数（采样率 / 声道 / 位深 / 编码）的往返。
  //
  // 为什么必须补这一组：用户报「重启应用后读取的数据丢失了」。
  // 排查发现**整条链路原本零测试覆盖**——`LibraryCache` 里那四个字段
  // （`r` / `ch` / `bd` / `cd`）写进去了、也能读回来，但没有任何用例
  // 钉住它，所以谁把 `_encodeFile` 里那几行删了都不会变红。
  //
  // 这两条一起钉住：①四个字段都能原样往返；②值为 0 / 空时**不写进
  // JSON**（省体积，且读回来仍是 0，不能变成 null 崩掉）。
  // ─────────────────────────────────────────────────────────────────────
  test('往返：采样率 / 声道 / 位深 / 编码这四个音频参数不丢', () {
    final VFile f = audio('a');
    f.cacheMeta(
      Tags()..put('title', '无损曲目'),
      durationMs: 275072,
      bitrateKbps: 162,
      sampleRate: 44100,
      channels: 2,
      bitDepth: 24,
      codec: 'flac',
    );
    final Map<String, List<VFile>> back =
        LibraryCache.decode(LibraryCache.encode(<String, List<VFile>>{
      'root': <VFile>[f],
    }));
    final VFile g = back['root']!.first;
    expect(g.cachedDurationMs, 275072);
    expect(g.cachedBitrateKbps, 162);
    expect(g.cachedSampleRate, 44100, reason: '采样率不能丢');
    expect(g.cachedChannels, 2, reason: '声道数不能丢');
    expect(g.cachedBitDepth, 24, reason: '位深不能丢');
    expect(g.cachedCodec, 'flac', reason: '编码名不能丢');
  });

  test('音频参数为 0 / 空串时不写进 JSON，读回来仍是 0 / 空串', () {
    final VFile f = audio('a');
    // 只读标签、还没跑过 FFprobe 的典型状态
    f.cacheMeta(Tags()..put('title', '还没读参数'));
    expect(f.cachedSampleRate, 0);
    expect(f.cachedChannels, 0);
    expect(f.cachedBitDepth, 0);
    expect(f.cachedCodec, '');

    final Map<String, Object?> encoded = LibraryCache.encode(
      <String, List<VFile>>{
        'root': <VFile>[f],
      },
    );
    final Map<String, Object?> item = ((encoded['roots']
            as Map<String, Object?>)['root'] as List<Object?>).first
        as Map<String, Object?>;
    // 四个键都不该出现（省体积）
    expect(item.containsKey('r'), isFalse);
    expect(item.containsKey('ch'), isFalse);
    expect(item.containsKey('bd'), isFalse);
    expect(item.containsKey('cd'), isFalse);

    final VFile g =
        LibraryCache.decode(encoded)['root']!.first;
    expect(g.cachedSampleRate, 0);
    expect(g.cachedChannels, 0);
    expect(g.cachedBitDepth, 0);
    expect(g.cachedCodec, '');
  });

  test('目录与非音频不进缓存', () {    final VFile dir = VFile(docId: 'd', name: '专辑', dir: true);
    final VFile txt = VFile(docId: 't', name: 't.txt', size: 10, lastModified: 1);
    final Map<String, List<VFile>> back =
        LibraryCache.decode(LibraryCache.encode(<String, List<VFile>>{
      'root': <VFile>[dir, txt, audio('a')],
    }));
    expect(back['root']!.length, 1);
    expect(back['root']!.first.docId, 'a');
  });

  test('没读过标签的条目也进缓存（列表先撑起来，标签后台补）', () {
    final Map<String, List<VFile>> back =
        LibraryCache.decode(LibraryCache.encode(<String, List<VFile>>{
      'root': <VFile>[audio('a')],
    }));
    expect(back['root']!.first.metaCached(), isFalse);
  });

  test('歌词过长不落盘，其余字段照旧', () {
    final VFile f = audio('a');
    f.cacheMeta(
      Tags()
        ..put('title', '长歌词')
        ..put(Tags.lyrics, 'x' * (LibraryCache.maxLyricsChars + 100)),
    );
    final Map<String, List<VFile>> back =
        LibraryCache.decode(LibraryCache.encode(<String, List<VFile>>{
      'root': <VFile>[f],
    }));
    final VFile g = back['root']!.first;
    expect(g.cachedTags!.get('title'), '长歌词');
    expect(g.cachedTags!.get(Tags.lyrics), '');
  });

  test('版本不符 / 结构异常 → 当没有缓存', () {
    expect(LibraryCache.decode(null), isEmpty);
    expect(LibraryCache.decode(<String, Object?>{'v': 999}), isEmpty);
    expect(LibraryCache.decode(<String, Object?>{'v': 1}), isEmpty);
    expect(
      LibraryCache.decode(<String, Object?>{
        'v': 1,
        'roots': <Object?>[1, 2, 3],
      }),
      isEmpty,
    );
    // 单条坏数据：只跳过它自己，好的条目照旧保留
    expect(
      LibraryCache.decode(<String, Object?>{
        'v': 1,
        'roots': <String, Object?>{
          'root': <Object?>[
            <String, Object?>{'d': 'a', 'n': 'a.mp3', 's': 1, 't': 2},
            <String, Object?>{'n': '缺 docId'},
            <String, Object?>{'d': 'b', 'n': 'b.mp3', 's': 1, 't': 2},
          ],
        },
      })['root']!.map((VFile f) => f.docId).toList(),
      <String>['a', 'b'],
    );
  });

  test('同 docId 重复只留一条', () {
    final Map<String, List<VFile>> back =
        LibraryCache.decode(<String, Object?>{
      'v': 1,
      'roots': <String, Object?>{
        'root': <Object?>[
          <String, Object?>{'d': 'a', 'n': 'a.mp3', 's': 1, 't': 2},
          <String, Object?>{'d': 'a', 'n': 'a.mp3', 's': 1, 't': 2},
        ],
      },
    });
    expect(back['root']!.length, 1);
  });
}

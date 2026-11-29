/// 中-9 回归：Repo 的失效路径必须同时清 CoverCache 内存条目。
///
/// 背景：`repo.invalidate` / `invalidateAll` 原来只清磁盘侧
/// （缩略图、打包存储、搜索索引），没清 `CoverCache._bytes`。
/// 结果是封面页撤销后列表仍显示刚撤销的那张图，要重启进程才恢复。
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/app/cover_cache.dart';
import 'package:musicorganizer/app/repo.dart';
import 'package:musicorganizer/core/model/vfile.dart';

Uint8List blob(int n) => Uint8List.fromList(List<int>.filled(n, 0x42));

void main() {
  test('repo.invalidate 会清掉 CoverCache 里的该曲目（中-9）', () {
    final CoverCache c = CoverCache.instance;
    c.clear();

    final VFile a = VFile(docId: 'invA', name: 'a.mp3', size: 100, lastModified: 5);
    final VFile b = VFile(docId: 'invB', name: 'b.mp3', size: 200, lastModified: 6);
    c.debugPut(CoverCache.keyOf(a), blob(100));
    c.debugPut(CoverCache.keyOf(b), blob(200));
    expect(c.entryCount, 2, reason: '前置：两条都进了内存缓存');

    Repo.instance.invalidate(a);

    expect(c.debugGet(CoverCache.keyOf(a)), isNull,
        reason: '被失效的曲目必须从内存缓存里移除');
    expect(c.debugGet(CoverCache.keyOf(b)), isNotNull,
        reason: '其它曲目不受影响');

    c.clear();
  });

  test('repo.invalidateAll 会清掉一批曲目的 CoverCache（中-9）', () async {
    final CoverCache c = CoverCache.instance;
    c.clear();

    final List<VFile> files = <VFile>[
      VFile(docId: 'bulkA', name: 'a.mp3', size: 100, lastModified: 5),
      VFile(docId: 'bulkB', name: 'b.mp3', size: 100, lastModified: 5),
      VFile(docId: 'bulkC', name: 'c.mp3', size: 100, lastModified: 5),
    ];
    for (final VFile f in files) {
      c.debugPut(CoverCache.keyOf(f), blob(50));
    }
    final VFile keep =
        VFile(docId: 'keepD', name: 'd.mp3', size: 100, lastModified: 5);
    c.debugPut(CoverCache.keyOf(keep), blob(50));
    expect(c.entryCount, 4);

    await Repo.instance.invalidateAll(files);

    for (final VFile f in files) {
      expect(c.debugGet(CoverCache.keyOf(f)), isNull,
          reason: '批量失效的 ${f.docId} 必须从内存缓存移除');
    }
    expect(c.debugGet(CoverCache.keyOf(keep)), isNotNull,
        reason: '不在批次内的曲目不受影响');

    c.clear();
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/fs/desktop_file_store.dart';
import 'package:musicorganizer/core/fs/file_store.dart';
import 'package:musicorganizer/core/fs/tree_lookup.dart';
import 'package:musicorganizer/core/fs/tree_ref.dart';
import 'package:musicorganizer/core/model/vfile.dart';

void main() {
  group('TreeLookup', () {
    test('按 docId 前缀分派（最长匹配）', () {
      final TreeLookup lookup = TreeLookup();
      lookup.add(const TreeRef(treeUri: 't1', rootDocId: 'primary:Music'));
      lookup.add(const TreeRef(treeUri: 't2', rootDocId: 'primary:Music/子目录'));
      expect(lookup.treeFor('primary:Music/a.mp3')!.treeUri, 't1');
      expect(lookup.treeFor('primary:Music/子目录/b.mp3')!.treeUri, 't2');
      expect(lookup.treeFor('primary:Music'), isNotNull);
      expect(lookup.treeFor('other:x'), isNull);
      lookup.remove('t2');
      expect(lookup.treeFor('primary:Music/子目录/b.mp3')!.treeUri, 't1');
    });
  });

  group('DesktopFileStore', () {
    late Directory dir;
    late DesktopFileStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('mo_fs_');
      store = DesktopFileStore();
      // 白名单测试：先登记根目录，后续操作才允许
      store.addRoot(dir.path);
    });

    tearDown(() => dir.delete(recursive: true));

    test('stat / children / head / tail', () async {
      final File f = File('${dir.path}/a.mp3');
      await f.writeAsBytes(<int>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);

      final VFile? v = await store.stat(f.path);
      expect(v, isNotNull);
      expect(v!.name, 'a.mp3');
      expect(v.size, 10);
      expect(v.dir, isFalse);

      final VFile root = VFile(docId: dir.path, name: 'x', dir: true);
      final List<VFile> kids = await store.children(root);
      expect(kids.length, 1);
      expect(kids[0].name, 'a.mp3');

      expect(await store.headBytes(v, 4), <int>[1, 2, 3, 4]);
      expect(await store.tailBytes(v, 3), <int>[8, 9, 10]);
    });

    test('copy / write', () async {
      final File f = File('${dir.path}/a.mp3');
      await f.writeAsBytes(<int>[1, 2, 3]);
      final VFile v = (await store.stat(f.path))!;

      final File copy = File('${dir.path}/copy.mp3');
      await store.copyToLocal(v, copy);
      expect(await copy.readAsBytes(), <int>[1, 2, 3]);

      final File src = File('${dir.path}/src.mp3');
      await src.writeAsBytes(<int>[9, 9, 9]);
      await store.writeFromLocal(v, src);
      expect(await f.readAsBytes(), <int>[9, 9, 9]);
    });

    test('createFile / createDir / rename / delete', () async {
      final VFile root = VFile(docId: dir.path, name: 'x', dir: true);
      final VFile d = await store.createDir(root, 'sub');
      expect(d.dir, isTrue);

      final VFile f = await store.createFile(d, 'b.txt', 'text/plain');
      expect(f.name, 'b.txt');
      expect(await File(f.docId).exists(), isTrue);

      expect(await store.rename(f, 'c.txt'), isTrue);
      expect(await File('${d.docId}/c.txt').exists(), isTrue);

      final VFile renamed = (await store.stat('${d.docId}/c.txt'))!;
      expect(await store.delete(renamed), isTrue);
      expect(await File(renamed.docId).exists(), isFalse);
    });

    test('move 同卷（rename）', () async {
      final VFile root = VFile(docId: dir.path, name: 'x', dir: true);
      final VFile d = await store.createDir(root, 'sub');
      final File src = File('${dir.path}/a.mp3');
      await src.writeAsBytes(<int>[1, 2, 3]);
      final VFile v = (await store.stat(src.path))!;

      expect(await store.move(v, d), isNull);
      expect(await File('${d.docId}/a.mp3').exists(), isTrue);
      expect(await src.exists(), isFalse);
    });

    test('stat 不存在 → null', () async {
      expect(await store.stat('${dir.path}/nope.mp3'), isNull);
    });

    group('路径白名单', () {
      test('拒绝 .. 越界与根目录外的绝对路径', () async {
        final VFile outside = VFile(
            docId: '${dir.path}/../evil.mp3',
            name: 'evil.mp3',
            size: 1,
            lastModified: 1);
        await expectLater(
            store.stat(outside.docId), throwsA(isA<FileStoreException>()));
        await expectLater(
            store.headBytes(outside, 4), throwsA(isA<FileStoreException>()));
        await expectLater(
            store.delete(outside), throwsA(isA<FileStoreException>()));
      });

      test('前缀碰撞不被误判为子路径', () async {
        await expectLater(store.stat('${dir.path}2/a.mp3'),
            throwsA(isA<FileStoreException>()));
      });

      test('创建 / 改名拒绝带分隔符或 .. 的名字', () async {
        final VFile root = VFile(docId: dir.path, name: 'x', dir: true);
        await expectLater(store.createFile(root, '../evil.mp3', 'audio/mpeg'),
            throwsA(isA<FileStoreException>()));
        await expectLater(store.createDir(root, 'a/b'),
            throwsA(isA<FileStoreException>()));
      });
    });

    // ─────────────────────────────────────────────────────────────────
    // openWithPlayer：文件不存在时必须给中文提示，且**不得抛异常、不得乱码**
    //
    // 这条锁的是 2026-11-30 用户那次崩溃的最终修法：
    // 原来靠 `cmd /c start` 的 stderr 判断失败，而那段中文是 GBK，
    // 按 UTF-8 解就抛 FormatException（栈顶是流式解码，try 包不住）→ 崩溃页。
    // 现在改成**先自己查文件是否存在**，不存在就直接返回中文，不碰 cmd。
    //
    // 断言要点：
    //   ① 返回非 null（说明识别为失败）
    //   ② 文案是**可读中文**，不是 latin1 乱码（不含 Ã / µ 这类字符）
    //   ③ 不抛异常
    // ─────────────────────────────────────────────────────────────────
    test('openWithPlayer：文件不存在时返回可读中文、不乱码、不抛异常', () async {
      final String gone = '${dir.path}/已被删除的歌.mp3';
      // 确认真的不存在
      expect(File(gone).existsSync(), isFalse);

      // ③ 不抛异常：直接 await，抛了测试自然失败（不用 returnsNormally
      //    包 async——那个组合对异步错误无效，会假绿）
      final String? err = await store.openWithPlayer(
          VFile(docId: gone, name: '已被删除的歌.mp3', size: 1, lastModified: 1));

      // ① 识别为失败
      expect(err, isNotNull, reason: '文件不存在必须返回错误说明，不能当成功');
      // ② 可读中文、不是乱码
      expect(err, contains('不存在'),
          reason: '应给出「文件已不存在」这类可读说明，实际：$err');
      expect(err, contains('打不开'));
      // 乱码特征：latin1 解 GBK 会出现这些拉丁扩展字符
      for (final String mojibake in <String>['Ã', 'µ', 'Ï', 'Õ', '²', '½']) {
        expect(err, isNot(contains(mojibake)),
            reason: '提示里出现了 latin1 乱码「$mojibake」，实际：$err');
      }
    });
  });
}

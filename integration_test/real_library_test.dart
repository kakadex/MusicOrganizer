/// 真实曲库端到端测试：用 `--dart-define=MO_REAL_LIBRARY=<目录>` 指定曲库。
///
/// 走完整扫描链路（rescan → loadMeta），验证标签解析在真实曲库上全部正确。
/// 未指定目录则跳过，避免 CI 上没有该目录时假通过。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/fs/desktop_file_store.dart';
import 'package:musicorganizer/core/fs/tree_ref.dart';
import 'package:musicorganizer/core/model/tags.dart' as mo;
import 'package:musicorganizer/core/model/vfile.dart';
import 'package:musicorganizer/app/repo.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const String library = String.fromEnvironment('MO_REAL_LIBRARY');

  test('真实曲库：全量扫描 + 标签解析无乱码', () async {
    if (library.isEmpty || !Directory(library).existsSync()) {
      // ignore: avoid_print
      print('[real-library] 跳过：未指定 MO_REAL_LIBRARY 或目录不存在');
      return;
    }

    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 与 cold_start_test 同样的坑（2026-12-06 实测）：`Repo.init()` 会用
    // `Repo.desktopDirectoryPicker` 静态字段覆盖 store 实例上的 directoryPicker，
    // 所以选择器必须挂在静态字段上。
    Repo.desktopDirectoryPicker = () async => library;
    final DesktopFileStore store = DesktopFileStore();
    await Repo.instance.init(storeOverride: store);

    // addRoot() 内部会调 store.pickTree()，后者再调 directoryPicker。
    // 先用 store.addRoot(路径) 直接登记，避免重复选择。
    store.addRoot(library);
    final List<TreeRef> regs = await store.roots();
    // ignore: avoid_print
    print('[real-library] 登记根目录数: ${regs.length}');
    for (final TreeRef r in regs) {
      // ignore: avoid_print
      print('[real-library]   rootDocId=${r.rootDocId}  treeUri=${r.treeUri}');
    }
    expect(regs, isNotEmpty, reason: '根目录应登记成功');
    final TreeRef picked = regs.first;
    final bool added = await Repo.instance.addRoot(picked);
    if (!added) {
      // ignore: avoid_print
      print('[real-library] addRoot 返回 false，pickError=${Repo.instance.pickError}');
    }
    expect(added, isTrue, reason: 'addRoot 应成功');
    final ScanOutcome out = await Repo.instance.rescan();
    expect(out.ok, isTrue, reason: '扫描应成功');

    final List<VFile> audio = Repo.instance.files
        .where((VFile f) => !f.dir && f.audio())
        .toList();
    // ignore: avoid_print
    print('[real-library] 音频文件数: ${audio.length}');
    expect(audio.length, greaterThan(0));

    // rescan 只建文件列表；标签要靠 loadMeta 逐首解析。
    final Stopwatch sw = Stopwatch()..start();
    await Repo.instance.loadMeta();
    sw.stop();
    // ignore: avoid_print
    print('[real-library] loadMeta 耗时: ${sw.elapsedMilliseconds} ms');

    int withTags = 0;
    int withTitle = 0;
    int withArtist = 0;
    final List<String> broken = <String>[];
    final Set<String> seenTitles = <String>{};

    for (final VFile f in audio) {
      final mo.Tags? tags = f.cachedTags;
      if (tags == null || tags.values.isEmpty) continue;
      withTags++;
      final String title = tags.get('title');
      final String artist = tags.get('artist');
      final String album = tags.get('album');
      if (title.isNotEmpty) withTitle++;
      if (artist.isNotEmpty) withArtist++;
      seenTitles.add(title);

      // 乱码判据：出现替换字符 U+FFFD，或出现「非 CJK 的非 ASCII 孤立码点」
      bool looksBroken(String s) {
        if (s.isEmpty) return false;
        if (s.contains('\uFFFD')) return true;
        // 出现 C1 控制码 —— 正常文本不会有
        for (final int c in s.codeUnits) {
          if (c >= 0x80 && c <= 0x9F) return true;
        }
        return false;
      }

      if (looksBroken(title) || looksBroken(artist) || looksBroken(album)) {
        broken.add('${f.name} | title="$title" artist="$artist" album="$album"');
      }
    }

    // ignore: avoid_print
    print('[real-library] 有标签: $withTags / ${audio.length}');
    // ignore: avoid_print
    print('[real-library] 有标题: $withTitle，有歌手: $withArtist');
    // ignore: avoid_print
    print('[real-library] 不同标题数: ${seenTitles.length}');
    // ignore: avoid_print
    print('[real-library] 乱码条数: ${broken.length}');

    expect(withTags, greaterThan(0), reason: '应能读到标签');
    expect(broken, isEmpty, reason: '不应有乱码：${broken.take(10).join(" ; ")}');
  }, timeout: const Timeout(Duration(minutes: 10)));
}

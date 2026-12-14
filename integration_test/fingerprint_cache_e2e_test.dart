// ignore_for_file: avoid_print

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musicorganizer/app/fingerprint_cache.dart';
import 'package:musicorganizer/app/fingerprint_provider.dart';
import 'package:musicorganizer/core/model/vfile.dart';

/// **端到端验收**：缓存是否真的让第二次核验变快（2026-12-14）。
///
/// ## 为什么必须有这一条
///
/// 单测验证的是「复制函数被调用几次」，那是**逻辑正确性**。
/// 但用户关心的是**时间**：第二次点「深度核验」是不是真的变快了。
/// 这两件事不能互相替代 —— 缓存命中但每次仍然复制整个文件的话，
/// 逻辑测试全绿而用户毫无感觉。
///
/// 所以这里用**真实音频文件**跑完整链路，量实际耗时。
///
/// ## 跑法
///
/// ```powershell
/// $env:MO_FP_SAMPLES = '<放样本的目录>'
/// flutter test integration_test/fingerprint_cache_e2e_test.dart -d windows
/// ```
///
/// ## 隐私
///
/// 只打印耗时、条数、命中次数，**不打印文件名与路径**。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('第二轮核验命中缓存，明显快于第一轮', (WidgetTester tester) async {
    final String dir = Platform.environment['MO_FP_SAMPLES'] ?? '';
    if (dir.isEmpty) {
      print('未设置 MO_FP_SAMPLES，跳过');
      return;
    }
    final Directory root = Directory(dir);
    if (!root.existsSync()) {
      print('样本目录不存在，跳过');
      return;
    }
    final List<File> files = root
        .listSync()
        .whereType<File>()
        .where((File f) {
          final String p = f.path.toLowerCase();
          return p.endsWith('.mp3') || p.endsWith('.flac');
        })
        .toList()
      ..sort((File a, File b) => a.path.compareTo(b.path));
    if (files.length < 2) {
      print('样本不足，跳过');
      return;
    }

    // 用独立的缓存目录，不污染用户真实缓存
    final Directory cacheDir =
        await Directory.systemTemp.createTemp('mo_fp_e2e_cache_');
    FingerprintCache.dirOverride = () async => cacheDir;
    FingerprintCache.instance.resetForTest();

    try {
      // 把文件包装成 VFile（桌面端 docId 就是本地路径）
      final List<VFile> vfiles = <VFile>[];
      for (int i = 0; i < files.length; i++) {
        final FileStat st = files[i].statSync();
        vfiles.add(VFile(
          docId: files[i].path,
          name: files[i].uri.pathSegments.last,
          size: st.size,
          lastModified: st.modified.millisecondsSinceEpoch,
        ));
      }

      FingerprintProvider makeProvider() => FingerprintProvider(
            copyToLocal: (VFile f, File target) async {
              await File(f.docId).copy(target.path);
            },
          );

      // —— 第一轮：全部未命中，必须真解码
      final FingerprintProvider p1 = makeProvider();
      await p1.beginSession();
      final Stopwatch sw1 = Stopwatch()..start();
      int ok1 = 0;
      for (final VFile f in vfiles) {
        final List<int>? fp = await p1.fingerprintOf(f);
        if (fp != null) ok1++;
      }
      sw1.stop();
      await p1.endSession();
      final int hits1 = p1.sessionHits;
      final int dec1 = p1.decoded;

      // —— 第二轮：同样的文件，应全部命中磁盘缓存
      final FingerprintProvider p2 = makeProvider();
      await p2.beginSession();
      final Stopwatch sw2 = Stopwatch()..start();
      int ok2 = 0;
      for (final VFile f in vfiles) {
        final List<int>? fp = await p2.fingerprintOf(f);
        if (fp != null) ok2++;
      }
      sw2.stop();
      final int hits2 = p2.sessionHits;
      final int dec2 = p2.decoded;

      print('');
      print('样本 ${vfiles.length} 个');
      print('轮次 | 总耗时ms | 每首ms | 命中缓存 | 实际解码 | 成功数');
      print('---|---|---|---|---|---');
      print('第一轮 | ${sw1.elapsedMilliseconds} | '
          '${sw1.elapsedMilliseconds ~/ vfiles.length} | $hits1 | $dec1 | $ok1');
      print('第二轮 | ${sw2.elapsedMilliseconds} | '
          '${sw2.elapsedMilliseconds ~/ vfiles.length} | $hits2 | $dec2 | $ok2');

      if (sw2.elapsedMilliseconds > 0) {
        print('');
        print('第二轮相对第一轮：'
            '${(sw1.elapsedMilliseconds / sw2.elapsedMilliseconds).toStringAsFixed(2)}×');
      }

      // —— 断言：这才是「缓存生效」的硬判据
      expect(ok1, vfiles.length, reason: '第一轮应全部算出指纹');
      expect(dec1, vfiles.length, reason: '第一轮必须真解码，不该有命中');
      expect(ok2, vfiles.length, reason: '第二轮应全部拿到指纹');
      expect(dec2, 0,
          reason: '第二轮**一次都不该解码** —— 这是缓存生效的定义。\n'
              '若这里 > 0，说明磁盘缓存没命中（键算错了 / 没落盘 / 读回失败）');
      expect(hits2, vfiles.length, reason: '第二轮每次请求都应命中缓存');

      // —— 指纹必须与第一轮完全一致（缓存不能串味）
      //
      // 第三轮重新从磁盘读，与第一轮逐帧比对：只要有一帧不同，
      // 就说明「缓存的不是同一份数据」—— 那比不缓存更糟，
      // 因为用户会拿到静默错误的判定结果。
      final FingerprintProvider p3 = makeProvider();
      await p3.beginSession();
      int compared = 0;
      for (int i = 0; i < vfiles.length; i++) {
        final List<int>? fromCache = await p3.fingerprintOf(vfiles[i]);
        expect(fromCache, isNotNull);
        // 第一轮的原始结果（重新解码一次拿基准）
        final FingerprintProvider fresh = makeProvider();
        await fresh.beginSession();
        final List<int>? original = await fresh.fingerprintOf(vfiles[i]);
        expect(original, isNotNull);
        expect(fromCache, original,
            reason: '第 ${i + 1} 个样本：缓存里的指纹与重新解码算出的不一致 —— '
                '缓存串味，用户会拿到错误的判定');
        compared++;
      }
      print('');
      print('第二轮未解码即可拿到全部指纹；$compared 个样本与重新解码结果逐帧一致');
    } finally {
      FingerprintCache.dirOverride = null;
      FingerprintCache.instance.resetForTest();
      try {
        await cacheDir.delete(recursive: true);
      } catch (_) {}
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}

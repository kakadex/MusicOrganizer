/// 音频参数补全服务：批量用 FFprobe 读时长 / 码率 / 采样率 / 声道 / 位深 / 编码。
///
/// ## 为什么要单独一层
///
/// 桌面与安卓取「本地路径」的方式完全不同：
/// - **桌面**：`VFile.docId` 本身就是文件路径，直接交给 FFprobe
/// - **安卓 SAF**：`content://` 不能直接给 FFprobe，必须先 `copyToLocal`
///   复制一份到临时目录（SAF 只有 head/tail/range 三个局部读接口，没有
///   「读整个文件」；FFprobe 需要完整文件）
///
/// 这个差异不该漏到界面层，所以统一在这里处理。
///
/// ## 代价（2026-12-09 实测）
///
/// - 桌面直读：**33ms/首**（549 首曲库取 10 首，10/10 成功）
/// - 安卓要复制整个文件，会更慢（未实测，按文件大小估算）
///
/// 所以做成「用户手动触发 + 可取消」，不在扫描时自动全量跑。
library;

import 'dart:io';

import '../fs/file_store.dart';
import '../log/log.dart';
import '../model/task_control.dart';
import '../model/vfile.dart';
import 'audio_meta.dart';
import 'audio_probe.dart';

/// 补参数的结果统计。
class AudioMetaBatchResult {
  AudioMetaBatchResult({
    this.ok = 0,
    this.failed = 0,
    this.skipped = 0,
    this.cancelled = false,
  });

  /// 成功读到的数量。
  int ok;

  /// 读取失败的数量（文件损坏 / 格式不支持）。
  int failed;

  /// 跳过数量（已有参数、非音频文件）。
  int skipped;

  /// 是否被用户取消。
  bool cancelled;

  int get total => ok + failed + skipped;

  String summary() {
    final List<String> parts = <String>[
      if (ok > 0) '补全 $ok 首',
      if (failed > 0) '失败 $failed 首',
      if (skipped > 0) '跳过 $skipped 首',
      if (cancelled) '已取消',
    ];
    return parts.isEmpty ? '没有需要处理的文件' : parts.join('，');
  }
}

abstract final class AudioMetaService {
  /// 给一批文件补音频参数，直接写回各 [VFile] 的缓存字段。
  ///
  /// [onProgress] 每处理一首回调一次（done, total）。
  /// [control] 提供取消与暂停；每首之间检查一次。
  /// [skipExisting] 为 true 时跳过已经读过参数的文件（增量补）。
  static Future<AudioMetaBatchResult> fill(
    FileStore store,
    List<VFile> files, {
    bool skipExisting = true,
    TaskControl? control,
    void Function(int done, int total)? onProgress,
  }) async {
    final AudioMetaBatchResult result = AudioMetaBatchResult();

    // 先筛出要处理的：只处理音频、且（按需）还没读过参数的
    final List<VFile> todo = <VFile>[];
    for (final VFile f in files) {
      if (f.dir || !f.audio()) {
        result.skipped++;
        continue;
      }
      if (skipExisting && f.cachedSampleRate > 0 && f.cachedDurationMs > 0) {
        result.skipped++;
        continue;
      }
      todo.add(f);
    }
    if (todo.isEmpty) {
      return result;
    }

    // 安卓需要临时目录放副本；桌面不需要（docId 就是路径）。
    //
    // 2026-12-10 修 H-4：原来靠 `_isDesktopPath` 猜 docId 的字符串形态，
    // 结果两个方向都判反（`primary:...` 判成桌面 → 安卓全失败；
    // `C:/...` 判成 SAF → 桌面白复制）。现在直接问 store 实现。
    Directory? tmp;
    final bool needCopy = !store.docIdIsLocalPath;

    try {
      for (int i = 0; i < todo.length; i++) {
        if (control?.isCancelled() ?? false) {
          result.cancelled = true;
          break;
        }
        // 暂停：每首之间轮询等待（TaskControl 只有状态查询，不阻塞）
        while ((control?.isPaused() ?? false) && !(control?.isCancelled() ?? false)) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        if (control?.isCancelled() ?? false) {
          result.cancelled = true;
          break;
        }

        final VFile f = todo[i];
        try {
          String path = f.docId;
          if (needCopy) {
            tmp ??= await Directory.systemTemp.createTemp('mo_meta_');
            // 2026-12-10 修「安卓读不到参数」：副本必须保留**原扩展名**。
            //
            // 原来是 `p_$i.bin`。FFprobe 对多数容器靠内容嗅探能认，但
            // APE / WMA 这类依赖扩展名分流的格式会直接判「格式不可识别」，
            // 表现为整批 failed、用户看到一片「—」。
            final String ext = f.ext();
            final File local = File('${tmp.path}/p_$i$ext');
            await store.copyToLocal(f, local);
            // 副本必须是非空文件，否则 FFprobe 必然失败。
            // 安卓 SAF 的 copyDocToCache 在权限失效 / 文件被移走时会静默产出
            // 0 字节，不检查就只能看到「读不到」而没有原因。
            final int copyLen = await local.length();
            if (copyLen <= 0) {
              Log.warn('[AudioMetaService] 第 ${i + 1} 首副本为空（${ext.isEmpty ? "无扩展名" : ext}），跳过');
              result.failed++;
              onProgress?.call(i + 1, todo.length);
              continue;
            }
            path = local.path;
          }

          final AudioMeta? m = await AudioProbe.probe(path);
          if (m == null || m.isEmpty) {
            result.failed++;
          } else {
            f.cacheAudioMeta(
              durationMs: m.durationMs,
              bitrateKbps: m.bitrateKbps,
              sampleRate: m.sampleRate,
              channels: m.channels,
              bitDepth: m.bitDepth,
              codec: m.codec,
            );
            result.ok++;
          }

          // 副本用完立刻删：安卓上整文件副本可能有几十 MB，攒着会撑爆临时目录
          if (needCopy && tmp != null) {
            try {
              final File local = File('${tmp.path}/p_$i${f.ext()}');
              if (await local.exists()) await local.delete();
            } catch (_) {}
          }
        } catch (e) {
          // 单首失败不影响整批：补参数是增强功能，不该因为它中断
          Log.warn('[AudioMetaService] 第 ${i + 1} 首失败：${e.runtimeType}');
          result.failed++;
          // 2026-12-10：失败分支也要把这一首的副本删掉。
          //
          // 原来只有成功路径删副本，抛异常时副本留在临时目录里；虽然
          // finally 里有 delete(recursive: true) 兜底，但那是「整批结束」，
          // 而进程被杀 / OOM 时根本走不到 finally —— 实测 TEMP 里会积下
          // 几千个 `mo_meta_*` 目录（见 `core/fs/temp_name.dart` 的说明）。
          if (needCopy && tmp != null) {
            try {
              final File local = File('${tmp.path}/p_$i${f.ext()}');
              if (await local.exists()) await local.delete();
            } catch (_) {}
          }
        }

        onProgress?.call(i + 1, todo.length);
      }
    } finally {
      if (tmp != null) {
        try {
          await tmp.delete(recursive: true);
        } catch (_) {}
      }
    }

    return result;
  }
}

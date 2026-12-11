/// 本地格式转换：把音频文件转成 MP3（或其它目标格式）。
///
/// ## 定位
///
/// **只处理本地文件，不联网、不下载**。用户从哪拿到源文件是用户自己的事，
/// 本模块只负责「把这个文件转成那个格式」。
///
/// ## 实测数据（2026-12-09，Windows 桌面集成测试）
///
/// | 场景 | 结果 |
/// |---|---|
/// | AAC(m4a) → MP3 | ✅ 产物 codec=mp3、44100Hz、stereo |
/// | MP4(含视频) → MP3 | ✅ 产物流类型只有 [audio]，视频已剥净 |
/// | MP4 → M4A（`-c:a copy`） | ✅ 零质量损失 |
/// | 真实 5~6MB MP3 重转 | ✅ 3/3，**约 2628ms/首** |
///
/// 注意：合成音频 30ms/首 与真实文件 2628ms/首 **差 87 倍**，
/// 做进度提示必须按真实文件估算。
///
/// ## 三条安全纪律
///
/// 1. **绝不覆盖原文件**：输出到新路径，有损转码不可逆
/// 2. **跳过同格式**：已经是目标格式的不转（避免二次损失）
/// 3. **可取消**：每首之间检查，已完成的保留
///
/// ## ⚠ 2026-12-10 修「安卓端转 MP3 没反应」——三条旧缺陷
///
/// 用户真机上点「开始转换」后**什么也不发生、连错误都没有**。实测（40 个真实
/// m4a，模拟器 pixel36）复现：等 20 秒，目录里 mp3 数量 = **0**，应用日志里
/// **一条 `[AudioConvert]` 都没有**。
///
/// 根因是这条链路在安卓上从来没通过，三处叠加：
///
/// 1. **输出目录拿的是 SAF 文档 ID，不是文件路径**。
///    旧 `_dirOf(f)` 对 `f.docId` 做字符串截取，安卓上得到
///    `primary:Music/test/<曲库子目录>` 这种形态 —— FFmpeg 不认识
///    `primary:` 这种前缀，写不进去。
/// 2. **产物从来不写回曲库**。即使 FFmpeg 在某处转成功，代码里也没有任何一步
///    调用 `writeFromLocal`，产物只可能留在 app 私有临时目录，用户在文件管理器
///    里永远看不到。
/// 3. **失败原因传不到界面**（旧实现里 `session.getOutput()` 在安卓上可能为空，
///    拼接出的错误串为空 → `ConvertResult.failed` 判据 `error.isNotEmpty`
///    不成立 → 既不算成功也不算失败 → 汇总文案为「没有可转换的文件」，
///    用户看到的就是「没反应」）。
///
/// 现在的做法（与桌面同一套契约，靠 [FileStore] 抽象隔离平台差异）：
///
/// ```
/// 源文件 ──FFmpeg──▶ 本机临时 .mp3 ──store.createFile + writeFromLocal──▶ 曲库目录
///                    （所有平台都这么转）      （安卓走 SAF，桌面走 dart:io）
/// ```
///
/// 关键：**FFmpeg 只跟本机临时文件打交道**，永远不让它接触 SAF ID；
/// 写回曲库统一交给 [FileStore]，两个平台共用同一份逻辑。
library;

import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';

import '../fs/file_store.dart';
import '../log/log.dart';
import '../model/task_control.dart';
import '../model/vfile.dart';

/// 目标格式。
enum AudioTargetFormat {
  mp3('mp3', 'MP3', 'libmp3lame'),
  m4a('m4a', 'M4A (AAC)', 'aac'),
  flac('flac', 'FLAC', 'flac'),
  ogg('ogg', 'OGG (Vorbis)', 'libvorbis'),
  wav('wav', 'WAV', 'pcm_s16le');

  const AudioTargetFormat(this.ext, this.label, this.encoder);

  /// 扩展名（不含点）。
  final String ext;

  /// 界面显示名。
  final String label;

  /// FFmpeg 编码器名。
  final String encoder;

  /// 是否无损格式。
  bool get lossless => this == flac || this == wav;

  /// 对应扩展名（含点）。
  String get dotExt => '.$ext';
}

/// 单个文件的转换结果。
class ConvertResult {
  ConvertResult({
    required this.file,
    this.ok = false,
    this.skipped = false,
    this.error = '',
    this.outputName = '',
    this.outputBytes = 0,
  });

  final VFile file;
  final bool ok;

  /// 跳过（已经是目标格式 / 无需转换）。
  final bool skipped;

  /// 失败原因（空串表示成功）。
  final String error;

  /// 产物文件名（只含名字，不含路径）。
  final String outputName;

  /// 产物字节数。
  final int outputBytes;

  bool get failed => !ok && !skipped && error.isNotEmpty;
}

/// 目标文件已存在时的处理策略。
///
/// 2026-12-10 新增（修 H-1）：转换用 FFmpeg 的 `-y`，会无条件覆盖目标路径。
/// 原先只挡「输出 == 源文件」，同目录同名的**其它**文件会被静默覆盖。
enum ExistingPolicy {
  /// 自动改名（`歌名.mp3` → `歌名 (1).mp3`）。默认，绝不覆盖任何已有文件。
  rename,

  /// 跳过这一首（结果标 skipped，不算失败）。
  skip,

  /// 报失败、不转换（最保守，适合要求严格不产生多余文件的场景）。
  fail,
}

/// 批量转换的统计。
class ConvertBatchResult {
  ConvertBatchResult();

  final List<ConvertResult> items = <ConvertResult>[];

  int ok = 0;
  int failed = 0;
  int skipped = 0;
  bool cancelled = false;

  int get total => items.length;

  /// 可读的汇总文案。
  String summary() {
    final List<String> parts = <String>[
      if (ok > 0) '转换成功 $ok 首',
      if (skipped > 0) '跳过 $skipped 首',
      if (failed > 0) '失败 $failed 首',
      if (cancelled) '已取消',
    ];
    return parts.isEmpty ? '没有可转换的文件' : parts.join('，');
  }
}

abstract final class AudioConvert {
  /// 码率档位（kbps）。只对有损格式有意义。
  static const List<int> bitrateOptions = <int>[128, 192, 256, 320];

  /// 默认码率。
  static const int defaultBitrate = 192;

  /// 转一个文件。
  ///
  /// [srcPath] 是源文件的**本地路径**（安卓需先 copyToLocal）。
  /// [outDir] 是输出目录（本地路径）。
  /// [outName] 是输出文件名（不含路径，含扩展名）。
  /// [onExisting] 目标已存在时怎么办，见 [ExistingPolicy]。
  ///
  /// 返回 [ConvertResult]；**不抛异常**，失败原因放在 `error` 里。
  static Future<ConvertResult> convertOne({
    required VFile file,
    required String srcPath,
    required String outDir,
    required String outName,
    required AudioTargetFormat target,
    int bitrateKbps = defaultBitrate,
    bool keepVideo = false,
    ExistingPolicy onExisting = ExistingPolicy.rename,
  }) async {
    String outPath = '$outDir${Platform.pathSeparator}$outName';
    String finalName = outName;

    // 防呆：绝不覆盖源文件
    if (_samePath(srcPath, outPath)) {
      return ConvertResult(
        file: file,
        error: '输出路径与源文件相同，已阻止覆盖',
      );
    }

    // 目标已存在 → 按策略处理。
    //
    // 2026-12-10 修 H-1：原来只挡「输出 == 源」，`-y` 会无条件覆盖**同目录同名
    // 的其它文件**。典型场景：目录里同时有「歌名.flac」和「歌名.mp3」，
    // 用户勾选 flac 转 MP3 → 输出名正好撞上那个已有 mp3 → 直接覆盖。
    // 这是不可逆的数据丢失，而对话框写的是「原文件不会被修改或删除」
    // （只对源文件成立）。
    if (File(outPath).existsSync()) {
      switch (onExisting) {
        case ExistingPolicy.skip:
          return ConvertResult(
            file: file,
            skipped: true,
            error: '目标已存在：$outName',
          );
        case ExistingPolicy.fail:
          return ConvertResult(
            file: file,
            error: '目标已存在：$outName（已阻止覆盖）',
          );
        case ExistingPolicy.rename:
          final String unique = _uniqueName(outDir, outName);
          outPath = '$outDir${Platform.pathSeparator}$unique';
          finalName = unique;
      }
    }

    final StringBuffer cmd = StringBuffer();
    cmd.write('-i "$srcPath" ');
    // -vn：只要音频。实测证明它能把视频流剥干净（产物只有 [audio]）
    if (!keepVideo) cmd.write('-vn ');
    cmd.write('-c:a ${target.encoder} ');
    if (!target.lossless) {
      cmd.write('-b:a ${bitrateKbps}k ');
    }
    cmd.write('-y "$outPath"');

    try {
      final session = await FFmpegKit.execute(cmd.toString());
      final rc = await session.getReturnCode();
      if (!ReturnCode.isSuccess(rc)) {
        final String out = await session.getOutput() ?? '';
        return ConvertResult(
          file: file,
          // 返回码永远不为空，错误串一定非空 —— 保证调用方能把它算成「失败」，
          // 而不是落到「既非成功也非失败」的灰区（旧版的症状正是如此）。
          error: 'FFmpeg 失败（返回码 ${rc ?? 'null'}）：${_tail(out)}',
        );
      }

      final File outFile = File(outPath);
      if (!await outFile.exists()) {
        return ConvertResult(file: file, error: 'FFmpeg 报成功但产物不存在');
      }
      final int bytes = await outFile.length();
      if (bytes <= 0) {
        return ConvertResult(file: file, error: '产物为空文件');
      }
      return ConvertResult(
        file: file,
        ok: true,
        outputName: finalName,
        outputBytes: bytes,
      );
    } catch (e) {
      Log.warn('[AudioConvert] 转换异常：${e.runtimeType}');
      return ConvertResult(file: file, error: '转换异常：${e.runtimeType}');
    }
  }

  /// 只管「把源文件转成本机上的一个临时文件」，不碰曲库。
  ///
  /// 与公开的 [convertOne] 分开的原因：`convertOne` 的老签名是「给个输出目录、
  /// 让 FFmpeg 直接写进去」，那套在安卓上不可用（目录是 SAF ID）。这个内部版本
  /// 只接收一个**本机** [target] 文件，平台差异完全交给调用方处理，
  /// 测试也能用真实临时目录覆盖它。
  static Future<ConvertResult> _convertToLocalFile({
    required VFile file,
    required String srcPath,
    required File target,
    required AudioTargetFormat targetFormat,
    int bitrateKbps = defaultBitrate,
    bool keepVideo = false,
  }) async {
    final StringBuffer cmd = StringBuffer();
    cmd.write('-i "$srcPath" ');
    if (!keepVideo) cmd.write('-vn ');
    cmd.write('-c:a ${targetFormat.encoder} ');
    if (!targetFormat.lossless) {
      cmd.write('-b:a ${bitrateKbps}k ');
    }
    cmd.write('-y "${target.path}"');

    try {
      final session = await FFmpegKit.execute(cmd.toString());
      final rc = await session.getReturnCode();
      if (!ReturnCode.isSuccess(rc)) {
        final String out = await session.getOutput() ?? '';
        return ConvertResult(
          file: file,
          // 返回码一定非空，保证错误串非空 → 调用方能算成「失败」，
          // 不会落到旧版那种「既非成功也非失败」的灰区。
          error: 'FFmpeg 失败（返回码 ${rc ?? 'null'}）：${_tail(out)}',
        );
      }
      if (!await target.exists()) {
        return ConvertResult(file: file, error: 'FFmpeg 报成功但产物不存在');
      }
      if (await target.length() <= 0) {
        return ConvertResult(file: file, error: '产物为空文件');
      }
      return ConvertResult(file: file, ok: true);
    } catch (e) {
      Log.warn('[AudioConvert] 转换异常：${e.runtimeType}');
      return ConvertResult(file: file, error: '转换异常：${e.runtimeType}');
    }
  }

  /// 取源文件所在目录的 [VFile]（安卓是 SAF 目录文档，桌面是路径目录）。
  ///
  /// 为什么不沿用旧的 `_dirOf(f)` 字符串截取：那在安卓上返回
  /// `primary:Music/test`，是文档 ID 不是路径。这里改为问 [FileStore]：
  /// 优先用 `stat(parentId)` 拿真实目录对象，拿不到再回退按同级文件推断。
  static Future<VFile> _parentDirOf(FileStore store, VFile f) async {
    final String? pid = f.parentId;
    if (pid != null && pid.isNotEmpty) {
      final VFile? d = await store.stat(pid);
      if (d != null && d.dir) return d;
    }
    // 回退：用 docId 推父目录（桌面端 docId 就是路径，这一步够用；
    // 安卓端 parentId 正常都有值，走到这里的概率很低）。
    final String p = f.docId.replaceAll('\\', '/');
    final int i = p.lastIndexOf('/');
    final String parentId = i > 0 ? p.substring(0, i) : p;
    final VFile? d = await store.stat(parentId);
    if (d != null) return d;
    throw FileStoreException(
      'E_NOT_FOUND',
      '找不到源文件所在目录，无法写回转换结果',
    );
  }

  /// 把 FFmpeg 产出的本机临时文件交付到「源文件所在目录」。
  ///
  /// 这是 2026-12-10 新增的一步，也是安卓端真正能用的关键：旧实现让 FFmpeg
  /// 直接往 `outDir` 写，而安卓的 `outDir` 是 SAF 文档 ID，写不进去。
  ///
  /// [parentDir] 是源文件所在的目录（必须是真实的 [VFile] 目录对象，安卓上它
  /// 带 SAF docId，桌面是路径）。[desiredName] 只是建议名，最终名由
  /// [uniqueNameIn] 保证不与目录里已有文件重名。
  ///
  /// [taken] 是**本批次内已经用掉的名字**（小写）。为什么必须有它：
  /// `uniqueNameIn` 查的是 `store.children()`，也就是磁盘上的真实状态；可同一批
  /// 里若有多个源文件同名（例如「歌.m4a」和「歌.flac」都在同一目录），第二首
  /// 转换时第一首的 mp3 可能还没被 provider 索引出来，`children()` 查不到 →
  /// 两首都叫「歌.mp3」→ **后者覆盖前者**。这是 2026-12-10 审查时发现的隐患，
  /// 用一个批次内共享的集合兜住。
  ///
  /// 返回 `(最终文件名, 字节数)`；失败抛 [FileStoreException] 或其它异常。
  static Future<(String, int)> _deliverToLibrary(
    FileStore store,
    VFile parentDir,
    File produced,
    String desiredName, {
    Set<String>? taken,
  }) async {
    final String finalName = await uniqueNameIn(
      store,
      parentDir,
      desiredName,
      taken: taken,
    );
    final VFile target = await store.createFile(
      parentDir,
      finalName,
      _mimeOf(finalName),
    );
    try {
      await store.writeFromLocal(target, produced);
    } catch (e) {
      // 写了一半（比如空间不足）：把刚建的空壳删掉，别在曲库里留垃圾文件。
      // 删不掉也不影响错误上报，用户至少能看到原因。
      try {
        await store.delete(target);
      } catch (_) {}
      rethrow;
    }
    // target.size 是同步字段（VFile.size 是 int），不能 await。
    // createFile 返回的对象里 size 可能还是 0（部分 provider 建完就返回），
    // 所以为 0 时回退用本机产物大小，避免「成功但报 0 字节」。
    final int n = target.size > 0 ? target.size : produced.lengthSync();
    return (finalName, n);
  }

  /// 目录里没有同名文件时返回 [desiredName]，否则按 `名称 (1).mp3` 递增。
  ///
  /// 与旧 `_uniqueName` 的区别：那个查的是**本机文件系统**（`File(...).existsSync()`），
  /// 安卓上永远为 false，于是「同名自动改名」形同虚设、会**覆盖**已有文件。
  /// 这里改为查 [FileStore.children]，两个平台口径一致。
  ///
  /// [taken] 是批次内已用名的集合（小写）；命中时同样顺延。
  /// 调用方若传入它，本方法**不会**自己往里写，交给调用方维护，避免语义混淆。
  static Future<String> uniqueNameIn(
    FileStore store,
    VFile parentDir,
    String desiredName, {
    Set<String>? taken,
  }) async {
    final Set<String> existing = <String>{};
    for (final VFile c in await store.children(parentDir)) {
      if (!c.dir) existing.add(c.name.toLowerCase());
    }
    if (taken != null) existing.addAll(taken);
    if (!existing.contains(desiredName.toLowerCase())) return desiredName;

    final int dot = desiredName.lastIndexOf('.');
    final String stem = dot > 0 ? desiredName.substring(0, dot) : desiredName;
    final String ext = dot > 0 ? desiredName.substring(dot) : '';
    for (int i = 1; i <= 100; i++) {
      final String candidate = '$stem ($i)$ext';
      if (!existing.contains(candidate.toLowerCase())) return candidate;
    }
    // 极端兜底：加时间戳，仍保证不重名
    return '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext';
  }

  /// 按扩展名给 MIME；SAF 建文档时要用，给错了某些 provider 会拒绝。
  static String _mimeOf(String name) {
    final int dot = name.lastIndexOf('.');
    final String ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    switch (ext) {
      case 'mp3':
        return 'audio/mpeg';
      case 'm4a':
        return 'audio/mp4';
      case 'flac':
        return 'audio/flac';
      case 'ogg':
        return 'audio/ogg';
      case 'wav':
        return 'audio/wav';
      default:
        return 'audio/*';
    }
  }

  /// 批量转换。
  ///
  /// 纪律：**跳过已经是目标格式的文件**（避免二次损失）。
  /// [onProgress] 每完成一首回调 (done, total)。
  static Future<ConvertBatchResult> convertBatch(
    FileStore store,
    List<VFile> files, {
    required AudioTargetFormat target,
    int bitrateKbps = defaultBitrate,
    ExistingPolicy onExisting = ExistingPolicy.rename,
    TaskControl? control,
    void Function(int done, int total)? onProgress,
  }) async {
    final ConvertBatchResult result = ConvertBatchResult();
    final List<VFile> todo = <VFile>[];

    for (final VFile f in files) {
      if (f.dir || !f.audio()) {
        result.skipped++;
        continue;
      }
      // 已经是目标格式 → 跳过。有损转有损每转一次伤一次，不该无脑转。
      if (f.ext() == target.dotExt) {
        result.skipped++;
        result.items.add(ConvertResult(file: f, skipped: true));
        continue;
      }
      todo.add(f);
    }

    if (todo.isEmpty) return result;

    final Directory tmp = await Directory.systemTemp.createTemp('mo_conv_');
    // 2026-12-10 修 H-4：原来靠猜 docId 字符串形态判平台，两个方向都判反
    // （`primary:...` 判成桌面 → 安卓全失败；`C:/...` 判成 SAF → 桌面白复制）。
    // 现在直接问 store 实现（见 FileStore.docIdIsLocalPath）。
    final bool needCopy = !store.docIdIsLocalPath;

    // 本批次已经产出的文件名（小写）。
    //
    // 用途见 _deliverToLibrary 的说明：同一批里若有多首同名源文件
    // （「歌.m4a」+「歌.flac」），只查 children() 可能查不到刚建的那个，
    // 导致第二首覆盖第一首。这里用批次内集合兜住。
    final Set<String> takenNames = <String>{};

    try {
      for (int i = 0; i < todo.length; i++) {
        if (control?.isCancelled() ?? false) {
          result.cancelled = true;
          break;
        }
        while ((control?.isPaused() ?? false) &&
            !(control?.isCancelled() ?? false)) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        if (control?.isCancelled() ?? false) {
          result.cancelled = true;
          break;
        }

        final VFile f = todo[i];
        String srcPath = f.docId;
        try {
          if (needCopy) {
            // 2026-12-10：副本保留原扩展名（与 AudioMetaService 同口径）。
            // FFmpeg 多数格式靠嗅探能认，但依赖扩展名分流的容器会失败。
            final File local = File('${tmp.path}/src_$i${f.ext()}');
            await store.copyToLocal(f, local);
            srcPath = local.path;
          }

          // 产物也先落在本机临时目录 —— **关键改动**。
          //
          // 旧实现把 `_dirOf(f)`（安卓上是 `primary:Music/...` 这种 SAF ID）
          // 当输出目录交给 FFmpeg，必然写不进去，而且失败后也没有任何写回步骤，
          // 所以安卓端「转 MP3」从来没成功过。现在 FFmpeg 只跟本机文件打交道，
          // 写回曲库交给下面的 _deliverToLibrary。
          final File produced = File('${tmp.path}/out_$i${target.dotExt}');
          final String desiredName = '${f.stem()}${target.dotExt}';

          final ConvertResult r = await _convertToLocalFile(
            file: f,
            srcPath: srcPath,
            target: produced,
            targetFormat: target,
            bitrateKbps: bitrateKbps,
          );
          if (!r.ok) {
            result.items.add(r);
            result.failed++;
            onProgress?.call(i + 1, todo.length);
            continue;
          }

          // 交付到源文件所在目录（安卓 SAF / 桌面 dart:io 同一套调用）
          final VFile parentDir = await _parentDirOf(store, f);
          final (String finalName, int bytes) = await _deliverToLibrary(
            store,
            parentDir,
            produced,
            desiredName,
            taken: takenNames,
          );
          // 记进批次集合：后面同名的源文件会顺延成「(1)」
          takenNames.add(finalName.toLowerCase());
          result.items.add(ConvertResult(
            file: f,
            ok: true,
            outputName: finalName,
            outputBytes: bytes,
          ));
          result.ok++;
        } catch (e) {
          // 失败必须带原因：旧版这里只记 `runtimeType`，而「没反应」的根源
          // 恰恰是失败在界面上分不清。FileStoreException 有中文 message，
          // 要把它带出去。
          final String why = e is FileStoreException
              ? '${e.message}（${e.code}）'
              : e.runtimeType.toString();
          Log.warn('[AudioConvert] 第 ${i + 1} 首失败：$why');
          result.items.add(ConvertResult(
            file: f,
            error: '读取或写入失败：$why',
          ));
          result.failed++;
        }

        onProgress?.call(i + 1, todo.length);
      }
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }

    return result;
  }

  /// 判断两个路径是否指向同一个文件（用于防覆盖）。
  static bool _samePath(String a, String b) {
    String norm(String p) => p.replaceAll('\\', '/').toLowerCase();
    return norm(a) == norm(b);
  }

  /// 生成一个不冲突的文件名：`歌名.mp3` → `歌名 (1).mp3` → `歌名 (2).mp3`…
  ///
  /// 最多试 100 个后缀，仍冲突就加时间戳兜底（极端情况下也不覆盖）。
  static String _uniqueName(String outDir, String outName) {
    final int dot = outName.lastIndexOf('.');
    final String stem = dot > 0 ? outName.substring(0, dot) : outName;
    final String ext = dot > 0 ? outName.substring(dot) : '';
    final String sep = Platform.pathSeparator;
    for (int i = 1; i <= 100; i++) {
      final String candidate = '$stem ($i)$ext';
      if (!File('$outDir$sep$candidate').existsSync()) return candidate;
    }
    final int ts = DateTime.now().millisecondsSinceEpoch;
    return '${stem}_$ts$ext';
  }

  static String _tail(String s, [int n = 200]) {
    final String t = s.trim();
    return t.length <= n ? t : '…${t.substring(t.length - n)}';
  }
}

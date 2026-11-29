import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/ui_kit.dart';
import '../../core/log/log.dart';
import '../../core/source/endpoints.dart';
import '../../core/task/task_center.dart';
import '../../core/model/task_control.dart';
import '../../core/update/apk_downloader.dart';
import '../../core/update/app_update.dart';
import '../../core/update/desktop_updater.dart';
import '../../core/update/update_check.dart';
import '../../core/version.dart';
import '../../platform/host_channel.dart';

/// 检查更新面板：Gitee 清单 → GitHub 清单 → GitHub Release 接口，任一成功即用。
///
/// 不新增版本依赖：当前版本直接读 [kAppVersionFull]；下载统一交给浏览器。
class UpdateSheet extends StatefulWidget {
  const UpdateSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MoKit.bg(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => const UpdateSheet(),
    );
  }

  @override
  State<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<UpdateSheet> {
  bool _busy = true;
  String _step = '正在检查…';
  String _error = '';
  Release? _release;
  String _source = '';
  final List<String> _failures = <String>[];

  bool get _newer =>
      _release != null && AppUpdate.isNewer(kAppVersionFull, _release!.version);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<void> _check() async {
    if (TaskCenter.isBusy()) {
      setState(() {
        _busy = false;
        _error = '另一个任务正在运行，等它结束再检查';
      });
      return;
    }
    final RunningTask? task = TaskCenter.start('检查更新');
    if (task == null) {
      setState(() {
        _busy = false;
        _error = '任务没启动起来，请稍后再试';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
      _release = null;
      _source = '';
      _failures.clear();
    });
    try {
      await _tryAll();
    } catch (e) {
      if (mounted) setState(() => _error = '检查过程中出错：$e');
    } finally {
      TaskCenter.finish();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 按优先级依次尝试；失败原因逐条留下，最后一起展示。
  ///
  /// 国内优先：Gitee 清单 → Gitee 接口 → GitHub 清单 → GitHub 接口。
  Future<void> _tryAll() async {
    final UpdateOutcome out = await UpdateCheck.fetch(onStep: _report);
    if (!mounted) return;
    setState(() {
      _failures
        ..clear()
        ..addAll(out.failures);
      _source = out.source;
      _release = out.release;
      if (out.release == null) {
        _error = 'Gitee 和 GitHub 都没拿到版本信息';
      }
    });
  }

  void _report(String step) {
    if (mounted) setState(() => _step = step);
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) {
      return MoSheetScaffold(
        title: '检查更新',
        content: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(MoKit.pagePad, 24, MoKit.pagePad, 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(height: 12),
                Text(_step,
                    style: TextStyle(
                        fontSize: MoKit.fsBody, color: MoKit.sub(context))),
              ],
            ),
          ),
        ],
      );
    }
    if (_error.isNotEmpty) {
      return MoSheetScaffold(
        title: '检查更新',
        content: <Widget>[_errorView()],
        // 固定底栏：失败原因再多也不影响重试
        footer: Row(
          children: <Widget>[
            MoButton('重试', icon: Icons.refresh, onPressed: _check),
            const SizedBox(width: 10),
            Expanded(
              child: MoButton('打开发布页',
                  primary: false,
                  onPressed: () => _open(Endpoints.urlOf('gitee', 1))),
            ),
          ],
        ),
      );
    }
    final Release r = _release!;
    return MoSheetScaffold(
      title: '检查更新',
      content: <Widget>[_resultView(r)],
      // 固定底栏：更新说明再长，「去下载」也一直点得到
      footer: _newer
          ? Row(
              children: <Widget>[
                Expanded(
                  child: MoButton(
                      _canSelfUpdate
                          ? '下载并更新'
                          : (_canApkInstall ? '下载并安装' : '去下载'),
                      icon: Icons.download,
                      onPressed: _canSelfUpdate
                          ? () => _updateNow(r)
                          : (_canApkInstall
                              ? () => _installApk(r)
                              : () => _open(_downloadUrl(r)))),
                ),
                const SizedBox(width: 10),
                MoButton('发布页',
                    primary: false, onPressed: () => _open(_pageUrl(r))),
              ],
            )
          : null,
    );
  }

  Widget _errorView() {
    return SectionCard(
      title: '检查失败',
      subtitle: _error,
      children: <Widget>[
        for (final String f in _failures)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(f,
                style: TextStyle(fontSize: MoKit.fsCaption, color: MoKit.sub(context))),
          ),
        const SizedBox(height: 6),
        Text('当前版本 $kAppVersionFull',
            style: TextStyle(fontSize: MoKit.fsCaption, color: MoKit.faint(context))),
      ],
    );
  }

  Widget _resultView(Release r) {
    final String size = AppUpdate.humanSize(r.apkSize);
    final String notes = AppUpdate.shortNotes(r.notes, 8);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SectionCard(
          title: _newer ? '发现新版本' : '已是最新版本',
          subtitle: '来源：$_source',
          children: <Widget>[
            _kv('当前版本', kAppVersionFull),
            _kv('最新版本', r.display.isEmpty ? r.tag : r.display),
            _kv('安装包体积', size.isEmpty ? '未知' : size),
          ],
        ),
        SectionCard(
          title: '更新说明',
          children: <Widget>[
            Text(
              notes.isEmpty ? '这次发布没有填写说明' : notes,
              style: TextStyle(
                  fontSize: MoKit.fsBody, height: 1.5, color: MoKit.text(context)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _kv(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 78,
            child: Text(label,
                style: TextStyle(fontSize: MoKit.fsBody, color: MoKit.sub(context))),
          ),
          Expanded(
            child: Text(value,
                style: TextStyle(
                    fontSize: MoKit.fsBody,
                    fontWeight: FontWeight.w500,
                    color: MoKit.text(context))),
          ),
        ],
      ),
    );
  }

  /// 优先 APK 直链；清单没给就退回发布页。
  String _downloadUrl(Release r) {
    if (r.hasApk) return r.apkUrl;
    return _pageUrl(r);
  }

  /// 桌面端能不能就地更新（有 zip、且是桌面平台）。
  bool get _canSelfUpdate => DesktopUpdater.supported && (_release?.hasZip ?? false);

  /// 安卓端能不能应用内下载安装（有 apk 直链）。
  ///
  /// 0.2.70 新增：以前安卓只能跳浏览器，用户要自己去通知栏找安装包。
  bool get _canApkInstall => !DesktopUpdater.supported && (_release?.hasApk ?? false);

  /// 安卓端「下载 → 校验 → 拉起系统安装器」。
  ///
  /// 断点续传与「该源不支持续传时进度归零」的策略都在 [ApkDownloader] 里，
  /// 这里只负责：找目录、驱动进度、把结果翻译成人话。
  Future<void> _installApk(Release r) async {
    if (TaskCenter.isBusy()) {
      moSnack(context, '另一个任务正在运行，等它结束再更新');
      return;
    }
    final String dirPath = await updateDownloadDir();
    if (dirPath.isEmpty) {
      // 宿主通道不可用（桌面端或引擎未就绪）：退回浏览器，别让用户没路走
      await _open(_downloadUrl(r));
      return;
    }
    final RunningTask? task = TaskCenter.start('下载更新');
    if (task == null) return;
    final TaskControl ctl = task.control;
    setState(() {
      _busy = true;
      _error = '';
      _step = '正在下载安装包…';
    });
    try {
      final String name = r.apkName.isNotEmpty
          ? r.apkName
          : 'MusicOrganizer-${r.version}.apk';
      final File target = File('$dirPath${Platform.pathSeparator}$name');
      int lastPercent = -1;
      final ApkDownloader dl = ApkDownloader(
        openConnection: openHttpConnection,
        now: (Duration d) => Future<void>.delayed(d),
      );
      final ApkDownloadResult res = await dl.download(
        url: r.apkUrl,
        target: target,
        expectedSha256: r.sha256,
        expectedSize: r.apkSize,
        cancel: () => ctl.isCancelled(),
        onProgress: (ApkProgress p) {
          if (!mounted) return;
          // 只在百分比变化时重建界面（字节级刷新会每帧重绘）
          if (p.percent == lastPercent) return;
          lastPercent = p.percent;
          setState(() {
            _step = p.percent < 0
                ? '正在下载…（已下 ${AppUpdate.humanSize(p.received)}）'
                : '正在下载… ${p.percent}%';
          });
        },
      );
      if (!mounted) return;
      if (res.cancelled) {
        setState(() {
          _busy = false;
          _error = '已取消下载';
        });
        return;
      }
      if (!res.ok) {
        setState(() {
          _busy = false;
          _error = res.error;
        });
        return;
      }
      // 哈希缺失时 apk_downloader 的 _verify 会静默放行；桌面 zip 路径
      // 已有确认弹窗，安卓 Installation 也必须让用户明确知情（T-05）。
      final String? ask = DesktopUpdater.confirmTextFor(r.apkSize, r.sha256);
      if (ask != null) {
        if (!mounted) return;
        final bool? go = await showDialog<bool>(
          context: context,
          builder: (BuildContext ctx) => AlertDialog(
            title: const Text('安装包校验不完整'),
            content: Text(ask),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('先不装'),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('继续安装'),
              ),
            ],
          ),
        );
        if (go != true) {
          // 用户选「先不装」：把已下载的包删掉。
          // 不删的话它留在 cacheDir/updates，下次检查更新会命中
          // 「大小相等 + 哈希为空 → 直接复用」，立刻再弹一次同样的确认，
          // 而且每次取消都白占一个约 20 MB 的包（中-8）。
          try {
            final File stale = File(res.path);
            if (stale.existsSync()) await stale.delete();
          } catch (_) {}
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error = '已取消安装（安装包校验不完整）';
          });
          return; // finally 里会 TaskCenter.finish()
        }
        Log.warn('APK 更新：$ask（用户选择继续）');
      }
      setState(() => _step = '正在打开安装界面…');
      final bool opened = await installApk(res.path);
      if (!mounted) return;
      if (opened) {
        setState(() {
          _busy = false;
          _step = '';
          _error = '';
        });
        TaskCenter.finish();
        // 系统安装界面已经盖上来，收起面板免得回来还停在这
        if (mounted) Navigator.of(context).maybePop();
        return;
      }
      setState(() {
        _busy = false;
        _error = '安装包已下载，但打不开安装界面。'
            '请在文件管理器里安装：${res.path}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '更新失败：$e';
      });
    } finally {
      TaskCenter.finish();
    }
  }

  /// 桌面端「下载 → 解压 → 替换 → 重启」。
  ///
  /// 自己覆盖自己是不行的（Windows 锁着 exe），所以最后一步交给脚本：
  /// 脚本等本程序退出后把新版本拷进安装目录、重启程序、再把自己删掉。
  Future<void> _updateNow(Release r) async {
    if (TaskCenter.isBusy()) {
      moSnack(context, '另一个任务正在运行，等它结束再更新');
      return;
    }
    final RunningTask? task = TaskCenter.start('下载更新');
    if (task == null) return;
    final TaskControl ctl = task.control;
    setState(() {
      _busy = true;
      _step = '正在下载桌面版…';
    });
    String stage = '';
    try {
      // 0.3.14：改成流式下载（ApkDownloader 本身就为此写的）。
      //
      // 之前用 Http.getBytes(...) 把 13MB 整包读进内存，并且 readTimeoutCnMs
      // 把「整包读取」套在 8 秒总时限里——家宽下 12MB 要 7 秒左右，跨境源
      // 必然超时（用户实测「下载失败：超时」）。ApkDownloader 是分块流式写盘、
      // 只有单次连接/空闲超时、支持断点续传和进度回调，正是这里该用的东西。
      final String tmp = Directory.systemTemp.path;
      final String sep = Platform.pathSeparator;
      final File zip = File('$tmp${sep}mo-update-${r.version}.zip');
      final ApkDownloader dl = ApkDownloader(
        openConnection: openHttpConnection,
        now: (Duration d) => Future<void>.delayed(d),
      );
      final ApkDownloadResult res = await dl.download(
        url: r.zipUrl,
        target: zip,
        expectedSha256: r.zipSha256,
        expectedSize: r.zipSize,
        onProgress: (ApkProgress p) {
          if (!mounted) return;
          final int pct = p.percent;
          setState(() {
            _step = pct >= 0
                ? '正在下载桌面版… $pct%'
                : '正在下载桌面版… ${(p.received / (1024 * 1024)).toStringAsFixed(1)} MB';
          });
        },
        cancel: () => ctl.isCancelled(),
      );
      if (!mounted) return;
      if (res.cancelled) {
        setState(() {
          _busy = false;
          _error = '已取消下载';
        });
        return;
      }
      if (!res.ok) {
        setState(() {
          _busy = false;
          _error = '下载失败：${res.error}';
        });
        return;
      }
      task.control.report(1, 3, '下载完成');
      setState(() => _step = '正在解压…');
      // 解压之前再按清单校验一次落盘的包：ApkDownloader 内部已校验过哈希，
      // 这里补「大小」这一项，两样都齐才算完整校验；缺项时让用户自己决定。
      final int level =
          DesktopUpdater.verificationLevel(r.zipSize, r.zipSha256);
      if (level > 0) {
        final String vErr = await DesktopUpdater.verifyZipFile(zip,
            expectedSize: r.zipSize, expectedSha256: r.zipSha256);
        if (vErr.isNotEmpty) {
          try {
            await zip.delete();
          } catch (_) {}
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error = '$vErr。已删除临时包，请手动到发布页下载';
          });
          return;
        }
      }
      final String? ask =
          DesktopUpdater.confirmTextFor(r.zipSize, r.zipSha256);
      if (ask != null) {
        if (!mounted) return;
        final bool? go = await showDialog<bool>(
          context: context,
          builder: (BuildContext ctx) => AlertDialog(
            title: const Text('安装包校验不完整'),
            content: Text(ask),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('先不装'),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('继续安装'),
              ),
            ],
          ),
        );
        if (go != true) {
          try {
            await zip.delete();
          } catch (_) {}
          if (!mounted) return;
          setState(() {
            _busy = false;
            _error = '已取消安装（安装包校验不完整）';
          });
          return;
        }
        Log.warn('桌面更新：$ask（用户选择继续）');
      } else {
        Log.info('桌面更新：安装包已完整校验（大小 + SHA-256）');
      }
      stage = DesktopUpdater.stagingDir(r.version);
      final String err = await DesktopUpdater.extract(zip.path, stage);
      if (err.isNotEmpty) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = '$err（已下载到 ${zip.path}，也可以手动解压覆盖）';
        });
        return;
      }
      if (!DesktopUpdater.stagingLooksRunnable(stage)) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = '解压出来的内容不像一个可运行的程序，已停手（新版本在 $stage）';
        });
        return;
      }
      setState(() => _step = '正在准备替换…');
      final String script =
          await DesktopUpdater.writeApplyScript(stage, DesktopUpdater.appDir);
      if (script.isEmpty) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = '写不了更新脚本，请手动把 $stage 里的文件覆盖到 ${DesktopUpdater.appDir}';
        });
        return;
      }
      final bool started = await DesktopUpdater.launchAndExit(script);
      if (!started) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _error = '启动更新脚本失败，请手动把 $stage 里的文件覆盖到 ${DesktopUpdater.appDir}';
        });
        return;
      }
      // 脚本已经接手：立刻退出自己，把文件锁让出来
      exit(0);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '更新失败：$e';
      });
    } finally {
      TaskCenter.finish();
    }
  }

  String _pageUrl(Release r) {
    // 国内优先：清单/接口给的 page 若是 Gitee 就直接用，否则统一回 Gitee 发布页
    if (r.pageUrl.isNotEmpty && r.pageUrl.contains('gitee.com')) return r.pageUrl;
    return Endpoints.urlOf('gitee', 1);
  }

  Future<void> _open(String url) async {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || url.isEmpty) {
      moSnack(context, '地址无效，无法打开：$url');
      return;
    }
    bool ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) {
      moSnack(context, '打不开浏览器，请手动复制地址：$url');
    }
  }
}

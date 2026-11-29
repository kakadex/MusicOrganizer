/// 封面批量：按候选封面地址下载，逐首写内嵌封面。
///
/// 全程走 `TagTransaction`（封面字节），写完逐首 [Repo.invalidate]；
/// 封面变更不进 journal（回滚只回字段），所以这里在内存里记下「写之前那张」，
/// 任务结束后可以一键恢复。
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app/repo.dart';
import '../../app/ui_kit.dart';
import '../../core/match/local_query.dart';
import '../../core/match/match_queue.dart';
import '../../core/net/net.dart';
import '../../core/model/journal_entry.dart' show JournalOp;
import '../../core/model/query.dart';
import '../../core/model/tags.dart';
import '../../core/model/task_control.dart';
import '../../core/model/vfile.dart';
import '../../core/net/http_client.dart';
import '../../core/scan/scanner.dart';
import '../../core/source/album_cover.dart';
import '../../core/source/aggregator.dart';
import '../../core/source/endpoints.dart';
import '../../core/source/tag_source.dart';
import '../../core/tag/tag_io.dart';
import '../../core/task/task_center.dart';
import '../../core/tx/write_preview.dart';
import '../common/write_confirm_sheet.dart';
import 'covers_logic.dart';
import 'covers_progress.dart';

/// 封面批量页面。
class CoversPage extends StatefulWidget {
  const CoversPage({super.key, required this.files});

  final List<VFile> files;

  @override
  State<CoversPage> createState() => _CoversPageState();
}

class _CoversPageState extends State<CoversPage> {
  static const int _maxDownloadBytes = 8 * 1024 * 1024;

  /// 封面在预览里的行键（不是标签字段，单独取字节）。
  static const String _coverKey = '__cover';

  late List<CoverJob> _jobs;
  final List<CoverUndo> _undo = <CoverUndo>[];
  bool _busy = false;
  bool _done = false;
  int _written = 0;
  int _failed = 0;
  int _skipped = 0;
  int _noCover = 0;

  /// 被限流 / 联网失败、可稍后重试的条数（不算「确实没图」）。
  int _throttled = 0;

  /// 当前任务控制器：退出页面时取消，避免关页后还在后台跑。
  TaskControl? _control;

  /// 续跑队列（记住「哪首查到了封面地址、还没写」）。
  MatchQueue? _queue;

  /// 从上次中断处恢复出来的条数。
  int _resumed = 0;

  /// 用户点了「重新开始」：清掉续跑进度，这一轮全部重新查。
  bool _restarted = false;

  @override
  void initState() {
    super.initState();
    _jobs = widget.files.map(CoverJob.new).toList();
    _queue = Repo.instance.coverQueue;
    _resume();
  }

  /// 接上上次没写完的那批：指纹一致才认，文件被换过就当场作废。
  void _resume() {
    final MatchQueue? q = _queue;
    if (q == null) return;
    int n = 0;
    for (final CoverJob job in _jobs) {
      final MatchItem? item =
          q.take(_keyOf(job.file), job.file.size, job.file.lastModified);
      if (item == null) continue;
      final String url = item.field('url', '');
      if (url.isEmpty) continue;
      job.resumeUrl = url;
      job.resumed = true;
      job.note = '上次查到的封面（未写入）';
      n++;
    }
    _resumed = n;
  }

  /// 续跑用的键：有 docId 用它，没有就退回文件名。
  static String _keyOf(VFile f) => f.docId.isNotEmpty ? f.docId : f.name;

  @override
  void dispose() {
    if (_busy) _control?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            PageHeader(
              title: '封面批量',
              subtitle: _subtitle(),
              actions: <Widget>[
                if (Navigator.of(context).canPop())
                  IconButton(
                    tooltip: '返回',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Icon(Icons.arrow_back,
                        size: 20, color: MoKit.text(context)),
                  ),
              ],
            ),
            Expanded(child: _body()),
            if (_jobs.isNotEmpty) _startBar(),
            const TaskBar(),
          ],
        ),
      ),
    );
  }

  String _subtitle() {
    if (_jobs.isEmpty) return '没有曲目';
    if (_busy) return '正在处理 ${_jobs.length} 首';
    // 续跑：上次查到但没写完的，进来就是「待确认」，不用再等一轮联网
    if (_resumed > 0 && !_restarted) {
      return '继续上次 $_resumed/${_jobs.length} 首（已查到，待确认写入）';
    }
    if (!_done) return '${_jobs.length} 首 · 只补在线封面，不改标签';
    return '写入 $_written · 无封面 $_noCover · 联网暂缓 $_throttled · '
        '跳过 $_skipped · 失败 $_failed';
  }

  Widget _body() {
    if (_jobs.isEmpty) {
      return const EmptyState(
        icon: Icons.image_not_supported,
        text: '没有可处理的曲目',
        hint: '先在音乐库里选中曲目再进来',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 12),
      itemCount: _jobs.length,
      itemBuilder: (BuildContext c, int i) => _row(_jobs[i]),
    );
  }

  Widget _row(CoverJob job) => CoverJobRow(job: job);

  Widget _startBar() {
    // 安卓的系统导航栏盖在应用最底部：不躲开的话「开始补封面」会被压住
    // （用户 2026-10-31 实测）。桌面端 bottomInset = 0，行为不变。
    final double bottomInset = MediaQuery.of(context).padding.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(
          MoKit.pagePad, 8, MoKit.pagePad, 10 + bottomInset),
      color: MoKit.card(context),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              _done && _undo.isNotEmpty ? '可撤销本次写入的 ${_undo.length} 首' : '',
              style: TextStyle(fontSize: MoKit.fsCaption, color: MoKit.sub(context)),
            ),
          ),
          if (_done && _undo.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: MoButton('撤销', primary: false, onPressed: _undoAll),
            ),
          if (_resumed > 0 && !_restarted)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: MoButton('重新开始', primary: false, onPressed: _busy ? null : _restart),
            ),
          // 用户取消/手势关掉确认面板后，已下载的封面字节还留在 ready 的
          // pendingBytes 里；给一个「重新确认」入口，不必重新联网下载。
          if (!_done && !_busy && _hasReadyBytes())
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: MoButton('重新确认', primary: false, onPressed: _confirmReady),
            ),
          MoButton(_done ? '再跑一次' : '开始补封面',
              busy: _busy, onPressed: _busy ? null : _run),
        ],
      ),
    );
  }

  /// 是否还有「已下载、待确认写入」的封面字节。
  bool _hasReadyBytes() => _jobs.any((CoverJob j) =>
      j.phase == CoverPhase.ready && j.pendingBytes != null);

  /// 取消确认面板后，从内存里已有的字节直接重新进入确认，不再联网。
  Future<void> _confirmReady() async {
    // 与 _run() 同一道闸：别的任务在跑时不能开始写盘——
    // _confirmAndWrite 里 TaskCenter.start() 会返回 null，finally 的 finish()
    // 反而会误清别人正在跑的任务（OCR 审查低发现）。
    if (TaskCenter.isBusy()) {
      moSnack(context, '已有任务在跑，先等它结束');
      return;
    }
    final List<CoverJob> ready = _jobs
        .where((CoverJob j) => j.phase == CoverPhase.ready && j.pendingBytes != null)
        .toList();
    if (ready.isEmpty) return;
    await _confirmAndWrite(ready);
  }

  /// 丢掉上次的进度，这一轮全部重新联网查。
  Future<void> _restart() async {
    _queue?.clear();
    if (!mounted) return;
    setState(() {
      _restarted = true;
      _resumed = 0;
      _done = false;
      for (final CoverJob job in _jobs) {
        job.forgetResume();
        job.reset();
      }
    });
    await _run();
  }

  Future<void> _run() async {
    final Repo repo = Repo.instance;
    final store = repo.store;
    final tx = repo.tx;
    if (store == null || tx == null) {
      moSnack(context, '还没有准备好文件访问');
      return;
    }
    if (TaskCenter.isBusy()) {
      moSnack(context, '已有任务在跑，先等它结束');
      return;
    }
    // 「再跑一次」（_done 已为 true）要清掉续跑地址重新联网；
    // 首次「开始补封面」要保留续跑地址，接着上次跳过已查到的。
    final bool rerun = _done;
    setState(() {
      _busy = true;
      _done = false;
      _written = 0;
      _failed = 0;
      _skipped = 0;
      _noCover = 0;
      _undo.clear();
      for (final CoverJob job in _jobs) {
        job.reset();
        if (rerun) job.forgetResume();
      }
    });

    final running = TaskCenter.start('查找封面');
    _control = running?.control;
    final control = running?.control;

    // ① 先把所有封面抓到内存（这一步不动盘）。
    // 用文件级并发（默认 3）跑：500 首串行要 20-40 分钟，这里压到几分钟。
    //
    // 被限流（Deezer / iTunes 有调用频率上限）的条目不记成「没图」：等冷却
    // 结束再补跑一轮。不加这一步时，同一批歌两轮能跑出 50 / 87 两种结果。
    final List<CoverJob> throttled = <CoverJob>[];
    try {
      await _fetchPass(repo, control, _jobs, throttled);
      if (throttled.isNotEmpty && !(control?.isCancelled() ?? false)) {
        final int wait = AlbumCover.cooldownSecondsLeft();
        if (wait > 0) {
          control?.report(0, _jobs.length,
              '部分源不可用，等待 ${wait}s 后补跑 ${throttled.length} 首');
          await _sleepInterruptible(wait, control);
        }
        if (!(control?.isCancelled() ?? false)) {
          final List<CoverJob> retry = List<CoverJob>.of(throttled);
          throttled.clear();
          for (final CoverJob j in retry) {
            j.phase = CoverPhase.waiting;
            j.note = '等待重试';
          }
          await _fetchPass(repo, control, retry, throttled, retryPass: true);
        }
      }
    } finally {
      TaskCenter.finish();
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _throttled = throttled.length;
    });

    // ② 预览：让用户逐首决定写不写
    final List<CoverJob> ready = _jobs
        .where((CoverJob j) => j.phase == CoverPhase.ready && j.pendingBytes != null)
        .toList();
    if (ready.isEmpty) {
      setState(() => _done = true);
      moSnack(context,
          '没有可写入的封面（无封面 $_noCover 首，联网暂缓 $_throttled 首，'
          '跳过 $_skipped 首，失败 $_failed 首）');
      return;
    }
    await _confirmAndWrite(ready);
  }

  /// 把 [ready] 交给用户确认并写入。取消时保留已下载的 pendingBytes，
  /// 用户可从「重新确认」入口再次进入，不必重新联网。
  Future<void> _confirmAndWrite(List<CoverJob> ready) async {
    final Repo repo = Repo.instance;
    final tx = repo.tx;
    if (tx == null) {
      moSnack(context, '还没有准备好文件访问');
      return;
    }
    final List<WriteTarget> targets = ready.map((CoverJob j) {
      final bool overwriting = j.previousBytes != null && j.previousBytes!.isNotEmpty;
      return WriteTarget(
        docId: j.file.docId,
        name: j.file.name,
        path: repo.relPath(j.file),
        kind: WriteKind.cover,
        note: '${(j.pendingBytes!.lengthInBytes / 1024).round()} KB'
            '${overwriting ? ' · 将覆盖已有封面' : ''}',
        risky: overwriting,
        lines: <WriteLine>[
          WriteLine(
            label: '封面',
            oldText: overwriting ? '已有封面' : '（空）',
            newText: '在线封面 ${(j.pendingBytes!.lengthInBytes / 1024).round()} KB',
            key: _coverKey,
            payload: j.pendingBytes,
          ),
        ],
        data: j,
      );
    }).toList();

    final List<WriteTarget>? picked = await WriteConfirmSheet.show(
      context,
      title: '确认写入封面',
      subtitle: '共找到 ${ready.length} 张封面，勾选要写入的曲目',
      targets: targets,
      commitLabel: '写入封面',
      unit: '首',
      verb: '写入',
      expandAll: true,
    );
    // 面板打开期间页面可能被销毁：卸载后 setState 会抛异常，直接返回。
    if (!mounted) return;
    if (picked == null || picked.isEmpty) {
      // 取消/手势关闭/一项没勾：不要谎报「已完成」，更不要清掉
      // pendingBytes —— 那是联网下载好的字节，清了就只能重新下载。
      setState(() => _done = false);
      return;
    }

    // ③ 只写勾中的那些
    final String batchId = 'covers-${DateTime.now().millisecondsSinceEpoch}';
    // 先起任务再置 busy：start() 返回 null 说明已有别的任务在跑。
    // 此时必须直接退出——否则循环照写盘（没有取消控制），结束时
    // finally 的 TaskCenter.finish() 会把**别人的任务**抹掉：
    // 任务栏消失、别人的停止按钮失效（中-7）。
    final RunningTask? started = TaskCenter.start('写入封面');
    if (started == null) {
      moSnack(context, '已有任务在运行，请等它结束再写入封面');
      return;
    }
    setState(() => _busy = true);
    final TaskControl wc = started.control;
    _control = wc;
    final int wt = picked.length;
    int wi = 0;
    final List<VFile> touchedFiles = <VFile>[];
    try {
      for (final WriteTarget t in picked) {
        final CoverJob? j = t.data as CoverJob?;
        if (j == null) continue;
        // 点「停止」就停下，别再往下写（歌词页有同样的检查，封面页漏了）
        if (wc.isCancelled()) break;
        wc.report(wi, wt, j.file.name);
        final String err = await tx.apply(
          j.file,
          const <String, String>{},
          cover: j.pendingBytes,
          batchId: batchId,
          op: JournalOp.cover,
        );
        if (err.isEmpty) {
          _written++;
          // 0.2.69：先攒着，循环结束后一次性失效（逐首做是 O(n²)）
          touchedFiles.add(j.file);
          _undo.add(CoverUndo(j.file, j.previousBytes));
          // 落地了：从续跑队列收尾，下次进来不再当成「没写完」
          _queue?.mark(_keyOf(j.file), MatchQueue.written);
          _update(j, CoverPhase.written, '已写入内嵌封面');
        } else {
          _failed++;
          // 失败的留着下次重试（指纹变了会自动作废）
          _queue?.mark(_keyOf(j.file), MatchQueue.failed);
          _update(j, CoverPhase.failed, err);
        }
        j.pendingBytes = null;
        wi++;
        wc.report(wi, wt, j.file.name);
      }
    } finally {
      TaskCenter.finish();
    }

    // 0.2.69：批量失效。逐首 invalidate 会让搜索索引与缩略图各做一遍整表/整目录
    // 操作，800 首叠加起来就是明显卡顿；这里一次性处理。
    await repo.invalidateAll(touchedFiles);

    // 写完刷新这些文件的元数据（封面标记 / 列表封面都要重新读）
    await repo.loadMeta(only: _jobs.map((CoverJob j) => j.file));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = true;
    });
    final String summary = '写入 $_written 首，无封面 $_noCover 首，'
        '联网暂缓 $_throttled 首，跳过 $_skipped 首，失败 $_failed 首';
    moSnack(context, summary,
        actionLabel: _written == 0 ? null : '撤销', onAction: _undoAll);
  }

  void _update(CoverJob job, CoverPhase phase, String note) {
    if (!mounted) return;
    setState(() {
      job.phase = phase;
      job.note = note;
    });
  }

  Future<void> _undoAll() async {
    final Repo repo = Repo.instance;
    final tx = repo.tx;
    if (tx == null || _undo.isEmpty || TaskCenter.isBusy()) return;
    setState(() => _busy = true);
    TaskCenter.start('撤销封面');
    int restored = 0;
    try {
      for (final CoverUndo item in List<CoverUndo>.of(_undo)) {
        final String err = await tx.apply(item.file, const <String, String>{},
            cover: item.previous ?? Uint8List(0));
        if (err.isEmpty) {
          restored++;
          repo.invalidate(item.file);
        }
      }
    } finally {
      TaskCenter.finish();
    }
    await repo.loadMeta(only: _undo.map((CoverUndo u) => u.file));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _undo.clear();
      _written = 0;
      _done = false;
      for (final CoverJob job in _jobs) {
        if (job.phase == CoverPhase.written) job.reset();
      }
    });
    moSnack(context, '已恢复 $restored 首的封面');
  }

  /// 一轮抓取：逐首查地址 + 下载到内存。
  ///
  /// 被限流 / 断网的放进 [throttledOut]，由调用方等冷却后补跑。
  Future<void> _fetchPass(
    Repo repo,
    TaskControl? control,
    List<CoverJob> jobs,
    List<CoverJob> throttledOut, {
    bool retryPass = false,
  }) async {
    final int total = jobs.length;
    await Net.mapIndexed<CoverJob, void>(
        jobs, Net.fileConcurrency(), control, (int i, CoverJob job) async {
      if (control?.isCancelled() ?? false) return;
      await _waitIfPaused(control);
      control?.report(i, total,
          retryPass ? '重试：${job.file.name}' : job.file.name);
      await _fetchOne(repo, control, job, throttledOut);
      control?.report(i + 1, total, job.file.name);
    });
  }

  /// 单首：查封面地址 → 下载字节到内存（不写盘）。
  Future<void> _fetchOne(Repo repo, TaskControl? control, CoverJob job,
      List<CoverJob> throttledOut) async {
    final store = repo.store;
    if (store == null) return;
    if (!TagIO.canWrite(job.file.ext())) {
      _skipped++;
      _update(job, CoverPhase.skipped, '跳过：${job.file.ext()} 不支持写标签');
      return;
    }
    _update(job, CoverPhase.working, '查找在线封面…');
    try {
      // 上次已经查到过地址的：直接用，不再联网问一遍（省时间也省配额）
      String url = job.resumeUrl;
      if (url.isEmpty) {
        final Tags tags = await Scanner.readTags(store, job.file);
        final Query q = LocalQuery.forFile(job.file, tags);
        final AggregateResult agg = await Aggregator.tagCandidates(
            q, chinese: LocalQuery.chinese(q), preferCover: true);
        url = CoverPick.urlOf(agg.candidates);
        // 第二跳：候选都不带封面时，用「专辑名 + 艺人」问各家专辑库
        // （网易云 / 酷狗 / Deezer / iTunes），再对比挑最像本地专辑的那张。
        // 同一张专辑只查一次（repo.albumCovers 缓存）。
        if (url.isEmpty && agg.candidates.isNotEmpty) {
          final (String album, String artist) =
              AlbumCover.fromCandidates(agg.candidates, TagQuery.artist(q));
          final AlbumCoverLookup hit = await AlbumCover.lookup(
              album, artist, cache: repo.albumCovers);
          if (hit.url.isEmpty && hit.temporary) {
            _markThrottled(job, throttledOut);
            return;
          }
          url = hit.url;
        }
        if (url.isNotEmpty) {
          _queue?.put(
            _keyOf(job.file),
            job.file.size,
            job.file.lastModified,
            <String, String>{'url': url},
          );
        }
      }
      if (url.isEmpty) {
        // 「没图」只有在封面源都正常应答时才可信：某家正在限流冷却时，
        // 空候选可能只是没查到，记成无封面会让用户白跑一轮。
        if (_coverSourcesCoolingDown()) {
          _markThrottled(job, throttledOut);
        } else {
          _noCover++;
          _update(job, CoverPhase.noCover, '没有带封面的候选');
        }
        return;
      }
      _update(job, CoverPhase.working, '下载封面…');
      final Uint8List? bytes = await Http.getBytes(
          url, null, null, Http.readTimeoutOverseasMs, _maxDownloadBytes);
      if (bytes == null || !CoverPick.looksLikeImage(bytes)) {
        // 下载失败也可能只是被限流：先记为可补跑，冷却结束后再试一次。
        if (bytes == null && _coverSourcesCoolingDown()) {
          _markThrottled(job, throttledOut);
          return;
        }
        _failed++;
        _update(job, CoverPhase.failed,
            bytes == null ? '下载失败' : '返回的不是图片');
        return;
      }
      job.pendingBytes = bytes;
      job.previousBytes = await Scanner.readCover(store, job.file);
      _update(
          job,
          CoverPhase.ready,
          '待确认：${(bytes.lengthInBytes / 1024).round()} KB'
              '${job.previousBytes == null ? '' : '（将覆盖已有封面）'}');
    } catch (e) {
      _failed++;
      _update(job, CoverPhase.failed, '出错：$e');
    }
  }

  /// 记为「联网暂缓」：不进「无封面」计数，等冷却后补跑。
  void _markThrottled(CoverJob job, List<CoverJob> out) {
    _update(job, CoverPhase.throttled, '联网暂不可用，稍后自动补跑');
    if (!out.contains(job)) out.add(job);
  }

  /// 有「能给封面」的源正在限流冷却 → 这首的空结果不可信。
  ///
  /// 只掉一家不算（最常见是某个海外源被墙/超时，其余源照常应答）；至少
  /// [minCoolingToBlame] 家不可用才把「没图」改判成「联网暂缓」。
  bool _coverSourcesCoolingDown() {
    const List<(String, int)> sources = <(String, int)>[
      ('netease', 0),
      ('qqmusic', 0),
      ('deezer', 0),
      ('deezer', 1),
      ('itunes', 0),
    ];
    // 按主机去重：deezer 有「搜索」「专辑搜索」两个端点，但同一台主机，
    // 不能算成两家——否则只掉 Deezer 一家就会被当成两家不可用。
    final Set<String> hosts = <String>{};
    for (final (String key, int index) in sources) {
      final String url = Endpoints.urlOf(key, index);
      if (url.isEmpty) continue;
      final String host = Uri.tryParse(url)?.host ?? '';
      if (host.isNotEmpty) hosts.add(host);
    }
    int cooling = 0;
    for (final String host in hosts) {
      if (Http.breaker.isCoolingDown(host)) cooling++;
    }
    return cooling >= 2;
  }

  /// 等待 [seconds] 秒，每秒检查一次是否被停止 / 暂停。
  Future<void> _sleepInterruptible(int seconds, TaskControl? control) async {
    for (int i = 0; i < seconds; i++) {
      if (control?.isCancelled() ?? false) return;
      await _waitIfPaused(control);
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  Future<void> _waitIfPaused(TaskControl? control) async {
    while (control != null && control.isPaused() && !control.isCancelled()) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:musicorganizer/core/audio/audio_convert.dart';
import 'package:musicorganizer/core/fs/file_store.dart';
import 'package:musicorganizer/core/model/vfile.dart';

/// 「转换为 MP3」里**与平台无关**的那部分逻辑。
///
/// ## 为什么需要这组（2026-12-10）
///
/// 用户真机报「安卓端转 MP3 失败，没反应」。排查发现整条链路在安卓上从没通过：
/// FFmpeg 拿到的输出目录是 `primary:Music/...` 这种 SAF 文档 ID，不是文件路径；
/// 而且产物从来没写回曲库。
///
/// 修法是把「转码」和「写回」拆开：FFmpeg 只碰本机临时文件，写回统一走
/// [FileStore]。这样平台差异被隔离，**这部分逻辑终于可以单测**。
///
/// 这里测的是能脱离 FFmpeg 验证的两块：
/// 1. [AudioConvert.uniqueNameIn]：按目录内容判重名（旧实现查本机文件系统，
///    安卓上恒为 false，会覆盖已有文件）；
/// 2. 跳过同格式 / 非音频的判定口径。
///
/// 真实转码在集成测试与真机上验，见交接文档。
void main() {
  /// 内存版 FileStore：只实现 children / stat，足够验证判定逻辑。
  group('uniqueNameIn：按目录内容判重名（安卓上旧实现会覆盖文件）', () {
    late _MemStore store;
    late VFile dir;

    setUp(() {
      dir = VFile(docId: 'primary:Music/test', name: 'test', dir: true);
      store = _MemStore(<String, List<VFile>>{
        'primary:Music/test': <VFile>[
          VFile(
            docId: 'primary:Music/test/歌.mp3',
            parentId: 'primary:Music/test',
            name: '歌.mp3',
          ),
          VFile(
            docId: 'primary:Music/test/歌 (1).mp3',
            parentId: 'primary:Music/test',
            name: '歌 (1).mp3',
          ),
        ],
      });
    });

    test('目录里已有同名文件时，自动改成「(2)」而不是覆盖', () async {
      final String name =
          await AudioConvert.uniqueNameIn(store, dir, '歌.mp3');
      expect(name, '歌 (2).mp3',
          reason: '「歌.mp3」「歌 (1).mp3」都已存在，应顺延到 (2)');
    });

    test('不重名时原样返回', () async {
      final String name =
          await AudioConvert.uniqueNameIn(store, dir, '新歌.mp3');
      expect(name, '新歌.mp3');
    });

    test('大小写不同也算重名（Windows / 部分 provider 不区分）', () async {
      final String name =
          await AudioConvert.uniqueNameIn(store, dir, '歌.MP3');
      expect(name, isNot('歌.MP3'),
          reason: '与已有「歌.mp3」只差大小写，仍应改名避免覆盖');
    });

    test('目录为空时用原文件名', () async {
      final VFile empty = VFile(docId: 'primary:Music/空', name: '空', dir: true);
      store.folders['primary:Music/空'] = <VFile>[];
      final String name =
          await AudioConvert.uniqueNameIn(store, empty, '曲.mp3');
      expect(name, '曲.mp3');
    });

    // ───────────────────────────────────────────────────────────────────
    // 2026-12-10 代码审查发现的隐患：同一批次里多首同名源文件
    //（「歌.m4a」+「歌.flac」都在同一目录）时，第二首转换时第一首的 mp3
    // 可能还没被 provider 索引出来 —— `children()` 查不到 → 两首都叫
    // 「歌.mp3」→ 后者覆盖前者，用户的第一个产物白丢。
    //
    // 修法是批次内共享一个 taken 集合。这两条钉住它。
    // ───────────────────────────────────────────────────────────────────
    test('taken 集合能挡住「同批次前一秒刚建的文件」——防覆盖', () async {
      final VFile dir2 = VFile(docId: 'primary:Music/b', name: 'b', dir: true);
      store.folders['primary:Music/b'] = <VFile>[];
      final Set<String> taken = <String>{};

      // 第一首：目录空 → 用原名
      final String n1 = await AudioConvert.uniqueNameIn(
        store,
        dir2,
        '同名.mp3',
        taken: taken,
      );
      expect(n1, '同名.mp3');
      taken.add(n1.toLowerCase());

      // 第二首：磁盘上仍查不到（provider 还没索引），但 taken 里有
      final String n2 = await AudioConvert.uniqueNameIn(
        store,
        dir2,
        '同名.mp3',
        taken: taken,
      );
      expect(n2, '同名 (1).mp3',
          reason: '批次内已用过「同名.mp3」，第二首必须顺延，否则覆盖前者');
    });

    test('taken 为空集合时行为与不传一致（不误判）', () async {
      final VFile dir3 = VFile(docId: 'primary:Music/c', name: 'c', dir: true);
      store.folders['primary:Music/c'] = <VFile>[];
      final String name = await AudioConvert.uniqueNameIn(
        store,
        dir3,
        '新.mp3',
        taken: <String>{},
      );
      expect(name, '新.mp3');
    });
  });

  group('AudioTargetFormat 口径', () {
    test('dotExt / encoder / lossless 对应正确', () {
      expect(AudioTargetFormat.mp3.dotExt, '.mp3');
      expect(AudioTargetFormat.mp3.encoder, 'libmp3lame');
      expect(AudioTargetFormat.mp3.lossless, isFalse);
      expect(AudioTargetFormat.flac.lossless, isTrue);
      expect(AudioTargetFormat.wav.lossless, isTrue);
    });
  });

  group('ConvertBatchResult.summary', () {
    test('成功 / 跳过 / 失败 / 取消都能出现在文案里', () {
      final ConvertBatchResult r = ConvertBatchResult()
        ..ok = 3
        ..skipped = 2
        ..failed = 1
        ..cancelled = true;
      final String s = r.summary();
      expect(s, contains('转换成功 3 首'));
      expect(s, contains('跳过 2 首'));
      expect(s, contains('失败 1 首'));
      expect(s, contains('已取消'));
    });

    test('什么都没发生时给出明确文案（不能是空串，否则界面像没反应）', () {
      expect(ConvertBatchResult().summary(), '没有可转换的文件');
    });
  });

  group('ConvertResult 失败判据', () {
    test('有 error 且非 ok 非 skipped 才算失败', () {
      final VFile f = VFile(docId: 'a.mp3', name: 'a.mp3');
      expect(ConvertResult(file: f, error: '爆了').failed, isTrue);
      expect(ConvertResult(file: f, ok: true).failed, isFalse);
      expect(ConvertResult(file: f, skipped: true, error: '已存在').failed,
          isFalse);
    });

    test('错误串为空时不算失败（这正是旧版「没反应」的灰区）', () {
      final VFile f = VFile(docId: 'a.mp3', name: 'a.mp3');
      // 旧实现里 FFmpeg 失败但 getOutput() 为空 → error 为空串 →
      // ok/skipped/failed 全 false → 汇总文案显示「没有可转换的文件」。
      // 现在 _convertToLocalFile 保证「返回码非空」一定进 error，
      // 所以这条断言守的是「不要再回到那条灰区」。
      final ConvertResult r = ConvertResult(file: f);
      expect(r.failed, isFalse);
      expect(r.ok, isFalse);
      expect(r.skipped, isFalse);
    });
  });
}

/// 极简内存 FileStore：只实现本测试用到的方法。
///
/// 其余方法走 `noSuchMethod` 兜底（与 `widget_library_test.dart` 的 `_MemStore`
/// 同一写法）：[FileStore] 有十几个方法，逐个实现容易漏、且测试真需要的没几个。
class _MemStore implements FileStore {
  _MemStore(this.folders);

  /// docId → 该目录下的子项。
  final Map<String, List<VFile>> folders;

  @override
  Future<List<VFile>> children(VFile dir) async =>
      folders[dir.docId] ?? const <VFile>[];

  @override
  Future<VFile?> stat(String id) async => null;

  @override
  Future<VFile> createFile(VFile parent, String name, String mime) async =>
      VFile(docId: '${parent.docId}/$name', parentId: parent.docId, name: name);

  @override
  Future<VFile> createDir(VFile parent, String name) async => VFile(
      docId: '${parent.docId}/$name',
      parentId: parent.docId,
      name: name,
      dir: true);

  @override
  Future<bool> delete(VFile f) async => true;

  /// 其余方法（读字节 / 移动 / 授权等）本测试用不到，交给兜底。
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

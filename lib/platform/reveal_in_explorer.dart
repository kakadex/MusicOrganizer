import 'package:flutter/services.dart';

/// 在资源管理器中定位并选中一个文件（Windows）。
///
/// ## 为什么不用 `explorer.exe /select,<路径>`
///
/// 这是 Windows 上流传最广的写法，但 **2026-11-30 在本机实测证伪**：
///
/// | 写法 | 实测结果 |
/// |---|---|
/// | `explorer /select,<路径>`（连写） | 只打开目录，高亮停在首项 |
/// | `explorer /select, <路径>`（逗号后加空格） | 同上 |
/// | `cmd /c start explorer /select,"<路径>"` | 同上 |
/// | `SHOpenFolderAndSelectItems`（shell32） | **正确选中目标文件** |
///
/// 原因：本机存在存活的 explorer 实例时，新起的 `explorer.exe` 会把请求
/// 转交给已有进程后**自己立刻退出**，命令行参数在这条转交路径上被吞掉。
/// 而且它的退出码恒为 1（成功也是 1），**无法用来判断成败**。
///
/// `SHOpenFolderAndSelectItems` 走 shell 的 IDL 接口，不经命令行解析，
/// 实测能正确选中，且返回 `S_OK` 可判定。所以原生侧走这条路。
///
/// ## 平台
///
/// 只有 Windows runner 实现了这个方法。安卓 / macOS 调用会抛
/// [MissingPluginException]，这里统一吞掉并返回 false——右键菜单项本身
/// 也只在桌面出现，安卓根本不会走到。
abstract final class RevealInExplorer {
  static const MethodChannel _ch =
      MethodChannel('com.dsh.musicorganizer/appearance');

  /// 定位 [path] 所在目录并选中它；true = 已拉起。
  ///
  /// [path] 必须是绝对路径（桌面端 docId 就是路径）。
  static Future<bool> reveal(String path) async {
    if (path.isEmpty) return false;
    try {
      final bool? ok = await _ch.invokeMethod<bool>(
        'revealInExplorer',
        <String, Object?>{'path': path},
      );
      return ok == true;
    } on MissingPluginException {
      // 安卓 / macOS：没有这个方法，静默失败。
      return false;
    } on PlatformException {
      // 路径不存在、shell 拒绝：不该让界面崩，返回 false 由调用方提示。
      return false;
    }
  }
}

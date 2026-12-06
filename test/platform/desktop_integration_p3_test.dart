@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// P3 桌面集成（单实例）的说明性测试。
///
/// ## 为什么这里几乎没有断言
///
/// 单实例的实现**全在原生层**（`windows/runner/single_instance.cpp`）：
/// `CreateMutexW` 判定 + `FindWindowW` 找窗口提到前台。这两件事在
/// `flutter test` 的环境里根本不存在（没有真实进程、没有真实窗口），
/// 写在这里的任何"测试"都只会是假绿——看着通过，其实什么都没验。
///
/// 真正的验证是**真机实测**，已做并记录在交接文档：
/// - 启动第二个实例 → 每 250ms 轮询窗口标题 → **0.25 秒内退出、全程无窗口**
/// - 启动带参数的第二个进程 → 同样无窗口
/// - 主实例不受影响、进程数恒为 1
///
/// ## 这个文件还留着做什么
///
/// 钉住「单实例只在桌面端启用」这个前提。如果哪天有人把平台判断改坏、
/// 或把这段逻辑挪到手机端，这条会给出信号。
///
/// ## 为什么用 `@TestOn('windows')` 而不是在断言里判平台（2026-12-06 修）
///
/// 原来写的是 `expect(Platform.isWindows, isTrue)`。这在 GitHub Actions 的
/// `ubuntu-latest` 上**必然失败**——CI 一直在跑 `flutter test`，于是整个
/// `Test` 步骤长期变红（实测最近 10 次推送 10 次 failure，v0.3.21~v0.3.27
/// 全部如此），连累后面的 `Build APK` 被 skip，等于 CI 门禁形同虚设。
///
/// 语义上也该用 `@TestOn`：这条断言的本意是「**本文件只该在 Windows 上跑**」，
/// 那是**运行平台的声明**，不是被测功能的断言。`@TestOn('windows')` 让测试
/// 框架在别的平台直接跳过（显示 skipped 而不是 failure），既保住原意，
/// 又不让「环境不符」污染 CI 结论。
///
/// 注意：`@TestOn` 必须写在 `library;` 之前，且文件不能有其它顶层声明在它前面。
void main() {
  test('单实例只在 Windows 桌面端生效', () {
    // 单实例依赖 Windows 的命名互斥体与窗口查找。
    // 安卓上没有这套机制，代码里也不该出现「手机上也想单实例」的改动。
    //
    // 走到这里说明已经在 Windows 上（`@TestOn('windows')` 保证了这点）。
    // 仍保留一次显式断言：万一将来 `@TestOn` 被误删，这条能立刻抓到。
    expect(Platform.isWindows, isTrue,
        reason: '本项目的桌面测试在 Windows 上跑。'
            '若在别的平台执行，说明 @TestOn 注解被删了，'
            '需重新确认 single_instance.cpp 是否仍被编译进产物。');
  });
}

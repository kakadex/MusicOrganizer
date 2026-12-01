// 单实例：保证同一时刻只有一个应用窗口。
//
// ## 为什么在原生层做（2026-12-02 用户实测后重做）
//
// 第一版用 `windows_single_instance` 包在 Dart 里判定，用户实测反馈：
// 「第二个窗口出来大概 2 秒又消失了」。
//
// 根因是**层次错了**：Flutter 的原生窗口在 `wWinMain` 里就被创建并显示，
// 而 Dart 的 `main()` 要等引擎起来才跑。等 Dart 判定出「已有实例」再
// `exit(0)`，窗口早已闪在屏幕上 —— 用户看到的就是「闪一下消失」。
//
// 正确做法：在**创建窗口之前**判定。命中已有实例就直接返回，窗口根本不会
// 被创建，用户看不到任何闪烁。
//
// ## 机制
//
// 1. `CreateMutexW` 建一个命名互斥体；`ERROR_ALREADY_EXISTS` 即「已有实例」。
// 2. 已有实例时，按窗口类名找到那个窗口，`SetForegroundWindow` 提到前台。
//
// 用互斥体而不是「找窗口来判断」：窗口创建到显示之间有短暂的空窗期，
// 那段时间里找窗口会找不到，两个实例就都起来了。互斥体在进程启动的瞬间
// 就有效，没有这个窗口期。
//
// ## 为什么还要找窗口
//
// 用户点第二次图标，期望的是「那个窗口跳出来」，而不是「什么都没发生」。
// 提到前台要处理 Windows 的前台锁定规则（见 `BringToFront` 的注释）。

#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

namespace single_instance {

// 判定并获取单实例锁。
//
// 返回 true  = 本进程是唯一实例，继续启动（调用方负责在退出前调 Release）。
// 返回 false = 已有实例在跑；本函数已把那个窗口提到前台，调用方应**立刻返回**，
//              不要创建窗口。
//
// 只在 Windows 有意义；本文件整体是 Windows 专用的。
bool Acquire();

// 释放单实例锁（进程退出前调用）。
void Release();

}  // namespace single_instance

#endif  // RUNNER_SINGLE_INSTANCE_H_

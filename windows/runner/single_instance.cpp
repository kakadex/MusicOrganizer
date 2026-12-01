// 单实例实现。设计说明见 single_instance.h。

#include "single_instance.h"

#include <windows.h>

namespace {

// 互斥体名。带上产品前缀，避免与别的程序撞名。
constexpr wchar_t kMutexName[] =
    L"Local\\DSH.MusicOrganizer.Desktop.SingleInstance";

// Flutter 生成的原生窗口类名（见 win32_window.cpp 的 kWindowClassName）。
// 用它来找「已有的那个窗口」。
constexpr wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

// 应用窗口标题（与 main.cpp 里 window.Create 的第一个参数一致）。
constexpr wchar_t kWindowTitle[] = L"MusicOrganizer";

HANDLE g_mutex = nullptr;

// 把已有窗口提到前台。
//
// Windows 有「前台锁定」规则：后台进程不能随便抢焦点，直接调
// SetForegroundWindow 常常只是让任务栏图标闪一下、窗口不上来。
//
// 这里用两步绕过（都是公开 API，不是 hack）：
// 1. 窗口最小化时先 ShowWindow(SW_RESTORE)；
// 2. SetForegroundWindow 之后再用 BringWindowToTop 兜底。
//
// 拿不到前台时不强求：至少把窗口恢复出来，用户能看到它。
void BringToFront(HWND hwnd) {
  if (hwnd == nullptr || !::IsWindow(hwnd)) return;

  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  }

  // AttachThreadInput 让本线程获得目标窗口输入队列的控制权，
  // 这是绕过前台锁定的标准做法。
  const DWORD foreground_thread =
      ::GetWindowThreadProcessId(::GetForegroundWindow(), nullptr);
  const DWORD this_thread = ::GetCurrentThreadId();
  const bool attached =
      foreground_thread != 0 && foreground_thread != this_thread &&
      ::AttachThreadInput(this_thread, foreground_thread, TRUE) != FALSE;

  ::SetForegroundWindow(hwnd);
  ::BringWindowToTop(hwnd);

  if (attached) {
    ::AttachThreadInput(this_thread, foreground_thread, FALSE);
  }
}

// 找到已有的应用窗口。找不到返回 nullptr。
HWND FindExistingWindow() {
  // 先按「类名 + 标题」精确找，最可靠。
  HWND hwnd = ::FindWindowW(kWindowClassName, kWindowTitle);
  if (hwnd != nullptr) return hwnd;

  // 退一步：只按类名找（万一以后改了标题，单实例仍然要能提到前台）。
  return ::FindWindowW(kWindowClassName, nullptr);
}

}  // namespace

namespace single_instance {

bool Acquire() {
  if (g_mutex != nullptr) return true;

  g_mutex = ::CreateMutexW(nullptr, TRUE, kMutexName);
  if (g_mutex == nullptr) {
    // 建不出互斥体（极端情况：句柄耗尽）。这时**放行**而不是拦下：
    // 让用户能用程序，比「什么都开不了」好。
    return true;
  }

  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    // 已有实例：把它的窗口提上来，然后告诉调用方别再创建窗口。
    BringToFront(FindExistingWindow());
    ::CloseHandle(g_mutex);
    g_mutex = nullptr;
    return false;
  }

  return true;
}

void Release() {
  if (g_mutex == nullptr) return;
  ::ReleaseMutex(g_mutex);
  ::CloseHandle(g_mutex);
  g_mutex = nullptr;
}

}  // namespace single_instance

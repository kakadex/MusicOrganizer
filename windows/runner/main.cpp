#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "single_instance.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // 单实例（P3，2026-12-02）：**必须在创建窗口之前**判定。
  //
  // 第一版把这个判定放在 Dart 的 main() 里，用户实测「第二个窗口出来大概
  // 2 秒又消失了」—— 因为窗口在这里就已经被创建并显示，等 Dart 判定完再
  // 退出，窗口早已闪在屏幕上。放在这里，命中已有实例就直接 return，
  // 窗口根本不会被创建，看不到任何闪烁。
  //
  // Acquire() 命中已有实例时已经顺手把那个窗口提到前台了。
  if (!single_instance::Acquire()) {
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"MusicOrganizer", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  single_instance::Release();
  ::CoUninitialize();
  return EXIT_SUCCESS;
}

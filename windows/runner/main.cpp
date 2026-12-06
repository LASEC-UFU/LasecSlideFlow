#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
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

  // WebView2 keeps its data next to the executable by default. Installed
  // under Program Files that folder is read-only for normal users (PowerPoint
  // starts this viewer as one), so web slides could not start and stayed
  // black. Use the user's profile instead, unless already configured.
  if (::GetEnvironmentVariableW(L"WEBVIEW2_USER_DATA_FOLDER", nullptr, 0) == 0) {
    wchar_t local[MAX_PATH];
    DWORD length = ::GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
    if (length > 0 && length < MAX_PATH) {
      std::wstring folder = std::wstring(local) + L"\\LasecSlideFlow";
      ::CreateDirectoryW(folder.c_str(), nullptr);
      folder += L"\\WebView2";
      ::CreateDirectoryW(folder.c_str(), nullptr);
      ::SetEnvironmentVariableW(L"WEBVIEW2_USER_DATA_FOLDER", folder.c_str());
    }
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  HWND quiz_parent = nullptr;
  for (size_t i = 0; i + 1 < command_line_arguments.size(); ++i) {
    if (command_line_arguments[i] == "--quiz-parent") {
      try {
        quiz_parent = reinterpret_cast<HWND>(
            static_cast<uintptr_t>(std::stoull(command_line_arguments[i + 1])));
      } catch (...) {
        return EXIT_FAILURE;
      }
      if (!::IsWindow(quiz_parent)) return EXIT_FAILURE;
    }
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, quiz_parent);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"LasecSlideFlow", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}

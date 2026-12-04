#include "flutter_window.h"

#include <optional>

#include <memory>

#include <flutter/plugin_registrar.h>
#include <flutter/plugin_registrar_windows.h>

#include "dashboard_core_ipc.h"
#include "desktop_multi_window/desktop_multi_window_plugin.h"
#include "flutter/generated_plugin_registrant.h"
#include "flutter_inappwebview_windows/flutter_inappwebview_windows_plugin_c_api.h"
#include "screen_retriever_windows/screen_retriever_windows_plugin_c_api.h"
#include "window_manager/window_manager_plugin.h"

namespace {

void RegisterDashboardCoreIpc(flutter::FlutterEngine* engine) {
  auto* registrar_ref = engine->GetRegistrarForPlugin("DashboardCoreIpc");
  auto* registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar_ref);
  registrar->AddPlugin(
      std::make_unique<DashboardCoreIpc>(engine->messenger()));
}

void RegisterPublicWindowPlugins(flutter::FlutterEngine* engine) {
  auto* registry = static_cast<flutter::PluginRegistry*>(engine);
  // The audience engine uses only these host integrations. Avoid registering
  // editor-only plugins (secure storage and URL launcher) in this secondary
  // engine; they do not participate in presentation playback.
  DesktopMultiWindowPluginRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("DesktopMultiWindowPlugin"));
  FlutterInappwebviewWindowsPluginCApiRegisterWithRegistrar(
      registry->GetRegistrarForPlugin(
          "FlutterInappwebviewWindowsPluginCApi"));
  ScreenRetrieverWindowsPluginCApiRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("ScreenRetrieverWindowsPluginCApi"));
  WindowManagerPluginRegisterWithRegistrar(
      registry->GetRegistrarForPlugin("WindowManagerPlugin"));
  RegisterDashboardCoreIpc(engine);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project, HWND parent)
    : project_(project), embedded_parent_(parent) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  if (embedded_parent_ != nullptr) {
    if (!::IsWindow(embedded_parent_)) return false;
    HWND handle = GetHandle();
    const LONG_PTR style = ::GetWindowLongPtr(handle, GWL_STYLE);
    ::SetWindowLongPtr(handle, GWL_STYLE,
        (style & ~(WS_OVERLAPPEDWINDOW | WS_POPUP)) | WS_CHILD | WS_CLIPSIBLINGS);
    ::SetLastError(0);
    if (::SetParent(handle, embedded_parent_) == nullptr && ::GetLastError() != 0) return false;
    // The Office host positions and reveals this window only after computing
    // the slide rectangle. Never flash a standalone Quiz over the editor.
    ::SetWindowPos(handle, nullptr, 0, 0, 1, 1,
        SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterDashboardCoreIpc(flutter_controller_->engine());
  DesktopMultiWindowSetWindowCreatedCallback([](void* controller) {
    auto* view_controller =
        reinterpret_cast<flutter::FlutterViewController*>(controller);
    if (view_controller == nullptr || view_controller->engine() == nullptr) {
      return;
    }
    auto* engine = view_controller->engine();
    RegisterPublicWindowPlugins(engine);
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (embedded_parent_ == nullptr) this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Embedded in PowerPoint (a child window of another process): answer mouse
  // activation here. Left to DefWindowProc it climbs to PowerPoint, which
  // answers "activate and eat" once focus is inside WebView2 (its own
  // process), so a click on an HTML or Flutter WASM slide was lost every
  // other time. MA_ACTIVATE still activates PowerPoint and keeps the click.
  if (embedded_parent_ != nullptr && message == WM_MOUSEACTIVATE) {
    return MA_ACTIVATE;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

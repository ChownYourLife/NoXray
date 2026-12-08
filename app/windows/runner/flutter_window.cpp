#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <string.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

// Marks a WM_COPYDATA that carries a noxray:// link ('NXLK').
constexpr ULONG_PTR kLinkMessage = 0x4E584C4B;

// The window class in win32_window.cpp.
constexpr const wchar_t kWindowClass[] = L"NOXRAY_WINDOW";

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             const std::string& link)
    : project_(project) {
  if (!link.empty()) pending_links_.push_back(link);
}

std::string FlutterWindow::FindLink(const std::vector<std::string>& arguments) {
  for (const auto& argument : arguments) {
    if (_strnicmp(argument.c_str(), "noxray://", 9) == 0) return argument;
  }
  return std::string();
}

bool FlutterWindow::SendToRunningWindow(const std::string& link) {
  HWND window = ::FindWindowW(kWindowClass, nullptr);
  if (!window) return false;
  // Lets the running NoXray bring its window to the front.
  DWORD process = 0;
  ::GetWindowThreadProcessId(window, &process);
  ::AllowSetForegroundWindow(process);
  COPYDATASTRUCT copy{kLinkMessage, static_cast<DWORD>(link.size()),
                      const_cast<char*>(link.data())};
  DWORD_PTR handled = 0;
  return ::SendMessageTimeoutW(window, WM_COPYDATA, 0,
                               reinterpret_cast<LPARAM>(&copy), SMTO_ABORTIFHUNG,
                               5000, &handled) != 0 &&
         handled != 0;
}

void FlutterWindow::OpenLink(const std::string& link) {
  if (!links_listening_ || !link_channel_) {
    pending_links_.push_back(link);
    return;
  }
  link_channel_->InvokeMethod("open",
                              std::make_unique<flutter::EncodableValue>(link));
}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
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

  link_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "noxray/link",
      &flutter::StandardMethodCodec::GetInstance());
  link_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "initial") return result->NotImplemented();
        flutter::EncodableList links(pending_links_.begin(), pending_links_.end());
        pending_links_.clear();
        links_listening_ = true;
        result->Success(flutter::EncodableValue(links));
      });
  // A NoXray started as administrator still takes links from the browser.
  ::ChangeWindowMessageFilterEx(GetHandle(), WM_COPYDATA, MSGFLT_ALLOW, nullptr);
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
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
    case WM_COPYDATA: {
      const auto* copy = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (copy && copy->dwData == kLinkMessage && copy->lpData && copy->cbData > 0) {
        OpenLink(std::string(static_cast<const char*>(copy->lpData), copy->cbData));
        return TRUE;
      }
      break;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

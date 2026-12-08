#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>
#include <vector>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // |link| is the noxray:// link NoXray was started with, or empty.
  FlutterWindow(const flutter::DartProject& project, const std::string& link);
  virtual ~FlutterWindow();

  // The first noxray:// link in |arguments|, or an empty string.
  static std::string FindLink(const std::vector<std::string>& arguments);

  // Hands |link| to a NoXray window that is already open. False when there is none.
  static bool SendToRunningWindow(const std::string& link);

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // The noxray/link channel (contract in lib/platform/app_links.dart).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> link_channel_;
  // Links that arrived before Dart asked for them.
  std::vector<std::string> pending_links_;
  bool links_listening_ = false;

  void OpenLink(const std::string& link);
};

#endif  // RUNNER_FLUTTER_WINDOW_H_

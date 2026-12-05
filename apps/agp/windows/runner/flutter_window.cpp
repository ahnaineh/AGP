#include "flutter_window.h"

#include <optional>

#include "audio_capture.h"
#include "capture_tray_win.h"
#include "flutter/generated_plugin_registrant.h"
#include "media_decode.h"
#include "provider_keyring.h"
#include "screen_privacy_win.h"
#include "visual_webview_win.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  // A second launch, possibly less elevated, asks this window to show.
  ::ChangeWindowMessageFilterEx(GetHandle(), ShowRunningWindowMessage(),
                                MSGFLT_ALLOW, nullptr);

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  // Hide the window from screen sharing before it is ever shown. Dart then
  // applies the saved setting before its first frame.
  RegisterScreenPrivacy(flutter_controller_->engine()->messenger());
  ProtectWindowFromCapture(GetHandle());
  RegisterProviderKeyring(flutter_controller_->engine()->messenger());
  RegisterAudioCapture(flutter_controller_->engine()->messenger(), GetHandle());
  RegisterCaptureTray(flutter_controller_->engine()->messenger(), GetHandle());
  RegisterMediaDecode(flutter_controller_->engine()->messenger(), GetHandle());
  RegisterVisualWebView(flutter_controller_->engine()->messenger(), GetHandle());
  RegisterPlugins(flutter_controller_->engine());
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
  ShutdownVisualWebView();
  ShutdownCaptureTray();
  ShutdownAudioCapture();
  ShutdownScreenPrivacy();
  ShutdownMediaDecode();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message != 0 && message == ShowRunningWindowMessage()) {
    ShowCaptureTrayMainWindow(hwnd);
    return 0;
  }

  LRESULT tray_result = 0;
  if (HandleCaptureTrayWindowMessage(hwnd, message, wparam, lparam,
                                     &tray_result)) {
    return tray_result;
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
    case kAudioCaptureMessage:
      DrainAudioCapture();
      return 0;
    case kMediaDecodeMessage:
      DrainMediaDecode();
      return 0;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

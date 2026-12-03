#ifndef RUNNER_VISUAL_WEBVIEW_WIN_H_
#define RUNNER_VISUAL_WEBVIEW_WIN_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Registers the sandboxed Edge WebView2 visual host method channel
// (`org.agp.notebook/visual_webview`). Call from FlutterWindow::OnCreate().
void RegisterVisualWebView(flutter::BinaryMessenger* messenger, HWND main_window);

// Closes all WebView2 controllers/windows, completes pending snapshots with
// null, and cleans up the temporary WebView2 user-data folder. Call from
// FlutterWindow::OnDestroy().
void ShutdownVisualWebView();

#endif  // RUNNER_VISUAL_WEBVIEW_WIN_H_

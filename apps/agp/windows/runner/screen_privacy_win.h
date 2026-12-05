#ifndef RUNNER_SCREEN_PRIVACY_WIN_H_
#define RUNNER_SCREEN_PRIVACY_WIN_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Registers the 'org.agp.notebook/screen_privacy' method channel. Dart calls
// `setHidden` with {hidden: bool} and `status`; both answer with
// {mode, hidden, windows, failures, build}. `mode` is "excludeFromCapture",
// "monitor" (Windows older than 10 2004 shows a black box instead) or "none".
// Call from FlutterWindow::OnCreate after the Flutter engine is created.
void RegisterScreenPrivacy(flutter::BinaryMessenger* messenger);

// Detaches the method channel. Call from FlutterWindow::OnDestroy.
void ShutdownScreenPrivacy();

// Adds a top-level Duo window to the set hidden from screen sharing and
// applies the current setting to it right away. Hiding is on until Dart says
// otherwise, so a window protected before its first frame never leaks.
// Safe to call more than once for the same window.
void ProtectWindowFromCapture(HWND hwnd);

#endif  // RUNNER_SCREEN_PRIVACY_WIN_H_

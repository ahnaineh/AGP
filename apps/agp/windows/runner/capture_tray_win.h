#ifndef RUNNER_CAPTURE_TRAY_WIN_H_
#define RUNNER_CAPTURE_TRAY_WIN_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Registers the 'org.agp.notebook/desktop_capture' method channel, Windows
// system tray icon, and theme-synced floating companion recording window.
// Call from FlutterWindow::OnCreate after the Flutter engine is created.
void RegisterCaptureTray(flutter::BinaryMessenger* messenger, HWND main_window);

// Removes the system tray icon, destroys the floating companion window, stops
// active timers, and detaches the method channel. Call from
// FlutterWindow::OnDestroy before tearing down the Flutter controller.
void ShutdownCaptureTray();

// Handles tray icon callbacks, tray menu WM_COMMAND actions, TaskbarCreated
// recovery, and WM_CLOSE hide-to-tray when recording or background keep-alive
// is active (unless prepareToExit or tray Quit was requested).
// Call in FlutterWindow::MessageHandler before HandleTopLevelWindowProc so
// WM_CLOSE hide-to-tray can intercept before Flutter initiates app exit.
// Returns true if the message was handled and writes the return value to
// |result| when non-null.
bool HandleCaptureTrayWindowMessage(HWND hwnd,
                                    UINT message,
                                    WPARAM wparam,
                                    LPARAM lparam,
                                    LRESULT* result);

// The message a second launch posts to ask the running window to show itself.
UINT ShowRunningWindowMessage();

// Shows the main window the way the tray's Open command does, which also
// clears the hidden-to-tray state.
void ShowCaptureTrayMainWindow(HWND hwnd);

#endif  // RUNNER_CAPTURE_TRAY_WIN_H_

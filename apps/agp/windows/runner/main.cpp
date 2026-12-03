#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <filesystem>
#include <fstream>
#include <optional>

#include "audio_capture.h"
#include "capture_tray_win.h"
#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kWindowTitle[] = L"AGP Meeting notebook";

constexpr wchar_t kMutexName[] = L"Local\\AGPMeetingNotebook.SingleInstance";

// Hands this launch to an AGP that is already running. Returns the exit
// code when this process should exit. Otherwise this process now owns
// |*mutex| and continues as the running AGP.
std::optional<int> HandOffToRunningInstance(HANDLE* mutex) {
  *mutex = ::CreateMutexW(nullptr, TRUE, kMutexName);
  DWORD error = ::GetLastError();
  if (*mutex != nullptr && error != ERROR_ALREADY_EXISTS) return std::nullopt;
  // An elevated AGP's mutex cannot be opened here, but that AGP is running.
  if (*mutex == nullptr && error != ERROR_ACCESS_DENIED) return std::nullopt;
  // The running AGP may still be creating its window, or closing it.
  HWND signalled = nullptr;
  ULONGLONG deadline = ::GetTickCount64() + 20'000;
  while (::GetTickCount64() < deadline) {
    if (*mutex == nullptr) {
      // The elevated owner may have exited since the last try.
      *mutex = ::CreateMutexW(nullptr, TRUE, kMutexName);
      error = ::GetLastError();
      if (*mutex != nullptr && error != ERROR_ALREADY_EXISTS) {
        return std::nullopt;
      }
    }
    if (signalled == nullptr) {
      if (HWND window = ::FindWindowW(kWindowClass, kWindowTitle)) {
        DWORD process = 0;
        ::GetWindowThreadProcessId(window, &process);
        ::AllowSetForegroundWindow(process);
        // Posting never waits on the other AGP's UI thread.
        if (::PostMessageW(window, ShowRunningWindowMessage(), 0, 0)) {
          signalled = window;
          deadline = ::GetTickCount64() + 20'000;
        }
      }
    }
    // A closing AGP may take the message and exit without showing itself.
    if (signalled != nullptr && ::IsWindowVisible(signalled)) {
      return EXIT_SUCCESS;
    }
    if (*mutex == nullptr) {
      ::Sleep(200);
      continue;
    }
    const DWORD wait = ::WaitForSingleObject(*mutex, 200);
    // The other AGP exited, so this launch opens the window itself.
    if (wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED) return std::nullopt;
  }
  return EXIT_FAILURE;
}

}  // namespace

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

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // CI check: open each default endpoint the way recording does and write
  // the channel result codes, without starting Flutter.
  if (command_line_arguments.size() == 2 &&
      command_line_arguments[0] == "--probe-audio-capture") {
    std::ofstream out(std::filesystem::u8path(command_line_arguments[1]));
    out << "microphone=" << ProbeAudioCapture(false) << "\n"
        << "playbackStream=" << ProbeAudioCapture(true) << "\n";
    ::CoUninitialize();
    return out ? EXIT_SUCCESS : EXIT_FAILURE;
  }

  // A second launch shows the running window instead of opening another.
  HANDLE instance_mutex = nullptr;
  if (auto exit_code = HandOffToRunningInstance(&instance_mutex)) {
    if (instance_mutex != nullptr) ::CloseHandle(instance_mutex);
    ::CoUninitialize();
    return *exit_code;
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(kWindowTitle, origin, size)) {
    ::ReleaseMutex(instance_mutex);
    ::CloseHandle(instance_mutex);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // The window is gone, so a new launch can open its own.
  ::ReleaseMutex(instance_mutex);
  ::CloseHandle(instance_mutex);
  ::CoUninitialize();
  return EXIT_SUCCESS;
}

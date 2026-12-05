#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "screen_privacy_win.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cstdint>
#include <memory>
#include <string>
#include <variant>
#include <vector>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using MethodCall = flutter::MethodCall<EncodableValue>;
using MethodResult = flutter::MethodResult<EncodableValue>;

constexpr char kChannelName[] = "org.agp.notebook/screen_privacy";

// Display affinities, defined numerically so older SDK headers still build.
constexpr DWORD kAffinityNone = 0x00000000;
constexpr DWORD kAffinityMonitor = 0x00000001;
constexpr DWORD kAffinityExcludeFromCapture = 0x00000011;

// WDA_EXCLUDEFROMCAPTURE needs Windows 10 version 2004 (build 19041).
// Earlier builds accept it but treat it as WDA_MONITOR, which shows a black
// box in the capture, so the build decides which one to ask for.
constexpr DWORD kExcludeFromCaptureBuild = 19041;

std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_channel;
std::vector<HWND> g_windows;
// Hidden until Dart sends the saved setting, so no window shows unprotected.
bool g_hidden = true;
DWORD g_mode = kAffinityNone;
int g_failures = 0;

DWORD WindowsBuild() {
  static const DWORD build = [] {
    using RtlGetVersionFn = LONG(WINAPI*)(PRTL_OSVERSIONINFOW);
    HMODULE ntdll = ::GetModuleHandleW(L"ntdll.dll");
    if (ntdll == nullptr) return DWORD{0};
    auto get_version = reinterpret_cast<RtlGetVersionFn>(
        ::GetProcAddress(ntdll, "RtlGetVersion"));
    if (get_version == nullptr) return DWORD{0};
    RTL_OSVERSIONINFOW info{};
    info.dwOSVersionInfoSize = sizeof(info);
    if (get_version(&info) != 0) return DWORD{0};
    return info.dwBuildNumber;
  }();
  return build;
}

bool SupportsExcludeFromCapture() {
  return WindowsBuild() >= kExcludeFromCaptureBuild;
}

// A window handle can outlive its window, and Windows may then reuse it.
bool IsOwnWindow(HWND hwnd) {
  if (hwnd == nullptr || ::IsWindow(hwnd) == FALSE) return false;
  DWORD process = 0;
  ::GetWindowThreadProcessId(hwnd, &process);
  return process == ::GetCurrentProcessId();
}

// Sets the affinity for the current setting. Writes what Windows accepted to
// |applied| and returns false when it refused every option.
bool ApplyTo(HWND hwnd, DWORD* applied) {
  if (!g_hidden) {
    if (::SetWindowDisplayAffinity(hwnd, kAffinityNone) == FALSE) return false;
    *applied = kAffinityNone;
    return true;
  }
  if (SupportsExcludeFromCapture() &&
      ::SetWindowDisplayAffinity(hwnd, kAffinityExcludeFromCapture) != FALSE) {
    *applied = kAffinityExcludeFromCapture;
    return true;
  }
  if (::SetWindowDisplayAffinity(hwnd, kAffinityMonitor) != FALSE) {
    *applied = kAffinityMonitor;
    return true;
  }
  return false;
}

void ApplyAll() {
  g_windows.erase(std::remove_if(g_windows.begin(), g_windows.end(),
                                 [](HWND hwnd) { return !IsOwnWindow(hwnd); }),
                  g_windows.end());
  DWORD mode = kAffinityNone;
  if (g_hidden) {
    mode = SupportsExcludeFromCapture() ? kAffinityExcludeFromCapture
                                        : kAffinityMonitor;
  }
  int failures = 0;
  for (HWND hwnd : g_windows) {
    DWORD applied = kAffinityNone;
    if (!ApplyTo(hwnd, &applied)) {
      ++failures;
    } else if (applied == kAffinityMonitor) {
      mode = kAffinityMonitor;
    }
  }
  g_failures = failures;
  g_mode = mode;
}

EncodableValue Status() {
  const char* mode = "none";
  if (g_mode == kAffinityExcludeFromCapture) {
    mode = "excludeFromCapture";
  } else if (g_mode == kAffinityMonitor) {
    mode = "monitor";
  }
  return EncodableValue(EncodableMap{
      {EncodableValue("mode"), EncodableValue(mode)},
      {EncodableValue("hidden"), EncodableValue(g_hidden)},
      {EncodableValue("windows"),
       EncodableValue(static_cast<int32_t>(g_windows.size()))},
      {EncodableValue("failures"), EncodableValue(static_cast<int32_t>(g_failures))},
      {EncodableValue("build"),
       EncodableValue(static_cast<int64_t>(WindowsBuild()))},
  });
}

void HandleMethodCall(const MethodCall& call,
                      std::unique_ptr<MethodResult> result) {
  const std::string& method = call.method_name();
  if (method == "status") {
    result->Success(Status());
    return;
  }
  if (method == "setHidden") {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    const bool* hidden = nullptr;
    if (args != nullptr) {
      const auto it = args->find(EncodableValue("hidden"));
      if (it != args->end()) hidden = std::get_if<bool>(&it->second);
    }
    if (hidden == nullptr) {
      result->Error("bad_args", "setHidden needs {hidden: bool}.");
      return;
    }
    g_hidden = *hidden;
    ApplyAll();
    result->Success(Status());
    return;
  }
  result->NotImplemented();
}

}  // namespace

void RegisterScreenPrivacy(flutter::BinaryMessenger* messenger) {
  ShutdownScreenPrivacy();
  if (messenger == nullptr) return;
  g_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(HandleMethodCall);
  ApplyAll();
}

void ShutdownScreenPrivacy() {
  if (g_channel) {
    g_channel->SetMethodCallHandler(nullptr);
    g_channel.reset();
  }
}

void ProtectWindowFromCapture(HWND hwnd) {
  if (!IsOwnWindow(hwnd)) return;
  if (std::find(g_windows.begin(), g_windows.end(), hwnd) == g_windows.end()) {
    g_windows.push_back(hwnd);
  }
  ApplyAll();
}

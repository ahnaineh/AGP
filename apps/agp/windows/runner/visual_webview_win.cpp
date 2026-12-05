#include "visual_webview_win.h"
#include "screen_privacy_win.h"

#include <dwmapi.h>
#include <objbase.h>
#include <shlwapi.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#ifdef AGP_HAS_WEBVIEW2
#include <WebView2.h>
#include <WebView2EnvironmentOptions.h>
#include "visual_file_chooser_protocol.h"
#endif

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstring>
#include <cwchar>
#include <deque>
#include <functional>
#include <limits>
#include <memory>
#include <string>
#include <type_traits>
#include <utility>
#include <vector>

namespace {

using flutter::EncodableValue;
using Result = flutter::MethodResult<EncodableValue>;

constexpr char kChannelName[] = "org.agp.notebook/visual_webview";

#ifdef AGP_HAS_WEBVIEW2

using flutter::EncodableMap;

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr wchar_t kInteractiveWindowClass[] = L"AGP_VISUAL_WEBVIEW_INTERACTIVE";
constexpr wchar_t kSnapshotWindowClass[] = L"AGP_VISUAL_WEBVIEW_SNAPSHOT";
constexpr wchar_t kDefaultTitle[] = L"Visual Preview";

constexpr int kDefaultInteractiveWidth = 920;
constexpr int kDefaultInteractiveHeight = 680;
constexpr int kDefaultSnapshotWidth = 760;
constexpr int kDefaultSnapshotHeight = 440;

constexpr UINT_PTR kTimerSnapshotSettle = 1;
constexpr UINT_PTR kTimerSnapshotDeadline = 2;
constexpr UINT kSnapshotSettleDelayMs = 120;
constexpr UINT_PTR kTimerInteractiveHeartbeat = 3;
constexpr UINT kRenderDeadlineMs = 10000;
constexpr size_t kMaxQueuedSnapshots = 8;

// Document-created scripts run before page scripts in the top document and
// any initial empty frame. Suppress peer connections and filesystem pickers.
constexpr wchar_t kDisableWebRtcAndPickers[] = LR"(
  for (const name of ['RTCPeerConnection', 'webkitRTCPeerConnection',
                      'showOpenFilePicker', 'showSaveFilePicker',
                      'showDirectoryPicker']) {
    Object.defineProperty(globalThis, name, {value: undefined,
      writable: false, configurable: false});
  }
)";

// Minimal zero-dependency COM smart pointer (no ATL/WRL required).
template <typename T>
class ComPtr {
 public:
  ComPtr() = default;
  explicit ComPtr(T* ptr) : ptr_(ptr) {}

  ComPtr(const ComPtr& other) : ptr_(other.ptr_) {
    if (ptr_ != nullptr) {
      ptr_->AddRef();
    }
  }

  ComPtr(ComPtr&& other) noexcept : ptr_(other.ptr_) { other.ptr_ = nullptr; }

  ~ComPtr() { Reset(); }

  ComPtr& operator=(const ComPtr& other) {
    if (this != &other) {
      if (other.ptr_ != nullptr) {
        other.ptr_->AddRef();
      }
      if (ptr_ != nullptr) {
        ptr_->Release();
      }
      ptr_ = other.ptr_;
    }
    return *this;
  }

  ComPtr& operator=(ComPtr&& other) noexcept {
    if (this != &other) {
      if (ptr_ != nullptr) {
        ptr_->Release();
      }
      ptr_ = other.ptr_;
      other.ptr_ = nullptr;
    }
    return *this;
  }

  void Reset(T* ptr = nullptr) {
    if (ptr_ != nullptr) {
      ptr_->Release();
    }
    ptr_ = ptr;
  }

  T* Get() const { return ptr_; }
  T* operator->() const { return ptr_; }
  explicit operator bool() const { return ptr_ != nullptr; }

  T** Put() {
    Reset();
    return &ptr_;
  }

  static ComPtr Attach(T* ptr) { return ComPtr(ptr); }

  static ComPtr CopyFrom(T* ptr) {
    if (ptr != nullptr) {
      ptr->AddRef();
    }
    return ComPtr(ptr);
  }

 private:
  T* ptr_ = nullptr;
};

// Lightweight 1-argument COM callback adapter (ref-counted, self-deleting).
template <typename Interface, typename Arg1, typename Fn>
class ComHandler1 final : public Interface {
 public:
  explicit ComHandler1(Fn fn) : fn_(std::move(fn)) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
    if (ppv == nullptr) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) != FALSE ||
        IsEqualIID(riid, __uuidof(Interface)) != FALSE) {
      *ppv = static_cast<Interface*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(InterlockedIncrement(&ref_count_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG count = static_cast<ULONG>(InterlockedDecrement(&ref_count_));
    if (count == 0) {
      delete this;
    }
    return count;
  }

  HRESULT STDMETHODCALLTYPE Invoke(Arg1 arg1) override { return fn_(arg1); }

 private:
  ~ComHandler1() = default;
  volatile LONG ref_count_ = 1;
  Fn fn_;
};

// Lightweight 2-argument COM callback adapter (ref-counted, self-deleting).
template <typename Interface, typename Arg1, typename Arg2, typename Fn>
class ComHandler2 final : public Interface {
 public:
  explicit ComHandler2(Fn fn) : fn_(std::move(fn)) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
    if (ppv == nullptr) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) != FALSE ||
        IsEqualIID(riid, __uuidof(Interface)) != FALSE) {
      *ppv = static_cast<Interface*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(InterlockedIncrement(&ref_count_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG count = static_cast<ULONG>(InterlockedDecrement(&ref_count_));
    if (count == 0) {
      delete this;
    }
    return count;
  }

  HRESULT STDMETHODCALLTYPE Invoke(Arg1 arg1, Arg2 arg2) override {
    return fn_(arg1, arg2);
  }

 private:
  ~ComHandler2() = default;
  volatile LONG ref_count_ = 1;
  Fn fn_;
};

template <typename Interface, typename Arg1, typename Fn>
ComPtr<Interface> MakeHandler1(Fn&& fn) {
  return ComPtr<Interface>::Attach(
      new ComHandler1<Interface, Arg1, std::decay_t<Fn>>(
          std::forward<Fn>(fn)));
}

template <typename Interface, typename Arg1, typename Arg2, typename Fn>
ComPtr<Interface> MakeHandler2(Fn&& fn) {
  return ComPtr<Interface>::Attach(
      new ComHandler2<Interface, Arg1, Arg2, std::decay_t<Fn>>(
          std::forward<Fn>(fn)));
}

struct RgbColor {
  BYTE r = 0;
  BYTE g = 0;
  BYTE b = 0;

  COLORREF ToColorRef() const { return RGB(r, g, b); }

  bool IsDark() const {
    const double luminance = 0.2126 * static_cast<double>(r) +
                             0.7152 * static_cast<double>(g) +
                             0.0722 * static_cast<double>(b);
    return luminance < 128.0;
  }
};

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) {
    return {};
  }
  if (utf8.size() > static_cast<size_t>((std::numeric_limits<int>::max)())) {
    return {};
  }
  const int input_len = static_cast<int>(utf8.size());
  const int wide_len =
      MultiByteToWideChar(CP_UTF8, 0, utf8.data(), input_len, nullptr, 0);
  if (wide_len <= 0) {
    return {};
  }
  std::wstring wide(static_cast<size_t>(wide_len), L'\0');
  const int written = MultiByteToWideChar(CP_UTF8, 0, utf8.data(), input_len,
                                          wide.data(), wide_len);
  if (written <= 0) {
    return {};
  }
  return wide;
}

int HexDigitValue(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
  if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
  return -1;
}

bool ParseHexColor(const std::string& raw, RgbColor* out) {
  if (out == nullptr) {
    return false;
  }
  size_t start = 0;
  while (start < raw.size() &&
         std::isspace(static_cast<unsigned char>(raw[start]))) {
    ++start;
  }
  size_t end = raw.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(raw[end - 1]))) {
    --end;
  }
  if (end <= start || raw[start] != '#') {
    return false;
  }
  const std::string hex = raw.substr(start + 1, end - start - 1);
  if (hex.size() == 3) {
    const int r = HexDigitValue(hex[0]);
    const int g = HexDigitValue(hex[1]);
    const int b = HexDigitValue(hex[2]);
    if (r < 0 || g < 0 || b < 0) {
      return false;
    }
    out->r = static_cast<BYTE>(r * 17);
    out->g = static_cast<BYTE>(g * 17);
    out->b = static_cast<BYTE>(b * 17);
    return true;
  }
  if (hex.size() == 6 || hex.size() == 8) {
    const size_t offset = (hex.size() == 8) ? 2 : 0;
    const int r_hi = HexDigitValue(hex[offset + 0]);
    const int r_lo = HexDigitValue(hex[offset + 1]);
    const int g_hi = HexDigitValue(hex[offset + 2]);
    const int g_lo = HexDigitValue(hex[offset + 3]);
    const int b_hi = HexDigitValue(hex[offset + 4]);
    const int b_lo = HexDigitValue(hex[offset + 5]);
    if (r_hi < 0 || r_lo < 0 || g_hi < 0 || g_lo < 0 || b_hi < 0 || b_lo < 0) {
      return false;
    }
    out->r = static_cast<BYTE>((r_hi << 4) | r_lo);
    out->g = static_cast<BYTE>((g_hi << 4) | g_lo);
    out->b = static_cast<BYTE>((b_hi << 4) | b_lo);
    return true;
  }
  return false;
}

const std::string* ReadOptionalString(const EncodableMap& args,
                                      const char* key) {
  const auto it = args.find(EncodableValue(key));
  if (it == args.end()) {
    return nullptr;
  }
  return std::get_if<std::string>(&it->second);
}

int ReadClampedInt(const EncodableMap& args,
                   const char* key,
                   int default_value,
                   int min_value,
                   int max_value) {
  const auto it = args.find(EncodableValue(key));
  if (it == args.end()) {
    return default_value;
  }
  int64_t raw = default_value;
  if (const auto* v32 = std::get_if<int32_t>(&it->second)) {
    raw = *v32;
  } else if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
    raw = *v64;
  } else if (const auto* vd = std::get_if<double>(&it->second)) {
    raw = static_cast<int64_t>(*vd);
  } else {
    return default_value;
  }
  if (raw < min_value) return min_value;
  if (raw > max_value) return max_value;
  return static_cast<int>(raw);
}

bool ReadBool(const EncodableMap& args, const char* key, bool default_value) {
  const auto it = args.find(EncodableValue(key));
  if (it == args.end()) {
    return default_value;
  }
  if (const auto* v = std::get_if<bool>(&it->second)) {
    return *v;
  }
  return default_value;
}

bool ParseBackgroundColor(const EncodableMap& args, RgbColor* out) {
  const std::string* raw = ReadOptionalString(args, "backgroundHex");
  if (raw == nullptr) {
    return false;
  }
  return ParseHexColor(*raw, out);
}

bool EqualsIgnoreCaseW(const wchar_t* a, const wchar_t* b) {
  if (a == nullptr || b == nullptr) {
    return false;
  }
  return _wcsicmp(a, b) == 0;
}

bool StartsWithIgnoreCaseW(const wchar_t* text, const wchar_t* prefix) {
  if (text == nullptr || prefix == nullptr) {
    return false;
  }
  const size_t prefix_len = wcslen(prefix);
  return _wcsnicmp(text, prefix, prefix_len) == 0;
}

// Strict sandbox allowlist for top-level navigations.
// NavigateToString fires NavigationStarting with `about:blank` in WebView2.
bool IsAllowedNavigationUri(const wchar_t* uri) {
  if (uri == nullptr || uri[0] == L'\0') {
    return false;
  }
  return EqualsIgnoreCaseW(uri, L"about:blank") ||
         StartsWithIgnoreCaseW(uri, L"about:blank#");
}

// Strict offline allowlist for subresource requests intercepted by
// WebResourceRequested. Blocks all http://, https://, ws://, wss://, file://,
// and any other external scheme while permitting inline data: images/fonts and
// internal about:blank documents.
bool IsAllowedResourceUri(const wchar_t* uri) {
  if (uri == nullptr || uri[0] == L'\0') {
    return false;
  }
  return EqualsIgnoreCaseW(uri, L"about:blank") ||
         StartsWithIgnoreCaseW(uri, L"about:blank#") ||
         StartsWithIgnoreCaseW(uri, L"data:image/") ||
         StartsWithIgnoreCaseW(uri, L"data:font/") ||
         StartsWithIgnoreCaseW(uri, L"data:application/font-") ||
         StartsWithIgnoreCaseW(uri, L"data:application/x-font-");
}

bool IsWebView2RuntimeAvailable() {
  LPWSTR version = nullptr;
  const HRESULT hr =
      GetAvailableCoreWebView2BrowserVersionString(nullptr, &version);
  const bool available =
      SUCCEEDED(hr) && version != nullptr && version[0] != L'\0';
  if (version != nullptr) {
    CoTaskMemFree(version);
  }
  return available;
}

std::wstring BuildTempUserDataFolder() {
  wchar_t temp_dir[MAX_PATH + 1] = {};
  const DWORD len = GetTempPathW(MAX_PATH, temp_dir);
  if (len == 0 || len > MAX_PATH) {
    return {};
  }
  std::wstring path(temp_dir, len);
  if (!path.empty() && path.back() != L'\\' && path.back() != L'/') {
    path.push_back(L'\\');
  }
  path += L"agp-webview2-";
  path += std::to_wstring(GetCurrentProcessId());
  return path;
}

void DeleteDirectoryRecursive(const std::wstring& dir) {
  if (dir.empty()) {
    return;
  }
  std::wstring pattern = dir;
  if (!pattern.empty() && pattern.back() != L'\\' && pattern.back() != L'/') {
    pattern.push_back(L'\\');
  }
  pattern += L"*";

  WIN32_FIND_DATAW entry{};
  HANDLE find = FindFirstFileW(pattern.c_str(), &entry);
  if (find != INVALID_HANDLE_VALUE) {
    do {
      if (wcscmp(entry.cFileName, L".") == 0 ||
          wcscmp(entry.cFileName, L"..") == 0) {
        continue;
      }
      std::wstring child = dir;
      if (!child.empty() && child.back() != L'\\' && child.back() != L'/') {
        child.push_back(L'\\');
      }
      child += entry.cFileName;
      if ((entry.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        DeleteDirectoryRecursive(child);
      } else {
        if ((entry.dwFileAttributes & FILE_ATTRIBUTE_READONLY) != 0) {
          SetFileAttributesW(child.c_str(), FILE_ATTRIBUTE_NORMAL);
        }
        DeleteFileW(child.c_str());
      }
    } while (FindNextFileW(find, &entry) != FALSE);
    FindClose(find);
  }
  RemoveDirectoryW(dir.c_str());
}

std::vector<uint8_t> ReadStreamBytes(IStream* stream) {
  if (stream == nullptr) {
    return {};
  }
  STATSTG stat{};
  if (FAILED(stream->Stat(&stat, STATFLAG_NONAME))) {
    return {};
  }
  const ULONGLONG byte_count = stat.cbSize.QuadPart;
  constexpr ULONGLONG kMaxPngBytes = 64ULL * 1024ULL * 1024ULL;
  if (byte_count == 0 || byte_count > kMaxPngBytes) {
    return {};
  }
  HGLOBAL hglobal = nullptr;
  if (FAILED(GetHGlobalFromStream(stream, &hglobal)) || hglobal == nullptr) {
    return {};
  }
  const SIZE_T alloc_size = GlobalSize(hglobal);
  const size_t copy_len = static_cast<size_t>(byte_count);
  if (alloc_size < copy_len) {
    return {};
  }
  const void* locked = GlobalLock(hglobal);
  if (locked == nullptr) {
    return {};
  }
  const auto* bytes = static_cast<const uint8_t*>(locked);
  std::vector<uint8_t> out(bytes, bytes + copy_len);
  GlobalUnlock(hglobal);
  return out;
}

void ApplyControllerBackgroundColor(ICoreWebView2Controller* controller,
                                    bool has_bg,
                                    const RgbColor& color) {
  if (controller == nullptr || !has_bg) {
    return;
  }
  ComPtr<ICoreWebView2Controller2> controller2;
  if (SUCCEEDED(controller->QueryInterface(
          __uuidof(ICoreWebView2Controller2),
          reinterpret_cast<void**>(controller2.Put()))) &&
      controller2) {
    COREWEBVIEW2_COLOR wv_color{};
    wv_color.A = 255;
    wv_color.R = color.r;
    wv_color.G = color.g;
    wv_color.B = color.b;
    controller2->put_DefaultBackgroundColor(wv_color);
  }
}

bool ApplyScriptEnabled(ICoreWebView2* webview, bool enable_js) {
  ComPtr<ICoreWebView2Settings> settings;
  return SUCCEEDED(webview->get_Settings(settings.Put())) && settings &&
         SUCCEEDED(settings->put_IsScriptEnabled(enable_js ? TRUE : FALSE));
}

struct InteractiveRequest {
  std::wstring title;
  std::wstring html;
  int width = kDefaultInteractiveWidth;
  int height = kDefaultInteractiveHeight;
  bool enable_js = true;
  bool has_bg = false;
  RgbColor bg;
};

struct SnapshotRequest {
  std::wstring html;
  int width = kDefaultSnapshotWidth;
  int height = kDefaultSnapshotHeight;
  bool enable_js = false;
  bool has_bg = false;
  RgbColor bg;
  std::unique_ptr<Result> result;
  ULONGLONG deadline = 0;
  uint64_t generation = 0;
  UINT64 navigation_id = 0;
  bool awaiting_navigation_start = false;
  bool capture_started = false;
  bool finished = false;
};

struct HostState {
  HWND main_window = nullptr;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
  bool shutdown = false;

  std::wstring user_data_folder;
  ComPtr<ICoreWebView2Environment> environment;
  bool environment_creating = false;
  bool environment_failed = false;
  std::vector<std::function<void(ICoreWebView2Environment*)>> env_waiters;

  // Interactive preview window state.
  HWND interactive_hwnd = nullptr;
  HBRUSH interactive_bg_brush = nullptr;
  ComPtr<ICoreWebView2Controller> interactive_controller;
  ComPtr<ICoreWebView2> interactive_webview;
  ComPtr<ICoreWebView2DevToolsProtocolEventReceiver> file_chooser_events;
  bool interactive_controller_creating = false;
  bool interactive_open_requested = false;
  bool interactive_ready = false;
  uint64_t interactive_generation = 0;
  ULONGLONG interactive_waiting_since = 0;
  InteractiveRequest pending_interactive;
  std::vector<std::unique_ptr<Result>> interactive_pending_results;

  // Hidden offscreen snapshot host state (reused across FIFO snapshot queue).
  HWND snapshot_hwnd = nullptr;
  ComPtr<ICoreWebView2Controller> snapshot_controller;
  ComPtr<ICoreWebView2> snapshot_webview;
  bool snapshot_controller_creating = false;
  uint64_t snapshot_generation = 0;
  std::unique_ptr<SnapshotRequest> active_snapshot;
  std::deque<std::unique_ptr<SnapshotRequest>> snapshot_queue;
};

std::shared_ptr<HostState> g_host;

// Forward declarations for Win32 window callbacks and snapshot driver.
void HideInteractiveWindow(const std::shared_ptr<HostState>& host);
void StartNextSnapshot(const std::shared_ptr<HostState>& host);
void CompleteActiveSnapshot(const std::shared_ptr<HostState>& host,
                            const EncodableValue* value);
void OnSnapshotSettleTimer(const std::shared_ptr<HostState>& host);
void OnSnapshotDeadlineTimer(const std::shared_ptr<HostState>& host);
void OnInteractiveHeartbeat(const std::shared_ptr<HostState>& host);

bool ConfigureSandboxedWebView(const std::shared_ptr<HostState>& host,
                               ICoreWebView2* webview,
                               bool enable_js,
                               bool track_snapshot_nav) {
  if (webview == nullptr) {
    return false;
  }

  ComPtr<ICoreWebView2Settings> settings;
  if (FAILED(webview->get_Settings(settings.Put())) || !settings ||
      FAILED(settings->put_IsScriptEnabled(enable_js ? TRUE : FALSE)) ||
      FAILED(settings->put_AreDefaultContextMenusEnabled(FALSE)) ||
      FAILED(settings->put_AreDevToolsEnabled(FALSE)) ||
      FAILED(settings->put_AreHostObjectsAllowed(FALSE)) ||
      FAILED(settings->put_IsWebMessageEnabled(FALSE)) ||
      FAILED(settings->put_IsStatusBarEnabled(FALSE)) ||
      FAILED(settings->put_AreDefaultScriptDialogsEnabled(FALSE)) ||
      FAILED(settings->put_IsBuiltInErrorPageEnabled(FALSE))) {
    return false;
  }

  std::weak_ptr<HostState> weak_host = host;

  auto nav_handler = MakeHandler2<ICoreWebView2NavigationStartingEventHandler,
                                  ICoreWebView2*,
                                  ICoreWebView2NavigationStartingEventArgs*>(
      [weak_host, track_snapshot_nav](
          ICoreWebView2*,
          ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
        if (args == nullptr) {
          return S_OK;
        }
        LPWSTR raw_uri = nullptr;
        const HRESULT hr = args->get_Uri(&raw_uri);
        const bool allowed = SUCCEEDED(hr) && IsAllowedNavigationUri(raw_uri);
        if (raw_uri != nullptr) {
          CoTaskMemFree(raw_uri);
        }
        if (!allowed) {
          args->put_Cancel(TRUE);
          return S_OK;
        }
        if (track_snapshot_nav) {
          if (auto locked = weak_host.lock()) {
            if (!locked->shutdown && locked->active_snapshot &&
                locked->active_snapshot->awaiting_navigation_start) {
              UINT64 nav_id = 0;
              if (SUCCEEDED(args->get_NavigationId(&nav_id))) {
                locked->active_snapshot->navigation_id = nav_id;
                locked->active_snapshot->awaiting_navigation_start = false;
              }
            }
          }
        }
        return S_OK;
      });
  EventRegistrationToken nav_token{};
  if (FAILED(webview->add_NavigationStarting(nav_handler.Get(), &nav_token))) {
    return false;
  }

  // Block every child-frame navigation, including data: and about: URLs.
  auto frame_nav_handler =
      MakeHandler2<ICoreWebView2NavigationStartingEventHandler, ICoreWebView2*,
                   ICoreWebView2NavigationStartingEventArgs*>(
          [](ICoreWebView2*,
             ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
            return args == nullptr ? E_POINTER : args->put_Cancel(TRUE);
          });
  EventRegistrationToken frame_nav_token{};
  if (FAILED(webview->add_FrameNavigationStarting(frame_nav_handler.Get(),
                                                  &frame_nav_token))) {
    return false;
  }

  // Block all popups (window.open / target="_blank").
  auto new_window_handler =
      MakeHandler2<ICoreWebView2NewWindowRequestedEventHandler, ICoreWebView2*,
                   ICoreWebView2NewWindowRequestedEventArgs*>(
          [](ICoreWebView2*,
             ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
            if (args != nullptr) {
              args->put_Handled(TRUE);
            }
            return S_OK;
          });
  EventRegistrationToken new_window_token{};
  if (FAILED(webview->add_NewWindowRequested(new_window_handler.Get(),
                                             &new_window_token))) {
    return false;
  }

  // Require the all-sources API before any model navigation.
  ComPtr<ICoreWebView2_22> webview22;
  if (FAILED(webview->QueryInterface(
          __uuidof(ICoreWebView2_22),
          reinterpret_cast<void**>(webview22.Put()))) ||
      FAILED(webview22->AddWebResourceRequestedFilterWithRequestSourceKinds(
          L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL,
          COREWEBVIEW2_WEB_RESOURCE_REQUEST_SOURCE_KINDS_ALL))) {
    return false;
  }

  ComPtr<ICoreWebView2WebResourceResponse> blocked;
  if (FAILED(host->environment->CreateWebResourceResponse(
          nullptr, 403, L"Forbidden", L"Content-Type: text/plain",
          blocked.Put())) || !blocked) {
    return false;
  }
  auto resource_handler =
      MakeHandler2<ICoreWebView2WebResourceRequestedEventHandler,
                   ICoreWebView2*, ICoreWebView2WebResourceRequestedEventArgs*>(
          [blocked](
              ICoreWebView2*,
              ICoreWebView2WebResourceRequestedEventArgs* args) -> HRESULT {
            if (args == nullptr) return E_POINTER;
            ComPtr<ICoreWebView2WebResourceRequest> request;
            LPWSTR raw_uri = nullptr;
            const bool allowed = SUCCEEDED(args->get_Request(request.Put())) &&
                                 request && SUCCEEDED(request->get_Uri(&raw_uri)) &&
                                 IsAllowedResourceUri(raw_uri);
            CoTaskMemFree(raw_uri);
            return allowed ? S_OK : args->put_Response(blocked.Get());
          });
  EventRegistrationToken resource_token{};
  return SUCCEEDED(webview->add_WebResourceRequested(resource_handler.Get(),
                                                       &resource_token));
}

void EnsureEnvironment(const std::shared_ptr<HostState>& host,
                       std::function<void(ICoreWebView2Environment*)> cb) {
  if (!host || host->shutdown) {
    if (cb) cb(nullptr);
    return;
  }
  if (host->environment) {
    if (cb) cb(host->environment.Get());
    return;
  }
  if (host->environment_failed) {
    if (cb) cb(nullptr);
    return;
  }
  host->env_waiters.push_back(std::move(cb));
  if (host->environment_creating) {
    return;
  }
  host->environment_creating = true;

  if (host->user_data_folder.empty()) {
    host->user_data_folder = BuildTempUserDataFolder();
    if (!host->user_data_folder.empty()) {
      CreateDirectoryW(host->user_data_folder.c_str(), nullptr);
    }
  }

  std::weak_ptr<HostState> weak_host = host;
  auto handler = MakeHandler2<
      ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler, HRESULT,
      ICoreWebView2Environment*>(
      [weak_host](HRESULT hr, ICoreWebView2Environment* env) -> HRESULT {
        auto locked = weak_host.lock();
        if (!locked) {
          return S_OK;
        }
        locked->environment_creating = false;
        if (!locked->shutdown && SUCCEEDED(hr) && env != nullptr) {
          locked->environment = ComPtr<ICoreWebView2Environment>::CopyFrom(env);
        } else {
          locked->environment_failed = true;
        }

        auto waiters = std::move(locked->env_waiters);
        locked->env_waiters.clear();
        ICoreWebView2Environment* ready =
            locked->shutdown ? nullptr : locked->environment.Get();
        for (auto& waiter : waiters) {
          if (waiter) {
            waiter(ready);
          }
        }
        return S_OK;
      });

  const wchar_t* udf =
      host->user_data_folder.empty() ? nullptr : host->user_data_folder.c_str();
  auto options = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
  // Prevent direct WebRTC sockets and send proxy traffic to a closed endpoint.
  const HRESULT start_hr =
      options && SUCCEEDED(options->put_AdditionalBrowserArguments(
          L"--force-webrtc-ip-handling-policy=disable_non_proxied_udp "
          L"--proxy-server=http://127.0.0.1:0 --proxy-bypass-list=<-loopback>"))
          ? CreateCoreWebView2EnvironmentWithOptions(
                nullptr, udf, options.Get(), handler.Get())
          : E_FAIL;
  if (FAILED(start_hr)) {
    host->environment_creating = false;
    host->environment_failed = true;
    auto waiters = std::move(host->env_waiters);
    host->env_waiters.clear();
    for (auto& waiter : waiters) {
      if (waiter) {
        waiter(nullptr);
      }
    }
  }
}

void UpdateInteractiveWindowTheme(const std::shared_ptr<HostState>& host,
                                  bool has_bg,
                                  const RgbColor& color) {
  if (!host || host->interactive_hwnd == nullptr || !has_bg) {
    return;
  }
  if (host->interactive_bg_brush != nullptr) {
    DeleteObject(host->interactive_bg_brush);
    host->interactive_bg_brush = nullptr;
  }
  host->interactive_bg_brush = CreateSolidBrush(color.ToColorRef());

  const BOOL use_dark_titlebar = color.IsDark() ? TRUE : FALSE;
  DwmSetWindowAttribute(host->interactive_hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE,
                        &use_dark_titlebar, sizeof(use_dark_titlebar));
  InvalidateRect(host->interactive_hwnd, nullptr, TRUE);
}

void ResizeInteractiveController(const std::shared_ptr<HostState>& host) {
  if (!host || host->interactive_hwnd == nullptr ||
      !host->interactive_controller) {
    return;
  }
  RECT bounds{};
  if (GetClientRect(host->interactive_hwnd, &bounds) != FALSE) {
    host->interactive_controller->put_Bounds(bounds);
  }
}

LRESULT CALLBACK InteractiveWndProc(HWND hwnd,
                                    UINT message,
                                    WPARAM wparam,
                                    LPARAM lparam) {
  auto* raw =
      reinterpret_cast<HostState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  std::shared_ptr<HostState> host =
      (raw != nullptr && g_host && g_host.get() == raw) ? g_host : nullptr;

  switch (message) {
    case WM_TIMER:
      if (host && !host->shutdown && wparam == kTimerInteractiveHeartbeat) {
        OnInteractiveHeartbeat(host);
        return 0;
      }
      break;
    case WM_CLOSE:
      if (host && !host->shutdown) {
        HideInteractiveWindow(host);
        return 0;
      }
      break;
    case WM_SIZE:
      if (host && !host->shutdown) {
        ResizeInteractiveController(host);
        return 0;
      }
      break;
    case WM_DPICHANGED: {
      const auto* suggested = reinterpret_cast<const RECT*>(lparam);
      if (suggested != nullptr) {
        SetWindowPos(hwnd, nullptr, suggested->left, suggested->top,
                     suggested->right - suggested->left,
                     suggested->bottom - suggested->top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
      }
      if (host && !host->shutdown) {
        ResizeInteractiveController(host);
      }
      return 0;
    }
    case WM_ERASEBKGND:
      if (host && host->interactive_bg_brush != nullptr) {
        RECT rect{};
        if (GetClientRect(hwnd, &rect) != FALSE) {
          FillRect(reinterpret_cast<HDC>(wparam), &rect,
                   host->interactive_bg_brush);
          return 1;
        }
      }
      break;
    default:
      break;
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

LRESULT CALLBACK SnapshotWndProc(HWND hwnd,
                                 UINT message,
                                 WPARAM wparam,
                                 LPARAM lparam) {
  auto* raw =
      reinterpret_cast<HostState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  std::shared_ptr<HostState> host =
      (raw != nullptr && g_host && g_host.get() == raw) ? g_host : nullptr;

  switch (message) {
    case WM_TIMER:
      if (host && !host->shutdown) {
        if (wparam == kTimerSnapshotSettle) {
          OnSnapshotSettleTimer(host);
          return 0;
        }
        if (wparam == kTimerSnapshotDeadline) {
          OnSnapshotDeadlineTimer(host);
          return 0;
        }
      }
      break;
    case WM_ERASEBKGND:
      return 1;
    default:
      break;
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

bool RegisterWindowClassOnce(const wchar_t* class_name, WNDPROC wnd_proc) {
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = wnd_proc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  wc.lpszClassName = class_name;
  if (RegisterClassExW(&wc) == 0 &&
      GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }
  return true;
}

bool EnsureInteractiveWindow(const std::shared_ptr<HostState>& host,
                             int client_width,
                             int client_height,
                             const std::wstring& title) {
  if (host->interactive_hwnd != nullptr) {
    return true;
  }
  if (!RegisterWindowClassOnce(kInteractiveWindowClass, InteractiveWndProc)) {
    return false;
  }

  RECT window_rect = {0, 0, client_width, client_height};
  AdjustWindowRectEx(&window_rect, WS_OVERLAPPEDWINDOW, FALSE, 0);
  const int win_width = window_rect.right - window_rect.left;
  const int win_height = window_rect.bottom - window_rect.top;

  int pos_x = CW_USEDEFAULT;
  int pos_y = CW_USEDEFAULT;
  if (host->main_window != nullptr && IsWindow(host->main_window) != FALSE) {
    RECT parent_rect{};
    if (GetWindowRect(host->main_window, &parent_rect) != FALSE) {
      const int parent_w = parent_rect.right - parent_rect.left;
      const int parent_h = parent_rect.bottom - parent_rect.top;
      pos_x = parent_rect.left + (parent_w - win_width) / 2;
      pos_y = parent_rect.top + (parent_h - win_height) / 2;

      HMONITOR monitor =
          MonitorFromWindow(host->main_window, MONITOR_DEFAULTTONEAREST);
      MONITORINFO mi{};
      mi.cbSize = sizeof(mi);
      if (GetMonitorInfoW(monitor, &mi) != FALSE) {
        if (pos_x < mi.rcWork.left) pos_x = mi.rcWork.left;
        if (pos_y < mi.rcWork.top) pos_y = mi.rcWork.top;
        if (pos_x + win_width > mi.rcWork.right) {
          pos_x = (std::max)(static_cast<int>(mi.rcWork.left),
                             static_cast<int>(mi.rcWork.right) - win_width);
        }
        if (pos_y + win_height > mi.rcWork.bottom) {
          pos_y = (std::max)(static_cast<int>(mi.rcWork.top),
                             static_cast<int>(mi.rcWork.bottom) - win_height);
        }
      }
    }
  }

  HWND hwnd = CreateWindowExW(
      0, kInteractiveWindowClass, title.c_str(), WS_OVERLAPPEDWINDOW, pos_x,
      pos_y, win_width, win_height, host->main_window, nullptr,
      GetModuleHandleW(nullptr), nullptr);
  if (hwnd == nullptr) {
    return false;
  }
  SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(host.get()));
  host->interactive_hwnd = hwnd;
  // Visuals can show meeting content, so they are hidden like the main window.
  ProtectWindowFromCapture(hwnd);
  return true;
}

bool EnsureSnapshotWindow(const std::shared_ptr<HostState>& host,
                          int width,
                          int height) {
  if (host->snapshot_hwnd != nullptr) {
    return true;
  }
  if (!RegisterWindowClassOnce(kSnapshotWindowClass, SnapshotWndProc)) {
    return false;
  }
  const int offscreen_x = GetSystemMetrics(SM_XVIRTUALSCREEN) - width - 1000;
  const int offscreen_y = GetSystemMetrics(SM_YVIRTUALSCREEN) - height - 1000;
  HWND hwnd = CreateWindowExW(
      WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kSnapshotWindowClass,
      L"AGP Snapshot Host", WS_POPUP, offscreen_x, offscreen_y, width, height,
      nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  if (hwnd == nullptr) {
    return false;
  }
  SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(host.get()));
  host->snapshot_hwnd = hwnd;
  return true;
}

void ResolveInteractivePendingResults(const std::shared_ptr<HostState>& host,
                                      bool success) {
  auto pending = std::move(host->interactive_pending_results);
  host->interactive_pending_results.clear();
  for (auto& res : pending) {
    if (res) {
      res->Success(EncodableValue(success));
    }
  }
}

bool ApplyPendingInteractiveContent(const std::shared_ptr<HostState>& host) {
  const InteractiveRequest& req = host->pending_interactive;
  if (!ApplyScriptEnabled(host->interactive_webview.Get(), req.enable_js)) {
    return false;
  }
  ApplyControllerBackgroundColor(host->interactive_controller.Get(), req.has_bg,
                                 req.bg);
  ResizeInteractiveController(host);
  ++host->interactive_generation;
  host->interactive_waiting_since = 0;
  if (SetTimer(host->interactive_hwnd, kTimerInteractiveHeartbeat, 250,
               nullptr) == 0 ||
      FAILED(host->interactive_webview->NavigateToString(req.html.c_str()))) {
    return false;
  }
  host->interactive_controller->put_IsVisible(TRUE);
  OnInteractiveHeartbeat(host);
  return true;
}

void HideInteractiveWindow(const std::shared_ptr<HostState>& host) {
  host->interactive_open_requested = false;
  host->interactive_ready = false;
  ++host->interactive_generation;
  host->interactive_waiting_since = 0;
  host->file_chooser_events.Reset();
  if (host->interactive_controller) {
    host->interactive_controller->Close();
    host->interactive_controller.Reset();
  }
  host->interactive_webview.Reset();
  if (host->interactive_hwnd != nullptr) {
    KillTimer(host->interactive_hwnd, kTimerInteractiveHeartbeat);
    ShowWindow(host->interactive_hwnd, SW_HIDE);
  }
  ResolveInteractivePendingResults(host, false);
}

void OnInteractiveHeartbeat(const std::shared_ptr<HostState>& host) {
  if (!host->interactive_webview || !host->interactive_ready) return;
  const auto now = GetTickCount64();
  if (host->interactive_waiting_since != 0) {
    if (now - host->interactive_waiting_since >= kRenderDeadlineMs) {
      HideInteractiveWindow(host);
      MessageBoxW(host->main_window, L"Interactive content stopped responding",
                  kDefaultTitle, MB_OK | MB_ICONERROR);
    }
    return;
  }
  host->interactive_waiting_since = now;
  const uint64_t generation = host->interactive_generation;
  std::weak_ptr<HostState> weak_host = host;
  auto completion = MakeHandler2<
      ICoreWebView2CallDevToolsProtocolMethodCompletedHandler, HRESULT, LPCWSTR>(
      [weak_host, generation](HRESULT hr, LPCWSTR) -> HRESULT {
        auto state = weak_host.lock();
        if (state && SUCCEEDED(hr) &&
            state->interactive_generation == generation) {
          state->interactive_waiting_since = 0;
        }
        return S_OK;
      });
  host->interactive_webview->CallDevToolsProtocolMethod(
      L"Runtime.evaluate", LR"({"expression":"1"})", completion.Get());
}

void PrepareInteractiveView(const std::shared_ptr<HostState>& host) {
  const uint64_t generation = ++host->interactive_generation;
  std::weak_ptr<HostState> weak_host = host;
  auto script_installed = MakeHandler2<
      ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler,
      HRESULT, LPCWSTR>(
      [weak_host, generation](HRESULT hr, LPCWSTR) -> HRESULT {
        auto state = weak_host.lock();
        if (!state || state->shutdown ||
            state->interactive_generation != generation) return S_OK;

        // The intercepted chooser remains cancelled. Never supply a file or
        // disable interception in response to this notification.
        auto ignore_chooser = MakeHandler2<
            ICoreWebView2DevToolsProtocolEventReceivedEventHandler,
            ICoreWebView2*, ICoreWebView2DevToolsProtocolEventReceivedEventArgs*>(
            [](ICoreWebView2*,
               ICoreWebView2DevToolsProtocolEventReceivedEventArgs*) -> HRESULT {
              return S_OK;
            });
        EventRegistrationToken token{};
        if (FAILED(hr) ||
            FAILED(state->interactive_webview->GetDevToolsProtocolEventReceiver(
                L"Page.fileChooserOpened", state->file_chooser_events.Put())) ||
            !state->file_chooser_events ||
            FAILED(state->file_chooser_events->add_DevToolsProtocolEventReceived(
                ignore_chooser.Get(), &token))) {
          HideInteractiveWindow(state);
          return S_OK;
        }

        agp::InterceptVisualFileChooser(
            [weak_host, generation](LPCWSTR method, LPCWSTR params,
                                    std::function<void(bool)> complete) {
              auto active = weak_host.lock();
              if (!active || active->shutdown ||
                  active->interactive_generation != generation) return;
              auto callback = MakeHandler2<
                  ICoreWebView2CallDevToolsProtocolMethodCompletedHandler,
                  HRESULT, LPCWSTR>(
                  [complete](HRESULT result, LPCWSTR) -> HRESULT {
                    complete(SUCCEEDED(result));
                    return S_OK;
                  });
              if (FAILED(active->interactive_webview->CallDevToolsProtocolMethod(
                      method, params, callback.Get()))) {
                complete(false);
              }
            },
            [weak_host, generation](bool intercepted) {
              auto active = weak_host.lock();
              if (!active || active->shutdown ||
                  active->interactive_generation != generation) return;
              if (!intercepted) {
                HideInteractiveWindow(active);
                return;
              }
              active->interactive_ready = true;
              if (ApplyPendingInteractiveContent(active)) {
                ResolveInteractivePendingResults(active, true);
              } else {
                HideInteractiveWindow(active);
              }
            });
        return S_OK;
      });
  if (FAILED(host->interactive_webview->AddScriptToExecuteOnDocumentCreated(
          kDisableWebRtcAndPickers, script_installed.Get()))) {
    HideInteractiveWindow(host);
  }
}

void HandleOpenInteractive(const std::shared_ptr<HostState>& host,
                           const EncodableMap* args,
                           std::unique_ptr<Result> result) {
  if (!IsWebView2RuntimeAvailable()) {
    result->Success(EncodableValue(false));
    return;
  }
  if (args == nullptr) {
    result->Error("invalid-args", "Expected argument map for openInteractive.");
    return;
  }
  const std::string* html_utf8 = ReadOptionalString(*args, "html");
  if (html_utf8 == nullptr) {
    result->Error("invalid-args", "Missing html string for openInteractive.");
    return;
  }

  InteractiveRequest req;
  const std::string* title_utf8 = ReadOptionalString(*args, "title");
  if (title_utf8 != nullptr && !title_utf8->empty()) {
    req.title = Utf16FromUtf8(*title_utf8);
  }
  if (req.title.empty()) {
    req.title = kDefaultTitle;
  }
  req.html = Utf16FromUtf8(*html_utf8);
  req.width = ReadClampedInt(*args, "width", kDefaultInteractiveWidth, 320,
                             2560);
  req.height = ReadClampedInt(*args, "height", kDefaultInteractiveHeight, 240,
                              1600);
  req.enable_js = ReadBool(*args, "enableJavascript", true);
  req.has_bg = ParseBackgroundColor(*args, &req.bg);

  if (!EnsureInteractiveWindow(host, req.width, req.height, req.title)) {
    result->Success(EncodableValue(false));
    return;
  }

  host->pending_interactive = std::move(req);
  host->interactive_open_requested = true;

  SetWindowTextW(host->interactive_hwnd,
                 host->pending_interactive.title.c_str());
  if (IsWindowVisible(host->interactive_hwnd) == FALSE) {
    RECT desired = {0, 0, host->pending_interactive.width,
                    host->pending_interactive.height};
    AdjustWindowRectEx(&desired, WS_OVERLAPPEDWINDOW, FALSE, 0);
    SetWindowPos(host->interactive_hwnd, nullptr, 0, 0,
                 desired.right - desired.left, desired.bottom - desired.top,
                 SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
  }
  UpdateInteractiveWindowTheme(host, host->pending_interactive.has_bg,
                               host->pending_interactive.bg);
  ShowWindow(host->interactive_hwnd, SW_SHOWNORMAL);
  SetForegroundWindow(host->interactive_hwnd);

  if (host->interactive_ready) {
    const bool opened = ApplyPendingInteractiveContent(host);
    if (!opened) HideInteractiveWindow(host);
    result->Success(EncodableValue(opened));
    return;
  }

  host->interactive_pending_results.push_back(std::move(result));
  if (host->interactive_controller_creating || host->interactive_webview) {
    return;
  }
  host->interactive_controller_creating = true;

  std::weak_ptr<HostState> weak_host = host;
  EnsureEnvironment(host, [weak_host](ICoreWebView2Environment* env) {
    auto locked = weak_host.lock();
    if (!locked) {
      return;
    }
    if (locked->shutdown || env == nullptr ||
        locked->interactive_hwnd == nullptr) {
      locked->interactive_controller_creating = false;
      if (locked->interactive_hwnd != nullptr) {
        ShowWindow(locked->interactive_hwnd, SW_HIDE);
      }
      ResolveInteractivePendingResults(locked, false);
      return;
    }

    auto ctrl_handler = MakeHandler2<
        ICoreWebView2CreateCoreWebView2ControllerCompletedHandler, HRESULT,
        ICoreWebView2Controller*>(
        [weak_host](HRESULT hr, ICoreWebView2Controller* ctrl) -> HRESULT {
          auto state = weak_host.lock();
          if (!state) {
            if (ctrl != nullptr) {
              ctrl->Close();
            }
            return S_OK;
          }
          state->interactive_controller_creating = false;
          if (state->shutdown || FAILED(hr) || ctrl == nullptr ||
              state->interactive_hwnd == nullptr) {
            if (ctrl != nullptr) {
              ctrl->Close();
            }
            if (!state->shutdown && state->interactive_hwnd != nullptr) {
              ShowWindow(state->interactive_hwnd, SW_HIDE);
            }
            ResolveInteractivePendingResults(state, false);
            return S_OK;
          }

          ComPtr<ICoreWebView2> webview;
          if (FAILED(ctrl->get_CoreWebView2(webview.Put())) || !webview) {
            ctrl->Close();
            ShowWindow(state->interactive_hwnd, SW_HIDE);
            ResolveInteractivePendingResults(state, false);
            return S_OK;
          }

          if (!state->interactive_open_requested ||
              !ConfigureSandboxedWebView(state, webview.Get(),
                                         state->pending_interactive.enable_js,
                                         /*track_snapshot_nav=*/false)) {
            ctrl->Close();
            HideInteractiveWindow(state);
            return S_OK;
          }
          state->interactive_controller =
              ComPtr<ICoreWebView2Controller>::CopyFrom(ctrl);
          state->interactive_webview = std::move(webview);
          PrepareInteractiveView(state);
          return S_OK;
        });

    const HRESULT start_hr = env->CreateCoreWebView2Controller(
        locked->interactive_hwnd, ctrl_handler.Get());
    if (FAILED(start_hr)) {
      locked->interactive_controller_creating = false;
      ShowWindow(locked->interactive_hwnd, SW_HIDE);
      ResolveInteractivePendingResults(locked, false);
    }
  });
}

void CompleteActiveSnapshot(const std::shared_ptr<HostState>& host,
                            const EncodableValue* value) {
  if (!host || !host->active_snapshot || host->active_snapshot->finished) {
    return;
  }
  auto req = std::move(host->active_snapshot);
  req->finished = true;

  if (host->snapshot_hwnd != nullptr) {
    KillTimer(host->snapshot_hwnd, kTimerSnapshotSettle);
    KillTimer(host->snapshot_hwnd, kTimerSnapshotDeadline);
  }

  if (req->result) {
    if (value != nullptr) {
      req->result->Success(*value);
    } else {
      req->result->Success();
    }
    req->result.reset();
  }

  if (host->shutdown) {
    return;
  }

  if (!host->snapshot_queue.empty()) {
    StartNextSnapshot(host);
  } else {
    if (host->snapshot_webview) {
      host->snapshot_webview->Stop();
      host->snapshot_webview->NavigateToString(L"");
    }
    if (host->snapshot_controller) {
      host->snapshot_controller->put_IsVisible(FALSE);
    }
    if (host->snapshot_hwnd != nullptr) {
      ShowWindow(host->snapshot_hwnd, SW_HIDE);
    }
  }
}

void BeginActiveSnapshotNavigation(const std::shared_ptr<HostState>& host,
                                   uint64_t expected_generation) {
  if (!host || host->shutdown || !host->active_snapshot ||
      host->active_snapshot->finished ||
      host->active_snapshot->generation != expected_generation) {
    return;
  }
  if (!host->snapshot_webview || !host->snapshot_controller ||
      host->snapshot_hwnd == nullptr) {
    CompleteActiveSnapshot(host, nullptr);
    return;
  }

  SnapshotRequest& req = *host->active_snapshot;
  const int offscreen_x =
      GetSystemMetrics(SM_XVIRTUALSCREEN) - req.width - 1000;
  const int offscreen_y =
      GetSystemMetrics(SM_YVIRTUALSCREEN) - req.height - 1000;
  SetWindowPos(host->snapshot_hwnd, nullptr, offscreen_x, offscreen_y,
               req.width, req.height,
               SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW);

  const RECT bounds = {0, 0, req.width, req.height};
  host->snapshot_controller->put_Bounds(bounds);
  host->snapshot_controller->put_IsVisible(TRUE);

  if (!ApplyScriptEnabled(host->snapshot_webview.Get(), req.enable_js)) {
    CompleteActiveSnapshot(host, nullptr);
    return;
  }
  ApplyControllerBackgroundColor(host->snapshot_controller.Get(), req.has_bg,
                                 req.bg);

  req.navigation_id = 0;
  req.awaiting_navigation_start = true;
  host->snapshot_webview->Stop();
  const HRESULT hr = host->snapshot_webview->NavigateToString(req.html.c_str());
  if (FAILED(hr)) {
    CompleteActiveSnapshot(host, nullptr);
  }
}

void OnSnapshotSettleTimer(const std::shared_ptr<HostState>& host) {
  if (!host || host->snapshot_hwnd == nullptr) {
    return;
  }
  KillTimer(host->snapshot_hwnd, kTimerSnapshotSettle);
  if (host->shutdown || !host->active_snapshot ||
      host->active_snapshot->finished ||
      host->active_snapshot->capture_started || !host->snapshot_webview) {
    return;
  }

  host->active_snapshot->capture_started = true;
  const uint64_t gen = host->active_snapshot->generation;

  ComPtr<IStream> stream;
  if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, stream.Put())) || !stream) {
    CompleteActiveSnapshot(host, nullptr);
    return;
  }

  std::weak_ptr<HostState> weak_host = host;
  auto capture_handler =
      MakeHandler1<ICoreWebView2CapturePreviewCompletedHandler, HRESULT>(
          [weak_host, gen, stream](HRESULT hr) -> HRESULT {
            auto locked = weak_host.lock();
            if (!locked || locked->shutdown || !locked->active_snapshot ||
                locked->active_snapshot->finished ||
                locked->active_snapshot->generation != gen) {
              return S_OK;
            }
            if (FAILED(hr) ||
                GetTickCount64() >= locked->active_snapshot->deadline) {
              CompleteActiveSnapshot(locked, nullptr);
              return S_OK;
            }
            std::vector<uint8_t> png_bytes = ReadStreamBytes(stream.Get());
            if (png_bytes.empty() ||
                GetTickCount64() >= locked->active_snapshot->deadline) {
              CompleteActiveSnapshot(locked, nullptr);
              return S_OK;
            }
            EncodableValue payload(std::move(png_bytes));
            CompleteActiveSnapshot(locked, &payload);
            return S_OK;
          });

  const HRESULT start_hr = host->snapshot_webview->CapturePreview(
      COREWEBVIEW2_CAPTURE_PREVIEW_IMAGE_FORMAT_PNG, stream.Get(),
      capture_handler.Get());
  if (FAILED(start_hr)) {
    CompleteActiveSnapshot(host, nullptr);
  }
}

void OnSnapshotDeadlineTimer(const std::shared_ptr<HostState>& host) {
  if (!host || host->snapshot_hwnd == nullptr || !host->active_snapshot ||
      GetTickCount64() < host->active_snapshot->deadline) {
    return;
  }
  KillTimer(host->snapshot_hwnd, kTimerSnapshotDeadline);
  KillTimer(host->snapshot_hwnd, kTimerSnapshotSettle);
  if (host->snapshot_controller) {
    host->snapshot_controller->Close();
    host->snapshot_controller.Reset();
    host->snapshot_webview.Reset();
  }
  CompleteActiveSnapshot(host, nullptr);
}

void StartNextSnapshot(const std::shared_ptr<HostState>& host) {
  if (!host || host->shutdown || host->active_snapshot ||
      host->snapshot_queue.empty()) {
    return;
  }

  const auto now = GetTickCount64();
  while (!host->snapshot_queue.empty() &&
         host->snapshot_queue.front()->deadline <= now) {
    host->snapshot_queue.front()->result->Success();
    host->snapshot_queue.pop_front();
  }
  if (host->snapshot_queue.empty()) {
    if (host->snapshot_controller) host->snapshot_controller->put_IsVisible(FALSE);
    if (host->snapshot_hwnd != nullptr) ShowWindow(host->snapshot_hwnd, SW_HIDE);
    return;
  }

  host->active_snapshot = std::move(host->snapshot_queue.front());
  host->snapshot_queue.pop_front();
  const uint64_t gen = ++host->snapshot_generation;
  host->active_snapshot->generation = gen;

  if (!EnsureSnapshotWindow(host, host->active_snapshot->width,
                            host->active_snapshot->height)) {
    CompleteActiveSnapshot(host, nullptr);
    return;
  }

  const auto remaining =
      host->active_snapshot->deadline - now;
  if (SetTimer(host->snapshot_hwnd, kTimerSnapshotDeadline,
               static_cast<UINT>(remaining), nullptr) == 0) {
    CompleteActiveSnapshot(host, nullptr);
    return;
  }

  if (host->snapshot_webview && host->snapshot_controller) {
    BeginActiveSnapshotNavigation(host, gen);
    return;
  }

  if (host->snapshot_controller_creating) {
    return;
  }
  host->snapshot_controller_creating = true;

  std::weak_ptr<HostState> weak_host = host;
  EnsureEnvironment(host, [weak_host](ICoreWebView2Environment* env) {
    auto locked = weak_host.lock();
    if (!locked) {
      return;
    }
    if (locked->shutdown || env == nullptr ||
        locked->snapshot_hwnd == nullptr) {
      locked->snapshot_controller_creating = false;
      CompleteActiveSnapshot(locked, nullptr);
      return;
    }

    auto ctrl_handler = MakeHandler2<
        ICoreWebView2CreateCoreWebView2ControllerCompletedHandler, HRESULT,
        ICoreWebView2Controller*>(
        [weak_host](HRESULT hr, ICoreWebView2Controller* ctrl) -> HRESULT {
          auto state = weak_host.lock();
          if (!state) {
            if (ctrl != nullptr) {
              ctrl->Close();
            }
            return S_OK;
          }
          state->snapshot_controller_creating = false;
          if (state->shutdown || FAILED(hr) || ctrl == nullptr ||
              state->snapshot_hwnd == nullptr) {
            if (ctrl != nullptr) {
              ctrl->Close();
            }
            CompleteActiveSnapshot(state, nullptr);
            return S_OK;
          }

          ComPtr<ICoreWebView2> webview;
          if (FAILED(ctrl->get_CoreWebView2(webview.Put())) || !webview) {
            ctrl->Close();
            CompleteActiveSnapshot(state, nullptr);
            return S_OK;
          }

          if (!ConfigureSandboxedWebView(state, webview.Get(),
                                         /*enable_js=*/false,
                                         /*track_snapshot_nav=*/true)) {
            ctrl->Close();
            CompleteActiveSnapshot(state, nullptr);
            return S_OK;
          }
          state->snapshot_controller =
              ComPtr<ICoreWebView2Controller>::CopyFrom(ctrl);
          state->snapshot_webview = std::move(webview);

          auto completed_handler =
              MakeHandler2<ICoreWebView2NavigationCompletedEventHandler,
                           ICoreWebView2*,
                           ICoreWebView2NavigationCompletedEventArgs*>(
                  [weak_host](
                      ICoreWebView2*,
                      ICoreWebView2NavigationCompletedEventArgs* args)
                      -> HRESULT {
                    auto locked_state = weak_host.lock();
                    if (!locked_state || locked_state->shutdown ||
                        !locked_state->active_snapshot ||
                        locked_state->active_snapshot->finished ||
                        locked_state->active_snapshot->capture_started ||
                        locked_state->active_snapshot
                            ->awaiting_navigation_start) {
                      return S_OK;
                    }
                    UINT64 nav_id = 0;
                    if (args == nullptr ||
                        FAILED(args->get_NavigationId(&nav_id)) ||
                        nav_id !=
                            locked_state->active_snapshot->navigation_id) {
                      return S_OK;
                    }
                    BOOL is_success = FALSE;
                    if (FAILED(args->get_IsSuccess(&is_success)) ||
                        is_success == FALSE) {
                      CompleteActiveSnapshot(locked_state, nullptr);
                      return S_OK;
                    }
                    if (locked_state->snapshot_hwnd != nullptr) {
                      SetTimer(locked_state->snapshot_hwnd,
                               kTimerSnapshotSettle, kSnapshotSettleDelayMs,
                               nullptr);
                    }
                    return S_OK;
                  });
          EventRegistrationToken completed_token{};
          state->snapshot_webview->add_NavigationCompleted(
              completed_handler.Get(), &completed_token);

          if (state->active_snapshot && !state->active_snapshot->finished) {
            BeginActiveSnapshotNavigation(state,
                                          state->active_snapshot->generation);
          } else if (!state->snapshot_queue.empty()) {
            StartNextSnapshot(state);
          } else {
            state->snapshot_controller->put_IsVisible(FALSE);
            ShowWindow(state->snapshot_hwnd, SW_HIDE);
          }
          return S_OK;
        });

    const HRESULT start_hr = env->CreateCoreWebView2Controller(
        locked->snapshot_hwnd, ctrl_handler.Get());
    if (FAILED(start_hr)) {
      locked->snapshot_controller_creating = false;
      CompleteActiveSnapshot(locked, nullptr);
    }
  });
}

void HandleRenderSnapshot(const std::shared_ptr<HostState>& host,
                          const EncodableMap* args,
                          std::unique_ptr<Result> result) {
  if (!IsWebView2RuntimeAvailable()) {
    result->Success();
    return;
  }
  if (args == nullptr) {
    result->Error("invalid-args", "Expected argument map for renderSnapshot.");
    return;
  }
  const std::string* html_utf8 = ReadOptionalString(*args, "html");
  if (html_utf8 == nullptr) {
    result->Error("invalid-args", "Missing html string for renderSnapshot.");
    return;
  }

  auto req = std::make_unique<SnapshotRequest>();
  req->deadline = GetTickCount64() + kRenderDeadlineMs;
  req->html = Utf16FromUtf8(*html_utf8);
  req->width =
      ReadClampedInt(*args, "width", kDefaultSnapshotWidth, 64, 2048);
  req->height =
      ReadClampedInt(*args, "height", kDefaultSnapshotHeight, 64, 2048);
  // Defense-in-depth: inline snapshots default to JavaScript disabled.
  req->enable_js = ReadBool(*args, "enableJavascript", false);
  req->has_bg = ParseBackgroundColor(*args, &req->bg);
  req->result = std::move(result);

  if (host->snapshot_queue.size() == kMaxQueuedSnapshots) {
    host->snapshot_queue.front()->result->Success();
    host->snapshot_queue.pop_front();
  }
  host->snapshot_queue.push_back(std::move(req));
  if (!host->active_snapshot) {
    StartNextSnapshot(host);
  }
}

void HandleMethodCall(const flutter::MethodCall<EncodableValue>& call,
                      std::unique_ptr<Result> result) {
  auto host = g_host;
  if (!host || host->shutdown) {
    result->Success();
    return;
  }
  const std::string& method = call.method_name();
  const auto* args = std::get_if<EncodableMap>(call.arguments());

  if (method == "isAvailable") {
    result->Success(EncodableValue(IsWebView2RuntimeAvailable()));
  } else if (method == "openInteractive") {
    HandleOpenInteractive(host, args, std::move(result));
  } else if (method == "closeInteractive") {
    HideInteractiveWindow(host);
    result->Success();
  } else if (method == "renderSnapshot") {
    HandleRenderSnapshot(host, args, std::move(result));
  } else {
    result->NotImplemented();
  }
}

#else  // !AGP_HAS_WEBVIEW2

std::unique_ptr<flutter::MethodChannel<EncodableValue>> g_fallback_channel;

void HandleFallbackMethodCall(const flutter::MethodCall<EncodableValue>& call,
                              std::unique_ptr<Result> result) {
  const std::string& method = call.method_name();
  if (method == "isAvailable") {
    result->Success(EncodableValue(false));
  } else if (method == "openInteractive") {
    result->Success(EncodableValue(false));
  } else if (method == "closeInteractive" || method == "renderSnapshot") {
    result->Success();
  } else {
    result->NotImplemented();
  }
}

#endif  // AGP_HAS_WEBVIEW2

}  // namespace

void RegisterVisualWebView(flutter::BinaryMessenger* messenger,
                           HWND main_window) {
  ShutdownVisualWebView();
  if (messenger == nullptr) {
    return;
  }

#ifdef AGP_HAS_WEBVIEW2
  auto host = std::make_shared<HostState>();
  host->main_window = main_window;
  host->channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  host->channel->SetMethodCallHandler(HandleMethodCall);
  g_host = std::move(host);
#else
  (void)main_window;
  g_fallback_channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  g_fallback_channel->SetMethodCallHandler(HandleFallbackMethodCall);
#endif
}

void ShutdownVisualWebView() {
#ifdef AGP_HAS_WEBVIEW2
  auto host = std::move(g_host);
  g_host.reset();
  if (!host) {
    return;
  }
  host->shutdown = true;

  if (host->channel) {
    host->channel->SetMethodCallHandler(nullptr);
    host->channel.reset();
  }

  host->env_waiters.clear();
  ResolveInteractivePendingResults(host, false);

  if (host->active_snapshot && !host->active_snapshot->finished) {
    host->active_snapshot->finished = true;
    if (host->active_snapshot->result) {
      host->active_snapshot->result->Success();
      host->active_snapshot->result.reset();
    }
  }
  host->active_snapshot.reset();

  while (!host->snapshot_queue.empty()) {
    auto queued = std::move(host->snapshot_queue.front());
    host->snapshot_queue.pop_front();
    if (queued && !queued->finished) {
      queued->finished = true;
      if (queued->result) {
        queued->result->Success();
        queued->result.reset();
      }
    }
  }

  if (host->snapshot_hwnd != nullptr) {
    KillTimer(host->snapshot_hwnd, kTimerSnapshotSettle);
    KillTimer(host->snapshot_hwnd, kTimerSnapshotDeadline);
  }

  if (host->interactive_controller) {
    host->interactive_controller->Close();
    host->interactive_controller.Reset();
  }
  host->interactive_webview.Reset();

  if (host->snapshot_controller) {
    host->snapshot_controller->Close();
    host->snapshot_controller.Reset();
  }
  host->snapshot_webview.Reset();

  host->environment.Reset();

  if (host->interactive_hwnd != nullptr) {
    SetWindowLongPtrW(host->interactive_hwnd, GWLP_USERDATA, 0);
    DestroyWindow(host->interactive_hwnd);
    host->interactive_hwnd = nullptr;
  }
  if (host->snapshot_hwnd != nullptr) {
    SetWindowLongPtrW(host->snapshot_hwnd, GWLP_USERDATA, 0);
    DestroyWindow(host->snapshot_hwnd);
    host->snapshot_hwnd = nullptr;
  }

  if (host->interactive_bg_brush != nullptr) {
    DeleteObject(host->interactive_bg_brush);
    host->interactive_bg_brush = nullptr;
  }

  if (!host->user_data_folder.empty()) {
    DeleteDirectoryRecursive(host->user_data_folder);
    host->user_data_folder.clear();
  }
#else
  if (g_fallback_channel) {
    g_fallback_channel->SetMethodCallHandler(nullptr);
    g_fallback_channel.reset();
  }
#endif
}

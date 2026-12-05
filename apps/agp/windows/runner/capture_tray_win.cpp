#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "capture_tray_win.h"

#include <dwmapi.h>
#include <shellapi.h>
#include <windowsx.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cwctype>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "resource.h"
#include "screen_privacy_win.h"

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using MethodCall = flutter::MethodCall<EncodableValue>;
using MethodResult = flutter::MethodResult<EncodableValue>;
using MethodResultFunctions = flutter::MethodResultFunctions<EncodableValue>;

constexpr char kChannelName[] = "org.agp.notebook/desktop_capture";
constexpr wchar_t kCompanionClassName[] = L"AGP_CAPTURE_COMPANION_WINDOW";
constexpr wchar_t kAppTitle[] = L"Duo";
constexpr wchar_t kCompanionTitle[] = L"AGP Meeting capture";

// Distinct from kAudioCaptureMessage (WM_APP + 0x41).
constexpr UINT kTrayCallbackMessage = WM_APP + 0x42;
constexpr UINT kTrayIconId = 1;
constexpr UINT_PTR kTimerElapsedId = 1;
// Hides the latest Heads Up line after kHeadsUpNoteMs.
constexpr UINT_PTR kTimerHeadsUpNoteId = 2;
constexpr UINT kHeadsUpNoteMs = 8000;

// Private WM_COMMAND IDs for the system tray context menu.
constexpr UINT kCmdTrayFirst = 0x7100;
constexpr UINT kCmdTrayOpen = 0x7101;
constexpr UINT kCmdTrayToggleCompanion = 0x7102;
constexpr UINT kCmdTrayStart = 0x7103;
constexpr UINT kCmdTrayPauseResume = 0x7104;
constexpr UINT kCmdTrayStop = 0x7105;
constexpr UINT kCmdTrayQuit = 0x7106;
constexpr UINT kCmdTrayLast = 0x710F;

// Child control ID inside the companion window.
constexpr int kCtrlNotesEdit = 101;

// DWM attributes defined numerically so builds stay compatible across Win10/11
// SDK versions without colliding with SDK enum declarations.
constexpr DWORD kDwmAttrUseImmersiveDarkMode = 20;
constexpr DWORD kDwmAttrWindowCornerPreference = 33;
constexpr DWORD kDwmAttrBorderColor = 34;
constexpr DWORD kDwmCornerRound = 2;

// Warm Editorial light defaults used until Flutter pushes the active theme.
struct ThemePalette {
  COLORREF background = RGB(0xF7, 0xF5, 0xF0);
  COLORREF surface = RGB(0xFF, 0xFF, 0xFF);
  COLORREF border = RGB(0xE6, 0xE1, 0xD6);
  COLORREF text_primary = RGB(0x1F, 0x1D, 0x1A);
  COLORREF text_secondary = RGB(0x6E, 0x68, 0x5F);
  COLORREF accent = RGB(0xB8, 0x51, 0x30);
  COLORREF accent_foreground = RGB(0xFF, 0xFF, 0xFF);
  COLORREF danger = RGB(0xC9, 0x4A, 0x4A);
  COLORREF companion = RGB(0x9D, 0xB8, 0x4A);
  COLORREF companion_ink = RGB(0x1F, 0x1D, 0x1A);
  COLORREF recording = RGB(0xC9, 0x4A, 0x4A);
  bool is_dark = false;
};

enum class ButtonId {
  kNone = 0,
  kClose,
  kPin,
  kHeadsUp,
  kNotesToggle,
  kPauseResume,
  kDismiss,
  kPrimary,
  kAnchor,
  kNotesCancel,
  kNotesSave,
};

enum class PillStyle {
  kPrimary,
  kDanger,
  kSecondary,
  kGhost,
  kAccentTint,
  kCloseCircle,
  kCheckbox,
};

struct PillButton {
  ButtonId id = ButtonId::kNone;
  RECT rect{};
  std::wstring label;
  PillStyle style = PillStyle::kSecondary;
  bool visible = false;
  bool enabled = true;
  bool active = false;
};

int HexNibble(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
  if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
  return 0;
}

bool ParseHexColor(const std::string& raw, COLORREF* out) {
  if (out == nullptr) return false;
  size_t start = 0;
  while (start < raw.size() &&
         std::isspace(static_cast<unsigned char>(raw[start])) != 0) {
    ++start;
  }
  size_t end = raw.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(raw[end - 1])) != 0) {
    --end;
  }
  const size_t len = end - start;
  if (len != 4 && len != 7) return false;
  if (raw[start] != '#') return false;
  for (size_t i = 1; i < len; ++i) {
    if (std::isxdigit(static_cast<unsigned char>(raw[start + i])) == 0) {
      return false;
    }
  }
  int r = 0;
  int g = 0;
  int b = 0;
  if (len == 4) {
    const int rn = HexNibble(raw[start + 1]);
    const int gn = HexNibble(raw[start + 2]);
    const int bn = HexNibble(raw[start + 3]);
    r = (rn << 4) | rn;
    g = (gn << 4) | gn;
    b = (bn << 4) | bn;
  } else {
    r = (HexNibble(raw[start + 1]) << 4) | HexNibble(raw[start + 2]);
    g = (HexNibble(raw[start + 3]) << 4) | HexNibble(raw[start + 4]);
    b = (HexNibble(raw[start + 5]) << 4) | HexNibble(raw[start + 6]);
  }
  *out = RGB(static_cast<BYTE>(r), static_cast<BYTE>(g), static_cast<BYTE>(b));
  return true;
}

bool InferDarkFromColor(COLORREF color) {
  const double luminance =
      (0.299 * static_cast<double>(GetRValue(color)) +
       0.587 * static_cast<double>(GetGValue(color)) +
       0.114 * static_cast<double>(GetBValue(color))) /
      255.0;
  return luminance < 0.5;
}

COLORREF BlendColor(COLORREF base, COLORREF overlay, int alpha) {
  const int clamped = std::clamp(alpha, 0, 255);
  const int inv = 255 - clamped;
  const int r = (static_cast<int>(GetRValue(base)) * inv +
                 static_cast<int>(GetRValue(overlay)) * clamped + 127) /
                255;
  const int g = (static_cast<int>(GetGValue(base)) * inv +
                 static_cast<int>(GetGValue(overlay)) * clamped + 127) /
                255;
  const int b = (static_cast<int>(GetBValue(base)) * inv +
                 static_cast<int>(GetBValue(overlay)) * clamped + 127) /
                255;
  return RGB(static_cast<BYTE>(r), static_cast<BYTE>(g), static_cast<BYTE>(b));
}

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int needed = MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) return {};
  std::wstring out(static_cast<size_t>(needed), L'\0');
  const int converted = MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), out.data(),
      needed);
  if (converted <= 0) return {};
  return out;
}

std::string Utf8FromUtf16Local(const std::wstring& utf16) {
  if (utf16.empty()) return {};
  const int needed = WideCharToMultiByte(
      CP_UTF8, 0, utf16.data(), static_cast<int>(utf16.size()), nullptr, 0,
      nullptr, nullptr);
  if (needed <= 0) return {};
  std::string out(static_cast<size_t>(needed), '\0');
  const int converted = WideCharToMultiByte(
      CP_UTF8, 0, utf16.data(), static_cast<int>(utf16.size()), out.data(),
      needed, nullptr, nullptr);
  if (converted <= 0) return {};
  return out;
}

void CopyWideBounded(wchar_t* dest, size_t capacity, const std::wstring& src) {
  if (dest == nullptr || capacity == 0) return;
  const size_t count = std::min(src.size(), capacity - 1);
  for (size_t i = 0; i < count; ++i) {
    dest[i] = src[i];
  }
  dest[count] = L'\0';
}

std::wstring FormatElapsedWide(int64_t total_seconds) {
  if (total_seconds < 0) total_seconds = 0;
  const long long hours = static_cast<long long>(total_seconds / 3600);
  const long long minutes = static_cast<long long>((total_seconds % 3600) / 60);
  const long long seconds = static_cast<long long>(total_seconds % 60);
  char buf[32];
  if (hours > 0) {
    std::snprintf(buf, sizeof(buf), "%lld:%02lld:%02lld", hours, minutes,
                  seconds);
  } else {
    std::snprintf(buf, sizeof(buf), "%02lld:%02lld", minutes, seconds);
  }
  return Utf16FromUtf8(std::string(buf));
}

std::string ReadString(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(key));
  if (it == map.end()) return {};
  if (const auto* value = std::get_if<std::string>(&it->second)) {
    return *value;
  }
  return {};
}

bool ReadBool(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(key));
  if (it == map.end()) return false;
  if (const auto* value = std::get_if<bool>(&it->second)) {
    return *value;
  }
  return false;
}

std::optional<int64_t> ReadInt(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(key));
  if (it == map.end()) return std::nullopt;
  if (const auto* v32 = std::get_if<int32_t>(&it->second)) {
    return static_cast<int64_t>(*v32);
  }
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) {
    return *v64;
  }
  return std::nullopt;
}

UINT QueryWindowDpi(HWND hwnd) {
  using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32 != nullptr) {
    const auto fn = reinterpret_cast<GetDpiForWindowFn>(
        GetProcAddress(user32, "GetDpiForWindow"));
    if (fn != nullptr && hwnd != nullptr) {
      const UINT dpi = fn(hwnd);
      if (dpi > 0) return dpi;
    }
  }
  HDC dc = GetDC(hwnd);
  UINT dpi = 96;
  if (dc != nullptr) {
    const int log_x = GetDeviceCaps(dc, LOGPIXELSX);
    if (log_x > 0) dpi = static_cast<UINT>(log_x);
    ReleaseDC(hwnd, dc);
  }
  return dpi;
}

// Creates a crisp 32-bit ARGB crimson dot icon for the recording tray state.
HICON CreateRecordingTrayIcon() {
  const int width = std::max(16, GetSystemMetrics(SM_CXSMICON));
  const int height = std::max(16, GetSystemMetrics(SM_CYSMICON));

  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = width;
  bmi.bmiHeader.biHeight = -height;  // Top-down DIB.
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HDC screen_dc = GetDC(nullptr);
  if (screen_dc == nullptr) return nullptr;
  HBITMAP color_bmp =
      CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  ReleaseDC(nullptr, screen_dc);
  if (color_bmp == nullptr || bits == nullptr) {
    if (color_bmp != nullptr) DeleteObject(color_bmp);
    return nullptr;
  }

  auto* pixels = static_cast<uint32_t*>(bits);
  const double cx = (static_cast<double>(width) - 1.0) * 0.5;
  const double cy = (static_cast<double>(height) - 1.0) * 0.5;
  const double outer_r = static_cast<double>(std::min(width, height)) * 0.44;
  const double inner_r = outer_r * 0.78;

  for (int y = 0; y < height; ++y) {
    for (int x = 0; x < width; ++x) {
      const double dx = static_cast<double>(x) - cx;
      const double dy = static_cast<double>(y) - cy;
      const double dist = std::sqrt(dx * dx + dy * dy);
      double alpha = 0.0;
      double r = 0.0;
      double g = 0.0;
      double b = 0.0;

      if (dist <= outer_r + 0.75) {
        const double outer_cov =
            std::clamp(outer_r + 0.5 - dist, 0.0, 1.0);
        const double inner_cov =
            std::clamp(inner_r + 0.5 - dist, 0.0, 1.0);
        // Subtle white ring around a rich crimson recording dot.
        const double ring_r = 255.0;
        const double ring_g = 250.0;
        const double ring_b = 246.0;
        const double dot_r = 217.0;
        const double dot_g = 56.0;
        const double dot_b = 56.0;
        r = ring_r * (1.0 - inner_cov) + dot_r * inner_cov;
        g = ring_g * (1.0 - inner_cov) + dot_g * inner_cov;
        b = ring_b * (1.0 - inner_cov) + dot_b * inner_cov;
        alpha = outer_cov;
      }

      const uint8_t a8 = static_cast<uint8_t>(std::clamp(alpha * 255.0, 0.0, 255.0));
      const uint8_t r8 = static_cast<uint8_t>(std::clamp(r * alpha, 0.0, 255.0));
      const uint8_t g8 = static_cast<uint8_t>(std::clamp(g * alpha, 0.0, 255.0));
      const uint8_t b8 = static_cast<uint8_t>(std::clamp(b * alpha, 0.0, 255.0));
      pixels[static_cast<size_t>(y) * static_cast<size_t>(width) +
             static_cast<size_t>(x)] =
          (static_cast<uint32_t>(a8) << 24) |
          (static_cast<uint32_t>(r8) << 16) |
          (static_cast<uint32_t>(g8) << 8) |
          static_cast<uint32_t>(b8);
    }
  }

  HBITMAP mask_bmp = CreateBitmap(width, height, 1, 1, nullptr);
  if (mask_bmp == nullptr) {
    DeleteObject(color_bmp);
    return nullptr;
  }

  ICONINFO icon_info{};
  icon_info.fIcon = TRUE;
  icon_info.hbmColor = color_bmp;
  icon_info.hbmMask = mask_bmp;
  HICON icon = CreateIconIndirect(&icon_info);

  DeleteObject(color_bmp);
  DeleteObject(mask_bmp);
  return icon;
}

size_t CountUnicodeCodePoints(const std::wstring& text) {
  size_t count = 0;
  for (size_t i = 0; i < text.size(); ++i) {
    const wchar_t ch = text[i];
    if (ch >= 0xDC00 && ch <= 0xDFFF) {
      // Skip low surrogate of a surrogate pair.
      continue;
    }
    ++count;
  }
  return count;
}

std::wstring NormalizeLineEndings(const std::wstring& input) {
  std::wstring out;
  out.reserve(input.size());
  for (size_t i = 0; i < input.size(); ++i) {
    if (input[i] == L'\r') {
      if (i + 1 < input.size() && input[i + 1] == L'\n') {
        ++i;
      }
      out.push_back(L'\n');
    } else {
      out.push_back(input[i]);
    }
  }
  return out;
}

bool IsBlankWide(const std::wstring& text) {
  for (const wchar_t ch : text) {
    if (std::iswspace(static_cast<wint_t>(ch)) == 0) {
      return false;
    }
  }
  return true;
}

struct CaptureTrayWin {
  HWND main_window = nullptr;
  HWND companion_hwnd = nullptr;
  HWND edit_hwnd = nullptr;
  UINT taskbar_created_msg = 0;
  UINT dpi = 96;

  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
  std::shared_ptr<bool> alive = std::make_shared<bool>(true);

  // Tray icon resources.
  HICON idle_icon = nullptr;
  bool owns_idle_icon = false;
  HICON recording_icon = nullptr;
  bool tray_added = false;
  bool showing_recording_icon = false;
  std::wstring last_tray_tip;

  // Theme & GDI objects.
  ThemePalette palette;
  HFONT heading_font = nullptr;
  HFONT detail_font = nullptr;
  HFONT button_font = nullptr;
  HFONT timer_font = nullptr;
  HFONT meta_font = nullptr;
  HBRUSH edit_bg_brush = nullptr;

  // Capture & offer state (synced from Dart 'update').
  bool ready = false;
  bool can_start = false;
  bool can_stop = false;
  bool can_pause = false;
  bool can_resume = false;
  bool hidden_to_tray = false;
  bool quitting_from_tray = false;
  bool allow_exit = false;
  bool companion_requested = false;
  bool companion_pinned = true;
  std::string state = "idle";
  std::string offer_id;
  std::string offer_application;
  bool offer_verified_joined = false;
  std::string error_message;
  std::string capture_id;
  std::string timer_capture_id;
  int64_t heads_up_count = 0;
  // The latest Heads Up item ("Decision" / title), shown for a few seconds.
  std::wstring heads_up_note_kind;
  std::wstring heads_up_note_title;
  RECT heads_up_note_rect{};
  RECT duo_rect{};

  // Elapsed timer & recording pulse.
  uint64_t elapsed_accumulated_ms = 0;
  uint64_t segment_started_ms = 0;
  bool timer_running = false;
  bool pulse_dim = false;
  size_t last_timer_text_len = 0;

  // Inline quick-note state.
  bool notes_panel_visible = false;
  std::string notes_meeting;
  bool draft_started = false;
  bool draft_dirty = false;
  bool anchor_pending = false;
  bool anchor_visible = false;
  bool anchor_checked = true;
  std::wstring anchor_label;
  std::wstring notes_status;
  uint32_t draft_generation = 0;
  bool note_busy = false;
  bool ignore_editor = false;
  bool editor_focused = false;

  // Companion window positioning & interactive hit state.
  bool companion_positioned = false;
  bool user_moved = false;
  bool tracking_mouse = false;
  ButtonId hovered_button = ButtonId::kNone;
  ButtonId pressed_button = ButtonId::kNone;

  // Computed layout rects.
  int card_width = 360;
  int card_height = 140;
  RECT dot_rect{};
  bool dot_visible = false;
  RECT heading_rect{};
  RECT timer_rect{};
  bool timer_visible = false;
  RECT detail_rect{};
  bool detail_visible = false;
  std::wstring detail_text;
  bool detail_is_error = false;
  int divider1_y = 0;
  int divider2_y = 0;
  RECT notes_caption_rect{};
  RECT editor_frame_rect{};
  RECT notes_status_rect{};
  std::vector<PillButton> buttons;

  int Scale(int dip) const {
    return MulDiv(dip, static_cast<int>(dpi), 96);
  }

  bool IsRecording() const { return state == "recording"; }
  bool IsPaused() const { return state == "paused"; }
  bool IsPausing() const { return state == "pausing"; }
  bool IsStarting() const { return state == "starting" || state == "resuming"; }
  bool IsStopping() const { return state == "stopping"; }
  bool HasActiveCaptureSession() const {
    return IsRecording() || IsPaused() || IsPausing() || state == "resuming" ||
           IsStopping();
  }
  bool KeepDraft() const { return draft_dirty || note_busy; }

  bool ShouldKeepAliveInTray() const {
    return IsRecording() || IsPaused() || IsPausing() || IsStarting() ||
           IsStopping() || KeepDraft();
  }

  bool HasActiveUi() const {
    return !offer_id.empty() || IsRecording() || IsPaused() || IsPausing() ||
           IsStarting() || IsStopping() || !error_message.empty() ||
           KeepDraft() || companion_requested;
  }

  std::wstring StatusLabel() const {
    if (IsRecording()) return L"Recording meeting";
    if (IsPaused()) return L"Recording paused";
    if (IsPausing()) return L"Pausing capture\u2026";
    if (KeepDraft() && capture_id.empty() && !IsStopping()) {
      return L"Save meeting note";
    }
    if (IsStarting()) return L"Starting capture\u2026";
    if (IsStopping()) return L"Stopping capture\u2026";
    if (!offer_id.empty()) return L"Capture this meeting?";
    if (!error_message.empty()) return L"Meeting capture needs attention";
    return L"Meeting capture idle";
  }

  int64_t CurrentElapsedSeconds() const {
    uint64_t total_ms = elapsed_accumulated_ms;
    if (segment_started_ms > 0) {
      const uint64_t now = GetTickCount64();
      if (now > segment_started_ms) {
        total_ms += (now - segment_started_ms);
      }
    }
    return static_cast<int64_t>(total_ms / 1000);
  }

  void SendMethod(const std::string& method,
                  std::unique_ptr<EncodableValue> args = nullptr,
                  std::unique_ptr<MethodResult> result = nullptr) {
    if (!channel) return;
    channel->InvokeMethod(method, std::move(args), std::move(result));
  }

  void SendOfferAction(const std::string& method) {
    if (offer_id.empty()) return;
    SendMethod(method, std::make_unique<EncodableValue>(offer_id));
  }

  void ShowMainWindow() {
    hidden_to_tray = false;
    if (main_window == nullptr || IsWindow(main_window) == FALSE) return;
    if (IsIconic(main_window) != FALSE) {
      ShowWindow(main_window, SW_RESTORE);
    } else {
      ShowWindow(main_window, SW_SHOW);
    }
    SetForegroundWindow(main_window);
    BringWindowToTop(main_window);
  }

  void QuitFromTray() {
    if (quitting_from_tray) return;
    quitting_from_tray = true;
    // Restore the main window before sending WM_CLOSE so a cancelable exit
    // stays visible and recoverable if capture stop fails.
    ShowMainWindow();
    if (main_window != nullptr && IsWindow(main_window) != FALSE) {
      PostMessageW(main_window, WM_CLOSE, 0, 0);
    }
  }

  void DestroyFonts() {
    auto free_font = [](HFONT* font) {
      if (*font != nullptr) {
        DeleteObject(*font);
        *font = nullptr;
      }
    };
    free_font(&heading_font);
    free_font(&detail_font);
    free_font(&button_font);
    free_font(&timer_font);
    free_font(&meta_font);
  }

  void RecreateFonts() {
    DestroyFonts();
    auto make_font = [this](int pt, int weight, const wchar_t* face) -> HFONT {
      const int height = -MulDiv(pt, static_cast<int>(dpi), 72);
      return CreateFontW(height, 0, 0, 0, weight, FALSE, FALSE, FALSE,
                         DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                         CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                         DEFAULT_PITCH | FF_DONTCARE, face);
    };
    heading_font = make_font(10, FW_SEMIBOLD, L"Segoe UI");
    detail_font = make_font(9, FW_NORMAL, L"Segoe UI");
    button_font = make_font(9, FW_SEMIBOLD, L"Segoe UI");
    timer_font = make_font(9, FW_SEMIBOLD, L"Consolas");
    meta_font = make_font(8, FW_SEMIBOLD, L"Segoe UI");
    if (edit_hwnd != nullptr && detail_font != nullptr) {
      SendMessageW(edit_hwnd, WM_SETFONT,
                   reinterpret_cast<WPARAM>(detail_font), TRUE);
    }
  }

  void RecreateThemeBrushes() {
    if (edit_bg_brush != nullptr) {
      DeleteObject(edit_bg_brush);
      edit_bg_brush = nullptr;
    }
    edit_bg_brush = CreateSolidBrush(palette.surface);
  }

  void ApplyDwmAttributes() {
    if (companion_hwnd == nullptr || IsWindow(companion_hwnd) == FALSE) return;
    const BOOL dark = palette.is_dark ? TRUE : FALSE;
    DwmSetWindowAttribute(companion_hwnd, kDwmAttrUseImmersiveDarkMode, &dark,
                          sizeof(dark));
    const DWORD corner = kDwmCornerRound;
    DwmSetWindowAttribute(companion_hwnd, kDwmAttrWindowCornerPreference,
                          &corner, sizeof(corner));
    const COLORREF border_color = palette.border;
    DwmSetWindowAttribute(companion_hwnd, kDwmAttrBorderColor, &border_color,
                          sizeof(border_color));
  }

  void LoadTrayIcons() {
    if (idle_icon == nullptr) {
      const int cx = GetSystemMetrics(SM_CXSMICON);
      const int cy = GetSystemMetrics(SM_CYSMICON);
      HANDLE loaded = LoadImageW(GetModuleHandleW(nullptr),
                                 MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
                                 cx, cy, LR_DEFAULTCOLOR);
      if (loaded != nullptr) {
        idle_icon = static_cast<HICON>(loaded);
        owns_idle_icon = true;
      } else {
        idle_icon = LoadIconW(nullptr, IDI_APPLICATION);
        owns_idle_icon = false;
      }
    }
    if (recording_icon == nullptr) {
      recording_icon = CreateRecordingTrayIcon();
    }
  }

  void DestroyTrayIcons() {
    if (owns_idle_icon && idle_icon != nullptr) {
      DestroyIcon(idle_icon);
    }
    idle_icon = nullptr;
    owns_idle_icon = false;
    if (recording_icon != nullptr) {
      DestroyIcon(recording_icon);
      recording_icon = nullptr;
    }
  }

  std::wstring BuildTrayTooltip() const {
    std::wstring tip = kAppTitle;
    tip += L" \u2014 ";
    tip += StatusLabel();
    if (IsRecording() || IsPaused()) {
      tip += L" (";
      tip += FormatElapsedWide(CurrentElapsedSeconds());
      tip += L")";
    }
    return tip;
  }

  void EnsureTrayIcon() {
    if (main_window == nullptr || IsWindow(main_window) == FALSE || allow_exit) {
      return;
    }
    LoadTrayIcons();
    const bool use_recording = IsRecording() || IsStopping();
    const std::wstring tip = BuildTrayTooltip();
    if (tray_added && showing_recording_icon == use_recording &&
        tip == last_tray_tip) {
      return;
    }
    HICON icon =
        (use_recording && recording_icon != nullptr) ? recording_icon : idle_icon;

    NOTIFYICONDATAW nid{};
    nid.cbSize = sizeof(NOTIFYICONDATAW);
    nid.hWnd = main_window;
    nid.uID = kTrayIconId;
    nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    nid.uCallbackMessage = kTrayCallbackMessage;
    nid.hIcon = icon;
    CopyWideBounded(nid.szTip, sizeof(nid.szTip) / sizeof(nid.szTip[0]), tip);

    if (!tray_added) {
      if (Shell_NotifyIconW(NIM_ADD, &nid) != FALSE) {
        tray_added = true;
        showing_recording_icon = use_recording;
        last_tray_tip = tip;
      }
    } else {
      if (Shell_NotifyIconW(NIM_MODIFY, &nid) != FALSE) {
        showing_recording_icon = use_recording;
        last_tray_tip = tip;
      }
    }
  }

  void UpdateTrayTooltipAndIcon() {
    EnsureTrayIcon();
  }

  void RemoveTrayIcon() {
    if (!tray_added) return;
    NOTIFYICONDATAW nid{};
    nid.cbSize = sizeof(NOTIFYICONDATAW);
    nid.hWnd = main_window;
    nid.uID = kTrayIconId;
    Shell_NotifyIconW(NIM_DELETE, &nid);
    tray_added = false;
    showing_recording_icon = false;
    last_tray_tip.clear();
  }

  void ShowTrayContextMenu() {
    if (main_window == nullptr || IsWindow(main_window) == FALSE) return;
    HMENU menu = CreatePopupMenu();
    if (menu == nullptr) return;

    std::wstring status = StatusLabel();
    if (IsRecording() || IsPaused()) {
      status += L"  (";
      status += FormatElapsedWide(CurrentElapsedSeconds());
      status += L")";
    }
    AppendMenuW(menu, MF_STRING | MF_GRAYED | MF_DISABLED, 0, status.c_str());
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kCmdTrayOpen, L"Open AGP");
    SetMenuDefaultItem(menu, kCmdTrayOpen, FALSE);

    const bool companion_visible =
        companion_hwnd != nullptr && IsWindowVisible(companion_hwnd) != FALSE;
    AppendMenuW(menu, MF_STRING, kCmdTrayToggleCompanion,
                companion_visible ? L"Hide companion window"
                                  : L"Show companion window");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

    AppendMenuW(menu, MF_STRING | (can_start ? MF_ENABLED : MF_GRAYED),
                kCmdTrayStart, L"Start meeting");
    if (can_pause || can_resume) {
      AppendMenuW(menu, MF_STRING | MF_ENABLED, kCmdTrayPauseResume,
                  IsPaused() ? L"Resume capture" : L"Pause capture");
    }
    AppendMenuW(menu, MF_STRING | (can_stop ? MF_ENABLED : MF_GRAYED),
                kCmdTrayStop, L"Stop capture");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kCmdTrayQuit, L"Quit AGP");

    POINT pt{};
    GetCursorPos(&pt);
    // Required per MSDN Q135788 so clicking outside dismisses the popup menu.
    SetForegroundWindow(main_window);
    TrackPopupMenuEx(menu, TPM_RIGHTBUTTON | TPM_LEFTALIGN | TPM_BOTTOMALIGN,
                     pt.x, pt.y, main_window, nullptr);
    PostMessageW(main_window, WM_NULL, 0, 0);
    DestroyMenu(menu);
  }

  void StopElapsedTimer() {
    if (timer_running && companion_hwnd != nullptr &&
        IsWindow(companion_hwnd) != FALSE) {
      KillTimer(companion_hwnd, kTimerElapsedId);
    }
    timer_running = false;
    pulse_dim = false;
  }

  void SyncElapsedTimer(std::optional<int64_t> elapsed_ms = std::nullopt) {
    if (!HasActiveCaptureSession()) {
      StopElapsedTimer();
      elapsed_accumulated_ms = 0;
      segment_started_ms = 0;
      timer_capture_id.clear();
      return;
    }

    if (!capture_id.empty() && timer_capture_id != capture_id) {
      timer_capture_id = capture_id;
      elapsed_accumulated_ms = 0;
      segment_started_ms = 0;
    }

    // Use the controller's clock when present and keep ticking locally between
    // updates. Older controllers only send the capture state.
    if (elapsed_ms && *elapsed_ms >= 0) {
      elapsed_accumulated_ms = static_cast<uint64_t>(*elapsed_ms);
      segment_started_ms = 0;
    }

    if (IsRecording()) {
      if (segment_started_ms == 0) {
        segment_started_ms = GetTickCount64();
      }
      if (!timer_running && companion_hwnd != nullptr &&
          IsWindow(companion_hwnd) != FALSE) {
        if (SetTimer(companion_hwnd, kTimerElapsedId, 1000, nullptr) != 0) {
          timer_running = true;
        }
      }
    } else {
      if (segment_started_ms > 0) {
        const uint64_t now = GetTickCount64();
        if (now > segment_started_ms) {
          elapsed_accumulated_ms += (now - segment_started_ms);
        }
        segment_started_ms = 0;
      }
      StopElapsedTimer();
    }
  }

  void ResetDraft() {
    if (draft_started && !notes_meeting.empty()) {
      EncodableMap args;
      args[EncodableValue("meeting")] = EncodableValue(notes_meeting);
      SendMethod("notesCancel", std::make_unique<EncodableValue>(args));
    }
    draft_dirty = false;
    draft_started = false;
    anchor_pending = false;
    anchor_visible = false;
    anchor_checked = true;
    anchor_label.clear();
    ++draft_generation;
    if (edit_hwnd != nullptr && IsWindow(edit_hwnd) != FALSE) {
      ignore_editor = true;
      SetWindowTextW(edit_hwnd, L"");
      ignore_editor = false;
    }
  }

  void HideCompanion() {
    if (companion_hwnd == nullptr || IsWindow(companion_hwnd) == FALSE) return;
    StopElapsedTimer();
    hovered_button = ButtonId::kNone;
    pressed_button = ButtonId::kNone;
    ShowWindow(companion_hwnd, SW_HIDE);
  }

  void CloseCompanionByUser() {
    companion_requested = false;
    if (!offer_id.empty()) {
      SendOfferAction("dismissOffer");
    } else if (hidden_to_tray) {
      ShowMainWindow();
    }
    HideCompanion();
  }

  void EnsureCompanionCreated();
  void ComputeLayout();
  void ResizeAndPositionCompanion(bool initial_placement);
  void ShowCompanion(bool activate);
  void RefreshCompanionVisuals();
  void PaintCompanion(HDC paint_dc);
  void HandleButtonClick(ButtonId id);
  void HandleEditorChanged();
  void HandleNotesSave();
  void HandleNotesToggle();
  void HandleNotesCancel();
  const PillButton* HitTestButton(POINT pt) const;

  static LRESULT CALLBACK CompanionWndProc(HWND hwnd,
                                           UINT message,
                                           WPARAM wparam,
                                           LPARAM lparam);
};

std::unique_ptr<CaptureTrayWin> g_tray;
bool g_companion_class_registered = false;

void EnsureCompanionClassRegistered() {
  if (g_companion_class_registered) return;
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(WNDCLASSEXW);
  wc.style = CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = CaptureTrayWin::CompanionWndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  wc.hbrBackground = nullptr;
  wc.lpszClassName = kCompanionClassName;
  if (RegisterClassExW(&wc) != 0 || GetLastError() == ERROR_CLASS_ALREADY_EXISTS) {
    g_companion_class_registered = true;
  }
}

void CaptureTrayWin::EnsureCompanionCreated() {
  if (companion_hwnd != nullptr && IsWindow(companion_hwnd) != FALSE) return;
  EnsureCompanionClassRegistered();
  if (!g_companion_class_registered) return;

  dpi = QueryWindowDpi(main_window);
  RecreateFonts();
  RecreateThemeBrushes();

  const int initial_w = Scale(360);
  const int initial_h = Scale(140);
  // Create hidden; never steal focus or appear during normal startup.
  companion_hwnd = CreateWindowExW(
      WS_EX_TOOLWINDOW, kCompanionClassName, kCompanionTitle,
      WS_POPUP | WS_CLIPCHILDREN, CW_USEDEFAULT, CW_USEDEFAULT, initial_w,
      initial_h, nullptr, nullptr, GetModuleHandleW(nullptr), this);
  if (companion_hwnd == nullptr) return;
  SetWindowPos(companion_hwnd, companion_pinned ? HWND_TOPMOST : HWND_NOTOPMOST,
               0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  // The pop-out shows Heads Up and notes, so it is hidden like the main window
  // whether or not it is pinned on top.
  ProtectWindowFromCapture(companion_hwnd);

  dpi = QueryWindowDpi(companion_hwnd);
  RecreateFonts();
  ApplyDwmAttributes();

  edit_hwnd = CreateWindowExW(
      0, L"EDIT", L"",
      WS_CHILD | ES_MULTILINE | ES_AUTOVSCROLL | WS_VSCROLL | ES_WANTRETURN,
      0, 0, 10, 10, companion_hwnd,
      reinterpret_cast<HMENU>(static_cast<INT_PTR>(kCtrlNotesEdit)),
      GetModuleHandleW(nullptr), nullptr);
  if (edit_hwnd != nullptr && detail_font != nullptr) {
    SendMessageW(edit_hwnd, WM_SETFONT, reinterpret_cast<WPARAM>(detail_font),
                 TRUE);
  }
  SyncElapsedTimer();
}

int MeasureTextWidth(HDC hdc, HFONT font, const std::wstring& text) {
  if (text.empty()) return 0;
  HGDIOBJ old_font = SelectObject(hdc, font);
  RECT rc{0, 0, 1000, 100};
  DrawTextW(hdc, text.c_str(), static_cast<int>(text.size()), &rc,
            DT_CALCRECT | DT_SINGLELINE | DT_NOPREFIX);
  SelectObject(hdc, old_font);
  return rc.right - rc.left;
}

int MeasureWrappedHeight(HDC hdc, HFONT font, const std::wstring& text,
                         int max_width, int max_lines) {
  if (text.empty() || max_width <= 0) return 0;
  HGDIOBJ old_font = SelectObject(hdc, font);
  RECT single_rc{0, 0, max_width, 100};
  DrawTextW(hdc, L"Ag", 2, &single_rc, DT_CALCRECT | DT_SINGLELINE);
  const int line_h = std::max(1, static_cast<int>(single_rc.bottom - single_rc.top));

  RECT wrap_rc{0, 0, max_width, line_h * max_lines};
  DrawTextW(hdc, text.c_str(), static_cast<int>(text.size()), &wrap_rc,
            DT_CALCRECT | DT_WORDBREAK | DT_NOPREFIX);
  SelectObject(hdc, old_font);
  return std::min(static_cast<int>(wrap_rc.bottom - wrap_rc.top),
                  line_h * max_lines);
}

void CaptureTrayWin::ComputeLayout() {
  buttons.clear();
  card_width = Scale(360);
  const int pad_x = Scale(16);
  const int pad_top = Scale(14);
  const int pad_bottom = Scale(14);
  const int content_w = card_width - pad_x * 2;
  const int gap = Scale(8);

  HDC measure_dc = GetDC(companion_hwnd);
  int y = pad_top;

  // --- Header row: [●] [Heading ...] [00:00] [Pin] [×] ---
  const int header_h = Scale(26);
  const int close_sz = Scale(24);
  RECT close_rc{card_width - pad_x - close_sz, y + (header_h - close_sz) / 2,
                card_width - pad_x, y + (header_h - close_sz) / 2 + close_sz};
  buttons.push_back(PillButton{ButtonId::kClose, close_rc, L"\u00D7",
                               PillStyle::kCloseCircle, true, true, false});

  int right_cursor = close_rc.left - Scale(6);
  const int pin_w = Scale(60);
  const int pin_h = Scale(24);
  const int pin_y = y + (header_h - pin_h) / 2;
  RECT pin_rc{right_cursor - pin_w, pin_y, right_cursor, pin_y + pin_h};
  buttons.push_back(PillButton{
      ButtonId::kPin, pin_rc, companion_pinned ? L"Pinned" : L"Pin",
      companion_pinned ? PillStyle::kAccentTint : PillStyle::kSecondary,
      true, true, false});
  right_cursor = pin_rc.left - Scale(6);

  const bool show_timer = HasActiveCaptureSession();
  timer_visible = show_timer;
  if (show_timer && measure_dc != nullptr) {
    const std::wstring elapsed = FormatElapsedWide(CurrentElapsedSeconds());
    last_timer_text_len = elapsed.size();
    const int text_w = MeasureTextWidth(measure_dc, timer_font, elapsed);
    const int pill_w = text_w + Scale(18);
    const int pill_h = Scale(22);
    timer_rect = RECT{right_cursor - pill_w, y + (header_h - pill_h) / 2,
                      right_cursor, y + (header_h - pill_h) / 2 + pill_h};
    right_cursor = timer_rect.left - Scale(8);
  } else {
    last_timer_text_len = 0;
    timer_rect = RECT{};
  }

  int left_cursor = pad_x;
  {
    const int duo_sz = Scale(28);
    duo_rect = RECT{left_cursor, y + (header_h - duo_sz) / 2,
                    left_cursor + duo_sz, y + (header_h - duo_sz) / 2 + duo_sz};
    left_cursor = duo_rect.right + Scale(8);
  }
  dot_visible = IsRecording() || IsPaused();
  if (dot_visible) {
    const int dot_sz = Scale(10);
    dot_rect = RECT{left_cursor, y + (header_h - dot_sz) / 2,
                    left_cursor + dot_sz, y + (header_h - dot_sz) / 2 + dot_sz};
    left_cursor = dot_rect.right + Scale(8);
  } else {
    dot_rect = RECT{};
  }

  heading_rect = RECT{left_cursor, y, std::max(left_cursor, right_cursor),
                      y + header_h};
  y += header_h;

  // --- Detail / subtitle text ---
  const bool has_offer = !offer_id.empty();
  detail_is_error = !has_offer && !error_message.empty();
  std::string detail_utf8 = error_message;
  if (has_offer) {
    detail_utf8.clear();
    if (!offer_application.empty()) {
      detail_utf8 = offer_verified_joined
                        ? std::string("Meeting joined in ") +
                              offer_application + "."
                        : offer_application + " may be in a meeting.";
    }
    if (!can_start) {
      if (!detail_utf8.empty()) detail_utf8 += " ";
      detail_utf8 += "Choose audio routes in the notebook.";
    }
  } else if (state == "idle" && detail_utf8.empty() && !KeepDraft()) {
    detail_utf8 = can_start
                      ? "Ready to capture your next meeting."
                      : "Choose audio routes in the notebook to start recording.";
  }
  detail_text = Utf16FromUtf8(detail_utf8);
  detail_visible = !detail_text.empty();
  if (detail_visible && measure_dc != nullptr) {
    y += Scale(6);
    const int dh =
        MeasureWrappedHeight(measure_dc, detail_font, detail_text, content_w, 3);
    detail_rect = RECT{pad_x, y, pad_x + content_w, y + dh};
    y += dh;
  } else {
    detail_rect = RECT{};
  }

  // --- Follow-ups pill (shown dynamically when heads-up count > 0) ---
  if (heads_up_count > 0 && !capture_id.empty() && measure_dc != nullptr) {
    y += Scale(8);
    std::wstring hu_label = std::to_wstring(heads_up_count) +
                            (heads_up_count == 1 ? L" follow-up" : L" follow-ups");
    const int hu_w = MeasureTextWidth(measure_dc, meta_font, hu_label) + Scale(22);
    const int hu_h = Scale(24);
    RECT hu_rc{pad_x, y, pad_x + std::min(hu_w, content_w), y + hu_h};
    buttons.push_back(PillButton{ButtonId::kHeadsUp, hu_rc, hu_label,
                                 PillStyle::kAccentTint, true, true, false});
    y += hu_h;
  }

  // --- Latest Heads Up item, for a few seconds after it arrives ---
  if (!heads_up_note_title.empty() && !capture_id.empty()) {
    y += Scale(8);
    const int note_h = Scale(30);
    heads_up_note_rect = RECT{pad_x, y, pad_x + content_w, y + note_h};
    y += note_h;
  } else {
    heads_up_note_rect = RECT{};
  }

  // --- Divider ---
  y += Scale(10);
  divider1_y = y;
  y += Scale(10);

  // --- Action pill row ---
  const int btn_h = Scale(28);
  int act_left = pad_x;
  int act_right = card_width - pad_x;

  auto measure_pill = [&](const std::wstring& label, int min_w) -> int {
    const int tw =
        measure_dc != nullptr ? MeasureTextWidth(measure_dc, button_font, label) : 60;
    return std::max(Scale(min_w), tw + Scale(24));
  };

  if (!capture_id.empty()) {
    const std::wstring notes_label = L"Notes";
    const int nw = measure_pill(notes_label, 58);
    RECT rc{act_left, y, act_left + nw, y + btn_h};
    buttons.push_back(PillButton{ButtonId::kNotesToggle, rc, notes_label,
                                 PillStyle::kSecondary, true, !note_busy,
                                 notes_panel_visible});
    act_left = rc.right + gap;
  }

  if (can_pause || can_resume) {
    const std::wstring pause_label = IsPaused() ? L"Resume" : L"Pause";
    const int pw = measure_pill(pause_label, 62);
    RECT rc{act_left, y, act_left + pw, y + btn_h};
    buttons.push_back(PillButton{ButtonId::kPauseResume, rc, pause_label,
                                 PillStyle::kSecondary, true, true, false});
    act_left = rc.right + gap;
  }

  const bool show_primary = !IsStarting() && !IsStopping() && !IsPausing();
  if (show_primary) {
    const bool primary_start =
        (has_offer && can_start) ||
        (state == "idle" && can_start && !KeepDraft());
    const bool primary_stop = IsRecording() || IsPaused();
    const std::wstring primary_label = primary_start ? L"Start capture"
                                       : primary_stop ? L"Stop capture"
                                                      : L"Open AGP";
    const PillStyle primary_style = primary_start ? PillStyle::kPrimary
                                    : primary_stop ? PillStyle::kDanger
                                                   : PillStyle::kSecondary;
    const bool primary_enabled = !(IsRecording() || IsPaused()) || can_stop;
    const int pw = measure_pill(primary_label, 88);
    RECT rc{act_right - pw, y, act_right, y + btn_h};
    buttons.push_back(PillButton{ButtonId::kPrimary, rc, primary_label,
                                 primary_style, true, primary_enabled, false});
    act_right = rc.left - gap;
  }

  if (has_offer) {
    const std::wstring dismiss_label = L"Dismiss";
    const int dw = measure_pill(dismiss_label, 62);
    RECT rc{act_right - dw, y, act_right, y + btn_h};
    buttons.push_back(PillButton{ButtonId::kDismiss, rc, dismiss_label,
                                 PillStyle::kGhost, true, true, false});
  }

  y += btn_h;

  // --- Optional Inline Quick-Note Panel ---
  if (KeepDraft() && capture_id.empty()) {
    notes_panel_visible = true;
  }
  if (notes_panel_visible) {
    y += Scale(10);
    divider2_y = y;
    y += Scale(10);

    const int caption_h = Scale(16);
    notes_caption_rect = RECT{pad_x, y, pad_x + content_w, y + caption_h};
    y += caption_h + Scale(6);

    const int editor_h = Scale(74);
    editor_frame_rect = RECT{pad_x, y, pad_x + content_w, y + editor_h};
    y += editor_h;

    if (anchor_visible && !anchor_label.empty()) {
      y += Scale(8);
      const int chk_h = Scale(20);
      RECT chk_rc{pad_x, y, pad_x + content_w, y + chk_h};
      buttons.push_back(PillButton{ButtonId::kAnchor, chk_rc, anchor_label,
                                   PillStyle::kCheckbox, true, !note_busy,
                                   anchor_checked});
      y += chk_h;
    }

    if (!notes_status.empty() && measure_dc != nullptr) {
      y += Scale(6);
      const int sh = MeasureWrappedHeight(measure_dc, meta_font, notes_status,
                                          content_w, 2);
      notes_status_rect = RECT{pad_x, y, pad_x + content_w, y + sh};
      y += sh;
    } else {
      notes_status_rect = RECT{};
    }

    y += Scale(8);
    int note_right = card_width - pad_x;
    const std::wstring save_label = L"Save note";
    const int save_w = measure_pill(save_label, 84);
    RECT save_rc{note_right - save_w, y, note_right, y + btn_h};
    buttons.push_back(PillButton{ButtonId::kNotesSave, save_rc, save_label,
                                 PillStyle::kPrimary, true,
                                 draft_dirty && !note_busy && !anchor_pending,
                                 false});
    note_right = save_rc.left - gap;

    const std::wstring clear_label = L"Clear";
    const int clear_w = measure_pill(clear_label, 58);
    RECT clear_rc{note_right - clear_w, y, note_right, y + btn_h};
    buttons.push_back(PillButton{ButtonId::kNotesCancel, clear_rc, clear_label,
                                 PillStyle::kGhost, true, !note_busy, false});
    y += btn_h;
  } else {
    divider2_y = 0;
    notes_caption_rect = RECT{};
    editor_frame_rect = RECT{};
    notes_status_rect = RECT{};
  }

  if (measure_dc != nullptr) {
    ReleaseDC(companion_hwnd, measure_dc);
  }

  card_height = y + pad_bottom;

  if (edit_hwnd != nullptr && IsWindow(edit_hwnd) != FALSE) {
    if (notes_panel_visible) {
      const int inset_x = Scale(8);
      const int inset_y = Scale(6);
      MoveWindow(edit_hwnd, editor_frame_rect.left + inset_x,
                 editor_frame_rect.top + inset_y,
                 std::max(10, static_cast<int>(editor_frame_rect.right -
                                               editor_frame_rect.left) -
                                  inset_x * 2),
                 std::max(10, static_cast<int>(editor_frame_rect.bottom -
                                               editor_frame_rect.top) -
                                  inset_y * 2),
                 TRUE);
      ShowWindow(edit_hwnd, SW_SHOW);
      EnableWindow(edit_hwnd, note_busy ? FALSE : TRUE);
    } else {
      ShowWindow(edit_hwnd, SW_HIDE);
    }
  }
}

void CaptureTrayWin::ResizeAndPositionCompanion(bool initial_placement) {
  if (companion_hwnd == nullptr || IsWindow(companion_hwnd) == FALSE) return;

  POINT anchor_pt{};
  if (initial_placement || !companion_positioned) {
    GetCursorPos(&anchor_pt);
  } else {
    RECT cur{};
    GetWindowRect(companion_hwnd, &cur);
    anchor_pt.x = (cur.left + cur.right) / 2;
    anchor_pt.y = (cur.top + cur.bottom) / 2;
  }

  HMONITOR monitor = MonitorFromPoint(anchor_pt, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  RECT work{0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
  if (monitor != nullptr && GetMonitorInfoW(monitor, &mi) != FALSE) {
    work = mi.rcWork;
  }

  int target_x = 0;
  int target_y = 0;
  if (!companion_positioned || !user_moved) {
    const int margin_x = Scale(20);
    const int margin_y = Scale(24);
    target_x = work.right - card_width - margin_x;
    target_y = work.bottom - card_height - margin_y;
    companion_positioned = true;
  } else {
    RECT cur{};
    GetWindowRect(companion_hwnd, &cur);
    target_x = cur.left;
    target_y = cur.top;
  }

  // Clamp cleanly inside monitor work area so expanding Notes never clips off.
  if (target_x + card_width > work.right) target_x = work.right - card_width;
  if (target_y + card_height > work.bottom) target_y = work.bottom - card_height;
  if (target_x < work.left) target_x = work.left;
  if (target_y < work.top) target_y = work.top;

  SetWindowPos(companion_hwnd, nullptr, target_x, target_y, card_width,
               card_height, SWP_NOZORDER | SWP_NOACTIVATE);
}

void CaptureTrayWin::ShowCompanion(bool activate) {
  EnsureCompanionCreated();
  if (companion_hwnd == nullptr || IsWindow(companion_hwnd) == FALSE) return;
  const bool was_visible = IsWindowVisible(companion_hwnd) != FALSE;
  ComputeLayout();
  ResizeAndPositionCompanion(!was_visible && !companion_positioned);
  SyncElapsedTimer();
  ShowWindow(companion_hwnd, activate ? SW_SHOWNORMAL : SW_SHOWNOACTIVATE);
  if (activate) {
    SetForegroundWindow(companion_hwnd);
  }
  InvalidateRect(companion_hwnd, nullptr, FALSE);
}

void CaptureTrayWin::RefreshCompanionVisuals() {
  if (companion_hwnd == nullptr || IsWindow(companion_hwnd) == FALSE) return;
  ComputeLayout();
  ResizeAndPositionCompanion(false);
  InvalidateRect(companion_hwnd, nullptr, FALSE);
}

// --- Duo, drawn in the theme's companion colour ---------------------------
// Geometry from lib/ui/duo/duo_geometry.dart and DuoPose.listening, in its
// 100-unit design box. Drawn 4x larger, then scaled down with HALFTONE so the
// GDI edges are smooth.
constexpr double kPi = 3.14159265358979323846;

struct DuoPoint {
  double x;
  double y;
};

void AppendArc(std::vector<DuoPoint>* points, double cx, double cy, double r,
               double from, double to, int steps) {
  for (int i = 0; i <= steps; ++i) {
    const double a = from + (to - from) * i / steps;
    points->push_back({cx + r * std::cos(a), cy + r * std::sin(a)});
  }
}

void AppendCubic(std::vector<DuoPoint>* points, DuoPoint p0, DuoPoint c1,
                 DuoPoint c2, DuoPoint p3, int steps) {
  for (int i = 1; i <= steps; ++i) {
    const double t = static_cast<double>(i) / steps;
    const double u = 1 - t;
    points->push_back(
        {u * u * u * p0.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x +
             t * t * t * p3.x,
         u * u * u * p0.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y +
             t * t * t * p3.y});
  }
}

void PaintDuo(HDC dst, const RECT& rc, COLORREF background,
              const ThemePalette& p, bool listening) {
  const int size = std::min(rc.right - rc.left, rc.bottom - rc.top);
  if (size <= 0) return;
  const int big = size * 4;
  HDC dc = CreateCompatibleDC(dst);
  HBITMAP bmp = CreateCompatibleBitmap(dst, big, big);
  if (dc == nullptr || bmp == nullptr) {
    if (bmp != nullptr) DeleteObject(bmp);
    if (dc != nullptr) DeleteDC(dc);
    return;
  }
  HGDIOBJ old_bmp = SelectObject(dc, bmp);
  RECT all{0, 0, big, big};
  HBRUSH bg = CreateSolidBrush(background);
  FillRect(dc, &all, bg);
  DeleteObject(bg);

  // DuoPoseLayout.listening: crop (15, 12, 72, 72), head (55, 38).
  const double k = big / 72.0;
  auto to_px = [k](const std::vector<DuoPoint>& points) {
    std::vector<POINT> out;
    out.reserve(points.size());
    for (const auto& pt : points) {
      out.push_back({static_cast<LONG>(std::lround((pt.x - 15) * k)),
                     static_cast<LONG>(std::lround((pt.y - 12) * k))});
    }
    return out;
  };
  auto stroke = [&](const std::vector<DuoPoint>& points, COLORREF color,
                    double width) {
    LOGBRUSH brush{BS_SOLID, color, 0};
    HPEN pen = ExtCreatePen(
        PS_GEOMETRIC | PS_SOLID | PS_ENDCAP_ROUND | PS_JOIN_ROUND,
        std::max<DWORD>(1, static_cast<DWORD>(width * k)), &brush, 0, nullptr);
    HGDIOBJ old_pen = SelectObject(dc, pen);
    const auto px = to_px(points);
    Polyline(dc, px.data(), static_cast<int>(px.size()));
    SelectObject(dc, old_pen);
    DeleteObject(pen);
  };
  auto fill = [&](const std::vector<DuoPoint>& points, COLORREF color) {
    HBRUSH brush = CreateSolidBrush(color);
    HGDIOBJ old_brush = SelectObject(dc, brush);
    HGDIOBJ old_pen = SelectObject(dc, GetStockObject(NULL_PEN));
    const auto px = to_px(points);
    Polygon(dc, px.data(), static_cast<int>(px.size()));
    SelectObject(dc, old_pen);
    SelectObject(dc, old_brush);
    DeleteObject(brush);
  };
  auto ellipse = [&](double cx, double cy, double rx, double ry,
                     COLORREF color) {
    std::vector<DuoPoint> points;
    for (int i = 0; i < 32; ++i) {
      const double a = 2 * kPi * i / 32;
      points.push_back({cx + rx * std::cos(a), cy + ry * std::sin(a)});
    }
    fill(points, color);
  };

  const double hx = 55;
  const double hy = 38;
  if (listening) {
    std::vector<DuoPoint> inner{{33, 30}};
    AppendCubic(&inner, {33, 30}, {29.667, 35.333}, {29.667, 40.667},
                {33, 46}, 12);
    stroke(inner, BlendColor(background, p.companion, 240), 2.6);
    std::vector<DuoPoint> outer{{27, 26}};
    AppendCubic(&outer, {27, 26}, {21.667, 34}, {21.667, 42}, {27, 50}, 12);
    stroke(outer, BlendColor(background, p.companion, 150), 2.6);
    ellipse(72, 22, 5, 5, p.recording);
  }

  std::vector<DuoPoint> body;
  AppendArc(&body, hx, hy, 15, kPi, 2 * kPi, 24);
  AppendCubic(&body, {hx + 15, hy}, {hx + 15, hy + 22}, {hx + 2, hy + 38},
              {hx - 17, hy + 45}, 16);
  AppendCubic(&body, {hx - 17, hy + 45}, {hx - 6, hy + 35}, {hx + 1, hy + 25},
              {hx, hy + 15}, 12);
  AppendArc(&body, hx, hy, 15, kPi / 2, kPi, 10);
  fill(body, p.companion);

  if (listening) {
    std::vector<DuoPoint> left{{hx - 10, hy - 4}};
    AppendCubic(&left, {hx - 10, hy - 4}, {hx - 8, hy - 6}, {hx - 6, hy - 6},
                {hx - 4, hy - 4}, 8);
    stroke(left, p.companion_ink, 2.6);
    std::vector<DuoPoint> right{{hx - 1, hy - 4}};
    AppendCubic(&right, {hx - 1, hy - 4}, {hx + 1, hy - 6}, {hx + 3, hy - 6},
                {hx + 5, hy - 4}, 8);
    stroke(right, p.companion_ink, 2.6);
  } else {
    ellipse(hx - 5.5, hy - 3, 3.0, 3.8, p.companion_ink);
    ellipse(hx + 4, hy - 3, 3.0, 3.8, p.companion_ink);
  }
  std::vector<DuoPoint> mouth{{hx - 7, hy + 4}};
  AppendCubic(&mouth, {hx - 7, hy + 4}, {hx - 4.667, hy + 6},
              {hx - 2.333, hy + 6}, {hx, hy + 4}, 8);
  stroke(mouth, p.companion_ink, 2.2);

  SetStretchBltMode(dst, HALFTONE);
  SetBrushOrgEx(dst, 0, 0, nullptr);
  StretchBlt(dst, rc.left, rc.top, size, size, dc, 0, 0, big, big, SRCCOPY);
  SelectObject(dc, old_bmp);
  DeleteObject(bmp);
  DeleteDC(dc);
}

void DrawRoundedRect(HDC hdc, const RECT& rc, int radius, COLORREF fill,
                     COLORREF stroke, bool draw_stroke) {
  HBRUSH brush = CreateSolidBrush(fill);
  HPEN pen = draw_stroke ? CreatePen(PS_SOLID, 1, stroke)
                         : static_cast<HPEN>(GetStockObject(NULL_PEN));
  HGDIOBJ old_brush = SelectObject(hdc, brush);
  HGDIOBJ old_pen = SelectObject(hdc, pen);
  RoundRect(hdc, rc.left, rc.top, rc.right, rc.bottom, radius, radius);
  SelectObject(hdc, old_brush);
  SelectObject(hdc, old_pen);
  DeleteObject(brush);
  if (draw_stroke) DeleteObject(pen);
}

void DrawFilledCircle(HDC hdc, const RECT& rc, COLORREF color) {
  HBRUSH brush = CreateSolidBrush(color);
  HPEN pen = CreatePen(PS_SOLID, 1, color);
  HGDIOBJ old_brush = SelectObject(hdc, brush);
  HGDIOBJ old_pen = SelectObject(hdc, pen);
  Ellipse(hdc, rc.left, rc.top, rc.right, rc.bottom);
  SelectObject(hdc, old_brush);
  SelectObject(hdc, old_pen);
  DeleteObject(brush);
  DeleteObject(pen);
}

void CaptureTrayWin::PaintCompanion(HDC paint_dc) {
  RECT client{};
  GetClientRect(companion_hwnd, &client);
  const int width = client.right - client.left;
  const int height = client.bottom - client.top;
  if (width <= 0 || height <= 0) return;

  // Double-buffer into an offscreen bitmap for zero flicker.
  HDC mem_dc = CreateCompatibleDC(paint_dc);
  HBITMAP mem_bmp = CreateCompatibleBitmap(paint_dc, width, height);
  if (mem_dc == nullptr || mem_bmp == nullptr) {
    if (mem_bmp != nullptr) DeleteObject(mem_bmp);
    if (mem_dc != nullptr) DeleteDC(mem_dc);
    return;
  }
  HGDIOBJ old_bmp = SelectObject(mem_dc, mem_bmp);
  SetBkMode(mem_dc, TRANSPARENT);

  // Card background + crisp 1px border (Win11 also adds native rounded frame).
  HBRUSH bg_brush = CreateSolidBrush(palette.background);
  FillRect(mem_dc, &client, bg_brush);
  DeleteObject(bg_brush);

  HPEN border_pen = CreatePen(PS_SOLID, 1, palette.border);
  HGDIOBJ old_pen = SelectObject(mem_dc, border_pen);
  HGDIOBJ old_brush = SelectObject(mem_dc, GetStockObject(NULL_BRUSH));
  Rectangle(mem_dc, 0, 0, width, height);
  SelectObject(mem_dc, old_brush);
  SelectObject(mem_dc, old_pen);
  DeleteObject(border_pen);

  const COLORREF hover_mix = palette.is_dark ? RGB(255, 255, 255) : RGB(0, 0, 0);

  // --- Recording / paused status dot ---
  if (dot_visible) {
    COLORREF dot_color = palette.danger;
    if (IsPaused()) {
      dot_color = BlendColor(palette.background, palette.text_secondary, 185);
    } else if (pulse_dim) {
      dot_color = BlendColor(palette.background, palette.danger, 95);
    }
    DrawFilledCircle(mem_dc, dot_rect, dot_color);
  }

  // --- Duo: listening while recording ---
  PaintDuo(mem_dc, duo_rect, palette.background, palette, IsRecording());

  // --- Heading ---
  {
    const std::wstring heading = StatusLabel();
    HGDIOBJ old_font = SelectObject(mem_dc, heading_font);
    SetTextColor(mem_dc, palette.text_primary);
    RECT rc = heading_rect;
    DrawTextW(mem_dc, heading.c_str(), static_cast<int>(heading.size()), &rc,
              DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS |
                  DT_NOPREFIX);
    SelectObject(mem_dc, old_font);
  }

  // --- Elapsed timer pill ---
  if (timer_visible) {
    const bool live = IsRecording();
    const COLORREF pill_bg =
        live ? BlendColor(palette.background, palette.danger, 30)
             : palette.surface;
    const COLORREF pill_border =
        live ? BlendColor(palette.background, palette.danger, 78)
             : palette.border;
    const COLORREF pill_fg = live ? palette.danger : palette.text_primary;
    const int radius = timer_rect.bottom - timer_rect.top;
    DrawRoundedRect(mem_dc, timer_rect, radius, pill_bg, pill_border, true);

    const std::wstring elapsed = FormatElapsedWide(CurrentElapsedSeconds());
    HGDIOBJ old_font = SelectObject(mem_dc, timer_font);
    SetTextColor(mem_dc, pill_fg);
    RECT rc = timer_rect;
    DrawTextW(mem_dc, elapsed.c_str(), static_cast<int>(elapsed.size()), &rc,
              DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    SelectObject(mem_dc, old_font);
  }

  // --- Detail subtitle ---
  if (detail_visible) {
    HGDIOBJ old_font = SelectObject(mem_dc, detail_font);
    SetTextColor(mem_dc,
                 detail_is_error ? palette.danger : palette.text_secondary);
    RECT rc = detail_rect;
    DrawTextW(mem_dc, detail_text.c_str(),
              static_cast<int>(detail_text.size()), &rc,
              DT_LEFT | DT_TOP | DT_WORDBREAK | DT_END_ELLIPSIS | DT_NOPREFIX);
    SelectObject(mem_dc, old_font);
  }

  // --- Latest Heads Up item ---
  if (heads_up_note_rect.bottom > heads_up_note_rect.top) {
    DrawRoundedRect(mem_dc, heads_up_note_rect, Scale(12),
                    BlendColor(palette.background, palette.companion, 40),
                    BlendColor(palette.background, palette.companion, 150),
                    true);
    RECT rc = heads_up_note_rect;
    rc.left += Scale(10);
    rc.right -= Scale(10);
    const std::wstring prefix = L"Heads up \u00B7 " + heads_up_note_kind;
    HGDIOBJ old_font = SelectObject(mem_dc, button_font);
    SetTextColor(mem_dc, palette.text_primary);
    RECT measure = rc;
    DrawTextW(mem_dc, prefix.c_str(), static_cast<int>(prefix.size()),
              &measure, DT_LEFT | DT_SINGLELINE | DT_NOPREFIX | DT_CALCRECT);
    DrawTextW(mem_dc, prefix.c_str(), static_cast<int>(prefix.size()), &rc,
              DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX |
                  DT_END_ELLIPSIS);
    SelectObject(mem_dc, detail_font);
    SetTextColor(mem_dc, palette.text_secondary);
    RECT title_rc = rc;
    title_rc.left = std::min(rc.right, measure.right + Scale(8));
    DrawTextW(mem_dc, heads_up_note_title.c_str(),
              static_cast<int>(heads_up_note_title.size()), &title_rc,
              DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX |
                  DT_END_ELLIPSIS);
    SelectObject(mem_dc, old_font);
  }

  // --- Horizontal dividers ---
  auto draw_divider = [&](int div_y) {
    if (div_y <= 0) return;
    HPEN div_pen = CreatePen(PS_SOLID, 1, palette.border);
    HGDIOBJ prev_pen = SelectObject(mem_dc, div_pen);
    MoveToEx(mem_dc, Scale(16), div_y, nullptr);
    LineTo(mem_dc, width - Scale(16), div_y);
    SelectObject(mem_dc, prev_pen);
    DeleteObject(div_pen);
  };
  draw_divider(divider1_y);

  // --- Notes panel chrome ---
  if (notes_panel_visible) {
    draw_divider(divider2_y);
    {
      const std::wstring caption = L"Meeting note";
      HGDIOBJ old_font = SelectObject(mem_dc, meta_font);
      SetTextColor(mem_dc, palette.text_secondary);
      RECT rc = notes_caption_rect;
      DrawTextW(mem_dc, caption.c_str(), static_cast<int>(caption.size()), &rc,
                DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
      SelectObject(mem_dc, old_font);
    }

    const COLORREF frame_border =
        editor_focused ? palette.accent : palette.border;
    DrawRoundedRect(mem_dc, editor_frame_rect, Scale(10), palette.surface,
                    frame_border, true);

    if (!notes_status.empty()) {
      HGDIOBJ old_font = SelectObject(mem_dc, meta_font);
      SetTextColor(mem_dc, palette.text_secondary);
      RECT rc = notes_status_rect;
      DrawTextW(mem_dc, notes_status.c_str(),
                static_cast<int>(notes_status.size()), &rc,
                DT_LEFT | DT_TOP | DT_WORDBREAK | DT_NOPREFIX);
      SelectObject(mem_dc, old_font);
    }
  }

  // --- Interactive pill buttons ---
  for (const auto& btn : buttons) {
    if (!btn.visible) continue;
    const bool hovered = btn.enabled && hovered_button == btn.id;
    const bool pressed = btn.enabled && pressed_button == btn.id;

    if (btn.style == PillStyle::kCloseCircle) {
      if (hovered || pressed) {
        const COLORREF fill =
            BlendColor(palette.background, hover_mix, pressed ? 34 : 20);
        DrawFilledCircle(mem_dc, btn.rect, fill);
      }
      const COLORREF x_color =
          hovered ? palette.text_primary : palette.text_secondary;
      const int cx = (btn.rect.left + btn.rect.right) / 2;
      const int cy = (btn.rect.top + btn.rect.bottom) / 2;
      const int arm = std::max(3, Scale(4));
      HPEN x_pen = CreatePen(PS_SOLID, std::max(1, Scale(1)), x_color);
      HGDIOBJ prev_pen = SelectObject(mem_dc, x_pen);
      MoveToEx(mem_dc, cx - arm, cy - arm, nullptr);
      LineTo(mem_dc, cx + arm + 1, cy + arm + 1);
      MoveToEx(mem_dc, cx + arm, cy - arm, nullptr);
      LineTo(mem_dc, cx - arm - 1, cy + arm + 1);
      SelectObject(mem_dc, prev_pen);
      DeleteObject(x_pen);
      continue;
    }

    if (btn.style == PillStyle::kCheckbox) {
      const int box_sz = Scale(14);
      const int box_y =
          btn.rect.top + ((btn.rect.bottom - btn.rect.top) - box_sz) / 2;
      RECT box_rc{btn.rect.left, box_y, btn.rect.left + box_sz, box_y + box_sz};
      const COLORREF box_fill = btn.active ? palette.accent : palette.surface;
      const COLORREF box_border = btn.active ? palette.accent : palette.border;
      DrawRoundedRect(mem_dc, box_rc, Scale(4), box_fill, box_border, true);
      if (btn.active) {
        HPEN check_pen = CreatePen(PS_SOLID, std::max(1, Scale(2)),
                                   palette.accent_foreground);
        HGDIOBJ prev_pen = SelectObject(mem_dc, check_pen);
        MoveToEx(mem_dc, box_rc.left + Scale(3), box_rc.top + Scale(7), nullptr);
        LineTo(mem_dc, box_rc.left + Scale(6), box_rc.top + Scale(10));
        LineTo(mem_dc, box_rc.left + Scale(11), box_rc.top + Scale(4));
        SelectObject(mem_dc, prev_pen);
        DeleteObject(check_pen);
      }
      RECT label_rc{box_rc.right + Scale(8), btn.rect.top, btn.rect.right,
                    btn.rect.bottom};
      HGDIOBJ old_font = SelectObject(mem_dc, meta_font);
      SetTextColor(mem_dc,
                   hovered ? palette.text_primary : palette.text_secondary);
      DrawTextW(mem_dc, btn.label.c_str(), static_cast<int>(btn.label.size()),
                &label_rc,
                DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS |
                    DT_NOPREFIX);
      SelectObject(mem_dc, old_font);
      continue;
    }

    COLORREF fill = palette.surface;
    COLORREF stroke = palette.border;
    COLORREF text_col = palette.text_primary;
    bool draw_stroke = true;
    HFONT font = button_font;

    switch (btn.style) {
      case PillStyle::kPrimary:
        fill = palette.accent;
        stroke = palette.accent;
        text_col = palette.accent_foreground;
        if (pressed) {
          fill = BlendColor(fill, hover_mix, 36);
          stroke = fill;
        } else if (hovered) {
          fill = BlendColor(fill, hover_mix, 22);
          stroke = fill;
        }
        break;
      case PillStyle::kDanger:
        fill = palette.danger;
        stroke = palette.danger;
        text_col = RGB(255, 255, 255);
        if (pressed) {
          fill = BlendColor(fill, hover_mix, 36);
          stroke = fill;
        } else if (hovered) {
          fill = BlendColor(fill, hover_mix, 22);
          stroke = fill;
        }
        break;
      case PillStyle::kSecondary:
        if (btn.active) {
          fill = BlendColor(palette.background, palette.accent,
                            palette.is_dark ? 52 : 30);
          stroke = BlendColor(palette.background, palette.accent,
                              palette.is_dark ? 110 : 78);
          text_col = palette.accent;
        } else {
          fill = palette.surface;
          stroke = palette.border;
          text_col = palette.text_primary;
        }
        if (pressed) {
          fill = BlendColor(fill, hover_mix, 28);
        } else if (hovered) {
          fill = BlendColor(fill, hover_mix, palette.is_dark ? 20 : 12);
          stroke = BlendColor(stroke, palette.text_primary, 36);
        }
        break;
      case PillStyle::kGhost:
        if (pressed) {
          fill = BlendColor(palette.background, hover_mix, 26);
          stroke = palette.border;
          text_col = palette.text_primary;
          draw_stroke = true;
        } else if (hovered) {
          fill = BlendColor(palette.background, hover_mix,
                            palette.is_dark ? 20 : 12);
          stroke = palette.border;
          text_col = palette.text_primary;
          draw_stroke = true;
        } else {
          fill = palette.background;
          stroke = palette.background;
          text_col = palette.text_secondary;
          draw_stroke = false;
        }
        break;
      case PillStyle::kAccentTint:
        font = meta_font;
        fill = BlendColor(palette.background, palette.accent,
                          hovered ? (palette.is_dark ? 70 : 48)
                                  : (palette.is_dark ? 50 : 30));
        stroke = BlendColor(palette.background, palette.accent,
                            palette.is_dark ? 108 : 78);
        text_col = palette.text_primary;
        break;
      case PillStyle::kCloseCircle:
      case PillStyle::kCheckbox:
        break;
    }

    if (!btn.enabled) {
      fill = BlendColor(palette.background, fill, 120);
      stroke = BlendColor(palette.background, stroke, 120);
      text_col = BlendColor(fill, text_col, 130);
    }

    const int radius = btn.rect.bottom - btn.rect.top;
    DrawRoundedRect(mem_dc, btn.rect, radius, fill, stroke, draw_stroke);

    HGDIOBJ old_font = SelectObject(mem_dc, font);
    SetTextColor(mem_dc, text_col);
    RECT text_rc = btn.rect;
    DrawTextW(mem_dc, btn.label.c_str(), static_cast<int>(btn.label.size()),
              &text_rc,
              DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    SelectObject(mem_dc, old_font);
  }

  BitBlt(paint_dc, 0, 0, width, height, mem_dc, 0, 0, SRCCOPY);
  SelectObject(mem_dc, old_bmp);
  DeleteObject(mem_bmp);
  DeleteDC(mem_dc);
}

const PillButton* CaptureTrayWin::HitTestButton(POINT pt) const {
  for (const auto& btn : buttons) {
    if (!btn.visible) continue;
    if (PtInRect(&btn.rect, pt) != FALSE) {
      return &btn;
    }
  }
  return nullptr;
}

void CaptureTrayWin::HandleNotesToggle() {
  if (capture_id.empty() || note_busy) return;
  if (notes_panel_visible && notes_meeting == capture_id) {
    notes_panel_visible = false;
    RefreshCompanionVisuals();
    return;
  }
  if (notes_meeting != capture_id) {
    if (draft_dirty) {
      notes_status = L"Save or clear the previous recording\u2019s draft first.";
      notes_panel_visible = true;
      RefreshCompanionVisuals();
      return;
    }
    ResetDraft();
    notes_meeting = capture_id;
    notes_status.clear();
  }
  notes_panel_visible = true;
  RefreshCompanionVisuals();
  if (companion_hwnd != nullptr) {
    SetForegroundWindow(companion_hwnd);
  }
  if (edit_hwnd != nullptr && IsWindow(edit_hwnd) != FALSE) {
    SetFocus(edit_hwnd);
  }
}

void CaptureTrayWin::HandleNotesCancel() {
  if (note_busy) return;
  ResetDraft();
  notes_status.clear();
  if (capture_id != notes_meeting) {
    notes_panel_visible = false;
    if (capture_id.empty() && state == "idle" && !companion_requested) {
      HideCompanion();
      return;
    }
  }
  RefreshCompanionVisuals();
}

void CaptureTrayWin::HandleEditorChanged() {
  if (ignore_editor || note_busy || edit_hwnd == nullptr) return;
  const int len = GetWindowTextLengthW(edit_hwnd);
  draft_dirty = len > 0;
  if (!draft_dirty || draft_started || notes_meeting.empty()) {
    RefreshCompanionVisuals();
    return;
  }
  draft_started = true;
  anchor_pending = true;
  const uint32_t generation = ++draft_generation;
  notes_status.clear();
  RefreshCompanionVisuals();

  EncodableMap args;
  args[EncodableValue("meeting")] = EncodableValue(notes_meeting);
  std::weak_ptr<bool> weak_alive = alive;
  auto handler = std::make_unique<MethodResultFunctions>(
      [weak_alive, generation](const EncodableValue* value) {
        auto guard = weak_alive.lock();
        if (!guard || !*guard || g_tray == nullptr) return;
        if (g_tray->draft_generation != generation) return;
        g_tray->anchor_pending = false;
        int64_t ms = -1;
        if (value != nullptr) {
          if (const auto* v32 = std::get_if<int32_t>(value)) {
            ms = static_cast<int64_t>(*v32);
          } else if (const auto* v64 = std::get_if<int64_t>(value)) {
            ms = *v64;
          }
        }
        if (ms >= 0) {
          const int64_t seconds = ms / 1000;
          char buf[64];
          std::snprintf(buf, sizeof(buf), "Attach audio time %lld:%02lld",
                        static_cast<long long>(seconds / 60),
                        static_cast<long long>(seconds % 60));
          g_tray->anchor_label = Utf16FromUtf8(std::string(buf));
          g_tray->anchor_visible = true;
          g_tray->anchor_checked = true;
        } else {
          g_tray->notes_status = L"No recording time at first typing";
        }
        g_tray->RefreshCompanionVisuals();
      },
      [weak_alive, generation](const std::string&, const std::string&,
                               const EncodableValue*) {
        auto guard = weak_alive.lock();
        if (!guard || !*guard || g_tray == nullptr) return;
        if (g_tray->draft_generation != generation) return;
        g_tray->anchor_pending = false;
        g_tray->draft_started = false;
        g_tray->notes_status = L"Could not start the note. Try again.";
        g_tray->RefreshCompanionVisuals();
      },
      [weak_alive, generation]() {
        auto guard = weak_alive.lock();
        if (!guard || !*guard || g_tray == nullptr) return;
        if (g_tray->draft_generation != generation) return;
        g_tray->anchor_pending = false;
        g_tray->draft_started = false;
        g_tray->notes_status = L"Could not start the note. Try again.";
        g_tray->RefreshCompanionVisuals();
      });
  SendMethod("notesBegin", std::make_unique<EncodableValue>(args),
             std::move(handler));
}

void CaptureTrayWin::HandleNotesSave() {
  if (note_busy || !draft_dirty || anchor_pending || edit_hwnd == nullptr ||
      notes_meeting.empty()) {
    return;
  }
  const int len = GetWindowTextLengthW(edit_hwnd);
  std::wstring raw_text(static_cast<size_t>(std::max(0, len)) + 1, L'\0');
  if (len > 0) {
    GetWindowTextW(edit_hwnd, raw_text.data(), len + 1);
  }
  raw_text.resize(static_cast<size_t>(std::max(0, len)));
  const std::wstring normalized = NormalizeLineEndings(raw_text);
  if (IsBlankWide(normalized) || CountUnicodeCodePoints(normalized) > 8000) {
    notes_status = L"Enter a note of 1\u20138,000 characters.";
    RefreshCompanionVisuals();
    return;
  }

  EncodableMap args;
  args[EncodableValue("meeting")] = EncodableValue(notes_meeting);
  args[EncodableValue("text")] = EncodableValue(Utf8FromUtf16Local(normalized));
  args[EncodableValue("anchored")] =
      EncodableValue(anchor_visible && anchor_checked);

  note_busy = true;
  RefreshCompanionVisuals();

  std::weak_ptr<bool> weak_alive = alive;
  auto handler = std::make_unique<MethodResultFunctions>(
      [weak_alive](const EncodableValue*) {
        auto guard = weak_alive.lock();
        if (!guard || !*guard || g_tray == nullptr) return;
        g_tray->note_busy = false;
        g_tray->ResetDraft();
        g_tray->notes_status = L"Note saved";
        if (g_tray->capture_id.empty() && g_tray->state == "idle" &&
            !g_tray->companion_requested) {
          g_tray->HideCompanion();
          return;
        }
        g_tray->RefreshCompanionVisuals();
      },
      [weak_alive](const std::string&, const std::string&,
                   const EncodableValue*) {
        auto guard = weak_alive.lock();
        if (!guard || !*guard || g_tray == nullptr) return;
        g_tray->note_busy = false;
        g_tray->notes_status = L"Could not save the note. Try again.";
        g_tray->RefreshCompanionVisuals();
      },
      [weak_alive]() {
        auto guard = weak_alive.lock();
        if (!guard || !*guard || g_tray == nullptr) return;
        g_tray->note_busy = false;
        g_tray->notes_status = L"Could not save the note. Try again.";
        g_tray->RefreshCompanionVisuals();
      });
  SendMethod("notesSave", std::make_unique<EncodableValue>(args),
             std::move(handler));
}

void CaptureTrayWin::HandleButtonClick(ButtonId id) {
  switch (id) {
    case ButtonId::kClose:
      CloseCompanionByUser();
      break;
    case ButtonId::kPin:
      SendMethod("setCompanionPinned",
                 std::make_unique<EncodableValue>(!companion_pinned));
      break;
    case ButtonId::kHeadsUp:
      if (!capture_id.empty()) {
        const std::string meeting = capture_id;
        companion_requested = false;
        HideCompanion();
        ShowMainWindow();
        SendMethod("headsUpReview", std::make_unique<EncodableValue>(meeting));
      }
      break;
    case ButtonId::kNotesToggle:
      HandleNotesToggle();
      break;
    case ButtonId::kPauseResume:
      SendMethod(IsPaused() ? "resume" : "pause");
      break;
    case ButtonId::kDismiss:
      companion_requested = false;
      SendOfferAction("dismissOffer");
      break;
    case ButtonId::kPrimary:
      if (!offer_id.empty() && can_start) {
        SendOfferAction("acceptOffer");
      } else if (IsRecording() || IsPaused()) {
        SendMethod("stop");
      } else if (state == "idle" && can_start) {
        SendMethod("startManual");
      } else {
        companion_requested = false;
        ShowMainWindow();
        HideCompanion();
      }
      break;
    case ButtonId::kAnchor:
      if (!note_busy) {
        anchor_checked = !anchor_checked;
        RefreshCompanionVisuals();
      }
      break;
    case ButtonId::kNotesCancel:
      HandleNotesCancel();
      break;
    case ButtonId::kNotesSave:
      HandleNotesSave();
      break;
    case ButtonId::kNone:
      break;
  }
}

LRESULT CALLBACK CaptureTrayWin::CompanionWndProc(HWND hwnd,
                                                  UINT message,
                                                  WPARAM wparam,
                                                  LPARAM lparam) {
  CaptureTrayWin* self = nullptr;
  if (message == WM_NCCREATE) {
    const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    self = static_cast<CaptureTrayWin*>(cs->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    return DefWindowProcW(hwnd, message, wparam, lparam);
  }
  self = reinterpret_cast<CaptureTrayWin*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self == nullptr) {
    return DefWindowProcW(hwnd, message, wparam, lparam);
  }

  switch (message) {
    case WM_ERASEBKGND:
      return 1;

    case WM_PAINT: {
      PAINTSTRUCT ps{};
      HDC paint_dc = BeginPaint(hwnd, &ps);
      if (paint_dc != nullptr) {
        self->PaintCompanion(paint_dc);
      }
      EndPaint(hwnd, &ps);
      return 0;
    }

    case WM_NCHITTEST: {
      POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      ScreenToClient(hwnd, &pt);
      if (self->notes_panel_visible &&
          PtInRect(&self->editor_frame_rect, pt) != FALSE) {
        return HTCLIENT;
      }
      if (self->HitTestButton(pt) != nullptr) {
        return HTCLIENT;
      }
      // Drag-to-move anywhere on non-button surfaces.
      return HTCAPTION;
    }

    case WM_EXITSIZEMOVE:
      self->user_moved = true;
      return 0;

    case WM_SETCURSOR: {
      if (LOWORD(lparam) == HTCLIENT) {
        POINT pt{};
        GetCursorPos(&pt);
        ScreenToClient(hwnd, &pt);
        const PillButton* btn = self->HitTestButton(pt);
        if (btn != nullptr && btn->enabled) {
          SetCursor(LoadCursorW(nullptr, IDC_HAND));
          return TRUE;
        }
      }
      return DefWindowProcW(hwnd, message, wparam, lparam);
    }

    case WM_MOUSEMOVE: {
      if (!self->tracking_mouse) {
        TRACKMOUSEEVENT tme{};
        tme.cbSize = sizeof(TRACKMOUSEEVENT);
        tme.dwFlags = TME_LEAVE;
        tme.hwndTrack = hwnd;
        if (TrackMouseEvent(&tme) != FALSE) {
          self->tracking_mouse = true;
        }
      }
      POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      const PillButton* btn = self->HitTestButton(pt);
      const ButtonId next_hover =
          (btn != nullptr && btn->enabled) ? btn->id : ButtonId::kNone;
      if (next_hover != self->hovered_button) {
        self->hovered_button = next_hover;
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_MOUSELEAVE:
      self->tracking_mouse = false;
      if (self->hovered_button != ButtonId::kNone) {
        self->hovered_button = ButtonId::kNone;
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;

    case WM_LBUTTONDOWN: {
      POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      const PillButton* btn = self->HitTestButton(pt);
      if (btn != nullptr && btn->enabled) {
        self->pressed_button = btn->id;
        SetCapture(hwnd);
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_LBUTTONUP: {
      const ButtonId pressed = self->pressed_button;
      self->pressed_button = ButtonId::kNone;
      if (GetCapture() == hwnd) {
        ReleaseCapture();
      }
      POINT pt{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      const PillButton* btn = self->HitTestButton(pt);
      InvalidateRect(hwnd, nullptr, FALSE);
      if (pressed != ButtonId::kNone && btn != nullptr && btn->enabled &&
          btn->id == pressed) {
        self->HandleButtonClick(pressed);
      }
      return 0;
    }

    case WM_CAPTURECHANGED:
      if (self->pressed_button != ButtonId::kNone) {
        self->pressed_button = ButtonId::kNone;
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;

    case WM_TIMER:
      if (wparam == kTimerHeadsUpNoteId) {
        KillTimer(hwnd, kTimerHeadsUpNoteId);
        self->heads_up_note_kind.clear();
        self->heads_up_note_title.clear();
        self->RefreshCompanionVisuals();
        return 0;
      }
      if (wparam == kTimerElapsedId) {
        if (!self->IsRecording()) {
          self->StopElapsedTimer();
          return 0;
        }
        self->pulse_dim = !self->pulse_dim;
        self->UpdateTrayTooltipAndIcon();
        const std::wstring elapsed =
            FormatElapsedWide(self->CurrentElapsedSeconds());
        if (elapsed.size() != self->last_timer_text_len) {
          self->RefreshCompanionVisuals();
        } else {
          InvalidateRect(hwnd, nullptr, FALSE);
        }
        return 0;
      }
      break;

    case WM_CTLCOLOREDIT: {
      HDC edit_dc = reinterpret_cast<HDC>(wparam);
      SetTextColor(edit_dc, self->palette.text_primary);
      SetBkColor(edit_dc, self->palette.surface);
      if (self->edit_bg_brush == nullptr) {
        self->RecreateThemeBrushes();
      }
      return reinterpret_cast<LRESULT>(self->edit_bg_brush);
    }

    case WM_COMMAND: {
      if (LOWORD(wparam) == kCtrlNotesEdit) {
        const WORD code = HIWORD(wparam);
        if (code == EN_CHANGE) {
          self->HandleEditorChanged();
          return 0;
        }
        if (code == EN_SETFOCUS) {
          self->editor_focused = true;
          InvalidateRect(hwnd, nullptr, FALSE);
          return 0;
        }
        if (code == EN_KILLFOCUS) {
          self->editor_focused = false;
          InvalidateRect(hwnd, nullptr, FALSE);
          return 0;
        }
      }
      break;
    }

    case WM_KEYDOWN:
      if (wparam == VK_ESCAPE) {
        self->CloseCompanionByUser();
        return 0;
      }
      break;

    case WM_DPICHANGED: {
      const UINT new_dpi = HIWORD(wparam);
      if (new_dpi > 0) {
        self->dpi = new_dpi;
        self->RecreateFonts();
        self->RefreshCompanionVisuals();
      }
      return 0;
    }

    case WM_CLOSE:
      self->CloseCompanionByUser();
      return 0;

    case WM_NCDESTROY:
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
      self->companion_hwnd = nullptr;
      self->edit_hwnd = nullptr;
      self->timer_running = false;
      return 0;
  }

  return DefWindowProcW(hwnd, message, wparam, lparam);
}

void UpdatePaletteFromArgs(CaptureTrayWin* tray, const EncodableMap& args) {
  auto apply_color = [&args](const char* key, COLORREF* target) -> bool {
    const auto it = args.find(EncodableValue(key));
    if (it == args.end()) return false;
    const auto* raw = std::get_if<std::string>(&it->second);
    if (raw == nullptr) return false;
    COLORREF parsed = 0;
    if (!ParseHexColor(*raw, &parsed)) return false;
    *target = parsed;
    return true;
  };

  const bool bg_updated = apply_color("background", &tray->palette.background);
  apply_color("surface", &tray->palette.surface);
  apply_color("border", &tray->palette.border);
  apply_color("textPrimary", &tray->palette.text_primary);
  apply_color("textSecondary", &tray->palette.text_secondary);
  apply_color("accent", &tray->palette.accent);
  apply_color("accentForeground", &tray->palette.accent_foreground);
  apply_color("danger", &tray->palette.danger);
  apply_color("companion", &tray->palette.companion);
  apply_color("companionInk", &tray->palette.companion_ink);
  apply_color("recording", &tray->palette.recording);

  const auto dark_it = args.find(EncodableValue("isDark"));
  if (dark_it != args.end()) {
    if (const auto* dark_val = std::get_if<bool>(&dark_it->second)) {
      tray->palette.is_dark = *dark_val;
    }
  } else if (bg_updated) {
    tray->palette.is_dark = InferDarkFromColor(tray->palette.background);
  }

  tray->RecreateThemeBrushes();
  tray->ApplyDwmAttributes();
  if (tray->companion_hwnd != nullptr &&
      IsWindow(tray->companion_hwnd) != FALSE) {
    InvalidateRect(tray->companion_hwnd, nullptr, FALSE);
    if (tray->edit_hwnd != nullptr && IsWindow(tray->edit_hwnd) != FALSE) {
      InvalidateRect(tray->edit_hwnd, nullptr, TRUE);
    }
  }
}

void HandleUpdate(CaptureTrayWin* tray, const EncodableMap& args) {
  if (!tray->ready) {
    tray->ready = true;
    tray->EnsureTrayIcon();
  }
  const bool was_active = tray->state != "idle" || !tray->offer_id.empty();
  tray->state = ReadString(args, "state");
  if (tray->state.empty()) tray->state = "idle";
  tray->offer_id = ReadString(args, "offerId");
  tray->offer_application = ReadString(args, "application");
  tray->offer_verified_joined = ReadBool(args, "verifiedJoined");
  tray->error_message = ReadString(args, "error");
  tray->can_start = ReadBool(args, "canStart");
  tray->can_stop = ReadBool(args, "canStop");
  tray->can_pause = ReadBool(args, "canPause");
  tray->can_resume = ReadBool(args, "canResume");
  if (const auto pin = args.find(EncodableValue("companionPinned"));
      pin != args.end()) {
    const auto* pinned = std::get_if<bool>(&pin->second);
    if (pinned != nullptr && tray->companion_pinned != *pinned) {
      tray->companion_pinned = *pinned;
      if (tray->companion_hwnd != nullptr) {
        SetWindowPos(tray->companion_hwnd,
                     *pinned ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
      }
    }
  }

  const std::string meeting = ReadString(args, "notesCapture");
  if (tray->capture_id != meeting) {
    tray->heads_up_count = 0;
    tray->heads_up_note_kind.clear();
    tray->heads_up_note_title.clear();
  }
  tray->capture_id = meeting;

  const bool has_offer = !tray->offer_id.empty();
  const bool is_idle_now = !has_offer && !tray->IsRecording() &&
                           !tray->IsPaused() && !tray->IsPausing() &&
                           !tray->IsStarting() && !tray->IsStopping() &&
                           tray->error_message.empty();
  if (was_active && is_idle_now) {
    tray->companion_requested = false;
  }

  tray->SyncElapsedTimer(ReadInt(args, "elapsedMs"));
  tray->UpdateTrayTooltipAndIcon();

  if (is_idle_now && !tray->KeepDraft() && !tray->companion_requested) {
    tray->ResetDraft();
    tray->notes_panel_visible = false;
    tray->HideCompanion();
    return;
  }

  tray->ShowCompanion(/*activate=*/false);
}

void HandleMethodCall(const MethodCall& call,
                      std::unique_ptr<MethodResult> result) {
  if (g_tray == nullptr) {
    result->NotImplemented();
    return;
  }
  const std::string& method = call.method_name();

  if (method == "update") {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    if (args == nullptr) {
      result->Error("invalid-capture-state", "Expected a map");
      return;
    }
    HandleUpdate(g_tray.get(), *args);
    result->Success();
    return;
  }

  if (method == "syncThemePalette") {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    if (args == nullptr) {
      result->Error("invalid-theme-palette", "Expected a map");
      return;
    }
    UpdatePaletteFromArgs(g_tray.get(), *args);
    result->Success();
    return;
  }

  if (method == "showCompanionWindow") {
    g_tray->companion_requested = true;
    g_tray->ShowCompanion(/*activate=*/true);
    result->Success();
    return;
  }

  if (method == "hideCompanionWindow") {
    g_tray->companion_requested = false;
    g_tray->HideCompanion();
    result->Success();
    return;
  }

  if (method == "refreshHeadsUp") {
    const auto* args = std::get_if<EncodableMap>(call.arguments());
    if (args != nullptr && !g_tray->capture_id.empty() &&
        g_tray->capture_id == ReadString(*args, "meeting")) {
      const auto count = ReadInt(*args, "count");
      const std::string kind = ReadString(*args, "latestKind");
      const std::string title = ReadString(*args, "latestTitle");
      const bool has_note = !kind.empty() && !title.empty();
      if (has_note) {
        g_tray->heads_up_note_kind =
            Utf16FromUtf8(ReadBool(*args, "latestUpdated")
                              ? kind + " (updated)"
                              : kind);
        g_tray->heads_up_note_title = Utf16FromUtf8(title);
        if (g_tray->companion_hwnd != nullptr &&
            IsWindow(g_tray->companion_hwnd) != FALSE) {
          SetTimer(g_tray->companion_hwnd, kTimerHeadsUpNoteId,
                   kHeadsUpNoteMs, nullptr);
        }
      }
      if (count.has_value()) {
        g_tray->heads_up_count = std::max<int64_t>(0, *count);
      }
      if (count.has_value() || has_note) {
        // Quietly refresh an existing companion window; never pop it up.
        if (g_tray->companion_hwnd != nullptr &&
            IsWindowVisible(g_tray->companion_hwnd) != FALSE) {
          g_tray->RefreshCompanionVisuals();
        }
      }
    }
    result->Success();
    return;
  }

  if (method == "refreshNotes") {
    result->Success();
    return;
  }

  if (method == "prepareToExit") {
    g_tray->allow_exit = true;
    g_tray->companion_requested = false;
    g_tray->HideCompanion();
    g_tray->RemoveTrayIcon();
    result->Success();
    return;
  }

  result->NotImplemented();
}

}  // namespace

void RegisterCaptureTray(flutter::BinaryMessenger* messenger, HWND main_window) {
  ShutdownCaptureTray();
  if (messenger == nullptr || main_window == nullptr) return;

  auto tray = std::make_unique<CaptureTrayWin>();
  tray->main_window = main_window;
  tray->taskbar_created_msg = RegisterWindowMessageW(L"TaskbarCreated");
  tray->dpi = QueryWindowDpi(main_window);

  tray->channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  tray->channel->SetMethodCallHandler(HandleMethodCall);

  // Register the system tray icon immediately while leaving the main window
  // visible/focused and the companion window hidden until needed.
  tray->EnsureTrayIcon();

  g_tray = std::move(tray);
}

void ShutdownCaptureTray() {
  if (g_tray == nullptr) return;
  *g_tray->alive = false;
  if (g_tray->channel) {
    g_tray->channel->SetMethodCallHandler(nullptr);
    g_tray->channel.reset();
  }
  g_tray->StopElapsedTimer();
  g_tray->RemoveTrayIcon();
  if (g_tray->companion_hwnd != nullptr &&
      IsWindow(g_tray->companion_hwnd) != FALSE) {
    DestroyWindow(g_tray->companion_hwnd);
    g_tray->companion_hwnd = nullptr;
    g_tray->edit_hwnd = nullptr;
  }
  if (g_companion_class_registered) {
    UnregisterClassW(kCompanionClassName, GetModuleHandleW(nullptr));
    g_companion_class_registered = false;
  }
  g_tray->DestroyFonts();
  if (g_tray->edit_bg_brush != nullptr) {
    DeleteObject(g_tray->edit_bg_brush);
    g_tray->edit_bg_brush = nullptr;
  }
  g_tray->DestroyTrayIcons();
  g_tray.reset();
}

UINT ShowRunningWindowMessage() {
  static const UINT message =
      RegisterWindowMessageW(L"AGPMeetingNotebook.ShowWindow");
  return message;
}

void ShowCaptureTrayMainWindow(HWND hwnd) {
  if (g_tray != nullptr && g_tray->main_window == hwnd) {
    g_tray->ShowMainWindow();
    return;
  }
  ShowWindow(hwnd, IsIconic(hwnd) != FALSE ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(hwnd);
}

bool HandleCaptureTrayWindowMessage(HWND hwnd,
                                    UINT message,
                                    WPARAM wparam,
                                    LPARAM lparam,
                                    LRESULT* result) {
  if (g_tray == nullptr || hwnd != g_tray->main_window) {
    return false;
  }

  if (g_tray->taskbar_created_msg != 0 &&
      message == g_tray->taskbar_created_msg) {
    g_tray->tray_added = false;
    g_tray->EnsureTrayIcon();
    if (result != nullptr) *result = 0;
    return true;
  }

  if (message == kTrayCallbackMessage) {
    const UINT tray_event = LOWORD(static_cast<DWORD>(lparam));
    if (tray_event == WM_LBUTTONUP || tray_event == WM_LBUTTONDBLCLK) {
      g_tray->ShowMainWindow();
    } else if (tray_event == WM_RBUTTONUP || tray_event == WM_CONTEXTMENU) {
      g_tray->ShowTrayContextMenu();
    }
    if (result != nullptr) *result = 0;
    return true;
  }

  if (message == WM_COMMAND && lparam == 0) {
    const UINT cmd = LOWORD(wparam);
    if (cmd >= kCmdTrayFirst && cmd <= kCmdTrayLast) {
      switch (cmd) {
        case kCmdTrayOpen:
          g_tray->ShowMainWindow();
          break;
        case kCmdTrayToggleCompanion: {
          const bool visible =
              g_tray->companion_hwnd != nullptr &&
              IsWindowVisible(g_tray->companion_hwnd) != FALSE;
          if (visible) {
            g_tray->companion_requested = false;
            g_tray->HideCompanion();
          } else {
            g_tray->companion_requested = true;
            g_tray->ShowCompanion(/*activate=*/true);
          }
          break;
        }
        case kCmdTrayStart:
          g_tray->SendMethod("startManual");
          break;
        case kCmdTrayPauseResume:
          g_tray->SendMethod(g_tray->IsPaused() ? "resume" : "pause");
          break;
        case kCmdTrayStop:
          g_tray->SendMethod("stop");
          break;
        case kCmdTrayQuit:
          g_tray->QuitFromTray();
          break;
        default:
          break;
      }
      if (result != nullptr) *result = 0;
      return true;
    }
    return false;
  }

  if (message == WM_CLOSE) {
    if (g_tray->allow_exit) {
      return false;
    }
    if (g_tray->quitting_from_tray) {
      g_tray->quitting_from_tray = false;
      return false;
    }
    if (g_tray->tray_added && g_tray->ShouldKeepAliveInTray()) {
      g_tray->hidden_to_tray = true;
      ShowWindow(g_tray->main_window, SW_HIDE);
      if (g_tray->HasActiveUi()) {
        g_tray->ShowCompanion(/*activate=*/false);
      }
      if (result != nullptr) *result = 0;
      return true;
    }
    return false;
  }

  return false;
}

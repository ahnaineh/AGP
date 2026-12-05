#include "capture_tray.h"

#include <gmodule.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <functional>
#include <memory>
#include <string>

namespace {
constexpr char kChannel[] = "org.agp.notebook/desktop_capture";
constexpr char kWatcher[] = "org.kde.StatusNotifierWatcher";
constexpr char kWatcherPath[] = "/StatusNotifierWatcher";
constexpr char kIdleIcon[] = "audio-input-microphone";
constexpr char kRecordingIcon[] = "media-record";
constexpr char kTitle[] = "Duo";

// Warm Editorial light defaults used until Flutter pushes the active theme.
struct ThemePalette {
  std::string background = "#F7F5F0";
  std::string surface = "#FFFFFF";
  std::string border = "#E6E1D6";
  std::string text_primary = "#1F1D1A";
  std::string text_secondary = "#6E685F";
  std::string accent = "#B85130";
  std::string accent_foreground = "#FFFFFF";
  std::string danger = "#C94A4A";
  std::string companion = "#9DB84A";
  std::string companion_ink = "#1F1D1A";
  std::string recording = "#C94A4A";
  bool is_dark = false;
};

// Seconds a Heads Up line stays in the companion window.
constexpr guint kHeadsUpNoteSeconds = 8;

void SetSourceHex(cairo_t* cr, const std::string& hex, double alpha = 1.0) {
  unsigned r = 0, g = 0, b = 0;
  if (hex.size() == 7 &&
      std::sscanf(hex.c_str() + 1, "%02x%02x%02x", &r, &g, &b) == 3) {
    cairo_set_source_rgba(cr, r / 255.0, g / 255.0, b / 255.0, alpha);
  } else {
    cairo_set_source_rgba(cr, 0.5, 0.5, 0.5, alpha);
  }
}

// Duo's quote mark centred on its head, in the 100-unit design box used by
// lib/ui/duo/duo_geometry.dart.
void DuoQuoteMarkPath(cairo_t* cr, double hx, double hy) {
  cairo_new_sub_path(cr);
  cairo_arc(cr, hx, hy, 15, M_PI, 2 * M_PI);
  cairo_curve_to(cr, hx + 15, hy + 22, hx + 2, hy + 38, hx - 17, hy + 45);
  cairo_curve_to(cr, hx - 6, hy + 35, hx + 1, hy + 25, hx, hy + 15);
  cairo_arc(cr, hx, hy, 15, M_PI / 2, M_PI);
  cairo_close_path(cr);
}

// Draws Duo in [size] px, matching DuoPose.listening (closed happy eyes,
// sound arcs and a red dot) while recording, else a resting face.
void PaintDuo(cairo_t* cr, double size, const ThemePalette& p,
              bool listening) {
  // DuoPoseLayout.listening: crop (15, 12, 72, 72), head (55, 38).
  const double hx = 55, hy = 38;
  cairo_save(cr);
  cairo_scale(cr, size / 72.0, size / 72.0);
  cairo_translate(cr, -15, -12);
  cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
  cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
  if (listening) {
    cairo_set_line_width(cr, 2.6);
    SetSourceHex(cr, p.companion, 0.95);
    cairo_move_to(cr, 33, 30);
    cairo_curve_to(cr, 29.667, 35.333, 29.667, 40.667, 33, 46);
    cairo_stroke(cr);
    SetSourceHex(cr, p.companion, 0.6);
    cairo_move_to(cr, 27, 26);
    cairo_curve_to(cr, 21.667, 34, 21.667, 42, 27, 50);
    cairo_stroke(cr);
    SetSourceHex(cr, p.recording);
    cairo_arc(cr, 72, 22, 5, 0, 2 * M_PI);
    cairo_fill(cr);
  }
  SetSourceHex(cr, p.companion);
  DuoQuoteMarkPath(cr, hx, hy);
  cairo_fill(cr);
  cairo_translate(cr, hx, hy);
  SetSourceHex(cr, p.companion_ink);
  if (listening) {
    cairo_set_line_width(cr, 2.6);
    cairo_move_to(cr, -10, -4);
    cairo_curve_to(cr, -8, -6, -6, -6, -4, -4);
    cairo_move_to(cr, -1, -4);
    cairo_curve_to(cr, 1, -6, 3, -6, 5, -4);
    cairo_stroke(cr);
  } else {
    for (const double cx : {-5.5, 4.0}) {
      cairo_save(cr);
      cairo_translate(cr, cx, -3);
      cairo_scale(cr, 3.0, 3.8);
      cairo_arc(cr, 0, 0, 1, 0, 2 * M_PI);
      cairo_restore(cr);
      cairo_fill(cr);
    }
  }
  cairo_set_line_width(cr, 2.2);
  cairo_move_to(cr, -7, 4);
  cairo_curve_to(cr, -4.667, 6, -2.333, 6, 0, 4);
  cairo_stroke(cr);
  cairo_restore(cr);
}

bool ParseHexColor(const char* raw, std::string* out) {
  if (raw == nullptr) return false;
  std::string value(raw);
  size_t start = 0;
  while (start < value.size() &&
         std::isspace(static_cast<unsigned char>(value[start]))) {
    ++start;
  }
  size_t end = value.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(value[end - 1]))) {
    --end;
  }
  value = value.substr(start, end - start);
  if (value.size() != 4 && value.size() != 7) return false;
  if (value[0] != '#') return false;
  for (size_t i = 1; i < value.size(); ++i) {
    if (!std::isxdigit(static_cast<unsigned char>(value[i]))) return false;
  }
  if (value.size() == 4) {
    std::string expanded = "#";
    expanded.push_back(value[1]);
    expanded.push_back(value[1]);
    expanded.push_back(value[2]);
    expanded.push_back(value[2]);
    expanded.push_back(value[3]);
    expanded.push_back(value[3]);
    *out = expanded;
  } else {
    *out = value;
  }
  return true;
}

int HexNibble(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
  if (c >= 'A' && c <= 'F') return 10 + (c - 'A');
  return 0;
}

bool InferDarkFromHex(const std::string& hex) {
  if (hex.size() != 7 || hex[0] != '#') return false;
  const int r = (HexNibble(hex[1]) << 4) | HexNibble(hex[2]);
  const int g = (HexNibble(hex[3]) << 4) | HexNibble(hex[4]);
  const int b = (HexNibble(hex[5]) << 4) | HexNibble(hex[6]);
  // Perceived luminance threshold (sRGB approximation).
  const double luminance = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
  return luminance < 0.5;
}

std::string FormatElapsed(gint64 total_seconds) {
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
  return std::string(buf);
}

std::string BuildCompanionCss(const ThemePalette& p) {
  const char* mix_hover = p.is_dark ? "#FFFFFF" : "#000000";
  const char* shadow_rgba =
      p.is_dark ? "rgba(0, 0, 0, 0.45)" : "rgba(24, 20, 16, 0.14)";
  const char* subtle_tint = p.is_dark ? "0.08" : "0.05";
  const char* follow_bg_alpha = p.is_dark ? "0.20" : "0.12";
  const char* follow_bg_hover_alpha = p.is_dark ? "0.28" : "0.19";
  const char* follow_border_alpha = p.is_dark ? "0.42" : "0.30";

  std::string css;
  css.reserve(4096);

  css += ".agp-capture {";
  css += "  background-color: " + p.background + ";";
  css += "  color: " + p.text_primary + ";";
  css += "  font-family: \"Lato\", \"Inter\", \"Cantarell\", sans-serif;";
  css += "  font-size: 13px;";
  css += "}\n";

  css += ".agp-capture.agp-composited {";
  css += "  background-color: transparent;";
  css += "}\n";

  css += ".agp-capture .capture-card {";
  css += "  background-color: " + p.background + ";";
  css += "  color: " + p.text_primary + ";";
  css += "  border: 1px solid " + p.border + ";";
  css += "  border-radius: 0px;";
  css += "  padding: 15px 16px 14px 16px;";
  css += "  margin: 0px;";
  css += "}\n";

  css += ".agp-capture.agp-composited .capture-card {";
  css += "  border-radius: 16px;";
  css += "  margin: 10px;";
  css += "  box-shadow: 0 8px 22px " + std::string(shadow_rgba) + ";";
  css += "}\n";

  css += ".agp-capture .capture-heading {";
  css += "  color: " + p.text_primary + ";";
  css += "  font-size: 13.5px;";
  css += "  font-weight: 700;";
  css += "}\n";

  css += ".agp-capture .capture-mark {";
  css += "  color: " + p.danger + ";";
  css += "  font-size: 11px;";
  css += "  margin-right: 1px;";
  css += "  opacity: 1.0;";
  css += "  transition: opacity 420ms ease-in-out;";
  css += "}\n";

  css += ".agp-capture .capture-mark.is-dim {";
  css += "  opacity: 0.35;";
  css += "}\n";

  css += ".agp-capture .capture-mark.is-paused {";
  css += "  color: " + p.text_secondary + ";";
  css += "  opacity: 0.72;";
  css += "}\n";

  css += ".agp-capture .capture-timer {";
  css += "  background-color: " + p.surface + ";";
  css += "  color: " + p.text_primary + ";";
  css += "  border: 1px solid " + p.border + ";";
  css += "  border-radius: 999px;";
  css += "  padding: 2px 9px;";
  css += "  font-family: \"JetBrains Mono\", \"DejaVu Sans Mono\", monospace;";
  css += "  font-size: 11.5px;";
  css += "  font-weight: 600;";
  css += "}\n";

  css += ".agp-capture .capture-timer.is-live {";
  css += "  background-color: alpha(" + p.danger + ", 0.11);";
  css += "  border-color: alpha(" + p.danger + ", 0.28);";
  css += "  color: " + p.danger + ";";
  css += "}\n";

  css += ".agp-capture .capture-detail {";
  css += "  color: " + p.text_secondary + ";";
  css += "  font-size: 12.5px;";
  css += "}\n";

  css += ".agp-capture .capture-detail.is-error {";
  css += "  color: " + p.danger + ";";
  css += "}\n";

  css += ".agp-capture separator.capture-divider {";
  css += "  background-color: " + p.border + ";";
  css += "  min-height: 1px;";
  css += "  border: none;";
  css += "  margin: 3px 0px;";
  css += "}\n";

  // Reset default GTK button chrome so all buttons render as crisp pills.
  css += ".agp-capture button {";
  css += "  background-image: none;";
  css += "  box-shadow: none;";
  css += "  text-shadow: none;";
  css += "  -gtk-icon-shadow: none;";
  css += "  border-radius: 999px;";
  css += "  padding: 5px 13px;";
  css += "  min-height: 26px;";
  css += "  font-size: 12.5px;";
  css += "  font-weight: 600;";
  css += "  border: 1px solid " + p.border + ";";
  css += "  background-color: " + p.surface + ";";
  css += "  color: " + p.text_primary + ";";
  css += "  transition: background-color 140ms ease, border-color 140ms ease;";
  css += "}\n";

  css += ".agp-capture button:hover {";
  css += "  background-color: mix(" + p.surface + ", " + mix_hover + ", " +
         subtle_tint + ");";
  css += "  border-color: mix(" + p.border + ", " + p.text_primary + ", 0.14);";
  css += "}\n";

  css += ".agp-capture button:active {";
  css += "  background-color: mix(" + p.surface + ", " + mix_hover + ", 0.11);";
  css += "}\n";

  css += ".agp-capture button:disabled {";
  css += "  opacity: 0.48;";
  css += "}\n";

  css += ".agp-capture button:focus {";
  css += "  outline: 2px solid alpha(" + p.accent + ", 0.65);";
  css += "  outline-offset: 1px;";
  css += "}\n";

  css += ".agp-capture button.capture-btn-secondary.is-active {";
  css += "  background-color: alpha(" + p.accent + ", " + follow_bg_alpha + ");";
  css += "  border-color: alpha(" + p.accent + ", " + follow_border_alpha + ");";
  css += "  color: " + p.accent + ";";
  css += "}\n";

  css += ".agp-capture button.capture-btn-ghost {";
  css += "  background-color: transparent;";
  css += "  border-color: transparent;";
  css += "  color: " + p.text_secondary + ";";
  css += "}\n";

  css += ".agp-capture button.capture-btn-ghost:hover {";
  css += "  background-color: mix(" + p.background + ", " + mix_hover + ", " +
         subtle_tint + ");";
  css += "  border-color: " + p.border + ";";
  css += "  color: " + p.text_primary + ";";
  css += "}\n";

  css += ".agp-capture button.capture-btn-primary {";
  css += "  background-color: " + p.accent + ";";
  css += "  border-color: " + p.accent + ";";
  css += "  color: " + p.accent_foreground + ";";
  css += "}\n";

  css += ".agp-capture button.capture-btn-primary:hover {";
  css += "  background-color: mix(" + p.accent + ", " + mix_hover + ", 0.10);";
  css += "  border-color: mix(" + p.accent + ", " + mix_hover + ", 0.10);";
  css += "}\n";

  css += ".agp-capture button.capture-btn-danger {";
  css += "  background-color: " + p.danger + ";";
  css += "  border-color: " + p.danger + ";";
  css += "  color: #FFFFFF;";
  css += "}\n";

  css += ".agp-capture button.capture-btn-danger:hover {";
  css += "  background-color: mix(" + p.danger + ", " + mix_hover + ", 0.10);";
  css += "  border-color: mix(" + p.danger + ", " + mix_hover + ", 0.10);";
  css += "}\n";

  css += ".agp-capture button.capture-close {";
  css += "  background-color: transparent;";
  css += "  border-color: transparent;";
  css += "  color: " + p.text_secondary + ";";
  css += "  border-radius: 999px;";
  css += "  min-width: 24px;";
  css += "  min-height: 24px;";
  css += "  padding: 0px 6px;";
  css += "  font-size: 14px;";
  css += "  font-weight: 600;";
  css += "}\n";

  css += ".agp-capture button.capture-close:hover {";
  css += "  background-color: mix(" + p.background + ", " + mix_hover + ", 0.08);";
  css += "  color: " + p.text_primary + ";";
  css += "}\n";

  css += ".agp-capture .capture-heads-up {";
  css += "  background-color: alpha(" + p.companion + ", 0.16);";
  css += "  border: 1px solid alpha(" + p.companion + ", 0.55);";
  css += "  border-radius: 10px;";
  css += "  padding: 6px 10px;";
  css += "  color: " + p.text_primary + ";";
  css += "  font-size: 12.5px;";
  css += "}\n";

  css += ".agp-capture button.capture-follow-ups {";
  css += "  background-color: alpha(" + p.accent + ", " + follow_bg_alpha + ");";
  css += "  border-color: alpha(" + p.accent + ", " + follow_border_alpha + ");";
  css += "  color: " + p.text_primary + ";";
  css += "  padding: 4px 11px;";
  css += "  min-height: 24px;";
  css += "  font-size: 12px;";
  css += "}\n";

  css += ".agp-capture button.capture-follow-ups:hover {";
  css += "  background-color: alpha(" + p.accent + ", " +
         follow_bg_hover_alpha + ");";
  css += "}\n";

  css += ".agp-capture button.capture-btn-compact {";
  css += "  padding: 3px 10px;";
  css += "  min-height: 22px;";
  css += "  font-size: 11.5px;";
  css += "}\n";

  // Notes panel styling.
  css += ".agp-capture .capture-section-label {";
  css += "  color: " + p.text_secondary + ";";
  css += "  font-size: 11.5px;";
  css += "  font-weight: 700;";
  css += "}\n";

  css += ".agp-capture scrolledwindow.capture-editor-wrap {";
  css += "  background-color: " + p.surface + ";";
  css += "  border: 1px solid " + p.border + ";";
  css += "  border-radius: 10px;";
  css += "  padding: 4px 2px;";
  css += "}\n";

  css += ".agp-capture scrolledwindow.capture-editor-wrap.is-focused {";
  css += "  border-color: " + p.accent + ";";
  css += "}\n";

  css += ".agp-capture textview, .agp-capture textview text {";
  css += "  background-color: " + p.surface + ";";
  css += "  color: " + p.text_primary + ";";
  css += "  caret-color: " + p.accent + ";";
  css += "  font-size: 12.5px;";
  css += "}\n";

  css += ".agp-capture textview text selection {";
  css += "  background-color: alpha(" + p.accent + ", 0.25);";
  css += "  color: " + p.text_primary + ";";
  css += "}\n";

  css += ".agp-capture checkbutton {";
  css += "  color: " + p.text_secondary + ";";
  css += "  font-size: 12px;";
  css += "}\n";

  css += ".agp-capture checkbutton check {";
  css += "  background-color: " + p.surface + ";";
  css += "  background-image: none;";
  css += "  box-shadow: none;";
  css += "  border: 1px solid " + p.border + ";";
  css += "  border-radius: 4px;";
  css += "}\n";

  css += ".agp-capture checkbutton check:checked {";
  css += "  background-color: " + p.accent + ";";
  css += "  border-color: " + p.accent + ";";
  css += "  color: " + p.accent_foreground + ";";
  css += "}\n";

  css += ".agp-capture .capture-status {";
  css += "  color: " + p.text_secondary + ";";
  css += "  font-size: 11.5px;";
  css += "}\n";

  css += ".agp-capture expander title {";
  css += "  color: " + p.text_secondary + ";";
  css += "  font-size: 12px;";
  css += "  font-weight: 600;";
  css += "}\n";

  css += ".agp-capture expander title:hover {";
  css += "  color: " + p.text_primary + ";";
  css += "}\n";

  css += ".agp-capture .capture-note-card {";
  css += "  background-color: " + p.surface + ";";
  css += "  border: 1px solid " + p.border + ";";
  css += "  border-radius: 10px;";
  css += "  padding: 8px 10px;";
  css += "}\n";

  css += ".agp-capture .capture-note-meta {";
  css += "  color: " + p.text_secondary + ";";
  css += "  font-size: 11px;";
  css += "  font-weight: 600;";
  css += "}\n";

  css += ".agp-capture .capture-note-body {";
  css += "  color: " + p.text_primary + ";";
  css += "  font-size: 12.5px;";
  css += "}\n";

  css += ".agp-capture .capture-note-suggestion {";
  css += "  color: " + p.accent + ";";
  css += "  font-size: 11.5px;";
  css += "  font-weight: 600;";
  css += "}\n";

  return css;
}
}  // namespace

struct CaptureTray {
  GtkWindow* notebook = nullptr;
  FlMethodChannel* channel = nullptr;
  GCancellable* cancellable = g_cancellable_new();
  GtkWidget* menu = nullptr;
  GtkWidget* tray_status = nullptr;
  GtkWidget* manual = nullptr;
  GtkWidget* tray_stop = nullptr;
  GtkWindow* overlay = nullptr;
  GtkCssProvider* css_provider = nullptr;
  GdkScreen* css_screen = nullptr;
  ThemePalette palette;
  GtkWidget* heading = nullptr;
  GtkWidget* recording_mark = nullptr;
  GtkWidget* elapsed_label = nullptr;
  GtkWidget* close_button = nullptr;
  GtkWidget* pin_button = nullptr;
  GtkWidget* detail = nullptr;
  GtkWidget* primary = nullptr;
  GtkWidget* dismiss = nullptr;
  GtkWidget* pause = nullptr;
  GtkWidget* notes_toggle = nullptr;
  GtkWidget* heads_up = nullptr;
  GtkWidget* heads_up_note = nullptr;
  guint heads_up_note_source = 0;
  GtkWidget* duo = nullptr;
  GtkWidget* notes_panel = nullptr;
  GtkWidget* editor_wrap = nullptr;
  GtkWidget* editor = nullptr;
  GtkWidget* anchor = nullptr;
  GtkWidget* notes_status = nullptr;
  GtkWidget* notes_save = nullptr;
  GtkWidget* notes_cancel = nullptr;
  GtkWidget* prior = nullptr;
  GtkWidget* note_rows = nullptr;
  std::string capture_id;
  std::string timer_capture_id;
  std::string notes_meeting;
  std::string editing_note;
  bool draft_started = false;
  bool anchor_pending = false;
  unsigned draft_generation = 0;
  bool draft_dirty = false;
  bool note_busy = false;
  bool ignore_editor = false;
  GObject* indicator = nullptr;
  GDBusProxy* watcher = nullptr;
  bool indicator_connected = false;
  bool ready = false;
  bool can_start = false;
  bool can_stop = false;
  bool can_pause = false;
  bool can_resume = false;
  bool hidden_to_tray = false;
  bool quitting_from_tray = false;
  bool companion_requested = false;
  bool companion_pinned = true;
  std::string state = "idle";
  std::string offer_id;
  std::string offer_application;
  bool offer_verified_joined = false;
  std::string error_message;
  gint64 elapsed_accumulated_us = 0;
  gint64 segment_started_us = 0;
  guint timer_source_id = 0;
  bool pulse_dim = false;
  void (*set_status)(GObject*, int) = nullptr;
  void (*set_icon)(GObject*, const char*) = nullptr;

  void ShowNotebook() {
    hidden_to_tray = false;
    gtk_window_present(notebook);
  }

  bool TrayAvailable() const {
    if (!ready || !indicator_connected || watcher == nullptr) return false;
    g_autofree char* owner = g_dbus_proxy_get_name_owner(watcher);
    g_autoptr(GVariant) host = g_dbus_proxy_get_cached_property(
        watcher, "IsStatusNotifierHostRegistered");
    return owner != nullptr && host != nullptr &&
           g_variant_is_of_type(host, G_VARIANT_TYPE_BOOLEAN) &&
           g_variant_get_boolean(host);
  }

  void RestoreIfTrayLost() {
    if (hidden_to_tray && !TrayAvailable()) ShowNotebook();
  }

  void Send(const char* method, FlValue* arguments = nullptr) {
    fl_method_channel_invoke_method(channel, method, arguments, cancellable,
                                    nullptr, nullptr);
  }

  void Quit() {
    if (!ready || quitting_from_tray) return;
    quitting_from_tray = true;
    // Deliver a real notebook close through Flutter's cancelable exit path.
    // Present the notebook first so an exit the host cancels stays recoverable.
    ShowNotebook();
    gtk_window_close(notebook);
  }

  void SendOfferAction(const char* method) {
    if (offer_id.empty()) return;
    g_autoptr(FlValue) id = fl_value_new_string(offer_id.c_str());
    Send(method, id);
  }
};

namespace {

const char* ReadString(FlValue* state, const char* key) {
  FlValue* value = fl_value_lookup_string(state, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(value)
             : "";
}

bool ReadBool(FlValue* state, const char* key) {
  FlValue* value = fl_value_lookup_string(state, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
         fl_value_get_bool(value);
}

void ApplyThemeCss(CaptureTray* tray) {
  if (tray->overlay == nullptr) return;
  if (tray->css_provider == nullptr) {
    tray->css_provider = gtk_css_provider_new();
    tray->css_screen = gtk_window_get_screen(tray->overlay);
    gtk_style_context_add_provider_for_screen(
        tray->css_screen, GTK_STYLE_PROVIDER(tray->css_provider),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  }
  const std::string css = BuildCompanionCss(tray->palette);
  g_autoptr(GError) error = nullptr;
  if (!gtk_css_provider_load_from_data(tray->css_provider, css.c_str(), -1,
                                       &error) &&
      error != nullptr) {
    g_warning("AGP companion CSS error: %s", error->message);
  }
}

void UpdatePaletteFromArgs(CaptureTray* tray, FlValue* args) {
  auto apply_color = [args](const char* key, std::string* target) -> bool {
    FlValue* value = fl_value_lookup_string(args, key);
    if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
      return false;
    }
    std::string parsed;
    if (!ParseHexColor(fl_value_get_string(value), &parsed)) return false;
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
  if (tray->duo != nullptr) gtk_widget_queue_draw(tray->duo);

  FlValue* dark = fl_value_lookup_string(args, "isDark");
  if (dark != nullptr && fl_value_get_type(dark) == FL_VALUE_TYPE_BOOL) {
    tray->palette.is_dark = fl_value_get_bool(dark);
  } else if (bg_updated) {
    tray->palette.is_dark = InferDarkFromHex(tray->palette.background);
  }
  ApplyThemeCss(tray);
}

gint64 CurrentElapsedSeconds(const CaptureTray* tray) {
  gint64 total_us = tray->elapsed_accumulated_us;
  if (tray->segment_started_us > 0) {
    const gint64 now = g_get_monotonic_time();
    if (now > tray->segment_started_us) {
      total_us += (now - tray->segment_started_us);
    }
  }
  return total_us / G_USEC_PER_SEC;
}

void UpdateElapsedDisplay(CaptureTray* tray) {
  if (tray->elapsed_label == nullptr) return;
  const std::string formatted = FormatElapsed(CurrentElapsedSeconds(tray));
  gtk_label_set_text(GTK_LABEL(tray->elapsed_label), formatted.c_str());
}

void StopElapsedTimer(CaptureTray* tray) {
  if (tray->timer_source_id != 0) {
    g_source_remove(tray->timer_source_id);
    tray->timer_source_id = 0;
  }
  if (tray->recording_mark != nullptr) {
    tray->pulse_dim = false;
    gtk_style_context_remove_class(
        gtk_widget_get_style_context(tray->recording_mark), "is-dim");
  }
}

bool HasActiveCaptureSession(const CaptureTray* tray) {
  return tray->state == "recording" || tray->state == "paused" ||
         tray->state == "pausing" || tray->state == "resuming" ||
         tray->state == "stopping";
}

void SyncElapsedTimer(CaptureTray* tray, gint64 elapsed_ms) {
  if (!HasActiveCaptureSession(tray)) {
    StopElapsedTimer(tray);
    tray->elapsed_accumulated_us = 0;
    tray->segment_started_us = 0;
    tray->timer_capture_id.clear();
    UpdateElapsedDisplay(tray);
    return;
  }

  if (!tray->capture_id.empty() && tray->timer_capture_id != tray->capture_id) {
    tray->timer_capture_id = tray->capture_id;
    tray->elapsed_accumulated_us = 0;
    tray->segment_started_us = 0;
  }

  // Use the controller's clock when present and keep ticking locally between
  // updates. Older controllers only send the capture state.
  if (elapsed_ms >= 0 && elapsed_ms <= G_MAXINT64 / G_TIME_SPAN_MILLISECOND) {
    tray->elapsed_accumulated_us = elapsed_ms * G_TIME_SPAN_MILLISECOND;
    tray->segment_started_us = 0;
  }

  if (tray->state == "recording") {
    if (tray->segment_started_us == 0) {
      tray->segment_started_us = g_get_monotonic_time();
    }
    if (tray->timer_source_id == 0) {
      tray->timer_source_id = g_timeout_add_seconds(
          1,
          +[](gpointer data) -> gboolean {
            auto* self = static_cast<CaptureTray*>(data);
            if (self->state != "recording") {
              self->timer_source_id = 0;
              return G_SOURCE_REMOVE;
            }
            UpdateElapsedDisplay(self);
            if (self->recording_mark != nullptr) {
              self->pulse_dim = !self->pulse_dim;
              auto* ctx = gtk_widget_get_style_context(self->recording_mark);
              if (self->pulse_dim) {
                gtk_style_context_add_class(ctx, "is-dim");
              } else {
                gtk_style_context_remove_class(ctx, "is-dim");
              }
            }
            return G_SOURCE_CONTINUE;
          },
          tray);
    }
  } else {
    if (tray->segment_started_us > 0) {
      const gint64 now = g_get_monotonic_time();
      if (now > tray->segment_started_us) {
        tray->elapsed_accumulated_us += (now - tray->segment_started_us);
      }
      tray->segment_started_us = 0;
    }
    StopElapsedTimer(tray);
  }
  UpdateElapsedDisplay(tray);
}

void ShowOverlay(GtkWindow* window, bool present = false) {
  const bool was_visible = gtk_widget_get_visible(GTK_WIDGET(window)) != FALSE;
  if (!was_visible) {
    gtk_widget_show(GTK_WIDGET(window));
#ifdef GDK_WINDOWING_X11
    GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
    if (GDK_IS_X11_DISPLAY(display)) {
      GdkSeat* seat = gdk_display_get_default_seat(display);
      GdkDevice* pointer =
          seat != nullptr ? gdk_seat_get_pointer(seat) : nullptr;
      gint x = 0;
      gint y = 0;
      if (pointer != nullptr) gdk_device_get_position(pointer, nullptr, &x, &y);
      GdkMonitor* monitor = gdk_display_get_monitor_at_point(display, x, y);
      if (monitor != nullptr) {
        GdkRectangle area;
        gdk_monitor_get_workarea(monitor, &area);
        gint width = 0;
        gint height = 0;
        gtk_window_get_size(window, &width, &height);
        gtk_window_move(window, area.x + area.width - width - 20,
                        area.y + area.height - height - 40);
      }
    }
#endif
  }
  if (present) {
    gtk_window_present(window);
  }
}

void SyncNotesToggleStyle(CaptureTray* tray) {
  if (tray->notes_toggle == nullptr || tray->notes_panel == nullptr) return;
  auto* ctx = gtk_widget_get_style_context(tray->notes_toggle);
  if (gtk_widget_get_visible(tray->notes_panel)) {
    gtk_style_context_add_class(ctx, "is-active");
  } else {
    gtk_style_context_remove_class(ctx, "is-active");
  }
}

void CloseOverlay(CaptureTray* tray) {
  tray->companion_requested = false;
  if (!tray->offer_id.empty()) {
    tray->SendOfferAction("dismissOffer");
  } else if (tray->hidden_to_tray) {
    tray->ShowNotebook();
  }
  if (tray->overlay != nullptr) {
    gtk_widget_hide(GTK_WIDGET(tray->overlay));
  }
}

void UpdateNoteControls(CaptureTray* tray) {
  gtk_widget_set_sensitive(tray->notes_save, tray->draft_dirty &&
                                                 !tray->note_busy &&
                                                 !tray->anchor_pending);
  gtk_widget_set_sensitive(tray->notes_cancel, !tray->note_busy);
  gtk_widget_set_sensitive(tray->editor, !tray->note_busy);
  gtk_widget_set_sensitive(tray->note_rows,
                           !tray->draft_dirty && !tray->note_busy);
}

void NoteRequest(
    CaptureTray* tray, const char* method, FlValue* args,
    std::function<void(CaptureTray*, FlValue*, const char*)> done) {
  using Completion = decltype(done);
  fl_method_channel_invoke_method(
      tray->channel, method, args, tray->cancellable,
      +[](GObject* object, GAsyncResult* result, gpointer data) {
        std::unique_ptr<Completion> finish(static_cast<Completion*>(data));
        auto* channel = FL_METHOD_CHANNEL(object);
        auto* self = static_cast<CaptureTray*>(
            g_object_get_data(G_OBJECT(channel), "capture-tray"));
        if (self == nullptr) return;
        g_autoptr(GError) error = nullptr;
        g_autoptr(FlMethodResponse) response =
            fl_method_channel_invoke_method_finish(channel, result, &error);
        if (response == nullptr || !FL_IS_METHOD_SUCCESS_RESPONSE(response)) {
          (*finish)(self, nullptr,
                    "Could not open or save the note. Try again.");
        } else {
          (*finish)(self,
                    fl_method_success_response_get_result(
                        FL_METHOD_SUCCESS_RESPONSE(response)),
                    nullptr);
        }
      },
      new Completion(std::move(done)));
}

FlValue* NoteArguments(CaptureTray* tray) {
  auto* args = fl_value_new_map();
  fl_value_set_string_take(args, "meeting",
                           fl_value_new_string(tray->notes_meeting.c_str()));
  return args;
}

void NoteStatus(CaptureTray* tray, const char* message) {
  gtk_label_set_text(GTK_LABEL(tray->notes_status), message);
  gtk_widget_set_visible(tray->notes_status, message != nullptr && *message);
}

void ResetDraft(CaptureTray* tray) {
  if (tray->draft_started) {
    g_autoptr(FlValue) args = NoteArguments(tray);
    tray->Send("notesCancel", args);
  }
  tray->editing_note.clear();
  tray->draft_dirty = false;
  tray->draft_started = false;
  tray->anchor_pending = false;
  ++tray->draft_generation;
  tray->ignore_editor = true;
  gtk_text_buffer_set_text(
      gtk_text_view_get_buffer(GTK_TEXT_VIEW(tray->editor)), "", -1);
  tray->ignore_editor = false;
  gtk_widget_hide(tray->anchor);
  gtk_button_set_label(GTK_BUTTON(tray->notes_save), "Save note");
  UpdateNoteControls(tray);
}

void LoadPrior(CaptureTray* tray) {
  if (tray->notes_meeting.empty() || tray->prior == nullptr ||
      !gtk_expander_get_expanded(GTK_EXPANDER(tray->prior))) {
    return;
  }
  g_autoptr(FlValue) args = NoteArguments(tray);
  NoteRequest(
      tray, "notesList", args,
      [meeting = tray->notes_meeting](CaptureTray* self, FlValue* list,
                                      const char* error) {
        if (self->notes_meeting != meeting) return;
        if (error != nullptr) {
          NoteStatus(self, error);
          return;
        }
        gtk_container_foreach(
            GTK_CONTAINER(self->note_rows),
            +[](GtkWidget* widget, gpointer) { gtk_widget_destroy(widget); },
            nullptr);
        if (list == nullptr || fl_value_get_type(list) != FL_VALUE_TYPE_LIST) {
          return;
        }
        if (fl_value_get_length(list) == 0) {
          auto* empty = gtk_label_new("No saved notes yet.");
          gtk_style_context_add_class(gtk_widget_get_style_context(empty),
                                      "capture-note-meta");
          gtk_label_set_xalign(GTK_LABEL(empty), 0);
          gtk_container_add(GTK_CONTAINER(self->note_rows), empty);
        }
        for (size_t i = 0; i < fl_value_get_length(list); i++) {
          FlValue* data = fl_value_get_list_value(list, i);
          GtkWidget* row = gtk_box_new(GTK_ORIENTATION_VERTICAL, 5);
          gtk_style_context_add_class(gtk_widget_get_style_context(row),
                                      "capture-note-card");
          GtkWidget* label = gtk_label_new(ReadString(data, "label"));
          gtk_label_set_xalign(GTK_LABEL(label), 0);
          gtk_style_context_add_class(gtk_widget_get_style_context(label),
                                      "capture-note-meta");
          GtkWidget* text = gtk_label_new(ReadString(data, "text"));
          gtk_style_context_add_class(gtk_widget_get_style_context(text),
                                      "capture-note-body");
          gtk_label_set_line_wrap(GTK_LABEL(text), TRUE);
          gtk_label_set_line_wrap_mode(GTK_LABEL(text), PANGO_WRAP_WORD_CHAR);
          gtk_label_set_max_width_chars(GTK_LABEL(text), 30);
          gtk_label_set_xalign(GTK_LABEL(text), 0);
          GtkWidget* edit = gtk_button_new_with_label("Edit note");
          gtk_style_context_add_class(gtk_widget_get_style_context(edit),
                                      "capture-btn-compact");
          gtk_widget_set_halign(edit, GTK_ALIGN_START);
          g_object_set_data_full(G_OBJECT(edit), "note-id",
                                 g_strdup(ReadString(data, "id")), g_free);
          g_object_set_data_full(G_OBJECT(edit), "note-text",
                                 g_strdup(ReadString(data, "text")), g_free);
          g_signal_connect(
              edit, "clicked",
              G_CALLBACK(+[](GtkWidget* widget, CaptureTray* active) {
                if (active->draft_dirty || active->note_busy) return;
                active->editing_note = static_cast<const char*>(
                    g_object_get_data(G_OBJECT(widget), "note-id"));
                const char* note_text = static_cast<const char*>(
                    g_object_get_data(G_OBJECT(widget), "note-text"));
                active->ignore_editor = true;
                gtk_text_buffer_set_text(
                    gtk_text_view_get_buffer(GTK_TEXT_VIEW(active->editor)),
                    note_text, -1);
                active->ignore_editor = false;
                active->draft_dirty = true;
                gtk_button_set_label(GTK_BUTTON(active->notes_save),
                                     "Save edit");
                NoteStatus(active, "Editing saved note");
                gtk_widget_grab_focus(active->editor);
                UpdateNoteControls(active);
              }),
              self);
          for (GtkWidget* child : {label, text}) {
            gtk_container_add(GTK_CONTAINER(row), child);
          }
          auto* actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
          gtk_box_pack_start(GTK_BOX(actions), edit, FALSE, FALSE, 0);
          if (g_strcmp0(ReadString(data, "author"), "user") == 0) {
            const auto* suggestion = ReadString(data, "suggestion");
            if (*suggestion != '\0') {
              auto* status = gtk_label_new(suggestion);
              gtk_style_context_add_class(gtk_widget_get_style_context(status),
                                          "capture-note-suggestion");
              gtk_label_set_xalign(GTK_LABEL(status), 0);
              gtk_container_add(GTK_CONTAINER(row), status);
            }
            auto* review = gtk_button_new_with_label(
                g_strcmp0(suggestion, "Suggestion ready") == 0
                    ? "Review suggestion…"
                    : "Review wording…");
            gtk_style_context_add_class(gtk_widget_get_style_context(review),
                                        "capture-btn-compact");
            gtk_widget_set_halign(review, GTK_ALIGN_START);
            g_object_set_data_full(G_OBJECT(review), "note-id",
                                   g_strdup(ReadString(data, "id")), g_free);
            g_signal_connect(
                review, "clicked",
                G_CALLBACK(+[](GtkWidget* widget, CaptureTray* active) {
                  if (active->draft_dirty || active->note_busy) return;
                  g_autoptr(FlValue) review_args = NoteArguments(active);
                  const auto* id = static_cast<const char*>(
                      g_object_get_data(G_OBJECT(widget), "note-id"));
                  fl_value_set_string_take(review_args, "id",
                                           fl_value_new_string(id));
                  NoteRequest(
                      active, "notesReview", review_args,
                      [](CaptureTray* current, FlValue*,
                         const char* review_err) {
                        if (review_err != nullptr) {
                          NoteStatus(current, review_err);
                        } else {
                          gtk_widget_hide(current->notes_panel);
                          SyncNotesToggleStyle(current);
                          current->ShowNotebook();
                        }
                      });
                }),
                self);
            gtk_box_pack_start(GTK_BOX(actions), review, FALSE, FALSE, 0);
          }
          gtk_container_add(GTK_CONTAINER(row), actions);
          gtk_container_add(GTK_CONTAINER(self->note_rows), row);
        }
        gtk_widget_show_all(self->note_rows);
      });
}

void MakeNotes(CaptureTray* tray, GtkWidget* content) {
  tray->notes_panel = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->notes_panel),
                              "capture-notes-panel");
  gtk_box_pack_start(GTK_BOX(content), tray->notes_panel, FALSE, FALSE, 0);

  GtkWidget* divider = gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
  gtk_style_context_add_class(gtk_widget_get_style_context(divider),
                              "capture-divider");
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), divider);

  GtkWidget* caption = gtk_label_new("Meeting note");
  gtk_style_context_add_class(gtk_widget_get_style_context(caption),
                              "capture-section-label");
  gtk_label_set_xalign(GTK_LABEL(caption), 0);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), caption);

  tray->editor_wrap = gtk_scrolled_window_new(nullptr, nullptr);
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->editor_wrap),
                              "capture-editor-wrap");
  gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(tray->editor_wrap),
                                 GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
  gtk_scrolled_window_set_shadow_type(GTK_SCROLLED_WINDOW(tray->editor_wrap),
                                      GTK_SHADOW_NONE);
  gtk_widget_set_size_request(tray->editor_wrap, -1, 82);
  tray->editor = gtk_text_view_new();
  gtk_label_set_mnemonic_widget(GTK_LABEL(caption), tray->editor);
  gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(tray->editor), GTK_WRAP_WORD_CHAR);
  gtk_text_view_set_left_margin(GTK_TEXT_VIEW(tray->editor), 8);
  gtk_text_view_set_right_margin(GTK_TEXT_VIEW(tray->editor), 8);
  gtk_text_view_set_top_margin(GTK_TEXT_VIEW(tray->editor), 4);
  gtk_text_view_set_bottom_margin(GTK_TEXT_VIEW(tray->editor), 4);
  gtk_container_add(GTK_CONTAINER(tray->editor_wrap), tray->editor);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), tray->editor_wrap);

  g_signal_connect(
      tray->editor, "focus-in-event",
      G_CALLBACK(+[](GtkWidget*, GdkEvent*, CaptureTray* self) -> gboolean {
        if (self->editor_wrap != nullptr) {
          gtk_style_context_add_class(
              gtk_widget_get_style_context(self->editor_wrap), "is-focused");
        }
        return FALSE;
      }),
      tray);
  g_signal_connect(
      tray->editor, "focus-out-event",
      G_CALLBACK(+[](GtkWidget*, GdkEvent*, CaptureTray* self) -> gboolean {
        if (self->editor_wrap != nullptr) {
          gtk_style_context_remove_class(
              gtk_widget_get_style_context(self->editor_wrap), "is-focused");
        }
        return FALSE;
      }),
      tray);

  tray->anchor = gtk_check_button_new_with_label("Attach first typing time");
  tray->notes_status = gtk_label_new("");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->notes_status),
                              "capture-status");
  gtk_label_set_xalign(GTK_LABEL(tray->notes_status), 0);
  gtk_label_set_line_wrap(GTK_LABEL(tray->notes_status), TRUE);
  gtk_label_set_max_width_chars(GTK_LABEL(tray->notes_status), 38);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), tray->anchor);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), tray->notes_status);

  auto* buttons = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  tray->notes_cancel = gtk_button_new_with_label("Clear editor");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->notes_cancel),
                              "capture-btn-ghost");
  tray->notes_save = gtk_button_new_with_label("Save note");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->notes_save),
                              "capture-btn-primary");
  gtk_box_pack_end(GTK_BOX(buttons), tray->notes_save, FALSE, FALSE, 0);
  gtk_box_pack_end(GTK_BOX(buttons), tray->notes_cancel, FALSE, FALSE, 0);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), buttons);

  tray->prior = gtk_expander_new("Prior notes");
  auto* scroll = gtk_scrolled_window_new(nullptr, nullptr);
  gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll), GTK_POLICY_NEVER,
                                 GTK_POLICY_AUTOMATIC);
  gtk_widget_set_size_request(scroll, -1, 132);
  tray->note_rows = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
  gtk_container_add(GTK_CONTAINER(scroll), tray->note_rows);
  gtk_container_add(GTK_CONTAINER(tray->prior), scroll);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), tray->prior);

  g_signal_connect_swapped(
      tray->prior, "notify::expanded",
      G_CALLBACK(+[](CaptureTray* self) { LoadPrior(self); }), tray);
  g_signal_connect_swapped(
      tray->notes_cancel, "clicked", G_CALLBACK(+[](CaptureTray* self) {
        ResetDraft(self);
        NoteStatus(self, "");
        if (self->capture_id != self->notes_meeting) {
          gtk_widget_hide(self->notes_panel);
          SyncNotesToggleStyle(self);
          if (self->capture_id.empty() && self->state == "idle" &&
              !self->companion_requested) {
            gtk_widget_hide(GTK_WIDGET(self->overlay));
          }
        }
      }),
      tray);
  g_signal_connect_swapped(
      tray->notes_save, "clicked", G_CALLBACK(+[](CaptureTray* self) {
        if (self->note_busy || !self->draft_dirty) return;
        auto* buffer = gtk_text_view_get_buffer(GTK_TEXT_VIEW(self->editor));
        GtkTextIter start;
        GtkTextIter end;
        gtk_text_buffer_get_bounds(buffer, &start, &end);
        g_autofree char* text =
            gtk_text_buffer_get_text(buffer, &start, &end, FALSE);
        g_autofree char* checked = g_strdup(text);
        if (*g_strstrip(checked) == '\0' || g_utf8_strlen(text, -1) > 8000) {
          NoteStatus(self, "Enter a note of 1–8,000 characters.");
          return;
        }
        g_autoptr(FlValue) args = NoteArguments(self);
        fl_value_set_string_take(args, "text", fl_value_new_string(text));
        fl_value_set_string_take(
            args, "anchored",
            fl_value_new_bool(
                gtk_widget_get_visible(self->anchor) &&
                gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(self->anchor))));
        if (!self->editing_note.empty()) {
          fl_value_set_string_take(
              args, "id", fl_value_new_string(self->editing_note.c_str()));
        }
        self->note_busy = true;
        UpdateNoteControls(self);
        NoteRequest(
            self, "notesSave", args,
            [](CaptureTray* active, FlValue*, const char* error) {
              active->note_busy = false;
              if (error != nullptr) {
                NoteStatus(active, error);
              } else {
                ResetDraft(active);
                NoteStatus(active, "Note saved");
                if (gtk_expander_get_expanded(GTK_EXPANDER(active->prior))) {
                  LoadPrior(active);
                } else {
                  gtk_expander_set_expanded(GTK_EXPANDER(active->prior), TRUE);
                }
                if (active->capture_id.empty() && active->state == "idle" &&
                    !active->companion_requested) {
                  gtk_widget_hide(GTK_WIDGET(active->overlay));
                }
              }
              UpdateNoteControls(active);
            });
      }),
      tray);
  g_signal_connect(
      gtk_text_view_get_buffer(GTK_TEXT_VIEW(tray->editor)), "changed",
      G_CALLBACK(+[](GtkTextBuffer* buffer, CaptureTray* self) {
        if (self->ignore_editor || self->note_busy) return;
        self->draft_dirty = gtk_text_buffer_get_char_count(buffer) > 0 ||
                            !self->editing_note.empty();
        UpdateNoteControls(self);
        if (!self->draft_dirty || self->draft_started ||
            !self->editing_note.empty()) {
          return;
        }
        self->draft_started = true;
        self->anchor_pending = true;
        const auto generation = ++self->draft_generation;
        UpdateNoteControls(self);
        NoteStatus(self, "");
        g_autoptr(FlValue) args = NoteArguments(self);
        NoteRequest(
            self, "notesBegin", args,
            [generation](CaptureTray* active, FlValue* value,
                         const char* error) {
              if (active->draft_generation != generation) return;
              active->anchor_pending = false;
              UpdateNoteControls(active);
              if (error != nullptr) {
                NoteStatus(active, error);
                active->draft_started = false;
              } else if (value != nullptr &&
                         fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
                const int64_t seconds = fl_value_get_int(value) / 1000;
                g_autofree char* label = g_strdup_printf(
                    "Attach audio time %lld:%02lld",
                    static_cast<long long>(seconds / 60),
                    static_cast<long long>(seconds % 60));
                gtk_button_set_label(GTK_BUTTON(active->anchor), label);
                gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(active->anchor),
                                             TRUE);
                gtk_widget_show(active->anchor);
              } else {
                NoteStatus(active, "No recording time at first typing");
              }
            });
      }),
      tray);
}

void ApplyCompanionPin(CaptureTray* tray) {
  if (tray->overlay == nullptr || tray->pin_button == nullptr) return;
  gtk_window_set_keep_above(tray->overlay, tray->companion_pinned);
  gtk_button_set_label(GTK_BUTTON(tray->pin_button),
                       tray->companion_pinned ? "Pinned" : "Pin");
  const char* action = tray->companion_pinned
                           ? "Unpin companion window"
                           : "Keep companion window on top";
  gtk_widget_set_tooltip_text(tray->pin_button, action);
  atk_object_set_name(gtk_widget_get_accessible(tray->pin_button), action);
  auto* style = gtk_widget_get_style_context(tray->pin_button);
  if (tray->companion_pinned) {
    gtk_style_context_add_class(style, "is-active");
  } else {
    gtk_style_context_remove_class(style, "is-active");
  }
}

void MakeOverlay(CaptureTray* tray) {
  tray->overlay = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  gtk_window_set_title(tray->overlay, "AGP Meeting capture");
  gtk_window_set_icon_name(tray->overlay, kIdleIcon);
  gtk_window_set_decorated(tray->overlay, FALSE);
  gtk_window_set_type_hint(tray->overlay, GDK_WINDOW_TYPE_HINT_UTILITY);
  gtk_window_set_skip_taskbar_hint(tray->overlay, TRUE);
  gtk_window_set_focus_on_map(tray->overlay, FALSE);
  gtk_window_set_resizable(tray->overlay, FALSE);
  gtk_widget_add_events(GTK_WIDGET(tray->overlay), GDK_BUTTON_PRESS_MASK);

  // Scope the CSS to this utility window so tray menus, dialogs, and native
  // file pickers keep their system styling.
  auto* window_style = gtk_widget_get_style_context(GTK_WIDGET(tray->overlay));
  gtk_style_context_add_class(window_style, "agp-capture");

  GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(tray->overlay));
  GdkVisual* rgba_visual =
      screen != nullptr ? gdk_screen_get_rgba_visual(screen) : nullptr;
  const bool composited =
      rgba_visual != nullptr && gdk_screen_is_composited(screen);
  if (composited) {
    gtk_widget_set_visual(GTK_WIDGET(tray->overlay), rgba_visual);
    gtk_widget_set_app_paintable(GTK_WIDGET(tray->overlay), TRUE);
    gtk_style_context_add_class(window_style, "agp-composited");
    g_signal_connect(
        tray->overlay, "draw",
        G_CALLBACK(+[](GtkWidget*, cairo_t* cr, gpointer) -> gboolean {
          cairo_save(cr);
          cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
          cairo_set_source_rgba(cr, 0.0, 0.0, 0.0, 0.0);
          cairo_paint(cr);
          cairo_restore(cr);
          return FALSE;
        }),
        nullptr);
  }

  ApplyThemeCss(tray);

  GtkWidget* card = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
  gtk_style_context_add_class(gtk_widget_get_style_context(card),
                              "capture-card");
  gtk_widget_set_size_request(card, 352, -1);
  gtk_container_add(GTK_CONTAINER(tray->overlay), card);

  // Header row: [● Heading] ... [00:00] [Pin] [×]
  GtkWidget* header = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  gtk_box_pack_start(GTK_BOX(card), header, FALSE, FALSE, 0);

  tray->recording_mark = gtk_label_new("●");
  gtk_style_context_add_class(
      gtk_widget_get_style_context(tray->recording_mark), "capture-mark");
  atk_object_set_role(gtk_widget_get_accessible(tray->recording_mark),
                      ATK_ROLE_REDUNDANT_OBJECT);
  gtk_widget_set_no_show_all(tray->recording_mark, TRUE);

  tray->heading = gtk_label_new(nullptr);
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->heading),
                              "capture-heading");
  gtk_label_set_xalign(GTK_LABEL(tray->heading), 0.0);
  gtk_label_set_ellipsize(GTK_LABEL(tray->heading), PANGO_ELLIPSIZE_END);
  gtk_label_set_max_width_chars(GTK_LABEL(tray->heading), 28);

  tray->elapsed_label = gtk_label_new("00:00");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->elapsed_label),
                              "capture-timer");
  PangoAttrList* timer_attrs = pango_attr_list_new();
  pango_attr_list_insert(timer_attrs, pango_attr_font_features_new("tnum=1"));
  gtk_label_set_attributes(GTK_LABEL(tray->elapsed_label), timer_attrs);
  pango_attr_list_unref(timer_attrs);
  gtk_widget_set_no_show_all(tray->elapsed_label, TRUE);

  tray->pin_button = gtk_button_new();
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->pin_button),
                              "capture-btn-secondary");
  ApplyCompanionPin(tray);

  tray->close_button = gtk_button_new_with_label("×");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->close_button),
                              "capture-close");
  gtk_widget_set_tooltip_text(tray->close_button, "Hide companion window");
  atk_object_set_name(gtk_widget_get_accessible(tray->close_button),
                      "Hide companion window");

  // Duo, drawn in the theme's companion colour: listening while recording.
  tray->duo = gtk_drawing_area_new();
  gtk_widget_set_size_request(tray->duo, 30, 30);
  gtk_widget_set_valign(tray->duo, GTK_ALIGN_CENTER);
  atk_object_set_role(gtk_widget_get_accessible(tray->duo),
                      ATK_ROLE_REDUNDANT_OBJECT);
  g_signal_connect(
      tray->duo, "draw",
      G_CALLBACK(+[](GtkWidget* widget, cairo_t* cr, gpointer data) -> gboolean {
        auto* self = static_cast<CaptureTray*>(data);
        const double size =
            std::min(gtk_widget_get_allocated_width(widget),
                     gtk_widget_get_allocated_height(widget));
        PaintDuo(cr, size, self->palette,
                 self->state == "recording");
        return FALSE;
      }),
      tray);
  gtk_box_pack_start(GTK_BOX(header), tray->duo, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(header), tray->recording_mark, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(header), tray->heading, TRUE, TRUE, 0);
  gtk_box_pack_end(GTK_BOX(header), tray->close_button, FALSE, FALSE, 0);
  gtk_box_pack_end(GTK_BOX(header), tray->pin_button, FALSE, FALSE, 0);
  gtk_box_pack_end(GTK_BOX(header), tray->elapsed_label, FALSE, FALSE, 0);

  // Detail / subtitle line.
  tray->detail = gtk_label_new(nullptr);
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->detail),
                              "capture-detail");
  gtk_label_set_xalign(GTK_LABEL(tray->detail), 0.0);
  gtk_label_set_line_wrap(GTK_LABEL(tray->detail), TRUE);
  gtk_label_set_max_width_chars(GTK_LABEL(tray->detail), 40);
  gtk_label_set_lines(GTK_LABEL(tray->detail), 3);
  gtk_label_set_ellipsize(GTK_LABEL(tray->detail), PANGO_ELLIPSIZE_END);
  gtk_box_pack_start(GTK_BOX(card), tray->detail, FALSE, FALSE, 0);

  // Follow-ups pill (shown dynamically when heads-up items exist).
  tray->heads_up = gtk_button_new_with_label("Review follow-ups");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->heads_up),
                              "capture-follow-ups");
  gtk_widget_set_halign(tray->heads_up, GTK_ALIGN_START);
  gtk_box_pack_start(GTK_BOX(card), tray->heads_up, FALSE, FALSE, 0);

  // The latest Heads Up item, shown for a few seconds when it arrives.
  tray->heads_up_note = gtk_label_new(nullptr);
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->heads_up_note),
                              "capture-heads-up");
  gtk_label_set_xalign(GTK_LABEL(tray->heads_up_note), 0.0);
  gtk_label_set_ellipsize(GTK_LABEL(tray->heads_up_note), PANGO_ELLIPSIZE_END);
  gtk_label_set_max_width_chars(GTK_LABEL(tray->heads_up_note), 40);
  gtk_widget_set_no_show_all(tray->heads_up_note, TRUE);
  gtk_box_pack_start(GTK_BOX(card), tray->heads_up_note, FALSE, FALSE, 0);

  g_signal_connect_swapped(
      tray->heads_up, "clicked", G_CALLBACK(+[](CaptureTray* self) {
        if (self->capture_id.empty()) return;
        g_autoptr(FlValue) meeting =
            fl_value_new_string(self->capture_id.c_str());
        self->companion_requested = false;
        gtk_widget_hide(GTK_WIDGET(self->overlay));
        self->ShowNotebook();
        self->Send("headsUpReview", meeting);
      }),
      tray);

  GtkWidget* divider = gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
  gtk_style_context_add_class(gtk_widget_get_style_context(divider),
                              "capture-divider");
  gtk_box_pack_start(GTK_BOX(card), divider, FALSE, FALSE, 0);

  // Action pill row.
  GtkWidget* actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  gtk_box_pack_start(GTK_BOX(card), actions, FALSE, FALSE, 0);

  tray->notes_toggle = gtk_button_new_with_label("Notes");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->notes_toggle),
                              "capture-btn-secondary");
  tray->pause = gtk_button_new_with_label("Pause");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->pause),
                              "capture-btn-secondary");
  gtk_box_pack_start(GTK_BOX(actions), tray->notes_toggle, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(actions), tray->pause, FALSE, FALSE, 0);

  tray->dismiss = gtk_button_new_with_label("Dismiss");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->dismiss),
                              "capture-btn-ghost");
  tray->primary = gtk_button_new_with_label("Start capture");
  gtk_box_pack_end(GTK_BOX(actions), tray->primary, FALSE, FALSE, 0);
  gtk_box_pack_end(GTK_BOX(actions), tray->dismiss, FALSE, FALSE, 0);

  MakeNotes(tray, card);
  gtk_widget_show_all(card);
  for (GtkWidget* widget :
       {tray->notes_toggle, tray->pause, tray->notes_panel, tray->anchor,
        tray->heads_up, tray->notes_status}) {
    gtk_widget_set_no_show_all(widget, TRUE);
    gtk_widget_hide(widget);
  }
  gtk_widget_set_no_show_all(tray->dismiss, TRUE);
  gtk_widget_set_no_show_all(tray->detail, TRUE);
  gtk_widget_hide(tray->dismiss);
  gtk_widget_hide(tray->detail);
  UpdateNoteControls(tray);

  // Allow dragging the frameless companion card from non-interactive surfaces.
  g_signal_connect(
      tray->overlay, "button-press-event",
      G_CALLBACK(+[](GtkWidget*, GdkEventButton* event,
                     CaptureTray* self) -> gboolean {
        if (event != nullptr && event->type == GDK_BUTTON_PRESS &&
            event->button == 1) {
          gtk_window_begin_move_drag(self->overlay, event->button,
                                     static_cast<gint>(event->x_root),
                                     static_cast<gint>(event->y_root),
                                     event->time);
          return TRUE;
        }
        return FALSE;
      }),
      tray);

  g_signal_connect_swapped(
      tray->close_button, "clicked",
      G_CALLBACK(+[](CaptureTray* self) { CloseOverlay(self); }), tray);

  g_signal_connect_swapped(
      tray->pin_button, "clicked", G_CALLBACK(+[](CaptureTray* self) {
        g_autoptr(FlValue) pinned = fl_value_new_bool(!self->companion_pinned);
        self->Send("setCompanionPinned", pinned);
      }),
      tray);

  g_signal_connect_swapped(
      tray->pause, "clicked", G_CALLBACK(+[](CaptureTray* self) {
        self->Send(self->state == "paused" ? "resume" : "pause");
      }),
      tray);

  g_signal_connect_swapped(
      tray->notes_toggle, "clicked", G_CALLBACK(+[](CaptureTray* self) {
        if (self->capture_id.empty() || self->note_busy) return;
        if (gtk_widget_get_visible(self->notes_panel) &&
            self->notes_meeting == self->capture_id) {
          gtk_widget_hide(self->notes_panel);
          SyncNotesToggleStyle(self);
          return;
        }
        if (self->notes_meeting != self->capture_id) {
          if (self->draft_dirty) {
            NoteStatus(self,
                       "Save or clear the previous recording’s draft first.");
            gtk_widget_show(self->notes_panel);
            SyncNotesToggleStyle(self);
            return;
          }
          ResetDraft(self);
          self->notes_meeting = self->capture_id;
          NoteStatus(self, "");
          gtk_expander_set_expanded(GTK_EXPANDER(self->prior), FALSE);
        }
        gtk_widget_show(self->notes_panel);
        SyncNotesToggleStyle(self);
        gtk_window_present(self->overlay);
        gtk_widget_grab_focus(self->editor);
        LoadPrior(self);
      }),
      tray);

  g_signal_connect(
      tray->overlay, "delete-event",
      G_CALLBACK(+[](GtkWidget*, GdkEvent*, CaptureTray* self) -> gboolean {
        CloseOverlay(self);
        return TRUE;
      }),
      tray);
  g_signal_connect_swapped(
      tray->dismiss, "clicked",
      G_CALLBACK(+[](CaptureTray* self) {
        self->companion_requested = false;
        self->SendOfferAction("dismissOffer");
      }),
      tray);
  g_signal_connect_swapped(
      tray->primary, "clicked", G_CALLBACK(+[](CaptureTray* self) {
        if (!self->offer_id.empty() && self->can_start) {
          self->SendOfferAction("acceptOffer");
        } else if (self->state == "recording" || self->state == "paused") {
          self->Send("stop");
        } else if (self->state == "idle" && self->can_start) {
          self->Send("startManual");
        } else {
          self->companion_requested = false;
          self->ShowNotebook();
          gtk_widget_hide(GTK_WIDGET(self->overlay));
        }
      }),
      tray);
}

void WatcherReady(GObject*, GAsyncResult* result, gpointer data) {
  g_autoptr(GError) error = nullptr;
  GDBusProxy* watcher = g_dbus_proxy_new_for_bus_finish(result, &error);
  g_autoptr(FlMethodChannel) channel = FL_METHOD_CHANNEL(data);
  auto* tray = static_cast<CaptureTray*>(
      g_object_get_data(G_OBJECT(channel), "capture-tray"));
  if (watcher == nullptr) return;
  if (tray == nullptr) {
    g_object_unref(watcher);
    return;
  }
  tray->watcher = watcher;
  g_signal_connect(
      watcher, "g-properties-changed",
      G_CALLBACK(+[](GDBusProxy*, GVariant*, const gchar* const*,
                     CaptureTray* self) { self->RestoreIfTrayLost(); }),
      tray);
  g_signal_connect(
      watcher, "notify::g-name-owner",
      G_CALLBACK(+[](GObject*, GParamSpec*, CaptureTray* self) {
        self->RestoreIfTrayLost();
      }),
      tray);
}

void MakeIndicator(CaptureTray* tray) {
  // Ayatana is optional at runtime so the Linux app can still ship with GTK
  // alone. Keep the module resident once it registers its GObject type.
  GModule* module =
      g_module_open("libayatana-appindicator3.so.1", G_MODULE_BIND_LAZY);
  if (module == nullptr) return;
  GObject* (*make)(const char*, const char*, int) = nullptr;
  void (*set_menu)(GObject*, GtkMenu*) = nullptr;
  void (*set_title)(GObject*, const char*) = nullptr;
  if (!g_module_symbol(module, "app_indicator_new",
                       reinterpret_cast<gpointer*>(&make)) ||
      !g_module_symbol(module, "app_indicator_set_menu",
                       reinterpret_cast<gpointer*>(&set_menu)) ||
      !g_module_symbol(module, "app_indicator_set_status",
                       reinterpret_cast<gpointer*>(&tray->set_status)) ||
      !g_module_symbol(module, "app_indicator_set_icon",
                       reinterpret_cast<gpointer*>(&tray->set_icon)) ||
      !g_module_symbol(module, "app_indicator_set_title",
                       reinterpret_cast<gpointer*>(&set_title))) {
    g_module_close(module);
    return;
  }
  g_module_make_resident(module);
  g_module_close(module);

  tray->menu = gtk_menu_new();
  g_object_ref_sink(tray->menu);
  auto append = [tray](const char* label) {
    GtkWidget* item = gtk_menu_item_new_with_label(label);
    gtk_menu_shell_append(GTK_MENU_SHELL(tray->menu), item);
    return item;
  };
  tray->tray_status = append("Meeting capture idle");
  gtk_widget_set_sensitive(tray->tray_status, FALSE);
  GtkWidget* open = append("Open notebook");
  tray->manual = append("Start meeting");
  tray->tray_stop = append("Stop capture");
  GtkWidget* quit = append("Quit AGP");
  g_signal_connect_swapped(
      open, "activate",
      G_CALLBACK(+[](CaptureTray* self) { self->ShowNotebook(); }), tray);
  g_signal_connect_swapped(
      tray->manual, "activate",
      G_CALLBACK(+[](CaptureTray* self) { self->Send("startManual"); }), tray);
  g_signal_connect_swapped(
      tray->tray_stop, "activate",
      G_CALLBACK(+[](CaptureTray* self) { self->Send("stop"); }), tray);
  g_signal_connect_swapped(quit, "activate",
                           G_CALLBACK(+[](CaptureTray* self) { self->Quit(); }),
                           tray);
  gtk_widget_show_all(tray->menu);

  constexpr int kApplicationStatus = 0;
  constexpr int kActive = 1;
  tray->indicator = make("agp-notebook", kIdleIcon, kApplicationStatus);
  set_title(tray->indicator, kTitle);
  set_menu(tray->indicator, GTK_MENU(tray->menu));
  g_signal_connect(
      tray->indicator, "connection-changed",
      G_CALLBACK(+[](GObject*, gboolean connected, CaptureTray* self) {
        self->indicator_connected = connected;
        self->RestoreIfTrayLost();
      }),
      tray);
  tray->set_status(tray->indicator, kActive);
  g_dbus_proxy_new_for_bus(G_BUS_TYPE_SESSION,
                           G_DBUS_PROXY_FLAGS_DO_NOT_AUTO_START, nullptr,
                           kWatcher, kWatcherPath, kWatcher, tray->cancellable,
                           WatcherReady, g_object_ref(tray->channel));
}

const char* StatusLabel(const CaptureTray* tray) {
  const bool has_offer = !tray->offer_id.empty();
  const bool recording = tray->state == "recording";
  const bool paused = tray->state == "paused";
  const bool pausing = tray->state == "pausing";
  const bool starting = tray->state == "starting" || tray->state == "resuming";
  const bool stopping = tray->state == "stopping";
  const bool keep_draft = tray->draft_dirty || tray->note_busy;
  if (recording) return "Recording meeting";
  if (paused) return "Recording paused";
  if (pausing) return "Pausing capture…";
  if (keep_draft && tray->capture_id.empty() && !stopping) {
    return "Save meeting note";
  }
  if (starting) return "Starting capture…";
  if (stopping) return "Stopping capture…";
  if (has_offer) return "Capture this meeting?";
  if (!tray->error_message.empty()) return "Meeting capture needs attention";
  return "Meeting capture idle";
}

void RefreshOverlayUi(CaptureTray* tray) {
  if (tray->overlay == nullptr) return;
  const bool has_offer = !tray->offer_id.empty();
  const bool recording = tray->state == "recording";
  const bool paused = tray->state == "paused";
  const bool pausing = tray->state == "pausing";
  const bool starting = tray->state == "starting" || tray->state == "resuming";
  const bool stopping = tray->state == "stopping";
  const bool keep_draft = tray->draft_dirty || tray->note_busy;
  const bool show_timer = HasActiveCaptureSession(tray);

  std::string detail = tray->error_message;
  const bool showing_error = !has_offer && !tray->error_message.empty();
  if (has_offer) {
    if (!tray->offer_application.empty()) {
      detail = tray->offer_verified_joined
                   ? std::string("Meeting joined in ") +
                         tray->offer_application + "."
                   : tray->offer_application + " may be in a meeting.";
    }
    if (!tray->can_start) {
      if (!detail.empty()) detail += " ";
      detail += "Choose audio routes in the notebook.";
    }
  } else if (tray->state == "idle" && detail.empty() && !keep_draft) {
    detail = tray->can_start
                 ? "Ready to capture your next meeting."
                 : "Choose audio routes in the notebook to start recording.";
  }

  gtk_label_set_text(GTK_LABEL(tray->heading), StatusLabel(tray));

  // Recording dot styling & visibility.
  gtk_widget_set_visible(tray->recording_mark, recording || paused);
  auto* mark_ctx = gtk_widget_get_style_context(tray->recording_mark);
  if (paused) {
    gtk_style_context_add_class(mark_ctx, "is-paused");
    gtk_style_context_remove_class(mark_ctx, "is-dim");
  } else {
    gtk_style_context_remove_class(mark_ctx, "is-paused");
  }

  // Elapsed timer pill styling & visibility.
  UpdateElapsedDisplay(tray);
  gtk_widget_set_visible(tray->elapsed_label, show_timer);
  auto* timer_ctx = gtk_widget_get_style_context(tray->elapsed_label);
  if (recording) {
    gtk_style_context_add_class(timer_ctx, "is-live");
  } else {
    gtk_style_context_remove_class(timer_ctx, "is-live");
  }

  // Detail line.
  gtk_label_set_text(GTK_LABEL(tray->detail), detail.c_str());
  gtk_widget_set_visible(tray->detail, !detail.empty());
  auto* detail_ctx = gtk_widget_get_style_context(tray->detail);
  if (showing_error) {
    gtk_style_context_add_class(detail_ctx, "is-error");
  } else {
    gtk_style_context_remove_class(detail_ctx, "is-error");
  }

  // Action buttons.
  gtk_widget_set_visible(tray->dismiss, has_offer);
  gtk_widget_set_visible(tray->notes_toggle, !tray->capture_id.empty());
  gtk_widget_set_visible(tray->pause, tray->can_pause || tray->can_resume);
  gtk_button_set_label(GTK_BUTTON(tray->pause), paused ? "Resume" : "Pause");
  if (keep_draft && tray->capture_id.empty()) {
    gtk_widget_show(tray->notes_panel);
  }
  SyncNotesToggleStyle(tray);

  const bool primary_start =
      (has_offer && tray->can_start) ||
      (tray->state == "idle" && tray->can_start && !keep_draft);
  const bool primary_stop = recording || paused;
  gtk_button_set_label(GTK_BUTTON(tray->primary),
                       primary_start ? "Start capture"
                       : primary_stop ? "Stop capture"
                                      : "Open notebook");
  auto* primary_ctx = gtk_widget_get_style_context(tray->primary);
  gtk_style_context_remove_class(primary_ctx, "capture-btn-primary");
  gtk_style_context_remove_class(primary_ctx, "capture-btn-danger");
  gtk_style_context_remove_class(primary_ctx, "capture-btn-secondary");
  if (primary_start) {
    gtk_style_context_add_class(primary_ctx, "capture-btn-primary");
  } else if (recording) {
    gtk_style_context_add_class(primary_ctx, "capture-btn-danger");
  } else if (paused) {
    gtk_style_context_add_class(primary_ctx, "capture-btn-danger");
  } else {
    gtk_style_context_add_class(primary_ctx, "capture-btn-secondary");
  }
  gtk_widget_set_visible(tray->primary, !starting && !stopping && !pausing);
  gtk_widget_set_sensitive(tray->primary,
                           !(recording || paused) || tray->can_stop);
}

void Update(CaptureTray* tray, FlValue* args) {
  if (!tray->ready) {
    tray->ready = true;
    MakeIndicator(tray);
  }
  const bool was_active = tray->state != "idle" || !tray->offer_id.empty();
  tray->state = ReadString(args, "state");
  tray->offer_id = ReadString(args, "offerId");
  tray->offer_application = ReadString(args, "application");
  tray->offer_verified_joined = ReadBool(args, "verifiedJoined");
  tray->error_message = ReadString(args, "error");
  tray->can_start = ReadBool(args, "canStart");
  tray->can_stop = ReadBool(args, "canStop");
  tray->can_pause = ReadBool(args, "canPause");
  tray->can_resume = ReadBool(args, "canResume");
  FlValue* pin = fl_value_lookup_string(args, "companionPinned");
  if (pin != nullptr && fl_value_get_type(pin) == FL_VALUE_TYPE_BOOL &&
      tray->companion_pinned != fl_value_get_bool(pin)) {
    tray->companion_pinned = fl_value_get_bool(pin);
    ApplyCompanionPin(tray);
  }

  const bool has_offer = !tray->offer_id.empty();
  const bool recording = tray->state == "recording";
  const bool paused = tray->state == "paused";
  const bool pausing = tray->state == "pausing";
  const bool starting = tray->state == "starting" || tray->state == "resuming";
  const bool stopping = tray->state == "stopping";
  const std::string meeting = ReadString(args, "notesCapture");
  if (tray->heads_up != nullptr && tray->capture_id != meeting) {
    gtk_widget_hide(tray->heads_up);
    if (tray->heads_up_note != nullptr) gtk_widget_hide(tray->heads_up_note);
  }
  if (tray->duo != nullptr) gtk_widget_queue_draw(tray->duo);
  tray->capture_id = meeting;
  const bool keep_draft = tray->draft_dirty || tray->note_busy;
  const bool is_idle_now = !has_offer && !recording && !paused && !pausing &&
                           !starting && !stopping &&
                           tray->error_message.empty();
  if (was_active && is_idle_now) {
    tray->companion_requested = false;
  }

  FlValue* elapsed = fl_value_lookup_string(args, "elapsedMs");
  const gint64 elapsed_ms =
      elapsed != nullptr && fl_value_get_type(elapsed) == FL_VALUE_TYPE_INT
          ? fl_value_get_int(elapsed)
          : -1;
  SyncElapsedTimer(tray, elapsed_ms);

  const char* status = StatusLabel(tray);
  if (tray->indicator != nullptr) {
    tray->set_icon(tray->indicator,
                   recording || stopping ? kRecordingIcon : kIdleIcon);
    gtk_menu_item_set_label(GTK_MENU_ITEM(tray->tray_status), status);
    gtk_widget_set_sensitive(tray->manual, tray->can_start);
    gtk_widget_set_sensitive(tray->tray_stop, tray->can_stop);
  }
  if (is_idle_now && !keep_draft && !tray->companion_requested) {
    if (tray->overlay != nullptr) {
      ResetDraft(tray);
      gtk_widget_hide(tray->notes_panel);
      SyncNotesToggleStyle(tray);
      gtk_widget_hide(GTK_WIDGET(tray->overlay));
    }
    return;
  }
  if (tray->overlay == nullptr) MakeOverlay(tray);
  RefreshOverlayUi(tray);
  ShowOverlay(tray->overlay, /*present=*/false);
}

}  // namespace

CaptureTray* capture_tray_new(GtkWindow* notebook,
                              FlBinaryMessenger* messenger) {
  auto* tray = new CaptureTray{};
  tray->notebook = notebook;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  tray->channel =
      fl_method_channel_new(messenger, kChannel, FL_METHOD_CODEC(codec));
  g_object_set_data(G_OBJECT(tray->channel), "capture-tray", tray);
  fl_method_channel_set_method_call_handler(
      tray->channel,
      +[](FlMethodChannel*, FlMethodCall* call, gpointer data) {
        auto* self = static_cast<CaptureTray*>(data);
        const char* method = fl_method_call_get_name(call);
        FlValue* args = fl_method_call_get_args(call);
        if (g_strcmp0(method, "refreshNotes") == 0) {
          if (!self->draft_dirty && !self->note_busy &&
              self->notes_panel != nullptr &&
              gtk_widget_get_visible(self->notes_panel)) {
            LoadPrior(self);
          }
          fl_method_call_respond_success(call, nullptr, nullptr);
        } else if (g_strcmp0(method, "refreshHeadsUp") == 0) {
          if (self->heads_up != nullptr && args != nullptr &&
              fl_value_get_type(args) == FL_VALUE_TYPE_MAP &&
              !self->capture_id.empty() &&
              self->capture_id == ReadString(args, "meeting")) {
            FlValue* value = fl_value_lookup_string(args, "count");
            if (value != nullptr &&
                fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
              const auto count = fl_value_get_int(value);
              const auto label = std::to_string(count) +
                                 (count == 1 ? " follow-up" : " follow-ups");
              gtk_button_set_label(GTK_BUTTON(self->heads_up), label.c_str());
              // Update an existing overlay quietly. Never show or present it.
              gtk_widget_set_visible(self->heads_up, count > 0);
            }
            const std::string kind = ReadString(args, "latestKind");
            const std::string title = ReadString(args, "latestTitle");
            // ReadString returns "" for a missing key.
            if (self->heads_up_note != nullptr && !kind.empty() &&
                !title.empty()) {
              FlValue* updated = fl_value_lookup_string(args, "latestUpdated");
              const bool is_update =
                  updated != nullptr &&
                  fl_value_get_type(updated) == FL_VALUE_TYPE_BOOL &&
                  fl_value_get_bool(updated);
              g_autofree gchar* markup = g_markup_printf_escaped(
                  "⚑ <b>Heads up%s · %s</b>  %s", is_update ? " (updated)" : "",
                  kind.c_str(), title.c_str());
              gtk_label_set_markup(GTK_LABEL(self->heads_up_note), markup);
              gtk_widget_set_tooltip_text(self->heads_up_note, title.c_str());
              gtk_widget_show(self->heads_up_note);
              if (self->heads_up_note_source != 0) {
                g_source_remove(self->heads_up_note_source);
              }
              self->heads_up_note_source = g_timeout_add_seconds(
                  kHeadsUpNoteSeconds,
                  +[](gpointer data) -> gboolean {
                    auto* tray = static_cast<CaptureTray*>(data);
                    tray->heads_up_note_source = 0;
                    if (tray->heads_up_note != nullptr) {
                      gtk_widget_hide(tray->heads_up_note);
                    }
                    return G_SOURCE_REMOVE;
                  },
                  self);
            }
          }
          fl_method_call_respond_success(call, nullptr, nullptr);
        } else if (g_strcmp0(method, "syncThemePalette") == 0) {
          if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
            fl_method_call_respond_error(call, "invalid-theme-palette",
                                         "Expected a map", nullptr, nullptr);
          } else {
            UpdatePaletteFromArgs(self, args);
            fl_method_call_respond_success(call, nullptr, nullptr);
          }
        } else if (g_strcmp0(method, "showCompanionWindow") == 0) {
          self->companion_requested = true;
          if (self->overlay == nullptr) MakeOverlay(self);
          RefreshOverlayUi(self);
          ShowOverlay(self->overlay, /*present=*/true);
          fl_method_call_respond_success(call, nullptr, nullptr);
        } else if (g_strcmp0(method, "hideCompanionWindow") == 0) {
          self->companion_requested = false;
          if (self->overlay != nullptr) {
            gtk_widget_hide(GTK_WIDGET(self->overlay));
          }
          fl_method_call_respond_success(call, nullptr, nullptr);
        } else if (g_strcmp0(method, "update") == 0) {
          if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
            fl_method_call_respond_error(call, "invalid-capture-state",
                                         "Expected a map", nullptr, nullptr);
          } else {
            Update(self, args);
            fl_method_call_respond_success(call, nullptr, nullptr);
          }
        } else {
          fl_method_call_respond_not_implemented(call, nullptr);
        }
      },
      tray, nullptr);
  // Install before FlView is realized, so hide-to-tray can intercept the
  // notebook close before Flutter treats it as an application exit.
  g_signal_connect(
      notebook, "delete-event",
      G_CALLBACK(+[](GtkWidget* window, GdkEvent*, CaptureTray* self) -> gboolean {
        if (self->quitting_from_tray) {
          self->quitting_from_tray = false;
          return FALSE;
        }
        if (!self->TrayAvailable()) return FALSE;
        self->hidden_to_tray = true;
        gtk_widget_hide(window);
        return TRUE;
      }),
      tray);
  return tray;
}

void capture_tray_free(CaptureTray* tray) {
  if (tray == nullptr) return;
  StopElapsedTimer(tray);
  if (tray->heads_up_note_source != 0) {
    g_source_remove(tray->heads_up_note_source);
    tray->heads_up_note_source = 0;
  }
  g_object_set_data(G_OBJECT(tray->channel), "capture-tray", nullptr);
  g_cancellable_cancel(tray->cancellable);
  fl_method_channel_set_method_call_handler(tray->channel, nullptr, nullptr,
                                            nullptr);
  g_signal_handlers_disconnect_by_data(tray->notebook, tray);
  if (tray->watcher != nullptr) {
    g_signal_handlers_disconnect_by_data(tray->watcher, tray);
    g_object_unref(tray->watcher);
  }
  if (tray->indicator != nullptr) {
    g_signal_handlers_disconnect_by_data(tray->indicator, tray);
    tray->set_status(tray->indicator, 0);
    g_object_unref(tray->indicator);
    gtk_widget_destroy(tray->menu);
    g_object_unref(tray->menu);
  }
  if (tray->css_provider != nullptr) {
    if (tray->css_screen != nullptr) {
      gtk_style_context_remove_provider_for_screen(
          tray->css_screen, GTK_STYLE_PROVIDER(tray->css_provider));
    }
    g_object_unref(tray->css_provider);
    tray->css_provider = nullptr;
    tray->css_screen = nullptr;
  }
  if (tray->overlay != nullptr) gtk_widget_destroy(GTK_WIDGET(tray->overlay));
  g_object_unref(tray->channel);
  g_object_unref(tray->cancellable);
  delete tray;
}

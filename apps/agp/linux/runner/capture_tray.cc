#include "capture_tray.h"

#include <gmodule.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <string>

namespace {
constexpr char kChannel[] = "org.agp.notebook/desktop_capture";
constexpr char kWatcher[] = "org.kde.StatusNotifierWatcher";
constexpr char kWatcherPath[] = "/StatusNotifierWatcher";
constexpr char kIdleIcon[] = "audio-input-microphone";
constexpr char kRecordingIcon[] = "media-record";
constexpr char kTitle[] = "AGP Meeting notebook";
}  // namespace

struct CaptureTray {
  GtkWindow* notebook;
  FlMethodChannel* channel = nullptr;
  GCancellable* cancellable = g_cancellable_new();
  GtkWidget* menu = nullptr;
  GtkWidget* tray_status = nullptr;
  GtkWidget* manual = nullptr;
  GtkWidget* tray_stop = nullptr;
  GtkWindow* overlay = nullptr;
  GtkWidget* heading = nullptr;
  GtkWidget* detail = nullptr;
  GtkWidget* primary = nullptr;
  GtkWidget* dismiss = nullptr;
  GObject* indicator = nullptr;
  GDBusProxy* watcher = nullptr;
  bool indicator_connected = false;
  bool ready = false;
  bool can_start = false;
  bool hidden_to_tray = false;
  bool quitting_from_tray = false;
  std::string state = "idle";
  std::string offer_id;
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

void ShowOverlay(GtkWindow* window) {
  if (gtk_widget_get_visible(GTK_WIDGET(window))) return;
  gtk_widget_show(GTK_WIDGET(window));
#ifdef GDK_WINDOWING_X11
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  if (GDK_IS_X11_DISPLAY(display)) {
    GdkSeat* seat = gdk_display_get_default_seat(display);
    GdkDevice* pointer = seat != nullptr ? gdk_seat_get_pointer(seat) : nullptr;
    gint x = 0;
    gint y = 0;
    if (pointer != nullptr) gdk_device_get_position(pointer, nullptr, &x, &y);
    GdkMonitor* monitor = gdk_display_get_monitor_at_point(display, x, y);
    if (monitor != nullptr) {
      GdkRectangle area;
      gdk_monitor_get_workarea(monitor, &area);
      gint width, height;
      gtk_window_get_size(window, &width, &height);
      gtk_window_move(window, area.x + area.width - width - 24,
                      area.y + area.height - height - 48);
    }
  }
#endif
}

void MakeOverlay(CaptureTray* tray) {
  tray->overlay = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  gtk_window_set_title(tray->overlay, "AGP Meeting capture");
  gtk_window_set_icon_name(tray->overlay, kIdleIcon);
  gtk_window_set_keep_above(tray->overlay, TRUE);
  gtk_window_set_type_hint(tray->overlay, GDK_WINDOW_TYPE_HINT_UTILITY);
  gtk_window_set_skip_taskbar_hint(tray->overlay, TRUE);
  gtk_window_set_focus_on_map(tray->overlay, FALSE);
  gtk_window_set_resizable(tray->overlay, FALSE);
  gtk_window_set_default_size(tray->overlay, 344, -1);

  GtkWidget* content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
  gtk_container_set_border_width(GTK_CONTAINER(content), 16);
  gtk_container_add(GTK_CONTAINER(tray->overlay), content);
  tray->heading = gtk_label_new(nullptr);
  tray->detail = gtk_label_new(nullptr);
  for (GtkWidget* label : {tray->heading, tray->detail}) {
    gtk_label_set_xalign(GTK_LABEL(label), 0.0);
    gtk_label_set_line_wrap(GTK_LABEL(label), TRUE);
    gtk_label_set_max_width_chars(GTK_LABEL(label), 36);
    gtk_label_set_lines(GTK_LABEL(label), 3);
    gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
    gtk_box_pack_start(GTK_BOX(content), label, FALSE, FALSE, 0);
  }

  GtkWidget* actions = gtk_button_box_new(GTK_ORIENTATION_HORIZONTAL);
  gtk_button_box_set_layout(GTK_BUTTON_BOX(actions), GTK_BUTTONBOX_END);
  gtk_box_set_spacing(GTK_BOX(actions), 8);
  gtk_box_pack_start(GTK_BOX(content), actions, FALSE, FALSE, 0);
  tray->dismiss = gtk_button_new_with_label("Dismiss");
  tray->primary = gtk_button_new_with_label("Start capture");
  gtk_container_add(GTK_CONTAINER(actions), tray->dismiss);
  gtk_container_add(GTK_CONTAINER(actions), tray->primary);
  gtk_widget_show_all(content);
  gtk_widget_set_no_show_all(tray->dismiss, TRUE);
  gtk_widget_set_no_show_all(tray->detail, TRUE);

  g_signal_connect(tray->overlay, "delete-event",
                   G_CALLBACK(+[](GtkWidget*, GdkEvent*, CaptureTray* self) -> gboolean {
                     if (!self->offer_id.empty()) {
                       self->SendOfferAction("dismissOffer");
                     } else {
                       self->ShowNotebook();
                     }
                     gtk_widget_hide(GTK_WIDGET(self->overlay));
                     return TRUE;
                   }), tray);
  g_signal_connect_swapped(tray->dismiss, "clicked",
                           G_CALLBACK(+[](CaptureTray* self) {
                             self->SendOfferAction("dismissOffer");
                           }), tray);
  g_signal_connect_swapped(tray->primary, "clicked",
                           G_CALLBACK(+[](CaptureTray* self) {
                             if (!self->offer_id.empty() && self->can_start) {
                               self->SendOfferAction("acceptOffer");
                             } else if (self->state == "recording") {
                               self->Send("stop");
                             } else {
                               self->ShowNotebook();
                               gtk_widget_hide(GTK_WIDGET(self->overlay));
                             }
                           }), tray);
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
  g_signal_connect(watcher, "g-properties-changed",
                   G_CALLBACK(+[](GDBusProxy*, GVariant*, const gchar* const*,
                                   CaptureTray* self) {
                     self->RestoreIfTrayLost();
                   }), tray);
  g_signal_connect(watcher, "notify::g-name-owner",
                   G_CALLBACK(+[](GObject*, GParamSpec*, CaptureTray* self) {
                     self->RestoreIfTrayLost();
                   }), tray);
}

void MakeIndicator(CaptureTray* tray) {
  // Ayatana is optional at runtime so the Linux app can still ship with GTK
  // alone. Keep the module resident once it registers its GObject type.
  GModule* module = g_module_open("libayatana-appindicator3.so.1", G_MODULE_BIND_LAZY);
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
  g_signal_connect_swapped(open, "activate",
                           G_CALLBACK(+[](CaptureTray* self) { self->ShowNotebook(); }), tray);
  g_signal_connect_swapped(tray->manual, "activate",
                           G_CALLBACK(+[](CaptureTray* self) { self->Send("startManual"); }), tray);
  g_signal_connect_swapped(tray->tray_stop, "activate",
                           G_CALLBACK(+[](CaptureTray* self) { self->Send("stop"); }), tray);
  g_signal_connect_swapped(quit, "activate",
                           G_CALLBACK(+[](CaptureTray* self) { self->Quit(); }), tray);
  gtk_widget_show_all(tray->menu);

  constexpr int kApplicationStatus = 0;
  constexpr int kActive = 1;
  tray->indicator = make("agp-notebook", kIdleIcon, kApplicationStatus);
  set_title(tray->indicator, kTitle);
  set_menu(tray->indicator, GTK_MENU(tray->menu));
  g_signal_connect(tray->indicator, "connection-changed",
                   G_CALLBACK(+[](GObject*, gboolean connected, CaptureTray* self) {
                     self->indicator_connected = connected;
                     self->RestoreIfTrayLost();
                   }), tray);
  tray->set_status(tray->indicator, kActive);
  g_dbus_proxy_new_for_bus(G_BUS_TYPE_SESSION,
                          G_DBUS_PROXY_FLAGS_DO_NOT_AUTO_START, nullptr,
                          kWatcher, kWatcherPath, kWatcher, tray->cancellable,
                          WatcherReady, g_object_ref(tray->channel));
}

void Update(CaptureTray* tray, FlValue* args) {
  if (!tray->ready) {
    tray->ready = true;
    MakeIndicator(tray);
  }
  tray->state = ReadString(args, "state");
  tray->offer_id = ReadString(args, "offerId");
  tray->can_start = ReadBool(args, "canStart");
  const bool has_offer = !tray->offer_id.empty();
  const bool recording = tray->state == "recording";
  const bool starting = tray->state == "starting";
  const bool stopping = tray->state == "stopping";
  const char* error = ReadString(args, "error");

  const char* status = recording ? "Recording meeting"
                       : starting ? "Starting capture…"
                       : stopping ? "Stopping capture…"
                       : has_offer ? "Capture this meeting?"
                       : *error ? "Meeting capture needs attention"
                       : "Meeting capture idle";
  if (tray->indicator != nullptr) {
    tray->set_icon(tray->indicator, recording || stopping ? kRecordingIcon : kIdleIcon);
    gtk_menu_item_set_label(GTK_MENU_ITEM(tray->tray_status), status);
    gtk_widget_set_sensitive(tray->manual, ReadBool(args, "canStart"));
    gtk_widget_set_sensitive(tray->tray_stop, ReadBool(args, "canStop"));
  }
  if (!has_offer && !recording && !starting && !stopping && !*error) {
    if (tray->overlay != nullptr) gtk_widget_hide(GTK_WIDGET(tray->overlay));
    return;
  }
  if (tray->overlay == nullptr) MakeOverlay(tray);
  std::string detail = error;
  if (has_offer) {
    const char* application = ReadString(args, "application");
    if (*application) {
      detail = ReadBool(args, "verifiedJoined")
                   ? std::string("Meeting joined in ") + application + "."
                   : std::string(application) + " may be in a meeting.";
    }
    if (!tray->can_start) detail += " Choose audio routes in the notebook.";
  }
  g_autofree char* heading = g_markup_printf_escaped("<b>%s</b>", status);
  gtk_label_set_markup(GTK_LABEL(tray->heading), heading);
  gtk_label_set_text(GTK_LABEL(tray->detail), detail.c_str());
  gtk_widget_set_visible(tray->detail, !detail.empty());
  gtk_widget_set_visible(tray->dismiss, has_offer);
  gtk_button_set_label(GTK_BUTTON(tray->primary),
                       has_offer && tray->can_start ? "Start capture"
                       : recording ? "Stop capture" : "Open notebook");
  auto* style = gtk_widget_get_style_context(tray->primary);
  gtk_style_context_remove_class(style, GTK_STYLE_CLASS_SUGGESTED_ACTION);
  gtk_style_context_remove_class(style, GTK_STYLE_CLASS_DESTRUCTIVE_ACTION);
  if (has_offer && tray->can_start) {
    gtk_style_context_add_class(style, GTK_STYLE_CLASS_SUGGESTED_ACTION);
  }
  if (recording) gtk_style_context_add_class(style, GTK_STYLE_CLASS_DESTRUCTIVE_ACTION);
  gtk_widget_set_visible(tray->primary, !starting && !stopping);
  gtk_widget_set_sensitive(tray->primary,
                           !recording || ReadBool(args, "canStop"));
  ShowOverlay(tray->overlay);
}

}  // namespace

CaptureTray* capture_tray_new(GtkWindow* notebook, FlBinaryMessenger* messenger) {
  auto* tray = new CaptureTray{};
  tray->notebook = notebook;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  tray->channel = fl_method_channel_new(messenger, kChannel, FL_METHOD_CODEC(codec));
  g_object_set_data(G_OBJECT(tray->channel), "capture-tray", tray);
  fl_method_channel_set_method_call_handler(
      tray->channel,
      +[](FlMethodChannel*, FlMethodCall* call, gpointer data) {
        auto* self = static_cast<CaptureTray*>(data);
        FlValue* args = fl_method_call_get_args(call);
        if (g_strcmp0(fl_method_call_get_name(call), "update") != 0) {
          fl_method_call_respond_not_implemented(call, nullptr);
        } else if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
          fl_method_call_respond_error(call, "invalid-capture-state", "Expected a map", nullptr, nullptr);
        } else {
          Update(self, args);
          fl_method_call_respond_success(call, nullptr, nullptr);
        }
      },
      tray, nullptr);
  // Install before FlView is realized, so hide-to-tray can intercept the
  // notebook close before Flutter treats it as an application exit.
  g_signal_connect(notebook, "delete-event",
                   G_CALLBACK(+[](GtkWidget* window, GdkEvent*, CaptureTray* self) -> gboolean {
                     if (self->quitting_from_tray) {
                       self->quitting_from_tray = false;
                       return FALSE;
                     }
                     if (!self->TrayAvailable()) return FALSE;
                     self->hidden_to_tray = true;
                     gtk_widget_hide(window);
                     return TRUE;
                   }), tray);
  return tray;
}

void capture_tray_free(CaptureTray* tray) {
  if (tray == nullptr) return;
  g_object_set_data(G_OBJECT(tray->channel), "capture-tray", nullptr);
  g_cancellable_cancel(tray->cancellable);
  fl_method_channel_set_method_call_handler(tray->channel, nullptr, nullptr, nullptr);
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
  if (tray->overlay != nullptr) gtk_widget_destroy(GTK_WIDGET(tray->overlay));
  g_object_unref(tray->channel);
  g_object_unref(tray->cancellable);
  delete tray;
}

#include "capture_tray.h"

#include <gmodule.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <functional>
#include <memory>
#include <string>

namespace {
constexpr char kChannel[] = "org.agp.notebook/desktop_capture";
constexpr char kWatcher[] = "org.kde.StatusNotifierWatcher";
constexpr char kWatcherPath[] = "/StatusNotifierWatcher";
constexpr char kIdleIcon[] = "audio-input-microphone";
constexpr char kRecordingIcon[] = "media-record";
constexpr char kTitle[] = "Yari";
const char* idle_icon() {
  GtkIconTheme* theme = gtk_icon_theme_get_default();
  return theme != nullptr && gtk_icon_theme_has_icon(theme, "org.agp.notebook")
             ? "org.agp.notebook" : kIdleIcon;
}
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
  GtkWidget* recording_mark = nullptr;
  GtkWidget* detail = nullptr;
  GtkWidget* primary = nullptr;
  GtkWidget* dismiss = nullptr;
  GtkWidget* pause = nullptr;
  GtkWidget* notes_toggle = nullptr;
  GtkWidget* heads_up = nullptr;
  GtkWidget* notes_panel = nullptr;
  GtkWidget* editor = nullptr;
  GtkWidget* anchor = nullptr;
  GtkWidget* notes_status = nullptr;
  GtkWidget* notes_save = nullptr;
  GtkWidget* notes_cancel = nullptr;
  GtkWidget* prior = nullptr;
  GtkWidget* note_rows = nullptr;
  std::string capture_id;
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

void UpdateNoteControls(CaptureTray* tray) {
  gtk_widget_set_sensitive(tray->notes_save, tray->draft_dirty && !tray->note_busy &&
                                           !tray->anchor_pending);
  gtk_widget_set_sensitive(tray->notes_cancel, !tray->note_busy);
  gtk_widget_set_sensitive(tray->editor, !tray->note_busy);
  gtk_widget_set_sensitive(tray->note_rows, !tray->draft_dirty && !tray->note_busy);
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
          (*finish)(self, nullptr, "Could not open or save the note. Try again.");
        } else {
          (*finish)(self, fl_method_success_response_get_result(
                            FL_METHOD_SUCCESS_RESPONSE(response)), nullptr);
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
  gtk_text_buffer_set_text(gtk_text_view_get_buffer(GTK_TEXT_VIEW(tray->editor)),
                           "", -1);
  tray->ignore_editor = false;
  gtk_widget_hide(tray->anchor);
  gtk_button_set_label(GTK_BUTTON(tray->notes_save), "Save note");
  UpdateNoteControls(tray);
}

void LoadPrior(CaptureTray* tray) {
  if (tray->notes_meeting.empty() || !gtk_expander_get_expanded(GTK_EXPANDER(tray->prior))) {
    return;
  }
  g_autoptr(FlValue) args = NoteArguments(tray);
  NoteRequest(tray, "notesList", args,
      [meeting = tray->notes_meeting](CaptureTray* self, FlValue* list, const char* error) {
        if (self->notes_meeting != meeting) return;
        if (error != nullptr) {
          NoteStatus(self, error);
          return;
        }
        gtk_container_foreach(GTK_CONTAINER(self->note_rows),
            +[](GtkWidget* widget, gpointer) { gtk_widget_destroy(widget); }, nullptr);
        if (list == nullptr || fl_value_get_type(list) != FL_VALUE_TYPE_LIST) return;
        if (fl_value_get_length(list) == 0) {
          auto* empty = gtk_label_new("No saved notes yet.");
          gtk_label_set_xalign(GTK_LABEL(empty), 0);
          gtk_container_add(GTK_CONTAINER(self->note_rows), empty);
        }
        for (size_t i = 0; i < fl_value_get_length(list); i++) {
          FlValue* data = fl_value_get_list_value(list, i);
          GtkWidget* row = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
          GtkWidget* label = gtk_label_new(ReadString(data, "label"));
          gtk_label_set_xalign(GTK_LABEL(label), 0);
          gtk_style_context_add_class(gtk_widget_get_style_context(label), "dim-label");
          GtkWidget* text = gtk_label_new(ReadString(data, "text"));
          gtk_label_set_line_wrap(GTK_LABEL(text), TRUE);
          gtk_label_set_line_wrap_mode(GTK_LABEL(text), PANGO_WRAP_WORD_CHAR);
          gtk_label_set_max_width_chars(GTK_LABEL(text), 30);
          gtk_label_set_xalign(GTK_LABEL(text), 0);
          GtkWidget* edit = gtk_button_new_with_label("Edit note");
          gtk_widget_set_halign(edit, GTK_ALIGN_START);
          g_object_set_data_full(G_OBJECT(edit), "note-id",
                                 g_strdup(ReadString(data, "id")), g_free);
          g_object_set_data_full(G_OBJECT(edit), "note-text",
                                 g_strdup(ReadString(data, "text")), g_free);
          g_signal_connect(edit, "clicked", G_CALLBACK(+[](GtkWidget* widget, CaptureTray* active) {
            if (active->draft_dirty || active->note_busy) return;
            active->editing_note =
                static_cast<const char*>(g_object_get_data(G_OBJECT(widget), "note-id"));
            const char* text =
                static_cast<const char*>(g_object_get_data(G_OBJECT(widget), "note-text"));
            active->ignore_editor = true;
            gtk_text_buffer_set_text(
                gtk_text_view_get_buffer(GTK_TEXT_VIEW(active->editor)), text, -1);
            active->ignore_editor = false;
            active->draft_dirty = true;
            gtk_button_set_label(GTK_BUTTON(active->notes_save), "Save edit");
            NoteStatus(active, "Editing saved note");
            gtk_widget_grab_focus(active->editor);
            UpdateNoteControls(active);
          }), self);
          for (GtkWidget* child : {label, text}) {
            gtk_container_add(GTK_CONTAINER(row), child);
          }
          auto* actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
          gtk_box_pack_start(GTK_BOX(actions), edit, FALSE, FALSE, 0);
          if (g_strcmp0(ReadString(data, "author"), "user") == 0) {
            const auto* suggestion = ReadString(data, "suggestion");
            if (*suggestion != '\0') {
              auto* status = gtk_label_new(suggestion);
              gtk_label_set_xalign(GTK_LABEL(status), 0);
              gtk_container_add(GTK_CONTAINER(row), status);
            }
            auto* review = gtk_button_new_with_label(
                g_strcmp0(suggestion, "Suggestion ready") == 0
                    ? "Review suggestion…" : "Review wording…");
            gtk_widget_set_halign(review, GTK_ALIGN_START);
            g_object_set_data_full(G_OBJECT(review), "note-id",
                                   g_strdup(ReadString(data, "id")), g_free);
            g_signal_connect(review, "clicked",
                G_CALLBACK(+[](GtkWidget* widget, CaptureTray* active) {
                  if (active->draft_dirty || active->note_busy) return;
                  g_autoptr(FlValue) args = NoteArguments(active);
                  const auto* id = static_cast<const char*>(
                      g_object_get_data(G_OBJECT(widget), "note-id"));
                  fl_value_set_string_take(args, "id", fl_value_new_string(id));
                  NoteRequest(active, "notesReview", args,
                      [](CaptureTray* self, FlValue*, const char* error) {
                        if (error != nullptr) {
                          NoteStatus(self, error);
                        } else {
                          gtk_widget_hide(self->notes_panel);
                          self->ShowNotebook();
                        }
                      });
                }), self);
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
  gtk_box_pack_start(GTK_BOX(content), tray->notes_panel, FALSE, FALSE, 0);
  GtkWidget* caption = gtk_label_new("Meeting note");
  gtk_label_set_xalign(GTK_LABEL(caption), 0);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), caption);

  auto* editor_scroll = gtk_scrolled_window_new(nullptr, nullptr);
  gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(editor_scroll),
                                 GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
  gtk_scrolled_window_set_shadow_type(GTK_SCROLLED_WINDOW(editor_scroll), GTK_SHADOW_IN);
  gtk_widget_set_size_request(editor_scroll, -1, 78);
  tray->editor = gtk_text_view_new();
  gtk_label_set_mnemonic_widget(GTK_LABEL(caption), tray->editor);
  gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(tray->editor), GTK_WRAP_WORD_CHAR);
  gtk_text_view_set_left_margin(GTK_TEXT_VIEW(tray->editor), 8);
  gtk_text_view_set_right_margin(GTK_TEXT_VIEW(tray->editor), 8);
  gtk_container_add(GTK_CONTAINER(editor_scroll), tray->editor);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), editor_scroll);

  tray->anchor = gtk_check_button_new_with_label("Attach first typing time");
  tray->notes_status = gtk_label_new("");
  gtk_label_set_xalign(GTK_LABEL(tray->notes_status), 0);
  gtk_label_set_line_wrap(GTK_LABEL(tray->notes_status), TRUE);
  gtk_label_set_max_width_chars(GTK_LABEL(tray->notes_status), 38);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), tray->anchor);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), tray->notes_status);

  auto* buttons = gtk_button_box_new(GTK_ORIENTATION_HORIZONTAL);
  gtk_button_box_set_layout(GTK_BUTTON_BOX(buttons), GTK_BUTTONBOX_END);
  gtk_box_set_spacing(GTK_BOX(buttons), 8);
  tray->notes_cancel = gtk_button_new_with_label("Clear editor");
  tray->notes_save = gtk_button_new_with_label("Save note");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->notes_save),
                              GTK_STYLE_CLASS_SUGGESTED_ACTION);
  gtk_container_add(GTK_CONTAINER(buttons), tray->notes_cancel);
  gtk_container_add(GTK_CONTAINER(buttons), tray->notes_save);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), buttons);

  tray->prior = gtk_expander_new("Prior notes");
  auto* scroll = gtk_scrolled_window_new(nullptr, nullptr);
  gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
  gtk_widget_set_size_request(scroll, -1, 126);
  tray->note_rows = gtk_box_new(GTK_ORIENTATION_VERTICAL, 10);
  gtk_container_add(GTK_CONTAINER(scroll), tray->note_rows);
  gtk_container_add(GTK_CONTAINER(tray->prior), scroll);
  gtk_container_add(GTK_CONTAINER(tray->notes_panel), tray->prior);

  g_signal_connect_swapped(tray->prior, "notify::expanded",
      G_CALLBACK(+[](CaptureTray* self) { LoadPrior(self); }), tray);
  g_signal_connect_swapped(tray->notes_cancel, "clicked",
      G_CALLBACK(+[](CaptureTray* self) {
        ResetDraft(self);
        NoteStatus(self, "");
        if (self->capture_id != self->notes_meeting) {
          gtk_widget_hide(self->notes_panel);
          if (self->capture_id.empty() && self->state == "idle") {
            gtk_widget_hide(GTK_WIDGET(self->overlay));
          }
        }
      }), tray);
  g_signal_connect_swapped(tray->notes_save, "clicked",
      G_CALLBACK(+[](CaptureTray* self) {
        if (self->note_busy || !self->draft_dirty) return;
        auto* buffer = gtk_text_view_get_buffer(GTK_TEXT_VIEW(self->editor));
        GtkTextIter start;
        GtkTextIter end;
        gtk_text_buffer_get_bounds(buffer, &start, &end);
        g_autofree char* text = gtk_text_buffer_get_text(buffer, &start, &end, FALSE);
        g_autofree char* checked = g_strdup(text);
        if (*g_strstrip(checked) == '\0' || g_utf8_strlen(text, -1) > 8000) {
          NoteStatus(self, "Enter a note of 1–8,000 characters.");
          return;
        }
        g_autoptr(FlValue) args = NoteArguments(self);
        fl_value_set_string_take(args, "text", fl_value_new_string(text));
        fl_value_set_string_take(args, "anchored", fl_value_new_bool(
            gtk_widget_get_visible(self->anchor) &&
            gtk_toggle_button_get_active(GTK_TOGGLE_BUTTON(self->anchor))));
        if (!self->editing_note.empty()) {
          fl_value_set_string_take(args, "id", fl_value_new_string(self->editing_note.c_str()));
        }
        self->note_busy = true;
        UpdateNoteControls(self);
        NoteRequest(self, "notesSave", args,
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
                if (active->capture_id.empty() && active->state == "idle") {
                  gtk_widget_hide(GTK_WIDGET(active->overlay));
                }
              }
              UpdateNoteControls(active);
            });
      }), tray);
  g_signal_connect(gtk_text_view_get_buffer(GTK_TEXT_VIEW(tray->editor)), "changed",
      G_CALLBACK(+[](GtkTextBuffer* buffer, CaptureTray* self) {
        if (self->ignore_editor || self->note_busy) return;
        self->draft_dirty = gtk_text_buffer_get_char_count(buffer) > 0 || !self->editing_note.empty();
        UpdateNoteControls(self);
        if (!self->draft_dirty || self->draft_started || !self->editing_note.empty()) return;
        self->draft_started = true;
        self->anchor_pending = true;
        const auto generation = ++self->draft_generation;
        UpdateNoteControls(self);
        NoteStatus(self, "");
        g_autoptr(FlValue) args = NoteArguments(self);
        NoteRequest(self, "notesBegin", args,
            [generation](CaptureTray* active, FlValue* value, const char* error) {
              if (active->draft_generation != generation) return;
              active->anchor_pending = false;
              UpdateNoteControls(active);
              if (error != nullptr) {
                NoteStatus(active, error);
                active->draft_started = false;
              } else if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
                const int64_t seconds = fl_value_get_int(value) / 1000;
                g_autofree char* label = g_strdup_printf(
                    "Attach audio time %lld:%02lld",
                    static_cast<long long>(seconds / 60), static_cast<long long>(seconds % 60));
                gtk_button_set_label(GTK_BUTTON(active->anchor), label);
                gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(active->anchor), TRUE);
                gtk_widget_show(active->anchor);
              } else {
                NoteStatus(active, "No recording time at first typing");
              }
            });
      }), tray);
}

void MakeOverlay(CaptureTray* tray) {
  tray->overlay = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  gtk_window_set_title(tray->overlay, "Yari Meeting capture");
  gtk_window_set_keep_above(tray->overlay, TRUE);
  gtk_window_set_type_hint(tray->overlay, GDK_WINDOW_TYPE_HINT_UTILITY);
  gtk_window_set_skip_taskbar_hint(tray->overlay, TRUE);
  gtk_window_set_focus_on_map(tray->overlay, FALSE);
  gtk_window_set_resizable(tray->overlay, FALSE);
  gtk_window_set_default_size(tray->overlay, 344, -1);

  // Scope the CSS to this utility window so tray menus, dialogs, and native
  // file pickers keep their system styling.
  auto* style = gtk_widget_get_style_context(GTK_WIDGET(tray->overlay));
  gtk_style_context_add_class(style, "agp-capture");
  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css, R"CSS(
    .agp-capture {
      background-color: @theme_base_color;
      color: @theme_text_color;
    }
    .agp-capture .capture-heading { font-weight: bold; }
    .agp-capture .capture-mark {
      color: #c34843;
      font-size: 15px;
      margin-right: 2px;
    }
    .agp-capture button {
      border-radius: 12px;
      padding: 5px 9px;
      min-height: 22px;
    }
    .agp-capture .capture-follow-ups {
      color: @theme_text_color;
      background: mix(@theme_base_color, #a46ae0, 0.26);
      border-color: mix(@theme_base_color, #a46ae0, 0.46);
    }
    .agp-capture .capture-follow-ups:hover {
      background: mix(@theme_base_color, #a46ae0, 0.36);
    }
    .agp-capture .capture-follow-ups:focus {
      outline: 2px solid @theme_text_color;
      outline-offset: -4px;
    }
  )CSS", -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      gtk_window_get_screen(tray->overlay), GTK_STYLE_PROVIDER(css),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);

  GtkWidget* content = gtk_box_new(GTK_ORIENTATION_VERTICAL, 9);
  gtk_container_set_border_width(GTK_CONTAINER(content), 14);
  gtk_container_add(GTK_CONTAINER(tray->overlay), content);
  tray->heading = gtk_label_new(nullptr);
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->heading),
                              "capture-heading");
  tray->recording_mark = gtk_label_new("●");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->recording_mark),
                              "capture-mark");
  atk_object_set_role(gtk_widget_get_accessible(tray->recording_mark),
                      ATK_ROLE_REDUNDANT_OBJECT);
  gtk_widget_set_no_show_all(tray->recording_mark, TRUE);
  tray->detail = gtk_label_new(nullptr);
  GtkWidget* header = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 7);
  gtk_widget_set_size_request(header, -1, 34);
  gtk_box_pack_start(GTK_BOX(content), header, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(header), tray->recording_mark, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(header), tray->heading, TRUE, TRUE, 0);
  tray->heads_up = gtk_button_new_with_label("Review follow-ups");
  gtk_style_context_add_class(gtk_widget_get_style_context(tray->heads_up),
                              "capture-follow-ups");
  gtk_box_pack_end(GTK_BOX(header), tray->heads_up, FALSE, FALSE, 0);
  g_signal_connect_swapped(tray->heads_up, "clicked",
      G_CALLBACK(+[](CaptureTray* self) {
        if (self->capture_id.empty()) return;
        g_autoptr(FlValue) meeting = fl_value_new_string(self->capture_id.c_str());
        gtk_widget_hide(GTK_WIDGET(self->overlay));
        self->ShowNotebook();
        self->Send("headsUpReview", meeting);
      }), tray);
  for (GtkWidget* label : {tray->heading, tray->detail}) {
    gtk_label_set_xalign(GTK_LABEL(label), 0.0);
    gtk_label_set_line_wrap(GTK_LABEL(label), TRUE);
    gtk_label_set_max_width_chars(GTK_LABEL(label), 36);
    gtk_label_set_lines(GTK_LABEL(label), 3);
    gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
    if (label == tray->detail) {
      gtk_box_pack_start(GTK_BOX(content), label, FALSE, FALSE, 0);
    }
  }

  gtk_box_pack_start(GTK_BOX(content),
                     gtk_separator_new(GTK_ORIENTATION_HORIZONTAL),
                     FALSE, FALSE, 0);
  GtkWidget* actions = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 6);
  gtk_box_pack_start(GTK_BOX(content), actions, FALSE, FALSE, 0);
  tray->notes_toggle = gtk_button_new_with_label("Notes");
  tray->pause = gtk_button_new_with_label("Pause");
  gtk_box_pack_start(GTK_BOX(actions), tray->notes_toggle, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(actions), tray->pause, FALSE, FALSE, 0);
  tray->dismiss = gtk_button_new_with_label("Dismiss");
  tray->primary = gtk_button_new_with_label("Start capture");
  gtk_box_pack_end(GTK_BOX(actions), tray->primary, FALSE, FALSE, 0);
  gtk_box_pack_end(GTK_BOX(actions), tray->dismiss, FALSE, FALSE, 0);
  MakeNotes(tray, content);
  gtk_widget_show_all(content);
  for (GtkWidget* widget : {tray->notes_toggle, tray->pause, tray->notes_panel, tray->anchor, tray->heads_up}) {
    gtk_widget_set_no_show_all(widget, TRUE);
    gtk_widget_hide(widget);
  }
  UpdateNoteControls(tray);

  g_signal_connect_swapped(tray->pause, "clicked",
      G_CALLBACK(+[](CaptureTray* self) {
        self->Send(self->state == "paused" ? "resume" : "pause");
      }), tray);
  g_signal_connect_swapped(tray->notes_toggle, "clicked",
      G_CALLBACK(+[](CaptureTray* self) {
        if (self->capture_id.empty() || self->note_busy) return;
        if (gtk_widget_get_visible(self->notes_panel) && self->notes_meeting == self->capture_id) {
          gtk_widget_hide(self->notes_panel);
          return;
        }
        if (self->notes_meeting != self->capture_id) {
          if (self->draft_dirty) {
            NoteStatus(self, "Save or clear the previous recording’s draft first.");
            gtk_widget_show(self->notes_panel);
            return;
          }
          ResetDraft(self);
          self->notes_meeting = self->capture_id;
          NoteStatus(self, "");
          gtk_expander_set_expanded(GTK_EXPANDER(self->prior), FALSE);
        }
        gtk_widget_show(self->notes_panel);
        gtk_window_present(self->overlay);
        gtk_widget_grab_focus(self->editor);
        LoadPrior(self);
      }), tray);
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
                             } else if (self->state == "recording" || self->state == "paused") {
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
  GtkWidget* quit = append("Quit Yari");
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
  tray->indicator = make("agp-notebook", idle_icon(), kApplicationStatus);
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
  const bool paused = tray->state == "paused";
  const bool pausing = tray->state == "pausing";
  const bool starting = tray->state == "starting" || tray->state == "resuming";
  const std::string meeting = ReadString(args, "notesCapture");
  if (tray->heads_up != nullptr && tray->capture_id != meeting) {
    gtk_widget_hide(tray->heads_up);
  }
  tray->capture_id = meeting;
  const bool keep_draft = tray->draft_dirty || tray->note_busy;
  const bool stopping = tray->state == "stopping";
  const char* error = ReadString(args, "error");

  const char* status = recording ? "Recording meeting"
                       : paused ? "Recording paused"
                       : pausing ? "Pausing capture…"
                       : keep_draft && tray->capture_id.empty() && !stopping ? "Save meeting note"
                       : starting ? "Starting capture…"
                       : stopping ? "Stopping capture…"
                       : has_offer ? "Capture this meeting?"
                       : *error ? "Meeting capture needs attention"
                       : "Meeting capture idle";
  if (tray->indicator != nullptr) {
    tray->set_icon(tray->indicator, recording || stopping ? kRecordingIcon : idle_icon());
    gtk_menu_item_set_label(GTK_MENU_ITEM(tray->tray_status), status);
    gtk_widget_set_sensitive(tray->manual, ReadBool(args, "canStart"));
    gtk_widget_set_sensitive(tray->tray_stop, ReadBool(args, "canStop"));
  }
  if (!has_offer && !recording && !paused && !pausing && !starting && !stopping && !*error && !keep_draft) {
    if (tray->overlay != nullptr) {
      ResetDraft(tray);
      gtk_widget_hide(tray->notes_panel);
      gtk_widget_hide(GTK_WIDGET(tray->overlay));
    }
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
  gtk_label_set_text(GTK_LABEL(tray->heading), status);
  gtk_widget_set_visible(tray->recording_mark, recording);
  gtk_label_set_text(GTK_LABEL(tray->detail), detail.c_str());
  gtk_widget_set_visible(tray->detail, !detail.empty());
  gtk_widget_set_visible(tray->dismiss, has_offer);
  gtk_widget_set_visible(tray->notes_toggle, !tray->capture_id.empty());
  gtk_widget_set_visible(tray->pause, ReadBool(args, "canPause") || ReadBool(args, "canResume"));
  gtk_button_set_label(GTK_BUTTON(tray->pause), paused ? "Resume" : "Pause");
  if (keep_draft && tray->capture_id.empty()) gtk_widget_show(tray->notes_panel);
  gtk_button_set_label(GTK_BUTTON(tray->primary),
                       has_offer && tray->can_start ? "Start capture"
                       : recording || paused ? "Stop capture" : "Open notebook");
  auto* style = gtk_widget_get_style_context(tray->primary);
  gtk_style_context_remove_class(style, GTK_STYLE_CLASS_SUGGESTED_ACTION);
  gtk_style_context_remove_class(style, GTK_STYLE_CLASS_DESTRUCTIVE_ACTION);
  if (has_offer && tray->can_start) {
    gtk_style_context_add_class(style, GTK_STYLE_CLASS_SUGGESTED_ACTION);
  }
  if (recording) gtk_style_context_add_class(style, GTK_STYLE_CLASS_DESTRUCTIVE_ACTION);
  gtk_widget_set_visible(tray->primary, !starting && !stopping && !pausing);
  gtk_widget_set_sensitive(tray->primary,
                           !(recording || paused) || ReadBool(args, "canStop"));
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
        if (g_strcmp0(fl_method_call_get_name(call), "refreshNotes") == 0) {
          if (!self->draft_dirty && !self->note_busy &&
              gtk_widget_get_visible(self->notes_panel)) LoadPrior(self);
          fl_method_call_respond_success(call, nullptr, nullptr);
        } else if (g_strcmp0(fl_method_call_get_name(call), "refreshHeadsUp") == 0) {
          if (self->heads_up != nullptr && args != nullptr &&
              fl_value_get_type(args) == FL_VALUE_TYPE_MAP &&
              !self->capture_id.empty() &&
              self->capture_id == ReadString(args, "meeting")) {
            FlValue* value = fl_value_lookup_string(args, "count");
            if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
              const auto count = fl_value_get_int(value);
              const auto label = std::to_string(count) + (count == 1 ? " follow-up" : " follow-ups");
              gtk_button_set_label(GTK_BUTTON(self->heads_up), label.c_str());
              // Update an existing overlay quietly. Never show or present it here.
              gtk_widget_set_visible(self->heads_up, count > 0);
            }
          }
          fl_method_call_respond_success(call, nullptr, nullptr);
        } else if (g_strcmp0(fl_method_call_get_name(call), "update") != 0) {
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

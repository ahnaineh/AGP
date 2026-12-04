#include "visual_webview.h"

#include <cairo.h>
#include <dlfcn.h>
#include <gtk/gtk.h>
#include <glib/gstdio.h>

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstring>
#include <deque>
#include <memory>
#include <string>
#include <vector>

namespace {

constexpr char kChannel[] = "org.agp.notebook/visual_webview";
constexpr char kWebKitLibrary41[] = "libwebkit2gtk-4.1.so.0";
constexpr char kWebKitLibrary40[] = "libwebkit2gtk-4.0.so.37";
constexpr char kAllowedBaseUri[] = "about:blank";
constexpr char kDefaultTitle[] = "Visual Preview";

constexpr int kDefaultInteractiveWidth = 920;
constexpr int kDefaultInteractiveHeight = 680;
constexpr int kDefaultSnapshotWidth = 760;
constexpr int kDefaultSnapshotHeight = 440;
constexpr guint kSnapshotSettleDelayMs = 120;
constexpr guint kRenderDeadlineMs = 10000;
constexpr size_t kMaxActiveSnapshots = 2;
constexpr size_t kMaxQueuedSnapshots = 8;
constexpr char kContentFilterRules[] = R"([
  {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
  {"trigger":{"url-filter":"^about:blank$"},"action":{"type":"ignore-previous-rules"}},
  {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}}
])";

// Verified WebKit2GTK 4.1 enum values (from WebKit2-4.1.typelib).
constexpr int kWebKitLoadFinished = 3;
constexpr int kWebKitPolicyDecisionNavigationAction = 0;
constexpr int kWebKitPolicyDecisionResponse = 2;
constexpr int kWebKitSnapshotRegionVisible = 0;
constexpr int kWebKitSnapshotOptionsNone = 0;
constexpr int kWebKitCacheModelDocumentViewer = 0;
constexpr int kWebKitNetworkProxyModeCustom = 2;
constexpr char kBlackholeProxyUri[] = "http://127.0.0.1:0";

struct WebKitApi {
  using WebContextNewEphemeralFn = void* (*)();
  using WebContextSetCacheModelFn = void (*)(void*, int);
  using WebViewNewWithContextFn = GtkWidget* (*)(void*);
  using WebViewGetSettingsFn = void* (*)(void*);
  using SettingsSetBoolFn = void (*)(void*, gboolean);
  using WebViewLoadHtmlFn = void (*)(void*, const gchar*, const gchar*);
  using WebViewSetBackgroundColorFn = void (*)(void*, const GdkRGBA*);
  using WebViewGetSnapshotFn = void (*)(void*, int, int, GCancellable*,
                                        GAsyncReadyCallback, gpointer);
  using WebViewGetSnapshotFinishFn = cairo_surface_t* (*)(void*, GAsyncResult*,
                                                          GError**);
  using PolicyDecisionFn = void (*)(void*);
  using NavigationDecisionGetActionFn = void* (*)(void*);
  using NavigationActionGetRequestFn = void* (*)(void*);
  using ResponseDecisionGetRequestFn = void* (*)(void*);
  using UriRequestGetUriFn = const gchar* (*)(void*);
  using WebViewStopLoadingFn = void (*)(void*);
  using WebContextGetWebsiteDataManagerFn = void* (*)(void*);
  using NetworkProxySettingsNewFn = void* (*)(const gchar*,
                                              const gchar* const*);
  using NetworkProxySettingsFreeFn = void (*)(void*);
  using SetNetworkProxySettingsFn = void (*)(void*, int, void*);

  void* handle = nullptr;
  bool attempted = false;
  bool available = false;

  // Required symbols.
  WebContextNewEphemeralFn web_context_new_ephemeral = nullptr;
  void (*web_context_set_sandbox_enabled)(void*, gboolean) = nullptr;
  gboolean (*web_context_get_sandbox_enabled)(void*) = nullptr;
  void* (*filter_store_new)(const gchar*) = nullptr;
  void (*filter_store_save)(void*, const gchar*, GBytes*, GCancellable*,
                            GAsyncReadyCallback, gpointer) = nullptr;
  void* (*filter_store_save_finish)(void*, GAsyncResult*, GError**) = nullptr;
  void (*filter_unref)(void*) = nullptr;
  void* (*web_view_get_user_content_manager)(void*) = nullptr;
  void (*user_content_manager_add_filter)(void*, void*) = nullptr;
  void (*evaluate_javascript)(void*, const gchar*, gssize, const gchar*,
                              const gchar*, GCancellable*, GAsyncReadyCallback,
                              gpointer) = nullptr;
  void* (*evaluate_javascript_finish)(void*, GAsyncResult*, GError**) = nullptr;
  gboolean (*web_view_get_is_web_process_responsive)(void*) = nullptr;
  void (*web_view_terminate_web_process)(void*) = nullptr;
  WebViewNewWithContextFn web_view_new_with_context = nullptr;
  WebViewGetSettingsFn web_view_get_settings = nullptr;
  SettingsSetBoolFn settings_set_enable_javascript = nullptr;
  SettingsSetBoolFn settings_set_enable_webrtc = nullptr;
  SettingsSetBoolFn settings_set_enable_write_console_messages_to_stdout =
      nullptr;
  SettingsSetBoolFn settings_set_allow_file_access_from_file_urls = nullptr;
  SettingsSetBoolFn settings_set_allow_universal_access_from_file_urls = nullptr;
  SettingsSetBoolFn settings_set_enable_developer_extras = nullptr;
  WebViewLoadHtmlFn web_view_load_html = nullptr;
  WebViewSetBackgroundColorFn web_view_set_background_color = nullptr;
  WebViewGetSnapshotFn web_view_get_snapshot = nullptr;
  WebViewGetSnapshotFinishFn web_view_get_snapshot_finish = nullptr;
  PolicyDecisionFn policy_decision_ignore = nullptr;
  PolicyDecisionFn policy_decision_use = nullptr;
  NavigationDecisionGetActionFn
      navigation_policy_decision_get_navigation_action = nullptr;
  NavigationActionGetRequestFn navigation_action_get_request = nullptr;
  UriRequestGetUriFn uri_request_get_uri = nullptr;
  WebViewStopLoadingFn web_view_stop_loading = nullptr;

  // Optional hardening symbols.
  WebContextSetCacheModelFn web_context_set_cache_model = nullptr;
  WebContextGetWebsiteDataManagerFn web_context_get_website_data_manager =
      nullptr;
  NetworkProxySettingsNewFn network_proxy_settings_new = nullptr;
  NetworkProxySettingsFreeFn network_proxy_settings_free = nullptr;
  SetNetworkProxySettingsFn website_data_manager_set_network_proxy_settings =
      nullptr;
  SetNetworkProxySettingsFn web_context_set_network_proxy_settings = nullptr;
  SettingsSetBoolFn settings_set_javascript_can_open_windows_automatically =
      nullptr;
  SettingsSetBoolFn settings_set_enable_dns_prefetching = nullptr;
  SettingsSetBoolFn settings_set_enable_html5_database = nullptr;
  SettingsSetBoolFn settings_set_enable_html5_local_storage = nullptr;
  SettingsSetBoolFn settings_set_enable_offline_web_application_cache = nullptr;
  SettingsSetBoolFn settings_set_enable_media = nullptr;
  SettingsSetBoolFn settings_set_enable_media_stream = nullptr;
  ResponseDecisionGetRequestFn response_policy_decision_get_request = nullptr;
  gboolean (*response_is_main_frame_main_resource)(void*) = nullptr;
};

template <typename Fn>
bool LoadSymbol(void* handle, const char* name, Fn* out) {
  void* symbol = dlsym(handle, name);
  if (symbol == nullptr) {
    *out = nullptr;
    return false;
  }
  *out = reinterpret_cast<Fn>(symbol);
  return true;
}

const WebKitApi& GetWebKitApi() {
  static WebKitApi api;
  if (api.attempted) {
    return api;
  }
  api.attempted = true;

  api.handle = dlopen(kWebKitLibrary41, RTLD_LAZY);
  if (api.handle == nullptr) {
    api.handle = dlopen(kWebKitLibrary40, RTLD_LAZY);
  }
  if (api.handle == nullptr) {
    return api;
  }

  bool ok = true;
  ok &= LoadSymbol(api.handle, "webkit_web_context_new_ephemeral",
                   &api.web_context_new_ephemeral);
  ok &= LoadSymbol(api.handle, "webkit_web_context_set_sandbox_enabled",
                   &api.web_context_set_sandbox_enabled);
  ok &= LoadSymbol(api.handle, "webkit_web_context_get_sandbox_enabled",
                   &api.web_context_get_sandbox_enabled);
  ok &= LoadSymbol(api.handle, "webkit_user_content_filter_store_new",
                   &api.filter_store_new);
  ok &= LoadSymbol(api.handle, "webkit_user_content_filter_store_save",
                   &api.filter_store_save);
  ok &= LoadSymbol(api.handle, "webkit_user_content_filter_store_save_finish",
                   &api.filter_store_save_finish);
  ok &= LoadSymbol(api.handle, "webkit_user_content_filter_unref",
                   &api.filter_unref);
  ok &= LoadSymbol(api.handle, "webkit_web_view_get_user_content_manager",
                   &api.web_view_get_user_content_manager);
  ok &= LoadSymbol(api.handle, "webkit_user_content_manager_add_filter",
                   &api.user_content_manager_add_filter);
  ok &= LoadSymbol(api.handle, "webkit_settings_set_enable_webrtc",
                   &api.settings_set_enable_webrtc);
  ok &= LoadSymbol(api.handle, "webkit_web_view_evaluate_javascript",
                   &api.evaluate_javascript);
  ok &= LoadSymbol(api.handle, "webkit_web_view_evaluate_javascript_finish",
                   &api.evaluate_javascript_finish);
  ok &= LoadSymbol(api.handle, "webkit_web_view_get_is_web_process_responsive",
                   &api.web_view_get_is_web_process_responsive);
  ok &= LoadSymbol(api.handle, "webkit_web_view_terminate_web_process",
                   &api.web_view_terminate_web_process);
  ok &= LoadSymbol(api.handle, "webkit_web_view_new_with_context",
                   &api.web_view_new_with_context);
  ok &= LoadSymbol(api.handle, "webkit_web_view_get_settings",
                   &api.web_view_get_settings);
  ok &= LoadSymbol(api.handle, "webkit_settings_set_enable_javascript",
                   &api.settings_set_enable_javascript);
  ok &= LoadSymbol(
      api.handle, "webkit_settings_set_enable_write_console_messages_to_stdout",
      &api.settings_set_enable_write_console_messages_to_stdout);
  ok &= LoadSymbol(api.handle,
                   "webkit_settings_set_allow_file_access_from_file_urls",
                   &api.settings_set_allow_file_access_from_file_urls);
  ok &= LoadSymbol(api.handle,
                   "webkit_settings_set_allow_universal_access_from_file_urls",
                   &api.settings_set_allow_universal_access_from_file_urls);
  ok &= LoadSymbol(api.handle, "webkit_settings_set_enable_developer_extras",
                   &api.settings_set_enable_developer_extras);
  ok &= LoadSymbol(api.handle, "webkit_web_view_load_html",
                   &api.web_view_load_html);
  ok &= LoadSymbol(api.handle, "webkit_web_view_set_background_color",
                   &api.web_view_set_background_color);
  ok &= LoadSymbol(api.handle, "webkit_web_view_get_snapshot",
                   &api.web_view_get_snapshot);
  ok &= LoadSymbol(api.handle, "webkit_web_view_get_snapshot_finish",
                   &api.web_view_get_snapshot_finish);
  ok &= LoadSymbol(api.handle, "webkit_policy_decision_ignore",
                   &api.policy_decision_ignore);
  ok &= LoadSymbol(api.handle, "webkit_policy_decision_use",
                   &api.policy_decision_use);
  ok &= LoadSymbol(api.handle,
                   "webkit_navigation_policy_decision_get_navigation_action",
                   &api.navigation_policy_decision_get_navigation_action);
  ok &= LoadSymbol(api.handle, "webkit_navigation_action_get_request",
                   &api.navigation_action_get_request);
  ok &= LoadSymbol(api.handle, "webkit_uri_request_get_uri",
                   &api.uri_request_get_uri);
  ok &= LoadSymbol(api.handle, "webkit_web_view_stop_loading",
                   &api.web_view_stop_loading);

  // Optional symbols for additional hardening.
  LoadSymbol(api.handle, "webkit_web_context_set_cache_model",
             &api.web_context_set_cache_model);
  LoadSymbol(api.handle, "webkit_web_context_get_website_data_manager",
             &api.web_context_get_website_data_manager);
  LoadSymbol(api.handle, "webkit_network_proxy_settings_new",
             &api.network_proxy_settings_new);
  LoadSymbol(api.handle, "webkit_network_proxy_settings_free",
             &api.network_proxy_settings_free);
  LoadSymbol(api.handle,
             "webkit_website_data_manager_set_network_proxy_settings",
             &api.website_data_manager_set_network_proxy_settings);
  LoadSymbol(api.handle, "webkit_web_context_set_network_proxy_settings",
             &api.web_context_set_network_proxy_settings);
  LoadSymbol(api.handle,
             "webkit_settings_set_javascript_can_open_windows_automatically",
             &api.settings_set_javascript_can_open_windows_automatically);
  LoadSymbol(api.handle, "webkit_settings_set_enable_dns_prefetching",
             &api.settings_set_enable_dns_prefetching);
  LoadSymbol(api.handle, "webkit_settings_set_enable_html5_database",
             &api.settings_set_enable_html5_database);
  LoadSymbol(api.handle, "webkit_settings_set_enable_html5_local_storage",
             &api.settings_set_enable_html5_local_storage);
  LoadSymbol(api.handle,
             "webkit_settings_set_enable_offline_web_application_cache",
             &api.settings_set_enable_offline_web_application_cache);
  LoadSymbol(api.handle, "webkit_settings_set_enable_media",
             &api.settings_set_enable_media);
  LoadSymbol(api.handle, "webkit_settings_set_enable_media_stream",
             &api.settings_set_enable_media_stream);
  ok &= LoadSymbol(api.handle, "webkit_response_policy_decision_get_request",
                   &api.response_policy_decision_get_request);
  ok &= LoadSymbol(api.handle,
                   "webkit_response_policy_decision_is_main_frame_main_resource",
                   &api.response_is_main_frame_main_resource);

  api.available = ok;
  return api;
}

bool IsAllowedSandboxUri(const gchar* uri) {
  if (uri == nullptr) {
    return false;
  }
  return g_strcmp0(uri, kAllowedBaseUri) == 0 ||
         g_str_has_prefix(uri, "about:blank#");
}

constexpr char kLoadingAppDocument[] = "agp-loading-app-document";

void LoadAppDocument(const WebKitApi& api, GtkWidget* view, const char* html) {
  g_object_set_data(G_OBJECT(view), kLoadingAppDocument, GINT_TO_POINTER(1));
  api.web_view_load_html(view, html, kAllowedBaseUri);
}

gboolean OnDecidePolicy(void* web_view,
                        void* decision,
                        int decision_type,
                        gpointer user_data) {
  const auto& api = *static_cast<const WebKitApi*>(user_data);
  void* request = nullptr;
  if (decision_type == kWebKitPolicyDecisionNavigationAction &&
      g_object_get_data(G_OBJECT(web_view), kLoadingAppDocument) != nullptr) {
    g_object_set_data(G_OBJECT(web_view), kLoadingAppDocument, nullptr);
    if (void* action =
            api.navigation_policy_decision_get_navigation_action(decision)) {
      request = api.navigation_action_get_request(action);
    }
  } else if (decision_type == kWebKitPolicyDecisionResponse &&
             api.response_is_main_frame_main_resource(decision)) {
    request = api.response_policy_decision_get_request(decision);
  }

  if (request != nullptr && IsAllowedSandboxUri(api.uri_request_get_uri(request))) {
    api.policy_decision_use(decision);
  } else {
    api.policy_decision_ignore(decision);
  }
  return TRUE;
}

GtkWidget* OnCreateWebView(void*, void*, gpointer) {
  // Never allow window.open() / target="_blank" popup windows.
  return nullptr;
}

gboolean DenyFileChooser(void*, void*, gpointer) {
  return TRUE;
}

void CompileContentFilter(const WebKitApi& api,
                          GAsyncReadyCallback callback,
                          gpointer data) {
  g_autofree gchar* directory = g_dir_make_tmp("agp-visual-filter-XXXXXX", nullptr);
  if (directory == nullptr) {
    callback(nullptr, nullptr, data);
    return;
  }
  g_autoptr(GObject) store = G_OBJECT(api.filter_store_new(directory));
  g_object_set_data_full(store, "agp-filter-directory",
                         g_steal_pointer(&directory), g_free);
  g_autoptr(GBytes) rules =
      g_bytes_new_static(kContentFilterRules, sizeof(kContentFilterRules) - 1);
  api.filter_store_save(store, "agp-offline", rules, nullptr, callback, data);
}

void* FinishContentFilter(const WebKitApi& api,
                          GObject* store,
                          GAsyncResult* result) {
  if (store == nullptr) return nullptr;
  void* filter = api.filter_store_save_finish(store, result, nullptr);
  const auto* path = static_cast<const char*>(
      g_object_get_data(store, "agp-filter-directory"));
  // WebKit maps the compiled rules; the temporary store can now be removed.
  if (GDir* directory = g_dir_open(path, 0, nullptr)) {
    while (const char* name = g_dir_read_name(directory)) {
      g_autofree gchar* file = g_build_filename(path, name, nullptr);
      g_remove(file);
    }
    g_dir_close(directory);
  }
  g_rmdir(path);
  return filter;
}

bool ParseHexColor(const char* raw, std::string* normalized_out) {
  if (raw == nullptr) {
    return false;
  }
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
  if (value.size() != 4 && value.size() != 7) {
    return false;
  }
  if (value[0] != '#') {
    return false;
  }
  for (size_t i = 1; i < value.size(); ++i) {
    if (!std::isxdigit(static_cast<unsigned char>(value[i]))) {
      return false;
    }
  }
  if (value.size() == 4) {
    std::string expanded = "#";
    expanded.push_back(value[1]);
    expanded.push_back(value[1]);
    expanded.push_back(value[2]);
    expanded.push_back(value[2]);
    expanded.push_back(value[3]);
    expanded.push_back(value[3]);
    *normalized_out = expanded;
  } else {
    *normalized_out = value;
  }
  return true;
}

bool ParseBackgroundColor(FlValue* args,
                          std::string* hex_out,
                          GdkRGBA* rgba_out) {
  FlValue* value = fl_value_lookup_string(args, "backgroundHex");
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return false;
  }
  std::string normalized;
  if (!ParseHexColor(fl_value_get_string(value), &normalized)) {
    return false;
  }
  GdkRGBA parsed = {0.0, 0.0, 0.0, 1.0};
  if (!gdk_rgba_parse(&parsed, normalized.c_str())) {
    return false;
  }
  if (hex_out != nullptr) {
    *hex_out = normalized;
  }
  if (rgba_out != nullptr) {
    *rgba_out = parsed;
  }
  return true;
}

const char* ReadOptionalString(FlValue* args, const char* key) {
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(value);
}

bool ReadBool(FlValue* args, const char* key, bool default_value) {
  FlValue* value = fl_value_lookup_string(args, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL
             ? fl_value_get_bool(value)
             : default_value;
}

int ReadClampedInt(FlValue* args,
                   const char* key,
                   int default_value,
                   int min_value,
                   int max_value) {
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr) {
    return default_value;
  }
  int64_t raw = default_value;
  if (fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
    raw = fl_value_get_int(value);
  } else if (fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT) {
    raw = static_cast<int64_t>(fl_value_get_float(value));
  } else {
    return default_value;
  }
  if (raw < min_value) return min_value;
  if (raw > max_value) return max_value;
  return static_cast<int>(raw);
}

cairo_status_t WritePngChunk(void* closure,
                             const unsigned char* data,
                             unsigned int length) {
  auto* out = static_cast<std::vector<uint8_t>*>(closure);
  if (out == nullptr || (data == nullptr && length > 0)) {
    return CAIRO_STATUS_WRITE_ERROR;
  }
  out->insert(out->end(), data, data + length);
  return CAIRO_STATUS_SUCCESS;
}

GtkWidget* CreateSandboxedWebView(const WebKitApi& api,
                                  void* context,
                                  void* filter,
                                  bool enable_js) {
  if (filter == nullptr) return nullptr;
  GtkWidget* webview = api.web_view_new_with_context(context);
  if (webview == nullptr) {
    return nullptr;
  }

  void* manager = api.web_view_get_user_content_manager(webview);
  void* settings = api.web_view_get_settings(webview);
  if (manager == nullptr || settings == nullptr) {
    g_object_ref_sink(webview);
    gtk_widget_destroy(webview);
    g_object_unref(webview);
    return nullptr;
  }
  api.user_content_manager_add_filter(manager, filter);
  {
    api.settings_set_enable_webrtc(settings, FALSE);
    api.settings_set_enable_javascript(settings, enable_js ? TRUE : FALSE);
    api.settings_set_enable_write_console_messages_to_stdout(settings, FALSE);
    api.settings_set_allow_file_access_from_file_urls(settings, FALSE);
    api.settings_set_allow_universal_access_from_file_urls(settings, FALSE);
    api.settings_set_enable_developer_extras(settings, FALSE);
    if (api.settings_set_javascript_can_open_windows_automatically != nullptr) {
      api.settings_set_javascript_can_open_windows_automatically(settings,
                                                                 FALSE);
    }
    if (api.settings_set_enable_dns_prefetching != nullptr) {
      api.settings_set_enable_dns_prefetching(settings, FALSE);
    }
    if (api.settings_set_enable_html5_database != nullptr) {
      api.settings_set_enable_html5_database(settings, FALSE);
    }
    if (api.settings_set_enable_html5_local_storage != nullptr) {
      api.settings_set_enable_html5_local_storage(settings, FALSE);
    }
    if (api.settings_set_enable_offline_web_application_cache != nullptr) {
      api.settings_set_enable_offline_web_application_cache(settings, FALSE);
    }
    if (api.settings_set_enable_media != nullptr) {
      api.settings_set_enable_media(settings, FALSE);
    }
    if (api.settings_set_enable_media_stream != nullptr) {
      api.settings_set_enable_media_stream(settings, FALSE);
    }
  }

  g_signal_connect(webview, "decide-policy", G_CALLBACK(OnDecidePolicy),
                   const_cast<WebKitApi*>(&api));
  g_signal_connect(webview, "run-file-chooser", G_CALLBACK(DenyFileChooser),
                   nullptr);
  g_signal_connect(webview, "create", G_CALLBACK(OnCreateWebView), nullptr);
  return webview;
}

struct SnapshotJob {
  VisualWebViewHost* host = nullptr;
  const WebKitApi* api = nullptr;
  FlMethodCall* call = nullptr;
  GCancellable* cancellable = nullptr;
  gint64 deadline = 0;
  GtkWidget* offscreen_window = nullptr;
  GtkWidget* webview = nullptr;
  guint timeout_id = 0;
  guint settle_id = 0;
  gulong load_changed_handler = 0;
  gulong load_failed_handler = 0;
  bool snapshot_started = false;
  bool finished = false;

  ~SnapshotJob() {
    if (timeout_id != 0) {
      g_source_remove(timeout_id);
      timeout_id = 0;
    }
    if (settle_id != 0) {
      g_source_remove(settle_id);
      settle_id = 0;
    }
    if (cancellable != nullptr) {
      g_object_unref(cancellable);
      cancellable = nullptr;
    }
    if (call != nullptr) {
      g_object_unref(call);
      call = nullptr;
    }
  }
};

}  // namespace

struct VisualWebViewHost {
  GtkWindow* parent = nullptr;
  FlMethodChannel* channel = nullptr;
  void* web_context = nullptr;
  void* content_filter = nullptr;
  bool filter_loading = false;
  bool filter_attempted = false;
  std::shared_ptr<VisualWebViewHost*> lifetime =
      std::make_shared<VisualWebViewHost*>(this);
  FlMethodCall* pending_interactive = nullptr;
  GtkWindow* interactive_window = nullptr;
  GtkWidget* interactive_webview = nullptr;
  GtkCssProvider* interactive_css = nullptr;
  guint interactive_watchdog = 0;
  bool shutting_down = false;
  std::vector<std::shared_ptr<SnapshotJob>> active_jobs;
  std::deque<std::shared_ptr<SnapshotJob>> queued_jobs;
};

namespace {

void* EnsureEphemeralContext(VisualWebViewHost* host, const WebKitApi& api) {
  if (host->web_context == nullptr) {
    // Do not start a process when WebKit's sandbox is disabled explicitly.
    if (g_getenv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS") != nullptr) {
      return nullptr;
    }
    host->web_context = api.web_context_new_ephemeral();
    if (host->web_context != nullptr) {
      api.web_context_set_sandbox_enabled(host->web_context, TRUE);
      if (!api.web_context_get_sandbox_enabled(host->web_context)) {
        g_object_unref(host->web_context);
        host->web_context = nullptr;
        return nullptr;
      }
    }
    if (host->web_context != nullptr &&
        api.web_context_set_cache_model != nullptr) {
      api.web_context_set_cache_model(host->web_context,
                                      kWebKitCacheModelDocumentViewer);
    }
    if (host->web_context != nullptr &&
        api.network_proxy_settings_new != nullptr &&
        api.network_proxy_settings_free != nullptr) {
      // Defense-in-depth: route all network schemes to an unreachable loopback
      // port so remote subresource fetches and external DNS lookups fail
      // natively at the network layer even if CSP were bypassed.
      void* proxy = api.network_proxy_settings_new(kBlackholeProxyUri, nullptr);
      if (proxy != nullptr) {
        void* data_manager =
            api.web_context_get_website_data_manager != nullptr
                ? api.web_context_get_website_data_manager(host->web_context)
                : nullptr;
        if (data_manager != nullptr &&
            api.website_data_manager_set_network_proxy_settings != nullptr) {
          api.website_data_manager_set_network_proxy_settings(
              data_manager, kWebKitNetworkProxyModeCustom, proxy);
        } else if (api.web_context_set_network_proxy_settings != nullptr) {
          api.web_context_set_network_proxy_settings(
              host->web_context, kWebKitNetworkProxyModeCustom, proxy);
        }
        api.network_proxy_settings_free(proxy);
      }
    }
  }
  return host->web_context;
}

void ApplyInteractiveWindowBackground(VisualWebViewHost* host,
                                      const std::string& hex) {
  if (host->interactive_window == nullptr) {
    return;
  }
  if (host->interactive_css == nullptr) {
    host->interactive_css = gtk_css_provider_new();
    GtkStyleContext* ctx =
        gtk_widget_get_style_context(GTK_WIDGET(host->interactive_window));
    gtk_style_context_add_class(ctx, "agp-visual-preview");
    gtk_style_context_add_provider(ctx,
                                   GTK_STYLE_PROVIDER(host->interactive_css),
                                   GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  }
  const std::string css =
      "window.agp-visual-preview { background-color: " + hex + "; }\n";
  g_autoptr(GError) error = nullptr;
  gtk_css_provider_load_from_data(host->interactive_css, css.c_str(), -1,
                                  &error);
}

void ShowInteractiveFailure(GtkWindow* parent) {
  GtkWidget* dialog = gtk_message_dialog_new(
      parent, GTK_DIALOG_DESTROY_WITH_PARENT, GTK_MESSAGE_ERROR,
      GTK_BUTTONS_CLOSE, "%s", "Interactive content stopped responding");
  g_signal_connect_swapped(dialog, "response", G_CALLBACK(gtk_widget_destroy),
                           dialog);
  gtk_widget_show(dialog);
}

void CloseInteractiveWindow(VisualWebViewHost* host) {
  if (host->interactive_watchdog != 0) {
    g_source_remove(host->interactive_watchdog);
    host->interactive_watchdog = 0;
  }
  if (host->interactive_window != nullptr) {
    gtk_widget_destroy(GTK_WIDGET(host->interactive_window));
  }
}

struct InteractiveHeartbeat {
  gint64 waiting_since = 0;
};

constexpr char kInteractiveHeartbeat[] = "agp-interactive-heartbeat";

gboolean CheckInteractiveHeartbeat(gpointer data) {
  auto* host = static_cast<VisualWebViewHost*>(data);
  const auto& api = GetWebKitApi();
  auto* view = host->interactive_webview;
  auto* heartbeat = static_cast<InteractiveHeartbeat*>(
      g_object_get_data(G_OBJECT(view), kInteractiveHeartbeat));
  const auto now = g_get_monotonic_time();
  if (heartbeat->waiting_since != 0) {
    if (now - heartbeat->waiting_since >= kRenderDeadlineMs * 1000) {
      host->interactive_watchdog = 0;
      api.web_view_terminate_web_process(view);
      CloseInteractiveWindow(host);
      ShowInteractiveFailure(host->parent);
      return G_SOURCE_REMOVE;
    }
    return G_SOURCE_CONTINUE;
  }

  heartbeat->waiting_since = now;
  api.evaluate_javascript(
      view, "1", -1, "agp-watchdog", nullptr, nullptr,
      +[](GObject* source, GAsyncResult* result, gpointer) {
        const auto& webkit = GetWebKitApi();
        void* value = webkit.evaluate_javascript_finish(source, result, nullptr);
        if (value != nullptr ||
            webkit.web_view_get_is_web_process_responsive(source)) {
          auto* current = static_cast<InteractiveHeartbeat*>(
              g_object_get_data(source, kInteractiveHeartbeat));
          current->waiting_since = 0;
        }
        if (value != nullptr) g_object_unref(value);
      },
      nullptr);
  return G_SOURCE_CONTINUE;
}

void StartQueuedSnapshots(VisualWebViewHost* host);
void HandleOpenInteractive(VisualWebViewHost* host, FlMethodCall* call,
                           FlValue* args);

void EnsureContentFilter(VisualWebViewHost* host, const WebKitApi& api) {
  if (host->filter_attempted) return;
  host->filter_attempted = true;
  host->filter_loading = true;
  CompileContentFilter(
      api,
      +[](GObject* store, GAsyncResult* result, gpointer data) {
        std::unique_ptr<std::shared_ptr<VisualWebViewHost*>> lifetime(
            static_cast<std::shared_ptr<VisualWebViewHost*>*>(data));
        const auto& webkit = GetWebKitApi();
        void* filter = FinishContentFilter(webkit, store, result);
        auto* host = **lifetime;
        if (host == nullptr) {
          if (filter != nullptr) webkit.filter_unref(filter);
          return;
        }
        host->content_filter = filter;
        host->filter_loading = false;
        g_autoptr(FlMethodCall) call =
            g_steal_pointer(&host->pending_interactive);
        if (call != nullptr) {
          HandleOpenInteractive(host, call, fl_method_call_get_args(call));
        }
        StartQueuedSnapshots(host);
      },
      new std::shared_ptr<VisualWebViewHost*>(host->lifetime));
}

void CompleteSnapshotJob(const std::shared_ptr<SnapshotJob>& job,
                         FlValue* result_value) {
  if (job == nullptr || job->finished) {
    return;
  }
  job->finished = true;

  if (job->timeout_id != 0) {
    g_source_remove(job->timeout_id);
    job->timeout_id = 0;
  }
  if (job->settle_id != 0) {
    g_source_remove(job->settle_id);
    job->settle_id = 0;
  }
  if (job->webview != nullptr) {
    if (job->load_changed_handler != 0) {
      g_signal_handler_disconnect(job->webview, job->load_changed_handler);
      job->load_changed_handler = 0;
    }
    if (job->load_failed_handler != 0) {
      g_signal_handler_disconnect(job->webview, job->load_failed_handler);
      job->load_failed_handler = 0;
    }
    if (job->api != nullptr && job->api->available) {
      job->api->web_view_stop_loading(job->webview);
    }
  }
  if (job->cancellable != nullptr) {
    g_cancellable_cancel(job->cancellable);
  }

  if (job->call != nullptr) {
    fl_method_call_respond_success(job->call, result_value, nullptr);
  }

  auto* host = job->host;
  if (host != nullptr) {
    auto& active = host->active_jobs;
    active.erase(std::remove(active.begin(), active.end(), job), active.end());
    auto& queued = host->queued_jobs;
    queued.erase(std::remove(queued.begin(), queued.end(), job), queued.end());
    job->host = nullptr;
  }

  if (job->offscreen_window != nullptr) {
    GtkWidget* window = job->offscreen_window;
    job->offscreen_window = nullptr;
    job->webview = nullptr;
    gtk_widget_destroy(window);
  }
  if (host != nullptr) StartQueuedSnapshots(host);
}

void OnSnapshotReady(GObject* source_object,
                     GAsyncResult* result,
                     gpointer user_data) {
  std::unique_ptr<std::shared_ptr<SnapshotJob>> holder(
      static_cast<std::shared_ptr<SnapshotJob>*>(user_data));
  std::shared_ptr<SnapshotJob> job = *holder;
  if (job == nullptr || job->api == nullptr) {
    return;
  }

  g_autoptr(GError) error = nullptr;
  cairo_surface_t* surface =
      job->api->web_view_get_snapshot_finish(source_object, result, &error);
  if (job->finished) {
    if (surface != nullptr) {
      cairo_surface_destroy(surface);
    }
    return;
  }
  if (surface == nullptr || g_get_monotonic_time() >= job->deadline) {
    if (surface != nullptr) cairo_surface_destroy(surface);
    CompleteSnapshotJob(job, nullptr);
    return;
  }

  std::vector<uint8_t> png_bytes;
  const cairo_status_t status =
      cairo_surface_write_to_png_stream(surface, WritePngChunk, &png_bytes);
  cairo_surface_destroy(surface);
  if (status != CAIRO_STATUS_SUCCESS || png_bytes.empty() ||
      g_get_monotonic_time() >= job->deadline) {
    CompleteSnapshotJob(job, nullptr);
    return;
  }

  g_autoptr(FlValue) bytes =
      fl_value_new_uint8_list(png_bytes.data(), png_bytes.size());
  CompleteSnapshotJob(job, bytes);
}

void DeleteJobHolder(gpointer data) {
  delete static_cast<std::shared_ptr<SnapshotJob>*>(data);
}

gboolean OnSnapshotSettleTimeout(gpointer user_data) {
  auto* holder = static_cast<std::shared_ptr<SnapshotJob>*>(user_data);
  std::shared_ptr<SnapshotJob> job = *holder;

  if (job == nullptr) {
    return G_SOURCE_REMOVE;
  }
  job->settle_id = 0;
  if (job->finished || job->snapshot_started || job->webview == nullptr ||
      job->api == nullptr) {
    return G_SOURCE_REMOVE;
  }

  job->snapshot_started = true;
  auto* callback_holder = new std::shared_ptr<SnapshotJob>(job);
  job->api->web_view_get_snapshot(
      job->webview, kWebKitSnapshotRegionVisible, kWebKitSnapshotOptionsNone,
      job->cancellable, OnSnapshotReady, callback_holder);
  return G_SOURCE_REMOVE;
}

gboolean OnSnapshotDeadlineTimeout(gpointer user_data) {
  auto* holder = static_cast<std::shared_ptr<SnapshotJob>*>(user_data);
  std::shared_ptr<SnapshotJob> job = *holder;

  if (job == nullptr) {
    return G_SOURCE_REMOVE;
  }
  job->timeout_id = 0;
  CompleteSnapshotJob(job, nullptr);
  return G_SOURCE_REMOVE;
}

void OnSnapshotLoadChanged(void*, int load_event, gpointer user_data) {
  auto* raw_job = static_cast<SnapshotJob*>(user_data);
  if (raw_job == nullptr || raw_job->finished || raw_job->host == nullptr) {
    return;
  }
  if (load_event != kWebKitLoadFinished) {
    return;
  }
  if (raw_job->snapshot_started || raw_job->settle_id != 0) {
    return;
  }

  std::shared_ptr<SnapshotJob> job;
  for (const auto& candidate : raw_job->host->active_jobs) {
    if (candidate.get() == raw_job) {
      job = candidate;
      break;
    }
  }
  if (job == nullptr) {
    return;
  }

  auto* settle_holder = new std::shared_ptr<SnapshotJob>(job);
  job->settle_id = g_timeout_add_full(
      G_PRIORITY_DEFAULT, kSnapshotSettleDelayMs, OnSnapshotSettleTimeout,
      settle_holder, DeleteJobHolder);
}

gboolean OnSnapshotLoadFailed(void*,
                              int,
                              gchar*,
                              GError*,
                              gpointer user_data) {
  auto* raw_job = static_cast<SnapshotJob*>(user_data);
  if (raw_job == nullptr || raw_job->finished || raw_job->host == nullptr) {
    return TRUE;
  }
  std::shared_ptr<SnapshotJob> job;
  for (const auto& candidate : raw_job->host->active_jobs) {
    if (candidate.get() == raw_job) {
      job = candidate;
      break;
    }
  }
  if (job != nullptr) {
    CompleteSnapshotJob(job, nullptr);
  }
  return TRUE;
}

void HandleOpenInteractive(VisualWebViewHost* host,
                           FlMethodCall* call,
                           FlValue* args) {
  const WebKitApi& api = GetWebKitApi();
  if (!api.available) {
    g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
    fl_method_call_respond_success(call, result, nullptr);
    return;
  }

  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    fl_method_call_respond_error(call, "invalid-args",
                                 "Expected argument map for openInteractive.",
                                 nullptr, nullptr);
    return;
  }

  const char* html = ReadOptionalString(args, "html");
  if (html == nullptr) {
    fl_method_call_respond_error(call, "invalid-args",
                                 "Missing html string for openInteractive.",
                                 nullptr, nullptr);
    return;
  }

  if (!host->filter_attempted || host->filter_loading) {
    if (host->pending_interactive != nullptr) {
      g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
      fl_method_call_respond_success(host->pending_interactive, result, nullptr);
      g_clear_object(&host->pending_interactive);
    }
    host->pending_interactive = FL_METHOD_CALL(g_object_ref(call));
    EnsureContentFilter(host, api);
    return;
  }

  const char* raw_title = ReadOptionalString(args, "title");
  const char* title =
      (raw_title != nullptr && *raw_title != '\0') ? raw_title : kDefaultTitle;
  const int width =
      ReadClampedInt(args, "width", kDefaultInteractiveWidth, 320, 2560);
  const int height =
      ReadClampedInt(args, "height", kDefaultInteractiveHeight, 240, 1600);

  std::string bg_hex;
  GdkRGBA bg_rgba = {0.0, 0.0, 0.0, 1.0};
  const bool has_bg = ParseBackgroundColor(args, &bg_hex, &bg_rgba);

  void* context = EnsureEphemeralContext(host, api);
  if (context == nullptr || host->content_filter == nullptr) {
    g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
    fl_method_call_respond_success(call, result, nullptr);
    return;
  }

  CloseInteractiveWindow(host);
  {
    GtkWindow* window = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
    gtk_window_set_resizable(window, TRUE);
    gtk_window_set_default_size(window, width, height);
    gtk_window_set_position(window, GTK_WIN_POS_CENTER_ON_PARENT);
    if (host->parent != nullptr) {
      gtk_window_set_transient_for(window, host->parent);
    }

    GtkWidget* webview = CreateSandboxedWebView(
        api, context, host->content_filter,
        ReadBool(args, "enableJavascript", true));
    if (webview == nullptr) {
      gtk_widget_destroy(GTK_WIDGET(window));
      g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
      fl_method_call_respond_success(call, result, nullptr);
      return;
    }

    gtk_container_add(GTK_CONTAINER(window), webview);
    host->interactive_window = window;
    host->interactive_webview = webview;

    g_signal_connect(
        window, "destroy",
        G_CALLBACK(+[](GtkWidget*, gpointer data) {
          auto* self = static_cast<VisualWebViewHost*>(data);
          if (self->interactive_watchdog != 0) {
            g_source_remove(self->interactive_watchdog);
            self->interactive_watchdog = 0;
          }
          self->interactive_window = nullptr;
          self->interactive_webview = nullptr;
          g_clear_object(&self->interactive_css);
        }),
        host);
  }

  gtk_window_set_title(host->interactive_window, title);
  if (!gtk_widget_get_visible(GTK_WIDGET(host->interactive_window))) {
    gtk_window_resize(host->interactive_window, width, height);
  }
  if (has_bg) {
    ApplyInteractiveWindowBackground(host, bg_hex);
    api.web_view_set_background_color(host->interactive_webview, &bg_rgba);
  }

  LoadAppDocument(api, host->interactive_webview, html);
  gtk_widget_show_all(GTK_WIDGET(host->interactive_window));
  gtk_window_present(host->interactive_window);
  g_object_set_data_full(
      G_OBJECT(host->interactive_webview), kInteractiveHeartbeat,
      new InteractiveHeartbeat, +[](gpointer data) {
        delete static_cast<InteractiveHeartbeat*>(data);
      });
  CheckInteractiveHeartbeat(host);
  host->interactive_watchdog =
      g_timeout_add(250, CheckInteractiveHeartbeat, host);

  g_autoptr(FlValue) result = fl_value_new_bool(TRUE);
  fl_method_call_respond_success(call, result, nullptr);
}

void StartSnapshot(VisualWebViewHost* host,
                   const std::shared_ptr<SnapshotJob>& job) {
  const WebKitApi& api = *job->api;
  FlValue* args = fl_method_call_get_args(job->call);
  const char* html = ReadOptionalString(args, "html");
  const int width =
      ReadClampedInt(args, "width", kDefaultSnapshotWidth, 64, 2048);
  const int height =
      ReadClampedInt(args, "height", kDefaultSnapshotHeight, 64, 2048);

  GdkRGBA bg_rgba = {0.0, 0.0, 0.0, 1.0};
  const bool has_bg = ParseBackgroundColor(args, nullptr, &bg_rgba);

  void* context = EnsureEphemeralContext(host, api);
  GtkWidget* webview = context == nullptr ? nullptr : CreateSandboxedWebView(
      api, context, host->content_filter, ReadBool(args, "enableJavascript", false));
  if (webview == nullptr) {
    CompleteSnapshotJob(job, nullptr);
    return;
  }
  GtkWidget* offscreen = gtk_offscreen_window_new();

  gtk_widget_set_size_request(offscreen, width, height);
  gtk_window_set_default_size(GTK_WINDOW(offscreen), width, height);
  gtk_widget_set_size_request(webview, width, height);
  if (has_bg) {
    api.web_view_set_background_color(webview, &bg_rgba);
  }
  gtk_container_add(GTK_CONTAINER(offscreen), webview);

  job->cancellable = g_cancellable_new();
  job->offscreen_window = offscreen;
  job->webview = webview;

  job->load_changed_handler = g_signal_connect(
      webview, "load-changed", G_CALLBACK(OnSnapshotLoadChanged), job.get());
  job->load_failed_handler = g_signal_connect(
      webview, "load-failed", G_CALLBACK(OnSnapshotLoadFailed), job.get());

  gtk_widget_show_all(offscreen);
  LoadAppDocument(api, webview, html);
}

void StartQueuedSnapshots(VisualWebViewHost* host) {
  while (!host->shutting_down && !host->filter_loading &&
         host->active_jobs.size() < kMaxActiveSnapshots &&
         !host->queued_jobs.empty()) {
    auto job = host->queued_jobs.front();
    host->queued_jobs.pop_front();
    if (host->content_filter == nullptr ||
        g_get_monotonic_time() >= job->deadline) {
      CompleteSnapshotJob(job, nullptr);
      continue;
    }
    host->active_jobs.push_back(job);
    StartSnapshot(host, job);
  }
}

void HandleRenderSnapshot(VisualWebViewHost* host,
                          FlMethodCall* call,
                          FlValue* args) {
  const WebKitApi& api = GetWebKitApi();
  if (!api.available) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    fl_method_call_respond_error(call, "invalid-args",
                                 "Expected argument map for renderSnapshot.",
                                 nullptr, nullptr);
    return;
  }

  const char* html = ReadOptionalString(args, "html");
  if (html == nullptr) {
    fl_method_call_respond_error(call, "invalid-args",
                                 "Missing html string for renderSnapshot.",
                                 nullptr, nullptr);
    return;
  }

  auto job = std::make_shared<SnapshotJob>();
  job->host = host;
  job->api = &api;
  job->call = FL_METHOD_CALL(g_object_ref(call));
  job->deadline = g_get_monotonic_time() + kRenderDeadlineMs * 1000;
  job->timeout_id = g_timeout_add_full(
      G_PRIORITY_DEFAULT, kRenderDeadlineMs, OnSnapshotDeadlineTimeout,
      new std::shared_ptr<SnapshotJob>(job), DeleteJobHolder);

  if (host->queued_jobs.size() == kMaxQueuedSnapshots) {
    auto stale = host->queued_jobs.front();
    CompleteSnapshotJob(stale, nullptr);
  }
  host->queued_jobs.push_back(job);
  EnsureContentFilter(host, api);
  StartQueuedSnapshots(host);
}

void HandleMethodCall(FlMethodChannel*,
                      FlMethodCall* call,
                      gpointer user_data) {
  auto* host = static_cast<VisualWebViewHost*>(user_data);
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);

  if (g_strcmp0(method, "isAvailable") == 0) {
    const WebKitApi& api = GetWebKitApi();
    g_autoptr(FlValue) result = fl_value_new_bool(api.handle != nullptr);
    fl_method_call_respond_success(call, result, nullptr);
  } else if (g_strcmp0(method, "openInteractive") == 0) {
    HandleOpenInteractive(host, call, args);
  } else if (g_strcmp0(method, "closeInteractive") == 0) {
    if (host->pending_interactive != nullptr) {
      g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
      fl_method_call_respond_success(host->pending_interactive, result, nullptr);
      g_clear_object(&host->pending_interactive);
    }
    CloseInteractiveWindow(host);
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else if (g_strcmp0(method, "renderSnapshot") == 0) {
    HandleRenderSnapshot(host, call, args);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

}  // namespace

VisualWebViewHost* visual_webview_new(GtkWindow* parent,
                                      FlBinaryMessenger* messenger) {
  auto* host = new VisualWebViewHost{};
  host->parent = parent;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  host->channel =
      fl_method_channel_new(messenger, kChannel, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(host->channel, HandleMethodCall,
                                            host, nullptr);
  return host;
}

void visual_webview_free(VisualWebViewHost* host) {
  if (host == nullptr) {
    return;
  }

  if (host->channel != nullptr) {
    fl_method_channel_set_method_call_handler(host->channel, nullptr, nullptr,
                                              nullptr);
  }

  host->shutting_down = true;
  *host->lifetime = nullptr;
  if (host->pending_interactive != nullptr) {
    g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
    fl_method_call_respond_success(host->pending_interactive, result, nullptr);
    g_clear_object(&host->pending_interactive);
  }

  auto active = host->active_jobs;
  auto queued = host->queued_jobs;
  for (const auto& job : active) CompleteSnapshotJob(job, nullptr);
  for (const auto& job : queued) CompleteSnapshotJob(job, nullptr);

  CloseInteractiveWindow(host);
  if (host->content_filter != nullptr) {
    GetWebKitApi().filter_unref(host->content_filter);
  }

  if (host->web_context != nullptr) {
    g_object_unref(host->web_context);
    host->web_context = nullptr;
  }

  g_clear_object(&host->channel);
  delete host;
}

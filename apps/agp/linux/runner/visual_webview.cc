#include "visual_webview.h"

#include <cairo.h>
#include <dlfcn.h>
#include <gtk/gtk.h>

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstring>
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
constexpr guint kSnapshotDeadlineMs = 4000;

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
  using UriRequestSetUriFn = void (*)(void*, const gchar*);
  using WebViewGetUriFn = const gchar* (*)(void*);
  using WebViewStopLoadingFn = void (*)(void*);
  using GetTypeFn = GType (*)();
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
  WebViewNewWithContextFn web_view_new_with_context = nullptr;
  WebViewGetSettingsFn web_view_get_settings = nullptr;
  SettingsSetBoolFn settings_set_enable_javascript = nullptr;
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
  WebViewGetUriFn web_view_get_uri = nullptr;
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
  UriRequestSetUriFn uri_request_set_uri = nullptr;
  SettingsSetBoolFn settings_set_javascript_can_open_windows_automatically =
      nullptr;
  SettingsSetBoolFn settings_set_enable_dns_prefetching = nullptr;
  SettingsSetBoolFn settings_set_enable_hyperlink_auditing = nullptr;
  SettingsSetBoolFn settings_set_enable_html5_database = nullptr;
  SettingsSetBoolFn settings_set_enable_html5_local_storage = nullptr;
  SettingsSetBoolFn settings_set_enable_offline_web_application_cache = nullptr;
  SettingsSetBoolFn settings_set_enable_media = nullptr;
  SettingsSetBoolFn settings_set_enable_media_stream = nullptr;
  GetTypeFn navigation_policy_decision_get_type = nullptr;
  GetTypeFn response_policy_decision_get_type = nullptr;
  ResponseDecisionGetRequestFn response_policy_decision_get_request = nullptr;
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
  ok &= LoadSymbol(api.handle, "webkit_web_view_get_uri",
                   &api.web_view_get_uri);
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
  LoadSymbol(api.handle, "webkit_uri_request_set_uri",
             &api.uri_request_set_uri);
  LoadSymbol(api.handle,
             "webkit_settings_set_javascript_can_open_windows_automatically",
             &api.settings_set_javascript_can_open_windows_automatically);
  LoadSymbol(api.handle, "webkit_settings_set_enable_dns_prefetching",
             &api.settings_set_enable_dns_prefetching);
  LoadSymbol(api.handle, "webkit_settings_set_enable_hyperlink_auditing",
             &api.settings_set_enable_hyperlink_auditing);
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
  LoadSymbol(api.handle, "webkit_navigation_policy_decision_get_type",
             &api.navigation_policy_decision_get_type);
  LoadSymbol(api.handle, "webkit_response_policy_decision_get_type",
             &api.response_policy_decision_get_type);
  LoadSymbol(api.handle, "webkit_response_policy_decision_get_request",
             &api.response_policy_decision_get_request);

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

bool IsAllowedSubresourceUri(const gchar* uri) {
  if (IsAllowedSandboxUri(uri)) {
    return true;
  }
  if (uri == nullptr) {
    return false;
  }
  return g_ascii_strncasecmp(uri, "data:", 5) == 0;
}

void OnResourceLoadStarted(void* /*web_view*/,
                           void* /*resource*/,
                           void* request,
                           gpointer user_data) {
  const auto* api = static_cast<const WebKitApi*>(user_data);
  if (api == nullptr || request == nullptr) {
    return;
  }
  const gchar* uri = api->uri_request_get_uri(request);
  if (!IsAllowedSubresourceUri(uri) && api->uri_request_set_uri != nullptr) {
    // Defense-in-depth: rewrite any external/file subresource request so it
    // cannot target remote hosts or local files even if CSP were bypassed.
    api->uri_request_set_uri(request, kAllowedBaseUri);
  }
}

gboolean OnDecidePolicy(void* web_view,
                        void* decision,
                        int decision_type,
                        gpointer user_data) {
  const auto* api = static_cast<const WebKitApi*>(user_data);
  if (api == nullptr || decision == nullptr) {
    return FALSE;
  }

  if (decision_type == kWebKitPolicyDecisionNavigationAction) {
    if (api->navigation_policy_decision_get_type == nullptr ||
        G_TYPE_CHECK_INSTANCE_TYPE(
            decision, api->navigation_policy_decision_get_type())) {
      void* action =
          api->navigation_policy_decision_get_navigation_action(decision);
      void* request =
          action != nullptr ? api->navigation_action_get_request(action)
                            : nullptr;
      const gchar* uri =
          request != nullptr ? api->uri_request_get_uri(request) : nullptr;
      if (IsAllowedSandboxUri(uri)) {
        api->policy_decision_use(decision);
        return TRUE;
      }
    }
    api->policy_decision_ignore(decision);
    return TRUE;
  }

  if (decision_type == kWebKitPolicyDecisionResponse) {
    const gchar* uri = nullptr;
    if (api->response_policy_decision_get_request != nullptr &&
        (api->response_policy_decision_get_type == nullptr ||
         G_TYPE_CHECK_INSTANCE_TYPE(
             decision, api->response_policy_decision_get_type()))) {
      void* request = api->response_policy_decision_get_request(decision);
      if (request != nullptr) {
        uri = api->uri_request_get_uri(request);
      }
    } else if (web_view != nullptr) {
      uri = api->web_view_get_uri(web_view);
    }
    if (IsAllowedSandboxUri(uri)) {
      api->policy_decision_use(decision);
    } else {
      api->policy_decision_ignore(decision);
    }
    return TRUE;
  }

  // Reject NEW_WINDOW_ACTION and any unknown decision types.
  api->policy_decision_ignore(decision);
  return TRUE;
}

GtkWidget* OnCreateWebView(void*, void*, gpointer) {
  // Never allow window.open() / target="_blank" popup windows.
  return nullptr;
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
                                  bool enable_js) {
  GtkWidget* webview = api.web_view_new_with_context(context);
  if (webview == nullptr) {
    return nullptr;
  }

  void* settings = api.web_view_get_settings(webview);
  if (settings != nullptr) {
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
    if (api.settings_set_enable_hyperlink_auditing != nullptr) {
      api.settings_set_enable_hyperlink_auditing(settings, FALSE);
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
  g_signal_connect(webview, "resource-load-started",
                   G_CALLBACK(OnResourceLoadStarted),
                   const_cast<WebKitApi*>(&api));
  g_signal_connect(webview, "create", G_CALLBACK(OnCreateWebView), nullptr);
  return webview;
}

struct SnapshotJob {
  VisualWebViewHost* host = nullptr;
  const WebKitApi* api = nullptr;
  FlMethodCall* call = nullptr;
  GCancellable* cancellable = nullptr;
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
  GtkWindow* interactive_window = nullptr;
  GtkWidget* interactive_webview = nullptr;
  GtkCssProvider* interactive_css = nullptr;
  std::vector<std::shared_ptr<SnapshotJob>> active_jobs;
};

namespace {

void* EnsureEphemeralContext(VisualWebViewHost* host, const WebKitApi& api) {
  if (host->web_context == nullptr) {
    host->web_context = api.web_context_new_ephemeral();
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

void HideInteractiveWindow(VisualWebViewHost* host) {
  if (host->interactive_window == nullptr) {
    return;
  }
  const WebKitApi& api = GetWebKitApi();
  if (host->interactive_webview != nullptr && api.available) {
    api.web_view_stop_loading(host->interactive_webview);
    api.web_view_load_html(host->interactive_webview, "", kAllowedBaseUri);
  }
  gtk_widget_hide(GTK_WIDGET(host->interactive_window));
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

  if (job->host != nullptr) {
    auto& jobs = job->host->active_jobs;
    jobs.erase(std::remove(jobs.begin(), jobs.end(), job), jobs.end());
    job->host = nullptr;
  }

  if (job->offscreen_window != nullptr) {
    GtkWidget* window = job->offscreen_window;
    job->offscreen_window = nullptr;
    job->webview = nullptr;
    gtk_widget_destroy(window);
  }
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
  if (surface == nullptr) {
    CompleteSnapshotJob(job, nullptr);
    return;
  }

  std::vector<uint8_t> png_bytes;
  const cairo_status_t status =
      cairo_surface_write_to_png_stream(surface, WritePngChunk, &png_bytes);
  cairo_surface_destroy(surface);
  if (status != CAIRO_STATUS_SUCCESS || png_bytes.empty()) {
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
  if (context == nullptr) {
    g_autoptr(FlValue) result = fl_value_new_bool(FALSE);
    fl_method_call_respond_success(call, result, nullptr);
    return;
  }

  if (host->interactive_window == nullptr) {
    GtkWindow* window = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
    gtk_window_set_resizable(window, TRUE);
    gtk_window_set_default_size(window, width, height);
    gtk_window_set_position(window, GTK_WIN_POS_CENTER_ON_PARENT);
    if (host->parent != nullptr) {
      gtk_window_set_transient_for(window, host->parent);
    }

    GtkWidget* webview =
        CreateSandboxedWebView(api, context, /*enable_js=*/true);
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
        window, "delete-event",
        G_CALLBACK(+[](GtkWidget*, GdkEvent*, gpointer data) -> gboolean {
          auto* self = static_cast<VisualWebViewHost*>(data);
          HideInteractiveWindow(self);
          return TRUE;
        }),
        host);

    g_signal_connect(
        window, "destroy",
        G_CALLBACK(+[](GtkWidget*, gpointer data) {
          auto* self = static_cast<VisualWebViewHost*>(data);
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

  api.web_view_load_html(host->interactive_webview, html, kAllowedBaseUri);
  gtk_widget_show_all(GTK_WIDGET(host->interactive_window));
  gtk_window_present(host->interactive_window);

  g_autoptr(FlValue) result = fl_value_new_bool(TRUE);
  fl_method_call_respond_success(call, result, nullptr);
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

  const int width =
      ReadClampedInt(args, "width", kDefaultSnapshotWidth, 64, 2048);
  const int height =
      ReadClampedInt(args, "height", kDefaultSnapshotHeight, 64, 2048);

  GdkRGBA bg_rgba = {0.0, 0.0, 0.0, 1.0};
  const bool has_bg = ParseBackgroundColor(args, nullptr, &bg_rgba);

  void* context = EnsureEphemeralContext(host, api);
  if (context == nullptr) {
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  GtkWidget* offscreen = gtk_offscreen_window_new();
  // Defense-in-depth: inline snapshots never execute JavaScript.
  GtkWidget* webview = CreateSandboxedWebView(api, context, /*enable_js=*/false);
  if (offscreen == nullptr || webview == nullptr) {
    if (offscreen != nullptr) {
      gtk_widget_destroy(offscreen);
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }

  gtk_widget_set_size_request(offscreen, width, height);
  gtk_window_set_default_size(GTK_WINDOW(offscreen), width, height);
  gtk_widget_set_size_request(webview, width, height);
  if (has_bg) {
    api.web_view_set_background_color(webview, &bg_rgba);
  }
  gtk_container_add(GTK_CONTAINER(offscreen), webview);

  auto job = std::make_shared<SnapshotJob>();
  job->host = host;
  job->api = &api;
  job->call = FL_METHOD_CALL(g_object_ref(call));
  job->cancellable = g_cancellable_new();
  job->offscreen_window = offscreen;
  job->webview = webview;
  host->active_jobs.push_back(job);

  job->load_changed_handler = g_signal_connect(
      webview, "load-changed", G_CALLBACK(OnSnapshotLoadChanged), job.get());
  job->load_failed_handler = g_signal_connect(
      webview, "load-failed", G_CALLBACK(OnSnapshotLoadFailed), job.get());

  auto* deadline_holder = new std::shared_ptr<SnapshotJob>(job);
  job->timeout_id = g_timeout_add_full(
      G_PRIORITY_DEFAULT, kSnapshotDeadlineMs, OnSnapshotDeadlineTimeout,
      deadline_holder, DeleteJobHolder);

  gtk_widget_show_all(offscreen);
  api.web_view_load_html(webview, html, kAllowedBaseUri);
}

void HandleMethodCall(FlMethodChannel*,
                      FlMethodCall* call,
                      gpointer user_data) {
  auto* host = static_cast<VisualWebViewHost*>(user_data);
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);

  if (g_strcmp0(method, "isAvailable") == 0) {
    const WebKitApi& api = GetWebKitApi();
    g_autoptr(FlValue) result = fl_value_new_bool(api.available ? TRUE : FALSE);
    fl_method_call_respond_success(call, result, nullptr);
  } else if (g_strcmp0(method, "openInteractive") == 0) {
    HandleOpenInteractive(host, call, args);
  } else if (g_strcmp0(method, "closeInteractive") == 0) {
    HideInteractiveWindow(host);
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

  auto pending = host->active_jobs;
  for (const auto& job : pending) {
    CompleteSnapshotJob(job, nullptr);
  }
  host->active_jobs.clear();

  if (host->interactive_window != nullptr) {
    GtkWindow* window = host->interactive_window;
    host->interactive_window = nullptr;
    host->interactive_webview = nullptr;
    gtk_widget_destroy(GTK_WIDGET(window));
  }
  g_clear_object(&host->interactive_css);

  if (host->web_context != nullptr) {
    g_object_unref(host->web_context);
    host->web_context = nullptr;
  }

  g_clear_object(&host->channel);
  delete host;
}

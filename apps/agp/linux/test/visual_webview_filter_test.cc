// Standalone GTK test of the runner's filter and file chooser signal.
#include "../runner/visual_webview.cc"

namespace {

struct Load {
  GMainLoop* loop;
  bool finished = false;
  bool has_title = false;
  const char* expected_title;
};

int ObserveImageLoad(const WebKitApi& api,
                     GtkWidget* webview,
                     const std::string& url,
                     int* connections,
                     const char* expected_title = "Fixture") {
  g_autoptr(GMainLoop) loop = g_main_loop_new(nullptr, FALSE);
  Load load{loop, false, false, expected_title};
  auto* window = gtk_offscreen_window_new();
  gtk_container_add(GTK_CONTAINER(window), webview);
  g_signal_connect(
      webview, "notify::title",
      G_CALLBACK(+[](GObject* view, GParamSpec*, gpointer data) {
        auto* load = static_cast<Load*>(data);
        g_autofree gchar* title = nullptr;
        g_object_get(view, "title", &title, nullptr);
        load->has_title = g_strcmp0(title, load->expected_title) == 0;
        if (load->finished && load->has_title) g_main_loop_quit(load->loop);
      }),
      &load);
  g_signal_connect(
      webview, "load-changed",
      G_CALLBACK(+[](void*, int event, gpointer data) {
        auto* load = static_cast<Load*>(data);
        if (event == kWebKitLoadFinished) {
          load->finished = true;
          if (load->has_title) g_main_loop_quit(load->loop);
        }
      }),
      &load);

  // Deliberately omit CSP to exercise the native filter independently.
  const std::string html = "<title>Fixture</title><img src=\"" + url +
      "\"><script>document.title = 'Interactive fixture';</script>";
  *connections = 0;
  gtk_widget_show_all(window);
  LoadAppDocument(api, webview, html.c_str());
  const guint timeout = g_timeout_add(
      15000,
      +[](gpointer data) -> gboolean {
        g_main_loop_quit(static_cast<GMainLoop*>(data));
        return G_SOURCE_CONTINUE;
      },
      loop);
  g_main_loop_run(loop);
  g_source_remove(timeout);
  gtk_widget_destroy(window);
  g_test_message("Expected title '%s', load finished %d, HTTP connections %d",
                 expected_title, load.finished, *connections);
  g_assert_true(load.finished);
  g_assert_true(load.has_title);
  return *connections;
}

void TestVisualContentFilter() {
  const auto& api = GetWebKitApi();
  g_assert_true(api.available);

  // Use a real loopback server and an unfiltered positive control. Create the
  // context without AGP's proxy so a missing filter would reach the server.
  g_autoptr(GSocketService) server = g_socket_service_new();
  g_autoptr(GError) error = nullptr;
  g_autoptr(GInetAddress) loopback =
      g_inet_address_new_loopback(G_SOCKET_FAMILY_IPV4);
  g_autoptr(GSocketAddress) address = g_inet_socket_address_new(loopback, 0);
  g_autoptr(GSocketAddress) bound = nullptr;
  g_socket_listener_add_address(G_SOCKET_LISTENER(server), address,
                                G_SOCKET_TYPE_STREAM, G_SOCKET_PROTOCOL_TCP,
                                nullptr, &bound, &error);
  g_assert_no_error(error);
  g_assert_nonnull(bound);
  const guint16 port = g_inet_socket_address_get_port(G_INET_SOCKET_ADDRESS(bound));
  int connections = 0;
  g_signal_connect(
      server, "incoming",
      G_CALLBACK(+[](GSocketService*, GSocketConnection* connection,
                     GObject*, gpointer data) -> gboolean {
        ++*static_cast<int*>(data);
        constexpr char response[] =
            "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n";
        auto* output = g_io_stream_get_output_stream(G_IO_STREAM(connection));
        g_output_stream_write_all(output, response, sizeof(response) - 1,
                                  nullptr, nullptr, nullptr);
        return TRUE;
      }),
      &connections);
  g_socket_service_start(server);
  const std::string url =
      "http://127.0.0.1:" + std::to_string(port) + "/fixture.png";

  g_autoptr(GObject) context = G_OBJECT(api.web_context_new_ephemeral());
  api.web_context_set_sandbox_enabled(context, TRUE);
  g_assert_true(api.web_context_get_sandbox_enabled(context));
  g_assert_cmpint(ObserveImageLoad(api, api.web_view_new_with_context(context),
                                  url, &connections, "Interactive fixture"), >, 0);

  g_autoptr(GMainLoop) loop = g_main_loop_new(nullptr, FALSE);
  struct FilterResult {
    GMainLoop* loop;
    void* filter = nullptr;
    bool finished = false;
  } result{loop};
  CompileContentFilter(
      api,
      +[](GObject* store, GAsyncResult* callback_result, gpointer data) {
        auto* result = static_cast<FilterResult*>(data);
        result->filter = FinishContentFilter(GetWebKitApi(), store,
                                            callback_result);
        result->finished = true;
        g_main_loop_quit(result->loop);
      },
      &result);
  if (!result.finished) g_main_loop_run(loop);
  g_assert_nonnull(result.filter);

  GtkWidget* hardened =
      CreateSandboxedWebView(api, context, result.filter, false);
  g_assert_nonnull(hardened);
  gboolean javascript = TRUE;
  gboolean webrtc = TRUE;
  g_object_get(api.web_view_get_settings(hardened), "enable-javascript",
               &javascript, "enable-webrtc", &webrtc, nullptr);
  g_assert_false(javascript);
  g_assert_false(webrtc);

  gboolean chooser_handled = FALSE;
  g_signal_emit_by_name(hardened, "run-file-chooser", nullptr, &chooser_handled);
  g_assert_true(chooser_handled);
  g_assert_cmpint(ObserveImageLoad(api, hardened, url, &connections), ==, 0);

  GtkWidget* interactive =
      CreateSandboxedWebView(api, context, result.filter, true);
  g_assert_nonnull(interactive);
  g_assert_cmpint(ObserveImageLoad(api, interactive, url, &connections,
                                  "Interactive fixture"), ==, 0);
  g_test_message("The filtered view made no HTTP connections with JavaScript off or on.");
  api.filter_unref(result.filter);
}

}  // namespace

int main(int argc, char** argv) {
  gtk_test_init(&argc, &argv, nullptr);
  g_test_add_func("/visual-webview/offline-and-file-chooser",
                  TestVisualContentFilter);
  return g_test_run();
}

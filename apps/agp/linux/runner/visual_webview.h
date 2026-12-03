#ifndef AGP_VISUAL_WEBVIEW_H_
#define AGP_VISUAL_WEBVIEW_H_

#include <flutter_linux/flutter_linux.h>

struct VisualWebViewHost;

VisualWebViewHost* visual_webview_new(GtkWindow* parent,
                                      FlBinaryMessenger* messenger);
void visual_webview_free(VisualWebViewHost* host);

#endif  // AGP_VISUAL_WEBVIEW_H_

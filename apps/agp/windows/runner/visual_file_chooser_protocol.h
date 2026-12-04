#ifndef AGP_VISUAL_FILE_CHOOSER_PROTOCOL_H_
#define AGP_VISUAL_FILE_CHOOSER_PROTOCOL_H_

#include <functional>

namespace agp {

// Keep both calls on the caller's Page session. Page.enable registers the
// Chromium observer that honors the interception flag.
template <typename Send>
void InterceptVisualFileChooser(Send send, std::function<void(bool)> complete) {
  send(L"Page.enable", L"{}", [send, complete](bool enabled) {
    if (!enabled) {
      complete(false);
      return;
    }
    send(L"Page.setInterceptFileChooserDialog", LR"({"enabled":true})",
         complete);
  });
}

}  // namespace agp

#endif  // AGP_VISUAL_FILE_CHOOSER_PROTOCOL_H_

#ifndef YARI_AUDIO_CAPTURE_PLUGIN_H_
#define YARI_AUDIO_CAPTURE_PLUGIN_H_
#include <flutter/binary_messenger.h>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>
#include <map>
#include <memory>
#include "audio_capture.h"

class AudioCapturePlugin {
 public:
  explicit AudioCapturePlugin(flutter::BinaryMessenger* messenger);
 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::map<int64_t, std::unique_ptr<yari::AudioRecorder>> recordings_;
  std::unique_ptr<yari::DiagnosticRender> diagnostic_;
  int64_t next_ = 0;
};
#endif

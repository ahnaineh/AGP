#include "audio_capture_plugin.h"
#include <flutter/standard_method_codec.h>
#include <algorithm>

using flutter::EncodableValue;
using flutter::EncodableMap;
using flutter::EncodableList;

AudioCapturePlugin::AudioCapturePlugin(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "dev.yari/audio_capture", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    try {
      if (call.method_name() == "diagnosticStart") {
        if (!recordings_.empty()) { result->Error("busy", "Stop capture first."); return; }
        diagnostic_ = std::make_unique<yari::DiagnosticRender>();
        result->Success(EncodableValue(yari::DiagnosticTarget().id)); return;
      }
      if (call.method_name() == "diagnosticStop") {
        diagnostic_.reset(); result->Success(); return;
      }
      if (call.method_name() == "discover") {
        EncodableList targets;
        for (const auto& target : yari::DiscoverAudioTargets()) {
          targets.emplace_back(EncodableMap{
            {EncodableValue("id"), EncodableValue(target.id)},
            {EncodableValue("label"), EncodableValue(target.label)},
            {EncodableValue("application"), EncodableValue(target.application)},
            {EncodableValue("kind"), EncodableValue(target.microphone ? "microphone" : "playbackStream")},
          });
        }
        result->Success(EncodableValue(EncodableMap{
          {EncodableValue("processLoopback"), EncodableValue(yari::ProcessLoopbackSupported())},
          {EncodableValue("targets"), EncodableValue(targets)},
        }));
        return;
      }
      if (call.method_name() == "start") {
        const auto* id = std::get_if<std::string>(call.arguments());
        if (!id || recordings_.size() >= 2) { result->Error("routeUnverified", "Review audio routes."); return; }
        auto targets = yari::DiscoverAudioTargets();
        if (diagnostic_) targets.push_back(yari::DiagnosticTarget());
        auto selected = std::find_if(targets.begin(), targets.end(), [&](const auto& t) { return t.id == *id; });
        if (selected == targets.end()) { result->Error("targetUnavailable", "Selected route disappeared."); return; }
        auto handle = ++next_;
        recordings_[handle] = std::make_unique<yari::AudioRecorder>(*selected);
        result->Success(EncodableValue(handle)); return;
      }
      const auto* argument = call.arguments();
      int64_t handle = 0;
      if (argument) {
        if (auto v = std::get_if<int64_t>(argument)) handle = *v;
        else if (auto v32 = std::get_if<int32_t>(argument)) handle = *v32;
      }
      auto recording = recordings_.find(handle);
      if (recording == recordings_.end()) { result->Error("targetUnavailable", "Recording is unavailable."); return; }
      if (call.method_name() == "stop") { recording->second->Stop(); result->Success(); return; }
      if (call.method_name() == "release") { recordings_.erase(recording); result->Success(); return; }
      if (call.method_name() == "drain") {
        auto batch = recording->second->Drain();
        EncodableList packets;
        for (auto& packet : batch.packets) packets.emplace_back(EncodableMap{
          {EncodableValue("pcm"), EncodableValue(std::move(packet.pcm))},
          {EncodableValue("qpc"), EncodableValue(static_cast<int64_t>(packet.qpc))},
          {EncodableValue("position"), EncodableValue(static_cast<int64_t>(packet.position))},
          {EncodableValue("flags"), EncodableValue(static_cast<int32_t>(packet.flags))},
        });
        result->Success(EncodableValue(EncodableMap{
          {EncodableValue("packets"), EncodableValue(packets)},
          {EncodableValue("ready"), EncodableValue(batch.ready)},
          {EncodableValue("finished"), EncodableValue(batch.finished)},
          {EncodableValue("error"), EncodableValue(batch.error)},
        })); return;
      }
      result->NotImplemented();
    } catch (const std::exception&) {
      result->Error("backendUnavailable", "Windows audio could not complete this operation.");
    }
  });
}

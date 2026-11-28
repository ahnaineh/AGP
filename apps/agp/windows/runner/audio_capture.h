#ifndef YARI_AUDIO_CAPTURE_H_
#define YARI_AUDIO_CAPTURE_H_

#include <windows.h>
#include <atomic>
#include <cstdint>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace yari {
struct AudioTarget {
  std::string id, label, application;
  bool microphone = false;
};
struct AudioPacket {
  std::vector<uint8_t> pcm;
  uint64_t qpc = 0;
  uint64_t position = 0;
  DWORD flags = 0;
};
struct AudioBatch {
  std::vector<AudioPacket> packets;
  std::string error;
  bool ready = false, finished = false;
  uint32_t buffer_frames = 0;
  uint64_t event_timeouts = 0;
};
std::vector<AudioTarget> DiscoverAudioTargets();
bool ProcessLoopbackSupported();
// Used only by the explicit local diagnostic entry point. Produces silence in
// this process; never opens a microphone or another application's audio.
class DiagnosticRender {
 public:
  DiagnosticRender();
  ~DiagnosticRender();
 private:
  std::atomic<bool> stop_{false};
  std::thread worker_;
};
AudioTarget DiagnosticTarget();

// WASAPI acquisition owns its COM apartment and never calls Flutter or SQLite.
// The bounded handoff stops on overflow rather than silently dropping audio.
class AudioRecorder {
 public:
  explicit AudioRecorder(AudioTarget target);
  ~AudioRecorder();
  AudioBatch Drain();
  void Stop();
 private:
  void Run();
  HRESULT Capture();
  AudioTarget target_;
  std::thread worker_;
  std::atomic<bool> stop_{false};
  std::mutex mutex_;
  std::deque<AudioPacket> packets_;
  size_t bytes_ = 0;
  bool ready_ = false, finished_ = false;
  uint32_t buffer_frames_ = 0;
  uint64_t event_timeouts_ = 0;
  std::string error_;
};
}  // namespace yari
#endif

#include "audio_capture.h"

#include <audioclient.h>
#include <audiopolicy.h>
#include <mmdeviceapi.h>
#include <propidl.h>
#include <wrl/client.h>

#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <deque>
#include <future>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <thread>
#include <vector>

#include "utils.h"

namespace {
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;
using Result = flutter::MethodResult<EncodableValue>;

constexpr int kSampleRate = 48000;
// 200 ms shared-mode buffers, polled every 10 ms.
constexpr REFERENCE_TIME kBufferDuration = 2'000'000;
// About 20 s of stereo audio may wait for a stalled window thread.
constexpr size_t kMaxQueuedBytes = kSampleRate * 4 * 20;
// PKEY_Device_FriendlyName, without linking the property-key GUID library.
constexpr PROPERTYKEY kFriendlyName = {
    {0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}},
    14};
const HRESULT kNotFound = HRESULT_FROM_WIN32(ERROR_NOT_FOUND);

struct Event {
  int64_t stream;
  std::vector<uint8_t> pcm;
  std::string error;
  bool end = false;
  // QueryPerformanceCounter, in microseconds, when the last packet was read.
  int64_t read_us = 0;
};

int64_t QpcMicros() {
  static const int64_t frequency = [] {
    LARGE_INTEGER value;
    QueryPerformanceFrequency(&value);
    return value.QuadPart;
  }();
  LARGE_INTEGER now;
  QueryPerformanceCounter(&now);
  // Split the division so long uptimes do not overflow.
  return now.QuadPart / frequency * 1'000'000 +
         now.QuadPart % frequency * 1'000'000 / frequency;
}

std::mutex queue_mutex;
std::deque<Event> event_queue;
size_t queued_bytes = 0;
HWND capture_window = nullptr;

// Window-thread state.
std::unique_ptr<flutter::EventSink<EncodableValue>> capture_sink;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> capture_methods;
std::unique_ptr<flutter::EventChannel<EncodableValue>> capture_events;

// Queues one event. PCM is refused when the window thread falls behind.
bool Push(Event event) {
  std::lock_guard lock(queue_mutex);
  if (!event.pcm.empty()) {
    if (queued_bytes + event.pcm.size() > kMaxQueuedBytes) return false;
    queued_bytes += event.pcm.size();
  }
  const bool idle = event_queue.empty();
  event_queue.push_back(std::move(event));
  if (idle && capture_window) PostMessage(capture_window, kAudioCaptureMessage, 0, 0);
  return true;
}

std::string StartError(HRESULT hr) {
  if (hr == E_ACCESSDENIED) return "accessDenied";
  if (hr == AUDCLNT_E_DEVICE_IN_USE || hr == AUDCLNT_E_EXCLUSIVE_MODE_ONLY) {
    return "deviceBusy";
  }
  if (hr == kNotFound || hr == AUDCLNT_E_DEVICE_INVALIDATED ||
      hr == AUDCLNT_E_SERVICE_NOT_RUNNING ||
      hr == AUDCLNT_E_ENDPOINT_CREATE_FAILED) {
    return "noDevice";
  }
  return "failed";
}

HRESULT DefaultDevice(EDataFlow flow, ComPtr<IMMDevice>& device) {
  ComPtr<IMMDeviceEnumerator> devices;
  HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&devices));
  // No enumerator means no usable audio service on this machine.
  if (FAILED(hr)) return kNotFound;
  return devices->GetDefaultAudioEndpoint(flow, eConsole, &device);
}

// Keeps a loopback endpoint producing packets while nothing else plays.
HRESULT FeedSilence(IAudioClient* client, IAudioRenderClient* render,
                    UINT32 frames) {
  UINT32 padding = 0;
  HRESULT hr = client->GetCurrentPadding(&padding);
  if (FAILED(hr) || padding >= frames) return hr;
  BYTE* data = nullptr;
  hr = render->GetBuffer(frames - padding, &data);
  if (SUCCEEDED(hr)) {
    hr = render->ReleaseBuffer(frames - padding, AUDCLNT_BUFFERFLAGS_SILENT);
  }
  return hr;
}

// One endpoint captured on its own MTA worker thread as 16-bit 48 kHz PCM.
// Windows converts the rate and channel layout (AUTOCONVERTPCM).
class Stream {
 public:
  Stream(int64_t id, bool loopback, int channels)
      : id_(id),
        loopback_(loopback),
        channels_(channels),
        stop_(CreateEventW(nullptr, TRUE, FALSE, nullptr)) {}

  ~Stream() {
    Stop();
    if (stop_) CloseHandle(stop_);
  }

  // Returns an empty string once audio is flowing, otherwise an error code.
  std::string Start() {
    if (!stop_) return "failed";
    std::promise<std::string> started;
    auto result = started.get_future();
    thread_ = std::thread(&Stream::Run, this, std::move(started));
    auto error = result.get();
    if (!error.empty()) Stop();
    return error;
  }

  void Stop() {
    if (stop_) SetEvent(stop_);
    if (thread_.joinable()) thread_.join();
  }

 private:
  void Run(std::promise<std::string> started) {
    const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    {
      ComPtr<IAudioClient> client, render_client;
      ComPtr<IAudioCaptureClient> capture;
      ComPtr<IAudioRenderClient> render;
      UINT32 render_frames = 0;
      HRESULT hr = Open(client, capture, render_client, render, render_frames);
      started.set_value(SUCCEEDED(hr) ? "" : StartError(hr));
      if (SUCCEEDED(hr)) {
        const std::string error =
            Capture(client.Get(), capture.Get(), render_client.Get(),
                    render.Get(), render_frames);
        client->Stop();
        if (render_client) render_client->Stop();
        if (!error.empty()) Push({id_, {}, error});
      }
    }
    Push({id_, {}, {}, true});
    if (SUCCEEDED(com)) CoUninitialize();
  }

  HRESULT Open(ComPtr<IAudioClient>& client,
               ComPtr<IAudioCaptureClient>& capture,
               ComPtr<IAudioClient>& render_client,
               ComPtr<IAudioRenderClient>& render, UINT32& render_frames) {
    ComPtr<IMMDevice> device;
    HRESULT hr = DefaultDevice(loopback_ ? eRender : eCapture, device);
    if (FAILED(hr)) return hr;
    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, &client);
    if (FAILED(hr)) return hr;

    WAVEFORMATEX format{};
    format.wFormatTag = WAVE_FORMAT_PCM;
    format.nChannels = static_cast<WORD>(channels_);
    format.nSamplesPerSec = kSampleRate;
    format.wBitsPerSample = 16;
    format.nBlockAlign = static_cast<WORD>(channels_ * 2);
    format.nAvgBytesPerSec = kSampleRate * format.nBlockAlign;
    DWORD flags = AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                  AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
    if (loopback_) flags |= AUDCLNT_STREAMFLAGS_LOOPBACK;
    hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, kBufferDuration, 0,
                            &format, nullptr);
    if (FAILED(hr)) return hr;
    hr = client->GetService(IID_PPV_ARGS(&capture));
    if (FAILED(hr)) return hr;

    if (loopback_) {
      hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                            &render_client);
      if (FAILED(hr)) return hr;
      WAVEFORMATEX* mix = nullptr;
      hr = render_client->GetMixFormat(&mix);
      if (FAILED(hr)) return hr;
      hr = render_client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0,
                                     kBufferDuration, 0, mix, nullptr);
      CoTaskMemFree(mix);
      if (FAILED(hr)) return hr;
      hr = render_client->GetBufferSize(&render_frames);
      if (SUCCEEDED(hr)) hr = render_client->GetService(IID_PPV_ARGS(&render));
      if (SUCCEEDED(hr)) {
        hr = FeedSilence(render_client.Get(), render.Get(), render_frames);
      }
      if (SUCCEEDED(hr)) hr = render_client->Start();
      if (FAILED(hr)) return hr;
    }
    return client->Start();
  }

  // Returns an error code when capture ends for any reason except Stop.
  std::string Capture(IAudioClient* client, IAudioCaptureClient* capture,
                      IAudioClient* render_client, IAudioRenderClient* render,
                      UINT32 render_frames) {
    const size_t frame_bytes = static_cast<size_t>(channels_) * 2;
    std::vector<uint8_t> pcm;
    int64_t read_us = 0;
    while (WaitForSingleObject(stop_, 10) == WAIT_TIMEOUT) {
      HRESULT hr = S_OK;
      if (render) hr = FeedSilence(render_client, render, render_frames);
      UINT32 packet = 0;
      if (SUCCEEDED(hr)) hr = capture->GetNextPacketSize(&packet);
      while (SUCCEEDED(hr) && packet > 0) {
        BYTE* data = nullptr;
        UINT32 frames = 0;
        DWORD flags = 0;
        hr = capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr);
        if (FAILED(hr)) break;
        // Stamp audio here; the window thread may deliver it much later.
        read_us = QpcMicros();
        const size_t bytes = frames * frame_bytes;
        if (flags & AUDCLNT_BUFFERFLAGS_SILENT) {
          pcm.insert(pcm.end(), bytes, 0);
        } else {
          pcm.insert(pcm.end(), data, data + bytes);
        }
        hr = capture->ReleaseBuffer(frames);
        if (SUCCEEDED(hr)) hr = capture->GetNextPacketSize(&packet);
      }
      if (!pcm.empty()) {
        if (!Push({id_, std::move(pcm), {}, false, read_us})) return "overflow";
        pcm = {};
      }
      if (hr == AUDCLNT_E_DEVICE_INVALIDATED) return "noDevice";
      if (FAILED(hr)) return "failed";
    }
    return {};
  }

  const int64_t id_;
  const bool loopback_;
  const int channels_;
  const HANDLE stop_;
  std::thread thread_;
};

std::map<int64_t, std::unique_ptr<Stream>> capture_streams;

std::string FriendlyName(IMMDevice* device) {
  ComPtr<IPropertyStore> properties;
  if (FAILED(device->OpenPropertyStore(STGM_READ, &properties))) return {};
  PROPVARIANT value;
  PropVariantInit(&value);
  std::string name;
  if (SUCCEEDED(properties->GetValue(kFriendlyName, &value)) &&
      value.vt == VT_LPWSTR) {
    name = Utf8FromUtf16(value.pwszVal);
  }
  PropVariantClear(&value);
  return name;
}

// Adds the executable names of processes with active sessions on [device].
void ActiveApplications(IMMDevice* device, std::set<std::string>& names) {
  ComPtr<IAudioSessionManager2> manager;
  ComPtr<IAudioSessionEnumerator> sessions;
  int count = 0;
  if (FAILED(device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL,
                              nullptr, &manager)) ||
      FAILED(manager->GetSessionEnumerator(&sessions)) ||
      FAILED(sessions->GetCount(&count))) {
    return;
  }
  for (int i = 0; i < count; i++) {
    ComPtr<IAudioSessionControl> control;
    ComPtr<IAudioSessionControl2> session;
    AudioSessionState state;
    DWORD pid = 0;
    if (FAILED(sessions->GetSession(i, &control)) ||
        FAILED(control->GetState(&state)) ||
        state != AudioSessionStateActive || FAILED(control.As(&session)) ||
        FAILED(session->GetProcessId(&pid)) || pid == 0) {
      continue;
    }
    HANDLE process =
        OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) continue;
    wchar_t path[MAX_PATH];
    DWORD size = MAX_PATH;
    if (QueryFullProcessImageNameW(process, 0, path, &size)) {
      std::wstring file(path, size);
      file = file.substr(file.find_last_of(L'\\') + 1);
      if (file.size() > 4 &&
          _wcsicmp(file.c_str() + file.size() - 4, L".exe") == 0) {
        file.resize(file.size() - 4);
      }
      names.insert(Utf8FromUtf16(file.c_str()));
    }
    CloseHandle(process);
  }
}

EncodableMap Discover() {
  EncodableMap found;
  std::set<std::string> applications;
  for (const auto [flow, key] :
       {std::pair{eCapture, "microphone"}, std::pair{eRender, "playbackStream"}}) {
    ComPtr<IMMDevice> device;
    if (FAILED(DefaultDevice(flow, device))) continue;
    const auto name = FriendlyName(device.Get());
    found[EncodableValue(key)] =
        EncodableValue(name.empty() ? std::string("Default device") : name);
    ActiveApplications(device.Get(), applications);
  }
  EncodableList names;
  for (const auto& name : applications) names.emplace_back(name);
  found[EncodableValue("applications")] = EncodableValue(names);
  return found;
}

std::optional<int64_t> IntArgument(const EncodableMap& args, const char* name) {
  const auto it = args.find(EncodableValue(name));
  if (it == args.end()) return std::nullopt;
  if (const auto* value = std::get_if<int32_t>(&it->second)) return *value;
  if (const auto* value = std::get_if<int64_t>(&it->second)) return *value;
  return std::nullopt;
}

void HandleCall(const flutter::MethodCall<EncodableValue>& call,
                std::unique_ptr<Result> result) {
  const auto& method = call.method_name();
  if (method == "discover") {
    result->Success(EncodableValue(Discover()));
    return;
  }
  if (method == "clock") {
    result->Success(EncodableValue(QpcMicros()));
    return;
  }
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  const auto id = args ? IntArgument(*args, "stream") : std::nullopt;
  if (!id) {
    result->Error("failed", "Missing stream id.");
    return;
  }
  if (method == "stop") {
    const auto it = capture_streams.find(*id);
    if (it != capture_streams.end()) {
      it->second->Stop();
      capture_streams.erase(it);
    }
    result->Success();
    return;
  }
  if (method != "start") {
    result->NotImplemented();
    return;
  }
  const auto kind = args->find(EncodableValue("kind"));
  const auto* name = kind == args->end()
                         ? nullptr
                         : std::get_if<std::string>(&kind->second);
  const auto channels = IntArgument(*args, "channels");
  if (!name || (*name != "microphone" && *name != "playbackStream") ||
      IntArgument(*args, "sampleRate") != kSampleRate || !channels ||
      (*channels != 1 && *channels != 2) || capture_streams.count(*id)) {
    result->Error("failed", "Unsupported capture request.");
    return;
  }
  auto stream = std::make_unique<Stream>(*id, *name == "playbackStream",
                                         static_cast<int>(*channels));
  const auto error = stream->Start();
  if (!error.empty()) {
    result->Error(error);
    return;
  }
  capture_streams[*id] = std::move(stream);
  result->Success();
}
}  // namespace

void RegisterAudioCapture(flutter::BinaryMessenger* messenger, HWND target) {
  {
    std::lock_guard lock(queue_mutex);
    capture_window = target;
  }
  const auto& codec = flutter::StandardMethodCodec::GetInstance();
  capture_methods = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "org.agp.notebook/windows_capture", &codec);
  capture_methods->SetMethodCallHandler(HandleCall);
  capture_events = std::make_unique<flutter::EventChannel<EncodableValue>>(
      messenger, "org.agp.notebook/windows_capture/events", &codec);
  capture_events->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<EncodableValue>>(
          [](const EncodableValue*,
             std::unique_ptr<flutter::EventSink<EncodableValue>>&& next)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            capture_sink = std::move(next);
            return nullptr;
          },
          [](const EncodableValue*)
              -> std::unique_ptr<flutter::StreamHandlerError<EncodableValue>> {
            capture_sink.reset();
            return nullptr;
          }));
}

void DrainAudioCapture() {
  std::deque<Event> pending;
  {
    std::lock_guard lock(queue_mutex);
    pending.swap(event_queue);
    queued_bytes = 0;
  }
  for (auto& event : pending) {
    if (!capture_sink) continue;
    EncodableMap message{{EncodableValue("stream"), EncodableValue(event.stream)}};
    if (!event.pcm.empty()) {
      message[EncodableValue("pcm")] = EncodableValue(std::move(event.pcm));
      message[EncodableValue("readUs")] = EncodableValue(event.read_us);
    } else if (event.end) {
      message[EncodableValue("end")] = EncodableValue(true);
    } else {
      message[EncodableValue("error")] = EncodableValue(event.error);
    }
    capture_sink->Success(EncodableValue(message));
  }
}

void ShutdownAudioCapture() {
  capture_streams.clear();
  {
    std::lock_guard lock(queue_mutex);
    capture_window = nullptr;
    event_queue.clear();
    queued_bytes = 0;
  }
  capture_sink.reset();
  capture_events.reset();
  capture_methods.reset();
}

std::string ProbeAudioCapture(bool loopback) {
  Stream stream(0, loopback, loopback ? 2 : 1);
  const auto error = stream.Start();
  stream.Stop();
  return error.empty() ? "ok" : error;
}

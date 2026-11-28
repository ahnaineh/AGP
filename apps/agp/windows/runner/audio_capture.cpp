#include "audio_capture.h"

#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <avrt.h>
#include <mmdeviceapi.h>
#include <functiondiscoverykeys_devpkey.h>
#include <wrl.h>
#include <wrl/implements.h>
#include <algorithm>
#include <chrono>
#include <map>
#include <mmsystem.h>

using Microsoft::WRL::ComPtr;
namespace yari {
namespace {
std::string Utf8(const std::wstring& value) {
  if (value.empty()) return {};
  int length = WideCharToMultiByte(CP_UTF8, 0, value.data(),
      static_cast<int>(value.size()), nullptr, 0, nullptr, nullptr);
  std::string result(length, '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
      result.data(), length, nullptr, nullptr);
  return result;
}
std::wstring Wide(const std::string& value) {
  int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
      static_cast<int>(value.size()), nullptr, 0);
  std::wstring result(length, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
      static_cast<int>(value.size()), result.data(), length);
  return result;
}
uint64_t Created(HANDLE process) {
  FILETIME created{}, exit{}, kernel{}, user{};
  if (!GetProcessTimes(process, &created, &exit, &kernel, &user)) return 0;
  return (static_cast<uint64_t>(created.dwHighDateTime) << 32) | created.dwLowDateTime;
}
std::string ProcessIdentity(DWORD pid, HANDLE process) {
  return "process:" + std::to_string(pid) + ":" + std::to_string(Created(process));
}
std::wstring Executable(HANDLE process) {
  wchar_t path[32768]; DWORD length = 32768;
  if (!QueryFullProcessImageNameW(process, 0, path, &length)) return {};
  std::wstring result(path, length);
  auto slash = result.find_last_of(L"\\/");
  return slash == std::wstring::npos ? result : result.substr(slash + 1);
}
BOOL CALLBACK WindowTarget(HWND window, LPARAM parameter) {
  if (!IsWindowVisible(window) || GetWindow(window, GW_OWNER)) return TRUE;
  DWORD pid = 0; GetWindowThreadProcessId(window, &pid);
  if (!pid || pid == GetCurrentProcessId()) return TRUE;
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return TRUE;
  const auto created = Created(process);
  const auto exe = Executable(process);
  if (created && !exe.empty() && GetWindowTextLengthW(window) > 0) {
    // Do not retain arbitrary window titles, which can contain meeting details.
    auto& targets = *reinterpret_cast<std::map<DWORD, AudioTarget>*>(parameter);
    targets[pid] = {ProcessIdentity(pid, process), Utf8(exe) + " · PID " +
        std::to_string(pid), Utf8(exe), false};
  }
  CloseHandle(process);
  return TRUE;
}

class Activation final : public Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
    IActivateAudioInterfaceCompletionHandler, Microsoft::WRL::FtmBase> {
 public:
  Activation() : event(CreateEventW(nullptr, FALSE, FALSE, nullptr)) {}
  ~Activation() { if (event) CloseHandle(event); }
  STDMETHOD(ActivateCompleted)(IActivateAudioInterfaceAsyncOperation* operation) override {
    ComPtr<IUnknown> unknown;
    HRESULT activation = E_FAIL;
    status = operation->GetActivateResult(&activation, &unknown);
    if (SUCCEEDED(status)) status = activation;
    if (SUCCEEDED(status)) status = unknown.As(&client);
    SetEvent(event);
    return S_OK;
  }
  HANDLE event;
  HRESULT status = E_PENDING;
  ComPtr<IAudioClient> client;
};

HRESULT ProcessClient(DWORD pid, ComPtr<IAudioClient>* client) {
  auto handler = Microsoft::WRL::Make<Activation>();
  if (!handler || !handler->event) return E_OUTOFMEMORY;
  AUDIOCLIENT_ACTIVATION_PARAMS params{};
  params.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
  params.ProcessLoopbackParams.TargetProcessId = pid;
  params.ProcessLoopbackParams.ProcessLoopbackMode = PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;
  PROPVARIANT variant{};
  variant.vt = VT_BLOB;
  variant.blob.cbSize = sizeof(params);
  variant.blob.pBlobData = reinterpret_cast<BYTE*>(&params);
  ComPtr<IActivateAudioInterfaceAsyncOperation> operation;
  HRESULT hr = ActivateAudioInterfaceAsync(VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK,
      __uuidof(IAudioClient), &variant, handler.Get(), &operation);
  if (FAILED(hr)) return hr;
  if (WaitForSingleObject(handler->event, 5000) != WAIT_OBJECT_0) return HRESULT_FROM_WIN32(ERROR_TIMEOUT);
  if (FAILED(handler->status)) return handler->status;
  *client = handler->client;
  return S_OK;
}
}  // namespace

bool ProcessLoopbackSupported() {
  using Version = LONG(WINAPI*)(OSVERSIONINFOW*);
  auto version = reinterpret_cast<Version>(GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion"));
  OSVERSIONINFOW info{}; info.dwOSVersionInfoSize = sizeof(info);
  return version && version(&info) == 0 && info.dwBuildNumber >= 20348;
}

AudioTarget DiagnosticTarget() {
  return {ProcessIdentity(GetCurrentProcessId(), GetCurrentProcess()),
      "Yari diagnostic silence", "yari.exe", false};
}
DiagnosticRender::DiagnosticRender() {
  worker_ = std::thread([this]() {
    WAVEFORMATEX format{};
    format.wFormatTag = WAVE_FORMAT_PCM; format.nChannels = 2;
    format.nSamplesPerSec = 48000; format.wBitsPerSample = 16;
    format.nBlockAlign = 4; format.nAvgBytesPerSec = 192000;
    std::vector<short> silence(48000 * 12 * 2, 0);
    HWAVEOUT output = nullptr;
    if (waveOutOpen(&output, WAVE_MAPPER, &format, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR) return;
    WAVEHDR header{}; header.lpData = reinterpret_cast<LPSTR>(silence.data());
    header.dwBufferLength = static_cast<DWORD>(silence.size() * sizeof(short));
    waveOutPrepareHeader(output, &header, sizeof(header));
    waveOutWrite(output, &header, sizeof(header));
    while (!stop_ && !(header.dwFlags & WHDR_DONE)) Sleep(10);
    waveOutReset(output);
    waveOutUnprepareHeader(output, &header, sizeof(header));
    waveOutClose(output);
  });
}
DiagnosticRender::~DiagnosticRender() {
  stop_ = true;
  if (worker_.joinable()) worker_.join();
}

std::vector<AudioTarget> DiscoverAudioTargets() {
  std::vector<AudioTarget> result;
  if (ProcessLoopbackSupported()) {
    std::map<DWORD, AudioTarget> processes;
    EnumWindows(WindowTarget, reinterpret_cast<LPARAM>(&processes));
    for (auto& entry : processes) result.push_back(std::move(entry.second));
  }
  ComPtr<IMMDeviceEnumerator> enumerator;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
      IID_PPV_ARGS(&enumerator)))) return result;
  ComPtr<IMMDeviceCollection> devices;
  if (FAILED(enumerator->EnumAudioEndpoints(eCapture, DEVICE_STATE_ACTIVE, &devices))) return result;
  UINT count = 0; devices->GetCount(&count);
  for (UINT i = 0; i < count; ++i) {
    ComPtr<IMMDevice> device; ComPtr<IPropertyStore> properties;
    if (FAILED(devices->Item(i, &device))) continue;
    LPWSTR id = nullptr;
    if (FAILED(device->GetId(&id))) continue;
    std::string identity = "microphone:" + Utf8(id);
    CoTaskMemFree(id);
    std::string label = "Microphone";
    if (SUCCEEDED(device->OpenPropertyStore(STGM_READ, &properties))) {
      PROPVARIANT value; PropVariantInit(&value);
      if (SUCCEEDED(properties->GetValue(PKEY_Device_FriendlyName, &value)) && value.vt == VT_LPWSTR)
        label = Utf8(value.pwszVal);
      PropVariantClear(&value);
    }
    result.push_back({identity, label, "", true});
  }
  return result;
}

AudioRecorder::AudioRecorder(AudioTarget target) : target_(std::move(target)) {
  worker_ = std::thread(&AudioRecorder::Run, this);
}
AudioRecorder::~AudioRecorder() { Stop(); if (worker_.joinable()) worker_.join(); }
void AudioRecorder::Stop() { stop_ = true; }
AudioBatch AudioRecorder::Drain() {
  std::lock_guard<std::mutex> lock(mutex_);
  AudioBatch result;
  result.ready = ready_; result.finished = finished_; result.error = error_;
  result.buffer_frames = buffer_frames_; result.event_timeouts = event_timeouts_;
  // Keep any one platform message below one second of stereo PCM16.
  size_t taken = 0;
  while (!packets_.empty() && taken < 192000) {
    taken += packets_.front().pcm.size();
    bytes_ -= packets_.front().pcm.size();
    result.packets.push_back(std::move(packets_.front())); packets_.pop_front();
  }
  result.finished = finished_ && packets_.empty();
  return result;
}
void AudioRecorder::Run() {
  HRESULT apartment = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HRESULT result = FAILED(apartment) ? apartment : Capture();
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (FAILED(result) && error_.empty()) error_ = "recorderExited";
    finished_ = true;
  }
  if (SUCCEEDED(apartment)) CoUninitialize();
}

HRESULT AudioRecorder::Capture() {
  // Register only this acquisition thread; restore its scheduling on exit.
  // Disk, Flutter and analysis work stay on ordinary-priority threads.
  DWORD task_index = 0;
  struct AudioScheduling {
    HANDLE value;
    ~AudioScheduling() { if (value) AvRevertMmThreadCharacteristics(value); }
  } scheduling{AvSetMmThreadCharacteristicsW(L"Audio", &task_index)};
  ComPtr<IAudioClient> client;
  HANDLE process = nullptr;
  struct Handle { HANDLE value; ~Handle() { if(value) CloseHandle(value); } } held{nullptr};
  HRESULT hr;
  if (target_.microphone) {
    ComPtr<IMMDeviceEnumerator> enumerator; ComPtr<IMMDevice> device;
    hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
    if (FAILED(hr)) return hr;
    const auto id = Wide(target_.id.substr(std::string("microphone:").size()));
    hr = enumerator->GetDevice(id.c_str(), &device);
    if (FAILED(hr)) return hr;
    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, &client);
  } else {
    const auto colon = target_.id.find(':', 8);
    if (colon == std::string::npos) return E_INVALIDARG;
    DWORD pid = static_cast<DWORD>(std::stoul(target_.id.substr(8, colon - 8)));
    process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, pid);
    held.value = process;
    if (!process || ProcessIdentity(pid, process) != target_.id) {
      std::lock_guard<std::mutex> lock(mutex_); error_ = "targetUnavailable";
      return E_FAIL;
    }
    hr = ProcessClient(pid, &client);
  }
  if (FAILED(hr)) return hr;
  WAVEFORMATEX format{};
  format.wFormatTag = WAVE_FORMAT_PCM; format.nChannels = 2;
  format.nSamplesPerSec = 48000; format.wBitsPerSample = 16;
  format.nBlockAlign = 4; format.nAvgBytesPerSec = 192000;
  const DWORD flags = AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY |
      (target_.microphone ? 0 : AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_LOOPBACK);
  // Timer-driven microphone capture reserves 100 ms of endpoint capacity.
  // The loop drains frequently; this capacity does not impose a 100 ms wait.
  const REFERENCE_TIME buffer_duration = target_.microphone ? 1000000 : 0;
  hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, buffer_duration, 0,
      &format, nullptr);
  if (FAILED(hr)) return hr;
  UINT32 buffer_frames = 0;
  hr = client->GetBufferSize(&buffer_frames);
  if (FAILED(hr)) return hr;
  { std::lock_guard<std::mutex> lock(mutex_); buffer_frames_ = buffer_frames; }
  Handle event{CreateEventW(nullptr, FALSE, FALSE, nullptr)};
  if (!event.value) return HRESULT_FROM_WIN32(GetLastError());
  if (!target_.microphone) {
    hr = client->SetEventHandle(event.value);
    if (FAILED(hr)) return hr;
  }
  ComPtr<IAudioCaptureClient> capture;
  hr = client->GetService(IID_PPV_ARGS(&capture));
  if (FAILED(hr)) return hr;
  hr = client->Start();
  if (FAILED(hr)) return hr;
  { std::lock_guard<std::mutex> lock(mutex_); ready_ = true; }
  while (!stop_) {
    const DWORD wait = WaitForSingleObject(event.value, target_.microphone ? 5 : 20);
    if (wait == WAIT_FAILED) { hr = HRESULT_FROM_WIN32(GetLastError()); break; }
    if (wait == WAIT_TIMEOUT) {
      std::lock_guard<std::mutex> lock(mutex_); ++event_timeouts_;
    }
    if (process && WaitForSingleObject(process, 0) == WAIT_OBJECT_0) {
      std::lock_guard<std::mutex> lock(mutex_); error_ = "targetUnavailable"; break;
    }
    UINT32 available = 0;
    hr = capture->GetNextPacketSize(&available);
    if (FAILED(hr)) break;
    while (available && !stop_) {
      BYTE* data = nullptr; UINT32 frames = 0; DWORD packet_flags = 0;
      UINT64 position = 0, qpc = 0;
      hr = capture->GetBuffer(&data, &frames, &packet_flags, &position, &qpc);
      if (FAILED(hr)) break;
      // Empty-success does not initialize timestamps or contain a packet.
      if (hr == AUDCLNT_S_BUFFER_EMPTY || frames == 0) break;
      AudioPacket packet;
      packet.flags = packet_flags; packet.qpc = qpc; packet.position = position;
      packet.pcm.resize(static_cast<size_t>(frames) * format.nBlockAlign, 0);
      if (!(packet_flags & AUDCLNT_BUFFERFLAGS_SILENT) && data)
        std::copy(data, data + packet.pcm.size(), packet.pcm.begin());
      // Release the OS packet before taking the queue lock or touching disk.
      hr = capture->ReleaseBuffer(frames);
      if (FAILED(hr)) break;
      {
        std::lock_guard<std::mutex> lock(mutex_);
        if (bytes_ + packet.pcm.size() > 2 * 192000) {
          error_ = "bufferOverflow"; stop_ = true; break;
        }
        bytes_ += packet.pcm.size(); packets_.push_back(std::move(packet));
      }
      hr = capture->GetNextPacketSize(&available);
      if (FAILED(hr)) break;
    }
    if (FAILED(hr)) break;
  }
  client->Stop();
  return hr;
}
}  // namespace yari

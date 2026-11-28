#include "audio_capture.h"
#include <mmsystem.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <wrl.h>
#include <cmath>
#include <cstring>
#include <iostream>
#include <stdexcept>

namespace {
constexpr double pi = 3.141592653589793;
void Require(bool value, const char* message) {
  if (!value) throw std::runtime_error(message);
}
int Tone(int frequency) {
  WAVEFORMATEX format{};
  format.wFormatTag = WAVE_FORMAT_PCM; format.nChannels = 2;
  format.nSamplesPerSec = 48000; format.wBitsPerSample = 16;
  format.nBlockAlign = 4; format.nAvgBytesPerSec = 192000;
  std::vector<short> samples(48000 * 5 * 2);
  for (size_t i = 0; i < samples.size() / 2; ++i) {
    const auto value = static_cast<short>(500 * std::sin(2 * pi * frequency * static_cast<double>(i) / 48000));
    samples[i * 2] = value; samples[i * 2 + 1] = value;
  }
  HWAVEOUT output = nullptr;
  if (waveOutOpen(&output, WAVE_MAPPER, &format, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR) return 2;
  WAVEHDR header{}; header.lpData = reinterpret_cast<LPSTR>(samples.data());
  header.dwBufferLength = static_cast<DWORD>(samples.size() * sizeof(short));
  waveOutPrepareHeader(output, &header, sizeof(header));
  waveOutWrite(output, &header, sizeof(header));
  while (!(header.dwFlags & WHDR_DONE)) Sleep(20);
  waveOutUnprepareHeader(output, &header, sizeof(header)); waveOutClose(output);
  return 0;
}
struct Child {
  PROCESS_INFORMATION process{};
  explicit Child(int frequency) {
    wchar_t path[32768]; GetModuleFileNameW(nullptr, path, 32768);
    std::wstring command = L"\"" + std::wstring(path) + L"\" --tone " + std::to_wstring(frequency);
    STARTUPINFOW startup{}; startup.cb = sizeof(startup);
    Require(CreateProcessW(path, command.data(), nullptr, nullptr, FALSE,
        CREATE_NO_WINDOW, nullptr, nullptr, &startup, &process) != FALSE, "Could not start synthetic audio child");
  }
  ~Child() {
    WaitForSingleObject(process.hProcess, 7000);
    CloseHandle(process.hThread); CloseHandle(process.hProcess);
  }
  yari::AudioTarget Target(bool stale = false) {
    FILETIME created{}, exit{}, kernel{}, user{};
    Require(GetProcessTimes(process.hProcess, &created, &exit, &kernel, &user) != FALSE, "No process clock");
    auto lifetime = (static_cast<uint64_t>(created.dwHighDateTime) << 32) | created.dwLowDateTime;
    return {"process:" + std::to_string(process.dwProcessId) + ":" + std::to_string(lifetime + (stale ? 1 : 0)),
        "Synthetic signal", "yari_audio_validation.exe", false};
  }
};
double Magnitude(const std::vector<double>& pcm, int frequency) {
  double sine = 0, cosine = 0;
  for (size_t i = 0; i < pcm.size(); ++i) {
    const double angle = 2 * pi * frequency * static_cast<double>(i) / 48000;
    sine += pcm[i] * std::sin(angle); cosine += pcm[i] * std::cos(angle);
  }
  return std::sqrt(sine * sine + cosine * cosine) / static_cast<double>(pcm.size());
}
// Explicit local probe: retain packet metadata only, never meeting PCM.
int Probe(const std::wstring& name, int seconds, bool verify) {
  Require(seconds >= 2 && seconds <= 120, "Probe duration must be 2..120 seconds");
  auto targets = yari::DiscoverAudioTargets();
  const yari::AudioTarget* chosen = nullptr;
  for (const auto& target : targets) {
    if ((name == L"microphone" && target.microphone) ||
        (name == L"zoom" && target.application == "Zoom.exe")) {
      chosen = &target; break;
    }
  }
  Require(chosen != nullptr, "Requested probe target unavailable");
  if (chosen->microphone) {
    Microsoft::WRL::ComPtr<IMMDeviceEnumerator> enumerator;
    Microsoft::WRL::ComPtr<IMMDevice> device;
    Microsoft::WRL::ComPtr<IAudioClient> client;
    Require(SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
        CLSCTX_ALL, IID_PPV_ARGS(&enumerator))), "No microphone enumerator");
    auto endpoint = chosen->id.substr(std::string("microphone:").size());
    std::wstring wide(endpoint.begin(), endpoint.end());
    Require(SUCCEEDED(enumerator->GetDevice(wide.c_str(), &device)), "No selected endpoint");
    Require(SUCCEEDED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL,
        nullptr, &client)), "No microphone client");
    WAVEFORMATEX* mix = nullptr;
    Require(SUCCEEDED(client->GetMixFormat(&mix)), "No mix format");
    std::cout << "{\"nativeSampleRate\":" << mix->nSamplesPerSec
        << ",\"nativeChannels\":" << mix->nChannels << ",\"nativeBits\":"
        << mix->wBitsPerSample << ",\"nativeTag\":" << mix->wFormatTag << "}" << std::endl;
    CoTaskMemFree(mix);
  }
  yari::AudioRecorder recorder(*chosen);
  auto start = GetTickCount64();
  uint64_t frames = 0, packets = 0, gaps = 0, clock_errors = 0;
  uint32_t buffer_frames = 0;
  uint64_t event_timeouts = 0;
  bool done = false;
  while (!done) {
    if (GetTickCount64() - start >= static_cast<uint64_t>(seconds) * 1000) recorder.Stop();
    Require(GetTickCount64() - start < static_cast<uint64_t>(seconds + 10) * 1000,
        "Probe recorder did not finish");
    auto batch = recorder.Drain();
    buffer_frames = batch.buffer_frames; event_timeouts = batch.event_timeouts;
    Require(batch.error.empty(), batch.error.c_str());
    for (const auto& packet : batch.packets) {
      if ((packet.flags & 1) && frames) ++gaps;
      if (packet.flags & 4) ++clock_errors;
      if (packets < 8 || ((packet.flags & 5) && gaps <= 16)) {
        std::cout << "{\"packet\":" << packets << ",\"flags\":" << packet.flags
            << ",\"position\":" << packet.position << ",\"qpc\":" << packet.qpc
            << ",\"frames\":" << packet.pcm.size() / 4 << "}" << std::endl;
      }
      frames += packet.pcm.size() / 4; ++packets;
    }
    done = batch.finished;
    Sleep(20);
  }
  std::cout << "{\"totalFrames\":" << frames << ",\"packets\":" << packets
      << ",\"discontinuitiesAfterFirst\":" << gaps
      << ",\"bufferFrames\":" << buffer_frames << ",\"eventTimeouts\":"
      << event_timeouts << ",\"clockErrors\":" << clock_errors << "}" << std::endl;
  if (verify) {
    Require(gaps == 0 && clock_errors == 0 &&
        frames >= static_cast<uint64_t>(seconds - 1) * 48000,
        "Live capture continuity check failed");
  }
  return 0;
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc == 3 && std::wstring(argv[1]) == L"--tone") return Tone(_wtoi(argv[2]));
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  try {
    if ((argc == 3 || argc == 4) &&
        (std::wstring(argv[1]) == L"--probe" || std::wstring(argv[1]) == L"--verify")) {
      const auto result = Probe(argv[2], argc == 4 ? _wtoi(argv[3]) : 5,
          std::wstring(argv[1]) == L"--verify");
      CoUninitialize(); return result;
    }
    Require(yari::ProcessLoopbackSupported(), "Process loopback needs Windows build 20348+");
    const auto targets = yari::DiscoverAudioTargets();
    Child selected(1000); Child unrelated(1700);
    Sleep(300);
    yari::AudioRecorder recorder(selected.Target());
    std::vector<double> samples;
    auto start = GetTickCount64(); bool ready = false;
    uint64_t timestamps = 0, expected_position = 0;
    size_t bad_flags = 0, position_gaps = 0;
    bool have_position = false;
    while (GetTickCount64() - start < 2200) {
      auto batch = recorder.Drain(); ready |= batch.ready;
      Require(batch.error.empty(), batch.error.c_str());
      for (const auto& packet : batch.packets) {
        if (have_position && expected_position != packet.position) ++position_gaps;
        expected_position = packet.position + packet.pcm.size() / 4;
        have_position = true;
        if (packet.qpc) ++timestamps;
        if ((packet.flags & 4) || ((packet.flags & 1) && !samples.empty())) ++bad_flags;
        for (size_t i = 0; i + 3 < packet.pcm.size(); i += 4) {
          short sample; std::memcpy(&sample, packet.pcm.data() + i, sizeof(sample));
          samples.push_back(sample);
        }
      }
      Sleep(20);
    }
    recorder.Stop();
    Require(ready && samples.size() > 48000 && timestamps > 0, "Missing real WASAPI PCM or timestamps");
    const double wanted = Magnitude(samples, 1000), other = Magnitude(samples, 1700);
    std::cout << "{\"targets\":" << targets.size() << ",\"frames\":" << samples.size()
        << ",\"targetMagnitude\":" << wanted << ",\"unrelatedMagnitude\":" << other
        << ",\"badPacketFlags\":" << bad_flags
        << ",\"deviceCounterMismatches\":" << position_gaps << "}" << std::endl;
    Require(wanted > 10 && wanted > other * 20, "Selected-process isolation failed");
    Require(bad_flags == 0, "Unexpected packet discontinuity or clock error");
    // Device counter increments are diagnostic only, not converted PCM offsets.
    // WASAPI's explicit flags above establish the discontinuity boundary.
    yari::AudioRecorder stale(selected.Target(true));
    Sleep(150);
    Require(stale.Drain().error == "targetUnavailable", "Stale process lifetime was accepted");
    yari::AudioRecorder overflow(selected.Target());
    Sleep(2600);
    Require(overflow.Drain().error == "bufferOverflow", "Bounded queue did not report overflow");
    std::cout << "PASS: selected process isolation, lifetime rejection, bounded overflow" << std::endl;
  } catch (const std::exception& error) {
    std::cerr << "FAIL: " << error.what() << std::endl;
    CoUninitialize(); return 1;
  }
  CoUninitialize(); return 0;
}

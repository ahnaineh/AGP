#include "media_decode.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>

#include <atomic>
#include <cstdint>
#include <cstring>
#include <deque>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

// Decodes an audio or video file to a PCM16 WAV with Windows Media
// Foundation, at the file's own rate and channel count. Dart downmixes and
// resamples. Windows 10 and 11 decode MP3, AAC (M4A, MP4), FLAC and WAV out
// of the box; OGG, Opus and WebM need the Web Media Extensions.

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodCall;
using flutter::MethodResult;
using Microsoft::WRL::ComPtr;

using Result = std::unique_ptr<MethodResult<EncodableValue>>;

struct Finished {
  Result result;
  std::string error;  // empty on success
};

std::mutex queue_mutex;
std::deque<Finished> finished;
HWND decode_window = nullptr;
std::atomic<bool> shutting_down{false};
// Workers are started, reaped and joined on the window thread only.
struct Worker {
  std::thread thread;
  std::shared_ptr<std::atomic<bool>> done;
};
std::vector<Worker> workers;
std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;

std::wstring Wide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                       utf8.data(), static_cast<int>(utf8.size()),
                                       nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
                      static_cast<int>(utf8.size()), wide.data(), size);
  return wide;
}

void Finish(Result result, std::string error) {
  std::lock_guard lock(queue_mutex);
  const bool idle = finished.empty();
  finished.push_back({std::move(result), std::move(error)});
  if (idle && decode_window) {
    PostMessage(decode_window, kMediaDecodeMessage, 0, 0);
  }
}

void PutU32(char* at, uint32_t value) {
  for (int i = 0; i < 4; i++) at[i] = static_cast<char>((value >> (8 * i)) & 0xff);
}

void PutU16(char* at, uint16_t value) {
  at[0] = static_cast<char>(value & 0xff);
  at[1] = static_cast<char>((value >> 8) & 0xff);
}

std::string ReadToWav(const std::wstring& input, const std::wstring& output) {
  ComPtr<IMFSourceReader> reader;
  HRESULT hr = MFCreateSourceReaderFromURL(input.c_str(), nullptr, &reader);
  if (FAILED(hr)) return "unsupported";
  reader->SetStreamSelection(
      static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS), FALSE);
  const auto audio = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);
  if (FAILED(reader->SetStreamSelection(audio, TRUE))) return "noAudio";

  ComPtr<IMFMediaType> wanted;
  if (FAILED(MFCreateMediaType(&wanted))) return "readFailed";
  wanted->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
  wanted->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
  wanted->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
  hr = reader->SetCurrentMediaType(audio, nullptr, wanted.Get());
  if (hr == MF_E_INVALIDSTREAMNUMBER) return "noAudio";
  if (FAILED(hr)) return "unsupported";

  ComPtr<IMFMediaType> actual;
  if (FAILED(reader->GetCurrentMediaType(audio, &actual))) return "readFailed";
  UINT32 channels = MFGetAttributeUINT32(actual.Get(), MF_MT_AUDIO_NUM_CHANNELS, 0);
  UINT32 rate = MFGetAttributeUINT32(actual.Get(), MF_MT_AUDIO_SAMPLES_PER_SECOND, 0);
  const UINT32 bits = MFGetAttributeUINT32(actual.Get(), MF_MT_AUDIO_BITS_PER_SAMPLE, 0);
  if (channels == 0 || channels > 32 || rate == 0 || bits != 16) {
    return "unsupported";
  }

  std::ofstream out(output, std::ios::binary | std::ios::trunc);
  if (!out) return "writeFailed";
  char header[44] = {};
  out.write(header, sizeof(header));
  uint64_t data = 0;
  uint64_t block = static_cast<uint64_t>(channels) * 2;
  while (true) {
    if (shutting_down) return "cancelled";
    DWORD flags = 0;
    ComPtr<IMFSample> sample;
    hr = reader->ReadSample(audio, 0, nullptr, &flags, nullptr, &sample);
    if (FAILED(hr)) return "readFailed";
    if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
      // Some AAC streams settle their real rate (HE-AAC) on the first
      // sample. Adopt it before any audio is written; later changes cannot
      // be represented in one WAV.
      ComPtr<IMFMediaType> changed;
      if (FAILED(reader->GetCurrentMediaType(audio, &changed))) return "readFailed";
      const UINT32 new_channels =
          MFGetAttributeUINT32(changed.Get(), MF_MT_AUDIO_NUM_CHANNELS, 0);
      const UINT32 new_rate =
          MFGetAttributeUINT32(changed.Get(), MF_MT_AUDIO_SAMPLES_PER_SECOND, 0);
      if (new_channels != channels || new_rate != rate) {
        if (data != 0 || new_channels == 0 || new_channels > 32 ||
            new_rate == 0 ||
            MFGetAttributeUINT32(changed.Get(), MF_MT_AUDIO_BITS_PER_SAMPLE, 0) != 16) {
          return "unsupported";
        }
        channels = new_channels;
        rate = new_rate;
        block = static_cast<uint64_t>(channels) * 2;
      }
    }
    if (!sample) continue;
    ComPtr<IMFMediaBuffer> buffer;
    if (FAILED(sample->ConvertToContiguousBuffer(&buffer))) return "readFailed";
    BYTE* bytes = nullptr;
    DWORD length = 0;
    if (FAILED(buffer->Lock(&bytes, nullptr, &length))) return "readFailed";
    const DWORD whole = static_cast<DWORD>(length - length % block);
    out.write(reinterpret_cast<const char*>(bytes), whole);
    buffer->Unlock();
    if (!out) return "writeFailed";
    data += whole;
  }
  if (data == 0) return "noAudio";

  // Past 4 GiB the sizes saturate; the Dart reader then uses the file length.
  const uint32_t data_size = data > 0xFFFFFFFFull - 36 ? 0xFFFFFFFFu
                                                       : static_cast<uint32_t>(data);
  const uint32_t riff_size = data > 0xFFFFFFFFull - 36 ? 0xFFFFFFFFu
                                                       : static_cast<uint32_t>(data + 36);
  memcpy(header, "RIFF", 4);
  PutU32(header + 4, riff_size);
  memcpy(header + 8, "WAVEfmt ", 8);
  PutU32(header + 16, 16);
  PutU16(header + 20, 1);
  PutU16(header + 22, static_cast<uint16_t>(channels));
  PutU32(header + 24, rate);
  PutU32(header + 28, rate * channels * 2);
  PutU16(header + 32, static_cast<uint16_t>(channels * 2));
  PutU16(header + 34, 16);
  memcpy(header + 36, "data", 4);
  PutU32(header + 40, data_size);
  out.seekp(0);
  out.write(header, sizeof(header));
  out.close();
  return out.fail() ? "writeFailed" : "";
}

std::string Decode(const std::wstring& input, const std::wstring& output) {
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (FAILED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) {
    if (SUCCEEDED(com)) CoUninitialize();
    return "unavailable";
  }
  std::string error;
  try {
    error = ReadToWav(input, output);
  } catch (...) {
    error = "readFailed";
  }
  MFShutdown();
  if (SUCCEEDED(com)) CoUninitialize();
  if (!error.empty()) DeleteFileW(output.c_str());
  return error;
}

void HandleCall(const MethodCall<EncodableValue>& call, Result result) {
  if (call.method_name() != "decode") {
    result->NotImplemented();
    return;
  }
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  if (!args) {
    result->Error("badArguments");
    return;
  }
  auto text = [&](const char* key) -> std::string {
    const auto found = args->find(EncodableValue(key));
    if (found == args->end()) return std::string();
    const auto* value = std::get_if<std::string>(&found->second);
    return value ? *value : std::string();
  };
  const std::wstring input = Wide(text("input"));
  const std::wstring output = Wide(text("output"));
  if (input.empty() || output.empty()) {
    result->Error("badArguments");
    return;
  }
  if (shutting_down) {
    result->Error("cancelled");
    return;
  }
  // The worker owns the result until it is queued back to this thread.
  auto* pending = result.release();
  auto done = std::make_shared<std::atomic<bool>>(false);
  workers.push_back({std::thread([input, output, pending, done]() {
                       auto error = Decode(input, output);
                       done->store(true);
                       Finish(Result(pending), std::move(error));
                     }),
                     done});
}

}  // namespace

void RegisterMediaDecode(flutter::BinaryMessenger* messenger, HWND window) {
  shutting_down = false;
  {
    std::lock_guard lock(queue_mutex);
    decode_window = window;
  }
  channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "org.agp.notebook/media_decode",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(HandleCall);
}

void DrainMediaDecode() {
  std::deque<Finished> ready;
  {
    std::lock_guard lock(queue_mutex);
    ready.swap(finished);
  }
  for (auto& item : ready) {
    if (item.error.empty()) {
      item.result->Success();
    } else {
      item.result->Error(item.error);
    }
  }
  // Join workers that have returned so the list stays short.
  std::vector<Worker> running;
  for (auto& worker : workers) {
    if (worker.done->load()) {
      if (worker.thread.joinable()) worker.thread.join();
    } else {
      running.push_back(std::move(worker));
    }
  }
  workers.swap(running);
}

void ShutdownMediaDecode() {
  shutting_down = true;
  for (auto& worker : workers) {
    if (worker.thread.joinable()) worker.thread.join();
  }
  workers.clear();
  std::lock_guard lock(queue_mutex);
  decode_window = nullptr;
  finished.clear();
  channel.reset();
}

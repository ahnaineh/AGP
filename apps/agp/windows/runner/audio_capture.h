#ifndef RUNNER_AUDIO_CAPTURE_H_
#define RUNNER_AUDIO_CAPTURE_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <string>

// Posted to the Flutter window when capture workers have queued events.
constexpr UINT kAudioCaptureMessage = WM_APP + 0x41;

// Registers the WASAPI capture method and event channels. Worker output is
// delivered on the window thread by DrainAudioCapture.
void RegisterAudioCapture(flutter::BinaryMessenger* messenger, HWND window);

// Sends queued worker events to Dart. Call on the window thread.
void DrainAudioCapture();

// Stops every capture worker before the engine goes away.
void ShutdownAudioCapture();

// Opens and closes one default endpoint the way the channel's start does.
// Returns "ok" or the channel error code.
std::string ProbeAudioCapture(bool loopback);

#endif  // RUNNER_AUDIO_CAPTURE_H_

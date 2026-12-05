#ifndef RUNNER_MEDIA_DECODE_H_
#define RUNNER_MEDIA_DECODE_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Posted to the Flutter window when a decode worker has finished.
// Distinct from kAudioCaptureMessage (+0x41) and the tray callback (+0x42).
constexpr UINT kMediaDecodeMessage = WM_APP + 0x43;

// Registers the Media Foundation decode channel. Each decode runs on its own
// worker thread; results are delivered on the window thread by
// DrainMediaDecode.
void RegisterMediaDecode(flutter::BinaryMessenger* messenger, HWND window);

// Replies to finished decodes. Call on the window thread.
void DrainMediaDecode();

// Cancels and joins every decode worker before the engine goes away.
void ShutdownMediaDecode();

#endif  // RUNNER_MEDIA_DECODE_H_

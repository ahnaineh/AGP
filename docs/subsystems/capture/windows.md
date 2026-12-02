# Windows meeting capture

The Windows app records the default microphone and the system audio of the
default output device. It saves both as WAV segments in the same media library
as on Linux, so saved media, transcription, notes and meeting records work the
same way.

Real-device recording has not been verified yet. CI has no audio hardware. See
[Manual test on a Windows PC](#manual-test-on-a-windows-pc).

## Use

1. Open **Meetings**, then **Record** (or the recording panel), and choose
   **Audio routes**.
2. Select **Microphone**, **System audio**, or both, then save. AGP records only
   the routes you save. The choice is kept across restarts.
3. Start the meeting with **Record**. Stop it with **Stop recording**. Pause and
   resume start a new epoch, as on Linux.
4. Open **Saved media** to see the WAV files, or **Transcribe** the recording.

## Linux and Windows

| | Linux | Windows |
| --- | --- | --- |
| Microphone | Any PipeWire source you select | The Windows default microphone (Sound settings → Input) |
| Other participants | One selected app playback stream | Loopback of the default output device: everything it plays |
| Track format | 16-bit PCM, 48 kHz; mic mono or stereo, playback stereo | 16-bit PCM, 48 kHz; mic mono, system audio stereo |
| Media layout | `session/track[/epoch]/part-N.wav`, 30 s segments | Same |
| Rate and channel conversion | PipeWire | Windows audio engine (`AUTOCONVERTPCM`) |
| Meeting offers | Native app playback streams | Processes with an active audio session on the default devices (Zoom, Teams). Webex's Windows process names are not yet confirmed, so Webex gets no offer |
| Route loss | Graph check every 250 ms | Device removal ends the track; audio received before it is kept |
| Tray / overlay | GTK tray and overlay | None; use the in-app controls |

## How it works

The runner (`apps/agp/windows/runner/audio_capture.cpp`) opens each endpoint in
WASAPI shared mode on its own worker thread. It requests 16-bit 48 kHz PCM, and
Windows converts the device's rate and channel layout. For system audio it also
plays silence on the same output device. Loopback then delivers continuous
packets while nothing else is playing.

Workers copy each packet and queue it for the window thread, which forwards it
to Dart over `org.agp.notebook/windows_capture/events`. `WindowsCapture`
(`apps/agp/lib/desktop_windows_capture.dart`) writes the PCM to `agp_media` as
it arrives. A crash therefore loses at most the unflushed tail of the current
segment, and the next start recovers the partial file. Both platforms implement
`CaptureBackend` from `packages/agp_capture`.

## Errors

| Situation | What the user sees | Saved timeline |
| --- | --- | --- |
| No microphone or output device, or the audio service is off | "No audio device is available…" | Track gap `deviceUnavailable` |
| Device unplugged while recording | Recording stops with the same message | Audio up to the loss is saved; gap `deviceUnavailable` |
| Another app holds the device in exclusive mode | "Another app is using the audio device in exclusive mode…" | Gap `deviceBusy` |
| Microphone privacy setting blocks desktop apps | "Windows blocked microphone access…" | Gap `accessDenied` |
| No audio packets for 3 s (9 s before the first packet) | "No audio frames were saved…" | Gap `noAudio` |
| The window thread or disk writes fall about 20 s behind | "The audio recorder disconnected." | Gap `recorderExited` |

## Limits

- Only the default devices are offered. To record a different microphone or
  output, make it the Windows default before starting.
- System audio includes every sound on that output device, such as notifications
  and other apps, not only the meeting app. Per-app (process) loopback is not
  implemented.
- A default-device change during a recording does not move the recording. It
  continues on the device it started with until stop or removal.
- With speakers instead of headphones, the microphone also picks up the other
  participants. AGP does not cancel echo.
- Meeting offers come from active audio sessions. A browser session cannot be
  tied to a meeting tab, so browser meetings get no offer. Offers never prove you
  joined a meeting, so automatic start does not apply on Windows.
- Packet glitch flags (`DATA_DISCONTINUITY`) are not recorded as gaps.

## Verification

- `flutter test test/desktop_windows_capture_test.dart` drives the channel
  protocol with a fake runner: discovery, start error mapping, segment
  rollover, device loss, silence timeout and the host's two-track recording.
- The Windows release job runs `agp.exe --probe-audio-capture <file>`. It opens
  both default endpoints through the native start path and must report `ok` or
  a clean error code. CI runners have no audio devices, so they report
  `noDevice`.

## Manual test on a Windows PC

1. Install the **agp-windows-x64** artifact and open **Meetings → Audio routes**.
   Check that both default devices are listed by name. Save both.
2. Play a video and speak for one minute, then stop. **Saved media** lists
   microphone (mono) and system audio (stereo) WAVs. Both play back correctly,
   with no pitch or speed change.
3. Record for more than 30 s with silence on the output. The system track has
   no gaps and the same length as the microphone track.
4. Start a Teams or Zoom call. AGP offers to record within a few seconds.
5. Unplug a USB headset while recording. The recording stops with the device
   message, and the audio before the unplug is kept.
6. Turn off microphone access for desktop apps and start a recording. AGP
   shows the privacy message.
7. Transcribe a recording and confirm the transcript cites both tracks.

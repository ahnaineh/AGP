# Windows app and browser audio capture

Implementation checkpoint: 2026-11-27. Branch: `codex/windows-meeting-capture`.

Yari now opens the shared recording host on Windows. The host depends on a small
audio backend contract; its Linux adapter retains PipeWire's route and lifetime
checks. The Windows backend records the selected process tree with WASAPI and
optionally records an explicitly selected microphone endpoint as a separate
track. No meeting bot or account connection is involved in this capture path.

## How to use it

1. Open Zoom, Teams, Webex, Discord, or the browser used for the meeting.
2. In Yari, choose **Record → Audio routes**. Select that application under
   **App playback** and select your microphone if you want your own speech.
3. Save the routes and start capture. Use Stop recording when the call ends.
   Pause/resume is available in the recording panel.
4. Open Meetings to inspect the recording and use the configured transcription
   provider. Transcription requires a separately configured local runtime or
   authorized provider; recording alone does not configure either.

A browser selection includes its process tree and can contain other tabs. It
is not tab-isolated capture. Ordinary Windows app capture requires build 20348
or later; this preview was validated on Windows 11. Devices, protected content,
exclusive audio routing and detached helper processes can limit capture.
Application-specific real-call validation is required before claiming support.

## Start and stop boundaries

Application presence can offer a recording, but does not prove that the user
joined a meeting. An open Zoom window never starts capture by itself. This
implementation requires an explicit start. It stops on the user's command,
selected-process exit, device failure, queue overflow or invalid clock/audio
continuity. Quiet audio does not stop recording. Leaving a meeting while its
application remains open requires the user to stop recording; provider session
adapters or browser integration are still needed for verified call-end events.

## Storage and failure behavior

The native worker owns its COM apartment, copies each WASAPI packet, promptly
releases the OS buffer and hands it through a queue bounded to two seconds of
PCM16 stereo at 48 kHz. It never writes SQLite or invokes Flutter from the
acquisition thread. The shared archive writer serializes both tracks, rolls
bounded WAV segments, stores QPC anchors and retains a validated prefix when
the next packet or source fails. Timestamp errors are not trusted anchors.
Discontinuities remain unknown-duration gaps rather than fabricated silence.

Process selections use PID plus creation time, checked again at start, with an
open process handle retained during capture. Microphone selections use the
endpoint ID; there is no silent switch to a different endpoint or all-system
audio. Restarting an app requires selecting its new process lifetime. Existing
Linux route files are read and migrated to the opaque route identity format.

## Evidence and remaining checks

Native validation uses two distinct synthetic audio processes. It measures the
selected 1 kHz signal and exclusion of an unrelated 1.7 kHz signal, then checks
stale process identity rejection and bounded-queue overflow. The first run
retained 58,560 frames, with target magnitude 69.3197 and unrelated magnitude
0.00197331 (same arbitrary PCM spectral units); no invalid packet flags were
observed. This establishes native process capture on this machine, not Zoom
meeting quality or browser-tab isolation.

Twenty-one Dart capture/storage/route checks pass, including six new Windows
packet tests and two route-migration/lifetime tests.
The Windows tests use a mocked method-channel transport to verify real archive
rollover/reopen, clock anchors, simultaneous tracks, prefix recovery and stale
selection rejection. Four existing compact navigation/chat checks also pass
with the new Meetings creature. App static analysis is clean. The Flutter
Windows release built successfully in 62.4 seconds, and the creature and native
audio-route controls were inspected in the running app. Native Linux validation
remains deferred. A follow-up native diagnostic added device-counter telemetry,
but Windows Application Control blocked execution of the rebuilt diagnostic;
the native measurements above come from the initial successful run.

Still required: a real Zoom participant call; microphone and app synchronization
and echo measurements; Teams/Meet/Webex and browser-specific routing checks;
headphones/Bluetooth, device unplug, sleep/wake and long-duration load. GitHub
hosted checks remain blocked by the account's billing/spending-limit issue.

The first user-driven Zoom attempts stopped after approximately one packet of
playback. Their archive metadata reported `discontinuity`. The Windows consumer
had compared device positions directly with its converted 48 kHz PCM frame
count. That extra comparison was removed; discontinuity detection now uses the
explicit WASAPI flag. A regression test feeds continuous converted packets
whose device positions advance at a different rate and verifies all PCM is
retained without an invented gap. Explicit discontinuity and invalid timestamp
tests continue to pass. Real Zoom validation of the corrected build is pending.

## Primary references

- [Microsoft application loopback sample](https://learn.microsoft.com/en-us/samples/microsoft/windows-classic-samples/applicationloopbackaudio-sample/)
- [WASAPI packet clocks and flags](https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudiocaptureclient-getbuffer)
- [Endpoint loopback scope](https://learn.microsoft.com/en-us/windows/win32/coreaudio/loopback-recording)

The implementation deliberately uses selected-process loopback rather than
silently widening its scope to endpoint loopback.

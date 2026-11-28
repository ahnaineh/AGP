# Windows app and browser audio capture

Implementation checkpoint: 2026-11-28. Branch: `codex/yari-animated-home`.

**Preview status:** the full Windows Zoom retry still reports microphone gaps
and queue overflow. Saved audio integrity passes; continuous meeting capture
is not yet reliable. See the live results below before using it for real work.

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
selected-process exit, device failure, queue overflow or invalid timestamps or
PCM framing. An explicit Windows audio discontinuity is persisted as a gap;
subsequent valid audio continues recording. Quiet audio does not stop recording. Leaving a meeting while its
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
Each gap and the following QPC anchor are committed to the current segment's
catalog metadata before later PCM is accepted. This avoids creating a separate
tiny WAV for every glitch. Live or pending automatic transcription is stopped
for that recording on the first gap. Manual saved-audio transcription uses the
existing gap boundaries. The UI warns during capture and reports the gap count
after stop. A gap does not mean the missing sound was recovered.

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
tests continue to pass. The live follow-up below supersedes the pending status.

## Live Windows follow-up: 2026-11-28

The user opened a solo Zoom meeting (one participant, camera off). In the first
Yari attempt, the microphone stopped on an explicit discontinuity after 480
frames (0.01 seconds); playback was then stopped at 15,360 frames (0.32 seconds)
by the host. This reproduced the reported failure. It was not a successful
meeting recording or a transcription-quality test.

An isolated real native-to-Flutter-to-archive diagnostic separately passed:
151,680 frames (3.16 seconds) in four segments, reopened without errors. Its
input was generated silence, with no microphone or meeting capture.

Metadata-only probes during the Zoom meeting measured:

| Native acquisition | Probe window | Retained PCM | Explicit gaps after first packet |
| --- | --- | --- | --- |
| Original microphone path | 5 seconds | 3.04 seconds | 159 |
| Timer-driven microphone with audio-thread scheduling | 30 seconds | 29.80 seconds | 11 |
| Zoom playback, concurrent with the revised microphone probe | 30 seconds | 29.94 seconds | 0 |

PCM duration excludes activation delay and lost audio; it is not a measurement
of complete wall-clock meeting coverage. Buffer enlargement, scheduling and
native-format conversion alone did not eliminate microphone loss. The retained
implementation uses shared timer-driven microphone capture with a 100 ms
endpoint buffer and frequent draining, plus MMCSS scheduling. Process loopback
keeps its event-driven path. Empty-success packets are not assigned clocks.
No driver or Windows privacy/security settings were changed. Occasional genuine
microphone gaps remain; the archive now marks them and continues recording
rather than ending the whole meeting on each discontinuity. This native probe
did not predict the full rebuilt-app result below.

Local checks: 20 capture/route/controller checks, two transcription-gap checks,
and all 47 media tests including crash recovery pass. App and media static
analysis pass. The native diagnostic builds with warnings treated as errors.
`yari_audio_validation --probe microphone|zoom [seconds]` prints metadata only;
`--verify` also fails on any post-start gap, clock error or insufficient frames.
These live probes deliberately retain no meeting PCM. No PR or review threads
exist for this branch at the current review checkpoint. Linux runtime and a
real remote participant's speech remain untested in this follow-up.

### Rebuilt Flutter app retry

The Windows release built in 210.5 seconds and launched successfully. In the
running app, a gap warning appeared while **Recording meeting** remained active.
The archive confirms continued PCM after marked gaps. However, subsequent
attempts still ended with bounded native-queue overflow; gap recovery alone
does not make the pipeline reliable. Four finalized attempts measured:

| Attempt | Microphone PCM | Microphone gap markers | Zoom playback PCM | End state |
| --- | --- | --- | --- | --- |
| 1 | 18.50 seconds | 593 | 24.51 seconds | Stopped normally |
| 2 | 31.38 seconds | 1,204 | 42.43 seconds | Queue overflow |
| 3 | 14.19 seconds | 778 | 26.75 seconds | Microphone queue overflow |
| 4 | 16.61 seconds | 871 | 25.67 seconds | Queue overflow |

All ten finalized WAVs were reopened read-only: PCM frame counts matched their
headers and all ten SHA-256 hashes matched the catalog. Attempts 1 and 2 contain
non-silent microphone samples. Zoom playback was nearly silent, as expected
without a remote speaker; this does not validate remote speech capture. The
user spoke a test sentence, but recognition accuracy and speaker labeling were
not evaluated. No audio or private recording identifiers were committed.

The isolated native probe and the full UI/storage path behave very differently.
The precise bottleneck is not yet isolated. Next work is to measure native queue
depth, drain latency and disk/metadata write latency under actual Flutter load;
batch bounded PCM and gap metadata writes as measurements warrant; compare
with welcome animations paused; and repeat a sustained recording before
requesting another user speech test. Missing audio must remain explicit, with
no fabricated silence or unearned continuity claims. A two-device participant
call, microphone/playback synchronization and transcript accuracy remain open.

## Primary references

- [Microsoft application loopback sample](https://learn.microsoft.com/en-us/samples/microsoft/windows-classic-samples/applicationloopbackaudio-sample/)
- [WASAPI packet clocks and flags](https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudiocaptureclient-getbuffer)
- [Endpoint loopback scope](https://learn.microsoft.com/en-us/windows/win32/coreaudio/loopback-recording)
- [Shared timer-driven capture sample](https://github.com/microsoft/Windows-classic-samples/blob/main/Samples/Win7Samples/multimedia/audio/CaptureSharedTimerDriven/WASAPICapture.cpp)
- [Buffer duration and scheduling requirements](https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudioclient-initialize)
- [Windows audio-thread scheduling](https://learn.microsoft.com/en-us/windows/win32/procthread/multimedia-class-scheduler-service)

The implementation deliberately uses selected-process loopback rather than
silently widening its scope to endpoint loopback.

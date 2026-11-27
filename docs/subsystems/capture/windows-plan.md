# Windows capture: research and implementation plan

2026-11-27 update: the Windows runner and selected-process/microphone backend
are implemented on `codex/windows-meeting-capture`. See the
[implementation and validation checkpoint](windows-app-capture.md). The plan
below records the earlier design and outstanding validation requirements.

Research checked on 2026-11-25. This is a proposal, not an implemented Windows
recorder. The current Windows evidence is a headless saved-audio test; see the
[validation status](../../validation-status.md) and
[real-audio report](../../../eval/speech/results/windows-audio-chain-2026-11-25.md).
Linux remains required. Its native validation is deferred by user direction.

## What the current code actually permits

- `apps/agp/lib/main.dart` opens `DesktopCaptureHost` only on Linux. It creates
  `DesktopSpeechRun` inside that capture branch and passes its profiles to
  settings. Windows therefore cannot reach that transcription setup through
  the current shell, even though the isolated speech path passed on Windows.
- `DesktopCaptureHost` depends directly on `LinuxCapture`, PipeWire server/node
  identities and Linux detection controls. Replacing its platform check alone
  would not implement Windows recording.
- `agp_media` already stores bounded PCM16 segments, track/epoch identities,
  caller-supplied clock anchors, gaps and interrupted finalization. Keep that
  evidence boundary instead of building a second Windows archive.
- There is no `apps/agp/windows` runner. This validation machine also lacks the
  C++ desktop toolchain, and Flutter dependency setup reported a symlink issue.
  Headless tests do not establish a buildable or usable Windows application.

## Recommended capture route

Use Windows WASAPI process loopback for the selected meeting application, with
a separate microphone track. Microsoft's sample can include a process and its
children, requires build 20348 or later, and receives silence when that tree has
no rendering streams. Probe OS support and verify the chosen audio-producing
processes rather than promising all Windows 10 versions or every Zoom build.
See [Microsoft's application-loopback sample](https://learn.microsoft.com/en-us/samples/microsoft/windows-classic-samples/applicationloopbackaudio-sample/).

This architecture would record locally without joining the meeting as a bot.
That is a proposed product behavior, not evidence of a working Zoom integration.
Zoom account access, scheduled/recurring meeting identity, cloud recordings and
provider transcripts remain separate integration work. A running app or audible
stream does not prove that the user joined a meeting, or identify its host.

Evaluate Zoom RTMS as an optional Zoom-specific integration alongside OS capture.
Zoom's November 2026 migration guide describes native audio/transcript delivery
without an additional attendee, with a public HTTPS/WebSocket backend and
Developer Pack credits. That introduces service/network dependencies distinct
from the on-computer recorder. This repository has no RTMS implementation. See
[Zoom's integration guide](https://developers.zoom.us/blueprints/migrate-bot-to-rtms/).

RTMS can auto-start in owned or attended meetings, with account/admin controls
and host permission requirements, including standing approval. Do not promise
capture in every external meeting merely because a user connected an account.
Validate host, same-account participant and external participant flows separately.
See [Zoom's host/admin controls](https://developers.zoom.us/docs/rtms/meetings/ux-host-admin-tools-ctrls/).
The native integration still has visible content-sharing disclosures; bot-free
does not mean invisible. See [Zoom's host experience](https://developers.zoom.us/docs/rtms/meetings/ux-host/).

Do not silently substitute all-system audio when app isolation fails. Endpoint
loopback records the rendering endpoint's mix and supports shared mode; expose
it as a separate, explicitly selected scope if implemented. See
[WASAPI loopback recording](https://learn.microsoft.com/en-us/windows/win32/coreaudio/loopback-recording).

Browser meetings need their own investigation: a browser process tree can
contain sound unrelated to the meeting. Do not label process capture as tab-only
capture. Verify actual Zoom, Teams and browser audio routing before listing
them as supported. Neither a product name nor a process filename proves scope.

## Keep the platform boundary small

```mermaid
flowchart LR
  W[Windows WASAPI backend] --> C[Selected tracks and capture lifecycle]
  L[Linux PipeWire backend] --> C
  C --> M[Shared media segments, gaps and clock anchors]
  M --> S[Speech and anonymous speaker evidence]
  S --> A[SQLite archive and cited answers]
```

Extract the platform-neutral discovery/selection and recording lifecycle
contract before wiring a Windows backend into the host. Preserve Linux's
server/node lifetime checks inside its adapter. A Windows process selection
needs a process-lifetime identity, not a persisted PID alone; a microphone
needs an endpoint identity. Recheck these identities at start and after loss.
Contract names and serialization require review before implementation.

Use a native worker for packet acquisition and a bounded handoff to the shared
writer. Model inference, UI updates and disk stalls must not block the audio
callback. Queue overflow becomes a reported interruption/loss, not silently
discarded audio. Keep microphone and app audio separate; do not claim that
subtracting one from the other solves echo or speaker identity.

Windows capture packets expose frame counts, device-frame positions, QPC times
in 100 ns units and silence/discontinuity/timestamp-error flags. Copy each
packet, release it promptly and drain pending packets. Translate the supplied
times into explicit media anchors; frame counts from two devices alone do not
establish synchronization. A timestamp error must not become a trusted anchor;
an unexplained discontinuity remains an unknown-duration gap. See
[IAudioCaptureClient::GetBuffer](https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudiocaptureclient-getbuffer).

Preserve the difference between a valid silent packet and missing capture.
Convert supported native formats to the archive's PCM16 representation with
explicit rate/channel accounting. Resampling must preserve a documented source
mapping. If a device reset invalidates continuity, close the old epoch and
start a new one; do not bridge a lost interval with invented timestamps.

Register for endpoint changes and release registrations on shutdown. Windows
provides notifications for removal, state and default-device changes through
`IMMNotificationClient`. AGP must decide whether to stop or request reselection;
an unrelated default-device change must not silently widen a selected route.
See [Core Audio device events](https://learn.microsoft.com/en-us/windows/win32/coreaudio/device-events).

## Implementation order and evidence required

1. Add the Windows Flutter runner, provision the desktop C++ workload, resolve
   plugin symlink setup, and build/launch a minimal app. Flutter's Windows guide
   requires the Visual Studio Desktop development with C++ workload and setup
   verification with `flutter doctor -v` and `flutter devices`. See
   [Flutter's official setup guide](https://docs.flutter.dev/platform-integration/windows/setup).
2. Separate media inspection and saved-audio transcription from live capture.
   Show speech settings without a recorder, and implement a visible audio import
   path into the shared media archive. Verify save/reopen/transcribe/cite through
   the actual Windows UI; the existing headless fixture is insufficient.
3. Extract the small capture contract with the Linux adapter still passing its
   existing controls. Implement Windows app loopback and microphone acquisition
   behind that contract, with visible scope and recording/stop controls.
4. Validate capture on the matrix below, then exercise the existing real speech
   and saved-citation path on audio captured by the Windows backend.
5. Return to the explicitly deferred Linux validation checklist before claiming
   cross-platform support. Retain both OS jobs in CI.

| Situation | Evidence required before shipping |
| --- | --- |
| Selected app plus an unrelated app playing a known signal | Selected process audio retained; unrelated signal excluded for app-only mode |
| Headphones, speakers and Bluetooth | App and microphone tracks present; echo/duplication measured rather than assumed absent |
| Microphone removal, output change, app restart or PID reuse | Correct interruption/reselection; no attachment to a different process lifetime |
| Silence, stalled callback, dropped packet and timestamp error | Distinct state; valid anchors only; declared loss visible in the saved timeline |
| Pause/resume, sleep/wake and reconnect | Explicit epochs/gaps; citations do not cross an unrecorded interval |
| Disk full, worker crash and forced shutdown | Bounded queues, recoverable finalized segments and a visible incomplete recording |
| One hour of capture on the 8 GB baseline | Complete media and measured resource use; ASR scheduled separately until coexistence is validated |
| Native Zoom, Teams and browser meetings | Test each supported version/surface; no inference of account/calendar support from captured audio |

This plan does not resolve the separate recognition/attribution quality issues.
The three-minute archived-speaker audit covered only 57.09% of the selected
human isolated-utterance interval time. Correctly saving a citation does not
certify the words, the person speaking or a provider's final answer.

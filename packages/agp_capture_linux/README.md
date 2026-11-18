# AGP Linux meeting signals and capture

The package separates meeting observations, explicitly selected PipeWire routes,
and finalized media. Discovery only inspects metadata. A recording requires a
host call to `LinuxCapture.start` with a selected target and a media segment.

## Meeting observations

| Evidence | Source | Meaning |
| --- | --- | --- |
| `MeetingPresence(application/window)` | Host-supplied application IDs or window application IDs | A recognized app is present. |
| `MeetingPresence(audioStream)` | Playback node and owning client application metadata | A recognized app has a playback stream. |
| `MeetingPresence(browserTab)` | HTTPS tab URL supplied by the host | The URL resembles a known meeting route. |
| `MeetingUnknown` | Missing signal, unavailable PipeWire graph, or browser activity with an unknown tab | The host lacks a candidate it can identify. |
| `MeetingJoined` | Explicit user confirmation or a host-supplied, independently verified provider session | The assertion applies to the supplied meeting occurrence and observation time. |

The native matcher recognizes selected Zoom, Teams and Webex application labels
and IDs. The browser matcher recognizes selected Google Meet, Zoom, Teams and
Webex routes. It keeps the canonical service label and discards tab URLs,
including room codes, usernames and query parameters. The host must supply tab
metadata through an opt-in mechanism and window/app IDs through its own
desktop integration. This package has no browser extension, compositor
integration, provider session adapter, or access to browser history,
command lines or window text.

A native app can be idle or play unrelated audio. A browser URL can be a lobby,
a background tab or a previously opened meeting. Generic browser audio can
mix tabs and carries no reliable tab identity. These signals can miss silent
meetings, new app identifiers, new URL patterns, and restricted desktop or
browser metadata. A missing signal never establishes that a call ended. A
PipeWire failure is exposed as `audioProbeAvailable == false` even when host
observations are still usable. Check support and availability separately from
meeting status.

## Desktop host interface

- Call `LinuxCapture.discover` with the fresh host hints available at the time
  of observation. Give `MeetingPresence` a provisional offer in the UI if it is
  useful. Expire stale offers, and use a host-issued occurrence ID instead of
  a provider label, title or recurring room URL. The detector never returns
  `MeetingJoined`. Set the desktop offer's `verifiedJoined` only from fresh,
  independently verified evidence for that occurrence, subject to the user's
  recording preference and the host's consent policy.
- Present `CaptureDiscovery.targets` as a source chooser and use its selected
  target values. Mic-only capture is supported for manual or in-person use.
  For an online meeting, a playback stream and a microphone can be selected
  separately. A playback target represents that stream's audio, potentially
  including other content; it is independent of the meeting offer.
- Open `MediaLibrary` at the host's durable recording root and reconcile it
  before recording. Supply a separate `SegmentSpec` per track. The supplied
  PCM format's channel count must match the target. Await each start and watch
  each `CaptureRecording.completed` for natural termination. Show starting
  until links are verified and the segment is reserved, then show recording.
  If one track fails to start, the host owns whether an already-started track
  continues or is stopped.
- On stop or graceful quit, await `stop()` on every active handle. Repeated
  stops await the same outcome. Process both explicit stops and unsolicited
  completion through the same host lifecycle. A `stopped` or `frameLimit`
  result supplies a ready `RecoveryEntry`. An `interrupted` result carries a
  `CaptureIssue` and no published asset. A startup `CaptureException` carries
  the corresponding issue. Refresh the source list after target loss or graph
  restart. Await all captures before reconciling or closing the library.
  Capture serializes its own library writes across concurrent tracks.
- A handle records one bounded segment. The host owns rollover, pause/resume,
  recording grouping, and any UI or transcription handoff. Fresh starts need
  new segment IDs and paths. After a route loss or source change, select a
  current target and use a new epoch. Account for unknown gaps and timing
  explicitly. Capture preserves passed-in timeline metadata; it supplies
  delivered frames and no hardware clock anchors or cross-track alignment.

## Audio and routing limits

Requires little-endian Linux and PipeWire's `pw-dump`, `pw-record` and
`pw-link` on PATH. The default remote is `pipewire-0`. A host can override the
remote name and runtime directory, including for a private test graph. The
supported port layouts are MONO and FL/FR on source and playback nodes exposing
explicit ports. Audio is signed 16-bit little-endian PCM at the requested
`PcmFormat` sample rate. Stream availability depends on PipeWire permissions,
port configuration and policy. [PipeWire capture options](https://docs.pipewire.org/page_man_pw-cat_1.html)

Each recorder starts with automatic routing disabled. It links explicit ports
and checks the server cookie, selected node identity, recorder ownership, port
identities and exact link set before accepting bytes, periodically while
running, and before publishing. A detected change interrupts the segment,
preserves the incomplete media through `agp_media`, and requires a fresh
start. Graph snapshots are best-effort observations. A transient change or
audio dropout between snapshots can escape detection, and the graph is assumed
to be controlled by trusted local clients. The recorder discards bytes observed
during setup and can drop buffered audio at stop. Its frame count is delivered
audio. It cannot prove continuity, silence, drift, absence of acoustic echo,
or precise time alignment with another stream. Hardware, WirePlumber policy,
portal permissions, suspend/resume and forced app termination require separate
verification. [PipeWire routing properties](https://docs.pipewire.org/page_man_pipewire-props_7.html)

## Verification

From this package directory:

```sh
dart pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test --reporter expanded test integration_test
```

[The synthetic integration test](integration_test/synthetic_capture_test.dart)
uses a temporary runtime directory, its own PipeWire socket, an explicit server
config with no hardware managers, a generated 440 Hz mono source and a generated
660/990 Hz stereo playback stream. It checks discovery, separate concurrent
tracks, exact stereo frame limit, explicit mono stop, frequency/channel
isolation, link removal, storage reconciliation, and stale target rejection.
The fixture removes its temporary media at teardown. It requires `pipewire`,
`pw-play` and the SPA `audiotestsrc` plugin in addition to the capture tools.
Browser evidence is verified using supplied fixture URLs.

# Capture and saved media in the Linux notebook

1. Open **Audio routes** in **Meetings & evidence**. Choose a microphone, one app
   playback stream, or both. **None** disables that track. Start playback in the
   other application if its stream has yet to appear.
2. Select **Save routes**. Use **Start meeting**, or accept **Start capture** on
   a meeting offer. The notebook works without a tray. The tray and GTK overlay
   use the same saved routes and recording controls.
3. Select **Stop capture**. Open **Saved media** to see the WAV segments
   grouped by recording, with track-local frame ranges and any interruption.
   **Copy WAV path** lets you open a ready segment in a local player.

AGP stores the route kind, server cookie, node serial and channel count in
`capture-routes-v1.json` in the private workspace. This is an atomic replace.
The selection survives an app restart while the same nodes are live. If a
saved route disappears, is recreated, or belongs to a previous PipeWire
server, review and save the current routes again. Damaged settings also require
a new selection. AGP checks all selected
routes before starting and blocks capture if any saved route is unavailable.
There is no default microphone, output mix, or label-based substitution.

The host polls PipeWire every two seconds. Recognized native playback metadata
can offer capture for Zoom, Teams, and Webex. The active hint keeps one
occurrence ID across polls and tolerates one missed observation. Dismissal and
the one-minute offer timeout apply to that occurrence. A later appearance
after withdrawal can create a new offer. The host does not inspect browser
tabs, window titles, command lines, or provider accounts. Playback can happen
outside a meeting, so this entrypoint offers capture and has no automatic
start control. An existing automatic-capture preference cannot turn a
presence hint into a joined-session event.

The native controls use Ayatana AppIndicator when available and a
StatusNotifier host is registered. Notebook Close hides the window only when
that host is confirmed. **Quit AGP** uses Flutter's cancelable exit path.
Without a tray host, notebook Close uses the same exit path. Graceful exit
waits for recording cleanup and media finalization before closing the
workspace.

## Local media and limits

The host uses one recording ID per start and an independent 48 kHz PCM16
timeline for each selected track. Each recorder and its PipeWire links stay
open while the host commits WAVs of up to 1,440,000 frames (30 seconds of
PCM) under `workspace-v1/media/<session-id>/<track-id>/`. Stop and graceful
quit commit a nonempty tail. Disk use grows with the recording duration.

If a track fails, AGP stops the recording and finishes the other selected
tracks. The failed track retains its earlier WAVs and any uncommitted
`.wav.partial`. Saved media verifies SHA-256 and shows an unknown-duration
gap after the last contiguous validated frame, including after a process
crash between segments. Recovery can promote a sealed, already-renamed WAV.
A partial remains unavailable for playback.

The playback track can include other audio from the selected app. The
microphone can pick up room audio or playback from speakers. Frame indices
are specific to each track. AGP does not synchronize or transcribe these
files. Saved media is available while capture is idle.

Install PipeWire's `pw-dump`, `pw-link`, and `pw-record` and util-linux
`setpriv` with `--pdeathsig`. The parent-death signal closes the recorder
and its links if the host dies. Graph snapshots can miss very short route
changes, and an upstream overrun can drop audio. The private graph test
checks sample continuity across specific joins. Hardware, Wayland, extended
storage stalls, and power loss were outside that test.

## Reproduce against an isolated graph

From the repository root, copy the source to a temporary directory and build
the default app entrypoint there. The verifier requires Xvfb, xauth,
`dbus-run-session`, `xwininfo`, Python 3 with PyGObject and Pillow, the X11
and XTest libraries, Tesseract with English data, the Ayatana AppIndicator GTK
runtime, and PipeWire with `pw-play` and the SPA `audiotestsrc` plugin.

```sh
capture_check=$(mktemp -d /tmp/agp-capture-check.XXXXXX)
rsync -a --exclude=.git --exclude=.dart_tool --exclude=build \
  --exclude=ephemeral --exclude=.flutter-plugins-dependencies ./ "$capture_check/src/"
(
  cd "$capture_check/src/apps/agp"
  flutter pub get --enforce-lockfile
  flutter test test/desktop_capture_test.dart
  flutter test --no-pub tool/desktop_capture_rollover_test.dart
  flutter build linux --release --no-pub
  /usr/bin/python3 tool/verify_desktop_capture.py \
    build/linux/x64/release/bundle/agp "$capture_check/results"
)
```

The verifier starts a private X display, session bus and PipeWire daemon
with no hardware manager. It generates a mono 440 Hz source and a synthetic
Zoom playback stream at 660 Hz left and 990 Hz right. It sends real notebook,
overlay, and tray actions to the release entrypoint. Each ready WAV is checked
against the catalog frame count and SHA-256, and its last 100 ms is checked
for the expected tones and channel isolation. It checks that a removed route
leaves an interrupted catalog entry and a partial file, and that a recreated
stream with the same label requires explicit reselection. The results
directory contains screenshots, app logs, a media JSON report, and copies of
the verified synthetic WAVs. The private workspace is removed at teardown.

The original Linux x64 release run produced five ready WAVs and one interrupted
playback entry. The first stop saved 79,872 microphone frames and 69,632
stereo playback frames. The route-loss run saved the microphone track and
kept the lost playback track partial. A new stream with the same name
produced a fresh presence offer and required another explicit selection.
After an overlay start, tray quit finalized both tracks and exited cleanly.
The synthetic tones stayed in their expected channels, and all five ready
files matched their catalog SHA-256.


The short-segment host test uses the same private graph and confirms that
quit during the fourth writer reopens as one recording with three full WAVs
and a shorter fourth WAV. The [capture package tests](../../../packages/agp_capture_linux/README.md)
also check recorder and link identity, sample continuity at three joins,
and recovery after route loss, write failure, and SIGKILL.

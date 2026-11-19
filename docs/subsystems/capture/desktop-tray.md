# Capture and saved media in the Linux notebook

1. Open **Audio routes** in **Meetings & evidence**. Choose a microphone, one app
   playback stream, or both. **None** disables that track. Start playback in the
   other application if its stream has yet to appear.
2. Select **Save routes**. Use **Start meeting**, or accept **Start capture** on
   a meeting offer. The notebook works without a tray. The tray and GTK overlay
   use the same saved routes and recording controls.
3. Select **Stop capture**. Open **Saved media** to see each track, its status,
   duration, and WAV path. **Copy WAV path** lets you open a ready file in a
   local player. Interrupted tracks show their session ID and have no ready
   WAV. If one route fails, another route can still produce a ready WAV.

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

The Linux entrypoint opens the capture host in the AGP workspace. The host
opens and reconciles the `agp_media` catalog on demand, then uses a separate
48 kHz PCM16 WAV for every selected track under
`workspace-v1/media/<session-id>/`. Each track gets its own channel layout.
Stop, detected route loss, or the first track reaching 16 million frames ends
the session. A track whose route could no longer be verified can leave a
`.wav.partial` file, which the catalog reports as interrupted. Valid sibling
tracks can finish. **Saved media** revalidates ready files using their catalog
metadata and SHA-256 and shows missing or corrupt files if applicable.

The playback track is the selected app stream, which can include unrelated
audio. The microphone can pick up room audio or playback from speakers. AGP
does not mix, synchronize, or transcribe these files in this workflow. Each
start creates a new session. Tracks are bounded to about 5 minutes 33 seconds
at 48 kHz, with no rollover. The saved-media dialog is available while capture
is idle. PulseAudio-only systems, unsupported channel layouts, and PipeWire
graphs with inaccessible ports can prevent capture. Install the PipeWire
tools `pw-dump`, `pw-link`, and `pw-record`.

Route verification uses graph snapshots. Very short route changes between
snapshots, hardware pause/resume, acoustic isolation, and Wayland overlay
behavior were not verified. Forced termination can interrupt a write and
does not guarantee recorder cleanup or WAV finalization. See
[agp_capture_linux](../../../packages/agp_capture_linux/README.md) and
[agp_media](../../../packages/agp_media/README.md) for their storage and
routing contracts.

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

The Linux x64 release run produced five ready WAVs and one interrupted
playback entry. The first stop saved 79,872 microphone frames and 69,632
stereo playback frames. The route-loss run saved the microphone track and
kept the lost playback track partial. A new stream with the same name
produced a fresh presence offer and required another explicit selection.
After an overlay start, tray quit finalized both tracks and exited cleanly.
The synthetic tones stayed in their expected channels, and all five ready
files matched their catalog SHA-256.

# Desktop meeting records

Open **Meeting records** from the desktop shell. Create a meeting with a unique
name, choose a finalized recording, and save the full recording or one or more
intervals. Use **Edit intervals** to adjust the selected recording and
**Remove from meeting** to detach it. These edits preserve that recording's
memberships in other meetings.

The picker offers one recording per rolling capture. You can save one
interval that crosses any number of WAV boundaries. The recording view
shows each track's known frames and any gap. Each saved interval lists the
frames it covers on each available track and how many WAVs contain those
frames. For example, an interval from 29 to 31 seconds can cover two
microphone WAVs and only the last second of the first playback WAV if
playback has an unknown-length gap from 30 seconds onward.

Seconds are measured from each track's own frame zero. The organizer uses
the longest known track to bound edits and calculates coverage independently
at each track's sample rate. The display does not imply synchronized tracks
or wall-clock time. Coverage ends at the first gap, missing or corrupt WAV,
or other break in a track. Later WAVs stay at their original frame positions
in **Saved media**. The organizer does not stitch them onto the known
prefix. Partials and unmapped epochs contribute no time.

Each interval shows its projected transcript spans using recording-local
time. When a source span crosses an interval boundary, the row shows the
covered time along with the full source span time and text. Empty intervals
show that no transcript segments are available. Saved intervals and
transcript spans can still be reviewed if media becomes unavailable.

## Speaker actions

- **Correct this span** changes the existing source span's assignment to an
  existing cluster on the same recording, or clears its assignment. Select
  a cluster visible in this meeting, or enter an exact existing local cluster
  ID. The correction keeps the source text and timing. Every projection of
  that source span, including projections in another meeting, reads the
  correction.
- **Confirm speaker for cluster** saves a user-entered name or person ID for
  the selected recording-local cluster in the selected meeting. A label
  such as “Speaker A” can appear in different recordings with independent
  confirmations.
- **Clear cluster confirmation** removes that meeting's mapping for the
  cluster and leaves all source span assignments in place.

There is no transcription or diarization action in this organizer. New capture
assets can be grouped before any transcript producer writes segments. The
desktop notebook's imported-text catalog and its evidence store are separate.

## Storage and media

The organizer reads the full reconciled catalog through
`DesktopCaptureHost.inspectMedia`. A durable track reservation identifies
rolling media by its session, track and epoch. All reserved tracks for a
session share the recording ID `capture/<session-id>`. The catalog's verified
ready or recovered WAVs supply frame ranges. Each projected range is
half-open and can be converted to a WAV offset by subtracting that WAV's
`startFrame`. The organizer rounds the maximum duration up to a whole
millisecond and clips coverage at the exact last frame.

Pre-rollover WAVs keep their original `SegmentSpec.identity` recording IDs
and zero-based WAV timelines. If an earlier app version already saved an
edit under a rolling chunk's WAV identity, that saved view is still
available in its meeting. The picker offers the capture for new groupings.
No membership, transcript span, speaker correction, or confirmation is
copied to the capture or reinterpreted at a different offset.

`meeting-records-v1.sqlite` lives directly in the existing workspace directory.
The domain's meeting ID holds the user-entered display name. The controller
uses the store's created-meeting feed, revision-checked membership replacement,
segment update, and meeting-local track confirmation. It opens and closes a
SQLite connection per worker-isolate operation. The capture host retains
exclusive ownership of the media library. If capture is active, use **Refresh**
after it stops to load the finalized inventory.

## Desktop entry point

Open **Meeting records** in the notebook toolbar. The organizer uses the same capture host and workspace as the capture panel.

The button opens its own route and creates the controller on demand. There
is no new startup or shutdown work for the shell.

## Verification

From `apps/agp`, run `flutter test test/desktop_meeting_records_test.dart`.
The tests exercise the persisted catalog through the desktop capture host,
including independent mono and stereo tracks at 48 kHz, rollover, an unclosed
reservation with a partial WAV, a missing middle WAV, and reopen. They check
exact frame coverage, revision conflicts, and historical edits.

To verify the normal Linux release entry point, build from a temporary
source copy. The verifier needs Xvfb, xauth, a private D-Bus session, X11
and XTest, `xwininfo`, Python 3 with PyGObject and Pillow, and Tesseract with
English data. It uses a fresh workspace and persisted synthetic PCM, with no
audio device or running PipeWire graph.

```sh
organizer_check=$(mktemp -d /tmp/agp-organizer-check.XXXXXX)
mkdir "$organizer_check/src"
git archive HEAD | tar -x -C "$organizer_check/src"
(
  cd "$organizer_check/src/apps/agp"
  flutter pub get --enforce-lockfile
  flutter build linux --release --no-pub
  /usr/bin/python3 tool/verify_desktop_organizer.py \
    build/linux/x64/release/bundle/agp "$organizer_check/results"
)
```

The verifier opens **Meeting records**, checks a saved speaker correction,
creates a meeting, selects the rolling capture, and saves 29–31 seconds.
It checks the per-track coverage and playback gap in the window, verifies
the saved membership and archived edits in SQLite, then closes and
relaunches AGP to check that they reopen. The results directory holds the
screenshots and app logs.

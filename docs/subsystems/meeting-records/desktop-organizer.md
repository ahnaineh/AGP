# Desktop meeting records

Open **Meeting records** from the desktop shell. Create a meeting with a unique
name, choose a finalized recording, and save the full recording or one or more
intervals. Use **Edit intervals** to adjust the selected recording and
**Remove from meeting** to detach it. These edits preserve that recording's
memberships in other meetings.

The recording picker switches between independent timelines. Every WAV starts
at 0 seconds in this view. Each interval shows its projected transcript spans
using recording-local time. When a source span crosses an interval boundary, the
row shows the covered time along with the full source span time and text.
Empty intervals show that no transcript segments are available. Saved intervals
and transcript spans can still be reviewed when the WAV is unavailable.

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

The host supplies the reconciled inventory from `DesktopCaptureHost.inspectMedia`.
Only positive-frame ready or recovered entries are candidates for grouping.
The recording ID is `SegmentSpec.identity` and registration uses the finalized
frame count and sample rate. Duration is rounded up to the next whole
millisecond when a frame ends between millisecond boundaries. The exact frame
metadata remains in the media catalog. The organizer neither shifts times by
`startFrame` nor infers a common clock from route, epoch, or session IDs.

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

From `apps/agp` after dependency resolution, run
`flutter test test/desktop_meeting_records_test.dart`. The tests create local
synthetic PCM through `MediaLibrary`, group two recordings, reopen the stores,
and verify transcript projection, stale revisions, and correction isolation.
The widget test exercises the route and the grouping and speaker actions.

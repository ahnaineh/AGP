# agp_media

Pure Dart storage and restart recovery for managed recording segments. This is a
permanent, independently testable package; it has no dependencies on Flutter,
`agp_memory`, `agp_agent`, `agp_chat`, capture APIs or inference providers.

## Host boundary

The host supplies an explicit durable **recording library root** to
`MediaLibrary.open(libraryRoot: Directory(...))`. The package creates a private
Drift/SQLite catalog at `.agp-media.sqlite` in that root, next to user media, so
identity reservations and recovery do not depend on a concurrent subsystem's
schema. This follows the repository's selected Drift layer and pending/file/ready
protocol. The host should run the owner off its UI isolate. Schema version 2 adds a track-run table alongside the existing assets. Opening
a version 1 catalog migrates it in place.

Use one owner per root, in one isolate. An OS advisory lock excludes cooperating
processes; an in-isolate guard also rejects duplicate owners and concurrent calls.
Other isolates in the same process must communicate with the owner, not open the
same library. Do not share a root with noncooperating writers. Roots are trusted
local directories: existing symlinks in asset/catalog paths are rejected, but
portable Dart filesystem APIs do not prevent hostile concurrent symlink swaps,
hard-link attacks or a native writer ignoring the advisory lock.

```dart
final library = await MediaLibrary.open(libraryRoot: recordingLibrary);
try {
  final segment = await library.begin(SegmentSpec(
    sessionId: 'meeting1', trackId: 'mic', epochId: 'deviceEpoch1',
    segmentId: 'segment1', relativePath: 'meeting1/mic-1.wav',
    format: PcmFormat(sampleRate: 48000, channels: 1),
    startFrame: 0, maxFrames: 480000,
    anchors: [TimelineAnchor(
      frame: 0, clockId: 'capture-monotonic', microseconds: 42000,
    )],
  ));
  await segment.write(interleavedPcmBytes);
  final ready = await segment.finalize();
  // Only ready/recovered entries may be handed to downstream consumers.
} finally {
  await library.close();
}
```

Supported input is **signed PCM16 little-endian**, mono or stereo, integer sample
rates 8,000 through 192,000 Hz. The public format constructor rejects other bit
depths/channel counts/rates. PCM bytes have no self-describing format: the caller
must declare their actual encoding. No resampling/conversion occurs. Output is a
canonical 44-byte RIFF/WAVE PCM header plus interleaved PCM frames. A segment is
bounded by caller `maxFrames` (1..16,000,000); each write is at most 1 MiB and must
contain whole frames. Hashing streams the file; the segment is never buffered in
full. Empty finalization is rejected. Write and finalize failures close/poison
that writer and preserve its partial and all completed assets. Reservations are
never reused after an interruption; use a new segment ID/path.

IDs are explicit, case-sensitive session/track/epoch/segment tokens. Paths are
portable, normalized relative POSIX `.wav` paths with conservative components;
absolute, drive, traversal, backslash, hidden and Windows device paths are
rejected. Existing files are never intentionally overwritten. The root itself
may be a caller-selected symlink and is canonicalized on open.

## Timeline contract for a future native helper

The helper must send explicit session, track, epoch and segment IDs, declared PCM
format, epoch-local `startFrame`, bounded segment size and PCM chunks. A new
device clock/reconnect requires a new caller-selected epoch. Anchors pair an
explicit epoch frame with an observed clock ID/time in microseconds. Gaps specify
a discontinuity before an epoch frame, a reason, and an optional known duration;
null means unknown. Lists and all metadata are immutable and stored verbatim.
Anchors/gaps must fall inside the actual finalized frame interval (end boundary
included). They do not insert silence, shift frame indices or establish clock
alignment. This package never extrapolates timestamps, aligns two tracks, or
adds an audio offset to a meeting start. The host/ASR adapter must supply any
needed mapping and handle unknown timing explicitly.

The helper should stream bounded PCM chunks **to the Dart owner**, await write
completion for backpressure, report discontinuities/anchors when constructing
each segment, and request finalize at segment boundaries. It must not directly
write the catalog or rename files. This PR provides no helper executable or IPC
protocol, capture, permissions, meeting detection, ASR or model management.

## Commit and recovery protocol

1. SQLite commits a unique identity/path reservation with immutable metadata in
   `pending` state before file creation.
2. The writer creates `<relative>.partial`, writes a placeholder header, and
   accepts bounded, frame-aligned PCM chunks.
3. Finalize patches header lengths, flushes and closes the handle, then rereads
   the canonical header and file/frame length and computes SHA-256 of the entire
   WAV. SQLite commits frame count/hash as `sealed`.
4. Rename within the same root to the final `.wav` name; SQLite commits `ready`.

On restart call `reconcile()` before exposing assets. It inspects every catalog
entry and revalidates final bytes even for `ready` records:

| State | Meaning |
| --- | --- |
| `ready` | Final WAV matches stored format, frame count and SHA-256. |
| `recovered` | Sealed file was renamed before the ready commit; verified and committed ready now. Next pass returns ready. |
| `interrupted` | Only a partial exists. Never promoted, even if a sealed partial looks complete. |
| `missing` | No final or partial file exists for the reservation. |
| `corrupt` | Final WAV is invalid, differs from its hash, has no seal, conflicts with a partial, or has an unsafe path. |

Rolling capture can reserve a track epoch with `beginTrack()` before opening
a segment and finish it with `endTrack()` after the writers settle.
`reconcileCatalog()` includes these reservations and their terminal gaps.
The gap starts at the end of the validated contiguous prefix in that track,
including any recovered sealed WAV. Its duration is unknown. A reservation
that was open at process exit surfaces an interruption even if the crash
occurred between writers and created no partial. Version 1 assets retain
their original metadata and have no track-run status.

Reconciliation never deletes files or repairs/truncates an incomplete WAV.
Uncatalogued files are left untouched and are never exposed as ready. There is
no deletion, import, retention, backup, library-move or salvage API. A corrupt
ready row can still say ready internally: consumers must use current validated
reconciliation results, not directly query the private catalog. Returned results
are point-in-time evidence; external edits can invalidate them afterward.

SQLite uses FULL synchronous durability. File flush and same-filesystem rename
support process-crash recovery; portable Dart does not expose directory fsync,
so this is **not a power-loss/filesystem-failure durability guarantee**. Catalog
loss requires a separate backup policy; hashes detect changes, not authenticity.
Local Linux execution is verified; Windows CI is configured but is not a claim
of tested Windows capture or production acceptance.

## Verification and generated fixture demo

```sh
dart pub get --enforce-lockfile
dart run build_runner build
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test --reporter expanded
dart run example/recovery_demo.dart /tmp/new-agp-media-library
```

The demo uses generated silence and preserves the fixture library. It injects
an exception after rename and abandons a second writer before finalization.
Before opening SQLite, the test suite builds `test/fixtures/crash_writer.dart`
once with `dart build cli` into its own temporary bundle. It launches that native
executable directly for each crash and owner-lock check, then removes the bundle.
This keeps the worker's SQLite asset separate from the test runner and avoids
nested `dart run` bundling attempts against a loaded Windows DLL. A failed worker
build fails the suite; none of the crash boundaries are skipped.

Tests additionally terminate child processes at file/metadata boundaries
without running close/finally, inject a disk-write error, and verify corruption,
unsafe paths, identity conflicts, format/frame bounds and preservation of earlier
completed audio. These are synthetic fixtures, not microphone/device evidence.

For observed native executable output and platform limits, see [verification](docs/verification.md).

To package the fixture CLI with SQLite, use `dart build cli --target example/recovery_demo.dart` and retain the whole generated bundle.

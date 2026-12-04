import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';

import 'desktop_notes.dart';
import 'desktop_transcription_identity.dart';

typedef SavedCapture = ({
  String id,
  DateTime startedAt,
  int available,
  int unavailable,
  int gaps,
  RecordingTranscription? status,
});

/// Lists finalized recordings that can be sent for transcription.
final class DesktopSavedRecordings {
  DesktopSavedRecordings({
    required this.memory,
    required this.inspectMedia,
    this.notes,
  });

  final MemoryStore memory;
  final Future<MediaCatalog?> Function() inspectMedia;
  final DesktopNotes? notes;

  Future<List<SavedCapture>> recordings() async {
    final catalog = await inspectMedia();
    if (catalog == null) return [];
    final recordings = <SavedCapture>[];
    for (final session
        in catalog.segments.map((e) => e.spec.sessionId).toSet()) {
      final startedAt = captureStartedAt(session);
      if (startedAt == null) continue;
      final entries = catalog.segments.where(
        (e) => e.spec.sessionId == session,
      );
      final available = entries.where(playableTranscriptionWav).length;
      final damaged = entries.any(damagedTranscriptionWav);
      final saved = notes?.transcriptionState(session);
      final status = saved?.isIncomplete == true
          ? saved
          : damaged
          ? RecordingTranscription.damaged
          : available > 0 && saved == RecordingTranscription.damaged
          ? RecordingTranscription.retry
          : saved;
      if (await memory.isMeetingDeleted(session) &&
          !await memory.audioKeptByMeetingReset(session)) {
        if (!await memory.meetingDeletedByRetention(session)) continue;
        final bound = await memory.boundCaptureWavs(session);
        final untranscribed = entries.any(
          (entry) =>
              playableTranscriptionWav(entry) &&
              !bound.contains(entry.spec.identity),
        );
        if (!untranscribed && status?.isIncomplete != true) continue;
      }
      recordings.add((
        id: session,
        startedAt: startedAt,
        available: available,
        unavailable: entries.length - available,
        status: status,
        gaps:
            entries.fold(0, (count, e) => count + e.spec.gaps.length) +
            catalog.tracks
                .where((t) => t.sessionId == session && t.gap != null)
                .length,
      ));
    }
    return recordings..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }
}

/// Finds older bindings without using transcript timestamps. The old batch
/// receipt can prove an exact file set even when a missing WAV was restored.
Future<({Set<String> wavs, Map<String, String> sources, bool legacy})>
captureWavBindings(
  MemoryStore memory,
  String recordingId,
  String meetingId,
  List<RecoveryEntry> entries,
) async {
  final bound = await memory.boundCaptureWavs(recordingId);
  if (bound.isNotEmpty) {
    return (wavs: bound, sources: const <String, String>{}, legacy: false);
  }
  final sources = await memory.legacyCaptureSources(meetingId);
  final checkpoint = await memory.legacyCaptureWindowHash(meetingId);
  if (sources.isEmpty && checkpoint == null) {
    return (wavs: bound, sources: const <String, String>{}, legacy: false);
  }
  final playable = entries.where(playableTranscriptionWav).toList()
    ..sort((a, b) => a.spec.identity.compareTo(b.spec.identity));
  List<RecoveryEntry>? proven;
  if (checkpoint != null && !sources.any((id) => id.contains('/live/'))) {
    for (final candidate in _legacyBatchCandidates(playable)) {
      final fingerprint = transcriptionDigest([
        for (final entry in candidate)
          [entry.spec.toJson(), entry.sha256, entry.frames],
      ]);
      if (memory.matchesLegacyCaptureWindow(checkpoint, fingerprint)) {
        proven = candidate;
        break;
      }
    }
  }
  final explicit = <String, String>{};
  for (final source in sources) {
    final parts = source.split('/');
    if (parts.length != 7) continue;
    for (final entry in entries) {
      final spec = entry.spec;
      if (spec.trackId == parts[2] &&
          spec.epochId == parts[3] &&
          spec.segmentId == parts[4]) {
        explicit[source] = spec.identity;
        break;
      }
    }
  }
  if (proven == null &&
      sources.isNotEmpty &&
      explicit.length == sources.length) {
    return (wavs: explicit.values.toSet(), sources: explicit, legacy: true);
  }
  // An ambiguous historical transcript must never cause old audio to be sent.
  final protected = proven ?? entries;
  final mapped = <String, String>{};
  for (final source in sources) {
    final parts = source.split('/');
    if (parts.length != 7) continue;
    final route = protected.where(
      (entry) =>
          entry.spec.trackId == parts[2] && entry.spec.epochId == parts[3],
    );
    final exact = route.where((entry) => entry.spec.segmentId == parts[4]);
    if (exact.length == 1) {
      mapped[source] = exact.single.spec.identity;
    } else if (route.length == 1) {
      mapped[source] = route.single.spec.identity;
    }
  }
  return (
    wavs: {for (final entry in protected) entry.spec.identity},
    sources: mapped,
    legacy: true,
  );
}

Iterable<List<RecoveryEntry>> _legacyBatchCandidates(
  List<RecoveryEntry> playable,
) sync* {
  yield playable;
  // Old batches usually failed while one WAV was absent. Bound the migration
  // search and protect all files when a historical set cannot be proven.
  if (playable.length > 64) return;
  for (var i = 0; i < playable.length; i++) {
    yield [...playable.take(i), ...playable.skip(i + 1)];
    if (i > 0) yield playable.sublist(0, i);
  }
  for (final entry in playable) {
    yield [entry];
  }
}

bool playableTranscriptionWav(RecoveryEntry entry) =>
    entry.isPlayable && (entry.frames ?? 0) > 0 && entry.sha256 != null;

bool damagedTranscriptionWav(RecoveryEntry entry) =>
    entry.state == RecoveryState.missing ||
    entry.state == RecoveryState.corrupt ||
    entry.state == RecoveryState.interrupted;

String recordingIdForMeeting(Meeting meeting) =>
    meeting.recordingId ?? meeting.id;

DateTime? captureStartedAt(String id) {
  final micros = _captureMicros(id);
  if (micros == null) return null;
  try {
    return DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);
  } on RangeError {
    // A timestamp outside DateTime's range is not a capture we made.
    return null;
  }
}

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isLowerHexDigit(int code) =>
    (code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x66);

int? _captureMicros(String id) {
  const prefix = 'capture-';
  if (!id.startsWith(prefix)) return null;
  final separator = id.indexOf('-', prefix.length);
  if (separator <= prefix.length || separator == id.length - 1) return null;
  final micros = id.substring(prefix.length, separator);
  if (!micros.codeUnits.every(_isAsciiDigit) ||
      !id.codeUnits.skip(separator + 1).every(_isLowerHexDigit)) {
    return null;
  }
  return int.tryParse(micros);
}

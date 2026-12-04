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

/// Recovers legacy ownership from archived passages and exact checkpoints.
/// The old merged-batch format stored capture offsets on its passages.
Future<
  ({
    Set<String> wavs,
    Map<String, String> sources,
    Set<String> trustedProofs,
    bool legacy,
  })
>
captureWavBindings(
  MemoryStore memory,
  String recordingId,
  String meetingId,
  List<RecoveryEntry> entries, {
  Map<String, String> notesProofs = const {},
}) async {
  final bound = await memory.boundCaptureWavs(recordingId);
  if (bound.isNotEmpty ||
      (await memory.recordedPartialWavs(recordingId)).isNotEmpty) {
    return (
      wavs: bound,
      sources: const <String, String>{},
      trustedProofs: const <String>{},
      legacy: false,
    );
  }
  final sources = await memory.legacyCaptureSources(meetingId);
  final checkpoint = await memory.legacyCaptureWindowHash(meetingId);
  final mapped = <String, String>{};
  final protected = <String>{};
  for (final source in sources.entries) {
    final parts = source.key.split('/');
    if (parts.length != 7) continue;
    final route = entries.where(
      (entry) =>
          entry.spec.trackId == parts[2] && entry.spec.epochId == parts[3],
    );
    final explicit = route
        .where(
          (entry) =>
              entry.spec.segmentId == parts[4] ||
              parts.last.startsWith(
                '${transcriptionDigest([entry.spec.identity])}-',
              ),
        )
        .toList();
    final (start, end) = source.value;
    final matching = explicit.isNotEmpty
        ? explicit
        : [
            for (final entry in route)
              if (start == null ||
                  end == null ||
                  (start * entry.spec.format.sampleRate <
                          (entry.spec.startFrame +
                                  (entry.frames ?? entry.spec.maxFrames)) *
                              1000 &&
                      end * entry.spec.format.sampleRate >
                          entry.spec.startFrame * 1000))
                entry,
          ];
    if (matching.isEmpty && route.length == 1) matching.add(route.single);
    if (matching.length == 1) {
      mapped[source.key] = matching.single.spec.identity;
    }
    protected.addAll(matching.map((entry) => entry.spec.identity));
  }

  final playable = entries.where(playableTranscriptionWav).toList()
    ..sort((a, b) => a.spec.identity.compareTo(b.spec.identity));
  final verified = <String>{};
  String fingerprint(Iterable<RecoveryEntry> files) => transcriptionDigest([
    for (final entry in files)
      [entry.spec.toJson(), entry.sha256, entry.frames],
  ]);
  bool matchesPrimary(Iterable<RecoveryEntry> files) =>
      checkpoint != null &&
      memory.matchesLegacyCaptureWindow(checkpoint, fingerprint(files));
  final exactBatch = playable.isNotEmpty && matchesPrimary(playable);
  final receipted = playable
      .where((entry) => notesProofs[entry.spec.relativePath] == entry.sha256)
      .toList();
  final receiptFingerprint = fingerprint(receipted);
  final exactLegacyRepair =
      receipted.isNotEmpty &&
      await memory.matchesCaptureWindow(
        '$meetingId/diarized-repair/$receiptFingerprint',
        receiptFingerprint,
      );
  for (final entry in playable) {
    final spec = entry.spec;
    final noteMatches = notesProofs[spec.relativePath] == entry.sha256;
    final fileFingerprint = fingerprint([entry]);
    final explicitRepair =
        noteMatches &&
        await memory.matchesCaptureWindow(
          '$meetingId/diarized-repair/$fileFingerprint',
          fileFingerprint,
        );
    final exact =
        exactBatch ||
        matchesPrimary([entry]) ||
        explicitRepair ||
        (exactLegacyRepair && noteMatches);
    if (exact) protected.add(spec.identity);
    if (noteMatches && (mapped.containsValue(spec.identity) || exact)) {
      verified.add(spec.identity);
    }
  }
  return (
    wavs: protected,
    sources: mapped,
    trustedProofs: verified,
    legacy: protected.isNotEmpty,
  );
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

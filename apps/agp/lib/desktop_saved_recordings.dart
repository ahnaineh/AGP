import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';

import 'desktop_notes.dart';
import 'desktop_retention_clock.dart';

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
    final now = processRetentionClock.sample(preview: true).time;
    for (final session
        in catalog.segments.map((e) => e.spec.sessionId).toSet()) {
      final startedAt = captureStartedAt(session);
      if (startedAt == null) continue;
      final entries = catalog.segments.where(
        (e) => e.spec.sessionId == session,
      );
      final available = entries.where(playableTranscriptionWav).length;
      final damaged = entries.any(damagedTranscriptionWav);
      if (damaged) {
        notes?.recordAudioDamage(session, now);
      } else if (available != 0) {
        notes?.seeRestoredAudio(session, now);
      }
      final status = notes?.transcriptionState(session);
      if (await memory.isMeetingDeleted(session) &&
          !await memory.audioKeptByMeetingReset(session) &&
          !(status == RecordingTranscription.incompleteDamaged &&
              await memory.meetingDeletedByRetention(session))) {
        continue;
      }
      recordings.add((
        id: session,
        startedAt: startedAt,
        available: available,
        unavailable: entries.length - available,
        status: status ?? (damaged ? RecordingTranscription.damaged : null),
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

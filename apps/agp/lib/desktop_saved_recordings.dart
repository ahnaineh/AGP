import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';

typedef SavedCapture = ({
  String id,
  DateTime startedAt,
  int available,
  int unavailable,
  int gaps,
});

/// Lists finalized recordings that can be sent for transcription.
final class DesktopSavedRecordings {
  DesktopSavedRecordings({required this.memory, required this.inspectMedia});

  final MemoryStore memory;
  final Future<MediaCatalog?> Function() inspectMedia;

  Future<List<SavedCapture>> recordings() async {
    final catalog = await inspectMedia();
    if (catalog == null) return [];
    final recordings = <SavedCapture>[];
    for (final session
        in catalog.segments.map((e) => e.spec.sessionId).toSet()) {
      final startedAt = captureStartedAt(session);
      if (startedAt == null ||
          (await memory.isMeetingDeleted(session) &&
              !await memory.audioKeptByMeetingReset(session))) {
        continue;
      }
      final entries = catalog.segments.where(
        (e) => e.spec.sessionId == session,
      );
      final available = entries.where(_available).length;
      if (available == 0) continue;
      recordings.add((
        id: session,
        startedAt: startedAt,
        available: available,
        unavailable: entries.length - available,
        gaps:
            entries.fold(0, (count, e) => count + e.spec.gaps.length) +
            catalog.tracks
                .where((t) => t.sessionId == session && t.gap != null)
                .length,
      ));
    }
    return recordings..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }

  static bool _available(RecoveryEntry e) =>
      e.isPlayable && (e.frames ?? 0) > 0 && e.sha256 != null;
}

const _resetRetrySuffix = '-retained-audio';

String resetRetryMeetingId(String id, [int generation = 0]) => generation == 0
    ? '$id$_resetRetrySuffix'
    : '$id$_resetRetrySuffix-$generation';

String recordingIdForMeeting(String id) {
  final index = id.lastIndexOf(_resetRetrySuffix);
  if (index < 0) return id;
  final suffix = id.substring(index + _resetRetrySuffix.length);
  return suffix.isEmpty ||
          (suffix.startsWith('-') && int.tryParse(suffix.substring(1)) != null)
      ? id.substring(0, index)
      : id;
}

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

import 'dart:convert';

import 'package:agp_memory/agp_memory.dart' show parseTimestamp;

import 'subtitle_import.dart';
import 'transcript_limits.dart';

typedef HeaderTranscript = ({
  String title,
  DateTime startedAt,
  String timezone,
  List<SubtitleTurn> turns,
});

const _lastTurnLengthMs = 2000;
final _headerLine = RegExp(r'^([a-z_]+):\s*(.*)$');
final _turnLine = RegExp(
  r'^\[(\d{1,2}:\d{2}(?::\d{2})?(?:[.,]\d{1,3})?)\]\s*([^:]+):\s*(.+)$',
);

/// Reads a meeting header and one speaker turn per timed line.
///
/// Returns null for ordinary text. A recognized header with invalid metadata
/// or turns reports a format error so it cannot silently lose its timings.
HeaderTranscript? parseHeaderTranscript(String raw) {
  final lines = LineSplitter.split(raw).iterator;
  final header = <String, String>{};
  var hasDivider = false;
  while (lines.moveNext()) {
    final line = lines.current.trim();
    if (line == '---') {
      hasDivider = true;
      break;
    }
    final field = _headerLine.firstMatch(line);
    if (field == null) return null;
    header[field[1]!] = field[2]!;
  }
  final title = header['title'];
  final timestamp = header['started_at'];
  if (!hasDivider || title == null || timestamp == null) {
    return null;
  }
  if (!transcriptFits(raw)) {
    throw const FormatException(transcriptAdmissionMessage);
  }
  if (title.isEmpty) {
    throw const FormatException('Enter a title in the transcript header.');
  }
  final DateTime startedAt;
  try {
    startedAt = parseTimestamp(timestamp);
  } on FormatException {
    throw const FormatException(
      'The transcript header needs a valid started_at with Z or a UTC offset.',
    );
  }
  final timezone = header['timezone'];
  final passages = <({int startMs, String speaker, String text})>[];
  while (lines.moveNext()) {
    final line = lines.current.trim();
    if (line.isEmpty) continue;
    final match = _turnLine.firstMatch(line);
    final start = match == null ? null : parseSubtitleTimestamp(match[1]!);
    final speaker = match?[2]?.trim();
    if (start == null || speaker == null || speaker.isEmpty) {
      throw const FormatException(
        'Use [time] Speaker: text for each timed transcript line.',
      );
    }
    if (passages.isNotEmpty && start < passages.last.startMs) {
      throw const FormatException('Transcript times must be in order.');
    }
    passages.add((startMs: start, speaker: speaker, text: match![3]!));
  }
  if (passages.isEmpty) {
    throw const FormatException('The transcript has no timed turns.');
  }
  return (
    title: title,
    startedAt: startedAt,
    timezone: timezone == null || timezone.isEmpty ? 'UTC' : timezone,
    turns: List.unmodifiable([
      for (final (index, passage) in passages.indexed)
        _asTimedTurn(
          passage,
          index + 1 < passages.length
              ? passages[index + 1].startMs
              : passage.startMs + _lastTurnLengthMs,
        ),
    ]),
  );
}

SubtitleTurn _asTimedTurn(
  ({int startMs, String speaker, String text}) passage,
  int endMs,
) => (
  startMs: passage.startMs,
  endMs: endMs,
  speaker: passage.speaker,
  text: passage.text,
  cues: [
    (
      startChar: 0,
      endChar: passage.text.length,
      startMs: passage.startMs,
      endMs: endMs,
    ),
  ],
);

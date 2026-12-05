import 'dart:convert';
import 'dart:math' as math;

import 'package:agp_memory/agp_memory.dart' show parseTimestamp;

import 'desktop_speech_run.dart' show liveSpeechTextCut;
import 'subtitle_import.dart';
import 'transcript_limits.dart';

typedef HeaderTranscript = ({
  String title,
  DateTime startedAt,
  String timezone,
  List<SubtitleTurn> turns,
});

const _lastTurnLengthMs = 2000;
const _simultaneousTurnLengthMs = 1000;
final _headerLine = RegExp(r'^([a-z_]+)\s*:\s*(.*)$');
final _timedLinePrefix = RegExp(r'^\[\d{1,2}:\d');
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
  var invalidField = false;
  while (lines.moveNext()) {
    final line = lines.current.trim();
    if (line.isEmpty) continue;
    if (line == '---') {
      hasDivider = true;
      break;
    }
    final field = _headerLine.firstMatch(line);
    if (field == null) {
      if (header.isEmpty) return null;
      invalidField = true;
      continue;
    }
    header[field[1]!] = field[2]!;
  }
  var hasBody = hasDivider && lines.moveNext();
  while (hasBody && lines.current.trim().isEmpty) {
    hasBody = lines.moveNext();
  }
  final title = header['title'];
  final timestamp = header['started_at'];
  final looksTimed = hasBody && _timedLinePrefix.hasMatch(lines.current.trim());
  final looksLikeHeader = timestamp != null
      ? title != null || hasDivider
      : hasDivider &&
            title != null &&
            (header.containsKey('timezone') || looksTimed);
  if (!looksLikeHeader) return null;
  if (!hasDivider) {
    throw const FormatException('End the transcript header with a --- line.');
  }
  if (invalidField) {
    throw const FormatException(
      'Use key: value for each transcript header field.',
    );
  }
  if (!transcriptFits(raw)) {
    throw const FormatException(transcriptAdmissionMessage);
  }
  if (title == null || title.isEmpty) {
    throw const FormatException('Enter a title in the transcript header.');
  }
  final DateTime startedAt;
  try {
    if (timestamp == null) throw const FormatException();
    startedAt = parseTimestamp(timestamp);
  } on FormatException {
    throw const FormatException(
      'The transcript header needs a valid started_at with Z or a UTC offset.',
    );
  }
  final timezone = header['timezone'];
  final passages = <({int startMs, String speaker, String text})>[];
  for (; hasBody; hasBody = lines.moveNext()) {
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
          sharesStart:
              (index > 0 && passages[index - 1].startMs == passage.startMs) ||
              (index + 1 < passages.length &&
                  passages[index + 1].startMs == passage.startMs),
        ),
    ]),
  );
}

SubtitleTurn _asTimedTurn(
  ({int startMs, String speaker, String text}) passage,
  int nextStartMs, {
  required bool sharesStart,
}) {
  final (:startMs, :speaker, :text) = passage;
  // Like overlapping subtitles, both speakers keep their original start.
  final endMs = sharesStart
      ? math.max(nextStartMs, startMs + _simultaneousTurnLengthMs)
      : nextStartMs;
  // Keep one archived source per turn. Cue spans let Heads Up break up
  // long turns without changing the source text or its citation offsets.
  int timeAt(int char) => startMs + (endMs - startMs) * char ~/ text.length;
  final cues = <SubtitleCueSpan>[];
  var startChar = 0;
  while (startChar < text.length) {
    final endChar = liveSpeechTextCut(text, startChar);
    final cueStartMs = timeAt(startChar);
    cues.add((
      startChar: startChar,
      endChar: endChar,
      startMs: cueStartMs,
      endMs: math.max(cueStartMs + 1, timeAt(endChar)),
    ));
    startChar = endChar;
  }
  return (
    startMs: startMs,
    endMs: endMs,
    speaker: speaker,
    text: text,
    cues: cues,
  );
}

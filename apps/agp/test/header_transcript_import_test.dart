import 'dart:io';

import 'package:agp/header_transcript_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final benchmarks = Directory(p.join('..', '..', 'eval', 'benchmarks'));
  final transcripts = [
    for (final corpus in benchmarks.listSync().whereType<Directory>())
      ..._meetingFiles(corpus),
  ]..sort((first, second) => first.path.compareTo(second.path));
  if (transcripts.isEmpty) throw StateError('No benchmark meetings found.');

  group('benchmark transcripts', () {
    for (final file in transcripts) {
      test(p.relative(file.path, from: benchmarks.path), () {
        final raw = file.readAsStringSync();
        final lines = file.readAsLinesSync();
        final divider = lines.indexOf('---');
        expect(divider, greaterThan(0));
        final fields = {
          for (final line in lines.take(divider))
            line.split(':').first: line.substring(line.indexOf(':') + 1).trim(),
        };
        final expectedTurns = lines
            .skip(divider + 1)
            .where((line) => line.trim().isNotEmpty)
            .map(_expectedTurn)
            .toList();
        final parsed = parseHeaderTranscript(raw)!;

        expect(parsed.title, fields['title']);
        expect(parsed.startedAt, DateTime.parse(fields['started_at']!).toUtc());
        expect(parsed.timezone, fields['timezone']);
        expect(parsed.turns, hasLength(expectedTurns.length));
        expect(parsed.turns.first.speaker, expectedTurns.first.speaker);
        expect(parsed.turns.last.speaker, expectedTurns.last.speaker);
        expect(
          parsed.turns.map((turn) => (turn.speaker, turn.startMs, turn.text)),
          expectedTurns.map((turn) => (turn.speaker, turn.startMs, turn.text)),
        );
        for (final (index, turn) in parsed.turns.indexed) {
          final next = expectedTurns.skip(index + 1).firstOrNull;
          final end = next == null
              ? turn.startMs + 2000
              : next.startMs == turn.startMs
              ? turn.startMs + 1000
              : next.startMs;
          expect(turn.endMs, end);
          expect(turn.endMs, greaterThan(turn.startMs));
        }
      });
    }
  });

  test('reads a header with blank lines and keeps simultaneous starts', () {
    final parsed = parseHeaderTranscript(
      '\ufefftitle: Weekly: Follow-up\r\n'
      '\r\n'
      'started_at: 2025-09-02T10:30:00+02:00\r\n'
      '  \r\n'
      '---\r\n'
      '\r\n'
      '[00:06] دينا: First: a check-in.\r\n'
      '[00:06] دينا: Still speaking.\r\n'
      '[00:00:15.50] Inês: Ready.\r\n',
    )!;
    expect(parsed.title, 'Weekly: Follow-up');
    expect(parsed.startedAt, DateTime.utc(2025, 9, 2, 8, 30));
    expect(parsed.timezone, 'UTC');
    expect(
      parsed.turns.map((turn) => (turn.startMs, turn.endMs, turn.speaker)),
      [(6000, 7000, 'دينا'), (6000, 15500, 'دينا'), (15500, 17500, 'Inês')],
    );
    expect(parsed.turns.first.text, 'First: a check-in.');
    expect(parsed.turns.last.cues.single.endMs, 17500);
  });

  test('leaves plain text without the meeting header alone', () {
    for (final text in [
      '',
      'An ordinary note\n---\nSome text',
      'title: Project\n---\nSome text',
      'Notes for the team\nstarted_at: next week\n',
      'started_at: next week\nParticipants are TBD.',
    ]) {
      expect(parseHeaderTranscript(text), isNull);
    }
  });

  test('reports malformed metadata and turns for a recognized header', () {
    const heading = 'title: Project\nstarted_at: 2025-09-02T08:30:00Z\n---\n';
    for (final text in [
      heading.replaceFirst('2025-09-02', '2025-02-31'),
      heading.replaceFirst('---\n', ''),
      heading.replaceFirst('title: Project\n', ''),
      'title: Project\n---\n[00:06] Maya: Hello.',
      heading.replaceFirst('---', 'bad metadata line\n---'),
      heading,
      '$heading[00:06] No speaker',
      '$heading[00:06] Maya:\n',
      '$heading[00:65] Maya: Bad time.',
      '$heading[00:06] Maya: First.\n[00:03] Rui: Out of order.',
    ]) {
      expect(() => parseHeaderTranscript(text), throwsFormatException);
    }
  });
}

Iterable<File> _meetingFiles(Directory corpus) {
  final meetings = Directory(p.join(corpus.path, 'meetings'));
  if (!meetings.existsSync()) return [];
  return meetings.listSync().whereType<File>().where(
    (file) => p.extension(file.path) == '.txt',
  );
}

({int startMs, String speaker, String text}) _expectedTurn(String line) {
  final close = line.indexOf(']');
  final colon = line.indexOf(':', close);
  final elapsed = line
      .substring(1, close)
      .split(':')
      .map(int.parse)
      .fold(0, (seconds, part) => seconds * 60 + part);
  return (
    startMs: elapsed * 1000,
    speaker: line.substring(close + 1, colon).trim(),
    text: line.substring(colon + 1).trim(),
  );
}

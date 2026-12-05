import 'dart:convert';
import 'dart:typed_data';

import 'package:agp/subtitle_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseSubtitles', () {
    test('reads SRT with a BOM, CRLF endings and comma milliseconds', () {
      const srt =
          '﻿1\r\n00:00:01,000 --> 00:00:02,500\r\nMaya: Welcome back.\r\n\r\n'
          '2\r\n00:00:03,000 --> 00:00:04,250\r\nRavi: Thanks.\r\n';
      final cues = parseSubtitles(srt);
      expect(cues, [
        (startMs: 1000, endMs: 2500, speaker: 'Maya', text: 'Welcome back.'),
        (startMs: 3000, endMs: 4250, speaker: 'Ravi', text: 'Thanks.'),
      ]);
    });

    test('reads WebVTT voices, cue settings, ids, NOTE and STYLE blocks', () {
      const vtt = '''WEBVTT
Kind: captions
Language: en

STYLE
::cue { color: lime }

NOTE This block is a comment
that spans lines

intro
00:01.000 --> 00:02.000 align:start position:10%
<v Maya>Morning, <i>everyone</i>.</v>

01:00:05.500 --> 01:00:07.000
<v.loud Ravi Patel>Ship it &amp; go!
''';
      final cues = parseSubtitles(vtt);
      expect(cues, [
        (
          startMs: 1000,
          endMs: 2000,
          speaker: 'Maya',
          text: 'Morning, everyone.',
        ),
        (
          startMs: 3605500,
          endMs: 3607000,
          speaker: 'Ravi Patel',
          text: 'Ship it & go!',
        ),
      ]);
    });

    test('strips formatting, ASS tags, inline timestamps and entities', () {
      const srt = '''1
00:00:01,000 --> 00:00:03,000
{\\an8}<font color="#ff0">Look</font> <b>here</b>&nbsp;&lt;now&gt;

2
00:00:04,000 --> 00:00:05,000
<00:00:04.200><c.colorE5E5E5>one</c><00:00:04.600><c> two</c>
''';
      final cues = parseSubtitles(srt);
      expect(cues.map((cue) => cue.text), ['Look here <now>', 'one two']);
      expect(cues.every((cue) => cue.speaker == null), isTrue);
    });

    test('keeps overlapping cues in start order with their own times', () {
      const srt = '''2
00:00:02,000 --> 00:00:06,000
Ravi: I think so.

1
00:00:01,000 --> 00:00:05,000
Maya: Are we ready?

3
00:00:02,000 --> 00:00:03,000
Lee: Yes.
''';
      final cues = parseSubtitles(srt);
      expect(cues.map((cue) => (cue.startMs, cue.endMs, cue.speaker)), [
        (1000, 5000, 'Maya'),
        (2000, 6000, 'Ravi'),
        (2000, 3000, 'Lee'),
      ]);
      final turns = subtitleTurns(cues);
      expect(turns.map((turn) => turn.speaker), ['Maya', 'Ravi', 'Lee']);
      expect(turns[1].startMs, 2000);
      expect(turns[1].endMs, 6000);
    });

    test('splits dialogue lines in one cue by speaker', () {
      const srt = '''1
00:00:01,000 --> 00:00:03,000
- Maya: Coffee?
- Ravi: Please.
''';
      final cues = parseSubtitles(srt);
      expect(cues.map((cue) => (cue.speaker, cue.text)), [
        ('Maya', 'Coffee?'),
        ('Ravi', 'Please.'),
      ]);
    });

    test('an unnamed cue right after a named one keeps that speaker', () {
      const srt = '''1
00:00:01,000 --> 00:00:02,000
Maya: Welcome back.

2
00:00:02,200 --> 00:00:03,000
Let's begin.

3
00:00:09,000 --> 00:00:10,000
Much later, unnamed.
''';
      final cues = parseSubtitles(srt);
      expect(cues.map((cue) => cue.speaker), ['Maya', 'Maya', null]);
    });

    test('does not mistake sentences or times for speakers', () {
      const srt = '''1
00:00:01,000 --> 00:00:02,000
Note: bring the slides.

2
00:00:03,000 --> 00:00:04,000
the plan: ship on Friday

3
00:00:05,000 --> 00:00:06,000
We meet at 10:30 tomorrow.
''';
      final cues = parseSubtitles(srt);
      expect(cues.every((cue) => cue.speaker == null), isTrue);
      expect(cues.first.text, 'Note: bring the slides.');
    });

    test('reduces roll-up captions to the new words', () {
      const vtt = '''WEBVTT

00:00:01.000 --> 00:00:02.000
hello there

00:00:02.000 --> 00:00:03.000
hello there
how are you

00:00:03.000 --> 00:00:03.010
how are you
''';
      final cues = parseSubtitles(vtt);
      expect(cues.map((cue) => cue.text), ['hello there', 'how are you']);
      expect(cues.last.endMs, 3010);
    });

    test('handles cues without blank lines and stray text after a cue', () {
      const srt = '''1
00:00:01,000 --> 00:00:02,000
First line
2
00:00:03,000 --> 00:00:04,000
Second line

continues here
''';
      final cues = parseSubtitles(srt);
      expect(cues.map((cue) => cue.text), [
        'First line',
        'Second line\ncontinues here',
      ]);
    });

    test('accepts short millisecond fractions and clamps reversed cues', () {
      expect(parseSubtitleTimestamp('00:00:01,5'), 1500);
      expect(parseSubtitleTimestamp('1:02.25'), 62250);
      expect(parseSubtitleTimestamp('00:61:00,000'), isNull);
      final cues = parseSubtitles('1\n00:00:05,000 --> 00:00:04,000\nOops\n');
      expect(cues.single.endMs, 5000);
    });

    test('rejects files without timings', () {
      expect(
        () => parseSubtitles('just some text\nno cues here'),
        throwsFormatException,
      );
    });
  });

  group('subtitleTurns', () {
    test('joins one speaker\'s cues and records each cue span', () {
      final turns = subtitleTurns([
        (startMs: 0, endMs: 1000, speaker: 'Maya', text: 'One'),
        (startMs: 1200, endMs: 2000, speaker: 'Maya', text: 'two'),
        (startMs: 5000, endMs: 6000, speaker: 'Maya', text: 'after a pause'),
        (startMs: 6100, endMs: 7000, speaker: 'Ravi', text: 'Hi'),
      ]);
      expect(turns.map((turn) => (turn.speaker, turn.text)), [
        ('Maya', 'One two'),
        ('Maya', 'after a pause'),
        ('Ravi', 'Hi'),
      ]);
      expect(turns.first.cues, [
        (startChar: 0, endChar: 3, startMs: 0, endMs: 1000),
        (startChar: 4, endChar: 7, startMs: 1200, endMs: 2000),
      ]);
      expect(subtitleSpeakers(turns), ['Maya', 'Ravi']);
    });

    test('caps turn length', () {
      final cues = [
        for (var i = 0; i < 40; i++)
          (
            startMs: i * 1000,
            endMs: i * 1000 + 900,
            speaker: null,
            text: 'x' * 60,
          ),
      ];
      final turns = subtitleTurns(cues);
      expect(turns.length, greaterThan(1));
      expect(turns.every((turn) => turn.text.length <= 900), isTrue);
    });
  });

  group('decodeSubtitleBytes', () {
    test('reads UTF-16 with a BOM and falls back to Latin-1', () {
      final utf16 = Uint8List.fromList([
        0xff,
        0xfe,
        for (final unit in 'Café'.codeUnits) ...[unit & 0xff, unit >> 8],
      ]);
      expect(decodeSubtitleBytes(utf16), 'Café');
      expect(
        decodeSubtitleBytes(Uint8List.fromList([0x43, 0x61, 0x66, 0xe9])),
        'Café',
      );
      expect(
        decodeSubtitleBytes(Uint8List.fromList(utf8.encode('Café'))),
        'Café',
      );
    });
  });
}

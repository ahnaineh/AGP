import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// One timed subtitle cue after its markup is removed.
typedef SubtitleCue = ({int startMs, int endMs, String? speaker, String text});

/// The span of one cue inside a [SubtitleTurn]'s text.
typedef SubtitleCueSpan = ({
  int startChar,
  int endChar,
  int startMs,
  int endMs,
});

/// Consecutive cues from one speaker, joined into a transcript turn.
typedef SubtitleTurn = ({
  int startMs,
  int endMs,
  String? speaker,
  String text,
  List<SubtitleCueSpan> cues,
});

/// Largest subtitle file Duo reads.
const maxSubtitleBytes = 8 * 1024 * 1024;

/// Decodes subtitle bytes: UTF-8 (with or without a BOM), UTF-16 with a BOM,
/// or Windows-1252 text from older tools.
String decodeSubtitleBytes(Uint8List bytes) {
  if (bytes.length > maxSubtitleBytes) {
    throw const FormatException('The subtitle file is larger than 8 MiB.');
  }
  if (bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xfe) {
    return _utf16(bytes.sublist(2), Endian.little);
  }
  if (bytes.length >= 2 && bytes[0] == 0xfe && bytes[1] == 0xff) {
    return _utf16(bytes.sublist(2), Endian.big);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

String _utf16(Uint8List bytes, Endian endian) {
  final view = ByteData.sublistView(bytes);
  final units = [
    for (var i = 0; i + 1 < bytes.length; i += 2) view.getUint16(i, endian),
  ];
  return String.fromCharCodes(units);
}

/// Parses SRT or WebVTT text into cues sorted by start time.
///
/// Handles a byte-order mark, CRLF or CR line endings, cue numbers and
/// identifiers, VTT headers, NOTE, STYLE and REGION blocks, cue settings,
/// formatting tags (`<i>`, `<c.x>`, `<font>`, `{\an8}`, inline timestamps),
/// HTML entities, `<v Speaker>` voices and "Name:" speaker prefixes.
/// Overlapping cues keep their own times. Captions that roll up (each cue
/// repeating the previous line) are reduced to the new words.
List<SubtitleCue> parseSubtitles(String raw) {
  var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (text.startsWith('\ufeff')) text = text.substring(1);
  final lines = text.split('\n');
  final raws = <(int, int, List<String>)>[];
  (int, int, List<String>)? current;
  var skipping = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trim();
    final times = trimmed.contains('-->') ? _timing(trimmed) : null;
    if (times != null) {
      // Cues without a blank line between them: the previous cue's last
      // line is this cue's number.
      if (current != null &&
          current.$3.isNotEmpty &&
          RegExp(r'^\d+$').hasMatch(current.$3.last.trim())) {
        current.$3.removeLast();
      }
      skipping = false;
      final (start, end) = times;
      current = (start, end < start ? start : end, <String>[]);
      raws.add(current);
      continue;
    }
    if (trimmed.isEmpty) {
      current = null;
      skipping = false;
      continue;
    }
    if (skipping) continue;
    if (current != null) {
      current.$3.add(line);
      continue;
    }
    if (trimmed.startsWith('WEBVTT') ||
        trimmed.startsWith('NOTE') ||
        trimmed.startsWith('STYLE') ||
        trimmed.startsWith('REGION')) {
      skipping = true;
      continue;
    }
    final next = i + 1 < lines.length ? lines[i + 1].trim() : '';
    if (next.contains('-->') && _timing(next) != null) continue; // cue id
    // Text after a blank line inside a cue continues that cue.
    if (raws.isNotEmpty) raws.last.$3.add(line);
  }
  if (raws.isEmpty) {
    throw const FormatException(
      'No subtitle cues were found. Choose an .srt or .vtt file with timings.',
    );
  }
  final cues = [
    for (final (start, end, text) in raws) ..._cueText(start, end, text),
  ];
  final indexed = cues.indexed.toList()
    ..sort((a, b) {
      final start = a.$2.startMs.compareTo(b.$2.startMs);
      return start != 0 ? start : a.$1.compareTo(b.$1);
    });
  return _dropRollUp(_carrySpeakers([for (final (_, cue) in indexed) cue]));
}

final _timingLine = RegExp(r'^\s*(\S+)\s*-->\s*(\S+)');
final _timestamp = RegExp(
  r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})(?:[.,](\d{1,3}))?$',
);

(int, int)? _timing(String line) {
  final match = _timingLine.firstMatch(line);
  if (match == null) return null;
  final start = parseSubtitleTimestamp(match.group(1)!);
  final end = parseSubtitleTimestamp(match.group(2)!);
  if (start == null || end == null) return null;
  return (start, end);
}

/// Milliseconds for `HH:MM:SS,mmm`, `HH:MM:SS.mmm` or `MM:SS.mmm`.
int? parseSubtitleTimestamp(String value) {
  final match = _timestamp.firstMatch(value.trim());
  if (match == null) return null;
  final hours = int.parse(match.group(1) ?? '0');
  final minutes = int.parse(match.group(2)!);
  final seconds = int.parse(match.group(3)!);
  if (minutes > 59 || seconds > 59) return null;
  final fraction = match.group(4) ?? '0';
  final millis = int.parse(fraction.padRight(3, '0'));
  return ((hours * 60 + minutes) * 60 + seconds) * 1000 + millis;
}

final _voice = RegExp(
  r'<v(?:\.[^\s>]*)?(?:\s+([^>]*))?>',
  caseSensitive: false,
);
final _tag = RegExp(r'</?[A-Za-z][^<>]*>|<\d[^<>]*>');
final _assTag = RegExp(r'\{\\[^{}]*\}');
final _space = RegExp(r'\s+');
final _entity = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[A-Za-z]+);');
final _namePrefix = RegExp(
  r"^([A-Za-zÀ-ɏ][\wÀ-ɏ.'’\-]*(?:\s+[\wÀ-ɏ.'’\-]+){0,3})\s*:\s+(\S.*)$",
);
const _notSpeakers = {
  'note',
  'notes',
  'warning',
  'example',
  'subject',
  're',
  'fyi',
  'tip',
  'update',
  'agenda',
  'action',
  'todo',
  'http',
  'https',
};

const _entities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
  'lrm': '',
  'rlm': '',
};

String _decodeEntities(String text) => text.replaceAllMapped(_entity, (m) {
  final name = m.group(1)!;
  if (name.startsWith('#x')) {
    final code = int.tryParse(name.substring(2), radix: 16);
    return code == null || code > 0x10ffff ? m[0]! : String.fromCharCode(code);
  }
  if (name.startsWith('#')) {
    final code = int.tryParse(name.substring(1));
    return code == null || code > 0x10ffff ? m[0]! : String.fromCharCode(code);
  }
  return _entities[name.toLowerCase()] ?? m[0]!;
});

/// A "Name:" prefix that reads like a speaker, not a sentence.
(String, String)? _speakerPrefix(String line) {
  final match = _namePrefix.firstMatch(line);
  if (match == null) return null;
  final name = match.group(1)!.trim();
  final words = name.split(_space);
  final first = words.first;
  if (_notSpeakers.contains(first.toLowerCase())) return null;
  // Speakers are capitalized ("Maya", "Dr. Ruiz", "SPEAKER 2"); a sentence
  // such as "the plan: ship it" is not.
  if (first[0] != first[0].toUpperCase()) return null;
  if (words.length > 1 &&
      words
          .skip(1)
          .any(
            (word) =>
                word.isNotEmpty &&
                word[0] != word[0].toUpperCase() &&
                int.tryParse(word) == null,
          )) {
    return null;
  }
  return (name, match.group(2)!.trim());
}

Iterable<SubtitleCue> _cueText(
  int start,
  int end,
  Iterable<String> lines,
) sync* {
  String? cueVoice;
  final runs = <(String?, List<String>)>[];
  for (final rawLine in lines) {
    var line = rawLine;
    String? voice;
    final voices = _voice.allMatches(line).toList();
    if (voices.isNotEmpty) {
      final name = voices.first.group(1)?.trim();
      if (name != null && name.isNotEmpty) voice = _decodeEntities(name);
      cueVoice = voice ?? cueVoice;
    }
    line = line.replaceAll(_assTag, '').replaceAll(_tag, '');
    line = _decodeEntities(line).replaceAll(_space, ' ').trim();
    var dialogue = false;
    if (line.startsWith('>>')) {
      line = line.substring(2).trim();
      dialogue = true;
    } else if (line.startsWith('- ') || line.startsWith('– ')) {
      line = line.substring(2).trim();
      dialogue = true;
    }
    if (line.isEmpty) continue;
    String? speaker = voice;
    if (speaker == null) {
      if (_speakerPrefix(line) case (final name, final rest)) {
        speaker = name;
        line = rest;
      }
    }
    if (speaker == null && !dialogue) {
      speaker = runs.isEmpty ? cueVoice : runs.last.$1;
    }
    if (runs.isNotEmpty && runs.last.$1 == speaker && !dialogue) {
      runs.last.$2.add(line);
    } else {
      runs.add((speaker, [line]));
    }
  }
  for (final (speaker, text) in runs) {
    yield (startMs: start, endMs: end, speaker: speaker, text: text.join('\n'));
  }
}

/// Files that name speakers ("Maya: …") usually name them only when the
/// speaker changes. An unnamed cue that follows a named one within
/// [maxPauseMs] continues that speaker.
List<SubtitleCue> _carrySpeakers(
  List<SubtitleCue> cues, {
  int maxPauseMs = 1500,
}) {
  final out = <SubtitleCue>[];
  for (final cue in cues) {
    final previous = out.lastOrNull;
    if (cue.speaker == null &&
        previous?.speaker != null &&
        cue.startMs - previous!.endMs <= maxPauseMs &&
        cue.startMs >= previous.startMs) {
      out.add((
        startMs: cue.startMs,
        endMs: cue.endMs,
        speaker: previous.speaker,
        text: cue.text,
      ));
    } else {
      out.add(cue);
    }
  }
  return out;
}

/// Removes lines a cue repeats from the cue just before it, as roll-up
/// captions do, and merges back-to-back duplicates.
List<SubtitleCue> _dropRollUp(List<SubtitleCue> cues) {
  final out = <SubtitleCue>[];
  for (final cue in cues) {
    final previous = out.lastOrNull;
    if (previous == null || previous.speaker != cue.speaker) {
      out.add(cue);
      continue;
    }
    if (previous.text == cue.text && cue.startMs <= previous.endMs + 50) {
      out[out.length - 1] = (
        startMs: previous.startMs,
        endMs: math.max(previous.endMs, cue.endMs),
        speaker: previous.speaker,
        text: previous.text,
      );
      continue;
    }
    final before = previous.text.split('\n');
    final lines = cue.text.split('\n');
    var repeated = 0;
    for (var n = math.min(before.length, lines.length - 1); n > 0; n--) {
      if (_sameLines(before.sublist(before.length - n), lines.sublist(0, n))) {
        repeated = n;
        break;
      }
    }
    if (repeated > 0 && cue.startMs <= previous.endMs + 50) {
      out.add((
        startMs: cue.startMs,
        endMs: cue.endMs,
        speaker: cue.speaker,
        text: lines.sublist(repeated).join('\n'),
      ));
    } else {
      out.add(cue);
    }
  }
  return out;
}

bool _sameLines(List<String> a, List<String> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Joins consecutive cues from one speaker into turns.
///
/// A turn ends when the speaker changes, after a pause longer than
/// [maxPauseMs], or before it would pass [maxTurnMs] or [maxChars]. Turns
/// stay in cue start order; overlapping speech from two speakers keeps both
/// time ranges.
List<SubtitleTurn> subtitleTurns(
  List<SubtitleCue> cues, {
  int maxPauseMs = 1500,
  int maxTurnMs = 45000,
  int maxChars = 900,
}) {
  final turns = <SubtitleTurn>[];
  String? speaker;
  var start = 0, end = 0;
  final text = StringBuffer();
  final spans = <SubtitleCueSpan>[];

  void flush() {
    if (spans.isEmpty) return;
    turns.add((
      startMs: start,
      endMs: end,
      speaker: speaker,
      text: text.toString(),
      cues: List.unmodifiable(spans),
    ));
    text.clear();
    spans.clear();
  }

  for (final cue in cues) {
    final words = cue.text.replaceAll('\n', ' ').trim();
    if (words.isEmpty) continue;
    if (spans.isNotEmpty &&
        (cue.speaker != speaker ||
            cue.startMs - end > maxPauseMs ||
            cue.endMs - start > maxTurnMs ||
            text.length + 1 + words.length > maxChars)) {
      flush();
    }
    if (spans.isEmpty) {
      speaker = cue.speaker;
      start = cue.startMs;
      end = cue.endMs;
    } else {
      text.write(' ');
      end = math.max(end, cue.endMs);
    }
    final from = text.length;
    text.write(words);
    // Word timings must start in order; an overlapping cue that starts
    // earlier than the one before it cannot, so it shares that start.
    final cueStart = math.max(cue.startMs, spans.lastOrNull?.startMs ?? 0);
    spans.add((
      startChar: from,
      endChar: text.length,
      startMs: cueStart,
      endMs: math.max(cueStart, cue.endMs),
    ));
  }
  flush();
  return turns;
}

/// Speakers named in [turns], in order of first appearance.
List<String> subtitleSpeakers(List<SubtitleTurn> turns) => [
  ...{for (final turn in turns) ?turn.speaker},
];

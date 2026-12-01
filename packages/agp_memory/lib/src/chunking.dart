/// Splits source text into retrieval chunks: windows of consecutive speaker
/// turns, small enough to rank and cite precisely and large enough to keep the
/// local context a statement depends on ("that condition", "agreed").
///
/// Recognized line shapes, freely mixed:
///   [00:05:12] Sarah: text     00:05 Sarah: text     Sarah (05:12): text
///   Sarah: text                SARAH OMAR: text      plain prose paragraphs
/// A label counts as a speaker only if it recurs or carries a timestamp, so
/// prose such as "Agreed: Friday" or "Action item: ..." is not a person.
library;

class SourceChunk {
  const SourceChunk({
    required this.index,
    required this.startChar,
    required this.endChar,
    required this.text,
    required this.speakers,
    this.offsetStartMs,
    this.offsetEndMs,
    this.openEnd = false,
  });
  final int index, startChar, endChar;
  final String text;
  final List<String> speakers;
  final int? offsetStartMs, offsetEndMs;

  /// The source's last timed chunk when the source's end is unknown:
  /// [offsetEndMs] is the last utterance's start, and the utterance runs on.
  final bool openEnd;
}

/// Identity of the chunking algorithm; part of any index built on chunks.
const chunkingVersion = 'turn-window-v2';

const _targetChars = 900, _maxChars = 1600, _overlapTurnChars = 400;

String encodeSpeakers(List<String> speakers) =>
    speakers.isEmpty ? '' : '|${speakers.join('|')}|';

List<String> decodeSpeakers(String value) =>
    value.split('|').where((s) => s.isNotEmpty).toList();

/// True for characters that can appear in a word: ASCII letters and digits,
/// and non-ASCII letters (general and CJK punctuation blocks excluded).
bool isWordChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 &&
        c != 0xD7 &&
        c != 0xF7 &&
        !(c >= 0x2000 && c <= 0x206F) &&
        !(c >= 0x3000 && c <= 0x303F) &&
        !(c >= 0xFF00 && c <= 0xFF0F) &&
        c != 0x060C && // Arabic comma
        c != 0x061B && // Arabic semicolon
        c != 0x061F); // Arabic question mark

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
bool _isSpace(int c) => c == 0x20 || c == 0x09;

/// Lower-cased words of [text], split on anything that is not a word char.
List<String> words(String text) {
  final out = <String>[];
  final buffer = StringBuffer();
  for (final c in text.toLowerCase().codeUnits) {
    if (isWordChar(c)) {
      buffer.writeCharCode(c);
    } else if (buffer.isNotEmpty) {
      out.add(buffer.toString());
      buffer.clear();
    }
  }
  if (buffer.isNotEmpty) out.add(buffer.toString());
  return out;
}

/// Parses "h:mm:ss", "mm:ss" or "m:ss" starting at [i]; returns (ms, end).
(int, int)? _clock(String s, int i) {
  final groups = <int>[];
  var pos = i;
  while (true) {
    var digits = 0, value = 0;
    while (pos < s.length && _isDigit(s.codeUnitAt(pos)) && digits < 2) {
      value = value * 10 + s.codeUnitAt(pos) - 0x30;
      pos++;
      digits++;
    }
    if (digits == 0) return null;
    if (groups.isNotEmpty && digits != 2) return null;
    groups.add(value);
    if (groups.length < 3 && pos < s.length && s.codeUnitAt(pos) == 0x3A) {
      pos++;
      continue;
    }
    break;
  }
  if (groups.length < 2) return null;
  // Optional fractional seconds: ".123" or ",5".
  if (pos < s.length && (s[pos] == '.' || s[pos] == ',')) {
    var next = pos + 1;
    while (next < s.length && _isDigit(s.codeUnitAt(next))) {
      next++;
    }
    if (next > pos + 1) pos = next;
  }
  var seconds = 0;
  for (final g in groups) {
    seconds = seconds * 60 + g;
  }
  return (seconds * 1000, pos);
}

/// A leading "[00:05:12]", "(05:12)", "05:12 -" timestamp: (ms, rest start).
(int, int)? _leadingTimestamp(String line) {
  var i = 0;
  while (i < line.length && _isSpace(line.codeUnitAt(i))) {
    i++;
  }
  final bracket = i < line.length && (line[i] == '[' || line[i] == '(');
  if (bracket) i++;
  final clock = _clock(line, i);
  if (clock == null) return null;
  i = clock.$2;
  if (bracket) {
    if (i >= line.length || (line[i] != ']' && line[i] != ')')) return null;
    i++;
  }
  // A timestamp must be followed by a separator, not more digits/letters.
  if (i < line.length && isWordChar(line.codeUnitAt(i))) return null;
  while (i < line.length && _isSpace(line.codeUnitAt(i))) {
    i++;
  }
  if (i < line.length && (line[i] == '-' || line[i] == '–' || line[i] == '—')) {
    i++;
    while (i < line.length && _isSpace(line.codeUnitAt(i))) {
      i++;
    }
  }
  return (clock.$1, i);
}

/// A leading "Name:" or "Name (05:12):" speaker label at [start]:
/// (label, offsetMs or null, text start).
(String, int?, int)? _speakerLabel(String line, int start) {
  if (start >= line.length) return null;
  final first = line.codeUnitAt(start);
  if (!isWordChar(first) || _isDigit(first)) return null;
  var i = start;
  while (i < line.length && i - start <= 40) {
    final c = line.codeUnitAt(i);
    if (isWordChar(c) ||
        c == 0x20 ||
        c == 0x2E ||
        c == 0x27 ||
        c == 0x2D ||
        c == 0x2019) {
      i++;
      continue;
    }
    break;
  }
  var label = line.substring(start, i).trim();
  if (label.isEmpty || label.split(' ').where((w) => w.isNotEmpty).length > 4) {
    return null;
  }
  int? offset;
  var j = i;
  if (j < line.length && (line[j] == '(' || line[j] == '[')) {
    final clock = _clock(line, j + 1);
    if (clock == null) return null;
    j = clock.$2;
    if (j >= line.length || (line[j] != ')' && line[j] != ']')) return null;
    offset = clock.$1;
    j++;
    while (j < line.length && _isSpace(line.codeUnitAt(j))) {
      j++;
    }
  }
  if (j >= line.length || line[j] != ':') return null;
  j++;
  // "Name:" must be followed by whitespace (so "10:30" or URLs don't match).
  if (j < line.length && !_isSpace(line.codeUnitAt(j))) return null;
  while (j < line.length && _isSpace(line.codeUnitAt(j))) {
    j++;
  }
  label = label.trim();
  return (label, offset, j);
}

class _Line {
  _Line(this.start, this.end, this.label, this.offsetMs, this.timed);
  final int start, end;
  final String? label;
  final int? offsetMs;
  final bool timed;
  bool get blank => start == end;
}

class _Turn {
  _Turn(this.start, this.end, this.speaker, this.offsetMs);
  final int start;
  int end;
  final String? speaker;
  final int? offsetMs;
}

List<_Turn> _turns(String content, {required bool parseSpeakers}) {
  final lines = <_Line>[];
  var position = 0;
  for (final raw in content.split('\n')) {
    final start = position, end = position + raw.length;
    position = end + 1;
    if (raw.trim().isEmpty) {
      lines.add(_Line(start, start, null, null, false));
      continue;
    }
    var rest = 0;
    int? offset;
    final ts = _leadingTimestamp(raw);
    if (ts != null) {
      offset = ts.$1;
      rest = ts.$2;
    }
    String? label;
    if (parseSpeakers) {
      final speaker = _speakerLabel(raw, rest);
      if (speaker != null) {
        label = speaker.$1;
        offset ??= speaker.$2;
      }
    }
    lines.add(_Line(start, end, label, offset, offset != null));
  }
  final counts = <String, int>{};
  final timedLabels = <String>{};
  for (final l in lines) {
    if (l.label == null) continue;
    final key = l.label!.toLowerCase();
    counts[key] = (counts[key] ?? 0) + 1;
    if (l.timed) timedLabels.add(key);
  }
  bool accepted(String? label) {
    if (label == null) return false;
    final key = label.toLowerCase();
    return (counts[key] ?? 0) >= 2 || timedLabels.contains(key);
  }

  final turns = <_Turn>[];
  _Turn? current;
  var blankRun = false;
  for (final l in lines) {
    if (l.blank) {
      blankRun = true;
      continue;
    }
    final label = accepted(l.label) ? l.label : null;
    final startsTurn =
        current == null ||
        label != null ||
        l.offsetMs != null ||
        (blankRun && current.speaker == null);
    if (startsTurn) {
      current = _Turn(l.start, l.end, label, l.offsetMs);
      turns.add(current);
    } else {
      current.end = l.end;
    }
    blankRun = false;
  }
  return turns;
}

/// Sentence-boundary pieces of an oversized turn.
List<(int, int)> _splitLong(String content, int start, int end) {
  final pieces = <(int, int)>[];
  var cursor = start;
  while (end - cursor > _maxChars) {
    int? cut;
    for (var i = cursor + _targetChars ~/ 2; i < cursor + _maxChars - 1; i++) {
      final c = content[i];
      if ((c == '.' || c == '!' || c == '?' || c == '؟') &&
          _isSpace(content.codeUnitAt(i + 1))) {
        cut = i + 1;
        break;
      }
    }
    // No sentence end: cut after the last space before the target, else at
    // the target, never between the two halves of a surrogate pair.
    if (cut == null) {
      cut = cursor + _targetChars;
      for (var i = cut; i > cursor + _targetChars ~/ 2; i--) {
        if (_isSpace(content.codeUnitAt(i - 1))) {
          cut = i;
          break;
        }
      }
      final unit = content.codeUnitAt(cut! - 1);
      if (unit >= 0xd800 && unit <= 0xdbff) cut++;
    }
    pieces.add((cursor, cut));
    cursor = cut;
  }
  pieces.add((cursor, end));
  return pieces;
}

/// Chunks [content]. [speakerLabel] marks a single-speaker source (one
/// diarized utterance); then inline labels are not parsed.
List<SourceChunk> chunkSource(
  String content, {
  String? speakerLabel,
  int? baseOffsetMs,
  int? baseEndMs,
}) {
  final turns = _turns(content, parseSpeakers: speakerLabel == null);
  final chunks = <SourceChunk>[];
  void add(int start, int end, List<_Turn> parts, int nextIndex) {
    final text = content.substring(start, end).trim();
    if (text.isEmpty) return;
    final speakers = <String>[
      if (speakerLabel != null && speakerLabel.trim().isNotEmpty)
        speakerLabel.trim(),
    ];
    for (final t in parts) {
      if (t.speaker != null && !speakers.contains(t.speaker)) {
        speakers.add(t.speaker!);
      }
    }
    final base = baseOffsetMs ?? 0;
    final timed = parts.where((t) => t.offsetMs != null).toList();
    int? startMs = timed.isEmpty ? baseOffsetMs : base + timed.first.offsetMs!;
    int? endMs = baseEndMs;
    var openEnd = false;
    if (timed.isNotEmpty) {
      final next = nextIndex < turns.length ? turns[nextIndex].offsetMs : null;
      // The next turn's start ends this chunk. The last chunk ends at the
      // source's known end, else at its last utterance's start (open-ended).
      final lastStart = base + timed.last.offsetMs!;
      if (next != null) {
        endMs = base + next;
      } else if (baseEndMs != null && baseEndMs > lastStart) {
        endMs = baseEndMs;
      } else {
        endMs = lastStart;
        openEnd = true;
      }
    }
    chunks.add(
      SourceChunk(
        index: chunks.length,
        startChar: start,
        endChar: end,
        text: text,
        speakers: speakers,
        offsetStartMs: startMs,
        offsetEndMs: endMs,
        openEnd: openEnd,
      ),
    );
  }

  var i = 0;
  while (i < turns.length) {
    var j = i, length = 0;
    while (j < turns.length) {
      final turnLength = turns[j].end - turns[j].start;
      if (j > i && length + turnLength > _targetChars) break;
      length += turnLength;
      j++;
      if (length >= _targetChars) break;
    }
    final first = turns[i], last = turns[j - 1];
    if (j - i == 1 && last.end - first.start > _maxChars) {
      for (final (s, e) in _splitLong(content, first.start, first.end)) {
        add(s, e, [first], j);
      }
    } else {
      add(first.start, last.end, turns.sublist(i, j), j);
    }
    if (j >= turns.length) break;
    // Overlap: repeat a short final turn so a reply keeps its question.
    final carry = j - i > 1 && last.end - last.start <= _overlapTurnChars;
    i = carry ? j - 1 : j;
  }
  return chunks;
}

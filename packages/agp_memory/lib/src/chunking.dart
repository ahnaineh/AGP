/// Splits source text ONCE into retrieval chunks used identically for both
/// keyword (BM25) and semantic (E5) search.
///
/// Transcripts are cut at speaker-turn boundaries, packing consecutive turns
/// up to a conservative cap that fits `intfloat/multilingual-e5-small` (512
/// tokens including the `"passage: "` prefix and special tokens). Non-transcript
/// text is split at paragraph boundaries with the same cap. Any single turn or
/// paragraph exceeding the cap is split at paragraph (if multi-paragraph),
/// sentence, whitespace, and finally Unicode scalar boundaries.
///
/// Recognized line shapes, freely mixed:
///   [00:05:12] Sarah: text     00:05 Sarah: text     Sarah (05:12): text
///   Sarah: text                SARAH OMAR: text      plain prose paragraphs
/// A label counts as a speaker only if it recurs or carries a timestamp, so
/// prose such as "Agreed: Friday" or "Action item: ..." is not a person.
library;

import 'dart:math' as math;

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

/// Identity of the unified chunking algorithm; part of any index built on
/// chunks. Bumping this invalidates stale embedding profiles.
const chunkingVersion = 'unified-turn-v4';

/// Hard input limit of `intfloat/multilingual-e5-small` (SentencePiece
/// Unigram), including `<s>`, `</s>`, and the `"passage: "` prefix.
const e5MaxTokens = 512;

/// Conservative token overhead reserved for `<s>`, `</s>`, and `"passage: "`
/// (actual E5 cost is 4–5 tokens).
const e5PrefixTokenOverhead = 8;

/// Conservative estimated-token cap per chunk, leaving a 72-token safety
/// margin below [e5MaxTokens] for tokenizer quirks or NFKC expansion.
const maxChunkEstimatedTokens = 440;

/// Hard UTF-16 code unit cap per chunk. Keeps English transcript chunks around
/// ~900–1,100 characters (~250–320 actual E5 tokens) while keeping passages
/// focused for BM25 ranking and citations.
const maxChunkChars = 1100;

/// Maximum UTF-16 length of a trailing turn repeated at the start of the next
/// chunk so a reply keeps the question/context it answers.
const _overlapTurnChars = 400;

/// True when [offset] does not fall between the two halves of a UTF-16
/// surrogate pair in [text].
bool isScalarBoundary(String text, int offset) =>
    offset <= 0 ||
    offset >= text.length ||
    !(text.codeUnitAt(offset - 1) >= 0xd800 &&
        text.codeUnitAt(offset - 1) <= 0xdbff &&
        text.codeUnitAt(offset) >= 0xdc00 &&
        text.codeUnitAt(offset) <= 0xdfff);

/// Conservative estimate of the `intfloat/multilingual-e5-small` token count
/// for `"passage: $text"` (including `<s>` and `</s>`).
///
/// Cost model per UTF-16 run/unit:
/// - Fixed overhead: [e5PrefixTokenOverhead] (8 tokens).
/// - Lowercase/Titlecase ASCII letter runs up to 12 chars: `ceil(len / 3)`.
/// - Mixed-case, ALL-CAPS, or long (> 12 chars) ASCII letter runs:
///   `ceil(len / 2)`.
/// - ASCII digit runs: `ceil(len / 2)`.
/// - Single ASCII space or tab after a non-whitespace char: 0 (merged by
///   SentencePiece); newlines, carriage returns, and leading/repeated spaces:
///   1 each.
/// - Other ASCII characters (punctuation, symbols): 1 each.
/// - Non-ASCII UTF-16 code units (Arabic, CJK, accented letters, surrogate
///   pairs): 1 per code unit (2 per astral emoji).
int estimateE5Tokens(String text) =>
    _estimateTokensInRange(text, 0, text.length);

int _estimateTokensInRange(String text, int start, int end) {
  var tokens = e5PrefixTokenOverhead;
  var i = start;
  var afterNonSpace = false;
  while (i < end) {
    final c = text.codeUnitAt(i);
    if (_isAsciiLetter(c)) {
      final runStart = i;
      var hasInternalUpper = false;
      i++;
      while (i < end && _isAsciiLetter(text.codeUnitAt(i))) {
        if (_isAsciiUpper(text.codeUnitAt(i))) hasInternalUpper = true;
        i++;
      }
      final len = i - runStart;
      if (hasInternalUpper || len > 12) {
        tokens += (len + 1) ~/ 2;
      } else {
        tokens += (len + 2) ~/ 3;
      }
      afterNonSpace = true;
    } else if (_isDigit(c)) {
      final runStart = i;
      i++;
      while (i < end && _isDigit(text.codeUnitAt(i))) {
        i++;
      }
      tokens += (i - runStart + 1) ~/ 2;
      afterNonSpace = true;
    } else if (c == 0x20 || c == 0x09) {
      if (!afterNonSpace) tokens++;
      afterNonSpace = false;
      i++;
    } else {
      tokens++;
      afterNonSpace = c != 0x0A && c != 0x0D;
      i++;
    }
  }
  return tokens;
}

bool _isAsciiUpper(int c) => c >= 0x41 && c <= 0x5A;
bool _isAsciiLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

/// ASCII whitespace dropped by the chunker and embedding sub-span splitter.
bool isEmbeddingSplitSpace(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0B || c == 0x0C;

/// Matches Dart's [String.trim] whitespace set without allocating a substring.
bool _isTrimWhitespace(int c) =>
    (c >= 0x09 && c <= 0x0D) ||
    c == 0x20 ||
    c == 0x85 ||
    c == 0xA0 ||
    c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) ||
    c == 0x2028 ||
    c == 0x2029 ||
    c == 0x202F ||
    c == 0x205F ||
    c == 0x3000 ||
    c == 0xFEFF;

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
    if (_trimBounds(raw, 0, raw.length) == null) {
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

bool _fitsCap(
  String content,
  int start,
  int end,
  int maxChars,
  int maxEstimatedTokens,
) =>
    end - start <= maxChars &&
    _estimateTokensInRange(content, start, end) <= maxEstimatedTokens;

(int, int)? _trimBounds(String content, int rawStart, int rawEnd) {
  var start = rawStart;
  var end = rawEnd;
  while (start < end && _isTrimWhitespace(content.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isTrimWhitespace(content.codeUnitAt(end - 1))) {
    end--;
  }
  if (end <= start) return null;
  return (start, end);
}

int _findMaxFittingEnd(
  String content,
  int start,
  int end,
  int maxChars,
  int maxEstimatedTokens,
) {
  var hi = math.min(end, start + maxChars);
  while (hi > start && !isScalarBoundary(content, hi)) {
    hi--;
  }
  if (hi > start &&
      _fitsCap(content, start, hi, maxChars, maxEstimatedTokens)) {
    return hi;
  }
  var lo = start;
  while (hi - lo > 1) {
    var mid = lo + (hi - lo) ~/ 2;
    if (!isScalarBoundary(content, mid)) {
      if (mid + 1 < hi) {
        mid++;
      } else if (mid - 1 > lo) {
        mid--;
      } else {
        break;
      }
    }
    if (_fitsCap(content, start, mid, maxChars, maxEstimatedTokens)) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  if (lo == start) {
    lo = start + 1;
    if (lo < end && !isScalarBoundary(content, lo)) lo++;
  }
  return lo;
}

bool _isParagraphBreak(String content, int i, int end) {
  if (i >= end) return false;
  var next = i;
  if (content.codeUnitAt(next) == 0x0D) {
    if (next + 1 >= end || content.codeUnitAt(next + 1) != 0x0A) return false;
    next += 2;
  } else if (content.codeUnitAt(next) == 0x0A) {
    next++;
  } else {
    return false;
  }
  while (next < end) {
    final c = content.codeUnitAt(next);
    if (c == 0x0A) return true;
    if (c == 0x20 || c == 0x09 || c == 0x0D) {
      next++;
      continue;
    }
    return false;
  }
  return false;
}

bool _isSentencePunct(int c) =>
    c == 0x2E || c == 0x21 || c == 0x3F || c == 0x061F;

bool _isClosingQuoteOrParen(int c) =>
    c == 0x22 ||
    c == 0x27 ||
    c == 0x29 ||
    c == 0x5D ||
    c == 0x201D ||
    c == 0x2019;

bool _isCjkSentencePunct(int c) => c == 0x3002 || c == 0xFF01 || c == 0xFF1F;

int _utterancePunctuation(String text, int start, int end) {
  while (end > start) {
    final c = text.codeUnitAt(end - 1);
    if (!_isClosingQuoteOrParen(c) &&
        c != 0x7D &&
        c != 0xBB &&
        c != 0x300D &&
        c != 0x300F) {
      return c;
    }
    end--;
  }
  return -1;
}

/// Whether [i] ends a sentence in the text range [cursor, end).
/// At the end of a provider utterance no following space is required.
bool isSentenceEnd(String content, int cursor, int i, int end) {
  if (i <= cursor) return false;
  if (i == end) {
    final c = _utterancePunctuation(content, cursor, end);
    return _isSentencePunct(c) || _isCjkSentencePunct(c) || c == 0x2026;
  }
  final prev = content.codeUnitAt(i - 1);
  if (_isCjkSentencePunct(prev)) return true;
  if (i >= end || !isEmbeddingSplitSpace(content.codeUnitAt(i))) return false;
  if (_isSentencePunct(prev)) return true;
  if (_isClosingQuoteOrParen(prev) &&
      i - 2 >= cursor &&
      _isSentencePunct(content.codeUnitAt(i - 2))) {
    return true;
  }
  return false;
}

/// Whether [text] ends at a comma, including Arabic and CJK forms.
bool endsWithClauseBreak(String text) {
  final c = _utterancePunctuation(text, 0, text.length);
  return c == 0x2C || c == 0x060C || c == 0x3001 || c == 0xFF0C;
}

/// Splits an oversized turn or paragraph into cap-bounded pieces: paragraph
/// break (if multi-paragraph), then sentence boundary, then whitespace, then
/// Unicode scalar boundary. Each natural break is taken only when the trimmed
/// text it keeps is at least half of the fitting span, avoiding tiny fragments.
List<(int, int)> _splitLong(
  String content,
  int start,
  int end,
  int maxChars,
  int maxEstimatedTokens,
) {
  final pieces = <(int, int)>[];
  var cursor = start;
  var limit = end;
  while (limit > cursor && _isTrimWhitespace(content.codeUnitAt(limit - 1))) {
    limit--;
  }
  while (cursor < limit) {
    while (cursor < limit && _isTrimWhitespace(content.codeUnitAt(cursor))) {
      cursor++;
    }
    if (cursor >= limit) break;
    if (_fitsCap(content, cursor, limit, maxChars, maxEstimatedTokens)) {
      pieces.add((cursor, limit));
      break;
    }
    final maxEnd = _findMaxFittingEnd(
      content,
      cursor,
      limit,
      maxChars,
      maxEstimatedTokens,
    );
    final minCut = cursor + (maxEnd - cursor + 1) ~/ 2;
    int? paragraphCut, sentenceCut, spaceCut;
    // End of the text a cut at i would keep (trailing whitespace trimmed).
    // It only falls as i falls, and each whitespace run is walked once.
    int? retained;
    for (var i = math.min(maxEnd, limit); i >= minCut; i--) {
      var kept = retained != null && retained <= i ? retained : i;
      while (kept > cursor && _isTrimWhitespace(content.codeUnitAt(kept - 1))) {
        kept--;
      }
      retained = kept;
      // A natural break must keep at least half of the fitting span as text,
      // not as whitespace that trimming then removes.
      if (kept < minCut) break;
      if (paragraphCut == null && _isParagraphBreak(content, i, limit)) {
        paragraphCut = i;
        break;
      }
      if (sentenceCut == null && isSentenceEnd(content, cursor, i, limit)) {
        sentenceCut = i;
      }
      if (spaceCut == null &&
          i < limit &&
          isEmbeddingSplitSpace(content.codeUnitAt(i))) {
        spaceCut = i;
      }
    }
    var cut = paragraphCut ?? sentenceCut ?? spaceCut ?? maxEnd;
    final piece = _trimBounds(content, cursor, cut);
    if (piece != null) {
      pieces.add(piece);
    } else {
      // Only whitespace before the chosen break; fall back to hard scalar cap.
      cut = maxEnd;
      final fallback = _trimBounds(content, cursor, cut);
      if (fallback != null) pieces.add(fallback);
    }
    cursor = cut;
  }
  return pieces;
}

/// Chunks [content] once for both BM25 and semantic indexing.
/// [speakerLabel] marks a single-speaker source (one diarized utterance); then
/// inline speaker labels are not parsed.
List<SourceChunk> chunkSource(
  String content, {
  String? speakerLabel,
  int? baseOffsetMs,
  int? baseEndMs,
  int maxChars = maxChunkChars,
  int maxEstimatedTokens = maxChunkEstimatedTokens,
}) {
  // Every cap must fit any single Unicode scalar: at most two UTF-16 units and
  // two estimated tokens beyond the prefix overhead.
  if (maxChars < 2 || maxEstimatedTokens < e5PrefixTokenOverhead + 2) {
    throw ArgumentError('Invalid chunk cap');
  }
  final turns = _turns(content, parseSpeakers: speakerLabel == null);
  final chunks = <SourceChunk>[];
  void add(int rawStart, int rawEnd, List<_Turn> parts, int nextIndex) {
    final bounds = _trimBounds(content, rawStart, rawEnd);
    if (bounds == null) return;
    final (start, end) = bounds;
    final text = content.substring(start, end);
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
    final first = turns[i];
    final firstBounds = _trimBounds(content, first.start, first.end);
    if (firstBounds == null) {
      i++;
      continue;
    }
    if (!_fitsCap(
      content,
      firstBounds.$1,
      firstBounds.$2,
      maxChars,
      maxEstimatedTokens,
    )) {
      for (final (s, e) in _splitLong(
        content,
        firstBounds.$1,
        firstBounds.$2,
        maxChars,
        maxEstimatedTokens,
      )) {
        add(s, e, [first], i + 1);
      }
      i++;
      continue;
    }
    var j = i + 1;
    while (j < turns.length) {
      final candidate = _trimBounds(content, first.start, turns[j].end);
      if (candidate == null ||
          !_fitsCap(
            content,
            candidate.$1,
            candidate.$2,
            maxChars,
            maxEstimatedTokens,
          )) {
        break;
      }
      j++;
    }
    final last = turns[j - 1];
    add(first.start, last.end, turns.sublist(i, j), j);
    if (j >= turns.length) break;
    // Overlap: for speaker/timed transcripts, repeat a short final turn so a
    // reply keeps its question, but only if it fits alongside the next turn
    // without creating a duplicate.
    final nextPair = _trimBounds(content, last.start, turns[j].end);
    final carry =
        j - i > 1 &&
        (last.speaker != null || last.offsetMs != null) &&
        last.end - last.start <= _overlapTurnChars &&
        nextPair != null &&
        _fitsCap(
          content,
          nextPair.$1,
          nextPair.$2,
          maxChars,
          maxEstimatedTokens,
        );
    i = carry ? j - 1 : j;
  }
  return chunks;
}

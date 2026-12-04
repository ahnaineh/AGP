import 'package:genkit/genkit.dart';

/// Where a model runs. Synthetic means a scripted test model.
enum ModelLocality { sameMachine, remote, synthetic }

class ModelCapabilities {
  const ModelCapabilities({
    required this.modelName,
    required this.locality,
    required this.toolCalling,
    required this.maxContextCharacters,
    this.transportCancellation = false,
    this.constrainedJson = false,
    this.requiredToolChoice = false,
  });
  final String modelName;
  final ModelLocality locality;
  final bool toolCalling;

  /// Conservative bound on serialized history, in UTF-16 code units.
  final int maxContextCharacters;
  final bool transportCancellation;

  /// The adapter can send a provider-native JSON schema on a tool-free turn.
  final bool constrainedJson;

  /// The adapter can require a tool call while leaving the choice to the model.
  final bool requiredToolChoice;
}

class AgentFailure implements Exception {
  const AgentFailure(this.code);
  final String code;
  @override
  String toString() => 'AgentFailure($code)';
}

/// Host-owned budget shared by every model/tool call of one user request,
/// including delegated memory investigations.
class RequestBudget {
  RequestBudget({
    this.maxModelCalls = 24,
    this.maxToolCalls = 120,
    this.maxEncodingCalls = 72,
    this.maxTranslationCalls = 24,
  }) {
    if (maxModelCalls < 0 ||
        maxToolCalls < 0 ||
        maxEncodingCalls < 0 ||
        maxTranslationCalls < 0) {
      throw ArgumentError('Negative budget');
    }
  }

  /// Query encodings: one per searched wording (the query and each of its
  /// translations).
  final int maxModelCalls, maxToolCalls, maxEncodingCalls;

  /// Search-query translations; each is one small model call that does not
  /// count against [maxModelCalls].
  final int maxTranslationCalls;
  int _models = 0, _tools = 0, _encodings = 0, _translations = 0;
  int get modelCalls => _models;
  int get toolCalls => _tools;
  int get encodingCalls => _encodings;
  int get remainingModelCalls => maxModelCalls - _models;
  int get remainingToolCalls => maxToolCalls - _tools;

  void reserveModel() {
    if (_models >= maxModelCalls) throw const AgentFailure('model_budget');
    _models++;
  }

  void reserveTool() {
    if (_tools >= maxToolCalls) throw const AgentFailure('tool_budget');
    _tools++;
  }

  bool tryReserveEncoding() {
    if (_encodings >= maxEncodingCalls) return false;
    _encodings++;
    return true;
  }

  bool tryReserveTranslation() {
    if (_translations >= maxTranslationCalls) return false;
    _translations++;
    return true;
  }
}

/// Provider-reported usage for one model turn. Null means unknown.
class TurnUsage {
  TurnUsage(this.turn, GenerationUsage? usage)
    : reported = usage == null
          ? null
          : Map.unmodifiable({
              for (final e in usage.toJson().entries)
                if (e.key != 'custom') e.key: e.value,
            });
  TurnUsage.shifted(TurnUsage other, int offset)
    : turn = other.turn + offset,
      reported = other.reported;
  final int turn;
  final Map<String, Object?>? reported;
  Map<String, Object?> toJson() => {'turn': turn, 'reported': reported};
}

/// A user-written note attached to a meeting, as the host serves it.
class UserNote {
  const UserNote({
    required this.meetingId,
    required this.noteId,
    required this.revision,
    required this.text,
    this.offsetMs,
  });
  final String meetingId, noteId, revision, text;

  /// Time into the meeting the note refers to, when anchored.
  final int? offsetMs;
}

/// Host-owned writer for the user's meeting notes. The assistant uses it
/// when the user corrects a meeting record or asks to note something.
abstract interface class MeetingNotesWriter {
  /// Adds a note on [meetingId], optionally anchored to an exact span.
  Future<UserNote> add({
    required String meetingId,
    required String text,
    SourceAnchor? anchor,
  });

  /// Replaces the text of an existing user note. Implementations must refuse
  /// (with a [FormatException]) when the note's current revision is not
  /// [expectedRevision], so a concurrent user edit is never overwritten.
  Future<UserNote> revise({
    required String meetingId,
    required String noteId,
    required String expectedRevision,
    required String text,
  });
}

/// An exact span of a source revision (UTF-16 offsets).
typedef SourceAnchor = ({String sourceId, int revision, int start, int end});

/// Persistent identity of a cited user-authored note revision.
final class NoteCitation {
  NoteCitation({
    required this.meetingId,
    required this.noteId,
    required this.revision,
    this.endUtf16,
  }) : author = 'user';

  factory NoteCitation.fromJson(Map<String, dynamic> json) {
    final meetingId = json['meeting_id'], noteId = json['note_id'];
    final revision = json['note_revision'], author = json['author'];
    final end = json['end_utf16'];
    if (meetingId is! String ||
        noteId is! String ||
        revision is! String ||
        author != 'user' ||
        (end != null && (end is! int || end < 0))) {
      throw const FormatException('Invalid note citation');
    }
    return NoteCitation(
      meetingId: meetingId,
      noteId: noteId,
      revision: revision,
      endUtf16: end as int?,
    );
  }

  final String meetingId, noteId, revision, author;

  /// End of the prefix delivered by the note tool. Older citations lack a span.
  final int? endUtf16;

  Map<String, Object?> toJson() => {
    'meeting_id': meetingId,
    'note_id': noteId,
    'note_revision': revision,
    'author': author,
    'end_utf16': ?endUtf16,
  };
}

final _citation = RegExp(r'[ \t]*\[([SNP]?[0-9]+)\](?!\()');
final _fenceLine = RegExp(
  r'^[ \t]*(?:>[ \t]*)*(?:(?:[-+*]|[0-9]+[.)])[ \t]+)?(`{3,}|~{3,})([^\r\n]*)',
  multiLine: true,
);
final _codeDelimiter = RegExp(r'`+');
final _paragraphBreak = RegExp(r'\r?\n[ \t]*\r?\n');

bool _escaped(String text, int index) {
  var backslashes = 0;
  while (index > 0 && text.codeUnitAt(--index) == 0x5c) {
    backslashes++;
  }
  return backslashes.isOdd;
}

/// Matches citation markers in prose, using offsets into the original Markdown.
Iterable<Match> proseCitationMarkers(String text) sync* {
  final literal = _literalMarkdown(text).iterator;
  var hasLiteral = literal.moveNext();
  for (final match in _citation.allMatches(text)) {
    while (hasLiteral && literal.current.$2 <= match.start) {
      hasLiteral = literal.moveNext();
    }
    if ((!hasLiteral || match.end <= literal.current.$1) &&
        !_escaped(text, match.start)) {
      yield match;
    }
  }
}

Iterable<(int, int)> _literalMarkdown(String text) sync* {
  var proseStart = 0;
  Match? opener;
  for (final line in _fenceLine.allMatches(text)) {
    final marker = line[1]!;
    if (opener == null) {
      yield* _inlineCode(text, proseStart, line.start);
      opener = line;
      continue;
    }
    final opening = opener[1]!;
    if (marker[0] == opening[0] &&
        marker.length >= opening.length &&
        line[2]!.trim().isEmpty) {
      yield (opener.start, line.end);
      opener = null;
      proseStart = line.end;
    }
  }
  if (opener == null) {
    yield* _inlineCode(text, proseStart, text.length);
  } else {
    yield (opener.start, text.length);
  }
}

Iterable<(int, int)> _inlineCode(String text, int start, int end) sync* {
  final prose = text.substring(start, end);
  final stops = _paragraphBreak.allMatches(prose).iterator;
  var hasStop = stops.moveNext();
  final runs = _codeDelimiter.allMatches(prose).toList();
  final closing = List<int?>.filled(runs.length, null);
  final nextRunOfLength = <int, int>{};
  for (var i = runs.length - 1; i >= 0; i--) {
    final length = runs[i].end - runs[i].start;
    closing[i] = nextRunOfLength[length];
    nextRunOfLength[length] = i;
  }
  for (var i = 0; i < runs.length; i++) {
    final run = runs[i];
    if (_escaped(prose, run.start)) continue;
    while (hasStop && stops.current.end <= run.start) {
      hasStop = stops.moveNext();
    }
    final close = closing[i];
    if (close != null &&
        (!hasStop || runs[close].start < stops.current.start)) {
      yield (start + run.start, start + runs[close].end);
      i = close;
    }
  }
}

/// Replaces only prose markers and copies literal Markdown verbatim.
String mapProseCitationMarkers(String text, String? Function(String) label) {
  final result = StringBuffer();
  var position = 0;
  for (final match in proseCitationMarkers(text)) {
    result.write(text.substring(position, match.start));
    if (label(match[1]!) case final replacement?) {
      result.write(match[0]!.split('[').first);
      result.write(replacement);
    }
    position = match.end;
  }
  result.write(text.substring(position));
  return result.toString();
}

String rewriteCitationMarkers(String text, int? Function(String) number) =>
    mapProseCitationMarkers(text, (marker) {
      final label = number(marker);
      return label == null ? null : '[$label]';
    });

bool isAsciiDigit(int c) => c >= 0x30 && c <= 0x39;
bool isAsciiLowerAlnum(int c) => isAsciiDigit(c) || (c >= 0x61 && c <= 0x7A);
bool isAsciiAlnum(int c) => isAsciiLowerAlnum(c) || (c >= 0x41 && c <= 0x5A);

/// True when [value] has 1..[maxLength] code units, its first satisfies
/// [first] and every other one satisfies [rest].
bool validIdentifier(
  String value, {
  required int maxLength,
  required bool Function(int) first,
  required bool Function(int) rest,
}) {
  if (value.isEmpty || value.length > maxLength) return false;
  if (!first(value.codeUnitAt(0))) return false;
  for (var i = 1; i < value.length; i++) {
    if (!rest(value.codeUnitAt(i))) return false;
  }
  return true;
}

import 'package:genkit/genkit.dart';
import 'package:markdown/markdown.dart' as md;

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

const _handle = r'[SNP]?[0-9]+';
const _item = '$_handle(?:[ \\t]*[-–—][ \\t]*$_handle)?';
final _citation = RegExp(
  r'[ \t]*\[[ \t]*('
  '$_item(?:[ \\t]*,[ \\t]*$_item)*'
  r')[ \t]*\](?![\[(])',
);
final _range = RegExp(r'^([SNP]?)([0-9]+)[ \t]*[-–—][ \t]*([SNP]?)([0-9]+)$');
final _handleParts = RegExp(r'^([SNP]?)([0-9]+)$');

/// Expands groups and ranges only across the supplied, verified labels.
Iterable<String> citationHandles(String group, Set<String> eligible) sync* {
  for (final value in group.split(',')) {
    final item = value.trim();
    if (eligible.contains(item)) {
      yield item;
      continue;
    }
    final range = _range.firstMatch(item);
    if (range == null) continue;
    final first = int.tryParse(range[2]!);
    final last = int.tryParse(range[4]!);
    if (first == null || last == null) continue;
    final left = range[1]!;
    final right = range[3]!;
    if (left.isNotEmpty && right.isNotEmpty && left != right) continue;
    final prefix = left.isEmpty ? right : left;
    final order = first.compareTo(last);
    final matches = <(String, int)>[];
    for (final handle in eligible) {
      final parts = _handleParts.firstMatch(handle);
      if (parts == null || parts[1] != prefix) continue;
      final number = int.tryParse(parts[2]!);
      if (number != null &&
          (order <= 0
              ? number >= first && number <= last
              : number <= first && number >= last)) {
        matches.add((handle, number));
      }
    }
    matches.sort(
      (a, b) => order <= 0 ? a.$2.compareTo(b.$2) : b.$2.compareTo(a.$2),
    );
    yield* matches.map((match) => match.$1);
  }
}

final class _CitationSyntax extends md.InlineSyntax {
  _CitationSyntax(String prefix)
    : super(
        r'\['
        '${RegExp.escape(prefix)}'
        r'([0-9]+)\uE001\]',
        startCharacter: 0x5b,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(
      md.Element.empty('agp-citation')..attributes['index'] = match[1]!,
    );
    return true;
  }
}

/// Matches prose citation groups with offsets into the original Markdown.
Iterable<Match> proseCitationMarkers(String text) sync* {
  final candidates = _citation.allMatches(text).toList();
  if (candidates.isEmpty) return;
  // The Markdown AST has no source offsets. Tag candidate bracket contents in
  // a temporary copy so the parser tells us which original offsets are prose.
  // Backticks, fences, container prefixes, and line endings stay intact.
  var tag = 0;
  String prefix() => '\uE000agp$tag:';
  while (text.contains(prefix())) {
    tag++;
  }
  final marked = StringBuffer();
  var position = 0;
  for (final (index, match) in candidates.indexed) {
    final open = text.indexOf('[', match.start);
    marked
      ..write(text.substring(position, open + 1))
      ..write('${prefix()}$index\uE001]');
    position = match.end;
  }
  marked.write(text.substring(position));
  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    inlineSyntaxes: [_CitationSyntax(prefix())],
    encodeHtml: false,
  );
  final verified = <int>{};
  void collect(md.Node node) {
    if (node is! md.Element) return;
    if (node.tag == 'agp-citation') {
      verified.add(int.parse(node.attributes['index']!));
    } else if (!const {'a', 'img', 'code', 'pre'}.contains(node.tag)) {
      node.children?.forEach(collect);
    }
  }

  document.parse(marked.toString()).forEach(collect);
  for (final (index, match) in candidates.indexed) {
    if (verified.contains(index)) yield match;
  }
}

/// Replaces only prose markers and copies literal Markdown verbatim.
String mapProseCitationMarkers(String text, String? Function(String) label) {
  final result = StringBuffer();
  var position = 0;
  for (final match in proseCitationMarkers(text)) {
    result.write(text.substring(position, match.start));
    if (label(match[1]!) case final replacement?) {
      result
        ..write(match[0]!.split('[').first)
        ..write(replacement);
    }
    position = match.end;
  }
  result.write(text.substring(position));
  return result.toString();
}

String rewriteCitationMarkers(String text, Map<String, int> labels) {
  final eligible = labels.keys.toSet();
  return mapProseCitationMarkers(text, (group) {
    final numbers = citationHandles(
      group,
      eligible,
    ).map((key) => labels[key]!).toSet();
    return numbers.isEmpty ? null : '[${numbers.join(', ')}]';
  });
}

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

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

  bool get isProviderAuthorizationFailure =>
      code == 'provider_auth' ||
      code == 'provider_forbidden' ||
      code == 'chatgpt_authorization';

  @override
  String toString() => 'AgentFailure($code)';
}

/// The provider says the model's reply was unusable but could be redone: a
/// malformed function call (Gemini) or an incomplete response (ChatGPT plan).
/// The tool loop asks the model to reply again, as it does for a malformed
/// answer. Anywhere else it is a protocol error.
class RecoverableReplyFailure extends AgentFailure {
  const RecoverableReplyFailure() : super('model_protocol');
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

/// A note attached to a meeting, as the host serves it.
class UserNote {
  const UserNote({
    required this.meetingId,
    required this.noteId,
    required this.revision,
    required this.text,
    this.author = 'user',
    this.offsetMs,
  });
  final String meetingId, noteId, revision, text, author;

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

/// Persistent identity of a cited note revision.
final class NoteCitation {
  NoteCitation({
    required this.meetingId,
    required this.noteId,
    required this.revision,
    this.author = 'user',
    this.endUtf16,
  });

  factory NoteCitation.fromJson(Map<String, dynamic> json) {
    final meetingId = json['meeting_id'], noteId = json['note_id'];
    final revision = json['note_revision'], author = json['author'];
    final end = json['end_utf16'];
    if (meetingId is! String ||
        noteId is! String ||
        revision is! String ||
        author is! String ||
        (author != 'user' && author != 'assistant') ||
        (end != null && (end is! int || end < 0))) {
      throw const FormatException('Invalid note citation');
    }
    return NoteCitation(
      meetingId: meetingId,
      noteId: noteId,
      revision: revision,
      author: author,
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

const _handle = r'[SNPW]?[0-9]+';
const _item = '$_handle(?:[ \\t]*[-–—][ \\t]*$_handle)?';
const _group = '$_item(?:[ \\t]*,[ \\t]*$_item)*';
const _citationPattern =
    r'[ \t]*\[[ \t]*('
    '$_group(?:[ \\t]*\\][ \\t]*\\[[ \\t]*$_group)*'
    r')[ \t]*\]';
final _citation = RegExp(
  '$_citationPattern'
  r'(?![\[(])',
);
final _literalCitation = RegExp(_citationPattern);
final _groupSeparator = RegExp(r',|\][ \t]*\[');
final _range = RegExp(r'^([SNPW]?)([0-9]+)[ \t]*[-–—][ \t]*([SNPW]?)([0-9]+)$');
final _handleParts = RegExp(r'^([SNPW]?)([0-9]+)$');

/// Expands groups and ranges only across the supplied, verified labels.
Iterable<String> citationHandles(String group, Set<String> eligible) sync* {
  for (final value in group.split(_groupSeparator)) {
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

final _htmlEntity = RegExp(
  r'&(?:#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);',
);
final _entityDecoder = md.Document(
  inlineSyntaxes: [md.DecodeHtmlSyntax()],
  withDefaultInlineSyntaxes: false,
  encodeHtml: false,
);
final _citationEntityValue = RegExp(r'^[a-zA-Z0-9\[\], \t–—-]+$');

(String, List<int>) _decodeCitationText(String text, {bool proseOnly = false}) {
  final decoded = StringBuffer();
  final offsets = <int>[];
  var position = 0;
  for (final match in _htmlEntity.allMatches(text)) {
    decoded.write(text.substring(position, match.start));
    for (; position < match.start; position++) {
      offsets.add(position);
    }
    final entity = match[0]!;
    final decodedEntity = _entityDecoder
        .parseInline(entity)
        .map((node) => node.textContent)
        .join();
    // Decoding delimiters such as backticks before parsing could turn
    // escaped text into Markdown syntax and alter the scope of a code span.
    final value = proseOnly && !_citationEntityValue.hasMatch(decodedEntity)
        ? entity
        : decodedEntity;
    decoded.write(value);
    if (value == entity) {
      for (; position < match.end; position++) {
        offsets.add(position);
      }
    } else {
      offsets.addAll(List.filled(value.length, match.start));
      position = match.end;
    }
  }
  decoded.write(text.substring(position));
  for (; position <= text.length; position++) {
    offsets.add(position);
  }
  return (decoded.toString(), offsets);
}

/// Removes citation-shaped text after Markdown has been flattened.
String stripUnmappedCitationMarkers(String text) =>
    _decodeCitationText(text).$1.replaceAll(_literalCitation, '');

final class _CitationSyntax extends md.InlineSyntax {
  _CitationSyntax(String prefix)
    : super(
        '${RegExp.escape(prefix)}'
        r'([0-9]+):[0-9]+\uE001',
        startCharacter: 0xe000,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(
      md.Element.empty('agp-citation')..attributes['group'] = match[1]!,
    );
    return true;
  }
}

typedef ProseCitationMarker = ({int start, int end, String group});

/// Matches prose citation groups with offsets into the original Markdown.
Iterable<ProseCitationMarker> proseCitationMarkers(String text) sync* {
  final (decoded, offsets) = _decodeCitationText(text, proseOnly: true);
  final candidates = _citation.allMatches(decoded).where((match) {
    final open = decoded.indexOf('[', match.start);
    var precedingEscapes = 0;
    for (var i = open - 1; i >= 0 && decoded.codeUnitAt(i) == 0x5c; i--) {
      precedingEscapes++;
    }
    return precedingEscapes.isEven;
  }).toList();
  if (candidates.isEmpty) return;

  final original = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  )..parse(decoded);
  var nonce = 0;
  String prefix() => '\uE000agp$nonce:';
  while (decoded.contains(prefix())) {
    nonce++;
  }

  // Preserve each bracket pair so CommonMark can still identify links and
  // consume their destinations. Resolve tagged reference labels using the
  // definitions parsed from the untagged document.
  final marked = StringBuffer();
  final labels = <String, String>{};
  final lengths = <int>[];
  final brackets = RegExp(r'\[([^\[\]]+)\]');
  var position = 0;
  for (final (index, candidate) in candidates.indexed) {
    var length = 0;
    for (final group in brackets.allMatches(candidate[0]!)) {
      final start = candidate.start + group.start;
      final tag = '${prefix()}$index:${length++}\uE001';
      labels[tag] = group[1]!;
      marked
        ..write(decoded.substring(position, start + 1))
        ..write(tag)
        ..write(']');
      position = candidate.start + group.end;
    }
    lengths.add(length);
  }
  marked.write(decoded.substring(position));

  md.Node? resolveReference(String label, [String? _]) {
    final untagged = (labels[label] ?? label).trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    return original.linkReferences.containsKey(untagged)
        ? md.Element.empty('a')
        : null;
  }

  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    inlineSyntaxes: [_CitationSyntax(prefix())],
    linkResolver: resolveReference,
    imageLinkResolver: resolveReference,
    encodeHtml: false,
  );
  final seen = List.filled(candidates.length, 0);
  void collect(md.Node node) {
    if (node is! md.Element) return;
    if (node.tag == 'agp-citation') {
      seen[int.parse(node.attributes['group']!)]++;
    } else if (!const {'a', 'img', 'code', 'pre'}.contains(node.tag)) {
      node.children?.forEach(collect);
    }
  }

  document.parse(marked.toString()).forEach(collect);
  for (final (index, match) in candidates.indexed) {
    if (seen[index] == lengths[index]) {
      yield (
        start: offsets[match.start],
        end: offsets[match.end],
        group: match[1]!,
      );
    }
  }
}

/// The source whitespace preceding a marker.
String citationLeadingSpace(String value) =>
    RegExp(r'^[ \t]*').stringMatch(value)!;

/// Replaces only prose markers and copies literal Markdown verbatim.
String mapProseCitationMarkers(String text, String? Function(String) label) {
  final result = StringBuffer();
  var position = 0;
  for (final match in proseCitationMarkers(text)) {
    result.write(text.substring(position, match.start));
    if (label(match.group) case final replacement?) {
      result
        ..write(citationLeadingSpace(text.substring(match.start, match.end)))
        ..write(replacement);
    }
    position = match.end;
  }
  result.write(text.substring(position));
  return result.toString();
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

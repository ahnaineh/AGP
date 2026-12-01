import 'dart:convert';

/// Version 1 uses bounded JSON, not arbitrary Dart objects or provider state.
const eventPayloadVersion = 1;
const maxPayloadBytes = 65536;
const maxPartialInvestigationPassages = 8;

typedef InvestigationPassageRef = ({
  String sourceId,
  int revision,
  int generation,
  int startUtf16,
  int endUtf16,
});

enum RunStatus {
  queued,
  running,
  cancelRequested,
  succeeded,
  failed,
  cancelled,
  interrupted;

  bool get isTerminal => switch (this) {
    succeeded || failed || cancelled || interrupted => true,
    _ => false,
  };
}

enum DispatchStatus { reserved, unknown }

enum ReceiptOutcome { succeeded, failed }

enum MeetingActivityKind {
  transcriptImported,
  transcriptRevised,
  transcriptSaved,
  recordingStarted,
  recordingEnded,
  recordingRecap;

  bool get isRecording => switch (this) {
    recordingStarted || recordingEnded || recordingRecap => true,
    _ => false,
  };
}

/// Canonical event payloads. Each variant has a stable wire discriminator.
sealed class ChatEventData {
  const ChatEventData();
  String get type;
  Map<String, Object?> toJson();

  static ChatEventData decode(String type, String encoded, int version) {
    if (version != eventPayloadVersion) {
      throw FormatException('Unsupported event payload version: $version');
    }
    if (utf8.encode(encoded).length > maxPayloadBytes) {
      throw const FormatException('Event payload exceeds byte limit');
    }
    final value = jsonDecode(encoded);
    validateJson(value);
    if (value is! Map<String, Object?>) {
      throw const FormatException('Event payload must be an object');
    }
    String str(String key) {
      final item = value[key];
      if (item is! String) throw FormatException('Missing string: $key');
      return item;
    }

    Map<String, Object?> obj(String key) {
      final item = value[key];
      if (item is! Map<String, Object?>) {
        throw FormatException('Missing object: $key');
      }
      return item;
    }

    final ChatEventData data = switch (type) {
      'conversationCreated' => ConversationCreated(str('title')),
      'userSubmitted' => UserSubmitted(
        str('submissionId'),
        str('runId'),
        str('text'),
      ),
      'runChanged' => RunChanged(
        str('runId'),
        RunStatus.values.byName(str('status')),
        str('reason'),
      ),
      'legacyInvestigationLinked' => LegacyInvestigationLinked(
        str('originRunId'),
        str('attemptRunId'),
      ),
      'textAppended' => TextAppended(str('runId'), str('text')),
      'partialInvestigationEvidence' => PartialInvestigationEvidence(
        str('runId'),
        value['policyVersion'] as int,
        (value['passages'] as List<Object?>).map((entry) {
          if (entry is! Map<String, Object?> ||
              entry['sourceId'] is! String ||
              entry['revision'] is! int ||
              entry['generation'] is! int ||
              entry['startUtf16'] is! int ||
              entry['endUtf16'] is! int) {
            throw const FormatException('Invalid investigation passage');
          }
          return (
            sourceId: entry['sourceId'] as String,
            revision: entry['revision'] as int,
            generation: entry['generation'] as int,
            startUtf16: entry['startUtf16'] as int,
            endUtf16: entry['endUtf16'] as int,
          );
        }),
      ),
      'meetingActivity' => MeetingActivity(
        eventId: str('eventId'),
        meetingId: str('meetingId'),
        kind: MeetingActivityKind.values.byName(str('kind')),
        occurredAt: DateTime.parse(str('occurredAt')),
        sourceId: value['sourceId'] as String?,
        revision: value['revision'] as int?,
        recordingText: value['recordingText'] as String?,
      ),
      'turnDeleted' => TurnDeleted(str('runId')),
      'turnBookmarkChanged' => TurnBookmarkChanged(
        str('runId'),
        value['bookmarked'] as bool,
      ),
      'toolIntended' => ToolIntended(
        str('runId'),
        str('operationId'),
        str('callId'),
        str('tool'),
        obj('input'),
      ),
      'dispatchChanged' => DispatchChanged(
        str('runId'),
        str('operationId'),
        DispatchStatus.values.byName(str('status')),
      ),
      'toolReceipted' => ToolReceipted(
        str('runId'),
        str('operationId'),
        str('receiptId'),
        ReceiptOutcome.values.byName(str('outcome')),
        obj('result'),
      ),
      'toolReceiptRedacted' => ToolReceiptRedacted(
        str('runId'),
        str('operationId'),
        str('receiptId'),
        ReceiptOutcome.values.byName(str('outcome')),
      ),
      _ => throw FormatException('Unknown event type: $type'),
    };
    // Reject extra fields and invalid field values, including noncanonical IDs.
    if (canonicalJson(data.toJson()) != canonicalJson(value)) {
      throw const FormatException('Unexpected event fields');
    }
    return data;
  }
}

final class ConversationCreated extends ChatEventData {
  const ConversationCreated(this.title);
  final String title;
  @override
  String get type => 'conversationCreated';
  @override
  Map<String, Object?> toJson() => {'title': checkedText(title)};
}

/// Branch-scoped notice about an already committed archive change.
final class MeetingActivity extends ChatEventData {
  const MeetingActivity({
    required this.eventId,
    required this.meetingId,
    required this.kind,
    required this.occurredAt,
    this.sourceId,
    this.revision,
    this.recordingText,
  });
  final String eventId, meetingId;
  final String? sourceId, recordingText;
  final MeetingActivityKind kind;
  final DateTime occurredAt;
  final int? revision;

  @override
  String get type => 'meetingActivity';
  @override
  Map<String, Object?> toJson() {
    final source = sourceId;
    final sourceRevision = revision;
    final text = recordingText;
    if (kind.isRecording
        ? (source != null || sourceRevision != null || text == null)
        : (source == null ||
              sourceRevision == null ||
              sourceRevision < 1 ||
              text != null)) {
      throw ArgumentError('Meeting activity fields must match its kind');
    }
    return {
      'eventId': checkedId(eventId),
      'meetingId': checkedText(meetingId),
      'kind': kind.name,
      'occurredAt': occurredAt.toUtc().toIso8601String(),
      if (source != null) 'sourceId': checkedText(source),
      'revision': ?sourceRevision,
      if (text != null) 'recordingText': checkedText(text),
    };
  }
}

final class UserSubmitted extends ChatEventData {
  const UserSubmitted(this.submissionId, this.runId, this.text);
  final String submissionId, runId, text;
  @override
  String get type => 'userSubmitted';
  @override
  Map<String, Object?> toJson() => {
    'submissionId': checkedId(submissionId),
    'runId': checkedId(runId),
    'text': checkedText(text),
  };
}

final class RunChanged extends ChatEventData {
  const RunChanged(this.runId, this.status, this.reason);
  final String runId, reason;
  final RunStatus status;
  @override
  String get type => 'runChanged';
  @override
  Map<String, Object?> toJson() => {
    'runId': checkedId(runId),
    'status': status.name,
    'reason': checkedText(reason, allowEmpty: true),
  };
}

/// Lineage recovered from a desktop checkpoint written by an older release.
final class LegacyInvestigationLinked extends ChatEventData {
  const LegacyInvestigationLinked(this.originRunId, this.attemptRunId);
  final String originRunId, attemptRunId;
  @override
  String get type => 'legacyInvestigationLinked';
  @override
  Map<String, Object?> toJson() => {
    'originRunId': checkedId(originRunId),
    'attemptRunId': checkedId(attemptRunId),
  };
}

final class TextAppended extends ChatEventData {
  const TextAppended(this.runId, this.text);
  final String runId, text;
  @override
  String get type => 'textAppended';
  @override
  Map<String, Object?> toJson() => {
    'runId': checkedId(runId),
    'text': checkedText(text, allowWhitespace: true),
  };
}

/// Local references to current originals read before an investigation deadline.
/// This event contains no source text or generated draft.
final class PartialInvestigationEvidence extends ChatEventData {
  PartialInvestigationEvidence(
    this.runId,
    this.policyVersion,
    Iterable<InvestigationPassageRef> passages,
  ) : passages = List.unmodifiable(passages) {
    if (policyVersion < 1 ||
        this.passages.isEmpty ||
        this.passages.length > maxPartialInvestigationPassages ||
        this.passages.toSet().length != this.passages.length ||
        this.passages.any(
          (ref) =>
              ref.revision < 1 ||
              ref.generation < 1 ||
              ref.startUtf16 < 0 ||
              ref.endUtf16 <= ref.startUtf16,
        )) {
      throw ArgumentError('Invalid partial investigation evidence');
    }
  }

  final String runId;
  final int policyVersion;
  final List<InvestigationPassageRef> passages;

  @override
  String get type => 'partialInvestigationEvidence';
  @override
  Map<String, Object?> toJson() => {
    'runId': checkedId(runId),
    'policyVersion': policyVersion,
    'passages': [
      for (final ref in passages)
        {
          'sourceId': checkedText(ref.sourceId),
          'revision': ref.revision,
          'generation': ref.generation,
          'startUtf16': ref.startUtf16,
          'endUtf16': ref.endUtf16,
        },
    ],
  };
}

/// A previously submitted turn was removed. Replicas should drop the turn.
/// Local bookmark metadata for a finished chat turn.
final class TurnBookmarkChanged extends ChatEventData {
  const TurnBookmarkChanged(this.runId, this.bookmarked);
  final String runId;
  final bool bookmarked;
  @override
  String get type => 'turnBookmarkChanged';
  @override
  Map<String, Object?> toJson() => {
    'runId': checkedId(runId),
    'bookmarked': bookmarked,
  };
}

final class TurnDeleted extends ChatEventData {
  const TurnDeleted(this.runId);
  final String runId;
  @override
  String get type => 'turnDeleted';
  @override
  Map<String, Object?> toJson() => {'runId': checkedId(runId)};
}

final class ToolIntended extends ChatEventData {
  ToolIntended(
    this.runId,
    this.operationId,
    this.callId,
    this.tool,
    Map<String, Object?> input,
  ) : input = frozenJson(input);
  final String runId, operationId, callId, tool;
  final Map<String, Object?> input;
  @override
  String get type => 'toolIntended';
  @override
  Map<String, Object?> toJson() => {
    'runId': checkedId(runId),
    'operationId': checkedId(operationId),
    'callId': checkedId(callId),
    'tool': checkedId(tool),
    'input': input,
  };
}

final class DispatchChanged extends ChatEventData {
  const DispatchChanged(this.runId, this.operationId, this.status);
  final String runId, operationId;
  final DispatchStatus status;
  @override
  String get type => 'dispatchChanged';
  @override
  Map<String, Object?> toJson() => {
    'runId': checkedId(runId),
    'operationId': checkedId(operationId),
    'status': status.name,
  };
}

final class ToolReceipted extends ChatEventData {
  ToolReceipted(
    this.runId,
    this.operationId,
    this.receiptId,
    this.outcome,
    Map<String, Object?> result,
  ) : result = frozenJson(result);
  final String runId, operationId, receiptId;
  final ReceiptOutcome outcome;
  final Map<String, Object?> result;
  @override
  String get type => 'toolReceipted';
  @override
  Map<String, Object?> toJson() => {
    'runId': checkedId(runId),
    'operationId': checkedId(operationId),
    'receiptId': checkedId(receiptId),
    'outcome': outcome.name,
    'result': result,
  };
}

/// A receipt arrived after its turn was deleted. Its result was discarded.
final class ToolReceiptRedacted extends ChatEventData {
  const ToolReceiptRedacted(
    this.runId,
    this.operationId,
    this.receiptId,
    this.outcome,
  );
  final String runId, operationId, receiptId;
  final ReceiptOutcome outcome;
  @override
  String get type => 'toolReceiptRedacted';
  @override
  Map<String, Object?> toJson() => {
    'runId': checkedId(runId),
    'operationId': checkedId(operationId),
    'receiptId': checkedId(receiptId),
    'outcome': outcome.name,
  };
}

/// Globally ordered journal record. Sequence gaps are legal; reuse is not.
final class ChatEvent {
  const ChatEvent({
    required this.sequence,
    required this.conversationId,
    required this.branchId,
    required this.ownerEpoch,
    required this.data,
  });
  final int sequence, ownerEpoch;
  final String conversationId, branchId;
  final ChatEventData data;
}

String checkedId(String value) {
  if (!_isChatId(value)) {
    throw ArgumentError.value(
      value,
      'id',
      'Expected 1..128 ASCII ID characters',
    );
  }
  return value;
}

bool _isChatId(String value) {
  if (value.isEmpty ||
      value.length > 128 ||
      !_isAsciiAlphanumeric(value.codeUnitAt(0))) {
    return false;
  }
  for (var i = 1; i < value.length; i++) {
    if (!_isAsciiAlphanumeric(value.codeUnitAt(i)) &&
        !'_.:/-'.contains(value[i])) {
      return false;
    }
  }
  return true;
}

bool _isAsciiAlphanumeric(int code) =>
    (code >= 0x30 && code <= 0x39) ||
    (code >= 0x41 && code <= 0x5a) ||
    (code >= 0x61 && code <= 0x7a);

String checkedText(
  String value, {
  bool allowEmpty = false,
  bool allowWhitespace = false,
}) {
  if ((!allowEmpty &&
          (allowWhitespace ? value.isEmpty : value.trim().isEmpty)) ||
      value.length > 32768 ||
      value.contains('\u0000')) {
    throw ArgumentError(
      'Text must be nonempty, NUL-free and <=32768 characters',
    );
  }
  return value;
}

/// Bounded traversal happens before serialization (also rejects cycles).
void validateJson(Object? value) {
  var nodes = 0;
  void visit(Object? item, int depth) {
    if (++nodes > 4096 || depth > 16) {
      throw ArgumentError('JSON exceeds depth/node limit');
    }
    switch (item) {
      case null || bool() || int():
        return;
      case double():
        if (!item.isFinite) throw ArgumentError('Nonfinite JSON number');
      case String():
        if (item.length > 32768 || item.contains('\u0000')) {
          throw ArgumentError('JSON string exceeds limit or contains NUL');
        }
      case List<Object?>():
        if (item.length > 1024) throw ArgumentError('JSON array exceeds limit');
        for (final child in item) {
          visit(child, depth + 1);
        }
      case Map<String, Object?>():
        if (item.length > 256) throw ArgumentError('JSON object exceeds limit');
        for (final entry in item.entries) {
          if (entry.key.length > 128 || entry.key.contains('\u0000')) {
            throw ArgumentError('Invalid JSON key');
          }
          visit(entry.value, depth + 1);
        }
      default:
        throw ArgumentError('Unsupported JSON value');
    }
  }

  visit(value, 0);
}

String canonicalJson(Object? value) {
  validateJson(value);
  Object? sort(Object? item) => switch (item) {
    Map<String, Object?>() => {
      for (final key in item.keys.toList()..sort()) key: sort(item[key]),
    },
    List<Object?>() => item.map(sort).toList(),
    _ => item,
  };
  final encoded = jsonEncode(sort(value));
  if (utf8.encode(encoded).length > maxPayloadBytes) {
    throw ArgumentError('JSON exceeds $maxPayloadBytes bytes');
  }
  return encoded;
}

Map<String, Object?> frozenJson(Map<String, Object?> value) {
  // Validate/size-bound first; then recursively copy to immutable containers.
  canonicalJson(value);
  Object? freeze(Object? item) => switch (item) {
    Map<String, Object?>() => Map<String, Object?>.unmodifiable(
      item.map((key, value) => MapEntry(key, freeze(value))),
    ),
    List<Object?>() => List<Object?>.unmodifiable(item.map(freeze)),
    _ => item,
  };
  return freeze(value) as Map<String, Object?>;
}

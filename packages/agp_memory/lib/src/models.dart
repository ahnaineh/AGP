import 'timestamps.dart';

// Immutable internal contracts for durable memory. No storage dependencies.
enum SourceKind { transcript, userMessage, importedDocument }

enum SourceState { active, excluded, deleted }

enum EvidenceHealth { supported, stale, sourceRemoved }

enum LinkKind {
  navigation,
  related,
  historical,
  supersedes,
  corrects,
  contradicts,
  qualifies,
}

/// camelCase enum name to snake_case wire name.
String _wire(Enum value) {
  final out = StringBuffer();
  for (final c in value.name.codeUnits) {
    if (c >= 0x41 && c <= 0x5A) {
      out
        ..write('_')
        ..writeCharCode(c + 0x20);
    } else {
      out.writeCharCode(c);
    }
  }
  return out.toString();
}

T _enum<T extends Enum>(List<T> values, Object? value) => values.firstWhere(
  (v) => _wire(v) == value,
  orElse: () => throw FormatException('Unknown enum value: $value'),
);
void _id(String value, String name) {
  if (value.trim().isEmpty) {
    throw ArgumentError.value(value, name, 'Must not be empty');
  }
}

void _positive(int value, String name) {
  if (value < 1) throw ArgumentError.value(value, name, 'Must be positive');
}

Map<String, dynamic> _map(Object? value) =>
    Map<String, dynamic>.from(value as Map);
List<T> _list<T>(Object? value, T Function(Map<String, dynamic>) parse) =>
    (value as List? ?? []).map((v) => parse(_map(v))).toList();

class SourceRef {
  final String sourceId;
  final int revision;
  final bool historical;
  final int? startUtf16, endUtf16;
  SourceRef({
    required this.sourceId,
    required this.revision,
    this.historical = false,
    this.startUtf16,
    this.endUtf16,
  }) {
    _id(sourceId, 'sourceId');
    _positive(revision, 'revision');
    final start = startUtf16;
    final end = endUtf16;
    if ((start == null) != (end == null) ||
        (start != null && (start < 0 || end! <= start))) {
      throw ArgumentError('Invalid source evidence span');
    }
  }
  Map<String, dynamic> toJson() => {
    'type': 'source',
    'id': sourceId,
    'revision': revision,
    if (historical) 'historical': true,
    'start_utf16': ?startUtf16,
    'end_utf16': ?endUtf16,
  };
  factory SourceRef.fromJson(Map<String, dynamic> json) {
    const allowed = [
      'type',
      'kind',
      'id',
      'source_id',
      'revision',
      'historical',
      'start_utf16',
      'end_utf16',
    ];
    if (json.keys.any((key) => !allowed.contains(key))) {
      throw FormatException('Unknown source reference key');
    }
    if ((json['type'] != null && json['type'] != 'source') ||
        (json['kind'] != null && json['kind'] != 'source')) {
      throw FormatException('Expected a source reference');
    }
    return SourceRef(
      sourceId: (json['source_id'] ?? json['id']) as String,
      revision: json['revision'] as int,
      historical: (json['historical'] as bool?) ?? false,
      startUtf16: json['start_utf16'] as int?,
      endUtf16: json['end_utf16'] as int?,
    );
  }
}

class SourceRead {
  final String sourceId;
  final int revision;
  final int generation;
  SourceRead({
    required this.sourceId,
    required this.revision,
    required this.generation,
  }) {
    _id(sourceId, 'sourceId');
    _positive(revision, 'revision');
    _positive(generation, 'generation');
  }
  Map<String, dynamic> toJson() => {
    'source_id': sourceId,
    'revision': revision,
    'generation': generation,
  };
  factory SourceRead.fromJson(Map<String, dynamic> json) {
    return SourceRead(
      sourceId: json['source_id'] as String,
      revision: json['revision'] as int,
      generation: json['generation'] as int,
    );
  }
}

/// A provider token's original UTF-16 span and capture-clock bounds.
typedef TranscriptWordTiming = ({
  int startChar,
  int endChar,
  int startMs,
  int endMs,
});

class SourceInput {
  final String eventId;
  final String sourceId;
  final int revision;
  final SourceKind kind;
  final String content;
  final DateTime recordedAt;
  final DateTime ingestedAt;
  final bool finalized;
  final String? meetingId;
  final String? speakerLabel;
  final String? speakerPersonId;
  final String attribution;
  final int? startMs;
  final int? endMs;
  final List<TranscriptWordTiming> wordTimings;

  /// The language the speech provider reported for most of this source's
  /// words (a short tag such as `en` or `ar`).
  final String? language;

  /// The languages the recording was configured to transcribe, as a user
  /// set them. Empty when none was named (automatic detection).
  final List<String> configuredLanguages;

  /// The languages this source's passages are known to be in: the reported
  /// one, else the configured ones. Empty when unknown. Search uses them to
  /// choose translation targets.
  List<String> get passageLanguages =>
      language == null ? configuredLanguages : [language!];
  final String? reason;
  final List<SourceRef> replaces;
  SourceInput({
    required this.eventId,
    required this.sourceId,
    required this.revision,
    required this.kind,
    required this.content,
    required this.recordedAt,
    required this.ingestedAt,
    required this.finalized,
    this.meetingId,
    this.speakerLabel,
    this.speakerPersonId,
    this.attribution = 'unknown',
    this.startMs,
    this.endMs,
    List<TranscriptWordTiming> wordTimings = const [],
    this.language,
    List<String> configuredLanguages = const [],
    this.reason,
    List<SourceRef> replaces = const [],
  }) : wordTimings = List.unmodifiable(wordTimings),
       configuredLanguages = List.unmodifiable(configuredLanguages),
       replaces = List.unmodifiable(replaces) {
    _id(eventId, 'eventId');
    _id(sourceId, 'sourceId');
    _positive(revision, 'revision');
    _id(content, 'content');
    if (meetingId != null) _id(meetingId!, 'meetingId');
    if (speakerPersonId != null) _id(speakerPersonId!, 'speakerPersonId');
    for (final tag in [?language, ...this.configuredLanguages]) {
      if (!RegExp(r'^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$').hasMatch(tag)) {
        throw ArgumentError.value(tag, 'language');
      }
    }
    if (!const [
      'unknown',
      'suggested',
      'user_confirmed',
      'provider_attributed',
      'not_applicable',
    ].contains(attribution)) {
      throw ArgumentError.value(attribution, 'attribution');
    }
    if ((startMs == null) != (endMs == null)) {
      throw ArgumentError('Transcript offsets must be supplied as a pair');
    }
    if (speakerPersonId != null &&
        (attribution == 'unknown' || attribution == 'not_applicable')) {
      throw ArgumentError('Person attribution must be explicitly identified');
    }
    if (startMs != null && startMs! < 0 || endMs != null && endMs! < 0) {
      throw ArgumentError('Offsets must be nonnegative');
    }
    if (startMs != null && endMs != null && endMs! < startMs!) {
      throw ArgumentError('endMs precedes startMs');
    }
    var previousEnd = 0;
    var previousStartMs = startMs ?? 0;
    for (final word in this.wordTimings) {
      if (kind != SourceKind.transcript ||
          endMs == null ||
          word.startChar < previousEnd ||
          word.endChar <= word.startChar ||
          word.endChar > content.length ||
          word.startMs < previousStartMs ||
          word.endMs < word.startMs ||
          word.endMs > endMs!) {
        throw ArgumentError('Invalid transcript word timing');
      }
      previousEnd = word.endChar;
      previousStartMs = word.startMs;
    }
  }
  Map<String, dynamic> toJson() => {
    'contract_version': '0.1',
    'event_id': eventId,
    'source_id': sourceId,
    'revision': revision,
    'kind': _wire(kind),
    'content': content,
    'recorded_at': recordedAt.toUtc().toIso8601String(),
    'ingested_at': ingestedAt.toUtc().toIso8601String(),
    'finalized': finalized,
    if (meetingId != null) 'meeting_id': meetingId,
    if (speakerLabel != null) 'speaker_label': speakerLabel,
    if (speakerPersonId != null) 'speaker_person_id': speakerPersonId,
    'attribution': attribution,
    if (startMs != null) 'start_ms': startMs,
    if (endMs != null) 'end_ms': endMs,
    if (wordTimings.isNotEmpty)
      'word_timings': [
        for (final word in wordTimings)
          [word.startChar, word.endChar, word.startMs, word.endMs],
      ],
    'language': ?language,
    if (configuredLanguages.isNotEmpty)
      'configured_languages': configuredLanguages,
    if (reason != null) 'reason': reason,
    'replaces': replaces.map((v) => v.toJson()).toList(),
  };
  factory SourceInput.fromJson(Map<String, dynamic> json) {
    const allowed = [
      'contract_version',
      'event_id',
      'source_id',
      'revision',
      'kind',
      'content',
      'recorded_at',
      'ingested_at',
      'finalized',
      'meeting_id',
      'speaker_label',
      'speaker_person_id',
      'attribution',
      'start_ms',
      'end_ms',
      'word_timings',
      'language',
      'configured_languages',
      'reason',
      'replaces',
    ];
    if (json.keys.any((key) => !allowed.contains(key))) {
      throw FormatException('Unknown source input key');
    }
    if (json['contract_version'] != '0.1') {
      throw FormatException('Unsupported source contract version');
    }
    return SourceInput(
      eventId: json['event_id'] as String,
      sourceId: json['source_id'] as String,
      revision: json['revision'] as int,
      kind: _enum(SourceKind.values, json['kind']),
      content: json['content'] as String,
      recordedAt: parseTimestamp(json['recorded_at']),
      ingestedAt: parseTimestamp(json['ingested_at']),
      finalized: json['finalized'] as bool,
      meetingId: json['meeting_id'] as String?,
      speakerLabel: json['speaker_label'] as String?,
      speakerPersonId: json['speaker_person_id'] as String?,
      attribution: (json['attribution'] as String?) ?? 'unknown',
      startMs: json['start_ms'] as int?,
      endMs: json['end_ms'] as int?,
      wordTimings: [
        for (final word in json['word_timings'] as List? ?? const [])
          switch (word) {
            [final int start, final int end, final int from, final int to] => (
              startChar: start,
              endChar: end,
              startMs: from,
              endMs: to,
            ),
            _ => throw const FormatException('Invalid transcript word timing'),
          },
      ],
      language: json['language'] as String?,
      configuredLanguages: [
        for (final tag in json['configured_languages'] as List? ?? const [])
          tag as String,
      ],
      reason: json['reason'] as String?,
      replaces: _list(json['replaces'], SourceRef.fromJson),
    );
  }
}

/// Orders archived transcript passages on their capture clock. Older ASR
/// IDs encode the frame and ordinal as separate numeric path components.
int compareTranscriptSources(SourceInput left, SourceInput right) {
  final date = left.recordedAt.compareTo(right.recordedAt);
  if (date != 0) return date;

  ({int epoch, String clock, int frame, int ordinal})? position(
    SourceInput input,
  ) {
    final parts = input.sourceId.split('/');
    if (input.kind != SourceKind.transcript ||
        parts.length != 7 ||
        parts[0] != 'asr') {
      return null;
    }
    final legacyFrame = int.tryParse(parts[5]);
    final legacyOrdinal = int.tryParse(parts[6]);
    return (
      epoch: parts[3] == 'initial'
          ? 0
          : int.tryParse(parts[3].split('-').last) ?? 0,
      clock: legacyFrame != null ? parts[2] : '',
      frame: legacyFrame ?? input.startMs ?? 0,
      ordinal: legacyOrdinal ?? 0,
    );
  }

  final a = position(left), b = position(right);
  if (a == null || b == null) {
    if (a != null) return 1;
    if (b != null) return -1;
    return left.sourceId.compareTo(right.sourceId);
  }
  final epoch = a.epoch.compareTo(b.epoch);
  if (epoch != 0) return epoch;
  final clock = a.clock.compareTo(b.clock);
  if (clock != 0) return clock;
  final frame = a.frame.compareTo(b.frame);
  if (frame != 0) return frame;
  final ordinal = a.ordinal.compareTo(b.ordinal);
  return ordinal != 0 ? ordinal : left.sourceId.compareTo(right.sourceId);
}

class SourceSnapshot {
  final SourceInput input;
  final int generation;
  final SourceState state;
  final int commitSequence;
  SourceSnapshot({
    required this.input,
    required this.generation,
    required this.state,
    required this.commitSequence,
  }) {
    _positive(generation, 'generation');
    _positive(commitSequence, 'commitSequence');
  }
  Map<String, dynamic> toJson() => {
    'input': input.toJson(),
    'generation': generation,
    'state': _wire(state),
    'commit_sequence': commitSequence,
  };
  factory SourceSnapshot.fromJson(Map<String, dynamic> json) {
    return SourceSnapshot(
      input: SourceInput.fromJson(_map(json['input'])),
      generation: json['generation'] as int,
      state: _enum(SourceState.values, json['state']),
      commitSequence: json['commit_sequence'] as int,
    );
  }
}

class Meeting {
  final String id;
  final String title;
  final DateTime startedAt;
  final String timezone;
  final String? recordingId;
  Meeting({
    required this.id,
    required this.title,
    required this.startedAt,
    required this.timezone,
    this.recordingId,
  }) {
    _id(id, 'id');
    _id(title, 'title');
    _id(timezone, 'timezone');
    if (recordingId case final id?) _id(id, 'recordingId');
  }
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'started_at': startedAt.toUtc().toIso8601String(),
    'timezone': timezone,
    'recording_id': ?recordingId,
  };
  factory Meeting.fromJson(Map<String, dynamic> json) {
    return Meeting(
      id: json['id'] as String,
      title: json['title'] as String,
      startedAt: parseTimestamp(json['started_at']),
      timezone: json['timezone'] as String,
      recordingId: json['recording_id'] as String?,
    );
  }
}

class MemoryBlock {
  final String id;
  final String heading;
  final String body;
  final List<SourceRef> evidence;
  final bool inference;
  MemoryBlock({
    required this.id,
    required this.heading,
    required this.body,
    List<SourceRef> evidence = const [],
    this.inference = false,
  }) : evidence = List.unmodifiable(evidence) {
    _id(id, 'id');
    _id(body, 'body');
    if (evidence.isEmpty && !inference) {
      throw ArgumentError('Blocks without evidence must be marked inference');
    }
  }
  Map<String, dynamic> toJson() => {
    'id': id,
    'heading': heading,
    'body': body,
    'evidence': evidence.map((v) => v.toJson()).toList(),
    'inference': inference,
  };
  factory MemoryBlock.fromJson(Map<String, dynamic> json) {
    return MemoryBlock(
      id: json['id'] as String,
      heading: json['heading'] as String,
      body: json['body'] as String,
      evidence: _list(json['evidence'], SourceRef.fromJson),
      inference: (json['inference'] as bool?) ?? false,
    );
  }
}

class PageLink {
  final String? fromBlockId;
  final String targetPageId;
  final String? targetBlockId;
  final int? targetRevision;
  final LinkKind kind;
  PageLink({
    this.fromBlockId,
    required this.targetPageId,
    this.targetBlockId,
    this.targetRevision,
    this.kind = LinkKind.navigation,
  }) {
    _id(targetPageId, 'targetPageId');
    if (fromBlockId != null) _id(fromBlockId!, 'fromBlockId');
    if (targetBlockId != null) _id(targetBlockId!, 'targetBlockId');
    if (targetRevision != null) _positive(targetRevision!, 'targetRevision');
    if (kind != LinkKind.navigation &&
        kind != LinkKind.related &&
        targetRevision == null) {
      throw ArgumentError('Semantic links require targetRevision');
    }
  }
  Map<String, dynamic> toJson() => {
    if (fromBlockId != null) 'from_block_id': fromBlockId,
    'target_page_id': targetPageId,
    if (targetBlockId != null) 'target_block_id': targetBlockId,
    if (targetRevision != null) 'target_revision': targetRevision,
    'kind': _wire(kind),
  };
  factory PageLink.fromJson(Map<String, dynamic> json) {
    return PageLink(
      fromBlockId: json['from_block_id'] as String?,
      targetPageId: json['target_page_id'] as String,
      targetBlockId: json['target_block_id'] as String?,
      targetRevision: json['target_revision'] as int?,
      kind: _enum(LinkKind.values, json['kind'] ?? _wire(LinkKind.navigation)),
    );
  }
}

class PageDraft {
  final String id;
  final String title;
  final String? parentId;
  final String kind;
  final List<MemoryBlock> blocks;
  final List<PageLink> links;
  final String reason;
  PageDraft({
    required this.id,
    required this.title,
    this.parentId,
    this.kind = 'topic',
    required List<MemoryBlock> blocks,
    List<PageLink> links = const [],
    required this.reason,
  }) : blocks = List.unmodifiable(blocks),
       links = List.unmodifiable(links) {
    _id(id, 'id');
    _id(title, 'title');
    _id(kind, 'kind');
    _id(reason, 'reason');
    if (parentId != null) _id(parentId!, 'parentId');
    if (blocks.map((b) => b.id).toSet().length != blocks.length) {
      throw ArgumentError('Duplicate block ids');
    }
  }
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    if (parentId != null) 'parent_id': parentId,
    'kind': kind,
    'blocks': blocks.map((v) => v.toJson()).toList(),
    'links': links.map((v) => v.toJson()).toList(),
    'reason': reason,
  };
  factory PageDraft.fromJson(Map<String, dynamic> json) {
    return PageDraft(
      id: json['id'] as String,
      title: json['title'] as String,
      parentId: json['parent_id'] as String?,
      kind: (json['kind'] as String?) ?? 'topic',
      blocks: _list(json['blocks'], MemoryBlock.fromJson),
      links: _list(json['links'], PageLink.fromJson),
      reason: json['reason'] as String,
    );
  }
}

class PageSnapshot {
  final PageDraft? page;
  final String pageId;
  final int revision;
  final EvidenceHealth health;
  final int commitSequence;
  PageSnapshot({
    required this.page,
    required this.pageId,
    required this.revision,
    required this.health,
    required this.commitSequence,
  }) {
    _id(pageId, 'pageId');
    _positive(revision, 'revision');
    _positive(commitSequence, 'commitSequence');
    if (page != null && page!.id != pageId) {
      throw ArgumentError('Page id mismatch');
    }
  }
  Map<String, dynamic> toJson() => {
    if (page != null) 'page': page?.toJson(),
    'page_id': pageId,
    'revision': revision,
    'health': _wire(health),
    'commit_sequence': commitSequence,
  };
  factory PageSnapshot.fromJson(Map<String, dynamic> json) {
    return PageSnapshot(
      page: json['page'] == null
          ? null
          : PageDraft.fromJson(_map(json['page'])),
      pageId: json['page_id'] as String,
      revision: json['revision'] as int,
      health: _enum(EvidenceHealth.values, json['health']),
      commitSequence: json['commit_sequence'] as int,
    );
  }
}

class JobLease {
  final String id;
  final int token;
  final String kind;
  final String targetId;
  final int targetRevision;
  final DateTime expiresAt;
  JobLease({
    required this.id,
    required this.token,
    required this.kind,
    required this.targetId,
    required this.targetRevision,
    required this.expiresAt,
  }) {
    _id(id, 'id');
    _positive(token, 'token');
    _id(kind, 'kind');
    _id(targetId, 'targetId');
    _positive(targetRevision, 'targetRevision');
  }
  Map<String, dynamic> toJson() => {
    'id': id,
    'token': token,
    'kind': kind,
    'target_id': targetId,
    'target_revision': targetRevision,
    'expires_at': expiresAt.toUtc().toIso8601String(),
  };
  factory JobLease.fromJson(Map<String, dynamic> json) {
    return JobLease(
      id: json['id'] as String,
      token: json['token'] as int,
      kind: json['kind'] as String,
      targetId: json['target_id'] as String,
      targetRevision: json['target_revision'] as int,
      expiresAt: parseTimestamp(json['expires_at']),
    );
  }
}

class ChangeSet {
  final String operationId;
  final String runId;
  final Map<String, int> expectedPageRevisions;
  final List<SourceRead> sourceReads;
  final List<PageDraft> pages;
  final int policyVersion;
  final JobLease? lease;
  final int? expectedSequence;
  final List<SourceRef> observedSourceRefs;
  final Map<String, List<int>> pinnedPageRevisions;
  ChangeSet({
    required this.operationId,
    required this.runId,
    required Map<String, int> expectedPageRevisions,
    required List<SourceRead> sourceReads,
    required List<PageDraft> pages,
    this.policyVersion = 1,
    this.lease,
    this.expectedSequence,
    List<SourceRef> observedSourceRefs = const [],
    Map<String, List<int>> pinnedPageRevisions = const {},
  }) : observedSourceRefs = List.unmodifiable(observedSourceRefs),
       pinnedPageRevisions = Map.unmodifiable(
         pinnedPageRevisions.map(
           (k, v) => MapEntry(k, List<int>.unmodifiable(v)),
         ),
       ),
       expectedPageRevisions = Map.unmodifiable(expectedPageRevisions),
       sourceReads = List.unmodifiable(sourceReads),
       pages = List.unmodifiable(pages) {
    _id(operationId, 'operationId');
    _id(runId, 'runId');
    _positive(policyVersion, 'policyVersion');
    if (expectedSequence != null && expectedSequence! < 0) {
      throw ArgumentError('Expected sequence must be nonnegative');
    }
    for (final entry in this.pinnedPageRevisions.entries) {
      _id(entry.key, 'pageId');
      if (entry.value.isEmpty) {
        throw ArgumentError('Pinned revisions must not be empty');
      }
      for (final revision in entry.value) {
        _positive(revision, 'pinnedRevision');
      }
    }
    if (pages.isEmpty && lease == null) {
      throw ArgumentError('ChangeSet requires pages or a synthesis lease');
    }
    for (final entry in expectedPageRevisions.entries) {
      _id(entry.key, 'pageId');
      if (entry.value < 0) {
        throw ArgumentError('Expected revisions must be nonnegative');
      }
    }
    if (pages.map((p) => p.id).toSet().length != pages.length) {
      throw ArgumentError('Duplicate page ids');
    }
  }
  Map<String, dynamic> toJson() => {
    'operation_id': operationId,
    'run_id': runId,
    'expected_page_revisions': expectedPageRevisions,
    'source_reads': sourceReads.map((v) => v.toJson()).toList(),
    'pages': pages.map((v) => v.toJson()).toList(),
    'policy_version': policyVersion,
    if (expectedSequence != null) 'expected_sequence': expectedSequence,
    if (observedSourceRefs.isNotEmpty)
      'observed_source_refs': observedSourceRefs
          .map((ref) => ref.toJson())
          .toList(),
    if (pinnedPageRevisions.isNotEmpty)
      'pinned_page_revisions': pinnedPageRevisions,
    if (lease != null) 'lease': lease?.toJson(),
  };
  factory ChangeSet.fromJson(Map<String, dynamic> json) {
    return ChangeSet(
      operationId: json['operation_id'] as String,
      runId: json['run_id'] as String,
      expectedPageRevisions: Map<String, int>.from(
        json['expected_page_revisions'] as Map,
      ),
      sourceReads: _list(json['source_reads'], SourceRead.fromJson),
      pages: _list(json['pages'], PageDraft.fromJson),
      policyVersion: (json['policy_version'] as int?) ?? 1,
      expectedSequence: json['expected_sequence'] as int?,
      observedSourceRefs: _list(
        json['observed_source_refs'],
        SourceRef.fromJson,
      ),
      pinnedPageRevisions: (json['pinned_page_revisions'] as Map? ?? {}).map(
        (k, v) => MapEntry(k as String, List<int>.from(v as List)),
      ),
      lease: json['lease'] == null
          ? null
          : JobLease.fromJson(_map(json['lease'])),
    );
  }
}

class CommitReceipt {
  final String operationId;
  final int sequence;
  final String kind;
  final Map<String, int> changedRevisions;
  final List<String> jobIds;
  CommitReceipt({
    required this.operationId,
    required this.sequence,
    required this.kind,
    Map<String, int> changedRevisions = const {},
    List<String> jobIds = const [],
  }) : changedRevisions = Map.unmodifiable(changedRevisions),
       jobIds = List.unmodifiable(jobIds) {
    _id(operationId, 'operationId');
    _positive(sequence, 'sequence');
    _id(kind, 'kind');
    for (final e in changedRevisions.entries) {
      _id(e.key, 'pageId');
      _positive(e.value, 'revision');
    }
    for (final id in jobIds) {
      _id(id, 'jobId');
    }
  }
  Map<String, dynamic> toJson() => {
    'operation_id': operationId,
    'sequence': sequence,
    'kind': kind,
    'changed_revisions': changedRevisions,
    'job_ids': jobIds,
  };
  factory CommitReceipt.fromJson(Map<String, dynamic> json) {
    return CommitReceipt(
      operationId: json['operation_id'] as String,
      sequence: json['sequence'] as int,
      kind: json['kind'] as String,
      changedRevisions: Map<String, int>.from(
        json['changed_revisions'] as Map? ?? const {},
      ),
      jobIds: List<String>.from(json['job_ids'] as List? ?? const []),
    );
  }
}

class MemoryException implements Exception {
  final String code;
  final String message;
  MemoryException({required this.code, required this.message}) {
    _id(code, 'code');
    _id(message, 'message');
  }
  Map<String, dynamic> toJson() => {'code': code, 'message': message};
  factory MemoryException.fromJson(Map<String, dynamic> json) {
    return MemoryException(
      code: json['code'] as String,
      message: json['message'] as String,
    );
  }
  @override
  String toString() => 'MemoryException($code): $message';
}

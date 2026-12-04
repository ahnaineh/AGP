part of 'store.dart';

typedef ContextSourceRef = ({String sourceId, int revision, bool historical});

/// The host owns archive and policy checks. All reads must be read-only.
/// [version] must advance on source or eligibility changes, including deletion.
abstract interface class ContextEvidenceReader {
  Future<int> version();

  /// Confirm exact revision, historical mode, and current policy eligibility.
  Future<bool> isEligible(ContextSourceRef ref);

  /// Load a bounded excerpt for the requested revision, or return null.
  /// Called only for explicitly selected fresh evidence, after eligibility.
  Future<String?> readExcerpt(ContextSourceRef ref);
}

final class HistoricalAnswer {
  HistoricalAnswer(
    this.text, {
    Iterable<ContextSourceRef> references = const [],
  }) : references = List.unmodifiable(references);

  final String text;
  final List<ContextSourceRef> references;

  /// Recognizes the v1/v2 desktop investigation envelope saved through PR14.
  /// An uncited investigation has no source eligibility to revalidate.
  static HistoricalAnswer? decodeInvestigation(String encoded) {
    final value = jsonDecode(encoded);
    if (value is! Map<String, Object?> ||
        value['version'] is! int ||
        (value['version'] != 1 && value['version'] != 2) ||
        value['text'] is! String ||
        value['evidence'] is! List<Object?>) {
      return null;
    }
    final evidence = value['evidence'] as List<Object?>;
    if (evidence.isEmpty) return null;
    final references = <ContextSourceRef>[];
    for (final entry in evidence) {
      if (entry is! Map<String, Object?> ||
          entry['type'] != 'source' ||
          entry['id'] is! String ||
          entry['revision'] is! int ||
          (entry.containsKey('historical') && entry['historical'] is! bool)) {
        return null;
      }
      references.add((
        sourceId: entry['id'] as String,
        revision: entry['revision'] as int,
        historical: entry['historical'] == true,
      ));
    }
    return HistoricalAnswer(value['text'] as String, references: references);
  }
}

enum ContextFailure { cancelled, staleChat, staleEvidence, requestTooLarge }

final class ChatContextException implements Exception {
  const ChatContextException(this.failure);
  final ContextFailure failure;

  @override
  String toString() => 'ChatContextException: ${failure.name}';
}

final class ContextLimits {
  ContextLimits({
    this.maxBytes = 16384,
    this.maxHistoryTurns = 8,
    this.maxAnswerBytes = 65536,
    this.maxEvidenceChecks = 32,
    this.maxFreshEvidence = 4,
  }) {
    if (maxBytes < 1 ||
        maxBytes > 262144 ||
        maxHistoryTurns < 0 ||
        maxHistoryTurns > 32 ||
        maxAnswerBytes < 1 ||
        maxAnswerBytes > 262144 ||
        maxEvidenceChecks < 0 ||
        maxEvidenceChecks > 64 ||
        maxFreshEvidence < 0 ||
        maxFreshEvidence > 16) {
      throw ArgumentError('Context limits are outside supported bounds');
    }
  }

  /// Exact UTF-8 JSON bytes of [ChatContext.toJson].
  final int maxBytes;

  /// Number of most recent preceding submissions to inspect.
  final int maxHistoryTurns;

  /// Raw bytes to decode for any one successful journal answer.
  final int maxAnswerBytes;

  /// Absolute cap on distinct source eligibility probes per assembly.
  final int maxEvidenceChecks;

  /// Number of explicitly requested fresh evidence candidates to inspect.
  final int maxFreshEvidence;
}

final class ContextRequest {
  const ContextRequest._(
    this.runId,
    this.submissionId,
    this.sequence,
    this.text,
  );

  final String runId, submissionId, text;
  final int sequence;

  Map<String, Object?> toJson() => {
    'runId': runId,
    'submissionId': submissionId,
    'sequence': sequence,
    'text': text,
  };
}

enum AnswerOmission { unavailable, unverifiedEvidence, budget }

/// Provider-independent, untrusted conversation data. A terminal unsuccessful
/// turn has only its original user request and status.
final class PortableTurn {
  const PortableTurn._(
    this.request,
    this.status, {
    this.assistantText,
    this.answerOmission,
    this.investigationCheckpoints = const [],
    this.meetingOverviewCheckpoint,
    this.toolOutcomes = const [],
    this.moreToolOutcomes = false,
    this.requestExcerpt = false,
  });

  final ContextRequest request;
  final RunStatus status;
  final String? assistantText;
  final AnswerOmission? answerOmission;
  final List<ContextToolOutcome> toolOutcomes;
  final bool moreToolOutcomes, requestExcerpt;

  PortableTurn _withAnswer(
    String? text,
    AnswerOmission? omission, {
    List<String> checkpoints = const [],
    String? overview,
  }) => PortableTurn._(
    request,
    status,
    assistantText: text,
    answerOmission: omission,
    investigationCheckpoints: checkpoints,
    meetingOverviewCheckpoint: overview,
    toolOutcomes: toolOutcomes,
    moreToolOutcomes: moreToolOutcomes,
    requestExcerpt: requestExcerpt,
  );

  /// Opaque host state from a successful turn. Excluded from portable JSON
  /// and only interpreted by the investigation runtime.
  final List<String> investigationCheckpoints;

  /// Branch-local traversal state. Excluded from the provider context.
  final String? meetingOverviewCheckpoint;

  Map<String, Object?> toJson() => {
    'request': request.toJson(),
    'status': status.name,
    if (assistantText != null) 'assistantText': assistantText,
    if (answerOmission != null) 'answerOmission': answerOmission!.name,
    if (toolOutcomes.isNotEmpty)
      'toolOutcomes': toolOutcomes.map((item) => item.toJson()).toList(),
    if (moreToolOutcomes) 'moreToolOutcomes': true,
    if (requestExcerpt) 'requestExcerpt': true,
  };
}

final class ContextEvidence {
  const ContextEvidence._(this.ref, this.text);

  final ContextSourceRef ref;
  final String text;

  Map<String, Object?> toJson() => {
    'sourceId': ref.sourceId,
    'revision': ref.revision,
    'historical': ref.historical,
    'text': text,
  };
}

final class ChatContext {
  ChatContext._({
    required this.current,
    required List<PortableTurn> history,
    required List<ContextEvidence> freshEvidence,
    required this.historyTruncated,
    required this.continuation,
    required List<ContextMeetingActivity> meetingActivity,
    required this.meetingActivityTruncated,
    required this.serializedBytes,
    required this._stamp,
    required this._evidenceVersion,
    required this._assembler,
    Set<ContextSourceRef> checkedReferences = const {},
  }) : checkedReferences = Set.unmodifiable(checkedReferences),
       history = List.unmodifiable(history),
       freshEvidence = List.unmodifiable(freshEvidence),
       meetingActivity = List.unmodifiable(meetingActivity);

  final ContextRequest current;
  final List<PortableTurn> history;
  final List<ContextEvidence> freshEvidence;
  final ChatContinuation? continuation;
  final List<ContextMeetingActivity> meetingActivity;
  final bool meetingActivityTruncated;

  /// True when whole earlier turns were dropped. Individual answers have their
  /// own omission markers, including for evidence that could not be verified.
  final bool historyTruncated;
  final int serializedBytes;
  final _ChatStamp _stamp;
  final int? _evidenceVersion;
  final ChatContextAssembler _assembler;

  /// Sources behind the earlier answers and summary this context carries.
  final Set<ContextSourceRef> checkedReferences;
  String get branchId => _stamp.branchId;

  /// Stable across writer takeover, scoped to this journal and branch.
  String get investigationScope =>
      jsonEncode([_stamp.writer.storeId, branchId]);

  /// Revalidate the journal and archive before using this working context.
  Future<void> ensureCurrent({bool Function()? isCancelled}) =>
      _assembler.ensureCurrent(this, isCancelled: isCancelled);

  /// Desktop sends dialogue and continuation text from this context. Recheck
  /// their dependencies and the journal owner at transport admission.
  Future<void> ensureDialogueCurrent({bool Function()? isCancelled}) async {
    await ensureReferencesEligible(isCancelled: isCancelled);
    await _assembler._ensureChatCurrent(this, isCancelled);
  }

  /// Re-check that every source behind the earlier answers in this context
  /// is still eligible. Unlike [ensureCurrent], unrelated archive changes do
  /// not fail it, and it does not touch the chat journal, so it is safe to
  /// call while holding an archive lock.
  Future<void> ensureReferencesEligible({bool Function()? isCancelled}) async {
    final reader = _assembler.evidenceReader;
    for (final ref in checkedReferences) {
      _checkContextCancellation(isCancelled);
      if (reader == null || !await reader.isEligible(ref)) {
        throw const ChatContextException(ContextFailure.staleEvidence);
      }
    }
    _checkContextCancellation(isCancelled);
  }

  Map<String, Object?> toJson() => _contextJson(
    current,
    history.map((turn) => turn.toJson()),
    freshEvidence.map((item) => item.toJson()),
    continuation: continuation,
    meetings: meetingActivity,
    meetingsTruncated: meetingActivityTruncated,
  );
}

Map<String, Object?> _contextJson(
  ContextRequest current,
  Iterable<Map<String, Object?>> history,
  Iterable<Map<String, Object?>> evidence, {
  ChatContinuation? continuation,
  Iterable<ContextMeetingActivity> meetings = const [],
  bool meetingsTruncated = false,
}) => {
  'current': current.toJson(),
  'history': history.toList(),
  'freshEvidence': evidence.toList(),
  if (continuation != null) 'continuation': continuation.toJson(),
  if (meetings.isNotEmpty)
    'meetingActivity': meetings.map((item) => item.toJson()).toList(),
  if (meetingsTruncated) 'meetingActivityTruncated': true,
};

int _jsonBytes(Object value) => utf8.encode(jsonEncode(value)).length;

typedef _ChatStamp = ({String branchId, int head, WriterToken writer});
typedef _StoredTurn = ({
  ContextRequest request,
  RunStatus status,
  String? answer,
  bool answerTooLarge,
  List<ContextToolOutcome> tools,
  bool moreTools,
});

/// Builds an ephemeral working context from durable chat and optional fresh
/// archive reads. It does not load transcripts from past tool payloads.
final class ChatContextAssembler {
  ChatContextAssembler(this.store, {this.decodeAnswer, this.evidenceReader});

  final ChatStore store;

  /// Decode only recognized completed answer formats. Return null if unknown.
  /// A plain answer with no references must be known to be portable without
  /// verification. An investigation decoder must supply all of its citations.
  final HistoricalAnswer? Function(String encoded)? decodeAnswer;
  final ContextEvidenceReader? evidenceReader;

  Future<ChatContext> assemble({
    required WriterToken writer,
    required String branchId,
    required String runId,
    ContextLimits? limits,
    ChatCompaction? compaction,
    // Loading a valid prefix does not authorize a new summarizer dispatch.
    bool loadContinuation = false,
    // The desktop consumes only dialogue, including its continuation.
    bool dialogueOnly = false,
    Iterable<ContextSourceRef> freshEvidenceRefs = const [],
    bool Function()? isCancelled,
  }) async {
    final bounds = limits ?? ContextLimits();
    void checkCancellation() => _checkContextCancellation(isCancelled);
    checkCancellation();
    final snapshot = await store._contextSnapshot(
      writer: writer,
      branchId: checkedId(branchId),
      runId: checkedId(runId),
      limits: bounds,
      includeContinuation: loadContinuation || compaction != null,
      checkCancellation: checkCancellation,
    );
    checkCancellation();
    var used = snapshot.emptyContextBytes;
    var usedCheckpointBytes = 0;
    var foundOverviewCheckpoint = false;

    final reader = evidenceReader;
    int? evidenceVersion;
    final eligibility = <ContextSourceRef, bool>{};
    // Sources behind the answers and summary this context actually carries.
    final carried = <ContextSourceRef>{};
    Future<bool> eligible(ContextSourceRef ref) async {
      checkCancellation();
      if (reader == null ||
          ref.revision < 1 ||
          ref.sourceId.length > 32768 ||
          ref.sourceId.trim().isEmpty ||
          ref.sourceId.contains('\u0000')) {
        return false;
      }
      if (eligibility.containsKey(ref)) return eligibility[ref]!;
      if (eligibility.length >= bounds.maxEvidenceChecks) return false;
      evidenceVersion ??= await reader.version();
      checkCancellation();
      final result = await reader.isEligible(ref);
      checkCancellation();
      return eligibility[ref] = result;
    }

    final fresh = <ContextEvidence>[];
    final seen = <ContextSourceRef>{};
    // Explicit current evidence has first claim on space after the user request.
    for (final ref in freshEvidenceRefs.take(bounds.maxFreshEvidence)) {
      if (!seen.add(ref) || !await eligible(ref)) continue;
      final text = await reader!.readExcerpt(ref);
      checkCancellation();
      if (text == null ||
          text.length > bounds.maxBytes ||
          text.trim().isEmpty) {
        continue;
      }
      final item = ContextEvidence._(ref, text);
      final bytes = _jsonBytes(item.toJson()) + (fresh.isEmpty ? 0 : 1);
      if (used + bytes > bounds.maxBytes) continue;
      fresh.add(item);
      used += bytes;
    }

    Future<void> checkEvidence(List<ContextSourceRef> batchRefs) async {
      checkCancellation();
      if (evidenceVersion case final version?) {
        if (await reader!.version() != version &&
            (!dialogueOnly ||
                !await _allEligible(batchRefs, reader.isEligible))) {
          throw const ChatContextException(ContextFailure.staleEvidence);
        }
      }
      checkCancellation();
    }

    final meetings = <ContextMeetingActivity>[];
    const meetingsMarkerBytes = ',"meetingActivityTruncated":true'
        .length; // ,"meetingActivityTruncated":true
    final meetingLimit = min(bounds.maxBytes ~/ 6, 1500);
    var meetingBytes = 0;
    // Recording boundaries have no source of their own. Include them only
    // for meetings with a current archive anchor in this bounded window.
    final currentActivities = <int>{};
    final archivedMeetings = <String>{};
    for (final item in snapshot.meetings) {
      final activity = item._activity;
      if ((activity.sourceId, activity.revision) case (
        final sourceId?,
        final revision?,
      )) {
        if (!await eligible((
          sourceId: sourceId,
          revision: revision,
          historical: false,
        ))) {
          continue;
        }
        currentActivities.add(item.sequence);
        archivedMeetings.add(activity.meetingId);
      }
    }
    final candidates = snapshot.meetings.where(
      (item) =>
          currentActivities.contains(item.sequence) ||
          (item._activity.sourceId == null &&
              archivedMeetings.contains(item._activity.meetingId)),
    );
    var meetingsTruncated = candidates.length > 8;
    for (final item in candidates.take(8)) {
      final bytes =
          _jsonBytes(item.toJson()) +
          (meetings.isEmpty ? ',"meetingActivity":[]'.length : 1);
      if (meetingBytes + bytes + meetingsMarkerBytes > meetingLimit ||
          used + meetingBytes + bytes + meetingsMarkerBytes > bounds.maxBytes) {
        meetingsTruncated = true;
        continue;
      }
      meetings.add(item);
      meetingBytes += bytes;
    }
    if (meetingBytes + used + meetingsMarkerBytes > bounds.maxBytes) {
      meetingsTruncated = false;
    }
    used += meetingBytes + (meetingsTruncated ? meetingsMarkerBytes : 0);

    var saved = snapshot.continuation;
    var continuation = saved;
    var preserveSaved = false;
    if (continuation != null) {
      if (!await _allEligible(continuation._references, eligible)) {
        continuation = null;
      } else if (_continuationBytes(continuation) > bounds.maxBytes - used ||
          _jsonBytes(continuation.text) >
              (compaction?.maxSummaryBytes ?? 4096)) {
        preserveSaved = true;
        continuation = null;
      }
    }
    // Reserve summary space preventively, but let the current request and
    // meeting metadata use it when little context space remains.
    final summaryAllowance = compaction == null
        ? 0
        : min(compaction.maxSummaryBytes + 70, (bounds.maxBytes - used) ~/ 2);
    final tailLimit =
        bounds.maxBytes -
        max(
          summaryAllowance,
          continuation == null ? 0 : _continuationBytes(continuation),
        );

    final newestFirst = <PortableTurn>[];
    for (final row in snapshot.previous) {
      checkCancellation();
      if (row.request.sequence <= (continuation?.throughSequence ?? 0)) break;
      var turn = PortableTurn._(
        row.request,
        row.status,
        answerOmission: row.status == RunStatus.succeeded
            ? row.answerTooLarge
                  ? AnswerOmission.budget
                  : AnswerOmission.unavailable
            : null,
        toolOutcomes: row.tools,
        moreToolOutcomes: row.moreTools,
      );
      final separator = newestFirst.isEmpty ? 0 : 1;
      var bytes = _jsonBytes(turn.toJson()) + separator;
      if (used + bytes + usedCheckpointBytes > tailLimit) break;

      final overviewCheckpoint = foundOverviewCheckpoint
          ? null
          : _meetingOverviewCheckpoint(row.answer);
      if (overviewCheckpoint != null) foundOverviewCheckpoint = true;
      // Prefer the latest resumable state over replaying its prose when both
      // would exceed the portable-context assembly budget.
      final overviewBytes = overviewCheckpoint == null
          ? 0
          : _jsonBytes(overviewCheckpoint) + 4;
      final answer = _decode(row);
      if (answer != null && answer.text.trim().isNotEmpty) {
        final withAnswer = turn._withAnswer(answer.text, null);
        final answerBytes = answer.text.length > bounds.maxBytes
            ? bounds.maxBytes + 1
            : _jsonBytes(withAnswer.toJson()) + separator;
        if (used + answerBytes + usedCheckpointBytes + overviewBytes >
            tailLimit) {
          turn = turn._withAnswer(null, AnswerOmission.budget);
        } else {
          if (await _allEligible(answer.references, eligible)) {
            turn = withAnswer;
            carried.addAll(answer.references);
          } else {
            turn = turn._withAnswer(null, AnswerOmission.unverifiedEvidence);
          }
        }
        bytes = _jsonBytes(turn.toJson()) + separator;
        if (used + bytes + usedCheckpointBytes > tailLimit) break;
      }
      final checkpoints = _investigationCheckpoints(row.answer);
      if (checkpoints.isNotEmpty || overviewCheckpoint != null) {
        // The sidecar has its own byte cap and shares the context's aggregate
        // assembly limit even though it is intentionally absent from toJson.
        final checkpointBytes = _jsonBytes([checkpoints, overviewCheckpoint]);
        if (used + bytes + usedCheckpointBytes + checkpointBytes <= tailLimit) {
          usedCheckpointBytes += checkpointBytes;
          turn = turn._withAnswer(
            turn.assistantText,
            turn.answerOmission,
            checkpoints: checkpoints,
            overview: overviewCheckpoint,
          );
        }
      }
      newestFirst.add(turn);
      used += bytes;
    }

    var truncated =
        snapshot.hasOlderTurns || newestFirst.length < snapshot.previous.length;
    if (compaction != null) {
      int before() =>
          newestFirst.lastOrNull?.request.sequence ?? snapshot.current.sequence;
      Future<bool> hasGap() => store._hasUncoveredTurns(
        branchId,
        continuation?.throughSequence ?? 0,
        before(),
      );
      truncated = await hasGap();
      if (truncated && summaryAllowance > 70) {
        // On overflow, compact a few turns beyond the gap so the next
        // ordinary Send doesn't immediately require another summary call.
        final cutoff = newestFirst.length > 6
            ? newestFirst[newestFirst.length - 5].request.sequence
            : before();
        final maxSummaryBytes = min(
          compaction.maxSummaryBytes,
          summaryAllowance - 70,
        );
        for (var i = 0; i < compaction.maxBatches; i++) {
          checkCancellation();
          final page = await store._compactionPage(
            branchId,
            continuation?.throughSequence ?? 0,
            cutoff,
            bounds,
            checkCancellation,
          );
          final batch = await _continuationBatch(
            page,
            continuation,
            compaction.maxInputBytes,
            maxSummaryBytes,
            eligible,
          );
          if (batch == null) break;

          Future<void> checkSnapshot() async {
            await checkEvidence(batch.refs);
            if (await store._contextHead(writer, branchId, runId) !=
                snapshot.stamp.head) {
              throw const ChatContextException(ContextFailure.staleChat);
            }
            checkCancellation();
          }

          await checkSnapshot();
          final summary = (await compaction.summarize(
            batch.input,
            checkSnapshot,
          ))?.trim();
          await checkSnapshot();
          if (summary == null ||
              summary.isEmpty ||
              summary.contains('\u0000') ||
              _jsonBytes(summary) > maxSummaryBytes) {
            break;
          }
          final next = ChatContinuation._(
            batch.input._turns.last.request.sequence,
            summary,
            batch.refs,
          );
          // A smaller context can rebuild only part of a usable saved prefix
          // within this run's batch limit. Keep that partial rebuild in memory.
          if (compaction.persistToBranch &&
              (!preserveSaved ||
                  next.throughSequence > saved!.throughSequence)) {
            Future<void> commit() => store._saveContinuation(
              snapshot.stamp,
              runId,
              saved,
              next,
              checkCancellation,
            );
            if (compaction.withPublicationFence case final fence?) {
              await fence(commit);
            } else {
              await commit();
            }
            saved = next;
            preserveSaved = false;
          }
          continuation = next;
          newestFirst.removeWhere(
            (turn) => turn.request.sequence <= next.throughSequence,
          );
        }
        truncated = await hasGap();
      }
    }

    final history = newestFirst.reversed.toList();
    final activity = meetings.reversed.toList();
    final context = ChatContext._(
      checkedReferences: {...carried, ...?continuation?._references},
      current: snapshot.current,
      history: history,
      freshEvidence: fresh,
      continuation: continuation,
      meetingActivity: activity,
      meetingActivityTruncated: meetingsTruncated,
      historyTruncated: truncated,
      serializedBytes: _jsonBytes(
        _contextJson(
          snapshot.current,
          history.map((turn) => turn.toJson()),
          fresh.map((item) => item.toJson()),
          continuation: continuation,
          meetings: activity,
          meetingsTruncated: meetingsTruncated,
        ),
      ),
      stamp: snapshot.stamp,
      evidenceVersion: evidenceVersion,
      assembler: this,
    );
    if (dialogueOnly) {
      await context.ensureDialogueCurrent(isCancelled: isCancelled);
    } else {
      await ensureCurrent(context, isCancelled: isCancelled);
    }
    return context;
  }

  HistoricalAnswer? _decode(_StoredTurn row) {
    try {
      if (row.answer != null) return decodeAnswer?.call(row.answer!);
    } on FormatException {
      // Unknown or malformed completed answers remain in the durable journal.
    }
    return null;
  }

  Future<({ContinuationInput input, List<ContextSourceRef> refs})?>
  _continuationBatch(
    List<_StoredTurn> page,
    ChatContinuation? previous,
    int maxBytes,
    int maxSummaryBytes,
    Future<bool> Function(ContextSourceRef) eligible,
  ) async {
    final turns = <PortableTurn>[];
    final refs = <ContextSourceRef>{...?previous?._references};
    final input = ContinuationInput._(previous, turns, maxSummaryBytes);
    for (final row in page) {
      if (!row.status.isTerminal) break;
      var requestOnly = PortableTurn._(
        row.request,
        row.status,
        answerOmission: row.status == RunStatus.succeeded
            ? row.answerTooLarge
                  ? AnswerOmission.budget
                  : AnswerOmission.unavailable
            : null,
        toolOutcomes: row.tools,
        moreToolOutcomes: row.moreTools,
      );
      turns.add(requestOnly);
      if (_jsonBytes(input.toJson()) > maxBytes) {
        if (turns.length > 1) {
          turns.removeLast();
          break;
        }
        // One oversized turn must not block every subsequent batch.
        // Retain its canonical identities and mark the excerpt explicitly.
        final runes = row.request.text.runes.toList();
        var retained = min(1200, runes.length);
        while (true) {
          final request = row.request;
          final excerpt = retained == runes.length
              ? request.text
              : '${String.fromCharCodes(runes.take((retained + 1) ~/ 2))}'
                    ' … ${String.fromCharCodes(runes.skip(runes.length - retained ~/ 2))}';
          requestOnly = turns.last = PortableTurn._(
            ContextRequest._(
              request.runId,
              request.submissionId,
              request.sequence,
              excerpt,
            ),
            row.status,
            answerOmission: requestOnly.answerOmission,
            moreToolOutcomes: row.moreTools || row.tools.isNotEmpty,
            requestExcerpt: retained < runes.length,
          );
          if (_jsonBytes(input.toJson()) <= maxBytes) break;
          if (retained == 0) return null;
          retained ~/= 2;
        }
      }
      final answer = _decode(row);
      if (answer == null || answer.text.trim().isEmpty) continue;
      if ({...refs, ...answer.references}.length > _maxContinuationReferences ||
          !await _allEligible(answer.references, eligible)) {
        turns.last = requestOnly._withAnswer(
          null,
          AnswerOmission.unverifiedEvidence,
        );
        continue;
      }
      turns.last = requestOnly._withAnswer(answer.text, null);
      if (_jsonBytes(input.toJson()) > maxBytes) {
        turns.last = requestOnly._withAnswer(null, AnswerOmission.budget);
        continue;
      }
      refs.addAll(answer.references);
    }
    if (turns.isEmpty) return null;
    return (
      input: ContinuationInput._(
        previous,
        List.unmodifiable(turns),
        maxSummaryBytes,
      ),
      refs: refs.toList(),
    );
  }

  /// Recheck before dispatch/publication if the host has awaited other work.
  /// A branch mutation, writer takeover, archive change, or cancellation
  /// invalidates this context. No retries are performed here.
  Future<void> ensureCurrent(
    ChatContext context, {
    bool Function()? isCancelled,
  }) async {
    await ensureEvidenceCurrent(context, isCancelled: isCancelled);
    await _ensureChatCurrent(context, isCancelled);
  }

  Future<void> _ensureChatCurrent(
    ChatContext context,
    bool Function()? isCancelled,
  ) async {
    final current = await store._contextHead(
      context._stamp.writer,
      context.branchId,
      context.current.runId,
    );
    _checkContextCancellation(isCancelled);
    if (current != context._stamp.head) {
      throw const ChatContextException(ContextFailure.staleChat);
    }
  }

  /// Checks the archive fence independently. Can run in the publication hook
  /// when the chat transaction already holds the branch's publication fence.
  Future<void> ensureEvidenceCurrent(
    ChatContext context, {
    bool Function()? isCancelled,
  }) async {
    _checkContextCancellation(isCancelled);
    if (!identical(context._assembler, this)) {
      throw ArgumentError('Context belongs to another assembler');
    }
    if (context._evidenceVersion case final version?) {
      if (await evidenceReader!.version() != version) {
        _checkContextCancellation(isCancelled);
        throw const ChatContextException(ContextFailure.staleEvidence);
      }
    }
    _checkContextCancellation(isCancelled);
  }
}

List<String> _investigationCheckpoints(String? answer) {
  if (answer == null) return const [];
  try {
    final value = jsonDecode(answer);
    if (value is! Map<String, Object?> ||
        value['version'] != 2 ||
        value['investigationCheckpoints'] is! List<Object?>) {
      return const [];
    }
    final entries = value['investigationCheckpoints'] as List<Object?>;
    if (entries.length > 4 ||
        entries.any((entry) => entry is! String || entry.length > 2048)) {
      return const [];
    }
    if (_jsonBytes(entries) > 4096) return const [];
    return List<String>.unmodifiable(entries.cast<String>());
  } on FormatException {
    return const [];
  }
}

String? _meetingOverviewCheckpoint(String? answer) {
  if (answer == null) return null;
  try {
    final value = jsonDecode(answer);
    if (value is! Map || value['version'] != 2) return null;
    final checkpoint = value['meetingOverviewCheckpoint'];
    return checkpoint is String && _jsonBytes(checkpoint) <= 8192
        ? checkpoint
        : null;
  } on FormatException {
    return null;
  }
}

Future<bool> _allEligible(
  List<ContextSourceRef> references,
  Future<bool> Function(ContextSourceRef) eligible,
) async {
  if (references.length > 64) return false;
  for (final ref in references) {
    if (!await eligible(ref)) return false;
  }
  return true;
}

int _continuationBytes(ChatContinuation continuation) =>
    _jsonBytes(continuation.toJson()) + ',"continuation":'.length;

void _checkContextCancellation(bool Function()? isCancelled) {
  if (isCancelled?.call() ?? false) {
    throw const ChatContextException(ContextFailure.cancelled);
  }
}

extension _ContextReads on ChatStore {
  Future<void> _checkPublicationContext(
    WriterToken writer,
    RunRecord run,
    ChatContext context,
  ) async {
    final stamp = context._stamp;
    if (stamp.writer.storeId != writer.storeId ||
        stamp.writer.epoch != writer.epoch ||
        stamp.branchId != run.branchId ||
        context.current.runId != run.id ||
        (await branchHead(run.branchId)).sequence != stamp.head) {
      throw const ChatContextException(ContextFailure.staleChat);
    }
  }

  Future<int> _contextHead(
    WriterToken writer,
    String branchId,
    String runId,
  ) async {
    final rows = await _rows(
      '''
SELECT b.head_sequence FROM branches b JOIN runs r ON r.branch_id=b.id
JOIN writer w ON w.id=1
WHERE b.id=? AND r.id=? AND r.status='running' AND r.deleted=0
AND r.owner_epoch=w.epoch AND w.epoch=? AND w.owner=? AND w.store_id=?
''',
      [branchId, runId, writer.epoch, writer.owner, writer.storeId],
    );
    if (rows.isEmpty) {
      throw const ChatContextException(ContextFailure.staleChat);
    }
    return rows.single.read<int>('head_sequence');
  }

  Future<
    ({
      _ChatStamp stamp,
      ContextRequest current,
      List<_StoredTurn> previous,
      bool hasOlderTurns,
      int emptyContextBytes,
      ChatContinuation? continuation,
      List<ContextMeetingActivity> meetings,
    })
  >
  _contextSnapshot({
    required WriterToken writer,
    required String branchId,
    required String runId,
    required ContextLimits limits,
    required bool includeContinuation,
    required void Function() checkCancellation,
  }) => _db.transaction(() async {
    checkCancellation();
    final head = await _contextHead(writer, branchId, runId);
    checkCancellation();
    final submission = await _one(
      '''
SELECT e.sequence,r.id,r.submission_id,r.request_text
FROM events e JOIN runs r ON r.id=json_extract(e.payload,'\$.runId')
WHERE e.branch_id=? AND json_extract(e.payload,'\$.runId')=? AND e.type='userSubmitted'
''',
      [branchId, runId],
    );
    final current = _contextRequest(submission);
    final emptyContextBytes = _jsonBytes(_contextJson(current, [], []));
    if (emptyContextBytes > limits.maxBytes) {
      throw const ChatContextException(ContextFailure.requestTooLarge);
    }
    checkCancellation();
    final rows = await _rows(
      '''
SELECT e.sequence,r.id,r.submission_id,r.request_text,r.status
FROM events e JOIN runs r ON r.id=json_extract(e.payload,'\$.runId')
WHERE e.branch_id=? AND e.type='userSubmitted' AND e.sequence<?
AND r.deleted=0 AND r.withhold_context=0
ORDER BY e.sequence DESC LIMIT ?
''',
      [branchId, current.sequence, limits.maxHistoryTurns + 1],
    );
    return (
      stamp: (branchId: branchId, head: head, writer: writer),
      current: current,
      previous: await _readContextTurns(
        rows.take(limits.maxHistoryTurns),
        branchId,
        limits,
        checkCancellation,
        includeTools: includeContinuation,
      ),
      hasOlderTurns: rows.length > limits.maxHistoryTurns,
      emptyContextBytes: emptyContextBytes,
      continuation: includeContinuation
          ? await _readContinuation(branchId)
          : null,
      meetings: await _meetingActivity(branchId),
    );
  });

  Future<List<_StoredTurn>> _readContextTurns(
    Iterable<QueryRow> rows,
    String branchId,
    ContextLimits limits,
    void Function() checkCancellation, {
    required bool includeTools,
  }) async {
    final previous = <_StoredTurn>[];
    for (final row in rows) {
      checkCancellation();
      final request = _contextRequest(row);
      final status = RunStatus.values.byName(row.read<String>('status'));
      final (answer, tooLarge) =
          status == RunStatus.succeeded &&
              request.text.length <= limits.maxBytes
          ? await _contextAnswer(branchId, request.runId, limits.maxAnswerBytes)
          : (null, false);
      final tools = includeTools ? await _contextTools(request.runId) : null;
      previous.add((
        request: request,
        status: status,
        answer: answer,
        answerTooLarge: tooLarge,
        tools: List.unmodifiable(tools?.items ?? const []),
        moreTools: tools?.more ?? false,
      ));
    }
    return previous;
  }

  ContextRequest _contextRequest(QueryRow row) => ContextRequest._(
    row.read<String>('id'),
    row.read<String>('submission_id'),
    row.read<int>('sequence'),
    row.read<String>('request_text'),
  );

  Future<(String?, bool)> _contextAnswer(
    String branchId,
    String runId,
    int maxBytes,
  ) async {
    // Bound input even if a writer streamed an arbitrarily long answer.
    const maxChunks = 128;
    final chunks = await _rows(
      '''
SELECT payload,payload_version FROM events
WHERE branch_id=? AND json_extract(payload,'\$.runId')=? AND type='textAppended'
ORDER BY sequence LIMIT ?
''',
      [branchId, runId, maxChunks + 1],
    );
    if (chunks.isEmpty) return (null, false);
    if (chunks.length > maxChunks) return (null, true);
    final buffer = StringBuffer();
    var bytes = 0;
    for (final chunk in chunks) {
      final data =
          ChatEventData.decode(
                'textAppended',
                chunk.read<String>('payload'),
                chunk.read<int>('payload_version'),
              )
              as TextAppended;
      bytes += utf8.encode(data.text).length;
      if (bytes > maxBytes) return (null, true);
      buffer.write(data.text);
    }
    return (buffer.toString(), false);
  }
}

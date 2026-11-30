part of 'store.dart';

/// The host supplies its currently selected model and enforces its deadline,
/// cancellation and request budget. Null means no usable summary was generated.
final class ChatCompaction {
  ChatCompaction({
    required this.summarize,
    required this.maxInputBytes,
    required this.maxSummaryBytes,
    this.maxBatches = 2,
    this.withPublicationFence,
  }) {
    if (maxSummaryBytes < 1 ||
        maxSummaryBytes > 4096 ||
        maxInputBytes < maxSummaryBytes + 1024 ||
        maxInputBytes > 32768 ||
        maxBatches < 1 ||
        maxBatches > 4) {
      throw ArgumentError('Invalid chat compaction budget');
    }
  }

  final Future<String?> Function(
    ContinuationInput input,
    Future<void> Function() ensureCurrent,
  )
  summarize;
  final int maxInputBytes, maxSummaryBytes, maxBatches;

  /// Hosts with an archive write fence can hold it while the chat checkpoint
  /// commits. Acquire the archive fence before the chat transaction.
  final Future<void> Function(Future<void> Function() commit)?
  withPublicationFence;
}

final class ContinuationInput {
  const ContinuationInput._(this.previous, this._turns, this.maxSummaryBytes);

  final ChatContinuation? previous;
  final List<PortableTurn> _turns;
  final int maxSummaryBytes;

  Map<String, Object?> toJson() => {
    'previous': ?previous?.toJson(),
    'turns': _turns.map((turn) => turn.toJson()).toList(),
  };
}

/// Derived, untrusted dialogue continuity with an inclusive journal cursor.
final class ChatContinuation {
  ChatContinuation._(
    this.throughSequence,
    this.text,
    this._references,
    this._historyPolicy,
  );

  final int throughSequence;
  final String text;
  final List<ContextSourceRef> _references;
  final String? _historyPolicy;

  Map<String, Object?> toJson() => {
    'throughSequence': throughSequence,
    'text': text,
  };
}

Map<String, Object?> _refJson(ContextSourceRef ref) => {
  'sourceId': ref.sourceId,
  'revision': ref.revision,
  'historical': ref.historical,
};

/// Status from the journal projection. Tool inputs and result bodies stay in
/// the journal, where authorization and reconciliation are enforced.
final class ContextToolOutcome {
  const ContextToolOutcome._(this._operation);

  final ToolOperation _operation;

  Map<String, Object?> toJson() => {
    'operationId': _operation.id,
    'tool': _operation.tool,
    'state':
        _operation.outcome?.name ??
        (_operation.requiresReconciliation ? 'unresolved' : 'notDispatched'),
    'receiptId': ?_operation.receiptId,
  };
}

/// Provider-visible meeting metadata. Source identifiers are kept in the
/// journal and used by the host only to check archive eligibility.
final class ContextMeetingActivity {
  const ContextMeetingActivity._(this.sequence, this._activity);

  final int sequence;
  final MeetingActivity _activity;

  Map<String, Object?> toJson() => {
    'sequence': sequence,
    'meetingId': _activity.meetingId,
    'kind': _activity.kind.name,
    'occurredAt': _activity.occurredAt.toUtc().toIso8601String(),
    'revision': ?_activity.revision,
  };
}

const _maxContinuationReferences = 16;

extension _ContinuationStorage on ChatStore {
  Future<ChatContinuation?> _readContinuation(String branchId) async {
    final rows = await _rows(
      'SELECT * FROM chat_continuations WHERE branch_id=?',
      [branchId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final decoded = (jsonDecode(row.read<String>('references_json')) as List)
        .cast<Map<String, Object?>>();
    final policy = decoded.firstOrNull?['historyPolicy'] as String?;
    final refs = policy == null ? decoded : decoded.skip(1);
    return ChatContinuation._(
      row.read<int>('through_sequence'),
      row.read<String>('summary'),
      [
        for (final ref in refs)
          (
            sourceId: ref['sourceId'] as String,
            revision: ref['revision'] as int,
            historical: ref['historical'] as bool,
          ),
      ],
      policy,
    );
  }

  Future<void> _saveContinuation(
    _ChatStamp stamp,
    String runId,
    ChatContinuation? expected,
    ChatContinuation value,
    void Function() checkCancellation,
  ) => _mutate(stamp.writer, () async {
    final head = await _contextHead(stamp.writer, stamp.branchId, runId);
    final current = await _readContinuation(stamp.branchId);
    if (head != stamp.head ||
        current?.throughSequence != expected?.throughSequence ||
        current?.text != expected?.text ||
        current?._historyPolicy != expected?._historyPolicy) {
      throw const ChatContextException(ContextFailure.staleChat);
    }
    checkCancellation();
    await _write(
      '''
INSERT INTO chat_continuations(branch_id,through_sequence,summary,references_json)
VALUES (?,?,?,?) ON CONFLICT(branch_id) DO UPDATE SET
through_sequence=excluded.through_sequence, summary=excluded.summary,
references_json=excluded.references_json
''',
      [
        stamp.branchId,
        value.throughSequence,
        value.text,
        jsonEncode([
          // Older readers recognize the list format and fail closed on the
          // empty sentinel source, so they cannot reuse this summary.
          if (value._historyPolicy case final policy?)
            {
              'historyPolicy': policy,
              'sourceId': '',
              'revision': 0,
              'historical': false,
            },
          ...value._references.map(_refJson),
        ]),
      ],
    );
    checkCancellation();
  });

  Future<void> _invalidateCoveredRun(RunRecord run) => _write(
    '''
DELETE FROM chat_continuations WHERE branch_id=? AND through_sequence>=(
  SELECT sequence FROM events WHERE branch_id=? AND type='userSubmitted'
  AND json_extract(payload,'\$.runId')=?
)
''',
    [run.branchId, run.branchId, run.id],
  );

  Future<List<_StoredTurn>> _compactionPage(
    String branchId,
    int after,
    int before,
    ContextLimits limits,
    void Function() checkCancellation,
  ) => _db.transaction(() async {
    final rows = await _rows(
      '''
SELECT e.sequence,r.id,r.submission_id,r.request_text,r.status
FROM events e JOIN runs r ON r.id=json_extract(e.payload,'\$.runId')
WHERE e.branch_id=? AND e.type='userSubmitted' AND e.sequence>? AND e.sequence<?
AND r.deleted=0 AND r.withhold_context=0
ORDER BY e.sequence LIMIT 12
''',
      [branchId, after, before],
    );
    return _readContextTurns(
      rows,
      branchId,
      limits,
      checkCancellation,
      includeTools: true,
    );
  });

  Future<bool> _hasUncoveredTurns(
    String branchId,
    int after,
    int before,
  ) async => (await _rows(
    '''
SELECT 1 FROM events e JOIN runs r ON r.id=json_extract(e.payload,'\$.runId')
WHERE e.branch_id=? AND e.type='userSubmitted' AND e.sequence>? AND e.sequence<?
AND r.deleted=0 AND r.withhold_context=0 LIMIT 1
''',
    [branchId, after, before],
  )).isNotEmpty;

  Future<List<ContextMeetingActivity>> _meetingActivity(String branchId) async {
    final rows = await _rows(
      '''
WITH archive_activity AS (
  SELECT sequence,payload,payload_version FROM events
  WHERE branch_id=? AND type='meetingActivity'
    AND json_extract(payload, '\$.sourceId') IS NOT NULL
  ORDER BY sequence DESC LIMIT 9
), recording_boundaries AS (
  SELECT sequence,payload,payload_version FROM events
  WHERE branch_id=? AND type='meetingActivity'
    AND json_extract(payload, '\$.kind') IN ('recordingStarted','recordingEnded')
  ORDER BY sequence DESC LIMIT 9
)
SELECT * FROM archive_activity
UNION ALL SELECT * FROM recording_boundaries
ORDER BY sequence DESC
''',
      [branchId, branchId],
    );
    return [
      for (final row in rows)
        ContextMeetingActivity._(
          row.read<int>('sequence'),
          ChatEventData.decode(
                'meetingActivity',
                row.read<String>('payload'),
                row.read<int>('payload_version'),
              )
              as MeetingActivity,
        ),
    ];
  }

  Future<({List<ContextToolOutcome> items, bool more})> _contextTools(
    String runId,
  ) async {
    final rows = await _rows(
      '''
SELECT id,call_id,tool,dispatch_status,receipt_id,outcome FROM operations
WHERE run_id=? ORDER BY rowid LIMIT 13
''',
      [runId],
    );
    return (
      items: [
        for (final row in rows.take(12))
          ContextToolOutcome._(
            ToolOperation(
              row.read<String>('id'),
              runId,
              row.read<String>('call_id'),
              row.read<String>('tool'),
              switch (row.readNullable<String>('dispatch_status')) {
                final status? => DispatchStatus.values.byName(status),
                null => null,
              },
              row.readNullable<String>('receipt_id'),
              switch (row.readNullable<String>('outcome')) {
                final outcome? => ReceiptOutcome.values.byName(outcome),
                null => null,
              },
            ),
          ),
      ],
      more: rows.length > 12,
    );
  }
}

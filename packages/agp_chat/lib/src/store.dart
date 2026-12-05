import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'database.dart';
import 'events.dart';

part 'context.dart';
part 'compaction.dart';

final class WriterToken {
  const WriterToken._(this.owner, this.epoch, this.storeId);
  final String owner, storeId;
  final int epoch;
}

final class Head {
  const Head(this.sequence, this.version);
  final int sequence, version;
}

final class RunRecord {
  const RunRecord(
    this.id,
    this.branchId,
    this.status,
    this.cancelRequested,
    this.ownerEpoch, {
    this.isDeleted = false,
  });
  final String id, branchId;
  final RunStatus status;
  final bool cancelRequested;
  final bool isDeleted;
  final int? ownerEpoch;
}

final class RunAttempt {
  const RunAttempt(this.number, this.ownerEpoch, this.status);
  final int number, ownerEpoch;
  final RunStatus status;
}

final class ToolOperation {
  const ToolOperation(
    this.id,
    this.runId,
    this.callId,
    this.tool,
    this.dispatchStatus,
    this.receiptId,
    this.outcome,
  );
  final String id, runId, callId, tool;
  final DispatchStatus? dispatchStatus;
  final String? receiptId;
  final ReceiptOutcome? outcome;
  bool get requiresReconciliation =>
      receiptId == null && dispatchStatus != null;
}

final class RecoveryReport {
  RecoveryReport(List<String> interruptedRunIds, List<String> operationIds)
    : interruptedRunIds = List.unmodifiable(interruptedRunIds),
      reconciliationOperationIds = List.unmodifiable(operationIds);
  final List<String> interruptedRunIds, reconciliationOperationIds;
}

final class ChatConflict implements Exception {
  const ChatConflict(this.message);
  final String message;
  @override
  String toString() => 'ChatConflict: $message';
}

/// Single durable journal with atomic projections. Do not use a memory DB path.
///
/// Takeover is explicit: [acquireWriter] fences every previous token. Call
/// [recoverInterrupted] before scheduling work with the new writer. Neither
/// method dispatches tools or retries runs. Reads require no writer token.
final class ChatStore {
  /// [setup] runs right after SQLite opens [file] (for example, a trace).
  ChatStore.open(File file, {DatabaseSetup? setup})
    : this._(
        (install) => NativeDatabase(_durableFile(file), setup: install),
        setup,
      );

  ChatStore.inMemory()
    : this._((install) => NativeDatabase.memory(setup: install), null);

  ChatStore._(
    NativeDatabase Function(DatabaseSetup) open,
    DatabaseSetup? setup,
  ) {
    _db = ChatDatabase(
      open((db) {
        setup?.call(db);
        db.commitFilter = () => _allowPublicationCommit?.call() ?? true;
      }),
    );
  }

  late final ChatDatabase _db;
  bool Function()? _allowPublicationCommit;

  static File _durableFile(File file) {
    if (file.path.isEmpty ||
        file.path == ':memory:' ||
        file.path.startsWith('file:')) {
      throw ArgumentError('A durable filesystem path is required');
    }
    return file;
  }

  Future<void> close() => _db.close();

  Future<List<QueryRow>> _rows(String sql, [List<Object> args = const []]) =>
      _db.customSelect(sql, variables: args.map(_variable).toList()).get();
  Future<QueryRow> _one(String sql, [List<Object> args = const []]) async {
    final rows = await _rows(sql, args);
    if (rows.length != 1) throw const ChatConflict('Record does not exist');
    return rows.single;
  }

  Future<void> _write(String sql, [List<Object?> args = const []]) =>
      _db.customStatement(sql, args);

  /// Explicit owner replacement, not a lease. Multiple live owners must arrange
  /// takeover outside this package. Every mutation checks the persisted epoch.
  Future<WriterToken> acquireWriter(String owner) async {
    checkedId(owner);
    return _db.transaction(() async {
      // First statement is a write, acquiring SQLite's writer lock before read.
      await _write('UPDATE writer SET epoch=epoch+1, owner=? WHERE id=1', [
        owner,
      ]);
      final row = await _one('SELECT epoch,store_id FROM writer WHERE id=1');
      return WriterToken._(
        owner,
        row.read<int>('epoch'),
        row.read<String>('store_id'),
      );
    });
  }

  Future<T> _mutate<T>(
    WriterToken token,
    Future<T> Function() action,
  ) => _db.transaction(() async {
    // A conditional write locks and checks the fence atomically, even when
    // another connection is concurrently taking over.
    final changed = await _db.customUpdate(
      'UPDATE writer SET epoch=epoch WHERE id=1 AND epoch=? AND owner=? AND store_id=?',
      variables: [
        Variable(token.epoch),
        Variable(token.owner),
        Variable(token.storeId),
      ],
      updates: {},
    );
    if (changed != 1) throw const ChatConflict('Stale writer epoch');
    return action();
  });

  Future<void> createConversation(
    WriterToken writer, {
    required String conversationId,
    required String branchId,
    required String title,
  }) {
    checkedId(conversationId);
    checkedId(branchId);
    final data = ConversationCreated(title);
    canonicalJson(data.toJson());
    return _mutate(writer, () async {
      await _write('INSERT INTO conversations(id) VALUES (?)', [
        conversationId,
      ]);
      await _write('INSERT INTO branches(id,conversation_id) VALUES (?,?)', [
        branchId,
        conversationId,
      ]);
      await _append(writer, branchId, data);
    });
  }

  /// Every branch whose id starts with [prefix], in id order.
  Future<List<String>> branchIds({String prefix = ''}) async => [
    for (final row in await _rows(
      'SELECT id FROM branches WHERE substr(id,1,length(?))=? ORDER BY id',
      [prefix, prefix],
    ))
      row.read<String>('id'),
  ];

  Future<Head> branchHead(String branchId) async => _head(
    await _one('SELECT head_sequence,version FROM branches WHERE id=?', [
      checkedId(branchId),
    ]),
  );
  Future<Head> conversationHead(String conversationId) async => _head(
    await _one('SELECT head_sequence,version FROM conversations WHERE id=?', [
      checkedId(conversationId),
    ]),
  );
  Head _head(QueryRow row) =>
      Head(row.read<int>('head_sequence'), row.read<int>('version'));

  /// Dedupe is scoped to (branch, submissionId). An identical retry returns the
  /// original run even with an old expectedVersion; changed content is rejected.
  /// One event records the user turn and its queued run in the same transaction.
  Future<String> submit(
    WriterToken writer, {
    required String branchId,
    required int expectedVersion,
    required String submissionId,
    required String runId,
    required String text,
    bool withholdFromContext = false,
  }) {
    checkedId(branchId);
    final data = UserSubmitted(submissionId, runId, text);
    canonicalJson(data.toJson());
    return _mutate(writer, () async {
      final prior = await _rows(
        'SELECT id,request_text,deleted,withhold_context FROM runs WHERE branch_id=? AND submission_id=?',
        [branchId, submissionId],
      );
      if (prior.isNotEmpty) {
        if (prior.single.read<int>('deleted') != 0) {
          throw const ChatConflict('Submission was deleted');
        }
        if (prior.single.read<String>('request_text') != text ||
            prior.single.read<String>('id') != runId ||
            (prior.single.read<int>('withhold_context') == 1) !=
                withholdFromContext) {
          throw const ChatConflict(
            'Submission ID reused with different content',
          );
        }
        return prior.single.read<String>('id');
      }
      final head = await branchHead(branchId);
      if (head.version != expectedVersion) {
        throw const ChatConflict('Branch version changed');
      }
      if ((await _rows(
        "SELECT id FROM runs WHERE branch_id=? AND status IN ('queued','running','cancelRequested')",
        [branchId],
      )).isNotEmpty) {
        throw const ChatConflict('Branch already has an active run');
      }
      await _write(
        '''INSERT INTO runs(id,branch_id,submission_id,request_text,status,withhold_context)
        VALUES (?,?,?,?,'queued',?)''',
        [runId, branchId, submissionId, text, withholdFromContext ? 1 : 0],
      );
      await _append(writer, branchId, data);
      return runId;
    });
  }

  Future<RunRecord> run(String id) async {
    final row = await _one('SELECT * FROM runs WHERE id=?', [checkedId(id)]);
    return RunRecord(
      id,
      row.read<String>('branch_id'),
      RunStatus.values.byName(row.read<String>('status')),
      row.read<int>('cancel_requested') != 0,
      row.readNullable<int>('owner_epoch'),
      isDeleted: row.read<int>('deleted') != 0,
    );
  }

  /// Bookmark a completed answer without changing its content or context.
  Future<void> setTurnBookmarked(
    WriterToken writer, {
    required String branchId,
    required String runId,
    required bool bookmarked,
  }) => _mutate(writer, () async {
    final current = await run(runId);
    if (current.branchId != branchId ||
        current.isDeleted ||
        current.status != RunStatus.succeeded) {
      throw const ChatConflict('Only saved answers can be bookmarked');
    }
    final prior = await _rows(
      "SELECT payload FROM events WHERE branch_id=? AND json_extract(payload,'\$.runId')=? "
      "AND type='turnBookmarkChanged' ORDER BY sequence DESC LIMIT 1",
      [branchId, runId],
    );
    final wasBookmarked =
        prior.isNotEmpty &&
        (jsonDecode(prior.single.read<String>('payload'))
                as Map<String, Object?>)['bookmarked'] ==
            true;
    if (wasBookmarked == bookmarked) return;
    await _append(writer, branchId, TurnBookmarkChanged(runId, bookmarked));
  });

  /// Report payloads for successful, visible turns in this branch.
  Future<Map<String, String>> readReports(String branchId) async {
    checkedId(branchId);
    final rows = await _rows(
      "SELECT p.run_id,p.payload FROM chat_reports p JOIN runs r ON r.id=p.run_id "
      "WHERE r.branch_id=? AND r.deleted=0 AND r.status='succeeded'",
      [branchId],
    );
    return {
      for (final row in rows)
        row.read<String>('run_id'): row.read<String>('payload'),
    };
  }

  /// Removes generated reports from this branch for workspace data reset.
  Future<void> deleteReports(WriterToken writer, String branchId) {
    checkedId(branchId);
    return _mutate(
      writer,
      () => _write(
        'DELETE FROM chat_reports WHERE run_id IN (SELECT id FROM runs WHERE branch_id=?)',
        [branchId],
      ),
    );
  }

  /// Removes a whole branch in one transaction: its events, runs, attempts,
  /// tool operations, reports and continuation, then its conversation when no
  /// other branch uses it. Unlike [deleteTurn], no ID or tombstone is kept, so
  /// use it only for branches whose runs made no tool dispatches that must
  /// stay reconciled. Every run must be terminal; cancel queued work first. A
  /// branch that does not exist is left alone.
  Future<void> deleteBranch(WriterToken writer, String branchId) {
    checkedId(branchId);
    return _mutate(writer, () async {
      final found = await _rows(
        'SELECT conversation_id FROM branches WHERE id=?',
        [branchId],
      );
      if (found.isEmpty) return;
      final active = await _rows(
        "SELECT 1 FROM runs WHERE branch_id=? AND status IN ('queued','running','cancelRequested') LIMIT 1",
        [branchId],
      );
      if (active.isNotEmpty) {
        throw const ChatConflict('Finish every turn before deleting a branch');
      }
      const runs = 'SELECT id FROM runs WHERE branch_id=?';
      await _write('DELETE FROM chat_reports WHERE run_id IN ($runs)', [
        branchId,
      ]);
      await _write('DELETE FROM operations WHERE run_id IN ($runs)', [
        branchId,
      ]);
      await _write('DELETE FROM attempts WHERE run_id IN ($runs)', [branchId]);
      await _write('DELETE FROM runs WHERE branch_id=?', [branchId]);
      await _write('DELETE FROM events WHERE branch_id=?', [branchId]);
      await _write('DELETE FROM chat_continuations WHERE branch_id=?', [
        branchId,
      ]);
      await _write('DELETE FROM branches WHERE id=?', [branchId]);
      final conversation = found.single.read<String>('conversation_id');
      final others = await _rows(
        'SELECT 1 FROM branches WHERE conversation_id=? LIMIT 1',
        [conversation],
      );
      if (others.isEmpty) {
        await _write('DELETE FROM events WHERE conversation_id=?', [
          conversation,
        ]);
        await _write('DELETE FROM conversations WHERE id=?', [conversation]);
      }
    });
  }

  /// Delete every member of a projected turn in one transaction.
  Future<void> deleteTurns(
    WriterToken writer, {
    required String branchId,
    required Iterable<String> runIds,
  }) => _mutate(writer, () async {
    for (final runId in runIds) {
      await deleteTurn(writer, branchId: branchId, runId: runId);
    }
  });

  /// Remove a terminal turn's request, text, event payloads and tool payloads.
  /// IDs and tool reconciliation state survive so deletion cannot permit replay.
  /// Repeating the deletion adds no events. Cancel/finalize active work first.
  Future<void> deleteTurn(
    WriterToken writer, {
    required String branchId,
    required String runId,
  }) {
    checkedId(branchId);
    checkedId(runId);
    return _mutate(writer, () async {
      final row = await _one(
        'SELECT status,deleted FROM runs WHERE id=? AND branch_id=?',
        [runId, branchId],
      );
      if (row.read<int>('deleted') != 0) return;
      if (!RunStatus.values.byName(row.read<String>('status')).isTerminal) {
        throw const ChatConflict('Only terminal turns can be deleted');
      }
      await _write("UPDATE runs SET request_text='',deleted=1 WHERE id=?", [
        runId,
      ]);
      await _write('DELETE FROM chat_reports WHERE run_id=?', [runId]);
      await _write("UPDATE operations SET input='{}' WHERE run_id=?", [runId]);
      // Store only a digest for exact retries of receipts after deletion.
      // Page by operation ID so deletion does not materialize all results.
      var afterId = '';
      while (true) {
        final receipts = await _rows(
          'SELECT id,result FROM operations WHERE run_id=? AND id>? AND receipt_id IS NOT NULL ORDER BY id LIMIT 64',
          [runId, afterId],
        );
        if (receipts.isEmpty) break;
        for (final receipt in receipts) {
          afterId = receipt.read<String>('id');
          await _write('UPDATE operations SET result=? WHERE id=?', [
            _receiptDigest(receipt.read<String>('result')),
            afterId,
          ]);
        }
      }
      await _write(
        "DELETE FROM events WHERE branch_id=? AND json_extract(payload,'\$.runId')=?",
        [branchId, runId],
      );
      // A continuation can carry paraphrases of a deleted turn.
      await _write('DELETE FROM chat_continuations WHERE branch_id=?', [
        branchId,
      ]);
      await _append(writer, branchId, TurnDeleted(runId));
    });
  }

  Future<List<RunAttempt>> attempts(String runId) async {
    checkedId(runId);
    final rows = await _rows(
      'SELECT * FROM attempts WHERE run_id=? ORDER BY number',
      [runId],
    );
    return List.unmodifiable(
      rows.map(
        (row) => RunAttempt(
          row.read<int>('number'),
          row.read<int>('owner_epoch'),
          RunStatus.values.byName(row.read<String>('status')),
        ),
      ),
    );
  }

  /// Starts the first attempt of a queued run.
  Future<void> startRun(WriterToken writer, String runId) =>
      _mutate(writer, () async {
        final current = await run(runId);
        if (current.status != RunStatus.queued) {
          throw const ChatConflict('Only queued runs can start');
        }
        await _write('INSERT INTO attempts VALUES (?,1,?,?)', [
          runId,
          writer.epoch,
          RunStatus.running.name,
        ]);
        await _write('UPDATE runs SET owner_epoch=? WHERE id=?', [
          writer.epoch,
          runId,
        ]);
        await _status(writer, current, RunStatus.running, 'started');
      });

  /// Starts a fresh, explicitly requested attempt on a read-only turn.
  /// Use zero for a submission cancelled before its first attempt. The
  /// expected attempt number makes duplicate requests harmless.
  Future<bool> resumeReadOnlyRun(
    WriterToken writer,
    String runId, {
    required int expectedAttempt,
  }) => _mutate(writer, () async {
    final current = await run(runId);
    final previous = (await attempts(runId)).lastOrNull;
    if (current.isDeleted ||
        (previous?.number ?? 0) != expectedAttempt ||
        (previous == null && current.status != RunStatus.cancelled) ||
        !{
          RunStatus.failed,
          RunStatus.cancelled,
          RunStatus.interrupted,
        }.contains(current.status)) {
      return false;
    }
    final unavailable = await _rows(
      """
SELECT 1 FROM runs WHERE branch_id=? AND status IN ('queued','running','cancelRequested')
UNION ALL SELECT 1 FROM operations WHERE run_id=?
UNION ALL SELECT 1 FROM events WHERE branch_id=? AND type='textAppended'
  AND json_extract(payload,'\$.runId')=?
LIMIT 1
""",
      [current.branchId, runId, current.branchId, runId],
    );
    if (unavailable.isNotEmpty) return false;
    await _write('INSERT INTO attempts VALUES (?,?,?,?)', [
      runId,
      expectedAttempt + 1,
      writer.epoch,
      RunStatus.running.name,
    ]);
    await _write(
      'UPDATE runs SET owner_epoch=?,cancel_requested=0 WHERE id=?',
      [writer.epoch, runId],
    );
    await _invalidateCoveredRun(current);
    await _status(writer, current, RunStatus.running, 'resumed');
    return true;
  });

  Future<void> appendText(WriterToken writer, String runId, String text) {
    final data = TextAppended(runId, text);
    canonicalJson(data.toJson());
    return _mutate(writer, () async {
      final current = await _running(writer, runId);
      await _append(writer, current.branchId, data);
    });
  }

  /// Commits the answer chunks and successful terminal status together.
  /// If supplied, [basedOn] fences the chat snapshot in the same transaction.
  /// The host can check archive freshness in [beforeCommit].
  /// [isCancelled] must be synchronous and side-effect free. SQLite calls it
  /// at commit time, after every asynchronous publication step has finished.
  Future<void> completeText(
    WriterToken writer,
    String runId,
    List<String> chunks, {
    required bool Function() isCancelled,
    ChatContext? basedOn,
    Future<void> Function()? beforeCommit,
    String? reportPayload,
  }) => _publishTerminal(
    writer,
    runId,
    RunStatus.succeeded,
    '',
    chunks.map((text) => TextAppended(runId, text)),
    isCancelled: isCancelled,
    basedOn: basedOn,
    beforeCommit: beforeCommit,
    reportPayload: reportPayload,
  );

  /// Atomically save local evidence references and the failed deadline status.
  /// The host verifies archive eligibility and holds its publication fence.
  Future<void> failWithPartialEvidence(
    WriterToken writer,
    PartialInvestigationEvidence evidence, {
    required bool Function() isCancelled,
    required ChatContext basedOn,
    Future<void> Function()? beforeCommit,
  }) => _publishTerminal(
    writer,
    evidence.runId,
    RunStatus.failed,
    'deadline',
    [evidence],
    isCancelled: isCancelled,
    basedOn: basedOn,
    beforeCommit: beforeCommit,
  );

  Future<void> _publishTerminal(
    WriterToken writer,
    String runId,
    RunStatus status,
    String reason,
    Iterable<ChatEventData> events, {
    required bool Function() isCancelled,
    ChatContext? basedOn,
    Future<void> Function()? beforeCommit,
    String? reportPayload,
  }) => _db.exclusively(() async {
    var rejectedCommit = false;
    try {
      await _mutate(writer, () async {
        if (isCancelled()) {
          throw const ChatConflict('Run publication cancelled');
        }
        final current = await _running(writer, runId);
        if (basedOn != null) {
          await _checkPublicationContext(writer, current, basedOn);
        }
        for (final data in events) {
          await _append(writer, current.branchId, data);
        }
        if (reportPayload != null) {
          await _write('INSERT INTO chat_reports VALUES (?,?)', [
            runId,
            reportPayload,
          ]);
        }
        await finish(writer, runId, status, reason: reason);
        await beforeCommit?.call();
        _allowPublicationCommit = () {
          rejectedCommit = isCancelled();
          return !rejectedCommit;
        };
      });
    } catch (_) {
      if (rejectedCommit) {
        throw const ChatConflict('Run publication cancelled');
      }
      rethrow;
    } finally {
      _allowPublicationCommit = null;
    }
  });

  /// Read the surviving sidecar from its original branch only.
  Future<PartialInvestigationEvidence?> readPartialEvidence({
    required String branchId,
    required String runId,
  }) async {
    final rows = await _rows(
      """SELECT e.payload, e.payload_version FROM events e
JOIN runs r ON r.branch_id=e.branch_id AND r.id=json_extract(e.payload,'\$.runId')
WHERE e.branch_id=? AND r.id=? AND r.deleted=0 AND r.status='failed'
AND r.cancel_requested=0 AND e.type='partialInvestigationEvidence'
AND e.sequence > COALESCE((
  SELECT max(s.sequence) FROM events s WHERE s.branch_id=e.branch_id
  AND s.type='runChanged' AND json_extract(s.payload,'\$.runId')=r.id
  AND json_extract(s.payload,'\$.status')='running'
),0) ORDER BY e.sequence DESC LIMIT 1""",
      [branchId, runId],
    );
    if (rows.isEmpty) return null;
    return ChatEventData.decode(
          'partialInvestigationEvidence',
          rows.single.read<String>('payload'),
          rows.single.read<int>('payload_version'),
        )
        as PartialInvestigationEvidence;
  }

  /// Cancellation blocks new work. It never revokes an existing dispatch permit.
  Future<void> cancel(WriterToken writer, String runId) =>
      _mutate(writer, () async {
        final current = await run(runId);
        if (current.status.isTerminal ||
            current.status == RunStatus.cancelRequested) {
          return;
        }
        if (current.status == RunStatus.running &&
            current.ownerEpoch != writer.epoch) {
          throw const ChatConflict('Recover previous owner before cancelling');
        }
        await _write('UPDATE runs SET cancel_requested=1 WHERE id=?', [runId]);
        await _status(
          writer,
          current,
          current.status == RunStatus.queued
              ? RunStatus.cancelled
              : RunStatus.cancelRequested,
          'cancellation requested',
        );
      });

  Future<void> finish(
    WriterToken writer,
    String runId,
    RunStatus status, {
    String reason = '',
  }) {
    checkedText(reason, allowEmpty: true);
    if (!{
      RunStatus.succeeded,
      RunStatus.failed,
      RunStatus.cancelled,
    }.contains(status)) {
      throw ArgumentError('Expected succeeded, failed or cancelled');
    }
    return _mutate(writer, () async {
      final current = await run(runId);
      if (current.ownerEpoch != writer.epoch ||
          !{
            RunStatus.running,
            RunStatus.cancelRequested,
          }.contains(current.status)) {
        throw const ChatConflict('Run is not owned and active');
      }
      if (current.cancelRequested && status != RunStatus.cancelled) {
        throw const ChatConflict('Cancellation must finish as cancelled');
      }
      if (status == RunStatus.succeeded &&
          (await _rows(
            'SELECT id FROM operations WHERE run_id=? AND receipt_id IS NULL',
            [runId],
          )).isNotEmpty) {
        throw const ChatConflict('Unresolved tools prevent success');
      }
      await _status(writer, current, status, reason);
    });
  }

  Future<void> intendTool(WriterToken writer, ToolIntended intent) {
    canonicalJson(intent.toJson());
    return _mutate(writer, () async {
      final current = await _running(writer, intent.runId);
      final existing = await _rows('SELECT * FROM operations WHERE id=?', [
        intent.operationId,
      ]);
      if (existing.isNotEmpty) {
        final row = existing.single;
        if (row.read<String>('run_id') != intent.runId ||
            row.read<String>('call_id') != intent.callId ||
            row.read<String>('tool') != intent.tool ||
            row.read<String>('input') != canonicalJson(intent.input)) {
          throw const ChatConflict('Operation ID reused with different intent');
        }
        return;
      }
      await _write(
        'INSERT INTO operations(id,run_id,call_id,tool,input) VALUES (?,?,?,?,?)',
        [
          intent.operationId,
          intent.runId,
          intent.callId,
          intent.tool,
          canonicalJson(intent.input),
        ],
      );
      await _append(writer, current.branchId, intent);
    });
  }

  /// Commit before executing the external operation. Only the successful first
  /// reservation authorizes dispatch. Duplicates throw; unknowns are never reset.
  Future<void> reserveDispatch(WriterToken writer, String operationId) =>
      _mutate(writer, () async {
        final operation = await toolOperation(operationId);
        final current = await _running(writer, operation.runId);
        if (operation.dispatchStatus != null || operation.receiptId != null) {
          throw const ChatConflict(
            'Dispatch already reserved; reconcile operation ID',
          );
        }
        await _write(
          "UPDATE operations SET dispatch_status='reserved' WHERE id=?",
          [operationId],
        );
        await _append(
          writer,
          current.branchId,
          DispatchChanged(
            operation.runId,
            operationId,
            DispatchStatus.reserved,
          ),
        );
      });

  /// Record transport ambiguity immediately, or let explicit startup recovery do
  /// so. Kept after failure/cancellation; no API clears a reservation for retry.
  Future<void> markDispatchUnknown(WriterToken writer, String operationId) =>
      _mutate(writer, () => _unknown(writer, operationId));

  Future<void> _unknown(WriterToken writer, String operationId) async {
    final operation = await toolOperation(operationId);
    if (operation.receiptId != null || operation.dispatchStatus == null) {
      throw const ChatConflict('No unresolved dispatch');
    }
    if (operation.dispatchStatus == DispatchStatus.unknown) {
      return;
    }
    final current = await run(operation.runId);
    await _write("UPDATE operations SET dispatch_status='unknown' WHERE id=?", [
      operationId,
    ]);
    await _invalidateCoveredRun(current);
    await _append(
      writer,
      current.branchId,
      DispatchChanged(operation.runId, operationId, DispatchStatus.unknown),
    );
  }

  /// Receipts can reconcile a reserved/unknown operation after run termination.
  /// This records supplied evidence; it does not verify the external effect.
  Future<void> recordReceipt(WriterToken writer, ToolReceipted receipt) {
    canonicalJson(receipt.toJson());
    return _mutate(writer, () async {
      final operation = await toolOperation(receipt.operationId);
      if (operation.runId != receipt.runId ||
          operation.dispatchStatus == null) {
        throw const ChatConflict('Receipt has no matching dispatch');
      }
      final current = await run(receipt.runId);
      if (!current.status.isTerminal && current.ownerEpoch != writer.epoch) {
        throw const ChatConflict(
          'Recover previous owner before recording receipt',
        );
      }
      final encoded = canonicalJson(receipt.result);
      final stored = current.isDeleted ? _receiptDigest(encoded) : encoded;
      if (operation.receiptId != null) {
        final row = await _one('SELECT result FROM operations WHERE id=?', [
          operation.id,
        ]);
        if (operation.receiptId != receipt.receiptId ||
            operation.outcome != receipt.outcome ||
            row.read<String>('result') != stored) {
          throw const ChatConflict('Conflicting receipt');
        }
        return;
      }
      await _write(
        'UPDATE operations SET receipt_id=?,outcome=?,result=? WHERE id=?',
        [receipt.receiptId, receipt.outcome.name, stored, operation.id],
      );
      await _invalidateCoveredRun(current);
      await _append(
        writer,
        current.branchId,
        current.isDeleted
            ? ToolReceiptRedacted(
                receipt.runId,
                receipt.operationId,
                receipt.receiptId,
                receipt.outcome,
              )
            : receipt,
      );
    });
  }

  Future<ToolOperation> toolOperation(String id) async {
    final row = await _one('SELECT * FROM operations WHERE id=?', [
      checkedId(id),
    ]);
    final dispatch = row.readNullable<String>('dispatch_status');
    final outcome = row.readNullable<String>('outcome');
    return ToolOperation(
      id,
      row.read<String>('run_id'),
      row.read<String>('call_id'),
      row.read<String>('tool'),
      dispatch == null ? null : DispatchStatus.values.byName(dispatch),
      row.readNullable<String>('receipt_id'),
      outcome == null ? null : ReceiptOutcome.values.byName(outcome),
    );
  }

  /// Recovery is explicit and idempotent. Queued work remains queued. All active
  /// attempts from older epochs become interrupted; their unresolved reservations
  /// and those on terminal runs become unknown. Current active work is untouched.
  Future<RecoveryReport> recoverInterrupted(
    WriterToken writer,
  ) => _mutate(writer, () async {
    final rows = await _rows(
      "SELECT id FROM runs WHERE status IN ('running','cancelRequested') AND owner_epoch < ? ORDER BY id",
      [writer.epoch],
    );
    final interrupted = <String>[];
    for (final row in rows) {
      final current = await run(row.read<String>('id'));
      await _status(
        writer,
        current,
        RunStatus.interrupted,
        'previous writer interrupted; no automatic retry',
      );
      interrupted.add(current.id);
    }
    final pending = await _rows(
      "SELECT o.id FROM operations o JOIN runs r ON r.id=o.run_id WHERE o.dispatch_status IS NOT NULL AND o.receipt_id IS NULL AND (r.owner_epoch < ? OR r.status IN ('succeeded','failed','cancelled','interrupted')) ORDER BY o.id",
      [writer.epoch],
    );
    for (final row in pending) {
      await _unknown(writer, row.read<String>('id'));
    }
    return RecoveryReport(
      interrupted,
      pending.map((r) => r.read<String>('id')).toList(),
    );
  });

  /// Append metadata for an already committed meeting source. A stable event
  /// ID makes identical retries safe; a changed payload conflicts.
  Future<void> recordMeetingActivity(
    WriterToken writer, {
    required String branchId,
    required MeetingActivity activity,
  }) {
    checkedId(branchId);
    final payload = canonicalJson(activity.toJson());
    return _mutate(writer, () async {
      final rows = await _rows(
        "SELECT payload FROM events WHERE branch_id=? AND type='meetingActivity' "
        "AND json_extract(payload,'\$.eventId')=?",
        [branchId, activity.eventId],
      );
      if (rows.isEmpty) {
        await _append(writer, branchId, activity);
      } else if (rows.single.read<String>('payload') != payload) {
        throw const ChatConflict(
          'Meeting activity ID reused with different metadata',
        );
      }
    });
  }

  /// Purge metadata for a deleted meeting while retaining conversation turns.
  Future<void> retireMeetingActivity(WriterToken writer, String meetingId) =>
      _mutate(
        writer,
        () => _write(
          "DELETE FROM events WHERE type='meetingActivity' "
          "AND json_extract(payload,'\$.meetingId')=?",
          [meetingId],
        ),
      );

  /// Global cursor with optional branch filter; bounded pages, ascending order.
  Future<List<ChatEvent>> replay({
    int afterSequence = 0,
    int limit = 100,
    String? branchId,
  }) async {
    if (afterSequence < 0 || limit < 1 || limit > 1000) {
      throw ArgumentError('Invalid replay bounds');
    }
    if (branchId != null) checkedId(branchId);
    final rows = await _rows(
      'SELECT * FROM events WHERE sequence>? ${branchId == null ? '' : 'AND branch_id=?'} ORDER BY sequence LIMIT ?',
      [afterSequence, ?branchId, limit],
    );
    return List.unmodifiable(
      rows.map(
        (row) => ChatEvent(
          sequence: row.read<int>('sequence'),
          conversationId: row.read<String>('conversation_id'),
          branchId: row.read<String>('branch_id'),
          ownerEpoch: row.read<int>('owner_epoch'),
          data: ChatEventData.decode(
            row.read<String>('type'),
            row.read<String>('payload'),
            row.read<int>('payload_version'),
          ),
        ),
      ),
    );
  }

  Future<RunRecord> _running(WriterToken writer, String id) async {
    final current = await run(id);
    if (current.status != RunStatus.running ||
        current.ownerEpoch != writer.epoch) {
      throw const ChatConflict('Run is not running under this writer');
    }
    return current;
  }

  Future<void> _status(
    WriterToken writer,
    RunRecord current,
    RunStatus status,
    String reason,
  ) async {
    await _write('UPDATE runs SET status=? WHERE id=?', [
      status.name,
      current.id,
    ]);
    await _write(
      'UPDATE attempts SET status=? WHERE run_id=? AND number=(SELECT max(number) FROM attempts WHERE run_id=?)',
      [status.name, current.id, current.id],
    );
    await _append(
      writer,
      current.branchId,
      RunChanged(current.id, status, reason),
    );
  }

  Future<void> _append(
    WriterToken writer,
    String branchId,
    ChatEventData data,
  ) async {
    final payload = canonicalJson(data.toJson());
    final branch = await _one(
      'SELECT conversation_id FROM branches WHERE id=?',
      [branchId],
    );
    final conversationId = branch.read<String>('conversation_id');
    await _write(
      'INSERT INTO events(conversation_id,branch_id,owner_epoch,payload_version,type,payload) VALUES (?,?,?,?,?,?)',
      [
        conversationId,
        branchId,
        writer.epoch,
        eventPayloadVersion,
        data.type,
        payload,
      ],
    );
    final seq = (await _one(
      'SELECT last_insert_rowid() AS seq',
    )).read<int>('seq');
    await _write(
      'UPDATE branches SET head_sequence=?,version=version+1 WHERE id=?',
      [seq, branchId],
    );
    await _write(
      'UPDATE conversations SET head_sequence=?,version=version+1 WHERE id=?',
      [seq, conversationId],
    );
  }
}

String _receiptDigest(String encoded) =>
    sha256.convert(utf8.encode(encoded)).toString();

Variable _variable(Object value) => switch (value) {
  int() => Variable<int>(value),
  String() => Variable<String>(value),
  _ => throw ArgumentError('Unsupported SQL argument'),
};

import 'dart:convert';
import 'dart:io';

import 'package:agp_chat/agp_chat.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test(
    'turn deletion survives reopen and preserves receipt reconciliation',
    () async {
      final dir = await Directory.systemTemp.createTemp('chat-delete-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/chat.sqlite');
      var store = ChatStore.open(file);
      const branch = 'branch';
      const runId = 'run';
      final before = ToolReceipted(
        runId,
        'first-op',
        'first-receipt',
        ReceiptOutcome.succeeded,
        {'secret': 'first result to remove'},
      );
      final after = ToolReceipted(
        runId,
        'late-op',
        'late-receipt',
        ReceiptOutcome.succeeded,
        {'secret': 'result that must remain absent'},
      );

      try {
        final writer = await store.acquireWriter('first-host');
        await store.createConversation(
          writer,
          conversationId: 'chat',
          branchId: branch,
          title: 'Demo',
        );
        await store.submit(
          writer,
          branchId: branch,
          expectedVersion: 1,
          submissionId: 'submit',
          runId: runId,
          text: 'question to remove',
        );
        await store.startRun(writer, runId);
        await store.appendText(writer, runId, 'partial answer to remove');
        for (final id in ['first-op', 'late-op']) {
          await store.intendTool(
            writer,
            ToolIntended(runId, id, 'call-$id', 'read', {
              'secret': 'tool input to remove',
            }),
          );
          await store.reserveDispatch(writer, id);
        }
        await store.recordReceipt(writer, before);
        await expectLater(
          store.deleteTurn(writer, branchId: branch, runId: runId),
          throwsA(isA<ChatConflict>()),
        );
        await store.finish(
          writer,
          runId,
          RunStatus.failed,
          reason: 'reason to remove',
        );
        final oldHead = await store.branchHead(branch);
        await store.deleteTurn(writer, branchId: branch, runId: runId);
        await store.deleteTurn(writer, branchId: branch, runId: runId);
        final replay = await store.replay(afterSequence: oldHead.sequence);
        expect(replay.single.data, isA<TurnDeleted>());
        expect((await store.branchHead(branch)).version, oldHead.version + 1);
      } finally {
        await store.close();
      }

      store = ChatStore.open(file);
      try {
        final writer = await store.acquireWriter('second-host');
        final record = await store.run(runId);
        expect(record.isDeleted, isTrue);
        expect(record.status, RunStatus.failed);
        final recovery = await store.recoverInterrupted(writer);
        expect(recovery.reconciliationOperationIds, ['late-op']);
        await expectLater(
          store.reserveDispatch(writer, 'late-op'),
          throwsA(isA<ChatConflict>()),
        );
        await store.recordReceipt(writer, before);
        await store.recordReceipt(writer, after);
        final head = await store.branchHead(branch);
        await store.recordReceipt(writer, after);
        expect((await store.branchHead(branch)).sequence, head.sequence);
        await expectLater(
          store.recordReceipt(
            writer,
            ToolReceipted(
              runId,
              'late-op',
              'late-receipt',
              ReceiptOutcome.succeeded,
              {'secret': 'conflicting result'},
            ),
          ),
          throwsA(isA<ChatConflict>()),
        );
        final events = await store.replay(branchId: branch);
        expect(
          events.where((event) => event.data is TurnDeleted),
          hasLength(1),
        );
        expect(events.last.data, isA<ToolReceiptRedacted>());
        expect(
          jsonEncode(events.map((event) => event.data.toJson()).toList()),
          isNot(contains('secret')),
        );
        expect(
          (await store.toolOperation('late-op')).receiptId,
          'late-receipt',
        );
        await expectLater(
          store.submit(
            writer,
            branchId: branch,
            expectedVersion: head.version,
            submissionId: 'submit',
            runId: runId,
            text: 'question to remove',
          ),
          throwsA(isA<ChatConflict>()),
        );
      } finally {
        await store.close();
      }

      final raw = sqlite3.open(file.path);
      try {
        expect(
          raw.select('SELECT request_text FROM runs').single['request_text'],
          '',
        );
        expect(
          raw.select('SELECT DISTINCT input FROM operations').single['input'],
          '{}',
        );
        final results = raw.select('SELECT result FROM operations');
        expect(
          results.every(
            (row) =>
                RegExp(r'^[a-f0-9]{64}$').hasMatch(row['result'] as String),
          ),
          isTrue,
        );
      } finally {
        raw.close();
      }
    },
  );
}

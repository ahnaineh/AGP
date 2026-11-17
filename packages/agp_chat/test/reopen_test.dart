import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

import 'package:agp_chat/agp_chat.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:test/test.dart';

void main() {
  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });
  tearDown(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = false;
  });

  test('durable opening rejects SQLite volatile paths', () {
    for (final path in ['', ':memory:', 'file::memory:']) {
      expect(() => ChatStore.open(File(path)), throwsArgumentError);
    }
  });
  for (final name in ['foreign_view', 'events']) {
    test('foreign view database is rejected without mutation: $name', () async {
      final dir = await Directory.systemTemp.createTemp('chat-foreign-');
      final file = File('${dir.path}/foreign.sqlite');
      final raw = sqlite3.open(file.path);
      raw.execute('PRAGMA application_id=123456');
      raw.execute('CREATE VIEW $name AS SELECT 1 AS value');
      raw.close();
      final store = ChatStore.open(file);
      try {
        await expectLater(store.replay(), throwsStateError);
      } finally {
        await store.close();
      }
      final check = sqlite3.open(file.path);
      expect(
        check.select('PRAGMA application_id').single['application_id'],
        123456,
      );
      expect(
        check
            .select(
              "SELECT name FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'",
            )
            .map((r) => r['name']),
        [name],
      );
      check.close();
      await dir.delete(recursive: true);
    });
  }
  test(
    'separate connections fence writers; reopen recovers without retry',
    () async {
      final dir = await Directory.systemTemp.createTemp('agp-chat-test-');
      final file = File('${dir.path}/chat.sqlite');
      var first = ChatStore.open(file);
      final second = ChatStore.open(file);
      try {
        final old = await first.acquireWriter('old');
        await first.createConversation(
          old,
          conversationId: 'c',
          branchId: 'b',
          title: 'demo',
        );
        await first.submit(
          old,
          branchId: 'b',
          expectedVersion: 1,
          submissionId: 's',
          runId: 'r',
          text: 'hello',
        );
        await first.startRun(old, 'r');
        await first.intendTool(
          old,
          ToolIntended('r', 'op', 'call', 'fake.write', {'x': 1}),
        );
        await first.reserveDispatch(old, 'op');
        final newWriter = await second.acquireWriter('new');
        await expectLater(
          first.appendText(old, 'r', 'stale'),
          throwsA(isA<ChatConflict>()),
        );
        expect(
          (await second.run('r')).status,
          RunStatus.running,
        ); // no implicit recovery
        await first.close();
        first = ChatStore.open(file);
        expect(
          (await first.toolOperation('op')).dispatchStatus,
          DispatchStatus.reserved,
        );
        final version = (await first.branchHead('b')).version;
        expect(
          await first.submit(
            newWriter,
            branchId: 'b',
            expectedVersion: 1,
            submissionId: 's',
            runId: 'r',
            text: 'hello',
          ),
          'r',
        );
        expect((await first.branchHead('b')).version, version);
        final report = await first.recoverInterrupted(newWriter);
        expect(report.interruptedRunIds, ['r']);
        expect(report.reconciliationOperationIds, ['op']);
        expect((await first.attempts('r')).single.ownerEpoch, old.epoch);
        final events = await first.replay();
        await first.close();
        first = ChatStore.open(file);
        final third = await first.acquireWriter('third');
        expect((await first.run('r')).status, RunStatus.interrupted);
        expect(
          (await first.toolOperation('op')).requiresReconciliation,
          isTrue,
        );
        expect(
          (await first.replay()).map((e) => e.sequence),
          events.map((e) => e.sequence),
        );
        expect(
          (await first.recoverInterrupted(third)).interruptedRunIds,
          isEmpty,
        );
        await first.recordReceipt(
          third,
          ToolReceipted(
            'r',
            'op',
            'external-receipt',
            ReceiptOutcome.succeeded,
            {'verifiedBy': 'fake-host'},
          ),
        );
        expect(
          (await first.recoverInterrupted(third)).reconciliationOperationIds,
          isEmpty,
        );
        expect((await first.run('r')).status, RunStatus.interrupted);
      } finally {
        await first.close();
        await second.close();
        await dir.delete(recursive: true);
      }
    },
  );
  test(
    'writer token is bound to database even with matching owner/epoch',
    () async {
      final first = ChatStore.inMemory();
      final second = ChatStore.inMemory();
      try {
        final a = await first.acquireWriter('host');
        final b = await second.acquireWriter('host');
        expect(a.epoch, b.epoch);
        expect(a.storeId, isNot(b.storeId));
        await expectLater(
          second.createConversation(
            a,
            conversationId: 'c',
            branchId: 'b',
            title: 'test',
          ),
          throwsA(isA<ChatConflict>()),
        );
      } finally {
        await first.close();
        await second.close();
      }
    },
  );
}

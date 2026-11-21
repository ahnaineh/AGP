import 'dart:io';

import 'package:agp_chat/agp_chat.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  for (final version in [0, 1, 2, 3, 4]) {
    test('reject foreign schema v$version without changing its data', () async {
      final dir = await Directory.systemTemp.createTemp('chat-foreign-');
      final file = File('${dir.path}/foreign.sqlite');
      final foreign = sqlite3.open(file.path);
      foreign.execute('CREATE TABLE memory_meta(semantic_sequence INTEGER)');
      foreign.execute('INSERT INTO memory_meta VALUES (42)');
      foreign.execute('PRAGMA user_version=$version');
      foreign.close();
      final chat = ChatStore.open(file);
      try {
        await expectLater(chat.acquireWriter('host'), throwsStateError);
        final verify = sqlite3.open(file.path);
        try {
          expect(
            verify
                .select('SELECT semantic_sequence FROM memory_meta')
                .single['semantic_sequence'],
            42,
          );
          expect(
            verify.select('PRAGMA user_version').single['user_version'],
            version,
          );
          expect(
            verify.select("SELECT name FROM sqlite_master WHERE name='events'"),
            isEmpty,
          );
        } finally {
          verify.close();
        }
      } finally {
        await chat.close();
        await dir.delete(recursive: true);
      }
    });
  }

  test('forward chat schema version fails closed', () async {
    final dir = await Directory.systemTemp.createTemp('chat-future-');
    final file = File('${dir.path}/chat.sqlite');
    final chat = ChatStore.open(file);
    await chat.acquireWriter('host');
    await chat.close();
    final raw = sqlite3.open(file.path);
    raw.execute('PRAGMA user_version=5');
    raw.close();
    final future = ChatStore.open(file);
    try {
      await expectLater(future.acquireWriter('host'), throwsStateError);
    } finally {
      await future.close();
      await dir.delete(recursive: true);
    }
  });

  test('migrates a v1 journal and assembles its existing turns', () async {
    final dir = await Directory.systemTemp.createTemp('chat-v1-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/chat.sqlite');
    var store = ChatStore.open(file);
    var writer = await store.acquireWriter('original');
    await store.createConversation(
      writer,
      conversationId: 'c',
      branchId: 'b',
      title: 'Legacy',
    );
    await store.submit(
      writer,
      branchId: 'b',
      expectedVersion: 1,
      submissionId: 's1',
      runId: 'r1',
      text: 'Old question',
    );
    await store.startRun(writer, 'r1');
    await store.completeText(writer, 'r1', [
      'Old answer',
    ], isCancelled: () => false);
    await store.close();

    // Restore the exact v1 schema while retaining populated v1 payloads.
    final raw = sqlite3.open(file.path);
    raw.execute('DROP TABLE chat_continuations');
    raw.execute('DROP INDEX meeting_event_id');
    raw.execute('DROP INDEX meeting_event_sequence');
    raw.execute('DROP INDEX events_run_type_sequence');
    raw.execute('DROP INDEX events_branch_submissions');
    raw.execute('ALTER TABLE runs DROP COLUMN withhold_context');
    raw.execute('ALTER TABLE runs DROP COLUMN deleted');
    raw.execute('PRAGMA user_version=1');
    raw.close();

    store = ChatStore.open(file);
    try {
      writer = await store.acquireWriter('upgraded');
      await store.submit(
        writer,
        branchId: 'b',
        expectedVersion: (await store.branchHead('b')).version,
        submissionId: 's2',
        runId: 'r2',
        text: 'Follow up',
      );
      await store.startRun(writer, 'r2');
      final context = await ChatContextAssembler(
        store,
        decodeAnswer: HistoricalAnswer.new,
      ).assemble(writer: writer, branchId: 'b', runId: 'r2');
      expect(context.history.single.request.text, 'Old question');
      expect(context.history.single.assistantText, 'Old answer');
      await store.deleteTurn(writer, branchId: 'b', runId: 'r1');
      expect((await store.run('r1')).isDeleted, isTrue);
    } finally {
      await store.close();
    }
  });

  test(
    'journal insertion failure rolls back queued run and both heads',
    () async {
      final dir = await Directory.systemTemp.createTemp('chat-rollback-');
      final file = File('${dir.path}/chat.sqlite');
      final chat = ChatStore.open(file);
      try {
        final writer = await chat.acquireWriter('host');
        await chat.createConversation(
          writer,
          conversationId: 'c',
          branchId: 'b',
          title: 'test',
        );
        final raw = sqlite3.open(file.path);
        raw.execute(
          "CREATE TRIGGER reject_submit BEFORE INSERT ON events WHEN NEW.type='userSubmitted' BEGIN SELECT RAISE(ABORT,'injected journal failure'); END",
        );
        raw.close();
        await expectLater(
          chat.submit(
            writer,
            branchId: 'b',
            expectedVersion: 1,
            submissionId: 's',
            runId: 'r',
            text: 'hello',
          ),
          throwsA(anything),
        );
        expect((await chat.branchHead('b')).version, 1);
        expect((await chat.conversationHead('c')).version, 1);
        expect(await chat.replay(), hasLength(1));
        await expectLater(chat.run('r'), throwsA(isA<ChatConflict>()));
        final repair = sqlite3.open(file.path);
        repair.execute('DROP TRIGGER reject_submit');
        repair.close();
        await chat.submit(
          writer,
          branchId: 'b',
          expectedVersion: 1,
          submissionId: 's',
          runId: 'r',
          text: 'hello',
        );
        expect((await chat.run('r')).status, RunStatus.queued);
      } finally {
        await chat.close();
        await dir.delete(recursive: true);
      }
    },
  );
}

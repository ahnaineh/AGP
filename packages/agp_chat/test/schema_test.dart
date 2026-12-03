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
    raw.execute('PRAGMA user_version=6');
    raw.close();
    final future = ChatStore.open(file);
    try {
      await expectLater(future.acquireWriter('host'), throwsStateError);
    } finally {
      await future.close();
      await dir.delete(recursive: true);
    }
  });

  test('v4 chat database gains report storage on open', () async {
    final dir = await Directory.systemTemp.createTemp(
      'chat-reports-migration-',
    );
    final file = File('${dir.path}/chat.sqlite');
    addTearDown(() => dir.delete(recursive: true));
    final initial = ChatStore.open(file);
    await initial.acquireWriter('host');
    await initial.close();
    final raw = sqlite3.open(file.path);
    raw.execute('DROP TABLE chat_reports');
    raw.execute('PRAGMA user_version=4');
    raw.close();
    final upgraded = ChatStore.open(file);
    addTearDown(upgraded.close);
    expect(await upgraded.readReports('branch'), isEmpty);
  });

  test('older chat schema version fails closed', () async {
    final dir = await Directory.systemTemp.createTemp('chat-older-');
    final file = File('${dir.path}/chat.sqlite');
    final chat = ChatStore.open(file);
    await chat.acquireWriter('host');
    await chat.close();
    final raw = sqlite3.open(file.path);
    raw.execute('PRAGMA user_version=3');
    raw.close();
    final older = ChatStore.open(file);
    try {
      await expectLater(older.acquireWriter('host'), throwsStateError);
    } finally {
      await older.close();
      await dir.delete(recursive: true);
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

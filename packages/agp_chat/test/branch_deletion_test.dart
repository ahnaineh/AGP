import 'dart:io';

import 'package:agp_chat/agp_chat.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late File file;
  late ChatStore store;
  late WriterToken writer;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chat-branch-delete-');
    file = File('${dir.path}/chat.sqlite');
    store = ChatStore.open(file);
    writer = await store.acquireWriter('host');
  });
  tearDown(() async {
    await store.close();
    await dir.delete(recursive: true);
  });

  Future<void> branch(String id) => store.createConversation(
    writer,
    conversationId: id,
    branchId: id,
    title: 'Conversation $id',
  );

  /// One finished turn with an answer, a report and a tool operation.
  Future<void> answeredTurn(String branchId, String runId) async {
    await store.submit(
      writer,
      branchId: branchId,
      expectedVersion: (await store.branchHead(branchId)).version,
      submissionId: 'submit-$runId',
      runId: runId,
      text: 'question $runId',
    );
    await store.startRun(writer, runId);
    await store.intendTool(
      writer,
      ToolIntended(runId, 'op-$runId', 'call-$runId', 'read', {'q': runId}),
    );
    await store.reserveDispatch(writer, 'op-$runId');
    await store.recordReceipt(
      writer,
      ToolReceipted(
        runId,
        'op-$runId',
        'receipt-$runId',
        ReceiptOutcome.succeeded,
        {'r': runId},
      ),
    );
    await store.completeText(
      writer,
      runId,
      ['{"text":"answer $runId"}'],
      isCancelled: () => false,
      reportPayload: '[]',
    );
  }

  test('branchIds lists branches by prefix, in id order', () async {
    await branch('desktop-main');
    await branch('mcp-ask-b');
    await branch('mcp-ask-a');
    await branch('mcp-asker');
    expect(await store.branchIds(prefix: 'mcp-ask-'), [
      'mcp-ask-a',
      'mcp-ask-b',
    ]);
    expect(await store.branchIds(), [
      'desktop-main',
      'mcp-ask-a',
      'mcp-ask-b',
      'mcp-asker',
    ]);
    // A prefix is matched literally, not as a LIKE pattern.
    expect(await store.branchIds(prefix: 'mcp_ask'), isEmpty);
    expect(await store.branchIds(prefix: 'nothing-'), isEmpty);
  });

  test('deleteBranch removes every row of the branch and its conversation, '
      'and leaves other branches alone', () async {
    await branch('desktop-main');
    await answeredTurn('desktop-main', 'kept-run');
    await branch('mcp-ask-1');
    await answeredTurn('mcp-ask-1', 'gone-run');
    final keptBefore = await store.replay(branchId: 'desktop-main');

    // An unfinished turn keeps the branch.
    await store.submit(
      writer,
      branchId: 'mcp-ask-1',
      expectedVersion: (await store.branchHead('mcp-ask-1')).version,
      submissionId: 'submit-open',
      runId: 'open-run',
      text: 'still running',
    );
    await expectLater(
      store.deleteBranch(writer, 'mcp-ask-1'),
      throwsA(isA<ChatConflict>()),
    );
    expect(await store.branchIds(prefix: 'mcp-ask-'), ['mcp-ask-1']);
    await store.cancel(writer, 'open-run');

    await store.deleteBranch(writer, 'mcp-ask-1');
    expect(await store.branchIds(prefix: 'mcp-ask-'), isEmpty);
    // Repeating it, or deleting a branch that never existed, does nothing.
    await store.deleteBranch(writer, 'mcp-ask-1');
    await store.deleteBranch(writer, 'never-made');

    // The other branch is untouched.
    expect(await store.branchIds(), ['desktop-main']);
    expect(
      (await store.replay(
        branchId: 'desktop-main',
      )).map((e) => e.sequence).toList(),
      keptBefore.map((e) => e.sequence).toList(),
    );
    expect((await store.readReports('desktop-main')).keys, ['kept-run']);
    expect((await store.run('kept-run')).status, RunStatus.succeeded);
    await expectLater(store.run('gone-run'), throwsA(isA<ChatConflict>()));

    await store.close();
    final raw = sqlite3.open(file.path);
    try {
      int count(String sql) => raw.select(sql).single.values.single as int;
      expect(count("SELECT count(*) FROM branches WHERE id='mcp-ask-1'"), 0);
      expect(
        count("SELECT count(*) FROM conversations WHERE id='mcp-ask-1'"),
        0,
      );
      expect(
        count(
          "SELECT count(*) FROM events WHERE branch_id='mcp-ask-1' "
          "OR conversation_id='mcp-ask-1'",
        ),
        0,
      );
      expect(
        count(
          "SELECT count(*) FROM runs WHERE id IN ('gone-run','open-run') "
          "OR branch_id='mcp-ask-1'",
        ),
        0,
      );
      expect(
        count(
          "SELECT count(*) FROM attempts WHERE run_id IN "
          "('gone-run','open-run')",
        ),
        0,
      );
      expect(
        count("SELECT count(*) FROM operations WHERE run_id='gone-run'"),
        0,
      );
      expect(
        count("SELECT count(*) FROM chat_reports WHERE run_id='gone-run'"),
        0,
      );
      // No text of the deleted branch is left anywhere in the file's tables.
      for (final table in [
        'events',
        'runs',
        'operations',
        'chat_reports',
        'chat_continuations',
      ]) {
        final rows = raw.select('SELECT * FROM $table');
        expect(
          rows.map((r) => r.values.join(' ')).join('\n'),
          allOf(isNot(contains('gone-run')), isNot(contains('still running'))),
          reason: table,
        );
      }
      expect(count('SELECT count(*) FROM operations'), 1);
    } finally {
      raw.close();
    }
    store = ChatStore.open(file);
  });
}

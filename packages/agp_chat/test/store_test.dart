import 'package:agp_chat/agp_chat.dart';
import 'package:test/test.dart';

void main() {
  late ChatStore store;
  late WriterToken writer;

  Future<String> submit({
    String id = 'r1',
    String submission = 's1',
    String branch = 'b1',
    String text = 'hello',
  }) async => store.submit(
    writer,
    branchId: branch,
    expectedVersion: (await store.branchHead(branch)).version,
    submissionId: submission,
    runId: id,
    text: text,
  );
  Future<void> running() async {
    await submit();
    await store.startRun(writer, 'r1');
  }

  Future<void> intent({String id = 'op1', String call = 'call1'}) =>
      store.intendTool(
        writer,
        ToolIntended('r1', id, call, 'memory.commit', {'text': 'synthetic'}),
      );
  Future<void> reserved() async {
    await running();
    await intent();
    await store.reserveDispatch(writer, 'op1');
  }

  ToolReceipted receipt({
    String run = 'r1',
    String id = 'receipt1',
    Map<String, Object?> result = const {'revision': 7},
  }) => ToolReceipted(run, 'op1', id, ReceiptOutcome.succeeded, result);

  setUp(() async {
    store = ChatStore.inMemory();
    writer = await store.acquireWriter('host1');
    await store.createConversation(
      writer,
      conversationId: 'c1',
      branchId: 'b1',
      title: 'test',
    );
  });
  tearDown(() => store.close());

  test(
    'duplicate submit is atomic, survives stale version, rejects changed content',
    () async {
      final version = (await store.branchHead('b1')).version;
      final results = await Future.wait(
        List.generate(
          8,
          (_) => store.submit(
            writer,
            branchId: 'b1',
            expectedVersion: version,
            submissionId: 's1',
            runId: 'r1',
            text: 'hello',
          ),
        ),
      );
      expect(results, everyElement('r1'));
      expect(
        (await store.replay()).where((e) => e.data is UserSubmitted),
        hasLength(1),
      );
      expect((await store.run('r1')).status, RunStatus.queued);
      expect(await store.attempts('r1'), isEmpty);
      expect((await store.branchHead('b1')).version, version + 1);
      await expectLater(
        submit(text: 'different'),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(
        store.submit(
          writer,
          branchId: 'b1',
          expectedVersion: version,
          submissionId: 's1',
          runId: 'different',
          text: 'hello',
        ),
        throwsA(isA<ChatConflict>()),
      );
    },
  );

  test('a cancelled submission admits exactly one first attempt', () async {
    await submit();
    await store.cancel(writer, 'r1');
    final resumed = await Future.wait([
      for (var i = 0; i < 3; i++)
        store.resumeReadOnlyRun(writer, 'r1', expectedAttempt: 0),
    ]);
    expect(resumed.where((admitted) => admitted), hasLength(1));
    expect((await store.attempts('r1')).single.number, 1);
    expect((await store.run('r1')).cancelRequested, isFalse);
  });

  test(
    'resuming uses one new attempt and leaves the submission intact',
    () async {
      await submit();
      await store.startRun(writer, 'r1');
      await store.cancel(writer, 'r1');
      await store.finish(writer, 'r1', RunStatus.cancelled);
      final retries = await Future.wait([
        for (var i = 0; i < 3; i++)
          store.resumeReadOnlyRun(writer, 'r1', expectedAttempt: 1),
      ]);
      expect(retries.where((admitted) => admitted), hasLength(1));
      expect((await store.run('r1')).cancelRequested, isFalse);
      await store.finish(writer, 'r1', RunStatus.failed);
      expect(
        await store.resumeReadOnlyRun(writer, 'r1', expectedAttempt: 1),
        isFalse,
      );
      expect((await store.attempts('r1')).map((attempt) => attempt.status), [
        RunStatus.cancelled,
        RunStatus.failed,
      ]);
      expect(
        (await store.replay()).where((event) => event.data is UserSubmitted),
        hasLength(1),
      );
    },
  );

  test(
    'optimistic conflict and duplicate run ID leave no partial turn or head',
    () async {
      final before = await store.branchHead('b1');
      await expectLater(
        store.submit(
          writer,
          branchId: 'b1',
          expectedVersion: 0,
          submissionId: 's1',
          runId: 'r1',
          text: 'hello',
        ),
        throwsA(isA<ChatConflict>()),
      );
      expect((await store.branchHead('b1')).version, before.version);
      await submit();
      await store.cancel(writer, 'r1');
      final head = await store.branchHead('b1');
      await expectLater(submit(submission: 's2'), throwsA(anything));
      expect((await store.branchHead('b1')).version, head.version);
      expect(
        (await store.replay()).where((e) => e.data is UserSubmitted),
        hasLength(1),
      );
    },
  );

  test('one active run per branch, terminal permits next submission', () async {
    await submit();
    await expectLater(
      submit(id: 'r2', submission: 's2'),
      throwsA(isA<ChatConflict>()),
    );
    await store.cancel(writer, 'r1');
    await submit(id: 'r2', submission: 's2');
    expect((await store.run('r2')).status, RunStatus.queued);
  });

  test(
    'takeover fences old tokens including dedupe and cancellation',
    () async {
      await running();
      final old = writer;
      writer = await store.acquireWriter('host2');
      await expectLater(
        store.appendText(old, 'r1', 'late'),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(store.cancel(old, 'r1'), throwsA(isA<ChatConflict>()));
      await expectLater(
        store.submit(
          old,
          branchId: 'b1',
          expectedVersion: 1,
          submissionId: 's1',
          runId: 'r1',
          text: 'hello',
        ),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(
        store.appendText(writer, 'r1', 'stolen'),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(
        store.cancel(writer, 'r1'),
        throwsA(isA<ChatConflict>()),
      );
      expect((await store.run('r1')).status, RunStatus.running);
      expect((await store.recoverInterrupted(writer)).interruptedRunIds, [
        'r1',
      ]);
      expect((await store.run('r1')).status, RunStatus.interrupted);
      expect((await store.attempts('r1')).single.status, RunStatus.interrupted);
      await expectLater(
        store.startRun(writer, 'r1'),
        throwsA(isA<ChatConflict>()),
      );
    },
  );

  test(
    'queued cancellation is terminal and idempotent without attempt',
    () async {
      await submit();
      await store.cancel(writer, 'r1');
      final version = (await store.branchHead('b1')).version;
      await store.cancel(writer, 'r1');
      expect((await store.branchHead('b1')).version, version);
      expect((await store.run('r1')).status, RunStatus.cancelled);
      expect((await store.run('r1')).cancelRequested, isTrue);
      expect(await store.attempts('r1'), isEmpty);
      await expectLater(
        store.startRun(writer, 'r1'),
        throwsA(isA<ChatConflict>()),
      );
    },
  );

  test(
    'running cancellation blocks subsequent work but preserves receipt',
    () async {
      await reserved();
      await store.cancel(writer, 'r1');
      expect((await store.run('r1')).status, RunStatus.cancelRequested);
      await expectLater(
        store.appendText(writer, 'r1', 'late'),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(
        intent(id: 'op2', call: 'call2'),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(
        store.finish(writer, 'r1', RunStatus.succeeded),
        throwsA(isA<ChatConflict>()),
      );
      await store.finish(writer, 'r1', RunStatus.cancelled);
      await store.recordReceipt(writer, receipt());
      expect((await store.toolOperation('op1')).receiptId, 'receipt1');
      expect((await store.run('r1')).status, RunStatus.cancelled);
    },
  );

  test(
    'terminal states cannot restart, append, dispatch, or change outcome',
    () async {
      await running();
      await store.appendText(writer, 'r1', 'partial');
      await store.finish(
        writer,
        'r1',
        RunStatus.failed,
        reason: 'synthetic failure',
      );
      await expectLater(
        store.finish(writer, 'r1', RunStatus.succeeded),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(
        store.startRun(writer, 'r1'),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(
        store.appendText(writer, 'r1', 'late'),
        throwsA(isA<ChatConflict>()),
      );
      await store.cancel(writer, 'r1');
      expect((await store.run('r1')).status, RunStatus.failed);
      expect((await store.attempts('r1')).single.number, 1);
    },
  );

  test('success requires all intended tools receipted', () async {
    await running();
    await intent();
    await expectLater(
      store.finish(writer, 'r1', RunStatus.succeeded),
      throwsA(isA<ChatConflict>()),
    );
    await store.reserveDispatch(writer, 'op1');
    await expectLater(
      store.finish(writer, 'r1', RunStatus.succeeded),
      throwsA(isA<ChatConflict>()),
    );
    await store.recordReceipt(writer, receipt());
    await store.finish(writer, 'r1', RunStatus.succeeded);
    expect((await store.attempts('r1')).single.status, RunStatus.succeeded);
  });

  test(
    'intents dedupe exact content and reject call/operation collisions',
    () async {
      await running();
      await intent();
      final head = await store.branchHead('b1');
      await intent();
      expect((await store.branchHead('b1')).version, head.version);
      await expectLater(
        store.intendTool(
          writer,
          ToolIntended('r1', 'op1', 'call1', 'memory.commit', {
            'text': 'changed',
          }),
        ),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(intent(id: 'op2'), throwsA(anything));
      expect((await store.branchHead('b1')).version, head.version);
    },
  );

  test(
    'dispatch reservation authorizes once, retains unknown across cancellation',
    () async {
      await reserved();
      await expectLater(
        store.reserveDispatch(writer, 'op1'),
        throwsA(isA<ChatConflict>()),
      );
      await store.markDispatchUnknown(writer, 'op1');
      final head = await store.branchHead('b1');
      await store.markDispatchUnknown(writer, 'op1');
      expect((await store.branchHead('b1')).version, head.version);
      await store.cancel(writer, 'r1');
      await store.finish(writer, 'r1', RunStatus.cancelled);
      writer = await store.acquireWriter('host2');
      final report = await store.recoverInterrupted(writer);
      expect(report.interruptedRunIds, isEmpty);
      expect(report.reconciliationOperationIds, ['op1']);
      expect(
        (await store.toolOperation('op1')).dispatchStatus,
        DispatchStatus.unknown,
      );
      expect((await store.toolOperation('op1')).requiresReconciliation, isTrue);
      await expectLater(
        store.reserveDispatch(writer, 'op1'),
        throwsA(isA<ChatConflict>()),
      );
    },
  );

  test(
    'receipts require correlation and are immutable, exact duplicates dedupe',
    () async {
      await running();
      await intent();
      await expectLater(
        store.recordReceipt(writer, receipt()),
        throwsA(isA<ChatConflict>()),
      );
      await store.reserveDispatch(writer, 'op1');
      await expectLater(
        store.recordReceipt(writer, receipt(run: 'wrong')),
        throwsA(isA<ChatConflict>()),
      );
      await store.recordReceipt(writer, receipt());
      final head = await store.branchHead('b1');
      await store.recordReceipt(writer, receipt());
      expect((await store.branchHead('b1')).version, head.version);
      await expectLater(
        store.recordReceipt(writer, receipt(id: 'changed')),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(
        store.recordReceipt(writer, receipt(result: {'revision': 8})),
        throwsA(isA<ChatConflict>()),
      );
      await expectLater(
        store.markDispatchUnknown(writer, 'op1'),
        throwsA(isA<ChatConflict>()),
      );
    },
  );

  test(
    'recovery leaves queued/current owner runs alone and is idempotent',
    () async {
      await submit();
      writer = await store.acquireWriter('host2');
      expect(
        (await store.recoverInterrupted(writer)).interruptedRunIds,
        isEmpty,
      );
      expect((await store.run('r1')).status, RunStatus.queued);
      await store.startRun(writer, 'r1');
      await intent();
      await store.reserveDispatch(writer, 'op1');
      expect(
        (await store.recoverInterrupted(writer)).reconciliationOperationIds,
        isEmpty,
      );
      expect((await store.run('r1')).status, RunStatus.running);
      writer = await store.acquireWriter('host3');
      final report = await store.recoverInterrupted(writer);
      expect(report.interruptedRunIds, ['r1']);
      expect(report.reconciliationOperationIds, ['op1']);
      final head = await store.branchHead('b1');
      expect(
        (await store.recoverInterrupted(writer)).interruptedRunIds,
        isEmpty,
      );
      expect((await store.branchHead('b1')).version, head.version);
      await store.recordReceipt(writer, receipt());
      expect(
        (await store.recoverInterrupted(writer)).reconciliationOperationIds,
        isEmpty,
      );
    },
  );

  test('recovery preserves a pending cancellation', () async {
    await reserved();
    await store.cancel(writer, 'r1');
    writer = await store.acquireWriter('host2');
    await store.recoverInterrupted(writer);
    expect((await store.run('r1')).status, RunStatus.interrupted);
    expect((await store.run('r1')).cancelRequested, isTrue);
  });

  test('stream chunks preserve whitespace through persisted replay', () async {
    await running();
    for (final chunk in ['hello', ' ', '\n', '\t', 'world']) {
      await store.appendText(writer, 'r1', chunk);
    }
    final chunks = (await store.replay())
        .map((e) => e.data)
        .whereType<TextAppended>();
    expect(chunks.map((e) => e.text).join(), 'hello \n\tworld');
    expect(() => store.appendText(writer, 'r1', ''), throwsArgumentError);
  });

  test(
    'replay pagination and heads follow global sequence across conversations',
    () async {
      await running();
      await store.createConversation(
        writer,
        conversationId: 'c2',
        branchId: 'b2',
        title: 'second',
      );
      await store.appendText(writer, 'r1', 'a');
      await store.appendText(writer, 'r1', 'b');
      final all = await store.replay();
      expect(all.map((e) => e.sequence), orderedEquals([1, 2, 3, 4, 5, 6]));
      final page = await store.replay(afterSequence: 2, limit: 2);
      expect(page.map((e) => e.sequence), [3, 4]);
      expect(
        (await store.replay(
          afterSequence: 3,
          branchId: 'b1',
        )).map((e) => e.sequence),
        [5, 6],
      );
      expect((await store.branchHead('b1')).sequence, 6);
      expect((await store.conversationHead('c1')).sequence, 6);
      expect((await store.conversationHead('c1')).version, 5);
      expect((await store.conversationHead('c2')).sequence, 4);
      expect(all[1].data, isA<UserSubmitted>());
    },
  );

  test('invalid payloads are rejected before any append', () async {
    await running();
    final head = await store.branchHead('b1');
    expect(
      () => store.appendText(writer, 'r1', 'x' * 32769),
      throwsArgumentError,
    );
    expect(
      () => ToolIntended('r1', 'op', 'call', 'tool', {'bad': double.nan}),
      throwsArgumentError,
    );
    final cycle = <String, Object?>{};
    cycle['self'] = cycle;
    expect(
      () => ToolIntended('r1', 'op', 'call', 'tool', cycle),
      throwsArgumentError,
    );
    expect(
      () =>
          ToolIntended('r1', 'op', 'call', 'tool', {'x': List.filled(1025, 1)}),
      throwsArgumentError,
    );
    expect(
      () => store.intendTool(
        writer,
        ToolIntended('r1', 'op', 'call', 'tool', {
          'a': 'é' * 20000,
          'b': 'é' * 20000,
        }),
      ),
      throwsArgumentError,
    );
    expect(() => store.appendText(writer, 'r1', '\u0000'), throwsArgumentError);
    expect((await store.branchHead('b1')).version, head.version);
    await expectLater(store.replay(limit: 1001), throwsArgumentError);
    await expectLater(store.replay(limit: 0), throwsArgumentError);
  });

  test(
    'payload snapshots are deeply immutable and strict decoding is versioned',
    () {
      final nested = <Object?>[1];
      final event = ToolIntended('r1', 'op', 'call', 'tool', {'list': nested});
      nested.add(2);
      expect(event.input['list'], [1]);
      expect(
        () => (event.input['list'] as List<Object?>).add(3),
        throwsUnsupportedError,
      );
      expect(
        () => ChatEventData.decode('userSubmitted', '{}', 2),
        throwsFormatException,
      );
      expect(
        () => ChatEventData.decode('unknown', '{}', 1),
        throwsFormatException,
      );
      expect(
        () => ChatEventData.decode(
          'textAppended',
          '{"runId":"r1","text":"a","extra":1}',
          1,
        ),
        throwsFormatException,
      );
      expect(
        () => ChatEventData.decode('textAppended', '{"runId":3,"text":"a"}', 1),
        throwsFormatException,
      );
    },
  );
  test(
    'recovery retains reserved dispatch even on an already failed run',
    () async {
      await reserved();
      await store.finish(writer, 'r1', RunStatus.failed);
      writer = await store.acquireWriter('host2');
      final report = await store.recoverInterrupted(writer);
      expect(report.interruptedRunIds, isEmpty);
      expect(report.reconciliationOperationIds, ['op1']);
      expect(
        (await store.toolOperation('op1')).dispatchStatus,
        DispatchStatus.unknown,
      );
    },
  );
  test(
    'cancellation blocks dispatch of an intent that was never reserved',
    () async {
      await running();
      await intent();
      await store.cancel(writer, 'r1');
      await expectLater(
        store.reserveDispatch(writer, 'op1'),
        throwsA(isA<ChatConflict>()),
      );
      expect((await store.toolOperation('op1')).dispatchStatus, isNull);
      await store.finish(writer, 'r1', RunStatus.cancelled);
      writer = await store.acquireWriter('host2');
      expect(
        (await store.recoverInterrupted(writer)).reconciliationOperationIds,
        isEmpty,
      );
    },
  );

  test('receipt ID cannot be attached to two operations', () async {
    await reserved();
    await store.recordReceipt(writer, receipt());
    await intent(id: 'op2', call: 'call2');
    await store.reserveDispatch(writer, 'op2');
    final version = (await store.branchHead('b1')).version;
    await expectLater(
      store.recordReceipt(
        writer,
        ToolReceipted('r1', 'op2', 'receipt1', ReceiptOutcome.succeeded, {}),
      ),
      throwsA(anything),
    );
    expect((await store.toolOperation('op2')).receiptId, isNull);
    expect((await store.branchHead('b1')).version, version);
  });
}

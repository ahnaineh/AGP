import 'dart:convert';
import 'dart:io';

import 'package:agp_chat/agp_chat.dart';

/// Offline, synthetic external receipt. No agent, memory DB, or network calls.
Future<void> main() async {
  final directory = await Directory.systemTemp.createTemp('agp-chat-demo-');
  final file = File('${directory.path}/chat.sqlite');
  var store = ChatStore.open(file);
  try {
    final writer = await store.acquireWriter('demo-before-restart');
    await store.createConversation(
      writer,
      conversationId: 'demo',
      branchId: 'main',
      title: 'Durable chat demo',
    );
    final version = (await store.branchHead('main')).version;
    Future<String> submit() => store.submit(
      writer,
      branchId: 'main',
      expectedVersion: version,
      submissionId: 'user-turn-1',
      runId: 'run-1',
      text: 'Remember the synthetic decision.',
    );
    await submit();
    await submit(); // same submission, old head: exactly one queued run/user event
    await store.startRun(writer, 'run-1');
    await store.appendText(writer, 'run-1', 'Checking the synthetic decision…');
    await store.intendTool(
      writer,
      ToolIntended('run-1', 'operation-1', 'tool-call-1', 'fake.commit', {
        'decision': 'demo only',
      }),
    );
    await store.reserveDispatch(writer, 'operation-1');
    // Imagine external dispatch occurred here and its receipt was lost. The
    // script actually performs no external effect. Close before run completion.
    final before = (await store.replay()).length;
    await store.close();
    store = ChatStore.open(file);
    final reserved = await store.toolOperation('operation-1');
    check(
      reserved.dispatchStatus == DispatchStatus.reserved,
      'reservation persisted',
    );
    check(
      (await store.run('run-1')).status == RunStatus.running,
      'no implicit recovery',
    );
    final restarted = await store.acquireWriter('demo-after-restart');
    final recovery = await store.recoverInterrupted(restarted);
    check(recovery.interruptedRunIds.single == 'run-1', 'interrupted run');
    check(
      recovery.reconciliationOperationIds.single == 'operation-1',
      'operation retained',
    );
    check(
      (await store.attempts('run-1')).single.status == RunStatus.interrupted,
      'attempt persisted',
    );
    var redispatchBlocked = false;
    try {
      await store.reserveDispatch(restarted, 'operation-1');
    } on ChatConflict {
      redispatchBlocked = true;
    }
    check(redispatchBlocked, 'redispatch blocked');
    await store.recordReceipt(
      restarted,
      ToolReceipted(
        'run-1',
        'operation-1',
        'synthetic-receipt-1',
        ReceiptOutcome.succeeded,
        {'syntheticRevision': 1},
      ),
    );
    check(
      (await store.recoverInterrupted(
        restarted,
      )).reconciliationOperationIds.isEmpty,
      'receipt reconciled operation',
    );
    await store.close();
    store = ChatStore.open(file);
    final events = await store.replay();
    check(
      events.where((e) => e.data is UserSubmitted).length == 1,
      'submission deduped',
    );
    check(
      events.last.sequence == (await store.branchHead('main')).sequence,
      'head matches journal',
    );
    check(
      (await store.toolOperation('operation-1')).receiptId ==
          'synthetic-receipt-1',
      'receipt persisted',
    );
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert({
        'scenario': 'offline close/reopen; synthetic receipt only',
        'eventsBeforeClose': before,
        'eventsAfterReconciliation': events.length,
        'userTurns': events.where((e) => e.data is UserSubmitted).length,
        'recoveredRunIds': recovery.interruptedRunIds,
        'reconciliationRequiredAtRecovery': recovery.reconciliationOperationIds,
        'redispatchBlocked': redispatchBlocked,
        'finalRunStatus': (await store.run('run-1')).status.name,
        'durableReceiptId': (await store.toolOperation(
          'operation-1',
        )).receiptId,
        'sequences': events.map((e) => e.sequence).toList(),
        'checks': 'passed',
      }),
    );
  } finally {
    await store.close();
    await directory.delete(recursive: true);
  }
}

void check(bool condition, String label) {
  if (!condition) throw StateError('Demo check failed: $label');
}

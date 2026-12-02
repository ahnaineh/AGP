import 'dart:convert';
import 'dart:io';

import 'package:agp_chat/agp_chat.dart';
import 'package:test/test.dart';

final class _Archive implements ContextEvidenceReader {
  int revision = 1;
  @override
  Future<bool> isEligible(ContextSourceRef ref) async =>
      ref.sourceId == 'archive-source' && ref.revision == revision;

  @override
  Future<String?> readExcerpt(ContextSourceRef ref) async => null;

  @override
  Future<int> version() async => revision;
}

void main() {
  late ChatStore chat;
  late WriterToken writer;
  late File path;
  late _Archive archive;
  late ChatContextAssembler assembler;
  final limits = ContextLimits(maxHistoryTurns: 2);

  Future<void> start(
    int i, {
    String? text,
    bool withholdFromContext = false,
  }) async {
    await chat.submit(
      writer,
      branchId: 'branch',
      expectedVersion: (await chat.branchHead('branch')).version,
      submissionId: 's$i',
      runId: 'r$i',
      text:
          text ??
          (i == 1
              ? 'Keep the name Quartz for the unresolved launch.'
              : 'Turn $i'),
      withholdFromContext: withholdFromContext,
    );
    await chat.startRun(writer, 'r$i');
  }

  Future<void> answer(int i) =>
      chat.completeText(writer, 'r$i', ['Answer $i'], isCancelled: () => false);

  Future<ChatContext> assemble(
    int i,
    Future<String?> Function(ContinuationInput input) summarize,
  ) => assembler.assemble(
    writer: writer,
    branchId: 'branch',
    runId: 'r$i',
    limits: limits,
    compaction: ChatCompaction(
      maxInputBytes: 10000,
      maxSummaryBytes: 1800,
      summarize: (input, ensureCurrent) async {
        await ensureCurrent();
        return summarize(input);
      },
    ),
  );

  Future<void> reopen() async {
    chat = ChatStore.open(path);
    writer = await chat.acquireWriter('writer');
    await chat.recoverInterrupted(writer);
    assembler = ChatContextAssembler(
      chat,
      evidenceReader: archive,
      decodeAnswer: (text) => HistoricalAnswer(
        text,
        references: [
          (sourceId: 'archive-source', revision: 1, historical: false),
        ],
      ),
    );
  }

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('agp-compaction-test');
    path = File('${dir.path}/chat.db');
    archive = _Archive();
    await reopen();
    await chat.createConversation(
      writer,
      conversationId: 'conversation',
      branchId: 'branch',
      title: 'Compaction target',
    );
    addTearDown(() async {
      await chat.close();
      await dir.delete(recursive: true);
    });
  });

  test(
    'withholding a blocked submission drops history and covered summaries',
    () async {
      const marker = 'legacy-credential-canary';
      const reason = 'provider_credential_in_content';
      await start(1, text: 'Blocked submission $marker');
      await chat.finish(writer, 'r1', RunStatus.failed, reason: reason);
      await start(2, text: 'Keep this safe failed submission');
      await chat.finish(
        writer,
        'r2',
        RunStatus.failed,
        reason: 'provider_http',
      );
      await start(3);
      await answer(3);
      await start(4);
      final contaminated = await assemble(4, (input) async {
        expect(jsonEncode(input.toJson()), contains(marker));
        return 'Contaminated summary $marker';
      });
      expect(contaminated.continuation!.text, contains(marker));
      await answer(4);
      expect(
        await chat.withholdFailedSubmissions(
          writer,
          branchId: 'branch',
          reason: reason,
        ),
        {'r1'},
      );

      await start(5);
      final history = await assembler.assemble(
        writer: writer,
        branchId: 'branch',
        runId: 'r5',
        limits: ContextLimits(maxHistoryTurns: 8),
        loadContinuation: true,
      );
      expect(history.continuation, isNull);
      expect(history.history.map((t) => t.request.runId), ['r2', 'r3', 'r4']);
      expect(jsonEncode(history.toJson()), isNot(contains(marker)));

      var compacted = false;
      final next = await assemble(5, (input) async {
        compacted = true;
        final payload = jsonEncode(input.toJson());
        expect(payload, contains('Keep this safe failed submission'));
        expect(payload, isNot(contains(marker)));
        return 'Clean summary';
      });
      expect(compacted, isTrue);
      expect(next.continuation!.text, 'Clean summary');
      await answer(5);
      // Startup recovery can repeat without discarding the clean replacement.
      expect(
        await chat.withholdFailedSubmissions(
          writer,
          branchId: 'branch',
          reason: reason,
        ),
        {'r1'},
      );
      await start(6);
      final reopened = await assembler.assemble(
        writer: writer,
        branchId: 'branch',
        runId: 'r6',
        loadContinuation: true,
      );
      expect(reopened.continuation!.text, 'Clean summary');
    },
  );

  test('retry loads an eligible prefix without calling a summarizer', () async {
    for (var i = 1; i <= 3; i++) {
      await start(i);
      await answer(i);
    }
    await start(4);
    final saved = await assemble(
      4,
      (_) async => 'Quartz identifies the launch.',
    );
    expect(saved.continuation, isNotNull);
    final loaded = await assembler.assemble(
      writer: writer,
      branchId: 'branch',
      runId: 'r4',
      limits: limits,
      loadContinuation: true,
    );
    expect(loaded.continuation!.text, saved.continuation!.text);
    expect(
      loaded.continuation!.throughSequence,
      saved.continuation!.throughSequence,
    );
    await loaded.ensureCurrent();
  });

  test('resuming a covered failed turn retires the stale summary', () async {
    await start(1);
    await chat.finish(
      writer,
      'r1',
      RunStatus.failed,
      reason: 'cancelled search',
    );
    for (var i = 2; i <= 3; i++) {
      await start(i);
      await answer(i);
    }
    await start(4);
    final stale = await assemble(4, (_) async => 'The first search failed.');
    expect(stale.continuation, isNotNull);
    await answer(4);
    expect(
      await chat.resumeReadOnlyRun(writer, 'r1', expectedAttempt: 1),
      isTrue,
    );
    await chat.completeText(writer, 'r1', [
      'Now answered.',
    ], isCancelled: () => false);
    await start(5);
    final loaded = await assembler.assemble(
      writer: writer,
      branchId: 'branch',
      runId: 'r5',
      loadContinuation: true,
    );
    expect(loaded.continuation, isNull);
    expect(loaded.history.first.assistantText, 'Now answered.');
  });

  test(
    'preserves a completed prefix across reopen and invalidates it on deletion',
    () async {
      await start(1);
      await answer(1);
      await start(2);
      await answer(2);
      await start(3);
      await answer(3);
      await start(4);
      final before = await chat.branchHead('branch');
      final first = await assemble(4, (input) async {
        final payload = jsonEncode(input.toJson());
        expect(payload, contains('name Quartz'));
        expect(payload, contains('Answer 1'));
        expect(payload, isNot(contains('Turn 2')));
        return 'Quartz is the user\'s label for the unresolved launch.';
      });
      expect(first.historyTruncated, isFalse);
      expect(first.history.map((turn) => turn.request.runId), ['r2', 'r3']);
      expect(first.continuation!.text, contains('Quartz'));
      expect((await chat.branchHead('branch')).sequence, before.sequence);
      await answer(4);
      await chat.close();
      await reopen();
      await start(5);
      final second = await assemble(5, (input) async {
        expect(input.previous!.text, contains('Quartz'));
        return '${input.previous!.text} Answer 2 was recorded.';
      });
      expect(second.continuation!.text, contains('Quartz'));
      expect(second.history.map((turn) => turn.request.runId), ['r3', 'r4']);
      await chat.deleteTurn(writer, branchId: 'branch', runId: 'r1');
      await expectLater(
        second.ensureCurrent(),
        throwsA(isA<ChatContextException>()),
      );
      final deleted = await assemble(5, (input) async {
        expect(input.previous, isNull);
        expect(jsonEncode(input.toJson()), isNot(contains('Quartz')));
        return 'Rebuilt from retained turns.';
      });
      expect(deleted.continuation!.text, isNot(contains('Quartz')));
      expect(
        (await chat.replay(branchId: 'branch')).any(
          (entry) =>
              entry.data is UserSubmitted &&
              (entry.data as UserSubmitted).runId == 'r2',
        ),
        isTrue,
      );
    },
  );

  test(
    'retains structured operation outcomes and rejects stale evidence and late receipts',
    () async {
      await start(1);
      await chat.intendTool(
        writer,
        ToolIntended('r1', 'operation-1', 'call-1', 'writePage', {
          'private': 'sealed input',
        }),
      );
      await chat.reserveDispatch(writer, 'operation-1');
      await chat.finish(writer, 'r1', RunStatus.failed);
      await start(2);
      await answer(2);
      await start(3);
      await answer(3);
      await start(4);
      await answer(4);
      await start(5);
      final staleInput = await assemble(5, (input) async {
        final payload = jsonEncode(input.toJson());
        expect(payload, contains('operation-1'));
        expect(payload, contains('unresolved'));
        expect(payload, isNot(contains('sealed input')));
        expect(payload, contains('Answer 2'));
        return 'Operation-1 is unresolved. Answer 2 was saved.';
      });
      archive.revision++;
      await expectLater(
        staleInput.ensureCurrent(),
        throwsA(isA<ChatContextException>()),
      );
      final rebuilt = await assemble(5, (input) async {
        expect(input.previous, isNull);
        expect(jsonEncode(input.toJson()), isNot(contains('Answer 2')));
        return 'Operation-1 is unresolved.';
      });
      await chat.recordReceipt(
        writer,
        ToolReceipted(
          'r1',
          'operation-1',
          'receipt-1',
          ReceiptOutcome.succeeded,
          {'private': 'sealed result'},
        ),
      );
      await expectLater(
        rebuilt.ensureCurrent(),
        throwsA(isA<ChatContextException>()),
      );
      final reconciled = await assemble(5, (input) async {
        expect(input.previous, isNull);
        final payload = jsonEncode(input.toJson());
        expect(
          payload,
          contains('"state":"succeeded","receiptId":"receipt-1"'),
        );
        expect(payload, isNot(contains('sealed result')));
        return 'Operation-1 has a successful receipt.';
      });
      expect(reconciled.continuation!.text, contains('successful receipt'));
    },
  );

  test('an unusable or stale summary cannot replace a valid prefix', () async {
    for (var i = 1; i <= 3; i++) {
      await start(i);
      await answer(i);
    }
    await start(4);
    final valid = await assemble(4, (_) async => 'Valid saved prefix');
    await answer(4);
    await start(5);
    final incomplete = await assemble(5, (_) async => null);
    expect(
      incomplete.continuation!.throughSequence,
      valid.continuation!.throughSequence,
    );
    expect(incomplete.historyTruncated, isTrue);
    await expectLater(
      assemble(5, (_) async {
        await chat.cancel(writer, 'r5');
        return 'Stale response';
      }),
      throwsA(isA<ChatContextException>()),
    );
    await chat.finish(writer, 'r5', RunStatus.cancelled);
    await start(6);
    final resumed = await assemble(6, (input) async {
      expect(input.previous!.text, 'Valid saved prefix');
      return 'Continued prefix';
    });
    expect(resumed.continuation!.text, 'Continued prefix');
  });

  test(
    'a smaller summary budget cannot replace a longer saved prefix',
    () async {
      for (var i = 1; i <= 15; i++) {
        await start(i);
        await answer(i);
      }
      await start(16);
      final original = await assemble(16, (_) async => 'Detailed Quartz ' * 40);
      expect(original.historyTruncated, isFalse);
      final smaller = await assembler.assemble(
        writer: writer,
        branchId: 'branch',
        runId: 'r16',
        limits: limits,
        compaction: ChatCompaction(
          maxInputBytes: 10000,
          maxSummaryBytes: 100,
          maxBatches: 1,
          summarize: (input, _) async {
            expect(input.previous, isNull);
            return 'Partial Quartz summary.';
          },
        ),
      );
      expect(smaller.historyTruncated, isTrue);
      expect(
        smaller.continuation!.throughSequence,
        lessThan(original.continuation!.throughSequence),
      );
      await chat.close();
      await reopen();
      await start(17);
      final restored = await assemble(17, (input) async {
        expect(input.previous!.text, original.continuation!.text);
        return null;
      });
      expect(restored.continuation!.text, original.continuation!.text);
    },
  );

  test(
    'a corrected meeting survives compaction beside a withheld turn',
    () async {
      const clarification = 'No, I meant the other meeting';
      const corrected = 'Use the Birch meeting for this discussion.';
      await start(1, text: 'Compare Cedar and Birch. Start with Cedar.');
      await answer(1);
      await start(2, text: clarification);
      await answer(2);
      await start(
        3,
        text: 'Withheld private fixture',
        withholdFromContext: true,
      );
      await answer(3);
      await start(4);
      await answer(4);
      await start(5);
      await answer(5);
      await start(6);
      final context = await assemble(6, (input) async {
        final payload = jsonEncode(input.toJson());
        expect(payload, contains('Cedar and Birch'));
        expect(payload, contains(clarification));
        expect(payload, isNot(contains('Withheld private fixture')));
        return corrected;
      });
      expect(context.continuation!.text, corrected);
      await answer(6);
      await chat.close();
      await reopen();
      await start(7);
      final resumed = await assemble(7, (input) async {
        expect(input.previous!.text, corrected);
        expect(
          jsonEncode(input.toJson()),
          isNot(contains('Withheld private fixture')),
        );
        return input.previous!.text;
      });
      expect(resumed.continuation!.text, corrected);
      expect(resumed.historyTruncated, isFalse);
    },
  );

  test('meeting activity is idempotent, bounded and revalidated', () async {
    final activity = MeetingActivity(
      eventId: 'record-1',
      meetingId: 'meeting-a',
      kind: MeetingActivityKind.transcriptSaved,
      occurredAt: DateTime.utc(2026, 11, 20),
      sourceId: 'archive-source',
      revision: 1,
    );
    await chat.recordMeetingActivity(
      writer,
      branchId: 'branch',
      activity: activity,
    );
    final head = await chat.branchHead('branch');
    await chat.recordMeetingActivity(
      writer,
      branchId: 'branch',
      activity: activity,
    );
    expect((await chat.branchHead('branch')).sequence, head.sequence);
    for (final (id, meeting, kind) in [
      ('start', 'meeting-a', MeetingActivityKind.recordingStarted),
      ('end', 'meeting-a', MeetingActivityKind.recordingEnded),
      ('recap', 'meeting-a', MeetingActivityKind.recordingRecap),
      ('local-only', 'meeting-b', MeetingActivityKind.recordingStarted),
    ]) {
      await chat.recordMeetingActivity(
        writer,
        branchId: 'branch',
        activity: MeetingActivity(
          eventId: id,
          meetingId: meeting,
          kind: kind,
          occurredAt: DateTime.utc(2026, 11, 21),
          recordingText: 'Local recording fixture',
        ),
      );
    }
    await start(1);
    final context = await assemble(
      1,
      (_) async => throw StateError('No previous turns'),
    );
    expect(context.meetingActivity.map((item) => item.toJson()['kind']), [
      'transcriptSaved',
      'recordingStarted',
      'recordingEnded',
    ]);
    expect(
      context.meetingActivity.map((item) => item.toJson()['meetingId']),
      everyElement('meeting-a'),
    );
    final wire = jsonEncode(context.toJson());
    expect(wire, isNot(contains('archive-source')));
    expect(wire, isNot(contains('Local recording fixture')));
    archive.revision++;
    expect((await assemble(1, (_) async => null)).meetingActivity, isEmpty);
  });
}

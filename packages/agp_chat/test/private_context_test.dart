import 'dart:convert';
import 'dart:io';

import 'package:agp_chat/agp_chat.dart';
import 'package:test/test.dart';

void main() {
  test(
    'withheld turns stay in the journal and out of history and compaction',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'agp-private-context-',
      );
      final chat = ChatStore.open(File('${directory.path}/chat.sqlite'));
      addTearDown(() async {
        await chat.close();
        await directory.delete(recursive: true);
      });
      final writer = await chat.acquireWriter('test');
      await chat.createConversation(
        writer,
        conversationId: 'c',
        branchId: 'b',
        title: 'Test',
      );

      Future<void> start(int i, {bool withheld = false}) async {
        await chat.submit(
          writer,
          branchId: 'b',
          expectedVersion: (await chat.branchHead('b')).version,
          submissionId: 's$i',
          runId: 'r$i',
          text: 'Question $i',
          withholdFromContext: withheld,
        );
        await chat.startRun(writer, 'r$i');
      }

      Future<void> finish(int i) => chat.completeText(writer, 'r$i', [
        'Answer $i',
      ], isCancelled: () => false);

      Future<ChatContext> assemble(
        int i,
        Future<String?> Function(ContinuationInput) summarize,
      ) => ChatContextAssembler(chat, decodeAnswer: HistoricalAnswer.new)
          .assemble(
            writer: writer,
            branchId: 'b',
            runId: 'r$i',
            limits: ContextLimits(maxHistoryTurns: 2),
            compaction: ChatCompaction(
              maxInputBytes: 5000,
              maxSummaryBytes: 1200,
              summarize: (input, check) async {
                await check();
                return summarize(input);
              },
            ),
          );

      for (var i = 1; i <= 5; i++) {
        await start(i, withheld: i == 2 || i == 5);
        await finish(i);
      }
      await start(6);
      final first = await assemble(6, (input) async {
        final data = jsonEncode(input.toJson());
        expect(data, contains('Question 1'));
        expect(data, isNot(contains('Question 2')));
        expect(data, isNot(contains('Answer 2')));
        return 'Remember Question 1.';
      });
      expect(first.history.map((turn) => turn.request.runId), ['r3', 'r4']);
      expect(first.continuation?.text, 'Remember Question 1.');
      await finish(6);
      // Adopt a legacy source after startup. A summary that already saw it is unsafe.
      await chat.withholdPriorSubmissions(
        writer,
        branchId: 'b',
        submissionIds: ['s1'],
      );
      await start(7);
      final latest = await assemble(7, (input) async {
        expect(input.previous, isNull);
        final data = jsonEncode(input.toJson());
        for (final i in [1, 2, 5]) {
          expect(data, isNot(contains('Question $i')));
          expect(data, isNot(contains('Answer $i')));
        }
        expect(data, contains('Question 3'));
        return 'Only public turns are summarized.';
      });
      expect(latest.history.map((turn) => turn.request.runId), ['r4', 'r6']);
      final visible = (await chat.replay(branchId: 'b'))
          .map((event) => event.data)
          .whereType<UserSubmitted>()
          .map((event) => event.runId);
      expect(visible, containsAll(['r1', 'r2', 'r5']));
    },
  );
}

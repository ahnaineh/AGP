import 'dart:convert';
import 'dart:io';

import 'package:agp_chat/agp_chat.dart';

const original = (
  sourceId: 'synthetic-minutes',
  revision: 1,
  historical: false,
);
const revised = (sourceId: 'synthetic-minutes', revision: 2, historical: false);

final class DemoArchive implements ContextEvidenceReader {
  var head = original;

  @override
  Future<int> version() async => head.revision;

  @override
  Future<bool> isEligible(ContextSourceRef ref) async => ref == head;

  @override
  Future<String?> readExcerpt(ContextSourceRef ref) async => switch (ref) {
    (revision: 1, :final sourceId, historical: false)
        when sourceId == original.sourceId =>
      'The session is scheduled for Friday.',
    (revision: 2, :final sourceId, historical: false)
        when sourceId == revised.sourceId =>
      'Monday replaces Friday.',
    _ => null,
  };
}

Future<void> main() async {
  final directory = await Directory.systemTemp.createTemp('agp-chat-context-');
  final file = File('${directory.path}/chat.sqlite');
  var store = ChatStore.open(file);
  final archive = DemoArchive();
  const branch = 'investigations';
  try {
    var writer = await store.acquireWriter('before-restart');
    await store.createConversation(
      writer,
      conversationId: 'demo',
      branchId: branch,
      title: 'Synthetic demo',
    );

    Future<void> start(String id, String text) async {
      await store.submit(
        writer,
        branchId: branch,
        expectedVersion: (await store.branchHead(branch)).version,
        submissionId: 'submit-$id',
        runId: id,
        text: text,
      );
      await store.startRun(writer, id);
    }

    await start('original', 'When is the session scheduled?');
    await store.completeText(writer, 'original', [
      jsonEncode({
        'version': 2,
        'text': 'The session is on Friday.',
        'evidence': [
          {
            'type': 'source',
            'id': original.sourceId,
            'revision': original.revision,
          },
        ],
      }),
    ], isCancelled: () => false);
    await start('interrupted', 'Who is running it?');
    await store.appendText(writer, 'interrupted', 'A partial draft.');

    await store.close();
    store = ChatStore.open(file);
    writer = await store.acquireWriter('after-restart');
    final recovery = await store.recoverInterrupted(writer);
    check(
      recovery.interruptedRunIds.single == 'interrupted',
      'interrupted during restart',
    );
    await start('follow-up', 'Does the scheduling decision still hold?');

    final assembler = ChatContextAssembler(
      store,
      decodeAnswer: HistoricalAnswer.decodeInvestigation,
      evidenceReader: archive,
    );
    Future<ChatContext> assemble(ContextSourceRef ref) => assembler.assemble(
      writer: writer,
      branchId: branch,
      runId: 'follow-up',
      freshEvidenceRefs: [ref],
    );

    final initial = await assemble(original);
    check(
      initial.history.first.assistantText != null,
      'original answer revalidated',
    );
    check(
      initial.history.last.status == RunStatus.interrupted,
      'interrupted turn retained',
    );
    check(initial.history.last.assistantText == null, 'partial text excluded');
    check(
      initial.freshEvidence.single.ref == original,
      'fresh original evidence',
    );

    archive.head = revised;
    await expectFailure(
      () => assembler.ensureCurrent(initial),
      ContextFailure.staleEvidence,
    );
    final corrected = await assemble(revised);
    check(
      corrected.history.first.answerOmission ==
          AnswerOmission.unverifiedEvidence,
      'historical answer omitted after revision',
    );
    check(
      corrected.freshEvidence.single.ref == revised,
      'fresh revised evidence',
    );

    await store.deleteTurn(writer, branchId: branch, runId: 'original');
    await expectFailure(
      () => store.completeText(
        writer,
        'follow-up',
        ['Do not publish.'],
        basedOn: corrected,
        isCancelled: () => false,
      ),
      ContextFailure.staleChat,
    );
    final afterDeletion = await assemble(revised);
    check(
      afterDeletion.history.single.request.runId == 'interrupted',
      'deleted turn absent',
    );
    await store.completeText(
      writer,
      'follow-up',
      ['Synthetic completion.'],
      basedOn: afterDeletion,
      isCancelled: () => false,
      beforeCommit: () => assembler.ensureEvidenceCurrent(afterDeletion),
    );
    check(
      (await store.run('follow-up')).status == RunStatus.succeeded,
      'follow-up published',
    );

    print(
      jsonEncode({
        'fixture': 'synthetic',
        'orderedHistoryAfterRestart': initial.history
            .map((t) => t.request.runId)
            .toList(),
        'interruptedPartialTextIncluded':
            initial.history.last.assistantText != null,
        'omissionAfterRevision': corrected.history.first.answerOmission!.name,
        'freshRevision': corrected.freshEvidence.single.ref.revision,
        'historyAfterDeletion': afterDeletion.history
            .map((t) => t.request.runId)
            .toList(),
        'stalePublicationBlocked': true,
        'assembledBytesAfterDeletion': afterDeletion.serializedBytes,
      }),
    );
  } finally {
    await store.close();
    await directory.delete(recursive: true);
  }
}

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> expectFailure(
  Future<void> Function() action,
  ContextFailure failure,
) async {
  try {
    await action();
  } on ChatContextException catch (error) {
    if (error.failure == failure) return;
    rethrow;
  }
  throw StateError('Expected ${failure.name}');
}

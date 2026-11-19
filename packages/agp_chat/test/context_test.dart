import 'dart:convert';
import 'dart:io';

import 'package:agp_chat/agp_chat.dart';
import 'package:test/test.dart';

const _first = (sourceId: 'board', revision: 1, historical: false);
const _second = (sourceId: 'board', revision: 2, historical: false);
const _older = (sourceId: 'board', revision: 1, historical: true);

class _Archive implements ContextEvidenceReader {
  final eligible = <ContextSourceRef, String>{};
  final checked = <ContextSourceRef>[];
  final fetched = <ContextSourceRef>[];
  int sequence = 1;
  Future<void> Function()? onCheck;

  @override
  Future<int> version() async => sequence;

  @override
  Future<bool> isEligible(ContextSourceRef ref) async {
    checked.add(ref);
    await onCheck?.call();
    return eligible.containsKey(ref);
  }

  @override
  Future<String?> readExcerpt(ContextSourceRef ref) async {
    fetched.add(ref);
    return eligible[ref];
  }
}

String _answer(String text, List<ContextSourceRef> refs, {int version = 2}) =>
    jsonEncode({
      'version': version,
      'text': text,
      'provider': 'synthetic',
      'model': 'synthetic',
      'evidence': [
        for (final ref in refs)
          {
            'type': 'source',
            'id': ref.sourceId,
            'revision': ref.revision,
            if (ref.historical) 'historical': true,
          },
      ],
    });

Matcher _failure(ContextFailure failure) => isA<ChatContextException>().having(
  (error) => error.failure,
  'failure',
  failure,
);

Future<void> _openBranch(ChatStore store, WriterToken writer, String branch) =>
    store.createConversation(
      writer,
      conversationId: 'conversation-$branch',
      branchId: branch,
      title: branch,
    );

Future<void> _start(
  ChatStore store,
  WriterToken writer,
  String runId,
  String text, {
  String branch = 'main',
}) async {
  await store.submit(
    writer,
    branchId: branch,
    expectedVersion: (await store.branchHead(branch)).version,
    submissionId: 'submission-$runId',
    runId: runId,
    text: text,
  );
  await store.startRun(writer, runId);
}

Future<void> _complete(
  ChatStore store,
  WriterToken writer,
  String runId,
  String question,
  String answer, {
  String branch = 'main',
}) async {
  await _start(store, writer, runId, question, branch: branch);
  final split = answer.length ~/ 2;
  await store.completeText(writer, runId, [
    answer.substring(0, split),
    answer.substring(split),
  ], isCancelled: () => false);
}

void main() {
  group('working context', () {
    late ChatStore store;
    late WriterToken writer;
    late _Archive archive;

    setUp(() async {
      store = ChatStore.inMemory();
      writer = await store.acquireWriter('host');
      await _openBranch(store, writer, 'main');
      archive = _Archive();
    });
    tearDown(() async => store.close());

    ChatContextAssembler investigation() => ChatContextAssembler(
      store,
      decodeAnswer: HistoricalAnswer.decodeInvestigation,
      evidenceReader: archive,
    );

    test('partial evidence uses the exact run and branch frontier', () async {
      await _openBranch(store, writer, 'other');
      await _start(store, writer, 'elsewhere', 'Elsewhere', branch: 'other');
      await _start(store, writer, 'older', 'Older inquiry');
      await store.finish(writer, 'older', RunStatus.failed);
      await _start(store, writer, 'timed-out', 'Open original');
      final stamped = await investigation().assemble(
        writer: writer,
        branchId: 'main',
        runId: 'timed-out',
      );
      PartialInvestigationEvidence evidence(String runId) =>
          PartialInvestigationEvidence(runId, 1, [
            (
              sourceId: 'archive',
              revision: 1,
              generation: 1,
              startUtf16: 0,
              endUtf16: 8,
            ),
          ]);
      await expectLater(
        store.failWithPartialEvidence(
          writer,
          evidence('elsewhere'),
          isCancelled: () => false,
          basedOn: stamped,
        ),
        throwsA(_failure(ContextFailure.staleChat)),
      );
      await store.deleteTurn(writer, branchId: 'main', runId: 'older');
      await expectLater(
        store.failWithPartialEvidence(
          writer,
          evidence('timed-out'),
          isCancelled: () => false,
          basedOn: stamped,
        ),
        throwsA(_failure(ContextFailure.staleChat)),
      );
      expect((await store.run('timed-out')).status, RunStatus.running);
      expect((await store.run('elsewhere')).status, RunStatus.running);
      expect(
        await store.readPartialEvidence(branchId: 'main', runId: 'timed-out'),
        isNull,
      );
      expect(
        await store.readPartialEvidence(branchId: 'other', runId: 'elsewhere'),
        isNull,
      );
    });

    test(
      'uses submission order, branch scope and PR14 answer formats',
      () async {
        await _openBranch(store, writer, 'other');
        archive.eligible[_first] = 'Exact current excerpt';
        await _complete(
          store,
          writer,
          'z',
          'What was approved?',
          _answer('The board approved Friday.', [_first], version: 1),
        );
        await _complete(
          store,
          writer,
          'unrelated',
          'Another conversation',
          _answer('Unrelated answer', [_first]),
          branch: 'other',
        );
        await _complete(
          store,
          writer,
          'a',
          'What about the budget?',
          _answer('The budget stayed fixed.', [_first]),
        );
        await _start(store, writer, 'current', 'Who owns that action?');
        await store.appendText(writer, 'current', 'partial output');
        final assembler = investigation();
        final context = await assembler.assemble(
          writer: writer,
          branchId: 'main',
          runId: 'current',
          freshEvidenceRefs: [_first, _first],
        );

        expect(context.current.text, 'Who owns that action?');
        expect(context.history.map((turn) => turn.request.runId), ['z', 'a']);
        expect(context.history.map((turn) => turn.assistantText), [
          'The board approved Friday.',
          'The budget stayed fixed.',
        ]);
        expect(
          context.history.last.request.sequence,
          lessThan(context.current.sequence),
        );
        expect(context.freshEvidence.single.text, 'Exact current excerpt');
        expect(archive.checked, [_first]);
        expect(archive.fetched, [_first]);
        final encoded = jsonEncode(context.toJson());
        expect(encoded, isNot(contains('partial output')));
        expect(encoded, isNot(contains('synthetic')));
        expect(encoded, isNot(contains('unrelated')));
        expect(context.serializedBytes, utf8.encode(encoded).length);
        await assembler.ensureCurrent(context);
        await expectLater(
          assembler.assemble(
            writer: writer,
            branchId: 'other',
            runId: 'current',
          ),
          throwsA(_failure(ContextFailure.staleChat)),
        );
      },
    );

    test('drops stale answer, loads only requested current evidence', () async {
      archive.eligible[_second] = 'Monday replaces Friday.';
      archive.eligible[_older] = 'Friday in the older minutes.';
      await _complete(
        store,
        writer,
        'previous',
        'What was the date?',
        _answer('The date is Friday.', [_first, _older]),
      );
      await _start(store, writer, 'current', 'What is the revised date?');
      final context = await investigation().assemble(
        writer: writer,
        branchId: 'main',
        runId: 'current',
        freshEvidenceRefs: [_first, _second],
      );

      expect(context.history.single.request.text, 'What was the date?');
      expect(context.history.single.assistantText, isNull);
      expect(
        context.history.single.answerOmission,
        AnswerOmission.unverifiedEvidence,
      );
      expect(context.freshEvidence.single.ref, _second);
      expect(archive.fetched, [_second]);
      expect(
        jsonEncode(context.toJson()),
        isNot(contains('The date is Friday.')),
      );
    });

    test(
      'keeps explicit historical mode distinct and omits uncited answers',
      () async {
        archive.eligible[_older] = 'Historical transcript';
        await _complete(
          store,
          writer,
          'historical',
          'What did the original say?',
          _answer('The original said Friday.', [_older]),
        );
        await _complete(
          store,
          writer,
          'uncited',
          'What is the answer now?',
          _answer('An uncited assertion.', []),
        );
        await _start(store, writer, 'current', 'Where did that come from?');
        final context = await investigation().assemble(
          writer: writer,
          branchId: 'main',
          runId: 'current',
        );
        expect(
          context.history.first.assistantText,
          'The original said Friday.',
        );
        expect(context.history.last.answerOmission, AnswerOmission.unavailable);
        expect(archive.checked, [_older]);
        expect(archive.fetched, isEmpty);
      },
    );

    test(
      'no archive or decoder fails closed for saved investigation payloads',
      () async {
        await _complete(
          store,
          writer,
          'previous',
          'What was the date?',
          _answer('The date is Friday.', [_first]),
        );
        await _start(store, writer, 'current', 'What is the revised date?');
        for (final decoder in [null, HistoricalAnswer.decodeInvestigation]) {
          final context = await ChatContextAssembler(
            store,
            decodeAnswer: decoder,
          ).assemble(writer: writer, branchId: 'main', runId: 'current');
          expect(context.history.single.assistantText, isNull);
        }
      },
    );

    test(
      'bounds exact JSON bytes and drops whole old or oversized answers',
      () async {
        await _complete(store, writer, 'old', 'old question', 'old answer');
        await _complete(
          store,
          writer,
          'large',
          'old 🛰️ question',
          'too long ' * 400,
        );
        await _start(store, writer, 'current', 'Latest question? "quoted"\n');
        final assembler = ChatContextAssembler(
          store,
          decodeAnswer: HistoricalAnswer.new,
        );
        final context = await assembler.assemble(
          writer: writer,
          branchId: 'main',
          runId: 'current',
          limits: ContextLimits(
            maxBytes: 430,
            maxHistoryTurns: 1,
            maxAnswerBytes: 100,
          ),
        );
        expect(context.historyTruncated, isTrue);
        expect(context.history.single.request.runId, 'large');
        expect(context.history.single.answerOmission, AnswerOmission.budget);
        expect(
          context.serializedBytes,
          utf8.encode(jsonEncode(context.toJson())).length,
        );
        expect(context.serializedBytes, lessThanOrEqualTo(430));

        final bounded = await assembler.assemble(
          writer: writer,
          branchId: 'main',
          runId: 'current',
          limits: ContextLimits(maxBytes: 430, maxHistoryTurns: 1),
        );
        expect(bounded.history.single.answerOmission, AnswerOmission.budget);

        await expectLater(
          assembler.assemble(
            writer: writer,
            branchId: 'main',
            runId: 'current',
            limits: ContextLimits(maxBytes: 16),
          ),
          throwsA(_failure(ContextFailure.requestTooLarge)),
        );
      },
    );

    test(
      'bounds fresh candidate reads, evidence probes and excerpt bytes',
      () async {
        archive.eligible[_first] = '🛰️' * 1000;
        archive.eligible[_second] = 'Brief current excerpt.';
        await _start(store, writer, 'current', 'Current question');
        final context = await investigation().assemble(
          writer: writer,
          branchId: 'main',
          runId: 'current',
          freshEvidenceRefs: [_first, _second, _older],
          limits: ContextLimits(
            maxBytes: 512,
            maxFreshEvidence: 3,
            maxEvidenceChecks: 2,
          ),
        );
        expect(archive.checked, [_first, _second]);
        expect(archive.fetched, [_first, _second]);
        expect(context.freshEvidence.single.ref, _second);
        expect(context.serializedBytes, lessThanOrEqualTo(512));
      },
    );

    test('bounds chunk count even for a small completed answer', () async {
      await _start(store, writer, 'stream', 'Old question');
      await store.completeText(
        writer,
        'stream',
        List.filled(129, 'a'),
        isCancelled: () => false,
      );
      await _start(store, writer, 'current', 'Current question');
      final context = await ChatContextAssembler(
        store,
        decodeAnswer: HistoricalAnswer.new,
      ).assemble(writer: writer, branchId: 'main', runId: 'current');
      expect(context.history.single.answerOmission, AnswerOmission.budget);
      expect(
        (await store.replay(limit: 1000)).where((e) => e.data is TextAppended),
        hasLength(129),
      );
    });

    test(
      'rejects evidence changes during assembly and after assembly',
      () async {
        archive.eligible[_first] = 'Old excerpt';
        await _start(store, writer, 'current', 'Ask');
        final assembler = investigation();
        Future<ChatContext> assemble() => assembler.assemble(
          writer: writer,
          branchId: 'main',
          runId: 'current',
          freshEvidenceRefs: [_first],
        );
        archive.onCheck = () async {
          archive.sequence++;
        };
        await expectLater(
          assemble(),
          throwsA(_failure(ContextFailure.staleEvidence)),
        );
        archive.onCheck = null;
        final context = await assemble();
        archive.sequence++;
        await expectLater(
          assembler.ensureCurrent(context),
          throwsA(_failure(ContextFailure.staleEvidence)),
        );
      },
    );

    test(
      'cancellation during eligibility prevents excerpt and context release',
      () async {
        var cancelled = false;
        archive.eligible[_first] = 'Must never be fetched';
        archive.onCheck = () async {
          cancelled = true;
        };
        await _start(store, writer, 'current', 'Ask');
        await expectLater(
          investigation().assemble(
            writer: writer,
            branchId: 'main',
            runId: 'current',
            freshEvidenceRefs: [_first],
            isCancelled: () => cancelled,
          ),
          throwsA(_failure(ContextFailure.cancelled)),
        );
        expect(archive.fetched, isEmpty);
        await store.cancel(writer, 'current');
        await expectLater(
          investigation().assemble(
            writer: writer,
            branchId: 'main',
            runId: 'current',
          ),
          throwsA(_failure(ContextFailure.staleChat)),
        );
      },
    );

    test('deletion during assembly fences result and prior context', () async {
      await _complete(
        store,
        writer,
        'old',
        'Delete this request',
        'Delete this answer',
      );
      await _start(store, writer, 'current', 'Follow up');
      final assembler = investigation();
      final previous = await assembler.assemble(
        writer: writer,
        branchId: 'main',
        runId: 'current',
      );
      archive.eligible[_second] = 'New excerpt';
      archive.onCheck = () =>
          store.deleteTurn(writer, branchId: 'main', runId: 'old');
      await expectLater(
        assembler.assemble(
          writer: writer,
          branchId: 'main',
          runId: 'current',
          freshEvidenceRefs: [_second],
        ),
        throwsA(_failure(ContextFailure.staleChat)),
      );
      await expectLater(
        assembler.ensureCurrent(previous),
        throwsA(_failure(ContextFailure.staleChat)),
      );
      await expectLater(
        store.completeText(
          writer,
          'current',
          ['Answer based on the deleted turn'],
          basedOn: previous,
          isCancelled: () => false,
        ),
        throwsA(_failure(ContextFailure.staleChat)),
      );
      expect((await store.run('current')).status, RunStatus.running);
      expect(
        (await store.replay()).where((event) => event.data is TextAppended),
        isEmpty,
      );
      final clean = await assembler.assemble(
        writer: writer,
        branchId: 'main',
        runId: 'current',
      );
      expect(clean.history, isEmpty);
      await store.completeText(
        writer,
        'current',
        ['Clean answer'],
        basedOn: clean,
        isCancelled: () => false,
        beforeCommit: () => assembler.ensureEvidenceCurrent(clean),
      );
      expect((await store.run('current')).status, RunStatus.succeeded);
    });

    test(
      'writer takeover invalidates assembled context with unchanged branch head',
      () async {
        await _start(store, writer, 'current', 'Ask');
        final assembler = investigation();
        final context = await assembler.assemble(
          writer: writer,
          branchId: 'main',
          runId: 'current',
        );
        await store.acquireWriter('second-host');
        await expectLater(
          assembler.ensureCurrent(context),
          throwsA(_failure(ContextFailure.staleChat)),
        );
      },
    );
  });

  test(
    'interrupted and cancelled user turns survive reopen without partial text',
    () async {
      final dir = await Directory.systemTemp.createTemp('chat-context-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/chat.sqlite');
      var disk = ChatStore.open(file);
      WriterToken host;
      try {
        host = await disk.acquireWriter('first');
        await _openBranch(disk, host, 'main');
        await _start(disk, host, 'cancelled', 'Cancelled question');
        await disk.appendText(host, 'cancelled', 'cancelled draft');
        await disk.cancel(host, 'cancelled');
        await disk.finish(host, 'cancelled', RunStatus.cancelled);
        await _start(disk, host, 'crashed', 'Interrupted question');
        await disk.appendText(host, 'crashed', 'interrupted draft');
      } finally {
        await disk.close();
      }
      disk = ChatStore.open(file);
      try {
        host = await disk.acquireWriter('second');
        final assembler = ChatContextAssembler(
          disk,
          decodeAnswer: HistoricalAnswer.new,
        );
        await expectLater(
          assembler.assemble(writer: host, branchId: 'main', runId: 'crashed'),
          throwsA(_failure(ContextFailure.staleChat)),
        );
        expect((await disk.recoverInterrupted(host)).interruptedRunIds, [
          'crashed',
        ]);
        await _start(disk, host, 'next', 'Follow up');
        final context = await assembler.assemble(
          writer: host,
          branchId: 'main',
          runId: 'next',
        );
        expect(context.history.map((turn) => turn.status), [
          RunStatus.cancelled,
          RunStatus.interrupted,
        ]);
        expect(context.history.map((turn) => turn.request.text), [
          'Cancelled question',
          'Interrupted question',
        ]);
        expect(
          context.history.every((turn) => turn.assistantText == null),
          isTrue,
        );
        expect(jsonEncode(context.toJson()), isNot(contains('draft')));
      } finally {
        await disk.close();
      }
    },
  );
}

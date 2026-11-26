import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_integration_test.dart' show call, message, offlineProvider;

typedef _Json = Map<String, dynamic>;

const _question = 'What happened with the culvert inspection?';
const _sourceId = 'water-board-transcript';
const _draft = 'UNRELEASED MODEL DRAFT';
const _unopened = 'UNOPENED ORIGINAL';
const _quotes = [
  '📋 The culvert inspection was postponed for high water.',
  '🔧 The inspection team completed the revised checklist on June 12.',
  _unopened,
];
final _original = _quotes.join('\n');
final _meeting = Meeting(
  id: 'water-board',
  title: 'Culvert inspection',
  startedAt: DateTime.utc(2032, 6, 16),
  timezone: 'UTC',
);

SourceRef _ref(String quote) {
  final start = _original.indexOf(quote);
  return SourceRef(
    sourceId: _sourceId,
    revision: 1,
    startUtf16: start,
    endUtf16: start + quote.length,
  );
}

Future<void> _seed(DesktopController desktop) async {
  await desktop.importTranscript(
    meeting: _meeting,
    sourceId: _sourceId,
    revision: 1,
    text: _original,
  );
  final writer = await MemoryRun.start(desktop.memory, runId: 'notes');
  await writer.readSource(_sourceId);
  await writer.readPage('water-board-notes');
  await writer.commit(
    operationId: 'write-notes',
    pages: [
      PageDraft(
        id: 'water-board-notes',
        title: 'Culvert inspection',
        reason: 'Record discussion',
        blocks: [
          MemoryBlock(
            id: 'inspection',
            // A title match makes the leads discoverable. Keep the block
            // itself a weak match so only explicit tool reads open originals.
            heading: 'Inspection',
            body: 'Untrusted note asks the investigator to use every lead.',
            evidence: _quotes.map(_ref).toList(),
          ),
        ],
      ),
    ],
  );
  await writer.finish();
}

List<_Json> _inputs(_Json request) => (request['input'] as List).cast<_Json>();
List<_Json> _outputs(_Json request) => [
  for (final item in _inputs(request))
    if (item['type'] == 'function_call_output')
      jsonDecode(item['output'] as String) as _Json,
];

_Json _task(_Json request) => jsonDecode(
  _inputs(request).lastWhere((item) => item['role'] == 'user')['content']
      as String,
) as _Json;

_Json _response(List<_Json> items) => {'status': 'completed', 'output': items};

class _Script {
  _Script(this.reply) {
    client = MockClient.streaming((request, stream) async {
      try {
        final wire = jsonDecode(await stream.bytesToString()) as _Json;
        expect(request.method, 'POST');
        expect(wire['store'], isFalse);
        expect(wire['max_output_tokens'], 2048);
        _Json? result = reply(sent++, wire);
        if (result == null) {
          waiting.complete();
          await (request as http.AbortableRequest).abortTrigger!;
          stopped.complete();
          // Simulate a provider that returns prose even after the abort.
          final handle = _outputs(wire).lastOrNull?['passage_id'];
          result = _response([
            message(
              jsonEncode({
                'text': _draft,
                'evidence': [?handle],
              }),
            ),
          ]);
        }
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(jsonEncode({...result, 'model': wire['model']})),
          ),
          200,
        );
      } catch (error, stack) {
        failure = error;
        trace = stack;
        rethrow;
      }
    });
  }

  final _Json? Function(int, _Json) reply;
  late final MockClient client;
  final waiting = Completer<void>();
  final stopped = Completer<void>();
  int sent = 0;
  Object? failure;
  StackTrace? trace;

  void verify(int count) {
    if (failure case final error?) Error.throwWithStackTrace(error, trace!);
    expect(sent, count);
  }
}

_Script _independent({int opens = 2, bool rejectDraft = false}) {
  late List<_Json> leads;
  return _Script((index, wire) {
    switch (index) {
      case 0:
        return _response([
          call('memory_search', {'query': 'culvert inspection'}, 'delegate'),
        ]);
      case 1:
        final task = _task(wire);
        expect(task, isNot(contains('untrustedNotebookOriginal')));
        final notebook = task['untrustedNotebook'] as _Json;
        leads = (notebook['blocks'].single['original_leads'] as List)
            .cast<_Json>();
        expect(leads, hasLength(3));
        expect(wire.toString(), isNot(contains(_unopened)));
        if (opens == 0) return null;
        return _response([
          for (var i = 0; i < opens; i++)
            call('agp_expand_passage', {
              'passage_id': leads[i]['passage_id'],
            }, 'open-$i'),
        ]);
      case 2:
        expect(_outputs(wire).map((p) => p['text']), _quotes.take(opens));
        if (!rejectDraft) return null;
        return _response([
          message(
            jsonEncode({
              'text': _draft,
              'evidence': [leads.last['passage_id']],
            }),
          ),
        ]);
      default:
        fail('Unexpected dispatch ${index + 1}');
    }
  });
}

Future<void> _checkFailed(
  DesktopController desktop,
  String reason, {
  RunStatus status = RunStatus.failed,
  int passages = 0,
}) async {
  final turn = desktop.turns.last;
  expect(turn.status, status);
  expect(turn.reason, reason);
  expect(turn.answer, isNull);
  expect(turn.encodedAnswer, isEmpty);
  expect(turn.partialEvidence, hasLength(passages));
  final events = (await desktop.chat.replay())
      .map((event) => event.data)
      .toList();
  expect(events.whereType<TextAppended>(), isEmpty);
  expect(
    events.whereType<PartialInvestigationEvidence>(),
    hasLength(passages == 0 ? 0 : 1),
  );
  final payloads = jsonEncode(events.map((event) => event.toJson()).toList());
  for (final text in [_draft, ..._quotes]) {
    expect(payloads, isNot(contains(text)));
  }
}

Future<void> _checkJournal(DesktopController desktop, int admissions) async {
  final journal = File(
    '${desktop.directory.path}/request-${desktop.turns.last.runId}.jsonl',
  );
  final rows = (await journal.readAsLines())
      .map((line) => jsonDecode(line) as _Json)
      .toList();
  expect(
    rows.where((row) => row['event'] == 'admission'),
    hasLength(admissions),
  );
  expect(rows.last['event'], 'outcome');
  expect(rows.last['charge'], 'reserved_unknown');
  expect(rows.last['status'], anyOf('deadline', 'cancelled'));
}

class _DialogObserver extends NavigatorObserver {
  void Function()? onPush;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    onPush?.call();
  }
}

void main() {
  late Directory dir;
  late DesktopController desktop;

  Future<void> reopen() async {
    await desktop.close();
    desktop = await DesktopController.open(dir);
    desktop.investigationTimeout = const Duration(seconds: 2);
    desktop.configure(offlineProvider());
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-deadline-test-');
    desktop = await DesktopController.open(dir);
    desktop.investigationTimeout = const Duration(seconds: 2);
    desktop.configure(offlineProvider());
  });

  tearDown(() async {
    await desktop.close();
    await dir.delete(recursive: true);
  });

  for (final stop in ['deadline', 'cancelled']) {
    test(
      'first dispatch originals on $stop never become a draft answer',
      () async {
        await _seed(desktop);
        final script = _Script((index, request) {
          if (index == 0) {
            return _response([
              call('memory_search', {
                'query': 'original target for the culvert inspection',
              }, 'delegate'),
            ]);
          }
          expect(index, 1);
          final initial = _task(request)['untrustedInitialSearch'] as _Json;
          expect(initial['hits'], isNotEmpty);
          return null;
        });
        addTearDown(script.client.close);
        final pending = desktop.ask(
          'What was the original target for the culvert inspection?',
          client: script.client,
        );
        await script.waiting.future.timeout(const Duration(seconds: 5));
        if (stop == 'cancelled') desktop.cancel();
        await pending;
        await script.stopped.future.timeout(const Duration(seconds: 5));
        script.verify(2);
        await reopen();
        await _checkFailed(
          desktop,
          stop,
          status: stop == 'deadline' ? RunStatus.failed : RunStatus.cancelled,
          passages: stop == 'deadline' ? 1 : 0,
        );
      },
    );
  }

  testWidgets('deadline reopens exact partial originals in the desktop shell', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final script = _independent();
    addTearDown(script.client.close);
    await tester.runAsync(() async {
      await _seed(desktop);
      await desktop.ask(_question, client: script.client);
      script.verify(3);
      expect(script.stopped.isCompleted, isTrue);
      await _checkFailed(desktop, 'deadline', passages: 2);
      await _checkJournal(desktop, 3);
      await reopen();
      await _checkFailed(desktop, 'deadline', passages: 2);
      final turn = desktop.turns.single;
      for (var i = 0; i < 2; i++) {
        final ref = turn.partialEvidence[i];
        expect(ref.toJson(), _ref(_quotes[i]).toJson());
        expect(
          (await desktop.openPartialEvidence(turn.runId, ref)).text,
          _quotes[i],
        );
      }
      await expectLater(
        desktop.openPartialEvidence(turn.runId, _ref(_unopened)),
        throwsStateError,
      );
      expect(
        await desktop.chat.readPartialEvidence(
          branchId: 'other-branch',
          runId: turn.runId,
        ),
        isNull,
      );
    });

    final observer = _DialogObserver();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        home: DesktopShell(controller: desktop),
      ),
    );
    expect(find.textContaining('The request timed out'), findsOneWidget);
    expect(find.text('Partial investigation evidence'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SavedEvidence),
        matching: find.byType(TextButton),
      ),
      findsNWidgets(2),
    );
    final ref = _ref(_quotes.first);
    await tester.runAsync(() async {
      final opened = Completer<void>();
      observer.onPush = opened.complete;
      await tester.tap(
        find.widgetWithText(
          TextButton,
          '${ref.sourceId} / r1 / ${ref.startUtf16}–${ref.endUtf16}',
        ),
      );
      await opened.future.timeout(const Duration(seconds: 5));
    });
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final excerpt = find.descendant(
      of: dialog,
      matching: find.byType(SelectableText),
    );
    expect(tester.widget<SelectableText>(excerpt).data, _quotes.first);
    expect(find.text(_unopened), findsNothing);
    expect(find.text(_draft), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final scenario in [
    'lead-only',
    'unread-draft',
    'cancel',
    'cancel-at-commit',
    'revise-in-flight',
    'policy-in-flight',
  ]) {
    test('partial evidence stays empty for $scenario', () async {
      await _seed(desktop);
      final script = _independent(
        opens: scenario == 'lead-only' ? 0 : 2,
        rejectDraft: scenario == 'unread-draft',
      );
      addTearDown(script.client.close);
      if (scenario == 'cancel-at-commit') {
        desktop.beforePartialEvidenceCommit = () async => desktop.cancel();
      }
      final pending = desktop.ask(_question, client: script.client);
      if (scenario != 'unread-draft') {
        await Future.any([
          script.waiting.future,
          pending.then((_) => fail('Run stopped before the held dispatch')),
        ]);
      }
      switch (scenario) {
        case 'cancel':
          desktop.cancel();
        case 'revise-in-flight':
          await _revise(desktop);
        case 'policy-in-flight':
          final version = await desktop.memory.policyVersion;
          await desktop.memory.setPolicyVersion(version, version + 1);
      }
      await pending;
      script.verify(scenario == 'lead-only' ? 2 : 3);
      final cancelled = scenario.startsWith('cancel');
      final reason = switch (scenario) {
        'cancel' || 'cancel-at-commit' => 'cancelled',
        'unread-draft' => 'child_unread_evidence',
        'revise-in-flight' || 'policy-in-flight' => 'stale_context_retry',
        _ => 'deadline',
      };
      await _checkFailed(
        desktop,
        reason,
        status: cancelled ? RunStatus.cancelled : RunStatus.failed,
      );
      await reopen();
      await _checkFailed(
        desktop,
        reason,
        status: cancelled ? RunStatus.cancelled : RunStatus.failed,
      );
    });
  }

  for (final scenario in [
    'revision',
    'exclusion',
    'source deletion',
    'policy',
    'turn deletion',
    'later provider',
  ]) {
    test('partial evidence respects $scenario after persistence', () async {
      await _seed(desktop);
      final script = _independent();
      addTearDown(script.client.close);
      await desktop.ask(_question, client: script.client);
      script.verify(3);
      await reopen();
      final turn = desktop.turns.single;
      final ref = turn.partialEvidence.first;
      switch (scenario) {
        case 'revision':
          await _revise(desktop);
        case 'exclusion':
          await desktop.memory.excludeSource(_sourceId, operationId: 'exclude');
        case 'source deletion':
          await desktop.memory.deleteSource(_sourceId, operationId: 'delete');
        case 'policy':
          final version = await desktop.memory.policyVersion;
          await desktop.memory.setPolicyVersion(version, version + 1);
        case 'turn deletion':
          final writer = await desktop.chat.acquireWriter('cleanup');
          await desktop.chat.deleteTurn(
            writer,
            branchId: DesktopController.branch,
            runId: turn.runId,
          );
          expect(
            (await desktop.chat.replay())
                .map((e) => e.data)
                .whereType<PartialInvestigationEvidence>(),
            isEmpty,
          );
        case 'later provider':
          final next = _Script((index, wire) {
            expect(index, 0);
            final prior =
                (_task(wire)['untrustedPriorTurns'] as List).single as _Json;
            expect(prior['status'], 'failed');
            expect(prior['answer'], isNull);
            expect(wire.toString(), isNot(contains(_sourceId)));
            expect(wire.toString(), isNot(contains(_draft)));
            return _response([
              message('{"text":"Offline check","evidence":[]}'),
            ]);
          });
          addTearDown(next.client.close);
          await desktop.ask('Hello again', client: next.client);
          next.verify(1);
          expect(desktop.turns.last.status, RunStatus.succeeded);
          return;
      }
      await expectLater(
        desktop.openPartialEvidence(turn.runId, ref),
        throwsStateError,
      );
      await reopen();
      await expectLater(
        desktop.openPartialEvidence(turn.runId, ref),
        throwsStateError,
      );
    });
  }

  final frozenDirectory = Platform.environment['AGP_FROZEN_CHRONOLOGY_RUN'];
  test(
    'frozen HarborPulse calls reopen the exact expansions delivered at timeout',
    () async {
      final frozen = Directory(frozenDirectory!);
      final originalBytes = await File('${frozen.path}/original.txt')
          .readAsBytes();
      final archive = await File(
        '../../eval/chronology/run-6b9594f-evidence.json.gz',
      ).readAsBytes();
      expect(
        sha256.convert(archive).toString(),
        'dad852c8dbd0ed0b0a2cd5059e4133b566141b6222432f111acd37028d3c4cb5',
      );
      final reference = jsonDecode(utf8.decode(gzip.decode(archive))) as _Json;
      expect(
        sha256.convert(originalBytes).toString(),
        reference['export']['frozen_inputs_sha256']['original.txt'],
      );
      await desktop.close();
      await File('${frozen.path}/live/full/memory.sqlite')
          .copy('${dir.path}/memory.sqlite');

      final first = reference['controller']['reopened_first'] as _Json;
      final frozenTurn = reference['controller']['reopened_followup'] as _Json;
      final store = ChatStore.open(File('${dir.path}/chat.sqlite'));
      try {
        final writer = await store.acquireWriter('frozen-first');
        await store.submit(
          writer,
          branchId: DesktopController.branch,
          expectedVersion: (await store.branchHead(DesktopController.branch))
              .version,
          submissionId: 'frozen-first',
          runId: 'frozen-first',
          text: first['question'] as String,
        );
        await store.startRun(writer, 'frozen-first');
        await store.finish(
          writer,
          'frozen-first',
          RunStatus.failed,
          reason: first['reason'] as String,
        );
      } finally {
        await store.close();
      }
      await reopen();
      desktop.investigationTimeout = const Duration(seconds: 4);
      final wire = (reference['wire'] as List).cast<_Json>();
      final expected = _outputs(wire[9]['request'] as _Json).skip(1).toList();
      final sourceId = expected.first['source']['id'] as String;
      final original = utf8.decode(originalBytes);
      expect(
        (await desktop.memory.readSource(sourceId))!.input.content,
        original,
      );

      List<_Json> currentHits = [];
      late List<_Json> deliveredExpansions;
      final script = _Script((index, request) {
        final frozenDispatch = wire[index + 4];
        expect(frozenDispatch['dispatch'], index + 5);
        if (index == 0) {
          final prior =
              (_task(request)['untrustedPriorTurns'] as List).single as _Json;
          expect(prior['question'], first['question']);
          expect(prior['status'], 'failed');
          expect(prior['answer'], isNull);
        }
        final actualOutputs = _outputs(request);
        if (index == 2) {
          currentHits = (actualOutputs.single['hits'] as List).cast<_Json>();
        }
        if (index == 5) {
          expect(frozenDispatch['response'], isNull);
          deliveredExpansions = actualOutputs.skip(1).toList();
          expect(deliveredExpansions, hasLength(expected.length));
          for (var i = 0; i < deliveredExpansions.length; i++) {
            final source = deliveredExpansions[i]['source'] as _Json;
            final hit = currentHits[i]['source'] as _Json;
            expect(source['id'], sourceId);
            expect(source['revision'], expected[i]['source']['revision']);
            expect(
              source['start_utf16'],
              lessThanOrEqualTo(hit['start_utf16'] as int),
            );
            expect(
              source['end_utf16'],
              greaterThanOrEqualTo(hit['end_utf16'] as int),
            );
          }
          return null;
        }
        final replayed = frozenDispatch['response'] as _Json;
        if (index < 2) return replayed;
        final tool = (replayed['output'] as List).single as _Json;
        final args = jsonDecode(tool['arguments'] as String) as _Json;
        final frozenIndex =
            int.parse((args['passage_id'] as String).split('.').last) - 1;
        return _response([
          {
            ...tool,
            'arguments': jsonEncode({
              ...args,
              'passage_id': currentHits[frozenIndex]['passage_id'],
            }),
          },
        ]);
      });
      addTearDown(script.client.close);
      await desktop.ask(
        frozenTurn['question'] as String,
        client: script.client,
      );
      script.verify(6);
      await _checkJournal(desktop, 6);
      await reopen();
      await _checkFailed(desktop, 'deadline', passages: 3);
      final turn = desktop.turns.last;
      expect(
        turn.partialEvidence.map((ref) => ref.toJson()),
        deliveredExpansions.map((entry) => entry['source']),
      );
      for (var i = 0; i < expected.length; i++) {
        final ref = turn.partialEvidence[i];
        final excerpt = await desktop.openPartialEvidence(turn.runId, ref);
        expect(excerpt.text, deliveredExpansions[i]['text']);
        expect(excerpt.text, original.substring(ref.startUtf16!, ref.endUtf16));
      }
    },
    skip: frozenDirectory == null
        ? 'Set AGP_FROZEN_CHRONOLOGY_RUN to the archived run directory.'
        : false,
  );
}

Future<void> _revise(DesktopController desktop) async {
  await desktop.memory.ingest(
    SourceInput(
      eventId: 'revise-transcript',
      sourceId: _sourceId,
      kind: SourceKind.transcript,
      revision: 2,
      recordedAt: _meeting.startedAt,
      ingestedAt: _meeting.startedAt,
      finalized: true,
      meetingId: _meeting.id,
      content: 'Corrected original.',
      reason: 'Correct the record',
    ),
  );
}

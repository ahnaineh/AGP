import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_integration_test.dart' show call, message, offlineProvider;

typedef _Json = Map<String, dynamic>;

const _question = 'What is known about the Stratus beacon inspection?';
const _original = 'The Stratus beacon inspection remains a provisional plan.';
const _revision = 'The Stratus beacon inspection was cancelled.';
const _addition = 'The Polaris field crew assigned the observatory review.';
const _source = 'stratus-original';
const _query = 'Stratus beacon inspection';
const _missing = 'Polaris field crew';
final _meeting = Meeting(
  id: 'stratus-meeting',
  title: 'Observatory review',
  startedAt: DateTime.utc(2031, 5, 2),
  timezone: 'UTC',
);

_Json _task(_Json request) {
  final item = (request['input'] as List).whereType<_Json>().firstWhere(
    (item) => item['role'] == 'user',
  );
  final content = item['content'] as String;
  return content.startsWith('{')
      ? jsonDecode(content) as _Json
      : {'currentQuestion': content};
}

List<Object?> _outputs(_Json request) => [
  for (final item in (request['input'] as List).whereType<_Json>())
    if (item['type'] == 'function_call_output')
      jsonDecode(item['output'] as String),
];

_Json _last(_Json request) => _outputs(request).last as _Json;
_Json _delegate(String query, String id) =>
    call('memory_search', {'query': query}, id);
_Json _search(String query, String id, {String? meeting}) =>
    call('agp_search_passages', {'query': query, 'meeting_id': ?meeting}, id);
_Json _reply({String text = '', String? handle, bool gap = false}) => message(
  jsonEncode({
    'text': text,
    'evidence': [?handle],
    if (gap) 'open_questions': ['decision_status'],
  }),
);
_Json _uncertain() => _reply(text: 'I could not verify an outcome.');

class _Model {
  _Model(this.reply) {
    client = MockClient.streaming((request, body) async {
      final wire = jsonDecode(await body.bytesToString()) as _Json;
      try {
        final response = reply(calls++, wire);
        if (response == null) {
          waiting.complete();
          await (request as http.AbortableRequest).abortTrigger!;
          return http.StreamedResponse(const Stream.empty(), 503);
        }
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'model': wire['model'],
                'status': 'completed',
                'usage': {'input_tokens': 3400, 'output_tokens': 120},
                'output': response,
              }),
            ),
          ),
          200,
        );
      } catch (error, stack) {
        failure = (error, stack);
        rethrow;
      }
    });
    addTearDown(client.close);
  }

  final List<_Json>? Function(int, _Json) reply;
  final waiting = Completer<void>();
  late final http.Client client;
  (Object, StackTrace)? failure;
  int calls = 0;

  void verify(int expected) {
    if (failure case final error?) {
      Error.throwWithStackTrace(error.$1, error.$2);
    }
    expect(calls, expected);
  }
}

void main() {
  if (Platform.environment['AGP_KILL_PROOF_PHASE'] case final phase?) {
    test(
      'process continuation proof: $phase',
      () => _killProof(phase),
      timeout: const Timeout(Duration(seconds: 75)),
    );
    return;
  }
  late Directory directory;
  late DesktopController desktop;
  late DateTime now;

  Future<void> open() async {
    desktop = await DesktopController.open(directory);
    desktop.configure(offlineProvider());
    desktop.investigationClock = () => now;
  }

  Future<void> seed({bool corrected = false}) => desktop.importTranscript(
    meeting: _meeting,
    sourceId: _source,
    revision: corrected ? 2 : 1,
    text: corrected ? _revision : _original,
    reason: corrected ? 'Correct the decision status' : null,
  );

  Future<List<File>> checkpointFiles() async {
    final progress = Directory('${directory.path}/investigation-progress');
    return await progress.exists()
        ? (await progress.list().toList()).whereType<File>().toList()
        : [];
  }

  Future<String> interrupt({String? resume, String search = _query}) async {
    final model = _Model(
      (index, wire) => switch (index) {
        0 => [_delegate(_query, 'delegate')],
        1 => [_search(search, 'search')],
        2 => null,
        _ => fail('Unexpected dispatch'),
      },
    );
    final attempt = resume == null
        ? desktop.ask(_question, client: model.client)
        : desktop.continueInvestigation(resume, client: model.client);
    await model.waiting.future.timeout(const Duration(seconds: 8));
    desktop.cancel();
    await attempt;
    model.verify(3);
    final turn = desktop.turns.last;
    expect(turn.status, RunStatus.cancelled);
    expect(turn.answer, isNull);
    expect(desktop.canContinueInvestigation(turn.runId), isTrue);
    return turn.runId;
  }

  setUp(() async {
    now = DateTime.now().toUtc();
    directory = await Directory.systemTemp.createTemp('agp-continuation-');
    await open();
  });

  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  test(
    'Send shares deduplicated outcomes and allows a changed search scope',
    () async {
      await seed();
      final model = _Model((index, wire) {
        switch (index) {
          case 0:
            return [_delegate(_query, 'delegate1')];
          case 1:
            return [_search(_query, 'first')];
          case 2:
            expect(_last(wire), isNot(contains('reused_search')));
            expect(_last(wire)['hits'].single['text'], _original);
            return [_reply(gap: true)];
          case 3:
            expect(wire['tools'], isEmpty);
            return [message(jsonEncode({
              'investigate': 'Check the decision wording and scope for the same subject.',
            }))];
          case 4:
            expect(_last(wire)['untrusted_recent_searches'].single['hits'], 1);
            return [_delegate('  STRATUS beacon inspection ', 'duplicate')];
          case 5:
            expect(_last(wire)['status'], 'repeated_delegation');
            return [
              _delegate('Check whether there is a later decision', 'delegate2'),
            ];
          case 6:
            final hints = _task(wire)['untrustedInvestigationHints'] as _Json;
            expect(hints['checked_passages'], hasLength(1));
            expect(hints['recent_searches'].single['query'], _query);
            return [_search(_query, 'repeat')];
          case 7:
            expect(_last(wire)['reused_search'], isTrue);
            expect(_last(wire)['hits'].single['text'], _original);
            return [_search(_query, 'changed', meeting: _meeting.id)];
          case 8:
            expect(_last(wire), isNot(contains('reused_search')));
            return [_reply(gap: true)];
          case 9:
            return [_uncertain()];
          default:
            fail('Unexpected dispatch');
        }
      });
      await desktop.ask(_question, client: model.client);
      model.verify(10);
      expect(desktop.turns.single.status, RunStatus.succeeded);
      expect(desktop.turns.single.answer?['modelCalls'], 10);
      expect(
        desktop.canContinueInvestigation(desktop.turns.single.runId),
        isFalse,
      );
      expect(await checkpointFiles(), isEmpty);
    },
  );

  test(
    'literal leads are reused with fresh handles across investigators',
    () async {
      await seed();
      final model = _Model((index, wire) {
        switch (index) {
          case 0:
            return [_delegate(_query, 'first-child')];
          case 1:
            return [
              call('agp_find_sources', {'query': _query}, 'first-search'),
            ];
          case 2:
            return [_reply(gap: true)];
          case 3:
            expect(wire['tools'], isEmpty);
            return [message(jsonEncode({
              'investigate': 'Check the decision wording and scope for the same subject.',
            }))];
          case 4:
            return [
              _delegate('Look up the wording of the plan', 'second-child'),
            ];
          case 5:
            final hints = _task(wire)['untrustedInvestigationHints'] as _Json;
            expect(hints['recent_searches'].single['method'], 'literal');
            expect(hints['checked_passages'], isEmpty);
            expect(hints['discovery_leads'].single['source']['id'], _source);
            return [
              call('agp_find_sources', {'query': _query}, 'same-search'),
            ];
          case 6:
            final lead = (_outputs(wire).last as List).single as _Json;
            expect(lead, isNot(contains('text')));
            return [
              call('agp_expand_passage', {
                'passage_id': lead['passage_id'],
              }, 'open-lead'),
            ];
          case 7:
            expect(_last(wire)['text'], _original);
            return [
              _reply(
                text: _original,
                handle: _last(wire)['passage_id'] as String?,
              ),
            ];
          case 8:
            return [
              message(
                jsonEncode({
                  'text': _original,
                  'evidence': _last(wire)['evidence'],
                }),
              ),
            ];
          default:
            fail('Unexpected dispatch');
        }
      });
      await desktop.ask(_question, client: model.client);
      model.verify(9);
      expect(desktop.turns.single.status, RunStatus.succeeded);
      expect(desktop.turns.single.answer!['evidence'], hasLength(1));
    },
  );

  for (final change in [
    'unchanged',
    'added',
    'corrected',
    'unrelated correction',
    'deleted',
    'excluded',
    'policy',
  ]) {
    test('Continue after restart revalidates $change archive', () async {
      await seed();
      if (change == 'unrelated correction') {
        await desktop.importTranscript(
          meeting: _meeting,
          sourceId: 'polaris-unrelated',
          revision: 1,
          text: _addition,
        );
      }
      final id = await interrupt();
      final file = (await checkpointFiles()).single;
      final payload = await file.readAsString();
      expect(payload, isNot(contains(_original)));
      expect(payload, isNot(contains(_query)));
      expect(payload, isNot(contains(_question)));
      await desktop.close();
      await open();
      expect(desktop.canContinueInvestigation(id), isTrue);
      switch (change) {
        case 'added':
          await desktop.importTranscript(
            meeting: _meeting,
            sourceId: 'polaris-addition',
            revision: 1,
            text: _addition,
          );
        case 'corrected':
          await seed(corrected: true);
        case 'unrelated correction':
          await desktop.importTranscript(
            meeting: _meeting,
            sourceId: 'polaris-unrelated',
            revision: 2,
            text: 'Corrected Polaris scope.',
            reason: 'Correct a different record',
          );
        case 'excluded':
          await desktop.memory.excludeSource(
            _source,
            operationId: 'exclude-original',
          );
        case 'deleted':
          await desktop.memory.deleteSource(
            _source,
            operationId: 'remove-original',
          );
        case 'policy':
          await desktop.memory.setPolicyVersion(1, 2);
      }

      await desktop.refresh();
      final reusable = const {'unchanged', 'added', 'unrelated correction'}
          .contains(change);
      expect(desktop.canContinueInvestigation(id), reusable);
      expect(desktop.canRestartInvestigation(id), !reusable);
      final expected = switch (change) {
        'corrected' => _revision,
        'deleted' || 'excluded' => null,
        _ => _original,
      };
      final model = _Model((index, wire) {
        switch (index) {
          case 0:
            expect(_task(wire)['currentQuestion'], _question);
            expect(
              _task(wire).containsKey('untrustedInterruptedInvestigation'),
              reusable,
            );
            return [_delegate(_query, 'delegate')];
          case 1:
            expect(
              _task(wire).containsKey('untrustedInvestigationHints'),
              reusable,
            );
            return [_search(_query, 'search')];
          case 2:
            expect(
              _last(wire)['reused_search'],
              change == 'unchanged' ? true : null,
            );
            final hits = (_last(wire)['hits'] as List).cast<_Json>();
            expect(hits.map((hit) => hit['text']), [?expected]);
            final handle = hits.singleOrNull?['passage_id'] as String?;
            return [_reply(text: expected ?? '', handle: handle)];
          case 3:
            if (expected == null) return [_uncertain()];
            final evidence = _last(wire)['evidence'] as List;
            return [
              message(jsonEncode({'text': expected, 'evidence': evidence})),
            ];
          default:
            fail('Unexpected dispatch');
        }
      });
      if (reusable) {
        await desktop.continueInvestigation(id, client: model.client);
      } else {
        await desktop.continueInvestigation(id, client: model.client);
        model.verify(0);
        await desktop.restartInvestigation(id, client: model.client);
      }
      model.verify(4);
      expect(desktop.turns.single.runId, id);
      expect(desktop.turns.single.status, RunStatus.succeeded);
      if (expected != null) {
        final wire = (desktop.turns.last.answer!['evidence'] as List).single;
        final opened = await readSavedExcerpt(
          desktop.memory,
          SourceRef.fromJson(wire as _Json),
        );
        expect(opened.excerpt.text, expected);
      }
      expect(desktop.canContinueInvestigation(id), isFalse);
      expect(await checkpointFiles(), isEmpty);
    });
  }

  test('an archive addition invalidates a durable miss', () async {
    await seed();
    final id = await interrupt(search: _missing);
    await desktop.importTranscript(
      meeting: _meeting,
      sourceId: 'polaris-addition',
      revision: 1,
      text: _addition,
    );
    await desktop.close();
    await open();
    final model = _Model(
      (index, wire) => switch (index) {
        0 => [_delegate(_query, 'delegate')],
        1 => [_search(_missing, 'search')],
        2 => [
          _reply(
            text: _addition,
            handle: _last(wire)['hits'].single['passage_id'] as String?,
          ),
        ],
        3 => [_uncertain()],
        _ => fail('Unexpected dispatch'),
      },
    );
    expect(desktop.canContinueInvestigation(id), isFalse);
    expect(desktop.canRestartInvestigation(id), isTrue);
    await desktop.restartInvestigation(id, client: model.client);
    model.verify(4);
    expect(desktop.turns.last.status, RunStatus.succeeded);
  });

  test('investigator and writer can finish after the old model limit', () async {
    desktop.investigationTokenStep = 200000;
    await seed();
    var searches = 0;
    final model = _Model((index, wire) {
      if (index == 0) return [_delegate(_query, 'delegate')];
      if (_task(wire).containsKey('currentQuestion')) return [_uncertain()];
      if (searches == 20) return [_reply(gap: true)];
      if ((wire['tools'] as List).isEmpty) {
        return [message(jsonEncode({
          'investigate': 'Check the wording in the next potential scope, $index.',
        }))];
      }
      searches++;
      return [_search('unmatched query $index', 'tool-$index')];
    });
    await desktop.ask(_question, client: model.client);
    if (model.failure case (final error, final stack)?) {
      Error.throwWithStackTrace(error, stack);
    }
    expect(searches, 20);
    expect(model.calls, greaterThanOrEqualTo(23));
    final turn = desktop.turns.single;
    expect(turn.status, RunStatus.succeeded);
    expect(desktop.canContinueInvestigation(turn.runId), isFalse);
  });

  test(
    'an abandoned active writer is recoverable with no automatic dispatch',
    () async {
      await seed();
      final origin = await interrupt();
      final progress = (await checkpointFiles()).single;
      final entry = jsonDecode(await progress.readAsString()) as _Json;
      await desktop.close();
      final attempt = newId();
      final journal = ChatStore.open(File('${directory.path}/chat.sqlite'));
      try {
        final writer = await journal.acquireWriter('abandoned-application');
        await journal.submit(
          writer,
          branchId: DesktopController.branch,
          expectedVersion: (await journal.branchHead(DesktopController.branch))
              .version,
          submissionId: 'submission-$attempt',
          runId: attempt,
          text: _question,
        );
        await journal.startRun(writer, attempt);
        entry['attempt'] = attempt;
        await progress.writeAsString(jsonEncode(entry), flush: true);
      } finally {
        await journal.close();
      }
      await open();
      expect(desktop.turns.last.status, RunStatus.interrupted);
      expect(desktop.canContinueInvestigation(origin), isFalse);
      expect(desktop.canContinueInvestigation(attempt), isTrue);
      expect(
        await File('${directory.path}/request-$attempt.jsonl').exists(),
        isFalse,
      );
    },
  );

  test('retention is measured from the first interruption', () async {
    await seed();
    final first = await interrupt();
    now = now.add(const Duration(days: 2));
    final second = await interrupt(resume: first);
    expect(second, first);
    now = now.add(const Duration(days: 4, hours: 23));
    await desktop.refresh();
    expect(desktop.canContinueInvestigation(second), isTrue);
    now = now.add(const Duration(hours: 1));
    await desktop.refresh();
    expect(desktop.canContinueInvestigation(second), isFalse);
    expect(await checkpointFiles(), isEmpty);
  });

  for (final keepChat in [true, false]) {
    test(
      'progress is removed by ${keepChat ? 'discard' : 'chat deletion'}',
      () async {
        await seed();
        final id = await interrupt();
        if (keepChat) {
          await desktop.discardInvestigation(id);
        } else {
          await desktop.retireTurnForMaintenance(id);
        }
        expect(await checkpointFiles(), isEmpty);
        await desktop.close();
        await open();
        expect(desktop.canContinueInvestigation(id), isFalse);
        expect(desktop.turns, hasLength(keepChat ? 1 : 0));
      },
    );
  }

  test('double Continue preserves one turn and terminal status', () async {
    await seed();
    final id = await interrupt();
    await desktop.close();
    await open();

    final holding = _Model((index, wire) {
      if (index == 0) return [_delegate(_query, 'resume-delegate')];
      final task = _task(wire);
      final resumed = task['untrustedResumedOriginals'] as List;
      expect(resumed.single['text'], _original);
      return null;
    });
    final first = desktop.continueInvestigation(id, client: holding.client);
    final duplicate = desktop.continueInvestigation(id, client: holding.client);
    await holding.waiting.future.timeout(const Duration(seconds: 8));
    expect(desktop.turns.single.runId, id);
    expect(desktop.turns.single.status, RunStatus.running);
    desktop.cancel();
    await Future.wait([first, duplicate]);
    holding.verify(2);
    expect(desktop.busy, isFalse);
    expect(desktop.turns.single.status, RunStatus.cancelled);
    expect((await desktop.chat.attempts(id)).map((x) => x.status), [
      RunStatus.cancelled,
      RunStatus.cancelled,
    ]);

    final independent = _Model((_, _) => [_uncertain()]);
    await desktop.ask(_question, client: independent.client);
    independent.verify(1);
    expect(desktop.turns.map((turn) => turn.question), [_question, _question]);
    expect(desktop.turns.map((turn) => turn.runId).toSet(), hasLength(2));
    expect(desktop.canContinueInvestigation(id), isTrue);
  });

  test(
    'legacy checkpoints group explicit lineage and preserve identical sends',
    () async {
      await seed();
      final origin = await interrupt();
      final independent = await interrupt();
      final legacyAttempt = await interrupt();
      final file = File(
        '${directory.path}/investigation-progress/$legacyAttempt.json',
      );
      final payload = jsonDecode(await file.readAsString()) as _Json;
      payload['origin'] = origin;
      await file.delete();
      await File('${directory.path}/investigation-progress/$origin.json')
          .writeAsString(jsonEncode(payload));
      await desktop.close();
      await open();

      expect(desktop.turns.map((turn) => turn.runId), [
        legacyAttempt,
        independent,
      ]);
      expect(desktop.canContinueInvestigation(legacyAttempt), isTrue);
      await desktop.discardInvestigation(legacyAttempt);
      await desktop.close();
      await open();
      expect(desktop.turns.map((turn) => turn.runId), [
        legacyAttempt,
        independent,
      ]);
      await desktop.retireTurnForMaintenance(legacyAttempt);
      expect(desktop.turns.single.runId, independent);
      expect((await desktop.chat.run(origin)).isDeleted, isTrue);
      expect((await desktop.chat.run(legacyAttempt)).isDeleted, isTrue);
    },
  );

  testWidgets('the shell offers Continue and Discard after reopening', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      await seed();
      await interrupt();
      await desktop.close();
      await open();
    });
    await tester.pumpWidget(
      MaterialApp(home: DesktopShell(controller: desktop)),
    );
    final continueButton = find.widgetWithText(
      TextButton,
      'Continue investigation',
    );
    expect(continueButton, findsOneWidget);
    expect(tester.widget<TextButton>(continueButton).onPressed, isNotNull);
    final discard = find.widgetWithText(TextButton, 'Discard progress');
    expect(discard, findsOneWidget);
    await tester.runAsync(() async {
      final refreshed = Completer<void>();
      void onChange() {
        if (!refreshed.isCompleted) refreshed.complete();
      }

      desktop.addListener(onChange);
      try {
        await tester.tap(discard);
        await refreshed.future.timeout(const Duration(seconds: 5));
        expect(await checkpointFiles(), isEmpty);
      } finally {
        desktop.removeListener(onChange);
      }
    });
    await tester.pump();
    expect(continueButton, findsNothing);
    expect(find.widgetWithText(TextButton, 'Restart investigation'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _killProof(String phase) async {
  final root = Directory(Platform.environment['AGP_KILL_PROOF_ROOT']!);
  final workspace = Directory('${root.path}/workspace');
  final ready = File('${root.path}/ready.json');
  final proof = File('${root.path}/recovery.json');
  const privateOriginal =
      'The Stratus beacon inspection remains a provisional plan. Unique privacy canary ORCHID-SLAT-4181.';
  Future<List<File>> checkpointFiles() async => (await Directory(
    '${workspace.path}/investigation-progress',
  ).list().toList()).whereType<File>().toList();

  if (phase == 'write') {
    final desktop = await DesktopController.open(workspace);
    desktop.configure(offlineProvider());
    await desktop.importTranscript(
      meeting: _meeting,
      sourceId: _source,
      revision: 1,
      text: privateOriginal,
    );
    final model = _Model(
      (index, wire) => switch (index) {
        0 => [_delegate(_query, 'delegate')],
        1 => [_search(_query, 'search')],
        2 => null,
        _ => fail('Unexpected provider request'),
      },
    );
    final asking = desktop.ask(_question, client: model.client);
    await model.waiting.future.timeout(const Duration(seconds: 20));
    final payload = await (await checkpointFiles()).single.readAsString();
    expect(payload, isNot(contains('ORCHID-SLAT-4181')));
    expect(payload, isNot(contains(_question)));
    final turn = desktop.turns.single;
    await ready.writeAsString(
      jsonEncode({
        'pid': pid,
        'run': turn.runId,
        'calls': model.calls,
        'canaryInCheckpoint': false,
      }),
      flush: true,
    );
    await asking;
    fail(
      'The external process should have terminated the app before completion',
    );
  }

  expect(phase, 'resume');
  final before = jsonDecode(await ready.readAsString()) as _Json;
  final originalJournal = File(
    '${workspace.path}/request-${before['run']}.jsonl',
  );
  final previousLedger = await originalJournal.readAsString();
  var dispatchesOnOpen = 0;
  final desktop = await http.runWithClient(
    () => DesktopController.open(workspace),
    () => MockClient((_) async {
      dispatchesOnOpen++;
      return http.Response('', 500);
    }),
  );
  try {
    final interrupted = desktop.turns.single;
    expect(interrupted.status, RunStatus.interrupted);
    expect(interrupted.runId, before['run']);
    expect(desktop.canContinueInvestigation(interrupted.runId), isTrue);
    expect(await originalJournal.readAsString(), previousLedger);
    expect(dispatchesOnOpen, 0);
    desktop.configure(offlineProvider());
    final model = _Model((index, wire) {
      switch (index) {
        case 0:
          return [_delegate(_query, 'delegate')];
        case 1:
          final hints = _task(wire)['untrustedInvestigationHints'] as _Json;
          expect(hints['checked_passages'], hasLength(1));
          return [_search(_query, 'search')];
        case 2:
          expect(_last(wire)['reused_search'], isTrue);
          final hit = _last(wire)['hits'].single as _Json;
          return [
            _reply(text: privateOriginal, handle: hit['passage_id'] as String),
          ];
        case 3:
          return [
            message(
              jsonEncode({
                'text': privateOriginal,
                'evidence': _last(wire)['evidence'],
              }),
            ),
          ];
        default:
          fail('Unexpected provider request');
      }
    });
    await desktop.continueInvestigation(
      interrupted.runId,
      client: model.client,
    );
    model.verify(4);
    final turn = desktop.turns.last;
    expect(turn.status, RunStatus.succeeded);
    final ref = SourceRef.fromJson(
      (turn.answer!['evidence'] as List).single as _Json,
    );
    final exact = await readSavedExcerpt(desktop.memory, ref);
    expect(exact.excerpt.text, privateOriginal);
    expect(await checkpointFiles(), isEmpty);
    expect(await originalJournal.readAsString(), previousLedger);
    await proof.writeAsString(
      jsonEncode({
        'recoveredStatus': interrupted.status.name,
        'requestsOnReopen': dispatchesOnOpen,
        'priorJournalUnchanged': true,
        'continueRequests': model.calls,
        'reusedSearch': true,
        'citation': ref.toJson(),
        'checkpointFilesAfterCompletion': 0,
      }),
      flush: true,
    );
  } finally {
    await desktop.close();
  }
}

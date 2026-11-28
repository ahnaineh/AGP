import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart' show AgpApp;
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_integration_test.dart' show call, message, offlineProvider;

const question = 'Was the NQ-42 spare assigned, and who owns the checklist?';
const transcript =
    'NQ-42 remains an unassigned calibration spare. '
    'Rina owns the readiness checklist. Site access is pending.';

typedef Json = Map<String, dynamic>;

List<Json> input(http.Request request) =>
    (jsonDecode(request.body)['input'] as List).cast<Json>();

List<Json> results(List<Json> input) => [
  for (final entry in input)
    if (entry['type'] == 'function_call_output')
      jsonDecode(entry['output'] as String) as Json,
];

http.Response reply(List<Object?> output, {int tokens = 10}) => http.Response(
  jsonEncode({
    'model': 'explicit-model-id',
    'status': 'completed',
    'output': output,
    'usage': {
      'input_tokens': tokens - 1,
      'output_tokens': 1,
      'total_tokens': tokens,
      'input_tokens_details': {'cached_tokens': tokens - 1},
      'output_tokens_details': {'reasoning_tokens': 1},
    },
  }),
  200,
);

http.Response answer(String text, List<Object?> evidence) => reply([
  message(jsonEncode({'text': text, 'evidence': evidence})),
]);

Future<void> seed(DesktopController desktop) async {
  await desktop.importTranscript(
    meeting: Meeting(
      id: 'synthetic-spares',
      title: 'Calibration and readiness',
      startedAt: DateTime.utc(2031),
      timezone: 'UTC',
    ),
    sourceId: 'synthetic-spares-original',
    revision: 1,
    text: transcript,
  );
}

Future<String> nextCheckIn(DesktopController desktop) {
  final gate = Completer<String>();
  void listener() {
    final turn = desktop.turns.lastOrNull;
    if (turn != null && desktop.isInvestigationCheckIn(turn.runId)) {
      desktop.removeListener(listener);
      gate.complete(turn.runId);
    }
  }

  desktop.addListener(listener);
  listener();
  return gate.future;
}

void main() {
  late Directory directory;
  late DesktopController desktop;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-model-led-');
    desktop = await DesktopController.open(directory);
    desktop.configure(offlineProvider());
    await seed(desktop);
  });
  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  test(
    'Desktop crosses old caps with repeated proactive and reactive compaction',
    () async {
      var calls = 0, childSearches = 0, failedRequests = 0, snapshots = 0;
      final delegationCount = 6;
      final childRoundLimit = 111;
      var delegations = 0, childAssessments = 0, writerAssessments = 0;
      String? handle;
      Json? source;
      var forceOverflow = true;
      var expectSmaller = false;
      var rejectedBytes = 0;
      Object? scriptedError;
      final client = MockClient((request) async {
        try {
          calls++;
          final messages = input(request);
          final observed = results(messages);
          final isChild = messages.any(
            (item) =>
                item['role'] == 'user' &&
                (item['content'] as String).contains('"originalQuestion"'),
          );
          if (request.body.contains('untrustedInvestigationRecord')) {
            snapshots++;
          }
          final isAssessment = request.body.contains(
            'Assess the material already available',
          );
          if (isAssessment) {
            expect(jsonDecode(request.body)['tools'], isEmpty);
            if (isChild) {
              childAssessments++;
              if (delegations == 1 && childSearches < childRoundLimit) {
                return reply([
                  message(
                    jsonEncode({
                      'investigate':
                          'The next checklist context may identify the owner.',
                    }),
                  ),
                ]);
              }
            } else {
              writerAssessments++;
              final excerpts = (observed.last['excerpts'] as List).cast<Json>();
              expect(excerpts.any((excerpt) => excerpt['parts'] is List), isTrue);
              if (delegations < delegationCount) {
                return reply([
                  message(
                    jsonEncode({
                      'investigate': 'Find the separate readiness detail for the next checklist.',
                    }),
                  ),
                ]);
              }
            }
          }
          if (isChild) {
            for (final result in observed) {
              for (final hit in (result['hits'] as List? ?? []).cast<Json>()) {
                if ((hit['text'] as String).contains('NQ-42')) {
                  handle = hit['passage_id'] as String;
                  source = hit['source'] as Json;
                }
              }
            }
            if (forceOverflow && childSearches == 2) {
              forceOverflow = false;
              expectSmaller = true;
              rejectedBytes = request.bodyBytes.length;
              failedRequests++;
              return http.Response(
                '{"error":{"code":"context_length_exceeded"}}',
                400,
              );
            }
            if (expectSmaller) {
              expect(request.bodyBytes.length, lessThan(rejectedBytes));
              expect(request.body, contains('untrustedInvestigationRecord'));
              expect(request.body, contains('synthetic-spares-original'));
              expect(request.body, contains('start_utf16'));
              expect(request.body, contains('NQ-42 context'));
              expectSmaller = false;
            }
            if ((delegations == 1 && childSearches < childRoundLimit) ||
                handle == null) {
              final i = ++childSearches;
              return reply([
                call('agp_search_passages', {
                  'query': 'NQ-42 context $i',
                }, 'find-$i'),
              ]);
            }
            return answer(transcript, [handle]);
          }
          if (delegations < delegationCount) {
            final n = ++delegations;
            handle = null;
            return reply([
              call('memory_search', {
                'query': 'NQ-42 follow-up $n',
              }, 'delegate-$n'),
            ]);
          }
          return answer(transcript, [source]);
        } catch (error) {
          scriptedError = error;
          rethrow;
        }
      });
      await desktop.ask(question, client: client);
      final id = desktop.turns.single.runId;
      expect(scriptedError, isNull);
      expect(desktop.turns.single.runId, id);
      expect(
        desktop.turns.single.status.name,
        'succeeded',
        reason: desktop.turns.single.reason,
      );
      final saved = desktop.turns.single.answer!;
      expect(saved['modelCalls'], calls);
      expect(saved['toolCalls'], childRoundLimit + 2 * delegationCount - 1);
      expect(saved['internalOperations'], greaterThan(100));
      expect(saved['contextCompactions'], greaterThan(2));
      expect(snapshots, greaterThan(2));
      expect(failedRequests, 1);
      expect(childAssessments, greaterThan(0));
      expect(writerAssessments, delegationCount);
      expect((await desktop.chat.attempts(id)), hasLength(1));
      final evidence = SourceRef.fromJson(
        (saved['evidence'] as List).single as Json,
      );
      expect(
        (await readSavedExcerpt(desktop.memory, evidence)).excerpt.text,
        transcript,
      );
      await desktop.close();
      desktop = await DesktopController.open(directory);
      expect(desktop.turns.single.runId, id);
      expect(
        (await readSavedExcerpt(desktop.memory, evidence)).excerpt.text,
        transcript,
      );
      // Aggregate wire and admission counts, with synthetic content kept out.
      stdout.writeln(
        jsonEncode({
          'test': 'ran_past_old_caps',
          'calls': calls,
          'child_searches': childSearches,
          'delegations': delegations,
          'tools': saved['toolCalls'],
          'internal_operations': saved['internalOperations'],
          'compactions': saved['contextCompactions'],
          'overflow_responses': failedRequests,
          'exact_reopened': 1,
        }),
      );
    },
  );

  test('writer can cite opened context omitted from the shortlist', () async {
    const role = 'Rina owns the dispatch checklist for the two field units.';
    await desktop.importTranscript(
      meeting: Meeting(
        id: 'dispatch',
        title: 'Dispatch readiness',
        startedAt: DateTime.utc(2031, 1, 2),
        timezone: 'UTC',
      ),
      sourceId: 'dispatch-original',
      revision: 1,
      text: role,
    );
    const note = 'I checked the unsigned copy of the dispatch checklist.';
    desktop.notes.addUser(
      'dispatch',
      'dispatch-note',
      note,
      passage: SourceRef(
        sourceId: 'dispatch-original',
        revision: 1,
        startUtf16: 0,
        endUtf16: role.length,
      ),
    );

    var calls = 0;
    final client = MockClient((request) async {
      final outputs = results(input(request));
      switch (++calls) {
        case 1:
          return reply([call('memory_search', {'query': question}, 'delegate')]);
        case 2:
          return reply([
            call('agp_search_passages', {'query': 'NQ-42 spare'}, 'spare'),
            call('agp_search_passages', {
              'query': 'dispatch',
              'meeting_id': 'dispatch',
            }, 'dispatch'),
          ]);
        case 3:
          final spare = (outputs.first['hits'] as List).first as Json;
          final dispatch = (outputs.last['hits'] as List).single as Json;
          expect(dispatch['text'], role);
          expect(
            (dispatch['untrusted_related_notes'] as List).single['text'],
            note,
          );
          // The investigator saw both originals and picked only the first.
          return answer('', [spare['passage_id']]);
        case 4:
          expect(
            (outputs.single['untrusted_related_notes'] as List<dynamic>)
                .single['text'],
            note,
          );
          final excerpts = (outputs.single['excerpts'] as List).cast<Json>();
          final offers = (excerpts.last['parts'] as List<dynamic>)
              .whereType<List<dynamic>>();
          final roleOffer = offers.singleWhere((part) => part[1] == role);
          return reply([
            message(jsonEncode({
              'claims': [
                {'kind': 'paraphrase', 'evidence': [roleOffer[0]]},
              ],
              'gaps': ['assignee'],
            })),
          ]);
        default:
          throw StateError('Unexpected extra provider request');
      }
    });
    addTearDown(client.close);

    await desktop.ask(question, client: client);
    final turn = desktop.turns.single;
    expect(turn.status.name, 'succeeded', reason: turn.reason);
    expect(calls, 4);
    final saved = turn.answer!;
    expect(saved['text'], contains(role));
    expect(saved['text'], contains('who owns the requested item'));
    final ref = SourceRef.fromJson((saved['evidence'] as List).single as Json);
    expect(ref.sourceId, 'dispatch-original');
    expect((await readSavedExcerpt(desktop.memory, ref)).excerpt.text, role);
  });

  test('writer recalls compacted originals without a new child', () async {
    var children = 0, requests = 0, overflow = 0;
    Json? originalHandoff;
    final client = MockClient((request) async {
      requests++;
      final messages = input(request);
      final outputs = results(messages);
      final child = messages.any(
        (entry) =>
            entry['role'] == 'user' &&
            (entry['content'] as String).contains('"originalQuestion"'),
      );
      if (child) {
        children++;
        if (outputs.isEmpty) {
          return reply([
            call('agp_search_passages', {'query': 'NQ-42'}, 'original'),
          ]);
        }
        final hit = (outputs.last['hits'] as List).single as Json;
        return reply([
          message(jsonEncode({'evidence': [hit['passage_id']]})),
        ]);
      }
      if (requests == 1) {
        return reply([call('memory_search', {'query': question}, 'delegate')]);
      }
      if (outputs.lastOrNull?['reused_handoff'] == true) {
        expect(outputs.last['excerpts'], originalHandoff!['excerpts']);
        expect(outputs.last['statements'], originalHandoff!['statements']);
        return answer(transcript, outputs.last['evidence'] as List);
      }
      originalHandoff ??= outputs.lastOrNull;
      if ((outputs.lastOrNull?['excerpts'] as List?)?.isNotEmpty == true) {
        expect(++overflow, lessThan(4));
        return http.Response(
          '{"error":{"code":"context_length_exceeded"}}',
          400,
        );
      }
      return reply([call('memory_search', {'query': question}, 'recall')]);
    });
    addTearDown(client.close);
    await desktop.ask(question, client: client);
    final turn = desktop.turns.single;
    expect(turn.status.name, 'succeeded', reason: turn.reason);
    expect(children, 2);
    expect(overflow, greaterThan(0));
    final ref = SourceRef.fromJson((turn.answer!['evidence'] as List).single as Json);
    expect((await readSavedExcerpt(desktop.memory, ref)).excerpt.text, transcript);
  });

  test('checks total at threshold and after overshoot, without counting subsets twice', () async {
    var requests = 0;
    final client = MockClient((request) async {
      switch (++requests) {
        case 1:
          return reply([
            call('memory_search', {'query': 'NQ-42 checklist'}, 'child'),
          ], tokens: 99999);
        case 2:
          // Cached input and reasoning are subsets of normalized totals.
          return http.Response(
            jsonEncode({
              'model': 'explicit-model-id',
              'status': 'completed',
              'output': [
                call('agp_search_passages', {'query': 'NQ-42'}, 'original'),
              ],
              'usage': {
                'input_tokens': 1,
                'output_tokens': 0,
                'input_tokens_details': {'cached_tokens': 1},
              },
            }),
            200,
          );
        case 3:
          final hit = (results(input(request)).last['hits'] as List).first;
          return reply([
            message(
              jsonEncode({
                'text': transcript,
                'evidence': [hit['passage_id']],
              }),
            ),
          ], tokens: 100005);
        default:
          final proof = results(input(request)).last['evidence'] as List;
          return answer(transcript, proof);
      }
    });
    final firstCheckIn = nextCheckIn(desktop);
    final send = desktop.ask(question, client: client);
    final id = await firstCheckIn;
    expect(requests, 2);
    final first = desktop.investigationCheckInUsage(id)!;
    expect(first.total, 100000);
    expect(first.estimated, 0);
    final secondCheckIn = Completer<void>();
    void listener() {
      if (requests == 3 && desktop.isInvestigationCheckIn(id)) {
        desktop.removeListener(listener);
        secondCheckIn.complete();
      }
    }

    desktop.addListener(listener);
    await Future.wait([
      desktop.continueInvestigation(id),
      desktop.continueInvestigation(id),
    ]);
    await secondCheckIn.future;
    final second = desktop.investigationCheckInUsage(id)!;
    expect(second.threshold, 200000);
    expect(second.metered, 200005);
    await desktop.continueInvestigation(id);
    await send;
    expect(requests, 4);
    expect(desktop.turns.single.runId, id);
    expect(desktop.turns.single.status.name, 'succeeded');
    final tokens = desktop.turns.single.answer!['investigationTokens'] as Json;
    expect(tokens['threshold'], 300005);
    expect(tokens['metered'], 200015);
    expect((await desktop.chat.attempts(id)), hasLength(1));
  });

  test(
    'estimated usage survives reopen, and Stop prevents another dispatch',
    () async {
      desktop.investigationTokenStep = 5;
      var requests = 0;
      final client = MockClient((request) async {
        if (++requests == 1) {
          return http.Response(
            jsonEncode({
              'model': 'explicit-model-id',
              'status': 'completed',
              'output': [
                call('memory_search', {'query': 'NQ-42 checklist'}, 'child'),
              ],
            }),
            200,
          );
        }
        return reply([
          call('memory_search', {'query': 'NQ-42 checklist'}, 'child'),
        ]);
      });
      final checkIn = nextCheckIn(desktop);
      final send = desktop.ask(question, client: client);
      final id = await checkIn;
      expect(requests, 1);
      final estimated = desktop.investigationCheckInUsage(id)!;
      expect(estimated.metered, 0);
      expect(estimated.estimated, greaterThan(0));
      await desktop.close();
      await send;

      desktop = await DesktopController.open(directory);
      desktop.configure(offlineProvider());
      desktop.investigationTokenStep = 5;
      expect(desktop.turns.single.runId, id);
      expect(desktop.isInvestigationCheckIn(id), isTrue);
      expect(
        desktop.investigationCheckInUsage(id)!.estimated,
        estimated.estimated,
      );
      expect(requests, 1);
      final pausedAgain = Completer<void>();
      void listener() {
        if (requests == 2 && desktop.isInvestigationCheckIn(id)) {
          desktop.removeListener(listener);
          pausedAgain.complete();
        }
      }

      desktop.addListener(listener);
      final resume = desktop.continueInvestigation(id, client: client);
      await pausedAgain.future;
      final usage = desktop.investigationCheckInUsage(id)!;
      expect(usage.metered, 10);
      expect(usage.threshold, estimated.total + 5);
      expect(usage.estimated, estimated.estimated);
      await desktop.discardInvestigation(id);
      await resume;
      expect(requests, 2);
      expect(desktop.turns.single.status.name, 'cancelled');
      expect(desktop.isInvestigationCheckIn(id), isFalse);
      expect(desktop.canContinueInvestigation(id), isFalse);
      await desktop.close();
      desktop = await DesktopController.open(directory);
      expect(desktop.turns.single.runId, id);
      expect(desktop.isInvestigationCheckIn(id), isFalse);
    },
  );
  test('scripted Terra compacts, pauses before dispatch, and resumes with exact evidence', () async {
    const model = 'gpt-6.1-terra';
    desktop.configure(SessionProvider(LiveProvider.openai, model, 'scripted'));
    var requests = 0;
    var issuedTokens = 0;
    var observedCompactions = 0;
    var resumed = false;
    var resumedOriginals = 0;
    var childRequests = 0;
    var peakBytes = 0;
    final client = MockClient((request) async {
      expect(request.url.toString(), 'https://api.openai.com/v1/responses');
      final wire = jsonDecode(request.body) as Json;
      expect(wire['model'], model);
      expect(wire['store'], isFalse);
      requests++;
      final bytes = request.bodyBytes.length;
      if (bytes > peakBytes) peakBytes = bytes;
      final messages = input(request);
      final observations = results(messages);
      final payloads = [
        for (final item in messages)
          if (item['role'] == 'user' &&
              (item['content'] as String).startsWith('{'))
            jsonDecode(item['content'] as String) as Json,
      ];
      final compacted = payloads
          .where((value) => value.containsKey('untrustedInvestigationRecord'))
          .isNotEmpty;
      if (compacted) observedCompactions++;
      final child = payloads
          .where((value) => value.containsKey('originalQuestion'))
          .firstOrNull;
      final Map<String, Object?> result;
      if (child == null) {
        if (observations.isEmpty) {
          result = call('memory_search', {
            'query': 'NQ-42 checklist',
          }, 'delegate');
        } else {
          result = message(
            jsonEncode({
              'text': transcript,
              'evidence': observations.last['evidence'],
            }),
          );
        }
      } else if (!resumed && (wire['tools'] as List).isEmpty) {
        result = message(jsonEncode({
          'investigate': 'Check another readiness entry against the checklist.',
        }));
      } else if (!resumed) {
        final n = ++childRequests;
        result = call('agp_search_passages', {
          'query': 'NQ-42 context $n',
        }, 'find-$n');
      } else {
        final originals = child['untrustedResumedOriginals'] as List;
        resumedOriginals = originals.length;
        expect(originals.single['text'], transcript);
        result = message(
          jsonEncode({
            'text': transcript,
            'evidence': [originals.single['passage_id']],
          }),
        );
      }
      final inputTokens = (bytes / 12).round() + 200;
      final outputTokens = 170 + requests % 23;
      issuedTokens += inputTokens + outputTokens;
      return http.Response(
        jsonEncode({
          'model': model,
          'status': 'completed',
          'output': [result],
          'usage': {
            'input_tokens': inputTokens,
            'output_tokens': outputTokens,
            'total_tokens': inputTokens + outputTokens,
            'input_tokens_details': {'cached_tokens': 512},
            'output_tokens_details': {'reasoning_tokens': 96},
          },
        }),
        200,
      );
    });
    addTearDown(client.close);
    final paused = nextCheckIn(desktop);
    final send = desktop.ask(question, client: client);
    final id = await paused;
    final firstCount = requests;
    final atPause = issuedTokens;
    expect(observedCompactions, greaterThan(1));
    expect(atPause, greaterThanOrEqualTo(100000));
    expect(desktop.investigationCheckInUsage(id)!.metered, atPause);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(requests, firstCount);
    await desktop.close();
    await send;
    desktop = await DesktopController.open(directory);
    desktop.configure(SessionProvider(LiveProvider.openai, model, 'scripted'));
    expect(desktop.isInvestigationCheckIn(id), isTrue);
    expect(desktop.investigationCheckInUsage(id)!.total, atPause);
    expect(requests, firstCount);
    resumed = true;
    await desktop.continueInvestigation(id, client: client);
    final turn = desktop.turns.single;
    expect(turn.runId, id);
    expect(turn.status.name, 'succeeded', reason: turn.reason);
    final saved = turn.answer!;
    final tokens = saved['investigationTokens'] as Json;
    expect(tokens['metered'], issuedTokens);
    expect(tokens['threshold'], atPause + 100000);
    expect(tokens['estimated'], 0);
    expect(requests - firstCount, 3);
    expect((await desktop.chat.attempts(id)), hasLength(2));
    final ref = SourceRef.fromJson((saved['evidence'] as List).single as Json);
    expect(
      (await readSavedExcerpt(desktop.memory, ref)).excerpt.text,
      transcript,
    );
    stdout.writeln(
      jsonEncode({
        'test': 'scripted_terra_resume',
        'paid_requests': 0,
        'requests': requests,
        'requests_before_pause': firstCount,
        'requests_during_pause_and_reopen': 0,
        'requests_after_continue': requests - firstCount,
        'peak_wire_bytes': peakBytes,
        'tokens_at_pause': atPause,
        'tokens_on_completion': issuedTokens,
        'requests_with_compaction_record': observedCompactions,
        'resumed_originals': resumedOriginals,
        'exact_citations': 1,
        'visible_turns': 1,
        'attempts': 2,
      }),
    );
  });
  testWidgets(
    'check-in displays attributed usage and working Continue and Stop',
    (tester) async {
      final output = Platform.environment['AGP_CHECK_IN_SCREENSHOTS'];
      final boundary = GlobalKey();
      tester.view.physicalSize = const Size(1350, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      if (output != null) {
        await tester.runAsync(() async {
          for (final (family, path) in [
            ('Lato', 'assets/fonts/Lato-Regular.ttf'),
            (
              'MaterialIcons',
              'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
            ),
          ]) {
            final font = FontLoader(family)
              ..addFont(
                Future.value(File(path).readAsBytesSync().buffer.asByteData()),
              );
            await font.load().timeout(const Duration(seconds: 5));
          }
        });
      }
      Future<void> screenshot(String name) async {
        if (output == null) return;
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage();
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          await Directory(output).create(recursive: true);
          await File('$output/$name.png')
              .writeAsBytes(data.buffer.asUint8List());
          image.dispose();
        });
      }

      var calls = 0;
      final client = MockClient((request) async {
        switch (++calls) {
          case 1:
            return reply([
              call('memory_search', {'query': 'NQ-42 checklist'}, 'child'),
            ], tokens: 100000);
          case 2:
            return reply([
              call('agp_search_passages', {'query': 'NQ-42'}, 'original'),
            ]);
          case 3:
            final hit = (results(input(request)).last['hits'] as List).first;
            return answer(transcript, [hit['passage_id']]);
          default:
            return answer(
              transcript,
              results(input(request)).last['evidence'] as List,
            );
        }
      });
      addTearDown(client.close);
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: AgpApp(controller: desktop),
        ),
      );
      late Future<void> send;
      await tester.runAsync(() async {
        final paused = nextCheckIn(desktop);
        send = desktop.ask(question, client: client);
        await paused.timeout(const Duration(seconds: 5));
      });
      await tester.pump();
      expect(find.text('Still investigating. Continue?'), findsOneWidget);
      expect(find.text('100000 reported tokens'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Stop'), findsOneWidget);
      await screenshot('01-token-check-in');
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(TextButton, 'Continue'));
        await send.timeout(const Duration(seconds: 5));
      });
      await tester.pumpAndSettle();
      expect(find.text('Still investigating. Continue?'), findsNothing);
      expect(
        find.textContaining('Rina owns the readiness checklist'),
        findsAtLeastNWidgets(1),
      );
      expect(calls, 4);
      await screenshot('02-token-check-in-completed');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

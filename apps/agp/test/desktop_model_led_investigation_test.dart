import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_memory/agp_memory.dart';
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
      var delegations = 0;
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
          if (request.body.contains('untrustedInvestigationRecord'))
            snapshots++;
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
}

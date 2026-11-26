import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../tool/fixtures/meeting_overview.dart';

void main() {
  for (final provider in [LiveProvider.openai, LiveProvider.gemini]) {
    for (final count in [13, 25]) {
      test(
        '${provider.name} overview progresses through $count meetings',
        () async {
          final dir = await Directory.systemTemp.createTemp(
            'agp-overview-test-',
          );
          addTearDown(() => dir.delete(recursive: true));
          var controller = await DesktopController.open(dir);
          addTearDown(() => controller.close());
          final originals = await seedOverview(controller, count: count);
          final fixture = OverviewFixture(provider);
          addTearDown(fixture.client.close);
          void configure() => controller.configure(
            SessionProvider(provider, 'scripted', 'OFFLINE-ONLY'),
          );
          configure();
          final progress = <int>{};
          controller.addListener(() {
            if (controller.overviewProgress case final value?) {
              progress.add(value.visited);
            }
          });

          await controller.ask(overviewQuestion, client: fixture.client);
          final first = controller.turns.single;
          expect(first.status, RunStatus.succeeded, reason: first.reason);
          expect(first.answer!['modelCalls'], count == 13 ? 6 : 8);
          expect(first.answer!['toolCalls'], 0);
          expect(progress, {
            0,
            3,
            6,
            9,
            12,
            if (count == 13) 13 else ...[15, 18, 21],
          });
          expect(
            first.answer!['text'],
            contains(count == 13 ? 'visited 13 of 13' : 'visited 21 of 25'),
          );
          expect(controller.pendingOverview?.visited, count == 13 ? null : 21);
          final beforeRestart = fixture.requests;
          await controller.close();
          controller = await DesktopController.open(dir);
          configure();
          expect(fixture.requests, beforeRestart);
          expect(controller.pendingOverview?.visited, count == 13 ? null : 21);
          if (count > 13) {
            await controller.ask(
              'Please continue the overview.',
              client: fixture.client,
            );
            expect(fixture.requests - beforeRestart, 3);
            expect(fixture.batches.skip(7), [
              [22, 23, 24],
              [25],
            ]);
          }
          final turn = controller.turns.last;
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          expect(turn.answer!['text'], contains('visited $count of $count'));
          expect(turn.answer!['text'], contains(olderDecision));
          expect(controller.pendingOverview, isNull);
          final refs = (turn.answer!['evidence'] as List)
              .map((item) => SourceRef.fromJson(item as Map<String, dynamic>))
              .toList();
          expect(refs, hasLength(10));
          expect(refs.first.sourceId, 'overview-source-0');
          expect(
            fixture.batches.expand((batch) => batch),
            List.generate(count, (i) => i + 1),
          );
          for (final ref in refs) {
            final current = await controller.memory.readCitedPassage(ref);
            expect(
              current?.text,
              originals[ref.sourceId]!.substring(
                ref.startUtf16!,
                ref.endUtf16!,
              ),
            );
          }
        },
      );
    }

    for (final deadline in [false, true]) {
      final interruption = deadline ? 'deadline' : 'cancellation';
      test(
        '${provider.name} resumes after $interruption from last completed batch',
        () async {
          final dir = await Directory.systemTemp.createTemp(
            'agp-interrupted-overview-',
          );
          addTearDown(() => dir.delete(recursive: true));
          var controller = await DesktopController.open(dir);
          addTearDown(() => controller.close());
          await seedOverview(controller);
          void configure() => controller.configure(
            SessionProvider(provider, 'scripted', 'OFFLINE-ONLY'),
          );
          configure();
          final started = Completer<void>();
          final blocked = Completer<void>();
          final fixture = OverviewFixture(
            provider,
            beforeBatch: (numbers) async {
              if (numbers.first == 4) {
                started.complete();
                await blocked.future;
              }
            },
          );
          addTearDown(fixture.client.close);
          try {
            if (deadline) {
              controller.investigationTimeout = const Duration(seconds: 1);
            }
            final pending = controller.ask(
              overviewQuestion,
              client: fixture.client,
            );
            await started.future.timeout(const Duration(seconds: 5));
            expect(controller.overviewProgress?.visited, 3);
            if (!deadline) controller.cancel();
            await pending.timeout(const Duration(seconds: 5));
            expect(
              controller.turns.single.status,
              deadline ? RunStatus.failed : RunStatus.cancelled,
            );
            expect(
              controller.turns.single.reason,
              deadline ? 'deadline' : 'cancelled',
            );
          } finally {
            blocked.complete();
          }
          expect(fixture.requests, 2);
          await controller.close();
          controller = await DesktopController.open(dir);
          expect(controller.pendingOverview?.visited, 3);
          expect(fixture.requests, 2);
          configure();
          final resumed = OverviewFixture(provider);
          addTearDown(resumed.client.close);
          await controller.ask('Continue the overview', client: resumed.client);
          expect(resumed.batches, [
            [4, 5, 6],
            [7, 8, 9],
            [10, 11, 12],
            [13],
          ]);
          expect(resumed.requests, 5);
          final turn = controller.turns.last;
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          expect(turn.answer!['text'], contains(olderDecision));
          expect(turn.answer!['text'], contains('visited 13 of 13'));
        },
      );
    }

    test(
      '${provider.name} traverses the archive and resumes with current originals',
      () async {
        const alternate =
            'Quels sont les faits marquants sur la totalité de nos réunions, même les plus anciennes ?';
        const old = 'The committee approved the cobalt permit for 18 sites.';
        const corrected =
            'The committee approved the silver permit for 12 sites.';
        const newest = 'The delivery pilot still needs legal approval.';
        const accountOnly = 'Internal account phrasing must stay local.';
        final dir = await Directory.systemTemp.createTemp(
          'agp-archive-overview-',
        );
        addTearDown(() => dir.delete(recursive: true));
        var controller = await DesktopController.open(dir);
        addTearDown(() => controller.close());
        void configure() => controller.configure(
          SessionProvider(provider, 'scripted', 'OFFLINE-ONLY'),
        );
        configure();
        Meeting meeting(int i) => Meeting(
          id: 'meeting-$i',
          title: 'Meeting $i',
          startedAt: DateTime.utc(2026, 10, i + 1),
          timezone: 'UTC',
        );
        String transcript(String decision) =>
            '${'Routine status discussion. 🎙️\n' * 150}'
            '$decision\n'
            '${'Routine status discussion. 🎙️\n' * 280}';
        Future<void> importOldest(String decision, int revision) =>
            controller.importTranscript(
              meeting: meeting(0),
              sourceId: 'source-0',
              revision: revision,
              text: transcript(decision),
              reason: revision == 1
                  ? 'Synthetic fixture'
                  : 'Corrected permit and site count',
            );
        await importOldest(old, 1);
        for (var i = 1; i < 6; i++) {
          await controller.importTranscript(
            meeting: meeting(i),
            sourceId: 'source-$i',
            revision: 1,
            text: i == 5 ? newest : 'Routine status discussion.',
            reason: 'Synthetic fixture',
          );
        }
        final noAccount = await controller.memory.archiveOverviewBatch(3);
        expect(
          noAccount.meetings.last.passages.any((p) => p.text.contains(old)),
          isFalse,
        );

        var calls = 0;
        final batches = <List<int>>[];
        var permittedDecision = old;
        var allowOldestLead = true;
        var oldestExcluded = false;
        var issueCoverageRoute = true;
        Map<String, Object?> pick(String text, Object? ref) => {
          'text': text,
          'evidence': [ref],
        };
        final client = MockClient((request) async {
          calls++;
          final wire = jsonDecode(request.body) as Map<String, dynamic>;
          expect(utf8.encode(request.body).length, lessThan(60000));
          final openAi = provider == LiveProvider.openai;
          final last =
              (wire[openAi ? 'input' : 'contents'] as List).last
                  as Map<String, dynamic>;
          final text =
              (openAi
                      ? last['content']
                      : ((last['parts'] as List).single as Map)['text'])
                  as String;
          if (issueCoverageRoute) {
            issueCoverageRoute = false;
            expect(
              text == alternate
                  ? text
                  : (jsonDecode(text) as Map)['currentQuestion'],
              alternate,
            );
            expect(request.body, contains('any language'));
            return reply(provider, {
              'type': 'function_call',
              'status': 'completed',
              'name': 'memory_search',
              'call_id': 'whole-archive',
              'arguments': jsonEncode({
                'query': alternate,
                'coverage': 'all_meetings',
              }),
            });
          }
          expect(wire['tools'] ?? const <Object?>[], isEmpty);
          final task = jsonDecode(text) as Map<String, dynamic>;
          if (task['sources'] case final List<Object?> sources) {
            expect(sources, hasLength(1));
            expect(
              (sources.single as Map)['text'],
              contains(permittedDecision),
            );
            return reply(
              provider,
              message({
                'blocks': [
                  {
                    'id': 'permit',
                    'heading': 'Permit approval',
                    'body': '$permittedDecision $accountOnly',
                    'sources': [1],
                  },
                ],
              }),
            );
          }
          expect(request.body, isNot(contains(accountOnly)));
          expect(request.body, isNot(contains('meetingOverviewCheckpoint')));
          if (permittedDecision == corrected) {
            expect(request.body, isNot(contains(old)));
          }
          if (oldestExcluded) {
            expect(request.body, isNot(contains(corrected)));
            expect(request.body, isNot(contains('source-0')));
          }
          expect(task['originalQuestion'], alternate);
          if (task['untrustedMeetingExcerpts']
              case final List<Object?> untyped) {
            final samples = untyped.cast<Map<String, dynamic>>();
            final numbers = samples
                .map((sample) => sample['meeting_number'] as int)
                .toSet()
                .toList();
            expect(
              numbers,
              hasLength(oldestExcluded && numbers.contains(5) ? 2 : 3),
            );
            batches.add(numbers);
            final points = <Map<String, Object?>>[];
            for (final highlight in [permittedDecision, newest]) {
              final found = samples
                  .where((s) => (s['text'] as String).contains(highlight))
                  .firstOrNull;
              if (found == null) continue;
              if (highlight == permittedDecision) {
                expect(allowOldestLead, isTrue);
                expect(found['meeting_number'], 6);
                expect(found['via_account'], isTrue);
              }
              points.add(pick(highlight, found['passage_id']));
            }
            if (numbers.contains(6)) {
              expect(
                points.any((point) => point['text'] == permittedDecision),
                allowOldestLead,
              );
            }
            return reply(provider, message({'points': points}));
          }
          final candidates = (task['untrustedCandidates'] as List)
              .cast<Map<String, dynamic>>();
          expect(
            jsonEncode({'untrustedCandidates': candidates}).length,
            lessThanOrEqualTo(8000),
          );
          for (final candidate in candidates) {
            expect(candidate['original_excerpt'], contains(candidate['text']));
          }
          return reply(
            provider,
            message({
              'points': candidates.map((candidate) => candidate['id']).toList(),
            }),
          );
        });
        addTearDown(client.close);
        Future<void> synthesize() async {
          await controller.selectMeeting(meeting(0));
          final result = await controller.synthesizeMeeting(
            meeting(0).id,
            client: client,
          );
          expect(result.status, 'committed', reason: result.reason);
        }

        Future<Map<String, dynamic>> ask(
          String input,
          int expectedCalls,
        ) async {
          final before = calls;
          await controller.ask(input, client: client);
          final turn = controller.turns.last;
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          expect(calls - before, expectedCalls);
          final answer = turn.answer!;
          expect(answer['modelCalls'], expectedCalls);
          expect(
            (answer['internalOperations'] as int) +
                (answer['toolCalls'] as int),
            lessThanOrEqualTo(100),
          );
          return answer;
        }

        Future<void> reopen() async {
          await controller.close();
          controller = await DesktopController.open(dir);
          configure();
        }

        Future<void> verifyOldest(
          Map<String, dynamic> answer,
          int revision,
          String decision,
        ) async {
          final refs = (answer['evidence'] as List).map(
            (ref) => SourceRef.fromJson(ref as Map<String, dynamic>),
          );
          final ref = refs.singleWhere((r) => r.sourceId == 'source-0');
          expect(ref.revision, revision);
          expect(ref.startUtf16, greaterThan(3000));
          expect(ref.endUtf16, lessThan(6000));
          final opened = await controller.memory.readCitedPassage(ref);
          expect(
            opened?.text,
            transcript(decision).substring(ref.startUtf16!, ref.endUtf16!),
          );
          expect(opened?.text, contains(decision));
        }

        issueCoverageRoute = false;
        await synthesize();
        issueCoverageRoute = true;
        final first = await ask(alternate, 4);
        expect(first['text'], contains('visited 6 of 6'));
        expect(first['text'], contains('1 visited meeting had partial'));
        expect(first['text'], contains(newest));
        expect(first['text'], contains(old));
        await verifyOldest(first, 1, old);
        await reopen();
        expect(
          (await ask('Continue the overview', 0))['text'],
          contains('already complete'),
        );

        await importOldest(corrected, 2);
        permittedDecision = corrected;
        allowOldestLead = false;
        final restarted = await ask('Continue the overview', 3);
        expect(restarted['text'], contains('archive changed'));
        expect(restarted['text'], contains('visited 6 of 6'));
        expect(restarted['text'], isNot(contains(corrected)));
        expect(restarted['text'], isNot(contains(old)));
        await synthesize();
        allowOldestLead = true;
        final revised = await ask('Continue the overview', 3);
        expect(revised['text'], contains(corrected));
        expect(revised['text'], isNot(contains(old)));
        await verifyOldest(revised, 2, corrected);
        await controller.memory.excludeSource(
          'source-0',
          operationId: 'exclude-oldest',
        );
        oldestExcluded = true;
        final afterExclusion = await ask('Continue the overview', 3);
        expect(afterExclusion['text'], contains('visited 5 of 5'));
        expect(afterExclusion['text'], isNot(contains(corrected)));
        expect(afterExclusion['evidence'], hasLength(1));

        expect(batches, [
          [1, 2, 3],
          [4, 5, 6],
          [1, 2, 3],
          [4, 5, 6],
          [1, 2, 3],
          [4, 5, 6],
          [1, 2, 3],
          [4, 5],
        ]);
      },
    );
  }
}

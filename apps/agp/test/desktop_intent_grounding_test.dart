import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart' show call, message, offlineProvider;
import 'desktop_model_led_investigation_test.dart' show input, reply, results;
import 'support/personal_memory_fixture.dart';

void main() {
  late Directory directory;
  late DesktopController desktop;

  Future<void> open({bool personal = false}) async {
    desktop = await DesktopController.open(directory);
    desktop.configure(
      personal
          ? SessionProvider(LiveProvider.openai, model, secret)
          : offlineProvider(),
    );
    if (personal) desktop.setPersonalMemoryEnabled(true);
  }

  Future<void> mount(WidgetTester tester, {bool personal = false}) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('agp-scope-review-');
      await open(personal: personal);
    });
    addTearDown(() async {
      await desktop.close();
      await directory.delete(recursive: true);
    });
    await tester.pumpWidget(AgpApp(controller: desktop));
  }

  Future<void> restart(WidgetTester tester, {bool personal = false}) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await desktop.close();
      await open(personal: personal);
    });
    await tester.pumpWidget(AgpApp(controller: desktop));
  }

  Future<void> send(
    WidgetTester tester,
    String question,
    http.Client client, {
    RunStatus status = RunStatus.succeeded,
  }) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Ask a question or follow up'),
      question,
    );
    await tester.pump();
    await tester.runAsync(() async {
      final complete = Completer<void>();
      void changed() {
        if (!desktop.busy &&
            desktop.turns.lastOrNull?.question == question &&
            !complete.isCompleted) {
          complete.complete();
        }
      }

      desktop.addListener(changed);
      try {
        await http.runWithClient(() async {
          await tester.tap(find.text('Send'));
          await complete.future.timeout(const Duration(seconds: 25));
        }, () => client);
      } finally {
        desktop.removeListener(changed);
        client.close();
      }
    });
    await tester.pump();
    expect(
      desktop.turns.last.status,
      status,
      reason: desktop.turns.last.reason,
    );
  }

  Future<Map<String, dynamic>> archive(
    WidgetTester tester,
    String question,
    String search,
    Map<String, String> sources,
    List<String> choices, {
    Map<String, Object?>? record,
    String? anchor,
    String? extraMeeting,
    required List<String> expectedQuotes,
    required List<String> expectedText,
    List<String> excluded = const [],
  }) async {
    await tester.runAsync(() async {
      desktop.configure(offlineProvider());
      for (final (index, entry) in sources.entries.indexed) {
        await desktop.importTranscript(
          meeting: Meeting(
            id: entry.key,
            title: entry.key,
            startedAt: DateTime.utc(2033, 1, index + 1),
            timezone: 'UTC',
          ),
          sourceId: entry.key,
          revision: 1,
          text: entry.value,
        );
      }
    });
    var requests = 0;
    var bytes = 0;
    await send(
      tester,
      question,
      MockClient((request) async {
        bytes += request.bodyBytes.length;
        final output = results(input(request));
        switch (++requests) {
          case 1:
            return reply([
              call('memory_search', {
                'query': search,
                'record': ?record,
              }, 'archive'),
            ]);
          case 2:
            return reply([
              call('agp_search_passages', {
                'query': search,
                'meeting_id': ?anchor,
              }, 'original'),
              if (extraMeeting != null)
                call('agp_search_passages', {
                  'query': search,
                  'meeting_id': extraMeeting,
                }, 'other'),
            ]);
          case 3:
            final results = extraMeeting == null
                ? [output.last]
                : output.skip(output.length - 2);
            final ids = <Object?>[
              for (final result in results)
                for (final hit in (result['hits'] as List).take(
                  extraMeeting == null && anchor == null ? 2 : 1,
                ))
                  hit['passage_id'],
            ];
            return reply([
              message(
                jsonEncode({'evidence': ids, 'open_questions': <String>[]}),
              ),
            ]);
          case 4:
            final handoff = readWriterHandoff(output.last);
            final statements = (handoff['statements'] as List)
                .cast<Map<String, dynamic>>();
            stdout.writeln(
              'OFFERED ${statements.map((s) => s['text']).toList()}',
            );
            final ids = [
              for (final choice in choices)
                statements.singleWhere(
                  (row) => (row['text'] as String).contains(choice),
                )['id'],
            ];
            stdout.writeln('SELECTED ${choices.join(' / ')}');
            stdout.writeln('BINDING ${output.last['record_request']}');
            return reply([
              message(
                jsonEncode({
                  'claims': [
                    {'kind': 'report', 'evidence': ids},
                  ],
                  'gaps': <String>[],
                }),
              ),
            ]);
        }
        throw StateError('Unexpected request');
      }),
    );
    final turn = desktop.turns.last;
    if (turn.status != RunStatus.succeeded) {
      stdout.writeln(
        '${choices.join(' / ')}: $requests requests, $bytes UTF-8 bytes, ${turn.reason}',
      );
    }
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    final answer = turn.answer!;
    final refs = (answer['evidence'] as List)
        .cast<Map<String, dynamic>>()
        .map(SourceRef.fromJson)
        .toList();
    stdout.writeln(
      '${choices.join(' / ')}: $requests requests, $bytes UTF-8 bytes, '
      '${answer['toolCalls']} tools, ${answer['internalOperations']} operations, '
      '${refs.map((ref) => ref.sourceId).join(', ')}',
    );
    expect(requests, 4);
    // The matched PR41 reviewer requests were about 34 KB with the same
    // request count. Leave room for provider tool metadata and typed fields.
    expect(bytes, lessThan(38000));

    stdout.writeln('VISIBLE ${answer['text']}');
    await tester.pumpAndSettle();
    expect(find.text(answer['text'] as String), findsOneWidget);
    await restart(tester);
    expect(desktop.turns.last.answer?['text'], answer['text']);
    for (final ref in refs) {
      final saved = (await tester.runAsync(
        () => readSavedExcerpt(desktop.memory, ref),
      ))!;
      expect(
        saved.excerpt.text,
        sources[ref.sourceId]!.substring(ref.startUtf16!, ref.endUtf16!),
      );
      expect(ref.revision, 1);
      stdout.writeln(
        'REOPEN ${ref.sourceId} ${ref.startUtf16}..${ref.endUtf16} ${saved.excerpt.text}',
      );
    }
    for (final expected in expectedText) {
      expect(answer['text'], contains(expected));
    }
    for (final value in excluded) {
      expect(answer['text'], isNot(contains(value)));
    }
    expect(
      refs.map(
        (r) => sources[r.sourceId]!.substring(r.startUtf16!, r.endUtf16!),
      ),
      unorderedEquals(expectedQuotes),
    );
    return answer;
  }

  const time = 'The Larch courier briefing starts at 08:23.';
  const originalRoom = 'The Larch courier briefing was booked in Room Linen.';
  const move =
      'The Larch courier briefing has moved from Room Linen to Room Flax.';
  const decoy = 'The Larch radio briefing starts at 11:29.';
  const conflict = 'The Larch courier briefing starts at 08:53.';
  const arrive = 'The Larch courier briefing arrives at 07:51.';
  const sources = {'booking': '$time $originalRoom', 'change': move};
  const event = 'Larch courier briefing';

  for (final question in [
    'At what time does the Larch courier briefing start?',
    'When am I meant to be there for the Larch courier briefing?',
    'The Larch courier briefing is on my list. Give me its kickoff time.',
  ]) {
    for (final choice in ['08:23', '11:29']) {
      testWidgets('$question / writer selects $choice', (tester) async {
        await mount(tester);
        await archive(
          tester,
          question,
          event,
          {'booking': time, 'decoy': decoy},
          [choice],
          anchor: 'booking',
          extraMeeting: 'decoy',
          record: {
            'event': event,
            'fields': {'time': 'operative'},
          },
          expectedQuotes: [if (choice == '08:23') time],
          expectedText: [choice == '08:23' ? '08:23' : 'couldn’t verify'],
          excluded: ['11:29', if (choice == '11:29') '08:23'],
        );
      });
    }
  }

  for (final question in [
    'For the Larch courier briefing, where and when am I supposed to be, and who signed off on it?',
    'Which room and start time are in force for the Larch courier briefing? Who authorized it?',
  ]) {
    for (final choice in ['has moved', 'was booked']) {
      testWidgets('$question / writer selects $choice', (tester) async {
        await mount(tester);
        await archive(
          tester,
          question,
          event,
          sources,
          ['08:23', choice],
          anchor: 'booking',
          extraMeeting: 'change',
          record: {
            'event': event,
            'fields': {
              'location': 'operative',
              'time': 'operative',
              'approver': 'operative',
            },
          },
          expectedQuotes: [time, move],
          expectedText: ['08:23', 'Room Flax', 'approval'],
        );
      });
    }
  }

  testWidgets('historical request selects the superseded booking', (
    tester,
  ) async {
    await mount(tester);
    await archive(
      tester,
      'Before the relocation, which room had been assigned to the Larch courier briefing?',
      event,
      sources,
      ['was booked'],
      anchor: 'booking',
      extraMeeting: 'change',
      record: {
        'event': event,
        'fields': {'location': 'historical'},
      },
      expectedQuotes: [originalRoom],
      expectedText: ['Room Linen'],
      excluded: ['Room Flax'],
    );
  });

  testWidgets('explicit start excludes a different action for the same name', (
    tester,
  ) async {
    await mount(tester);
    await archive(
      tester,
      'At what time does the Larch courier briefing start?',
      event,
      {'booking': time, 'arrival': arrive},
      ['07:51'],
      anchor: 'booking',
      extraMeeting: 'arrival',
      record: {
        'event': event,
        'fields': {'time': 'operative'},
      },
      expectedQuotes: [],
      expectedText: ['couldn’t verify'],
      excluded: ['07:51', '08:23', 'disagree'],
    );
  });

  testWidgets('ambiguous event proposal must not shorten two distinct events', (
    tester,
  ) async {
    await mount(tester);
    await archive(
      tester,
      'When does the Larch radio briefing start, compared with the Larch courier briefing?',
      'Larch briefing',
      {'booking': time, 'decoy': decoy},
      ['08:23'],
      anchor: 'booking',
      extraMeeting: 'decoy',
      record: {
        'event': 'Larch briefing',
        'fields': {'time': 'operative'},
      },
      expectedQuotes: [],
      expectedText: ['couldn’t verify'],
      excluded: ['08:23', '11:29'],
    );
  });

  for (final choice in ['08:23', '08:53', '11:29']) {
    testWidgets('disagreement / writer selects $choice', (tester) async {
      await mount(tester);
      await archive(
        tester,
        'When is the Larch courier briefing, and who approved it?',
        event,
        {'booking': '$time $decoy', 'alternate': conflict},
        [choice],
        anchor: 'booking',
        extraMeeting: 'alternate',
        record: {
          'event': event,
          'fields': {'time': 'operative', 'approver': 'operative'},
        },
        expectedQuotes: [time, conflict],
        expectedText: ['disagree', '08:23', '08:53', 'approval'],
        excluded: ['11:29'],
      );
    });
  }

  testWidgets(
    'personal resolver sees an adjacent slot before seeing any values',
    (tester) async {
      await mount(tester, personal: true);
      Future<void> teach(String scope, String value, {int? replaces}) async {
        final q = replaces == null
            ? 'For $scope, I use $value.'
            : 'Correction: for $scope, I now prefer $value.';
        await send(
          tester,
          q,
          scripted(LiveProvider.openai, [
            (_, _) => noAnswerEvidence,
            (_, _) => proposals([
              claim(
                q,
                label: scope,
                title: 'format',
                key: 'format',
                statement: 'The user uses $value for $scope.',
                replaces: replaces?.toString(),
              ),
            ]),
          ]),
        );
      }

      await teach('Wren', 'cotton labels');
      await teach('Larch', 'slate disks');
      final old = desktop.personalMemory.entries().singleWhere(
        (e) => e.label == 'Larch',
      );
      await teach('Larch', 'paper loops', replaces: old.id);

      const explicit = 'Which format do I prefer for Larch?';
      const values = ['slate disks', 'paper loops', 'cotton labels'];
      Future<void> anchor() async {
        await send(
          tester,
          explicit,
          scripted(LiveProvider.openai, [
            (payload, _) {
              expect(payload, contains('paper loops'));
              expect(payload, isNot(contains('slate disks')));
              return noAnswerEvidence;
            },
          ]),
        );
      }

      Future<void> resolve(
        String question,
        String relation,
        String? expected,
      ) async {
        var requests = 0;
        await send(
          tester,
          question,
          MockClient((request) async {
            requests++;
            if (requests == 1) {
              for (final value in values) {
                expect(request.body, isNot(contains(value)), reason: question);
              }
              expect(
                request.body,
                contains('personal_recall'),
                reason: question,
              );
              return personalReply([
                call('personal_recall', {'relation': relation}, 'recall'),
              ]);
            }
            expect(requests, 2);
            for (final value in values) {
              expect(
                request.body,
                value == expected ? contains(value) : isNot(contains(value)),
                reason: question,
              );
            }
            return personalReply([
              message(
                jsonEncode({
                  'text': expected ?? 'No recall.',
                  'evidence': <String>[],
                }),
              ),
            ]);
          }),
        );
        expect(requests, 2);
        expect(
          desktop.turns.last.answer!['text'],
          expected ?? 'Which project or topic is this preference for?',
        );
      }

      for (final (previous, current) in [
        (
          'What had I settled on before changing my mind?',
          'Which one do I go with these days?',
        ),
        (
          'Could you remind me what my pick was before I switched?',
          'What am I sticking with at present?',
        ),
      ]) {
        await anchor();
        await restart(tester, personal: true);
        await resolve(previous, 'previous', 'slate disks');
        await resolve(current, 'current', 'paper loops');
      }
      await resolve('Which one do I go with these days?', 'unresolved', null);
      await anchor();
      await send(
        tester,
        'And what am I sticking with for Wren these days?',
        scripted(LiveProvider.openai, [
          (payload, wire) {
            expect(wire, isNot(contains('personal_recall')));
            expect(wire, isNot(contains('paper loops')));
            return noAnswerEvidence;
          },
          (_, _) => proposals(),
        ]),
      );
      await anchor();
      final current = desktop.personalMemory.entries().singleWhere(
        (e) => e.label == 'Larch' && e.status.name == 'current',
      );
      desktop.forgetPersonalMemory(current.id);
      await restart(tester, personal: true);
      await send(
        tester,
        'Which one do I go with these days?',
        scripted(LiveProvider.openai, [
          (_, wire) {
            for (final value in values) {
              expect(wire, isNot(contains(value)));
            }
            expect(wire, isNot(contains('personal_recall')));
            return noAnswerEvidence;
          },
          (_, _) => proposals(),
        ]),
      );
    },
  );
}

http.Response personalReply(List<Object?> output) => http.Response(
  jsonEncode({'model': model, 'status': 'completed', 'output': output}),
  200,
);

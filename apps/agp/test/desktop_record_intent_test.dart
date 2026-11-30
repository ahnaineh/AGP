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
    String wireFormat = 'claims',
    String? anchor,
    String? extraMeeting,
    required Set<String> expectedSources,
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
            final selection = wireFormat == 'refs'
                ? [
                    for (final id in ids)
                      (handoff['excerpts'] as List)[statements.singleWhere(
                            (row) => row['id'] == id,
                          )['excerpt_index']
                          as int]['source'],
                  ]
                : ids;
            return reply([
              message(
                jsonEncode(
                  wireFormat != 'claims'
                      ? {
                          'text':
                              'A draft must not decide which value to publish.',
                          'evidence': selection,
                        }
                      : {
                          'claims': [
                            {'kind': 'report', 'evidence': ids},
                          ],
                          'gaps': <String>[],
                        },
                ),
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
    expect(refs.map((ref) => ref.sourceId).toSet(), expectedSources);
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
      if (ref.sourceId == 'mixed') {
        expect(saved.excerpt.text, 'The Sable crew muster starts at 04:25.');
      }
      stdout.writeln(
        'REOPEN ${ref.sourceId} ${ref.startUtf16}..${ref.endUtf16} ${saved.excerpt.text}',
      );
    }
    return answer;
  }

  for (final question in [
    'Give me the bell time for the Sable crew muster.',
    'By what hour are they due at the Sable crew muster?',
  ]) {
    for (final decoy in [false, true]) {
      testWidgets('mixed original $question (decoy=$decoy)', (tester) async {
        await mount(tester);
        final answer = await archive(
          tester,
          question,
          'Sable crew',
          {
            'mixed':
                'The Sable crew muster starts at 04:25. '
                'The Sable crew supper begins at 19:35.',
          },
          [decoy ? '19:35' : '04:25'],
          record: {
            'event': 'Sable crew muster',
            'fields': {'time': 'operative'},
          },
          expectedSources: decoy ? {} : {'mixed'},
        );
        expect(answer['text'], isNot(contains('19:35')));
        expect(answer['text'], contains(decoy ? 'requested time' : '04:25'));
      });
    }
  }

  for (final question in [
    'For Osprey handoff, give the live venue, hour and whose nod made it official.',
    'I need the Osprey handoff coordinates, bell time and sign-off person.',
  ]) {
    for (final selection in [
      'Room Flint',
      'Room Slate',
      'Room Slate / Daria',
    ]) {
      testWidgets('current decision $question ($selection)', (tester) async {
        await mount(tester);
        final moved = selection.contains('Slate');
        final approved = selection.contains('Daria');
        final answer = await archive(
          tester,
          question,
          'Osprey handoff',
          {
            'old': 'Osprey handoff uses Room Flint at 07:45.',
            'new':
                'Osprey handoff will meet in Room Slate instead of Room Flint. '
                'Daria authorized Osprey handoff.',
          },
          {
            '07:45',
            if (moved) 'instead of' else 'uses Room Flint',
            if (approved) 'Daria',
          }.toList(),
          anchor: 'old',
          extraMeeting: 'new',
          record: {
            'event': 'Osprey handoff',
            'fields': {
              'location': 'operative',
              'time': 'operative',
              'approver': 'operative',
            },
          },
          expectedSources: {'old', if (moved) 'new'},
        );
        expect(answer['text'], contains('07:45'));
        expect(answer['text'], isNot(contains('Room Flint')));
        expect(
          answer['text'],
          contains(moved ? 'Room Slate' : 'requested location'),
        );
        expect(
          answer['text'],
          contains(approved ? 'Daria' : 'who gave approval'),
        );
      });
    }
  }

  for (final format in ['claims', 'ids', 'refs']) {
    testWidgets('legacy ordinary duty vs picnic ($format)', (tester) async {
      await mount(tester);
      final answer = await archive(
        tester,
        'What time should the Petrel team report for duty?',
        'Petrel team',
        {
          'duty': 'The Petrel team reports for duty at 05:35.',
          'picnic': 'The Petrel team picnic starts at 12:55.',
        },
        ['12:55'],
        wireFormat: format,
        anchor: 'duty',
        extraMeeting: 'picnic',
        expectedSources: {},
      );
      expect(answer['text'], contains('requested time'));
      expect(answer['text'], isNot(contains('12:55')));
    });
  }

  testWidgets('structured event may not be substituted by a child query', (
    tester,
  ) async {
    await mount(tester);
    final answer = await archive(
      tester,
      'What time should the Loon team report for duty?',
      'Loon team',
      {
        'duty': 'The Loon team reports for duty at 03:35.',
        'picnic': 'The Loon team picnic starts at 11:55.',
      },
      ['11:55'],
      anchor: 'duty',
      extraMeeting: 'picnic',
      record: {
        'event': 'Loon team picnic',
        'fields': {'time': 'operative'},
      },
      expectedSources: {},
    );
    expect(answer['text'], isNot(contains('11:55')));
  });

  testWidgets('one actor can have independent scheduled actions', (
    tester,
  ) async {
    await mount(tester);
    final answer = await archive(
      tester,
      'What time should the Kite crew report for duty?',
      'Kite crew',
      {
        'record':
            'The Kite crew meets at 13:15. The Kite crew checks in at 04:45.',
      },
      ['13:15', '04:45'],
      expectedSources: {'record'},
    );
    expect(answer['text'], 'The recorded time is 04:45.');
  });

  for (final selection in ['Room Elm', 'Room Fir']) {
    testWidgets('previous location requires historical evidence ($selection)', (
      tester,
    ) async {
      await mount(tester);
      final historical = selection == 'Room Elm';
      final answer = await archive(
        tester,
        'Give me the venue from before the Wren induction change.',
        'Wren induction',
        {
          'earlier': 'Wren induction was first booked into Room Elm.',
          'later': 'Wren induction will meet in Room Fir instead of Room Elm.',
        },
        [historical ? 'first booked' : 'instead of'],
        anchor: 'earlier',
        extraMeeting: 'later',
        record: {
          'event': 'Wren induction',
          'fields': {'location': 'historical'},
        },
        expectedSources: historical ? {'earlier'} : {},
      );
      expect(
        answer['text'],
        contains(historical ? 'Room Elm' : 'requested location'),
      );
      expect(answer['text'], isNot(contains('Room Fir')));
    });
  }

  testWidgets('conflicting time accounts preserve other supported fields', (
    tester,
  ) async {
    await mount(tester);
    final answer = await archive(
      tester,
      'Give me the Heron roll call hour and sign-off person.',
      'Heron roll call',
      {
        'record':
            'Heron roll call begins at 03:10. Heron roll call starts at 03:50. '
            'Lina authorized Heron roll call.',
      },
      ['03:10', 'Lina'],
      record: {
        'event': 'Heron roll call',
        'fields': {'time': 'operative', 'approver': 'operative'},
      },
      expectedSources: {'record'},
    );
    expect(answer['text'], contains('Lina'));
    expect(answer['text'], contains('disagree about the requested time'));
    expect(
      answer['text'],
      contains('One records 03:10 and another records 03:50'),
    );
    final refs = (answer['evidence'] as List).cast<Map<String, dynamic>>();
    expect(refs, hasLength(3));
  });

  testWidgets('a separately named facet cannot inherit the offered event', (
    tester,
  ) async {
    await mount(tester);
    final answer = await archive(
      tester,
      'Where is ash ferry now, and when does elm ferry depart?',
      'Ash ferry',
      {'ash': 'Ash ferry uses Quay Topaz. Ash ferry departs at 10:05.'},
      ['Quay Topaz', '10:05'],
      anchor: 'ash',
      record: {
        'event': 'Ash ferry',
        'fields': {'location': 'operative', 'time': 'operative'},
      },
      expectedSources: {'ash'},
    );
    expect(answer['text'], contains('Quay Topaz'));
    expect(answer['text'], contains('couldn’t verify the requested time'));
    expect(answer['text'], isNot(contains('10:05')));
    expect(answer['evidence'], hasLength(1));
  });

  testWidgets('adjacent preference history survives restart and stays scoped', (
    tester,
  ) async {
    await mount(tester, personal: true);
    Future<void> teach(
      String scope,
      String value, {
      int? replaces,
      String key = 'format',
    }) async {
      final q = replaces == null
          ? 'For $scope, I use $value.'
          : 'Correction: for $scope, I now prefer $value as the $key.';
      await send(
        tester,
        q,
        scripted(LiveProvider.openai, [
          (_, _) => noAnswerEvidence,
          (_, _) => proposals([
            claim(
              q,
              label: scope,
              title: key,
              key: key,
              statement: 'The user prefers $value for $scope.',
              replaces: replaces?.toString(),
            ),
          ]),
        ]),
      );
      expect(desktop.personalMemoryError, isNull);
    }

    Future<void> ask(
      String q,
      String? expected, {
      bool history = false,
      int? expectedRequests,
      bool clarify = false,
    }) async {
      List<Map<String, dynamic>> rows = const [];
      var writerRequest = '';
      var requests = 0;
      await send(
        tester,
        q,
        scripted(LiveProvider.openai, [
          (payload, wire) {
            requests++;
            writerRequest = wire;
            rows =
                (jsonDecode(payload)['untrustedPersonalMemory'] as List?)
                    ?.cast<Map<String, dynamic>>() ??
                const [];
            return jsonEncode({
              'text': rows.isEmpty ? 'No recall.' : rows.first['statement'],
              'evidence': <String>[],
            });
          },
          (_, _) {
            requests++;
            return proposals();
          },
        ]),
      );
      for (final value in [
        'metal tags',
        'silk ribbons',
        'paper loops',
        'enameled pins',
        'ceramic hooks',
      ]) {
        if (value != expected) {
          expect(writerRequest, isNot(contains(value)), reason: q);
        }
      }
      if (expected == null) {
        expect(rows, isEmpty, reason: q);
      } else {
        expect(rows.single['statement'], contains(expected), reason: q);
        expect(rows.single['status'], history ? 'corrected' : null, reason: q);
      }
      final answer = desktop.turns.last.answer!['text'] as String;
      expect(
        answer,
        contains(
          clarify
              ? 'Which project or topic is this preference for?'
              : expected ?? 'No recall.',
        ),
        reason: q,
      );
      expect(find.text(answer).last, findsOneWidget);
      if (expectedRequests != null) {
        expect(requests, expectedRequests, reason: q);
      }
      stdout.writeln('RECALL $q => $answer ($requests requests)');
    }

    // Create an identically labelled slot in a second notebook.
    final another = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('intent-other-'),
    ))!;
    final mainDirectory = directory;
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await desktop.close();
      directory = another;
      await open(personal: true);
    });
    addTearDown(() => another.delete(recursive: true));
    await tester.pumpWidget(AgpApp(controller: desktop));
    await teach('Ibis', 'silk ribbons');
    directory = mainDirectory;
    await restart(tester, personal: true);

    await teach('Swift', 'metal tags');
    await teach('Ibis', 'paper loops');
    final oldId = desktop.personalMemory
        .entries()
        .singleWhere((entry) => entry.label == 'Ibis')
        .id;
    await teach('Ibis', 'enameled pins', replaces: oldId);
    const explicit = 'Which format do I prefer for Ibis?';
    for (final pair in [
      (
        'Remind me what my choice was before that.',
        'And which one am I using today?',
      ),
      (
        'Can you tell me what I used before the switch?',
        'So what is my current choice?',
      ),
    ]) {
      await ask(explicit, 'enameled pins');
      await restart(tester, personal: true);
      await ask(pair.$1, 'paper loops', history: true, expectedRequests: 1);
      await ask(pair.$2, 'enameled pins', expectedRequests: 1);
    }
    await ask(
      'And which one am I using today for Bluejay?',
      null,
      clarify: true,
      expectedRequests: 0,
    );
    await ask('Remind me what my choice was before that.', null);
    await ask(explicit, 'enameled pins');
    final currentId = desktop.personalMemory
        .entries()
        .singleWhere(
          (entry) => entry.label == 'Ibis' && entry.status.name == 'current',
        )
        .id;
    desktop.forgetPersonalMemory(currentId);
    await restart(tester, personal: true);
    await ask(
      'Remind me what my choice was before that.',
      null,
      clarify: true,
      expectedRequests: 0,
    );
    await ask('And which one am I using today?', null);

    await teach('Shrike', 'metal tags');
    await teach('Shrike', 'ceramic hooks');
    expect(
      desktop.personalMemory.entries().any(
        (entry) => entry.label == 'Shrike' && entry.status.name == 'conflict',
      ),
      isTrue,
    );
    await ask('Which format do I prefer for Shrike?', null);
    await restart(tester, personal: true);
    await ask('Remind me what my choice was before that.', null);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart' show call, message, offlineProvider;
import 'desktop_model_led_investigation_test.dart' show input, reply, results;
import 'support/personal_memory_fixture.dart';

void main() {
  late Directory directory;
  late DesktopController desktop;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('grounded-release-');
    desktop = await DesktopController.open(directory);
  });
  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  Future<void> reopen() async {
    await desktop.close();
    desktop = await DesktopController.open(directory);
  }

  Future<Map<String, dynamic>> archive(
    String question,
    String search,
    Map<String, String> sources,
    List<String> choices, {
    String wireFormat = 'claims',
    String? anchor,
    String? extraMeeting,
    required Set<String> expectedSources,
  }) async {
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
    var requests = 0;
    var bytes = 0;
    await desktop.ask(
      question,
      client: MockClient((request) async {
        bytes += request.bodyBytes.length;
        final output = results(input(request));
        switch (++requests) {
          case 1:
            return reply([
              call('memory_search', {'query': search}, 'archive'),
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
    expect(refs.map((ref) => ref.sourceId).toSet(), expectedSources);
    await reopen();
    expect(desktop.turns.last.answer?['text'], answer['text']);
    for (final ref in refs) {
      final saved = await readSavedExcerpt(desktop.memory, ref);
      expect(
        saved.excerpt.text,
        sources[ref.sourceId]!.substring(ref.startUtf16!, ref.endUtf16!),
      );
      expect(ref.revision, 1);
    }
    return answer;
  }

  for (final wireFormat in ['claims', 'ids', 'refs']) {
    for (final decoy in [false, true]) {
      test('ordinary lookup format=$wireFormat decoy=$decoy', () async {
        final result = await archive(
          'What quantity was agreed for Lark dispatch, and who countersigned?',
          'Lark',
          {
            'demo': 'Lark demo agreed to 63 units.',
            'dispatch': 'For Lark dispatch, 36 units were authorized.',
          },
          [decoy ? '63 units' : '36 units'],
          expectedSources: decoy ? {} : {'dispatch'},
          wireFormat: wireFormat,
        );
        expect(result['text'], isNot(contains('63 units')));
        expect(result['text'], contains('who countersigned'));
        expect(
          result['text'],
          decoy ? isNot(contains('36 units')) : contains('36 units'),
        );
      });
    }
  }

  for (final selection in ['Pier West', 'Pier North', 'Pier East']) {
    test('Kestrel selects $selection on the same packet', () async {
      final result = await archive(
        'Where and when is Kestrel dispatch now, what is its capacity, and who supervises it?',
        'Kestrel dispatch',
        {
          'original': 'Kestrel dispatch uses Pier North at 06:40. Capacity is 12 cartons.',
          'transfer': 'Transfer to Pier West confirmed for Kestrel dispatch.',
          'proposal': 'Pier East was considered for Kestrel dispatch. The proposal was rejected.',
          'exhibit': 'Kestrel exhibit uses Pier South.',
        },
        {selection, '06:40', '12 cartons'}.toList(),
        anchor: 'original',
        expectedSources: {'original', if (selection == 'Pier West') 'transfer'},
      );
      final text = result['text'];
      expect(text, contains('06:40'));
      expect(text, contains('12 cartons'));
      expect(text, contains('who supervises it'));
      expect(text, isNot(contains('Pier East')));
      expect(text, isNot(contains('Pier North')));
      expect(
        text,
        selection == 'Pier West'
            ? contains('Pier West')
            : contains('the requested location'),
      );
    });
  }

  for (final selection in [
    'Berth Indigo',
    'Berth Amber was initially',
    'Berth Coral',
  ]) {
    test('passive and aliased assignment, choice $selection', () async {
      final result = await archive(
        "Which berth is NF Cargo using now, when does it leave, how much can it carry, and who's in charge?",
        'Night Freight',
        {
          'anchor': 'For Night Freight, Berth Amber was initially assigned. Departure is 07:25. Its limit is 17 crates.',
          'ratified': 'Night Freight is also called NF Cargo. Berth Indigo was ratified for NF Cargo in lieu of Berth Amber.',
          'declined':
              'For NF Cargo, Berth Coral was floated. It was voted down.',
          'preview':
              'Night Freight preview uses Berth Pearl. Capacity is 71 crates.',
        },
        [selection, '07:25', '17 crates'],
        anchor: 'anchor',
        expectedSources: {'anchor', 'ratified'},
      );
      final text = result['text'];
      expect(text, contains('07:25'));
      expect(text, contains('17 crates'));
      expect(text, contains('who supervises it'));
      expect(text, isNot(contains('Berth Coral')));
      expect(text, isNot(contains('Berth Pearl')));
      expect(
        text,
        selection == 'Berth Coral'
            ? isNot(contains('Berth Indigo'))
            : contains('Berth Indigo'),
      );
    });
  }

  test('a selected rejection answers an explicit history question', () async {
    final result = await archive(
      'Which berth was rejected for NF Cargo?',
      'NF Cargo',
      {
        'confirmed': 'Berth Indigo was ratified for NF Cargo.',
        'declined': 'For NF Cargo, Berth Coral was floated. It was voted down.',
      },
      ['It was voted down'],
      expectedSources: {'declined'},
    );
    expect(result['text'], contains('The option was rejected.'));
    expect(result['text'], contains('Berth Coral'));
    expect(result['text'], isNot(contains('Berth Indigo')));
  });

  test('a same-name preview cannot supply requested fields', () async {
    final result = await archive(
      'Where is Night Freight now, and what is its capacity?',
      'Night Freight',
      {
        'anchor': 'For Night Freight, Berth Amber was initially assigned. Departure is 07:25. Its limit is 17 crates.',
        'preview':
            'Night Freight preview uses Berth Pearl. Capacity is 71 crates.',
      },
      ['Berth Pearl', '71 crates'],
      anchor: 'anchor',
      extraMeeting: 'preview',
      expectedSources: {},
    );
    expect(result['text'], contains('the requested location'));
    expect(result['text'], contains('the requested capacity'));
    expect(result['text'], isNot(contains('Berth Pearl')));
    expect(result['text'], isNot(contains('Berth Amber')));
  });

  for (final (question, positive, falseFriend, time) in [
    (
      'At what time does the Juniper survey check in?',
      'Juniper survey checks in at 05:15.',
      'Juniper reception checks in at 08:40.',
      '05:15',
    ),
    (
      "What is Moss ferry's departure time?",
      "Moss ferry's departure time is 11:10.",
      "Moss ferry preview's departure time is 08:40.",
      '11:10',
    ),
    (
      'What is the start time for the Quartz shift?',
      'Quartz shift starts work at 13:50.',
      'Quartz shift confirmed at 08:40.',
      '13:50',
    ),
  ]) {
    for (final decoy in [false, true]) {
      test(
        'time binding ${decoy ? "false friend" : "positive"}: $question',
        () async {
          final result = await archive(
            question,
            question.contains('Juniper')
                ? 'Juniper'
                : question.contains('Moss')
                ? 'Moss'
                : 'Quartz',
            {'record': positive, 'other': falseFriend},
            [decoy ? '08:40' : time],
            anchor: 'record',
            extraMeeting: 'other',
            expectedSources: decoy ? {} : {'record'},
          );
          expect(result['text'], isNot(contains('08:40')));
          expect(
            result['text'],
            decoy
                ? contains('the requested time')
                : equals('The recorded time is $time.'),
          );
        },
      );
    }
  }

  for (final selected in ['Quay Cedar', 'Quay Birch', 'Quay Pine']) {
    test(
      'shift briefing retains independent facts when selecting $selected',
      () async {
        final result = await archive(
          'What does the oncoming shift need to know, and who approved it?',
          'Heron shift',
          {
            'start': 'Heron shift uses Quay Birch at 05:20.',
            'new':
                'Heron shift has relocated to Quay Cedar. '
                'Ada Lin gave the go-ahead for the Heron shift. '
                'Heron rehearsal uses Quay Pine.',
          },
          [selected, if (selected != 'Quay Birch') '05:20', 'Ada Lin'],
          anchor: 'start',
          extraMeeting: 'new',
          expectedSources: {'start', 'new'},
        );
        expect(result['text'], contains('05:20'));
        expect(result['text'], contains('Ada Lin'));
        expect(result['text'], isNot(contains('Quay Birch')));
        expect(result['text'], isNot(contains('Quay Pine')));
        expect(
          result['text'],
          contains(
            selected == 'Quay Cedar' ? 'Quay Cedar' : 'the current location',
          ),
        );
      },
    );
  }

  test(
    'a role-only briefing does not authorize a choice between shifts',
    () async {
      final result = await archive(
        'What should the incoming shift prepare for?',
        'shift',
        {
          'north': 'Orchid shift uses Quay Indigo at 16:10.',
          'south': 'Saffron shift uses Quay Silver at 18:20.',
        },
        ['16:10'],
        anchor: 'north',
        extraMeeting: 'south',
        expectedSources: {},
      );
      expect(result['text'], contains('the current location'));
      expect(result['text'], isNot(contains('16:10')));
      expect(result['text'], isNot(contains('Quay Indigo')));
    },
  );

  test(
    'unlinked conflicting confirmations cannot publish either location',
    () async {
      final result = await archive(
        "What is Meridian transfer's location?",
        'Meridian transfer',
        {
          'record':
              'Meridian transfer confirmed Quay Gold. '
              'Meridian transfer confirmed Quay Silver.',
        },
        ['Quay Gold', 'Quay Silver'],
        anchor: 'record',
        expectedSources: {'record'},
      );
      expect(result['text'], contains('the requested location'));
      expect(result['text'], contains('disagree'));
      expect(result['text'], contains('Quay Gold'));
      expect(result['text'], contains('Quay Silver'));
      expect(result['evidence'], hasLength(2));
    },
  );

  test(
    'a second named subject cannot inherit the first subject’s clock',
    () async {
      final result = await archive(
        'Where is Ash ferry now, and when does Elm ferry depart?',
        'ferry',
        {
          'ash': 'Ash ferry uses Quay Topaz at 10:05.',
          'elm': 'Elm ferry departs at 12:30.',
        },
        ['Quay Topaz'],
        anchor: 'ash',
        extraMeeting: 'elm',
        expectedSources: {'ash'},
      );
      expect(result['text'], contains('Quay Topaz'));
      expect(result['text'], contains('the requested time'));
      expect(result['text'], isNot(contains('10:05')));
      expect(result['text'], isNot(contains('12:30')));
    },
  );

  test('corrected private prior preference survives restart with only authorized recall', () async {
    void enable() {
      desktop.configure(SessionProvider(LiveProvider.openai, model, secret));
      desktop.setPersonalMemoryEnabled(true);
    }

    enable();
    Future<String> teach(String scope, String value, {int? replaces}) async {
      final question = replaces == null
          ? 'For $scope, I use a $value sleeve.'
          : 'Correction: for $scope, I now prefer a $value sleeve.';
      await desktop.ask(
        question,
        client: scripted(LiveProvider.openai, [
          (_, _) => noAnswerEvidence,
          (_, _) => proposals([
            claim(
              question,
              label: scope,
              title: 'Sleeve',
              key: 'sleeve',
              statement: 'The user prefers a $value sleeve for $scope.',
              replaces: replaces?.toString(),
            ),
          ]),
        ]),
      );
      expect(desktop.personalMemoryError, isNull);
      return desktop.turns.last.runId;
    }

    final other = await Directory.systemTemp.createTemp('other-notebook-');
    await desktop.close();
    desktop = await DesktopController.open(other);
    try {
      enable();
      await teach('Field Notes', 'silk');
    } finally {
      await desktop.close();
      await other.delete(recursive: true);
      desktop = await DesktopController.open(directory);
      enable();
    }

    await teach('Field Notes Archive', 'glass');
    final oldTurn = await teach('Field Notes', 'cedar');
    final oldId = desktop.personalMemory
        .entries()
        .singleWhere((entry) => entry.label == 'Field Notes')
        .id;
    await teach('Field Notes', 'canvas', replaces: oldId);
    await reopen();
    enable();
    const current = 'Which sleeve do I prefer for Field Notes?';
    const previous = 'Which sleeve had I preferred previously?';
    var requests = 0;
    var serializedBytes = 0;
    Script inspect(String? desired, {bool corrected = false}) =>
        (payload, wire) {
          requests++;
          serializedBytes += utf8.encode(wire).length;
          expect(wire, isNot(contains('glass sleeve')));
          expect(wire, isNot(contains('silk sleeve')));
          expect(wire, isNot(contains('I use a cedar sleeve')));
          expect(wire, isNot(contains('CANVAS_PRIVATE_ECHO')));
          final context = (jsonDecode(
            payload,
          ) as Map<String, dynamic>)['untrustedPersonalMemory'];
          if (desired == null) {
            expect(context, isNull);
            expect(wire, isNot(contains('cedar sleeve')));
            expect(wire, isNot(contains('canvas sleeve')));
          } else {
            final entry = (context as List).single;
            expect(entry['statement'], contains('$desired sleeve'));
            expect(entry['status'], corrected ? 'corrected' : isNull);
            expect(
              wire,
              isNot(
                contains(desired == 'cedar' ? 'canvas sleeve' : 'cedar sleeve'),
              ),
            );
          }
          return jsonEncode({
            'text': desired == 'canvas'
                ? 'CANVAS_PRIVATE_ECHO'
                : desired == 'cedar'
                ? 'You previously preferred a cedar sleeve.'
                : 'I have no applicable preference.',
            'evidence': <String>[],
          });
        };

    Future<void> askCurrent() async {
      await desktop.ask(
        current,
        client: scripted(LiveProvider.openai, [
          inspect('canvas'),
          (_, wire) {
            requests++;
            serializedBytes += utf8.encode(wire).length;
            expect(wire, isNot(contains('cedar sleeve')));
            expect(wire, isNot(contains('glass sleeve')));
            return proposals();
          },
        ]),
      );
      expect(desktop.turns.last.answer?['text'], 'CANVAS_PRIVATE_ECHO');
    }

    Future<void> askPrevious(
      String? desired, {
      String question = previous,
    }) async {
      await desktop.ask(
        question,
        client: scripted(LiveProvider.openai, [
          inspect(desired, corrected: desired != null),
        ]),
      );
      expect(
        desktop.turns.last.status,
        RunStatus.succeeded,
        reason: '$question: ${desktop.turns.last.reason}',
      );
    }

    await askCurrent();
    await reopen();
    enable();
    await askPrevious(
      'cedar',
      question: 'Which one did I used to like before the change?',
    );
    await reopen();
    enable();
    expect(
      desktop.turns.last.answer?['text'],
      'You previously preferred a cedar sleeve.',
    );

    await desktop.ask(
      'What do I prefer these days?',
      client: scripted(LiveProvider.openai, [inspect('canvas')]),
    );
    expect(desktop.turns.last.answer?['text'], 'CANVAS_PRIVATE_ECHO');

    await askPrevious(
      null,
      question:
          'Which sleeve had I preferred previously for Field Notes Archive?',
    );
    await askCurrent();
    await askPrevious(
      null,
      question:
          'What did I use before for another notebook, unlike Field Notes?',
    );

    await askCurrent();
    await askPrevious(null, question: 'Which monitor did I use before?');

    await askCurrent();
    await desktop.ask(
      'Which one?',
      client: scripted(LiveProvider.openai, [
        inspect(null),
        (_, wire) {
          requests++;
          serializedBytes += utf8.encode(wire).length;
          expect(wire, isNot(contains('CANVAS_PRIVATE_ECHO')));
          expect(wire, isNot(contains('cedar sleeve')));
          expect(wire, isNot(contains('canvas sleeve')));
          return proposals();
        },
      ]),
    );
    expect(desktop.turns.last.status, RunStatus.succeeded);

    await askCurrent();
    await reopen();
    desktop.configure(SessionProvider(LiveProvider.openai, model, secret));
    await askPrevious(null, question: 'What did I want before the update?');
    enable();
    await askCurrent();
    await desktop.retireTurnForMaintenance(oldTurn);
    await askPrevious(null);

    await askCurrent();
    final currentId = desktop.personalMemory
        .entries()
        .singleWhere((entry) => entry.label == 'Field Notes')
        .id;
    desktop.forgetPersonalMemory(currentId);
    await reopen();
    enable();
    await askPrevious(null, question: 'What did I want before the switch?');
    expect(requests, 21);
    stdout.writeln(
      'Personal recall: $requests requests, $serializedBytes UTF-8 bytes.',
    );
  });
}

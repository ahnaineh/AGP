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
import 'desktop_model_led_investigation_test.dart'
    show Json, input, reply, results;
import 'support/personal_memory_fixture.dart';

void main() {
  late Directory directory;
  late DesktopController desktop;

  Future<void> open() async {
    desktop = await DesktopController.open(directory);
    desktop.configure(offlineProvider());
  }

  Future<void> restart() async {
    await desktop.close();
    await open();
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-subject-binding-');
    await open();
  });

  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  Future<Json> archive(
    Map<String, String> records, {
    required String subject,
    required String question,
    required List<String> writerChoices,
    required Set<String> expectedCitations,
    List<String> requiredOffers = const [],
    List<String> excludedOffers = const [],
  }) async {
    var day = 0;
    for (final entry in records.entries) {
      await desktop.importTranscript(
        meeting: Meeting(
          id: entry.key,
          title: entry.key,
          startedAt: DateTime.utc(2033, 1, ++day),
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
        final outputs = results(input(request));
        switch (++requests) {
          case 1:
            return reply([
              call('memory_search', {'query': subject}, 'child'),
            ]);
          case 2:
            return reply([
              call('agp_search_passages', {
                'query': subject,
                'meeting_id': 'anchor',
              }, 'anchor'),
            ]);
          case 3:
            return reply([
              message(
                jsonEncode({
                  'evidence': [outputs.last['hits'].single['passage_id']],
                  'open_questions': <String>[],
                }),
              ),
            ]);
          case 4:
            final handoff = readWriterHandoff(outputs.last);
            final statements = (handoff['statements'] as List).cast<Json>();
            for (final phrase in requiredOffers) {
              expect(jsonEncode(statements), contains(phrase));
            }
            for (final phrase in excludedOffers) {
              expect(jsonEncode(statements), isNot(contains(phrase)));
            }
            final ids = [
              for (final phrase in writerChoices)
                statements.singleWhere(
                  (row) => (row['text'] as String).contains(phrase),
                )['id'],
            ];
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
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    final answer = turn.answer!;
    expect(requests, 4);
    expect(answer['toolCalls'], 2);
    final refs = (answer['evidence'] as List).cast<Json>().map(
      SourceRef.fromJson,
    );
    expect(refs.map((ref) => ref.sourceId).toSet(), expectedCitations);
    await restart();
    expect(desktop.turns.last.answer?['text'], answer['text']);
    for (final ref in refs) {
      final opened = await readSavedExcerpt(desktop.memory, ref);
      expect(
        opened.excerpt.text,
        records[ref.sourceId]!.substring(ref.startUtf16!, ref.endUtf16!),
      );
      expect(ref.revision, 1);
    }
    stdout.writeln(
      '$subject: $requests requests, ${answer['toolCalls']} tools, '
      '${answer['internalOperations']} operations, $bytes request bytes, '
      '${refs.length} reopened citations',
    );
    return answer;
  }

  test(
    'renamed alias correction survives stale and compound writer choices',
    () async {
      final answer = await archive(
        {
          'anchor':
              'The Redstone launch, also known as Cinder, departs '
              'from Berth 2 at 06:40.',
          'corrected':
              'Cinder relocated from Berth 2 to Berth 7. '
              'The schedule remains the same.',
          'banner':
              'The Redstone launch banner relocated to Berth 88. '
              'Imani owns the Redstone launch banner.',
        },
        subject: 'Redstone launch',
        question: 'Where and when is the Redstone launch now, and who owns it?',
        writerChoices: ['at 06:40', 'Imani owns'],
        requiredOffers: ['to Berth 7', 'Imani owns'],
        expectedCitations: {'anchor', 'corrected'},
      );
      expect(
        answer['text'],
        allOf([
          contains('to Berth 7'),
          contains('schedule remains the same'),
          contains('Previously recorded time: 06:40'),
          contains('also known as Cinder'),
          contains('who owns the requested item'),
          isNot(contains('departs from Berth 2')),
          isNot(contains('Berth 88')),
          isNot(contains('Imani')),
          isNot(contains('verify the requested time')),
        ]),
      );
    },
  );

  test(
    'qualified location, explicit blank role and a different kind of time',
    () async {
      final answer = await archive(
        {
          'anchor':
              'The Finch route will use Gate 5 only if the safety team '
              'clears it at 09:30; the owner field is blank.',
        },
        subject: 'Finch route',
        question: 'Where and when is the Finch route now, and who owns it?',
        writerChoices: ['Gate 5'],
        expectedCitations: {'anchor'},
      );
      expect(
        answer['text'],
        allOf(
          contains('Gate 5 only if'),
          contains('owner field is blank'),
          contains('the requested time'),
          contains('who owns the requested item'),
          isNot(contains('verify the requested location')),
        ),
      );
    },
  );

  for (final decoy in [false, true]) {
    test('Sable shuttle owner and location, decoy=$decoy', () async {
      final answer = await archive(
        {
          'anchor':
              'The Sable shuttle at Gate 3 belongs exclusively to Mireya. '
              'The Sable shuttle poster (also called Atlas) uses Gate 88.',
          'unrelated': 'Atlas moved to Gate 91.',
        },
        subject: 'Sable shuttle',
        question: 'Where and when is the Sable shuttle now, and who owns it?',
        writerChoices: [
          decoy ? 'poster (also called Atlas)' : 'belongs exclusively',
        ],
        excludedOffers: ['Gate 91'],
        expectedCitations: decoy ? {} : {'anchor'},
      );
      expect(
        answer['text'],
        allOf(
          decoy ? isNot(contains('Gate 3')) : contains('Gate 3'),
          decoy ? isNot(contains('Mireya')) : contains('Mireya'),
          contains('the requested time'),
          decoy
              ? contains('who owns the requested item')
              : isNot(contains('who owns the requested item')),
          isNot(contains('Gate 88')),
          isNot(contains('Gate 91')),
        ),
      );
    });
  }

  test('topic inflection correction and deletion constrain every outgoing context', () async {
    const provider = LiveProvider.openai;
    void configure() {
      desktop.configure(SessionProvider(provider, model, secret));
      desktop.setPersonalMemoryEnabled(true);
    }

    configure();
    Future<void> teach(
      String quote,
      String label,
      String scope,
      String value, {
      String? replaces,
    }) async {
      await desktop.ask(
        quote,
        client: scripted(provider, [
          (_, _) => noAnswerEvidence,
          (input, _) {
            if (replaces != null) {
              expect(
                (jsonDecode(input)['existing'] as List).single['id'],
                replaces,
              );
            }
            return proposals([
              claim(
                quote,
                label: label,
                scope: scope,
                key: 'diary-color',
                statement: 'User prefers $value covers for $label.',
                replaces: replaces,
              ),
            ]);
          },
        ]),
      );
      expect(desktop.personalMemoryError, isNull);
    }

    await teach(
      'For Junco, I prefer cobalt covers.',
      'Junco',
      'project',
      'cobalt',
    );
    await teach(
      'For Junco diaries, I prefer ochre covers.',
      'Junco diaries',
      'topic',
      'ochre',
    );
    final old = desktop.personalMemory.entries().singleWhere(
      (entry) => entry.label == 'Junco diaries',
    );
    await teach(
      'Correction: for Junco diary, I now prefer russet covers.',
      'Junco diaries',
      'topic',
      'russet',
      replaces: old.id.toString(),
    );

    Future<void> recall(String question, Set<String> labels) async {
      Set<String> labelSet(Object? rows) => {
        for (final row in (rows as List? ?? [])) row['label'] as String,
      };
      var requests = 0;
      void inspect(String wire) {
        requests++;
        expect(wire, isNot(contains('prefers ochre covers')));
        if (!labels.contains('Junco')) {
          expect(wire, isNot(contains('prefers cobalt covers')));
        }
        if (!labels.contains('Junco diaries')) {
          expect(wire, isNot(contains('prefers russet covers')));
        }
      }

      await desktop.ask(
        question,
        client: scripted(provider, [
          (input, wire) {
            inspect(wire);
            expect(
              labelSet(jsonDecode(input)['untrustedPersonalMemory']),
              labels,
            );
            return (
              name: 'memory_search',
              id: 'child',
              args: <String, Object?>{'query': 'Junco covers'},
            );
          },
          (_, wire) {
            inspect(wire);
            return (
              name: 'agp_search_personal_memory',
              id: 'read',
              args: <String, Object?>{'query': 'Junco covers'},
            );
          },
          (input, wire) {
            inspect(wire);
            expect(labelSet(jsonDecode(input)['personal_memory']), labels);
            return '{"text":"","evidence":[]}';
          },
          (input, wire) {
            inspect(wire);
            expect(
              labelSet(
                jsonDecode(input)['untrustedPersonalMemory'] ??
                    jsonDecode(input)['untrusted_personal_memory'],
              ),
              labels,
            );
            return noAnswerEvidence;
          },
          (input, wire) {
            inspect(wire);
            expect(labelSet(jsonDecode(input)['existing']), labels);
            return proposals();
          },
        ]),
      );
      expect(
        desktop.turns.last.status,
        RunStatus.succeeded,
        reason:
            '$question after $requests requests: ${desktop.turns.last.reason}',
      );
      expect(desktop.personalMemoryError, isNull);
      expect(requests, 5);
    }

    await restart();
    configure();
    await recall('What cover color do I prefer for Junco diary?', {
      'Junco diaries',
    });
    await recall(
      'Compare my preferences for covers for Junco and Junco diary.',
      {'Junco', 'Junco diaries'},
    );
    desktop.forgetPersonalMemory(
      desktop.personalMemory
          .entries()
          .singleWhere((entry) => entry.statement.contains('russet'))
          .id,
    );
    await restart();
    configure();
    await recall('What cover color do I prefer for Junco diary?', {});
    await recall('What cover color do I prefer for Junco?', {'Junco'});
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;

typedef _Json = Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late DesktopController desktop;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('property-publication-');
    desktop = await DesktopController.open(directory);
    desktop.configure(offlineProvider());
    desktop.setPersonalMemoryEnabled(false);
  });

  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  Future<void> import(Map<String, String> originals) async {
    for (final entry in originals.entries) {
      await desktop.importTranscript(
        meeting: Meeting(
          id: entry.key,
          title: entry.key,
          startedAt: DateTime.utc(2030),
          timezone: 'UTC',
        ),
        sourceId: entry.key,
        revision: 1,
        text: entry.value,
      );
    }
  }

  _Json lastResult(_Json wire) {
    final outputs = (wire['input'] as List).cast<_Json>().where(
      (item) => item['type'] == 'function_call_output',
    );
    return jsonDecode(outputs.last['output'] as String) as _Json;
  }

  for (final variant in ['all', 'partial', 'conflicting', 'qualified']) {
    test('independent property publication with $variant originals', () async {
      await import({
        'one':
            'Cinder Depot uses a blue latch. '
            'Cinder Depot has 11 backup batteries.',
        'two':
            'Summit Depot uses a green latch.'
            '${switch (variant) {
              'all' => ' Summit Depot has 19 backup batteries.',
              'qualified' => " Summit Depot's backup battery count is at least 19.",
              _ => '',
            }}',
        'decoy':
            'Valley Depot uses a red latch. '
            'Valley Depot has 47 backup batteries.',
        if (variant == 'conflicting')
          'dispute': 'Cinder Depot uses a yellow latch.',
      });
      var calls = 0;
      final client = MockClient((request) async {
        final wire = jsonDecode(request.body) as _Json;
        return openAiResponse(switch (calls++) {
          0 => call('memory_search', {'query': 'Depot latch battery'}, 'read'),
          1 => call('agp_search_passages', {
            'query': 'Depot',
            'limit': 5,
          }, 'search'),
          2 => message(
            jsonEncode({
              'evidence': [
                for (final hit in lastResult(wire)['hits'] as List)
                  (hit as _Json)['passage_id'],
              ],
            }),
          ),
          3 => message(
            jsonEncode({
              'claims': [
                for (final offer
                    in readWriterHandoff(lastResult(wire))['statements']
                        as List)
                  if ((offer as _Json)['text'] !=
                      'Cinder Depot uses a yellow latch.')
                    {
                      'kind': 'paraphrase',
                      'evidence': [offer['id']],
                    },
              ],
              'gaps': <String>[],
            }),
          ),
          _ => fail('Unexpected extra provider call'),
        });
      });
      addTearDown(client.close);
      await desktop.ask(
        'For each depot, report both its latch colour and its backup battery count. '
        'Include Cinder Depot and Summit Depot.',
        client: client,
        primeDecisionSearch: false,
      );
      final turn = desktop.turns.single;
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final answer = turn.answer!;
      final text = answer['text'] as String;
      expect(text, contains('blue latch'));
      expect(text, contains('green latch'));
      expect(text, contains('11 backup batteries'));
      expect(text, isNot(contains('Valley Depot')));
      expect(text, isNot(contains('47')));
      if (variant == 'all') {
        expect(text, contains('19 backup batteries'));
        expect(text, isNot(contains('verify')));
      } else {
        expect(text, contains('backup battery count for Summit Depot'));
      }
      if (variant == 'qualified') {
        expect(
          text,
          contains("Summit Depot's backup battery count is at least 19."),
        );
        expect(text, isNot(contains('Summit Depot has 19 backup batteries')));
      }
      if (variant == 'conflicting') {
        expect(
          text,
          contains('disagree about the latch colour for Cinder Depot'),
        );
        expect(text, contains('yellow latch'));
      }
      final refs = [
        for (final wire in (answer['evidence'] as List).cast<_Json>())
          SourceRef.fromJson(wire),
      ];
      expect(refs, hasLength(variant == 'partial' ? 3 : 4));
      await desktop.close();
      desktop = await DesktopController.open(directory);
      expect(desktop.turns.single.answer, answer);
      for (final ref in refs) {
        expect(
          text,
          contains((await readSavedExcerpt(desktop.memory, ref)).excerpt.text),
        );
      }
    });
  }

  for (final (question, originals, selection, record, gaps, expected) in [
    (
      'Where is the backup radio at Sable Pier?',
      {
        'pier':
            'Ada: The backup radio at Sable Pier is stored in locker seven.',
      },
      ['locker seven'],
      {
        'event': 'backup radio',
        'fields': {'location': 'operative'},
      },
      <String>[],
      ['locker seven'],
    ),
    (
      'Who has the copper key at each Kestrel site now, and when is the Quay rehearsal?',
      {
        'old':
            'Iva: At Kestrel Quay, Oren has the copper key. '
            'We initially booked the launch rehearsal for 12 June.',
        'new':
            'Paz: The Kestrel Quay launch rehearsal is now on 16 June, replacing 12 June. '
            'Mina has taken over the copper key from Oren.',
        'yard': 'Teo: Niko has the copper key at Kestrel Yard.',
      },
      ['Niko has', 'Mina has', 'now on 16 June'],
      {
        'event': 'Quay rehearsal',
        'fields': {'time': 'operative'},
      },
      ['event_date', 'time'],
      ['Mina has', 'Niko has', 'now on 16 June'],
    ),
    (
      'How many chairs are headed to Kestrel Quay, and who signed for its signal lantern?',
      {
        'quay':
            'Iva: At Kestrel Quay, Oren has the copper key. '
            'We initially booked the launch rehearsal for 12 June. '
            'Celia is bringing 14 folding chairs to the quay. '
            'The signal lantern there is unsigned.',
        'yard': 'Jules signed for the signal lantern at Kestrel Yard.',
      },
      ['14 folding chairs', 'lantern there is unsigned'],
      {
        'event': 'signal lantern',
        'fields': {'signer': 'operative', 'quantity': 'operative'},
      },
      ['answer'],
      ['14 folding chairs', 'lantern there is unsigned'],
    ),
    (
      'At Cedar Depot, where can I find the spare meter?',
      {
        'depot': 'The backup meter at Cedar Depot is stored in cabinet nine.',
        'other': 'The spare meter at Cedar Annex is stored in closet four.',
        'tentative':
            'The spare meter at Cedar Depot could be stored in locker eight.',
      },
      ['cabinet nine', 'closet four', 'locker eight'],
      {
        'event': 'spare meter',
        'fields': {'location': 'operative'},
      },
      <String>[],
      <String>[],
    ),
  ]) {
    test('scoped relation release for $question', () async {
      await import(originals);
      var calls = 0;
      final client = MockClient((request) async {
        final wire = jsonDecode(request.body) as _Json;
        return openAiResponse(switch (calls++) {
          0 => call('memory_search', {
            'query': 'archive',
            'record': record,
          }, 'read'),
          1 => call('agp_search_passages', {
            'query': question.contains('Kestrel')
                ? 'Kestrel'
                : question.contains('Sable')
                ? 'Sable'
                : 'Cedar',
            'limit': 5,
          }, 'search'),
          2 => message(
            jsonEncode({
              'evidence': [
                for (final hit in lastResult(wire)['hits'] as List)
                  (hit as _Json)['passage_id'],
              ],
            }),
          ),
          3 => message(
            jsonEncode({
              'claims': [
                for (final text in selection)
                  {
                    'kind': 'paraphrase',
                    'evidence': [
                      (readWriterHandoff(lastResult(wire))['statements']
                              as List)
                          .cast<_Json>()
                          .firstWhere(
                            (offer) => (offer['text'] as String).contains(text),
                          )['id'],
                    ],
                  },
              ],
              'gaps': gaps,
            }),
          ),
          _ => fail('Unexpected extra provider call'),
        });
      });
      addTearDown(client.close);
      await desktop.ask(question, client: client, primeDecisionSearch: false);
      final turn = desktop.turns.single;
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final answer = turn.answer!;
      final text = answer['text'] as String;
      final evidence = (answer['evidence'] as List).cast<_Json>();
      for (final wording in expected) {
        expect(text, contains(wording));
      }
      for (final wrong in [
        'Jules signed',
        'Oren has',
        'cabinet nine',
        'closet four',
        'locker eight',
      ]) {
        expect(text, isNot(contains(wrong)));
      }
      if (expected.isEmpty) {
        expect(text, contains('verify'));
        expect(evidence, isEmpty);
      } else {
        expect(text, isNot(contains('verify')));
        expect(evidence, isNotEmpty);
      }
      await desktop.close();
      desktop = await DesktopController.open(directory);
      expect(desktop.turns.single.answer, answer);
      final quotes = <String>[];
      for (final wire in evidence) {
        quotes.add(
          (await readSavedExcerpt(
            desktop.memory,
            SourceRef.fromJson(wire),
          )).excerpt.text,
        );
      }
      for (final wording in expected) {
        expect(quotes.any((quote) => quote.contains(wording)), isTrue);
      }
    });
  }

  for (final repeat in [false, true]) {
    test(
      'invalid read batches dispatch no children (repeat: $repeat)',
      () async {
        await import({'memo': 'Cinder Depot has 11 backup batteries.'});
        var calls = 0;
        final revision = desktop.personalMemory.revision;
        final client = MockClient((request) async {
          final wire = jsonDecode(request.body) as _Json;
          if (calls == 1) {
            final output = (wire['input'] as List).cast<_Json>().where(
              (item) => item['type'] == 'function_call_output',
            );
            expect(output.map((item) => item['call_id']), ['valid', 'invalid']);
            expect(
              output.map(
                (item) =>
                    (jsonDecode(item['output'] as String) as _Json)['status'],
              ),
              everyElement('invalid_read_batch'),
            );
          }
          return switch (calls++) {
            0 => _batch([
              call('memory_search', {'query': 'Cinder Depot'}, 'valid'),
              call('memory_search', {
                'query': 'Cinder Depot',
                'record': {
                  'event': 'Cinder Depot',
                  'fields': {'battery': 'operative'},
                },
              }, 'invalid'),
            ]),
            1 when repeat => openAiResponse(
              call('memory_search', {'query': 12}, 'second'),
            ),
            1 => openAiResponse(
              call('memory_search', {'query': 'Cinder Depot'}, 'corrected'),
            ),
            2 => openAiResponse(
              call('agp_search_passages', {'query': 'Cinder Depot'}, 'search'),
            ),
            3 => openAiResponse(
              message(
                jsonEncode({
                  'evidence': [
                    for (final hit in lastResult(wire)['hits'] as List)
                      (hit as _Json)['passage_id'],
                  ],
                }),
              ),
            ),
            4 => openAiResponse(
              message(
                jsonEncode({
                  'claims': <_Json>[],
                  'gaps': <String>['answer'],
                }),
              ),
            ),
            _ => fail('Unexpected extra provider call'),
          };
        });
        addTearDown(client.close);
        await desktop.ask(
          'What battery count was recorded for Cinder Depot?',
          client: client,
          primeDecisionSearch: false,
        );
        final turn = desktop.turns.single;
        expect(calls, repeat ? 2 : 5);
        expect(desktop.personalMemory.revision, revision);
        if (repeat) {
          expect(turn.status, RunStatus.failed);
          expect(turn.reason, 'malformed_input_or_output');
        } else {
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          expect(turn.answer!['toolCalls'], 2);
        }
      },
    );
  }
}

http.Response _batch(List<Map<String, Object?>> items) {
  final response = jsonDecode(openAiResponse(items.first).body) as _Json;
  return http.Response(
    jsonEncode({...response, 'output': items}),
    200,
    headers: {'content-type': 'application/json'},
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;

typedef _Json = Map<String, dynamic>;

_Json _lastResult(_Json wire) {
  final outputs = (wire['input'] as List).cast<_Json>().where(
    (item) => item['type'] == 'function_call_output',
  );
  return jsonDecode(outputs.last['output'] as String) as _Json;
}

Map<String, Object?> _component(
  String question,
  List<String> anchors,
  String status,
  List<String> evidence, {
  String? instance,
}) => {
  'question': question,
  'anchors': anchors,
  'status': status,
  'evidence': evidence,
  'instance': ?instance,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late DesktopController desktop;

  Future<void> open({bool components = true}) async {
    desktop = await DesktopController.open(
      directory,
      archiveComponentAnswers: components,
    );
    desktop.configure(offlineProvider());
    desktop.setPersonalMemoryEnabled(false);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('archive-components-');
    await open();
  });

  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  Future<void> import(Map<String, String> originals) async {
    for (final (index, entry) in originals.entries.indexed) {
      await desktop.importTranscript(
        meeting: Meeting(
          id: entry.key,
          title: entry.key,
          startedAt: DateTime.utc(2026, 5, index + 1, 14),
          timezone: 'UTC',
        ),
        sourceId: entry.key,
        revision: 1,
        text: entry.value,
      );
    }
  }

  Future<SavedTurn> ask(
    String question,
    Map<String, Object?> Function(String Function(String) id) reply, {
    Map<String, Object?>? record,
    Future<void> Function()? beforeWriterReply,
    void Function(List<String>)? onHandoff,
  }) async {
    var calls = 0;
    final client = MockClient((request) async {
      final wire = jsonDecode(request.body) as _Json;
      switch (calls++) {
        case 0:
          return openAiResponse(
            call('memory_search', {
              'query': question,
              'record': ?record,
            }, 'read'),
          );
        case 1:
          return openAiResponse(
            call('agp_search_passages', {
              'query': question,
              'limit': 5,
            }, 'open'),
          );
        case 2:
          return openAiResponse(
            message(
              jsonEncode({
                'evidence': [
                  for (final hit
                      in (_lastResult(wire)['hits'] as List).cast<_Json>())
                    hit['passage_id'],
                ],
                'open_questions': <String>[],
              }),
            ),
          );
        case 3:
          final handoff = readWriterHandoff(_lastResult(wire));
          final rows = (handoff['statements'] as List).cast<_Json>();
          onHandoff?.call(rows.map((row) => row['text'] as String).toList());
          String id(String text) =>
              rows.singleWhere(
                    (row) => (row['text'] as String).contains(text),
                  )['id']
                  as String;
          final output = reply(id);
          await beforeWriterReply?.call();
          return openAiResponse(message(jsonEncode(output)));
        default:
          fail('Unexpected provider call');
      }
    });
    addTearDown(client.close);
    await desktop.ask(question, client: client, primeDecisionSearch: false);
    expect(calls, 4);
    return desktop.turns.last;
  }

  Future<void> reopen(Map<String, dynamic> answer) async {
    await desktop.close();
    await open();
    expect(desktop.turns.last.answer, answer);
    for (final row in (answer['evidence'] as List).cast<_Json>()) {
      final saved = await readSavedExcerpt(
        desktop.memory,
        SourceRef.fromJson(row),
      );
      expect(answer['text'], contains(saved.excerpt.text));
    }
  }

  for (final (site, value, other, wrong, syntax) in [
    ('Junco Basin', 'indigo', 'Junco Basin Annex', 'coral', 'Finish at'),
    (
      'Mallow Court',
      'pewter',
      'Mallow Court Annex',
      'olive',
      'Identify the casing finish for',
    ),
  ]) {
    test('ordinary paraphrase and wrong-event control at $site', () async {
      await import({
        'target': 'The pressure gauge at $site has an $value finish.',
        'other': 'The pressure gauge at $other has a $wrong finish.',
      });
      final question = '$syntax $site?';
      final turn = await ask(
        question,
        (id) => {
          'components': [
            _component(site, [site], 'stated', [id(wrong), id(value)]),
          ],
        },
      );
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final answer = turn.answer!;
      expect(answer['text'], contains(value));
      expect(answer['text'], contains('couldn’t verify'));
      expect(answer['text'], isNot(contains(wrong)));
      expect(answer['evidence'], hasLength(1));
      await reopen(answer);
    });
  }

  test('typed, multi-site, revised, partial and conflicting components release together', () async {
    await import({
      'old': 'The Halcyon Pond test was scheduled for 8 May.',
      'west': 'The relay at Halcyon Pond sits on shelf 17.',
      'east': 'The relay at Halcyon Ridge sits on shelf 24.',
      'dispute': 'The relay at Halcyon Ridge sits on shelf 26.',
      'new': 'The Halcyon Pond test will be held on 11 May, replacing the slot on 8 May.',
    });
    const question =
        'Locate the relay at each Halcyon site. Then give the Halcyon Pond test date and signatory.';
    final turn = await ask(
      question,
      (id) => {
        'components': [
          _component(
            'relay at each Halcyon site',
            ['Halcyon', 'relay'],
            'stated',
            [id('17')],
            instance: 'Halcyon Pond',
          ),
          _component(
            'relay at each Halcyon site',
            ['Halcyon', 'relay'],
            'conflict',
            [id('24'), id('26')],
            instance: 'Halcyon Ridge',
          ),
          _component(
            'Halcyon Pond test date',
            ['Halcyon Pond'],
            'superseded',
            [id('11 May'), id('scheduled for 8')],
          ),
          _component('signatory', ['Halcyon Pond'], 'gap', []),
        ],
      },
      record: {
        'event': 'Halcyon Pond test',
        'fields': {'time': 'operative', 'signer': 'operative'},
      },
    );
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    final answer = turn.answer!;
    expect(
      answer['text'],
      allOf(
        contains('shelf 17'),
        contains('shelf 24'),
        contains('shelf 26'),
        contains('disagree'),
        contains('Later record'),
        contains('11 May'),
        contains('couldn’t verify “signatory”'),
      ),
    );
    expect(answer['evidence'], hasLength(4));
    await reopen(answer);
  });

  test('a requested tentative account remains qualified', () async {
    await import({
      'original': 'For Laurel Basin, it might be shelf 71 if approved.',
    });
    final turn = await ask(
      'Where is the equipment at Laurel Basin?',
      (id) => {
        'components': [
          _component(
            'Laurel Basin',
            ['Laurel Basin'],
            'limited',
            [id('shelf 71')],
          ),
        ],
      },
    );
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    expect(
      turn.answer!['text'],
      allOf(contains('couldn’t verify'), contains('if approved')),
    );
  });

  test(
    'a writer cannot turn a named site into an open-ended instance',
    () async {
      await import({'wrong': 'At Junco Basin Annex the relay is on shelf 94.'});
      final turn = await ask(
        'Relay location at Junco Basin?',
        (id) => {
          'components': [
            _component(
              'Junco Basin',
              ['Junco Basin'],
              'stated',
              [id('94')],
              instance: 'Junco Basin Annex',
            ),
          ],
        },
      );
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      expect(turn.answer!['text'], contains('couldn’t verify'));
      expect(
        turn.answer!['text'],
        isNot(anyOf(contains('94'), contains('Annex'))),
      );
      expect(turn.answer!['evidence'], isEmpty);
    },
  );

  test('archive publication rejects the older writer reply shape', () async {
    await import({'original': 'The Lark Wharf token number is 42.'});
    final turn = await ask(
      'Token number at Lark Wharf?',
      (id) => {
        'claims': [
          {
            'kind': 'report',
            'evidence': [id('42')],
          },
        ],
        'gaps': <String>[],
      },
    );
    expect(turn.status, RunStatus.failed);
    expect(turn.reason, 'malformed_input_or_output');
    expect(turn.answer, isNull);
  });

  test(
    'an explicit cutoff admits same-day originals and withholds later ones',
    () async {
      await import({
        'earlier': 'The Lark Wharf relay code is 42.',
        'later': 'The Lark Wharf relay code is 91.',
      });
      final turn = await ask(
        'As of 2026-05-01, what was the Lark Wharf relay code?',
        (id) => {
          'components': [
            _component(
              'Lark Wharf relay code',
              ['Lark Wharf'],
              'historical',
              [id('42'), id('91')],
            ),
          ],
        },
      );
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final answer = turn.answer!;
      expect(answer['text'], contains('42'));
      expect(answer['text'], isNot(contains('91')));
      expect(answer['evidence'], hasLength(1));
      await reopen(answer);
    },
  );

  test('an unoffered statement ID cannot publish', () async {
    await import({'original': 'The Lark Wharf token number is 42.'});
    final turn = await ask(
      'Token number at Lark Wharf?',
      (_) => {
        'components': [
          _component('Lark Wharf', ['Lark Wharf'], 'stated', ['unoffered']),
        ],
      },
    );
    expect(turn.status, RunStatus.failed);
    expect(turn.reason, 'unread_evidence');
    expect(turn.answer, isNull);
  });

  test('deleting selected evidence between the handoff and writer blocks publication', () async {
    await import({'original': 'The Lark Wharf token number is 42.'});
    final turn = await ask(
      'Token number at Lark Wharf?',
      (id) => {
        'components': [
          _component('Lark Wharf', ['Lark Wharf'], 'stated', [id('42')]),
        ],
      },
      beforeWriterReply: () => desktop.memory.deleteMeeting('original'),
    );
    expect(turn.status, RunStatus.failed);
    expect(turn.answer, isNull);
  });

  test('simpler existing route and component route share the same offered original', () async {
    await import({'original': 'The Lark Wharf token number is 42.'});
    const question = 'Token number at Lark Wharf?';
    late List<String> componentOffers;
    final component = (await ask(
      question,
      (id) => {
        'components': [
          _component('Lark Wharf', ['Lark Wharf'], 'stated', [id('42')]),
        ],
      },
      onHandoff: (rows) => componentOffers = rows,
    )).answer!;
    await desktop.close();
    await open(components: false);
    final classic = (await ask(
      question,
      (id) => {
        'claims': [
          {
            'kind': 'report',
            'evidence': [id('42')],
          },
        ],
        'gaps': <String>[],
      },
      onHandoff: (rows) => expect(rows, componentOffers),
    )).answer!;
    expect(component['evidence'], classic['evidence']);
    expect(component['text'], contains('token number is 42'));
    expect(classic['text'], contains('token number is 42'));
  });
}

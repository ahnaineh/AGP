import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_agent/agp_agent.dart'
    show LiveProvider, splitPersonalAndArchiveQuestion;
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;
import 'support/personal_memory_fixture.dart' as personal;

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

Map<String, Object?> _field(
  String question,
  List<String> anchors,
  List<String> evidence, {
  String? instance,
  bool limited = false,
}) => {
  'question': question,
  'anchors': anchors,
  'evidence': evidence,
  'instance': ?instance,
  if (limited) 'limited': true,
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
    List<Map<String, Object?>>? fields,
    String? rawWriterReply,
    Future<void> Function()? beforeWriterReply,
    void Function(List<String>)? onHandoff,
    void Function(String)? inspectRequest,
  }) async {
    var calls = 0;
    final archive = splitPersonalAndArchiveQuestion(question)?.$2 ?? question;
    final client = MockClient((request) async {
      inspectRequest?.call(request.body);
      final wire = jsonDecode(request.body) as _Json;
      switch (calls++) {
        case 0:
          return openAiResponse(
            call('memory_search', {
              'query': archive,
              'record': ?record,
            }, 'read'),
          );
        case 1:
          return openAiResponse(
            call('agp_search_passages', {'query': archive, 'limit': 5}, 'open'),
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
                'field_checks': ?fields,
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
          return openAiResponse(message(rawWriterReply ?? jsonEncode(output)));
        default:
          fail('Unexpected provider call');
      }
    });
    addTearDown(client.close);
    await desktop.ask(question, client: client, primeDecisionSearch: false);
    final turn = desktop.turns.last;
    expect(calls, 4, reason: turn.reason);
    return turn;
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
    const old = 'The Halcyon Pond test was scheduled for 8 May.';
    const west = 'The relay at Halcyon Pond sits on shelf 17.';
    const east = 'The relay at Halcyon Ridge sits on shelf 24.';
    const dispute = 'The relay at Halcyon Ridge sits on shelf 26.';
    const replacement =
        'The Halcyon Pond test will be held on 11 May, replacing the slot on 8 May.';
    await import({
      'old': old,
      'west': west,
      'east': east,
      'dispute': dispute,
      'new': replacement,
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
      fields: [
        _field(
          'relay at each Halcyon site',
          ['Halcyon', 'relay'],
          [west],
          instance: 'Halcyon Pond',
        ),
        _field(
          'relay at each Halcyon site',
          ['Halcyon', 'relay'],
          [east, dispute],
          instance: 'Halcyon Ridge',
        ),
        _field('Halcyon Pond test date', ['Halcyon Pond'], [replacement]),
        _field('signatory', ['Halcyon Pond'], []),
      ],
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
        isNot(contains('disagree')),
        isNot(contains('Later record')),
        contains('11 May, replacing the slot on 8 May'),
        contains('couldn’t verify “signatory”'),
      ),
    );
    expect(answer['evidence'], hasLength(4));
    await reopen(answer);
  });

  test('a requested tentative account remains qualified', () async {
    const original = 'For Laurel Basin, it might be shelf 71 if approved.';
    await import({'original': original});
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
      fields: [
        _field(
          'Where is the equipment',
          ['Laurel Basin'],
          [original],
          limited: true,
        ),
      ],
    );
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    expect(
      turn.answer!['text'],
      allOf(
        contains('Partial original'),
        contains('if approved'),
        isNot(contains('couldn’t verify')),
      ),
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

  test(
    'archive publication recovers the older writer reply shape as excerpts',
    () async {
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
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      expect(turn.answer!['text'], contains('Related original excerpt'));
      expect(turn.answer!['text'], contains('token number is 42'));
      await reopen(turn.answer!);
    },
  );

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

  for (final (subject, first, second, wrong, firstQuote, secondQuote, alternate)
      in [
        (
          'Nacre Crate',
          'How heavy is the Nacre Crate',
          'who checks it',
          'The Nacre Crate inspection is assigned to Imani.',
          'Nacre Crate gross weight is 87 kilograms.',
          'The Nacre Crate inspection is assigned to Imani.',
          'Nacre Crate gross weight was 63 kilograms during calibration.',
        ),
        (
          'Opal Viaduct',
          'When does Opal Viaduct open',
          'where is the entrance',
          'Opal Viaduct visitors enter through Fir Gate.',
          'Opal Viaduct opens at 07:45 on Mondays.',
          'Opal Viaduct visitors enter through Fir Gate.',
          'Opal Viaduct opens at 09:10 on Sundays.',
        ),
        (
          'Orbit Stack',
          'How long is the Orbit Stack retention window',
          'who approves exceptions',
          'Jules approves exceptions for Orbit Stack.',
          'The Orbit Stack retention window is 19 days.',
          'Jules approves exceptions for Orbit Stack.',
          'The Orbit Stack sandbox retention window is 3 days.',
        ),
      ]) {
    test(
      'field mapping survives writer labels and missing rows for $subject',
      () async {
        await import({
          'first': firstQuote,
          'second': secondQuote,
          'other': alternate,
        });
        final question = '$first, and $second?';
        final turn = await ask(
          question,
          (id) => {
            'components': [
              _component(first, [subject], 'gap', []),
              _component(
                first,
                [subject],
                'superseded',
                [id(wrong), id(alternate)],
              ),
            ],
          },
          fields: [
            _field(first, [subject], [firstQuote]),
            _field(second, [subject], [secondQuote]),
          ],
        );
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        final answer = turn.answer!;
        expect(answer['text'], contains('for “$first” — “$firstQuote”'));
        expect(answer['text'], contains('for “$second” — “$secondQuote”'));
        expect(
          answer['text'],
          isNot(
            anyOf(
              contains('couldn’t verify'),
              contains('Later record'),
              contains(alternate),
            ),
          ),
        );
        expect(answer['evidence'], hasLength(2));
        await reopen(answer);
      },
    );
  }

  test('an omitted interrogative gets an explicit gap even with malformed writer output', () async {
    const source = 'Lark Wharf token number is 42.';
    await import({'original': source});
    final turn = await ask(
      'What is the token number at Lark Wharf, and when does it expire?',
      (_) => {
        'components': {'question': 'malformed'},
        'text': 'The token expires tomorrow.',
      },
      fields: [
        _field(
          'What is the token number at Lark Wharf',
          ['Lark Wharf'],
          [source],
        ),
      ],
    );
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    expect(turn.answer!['text'], contains(source));
    expect(turn.answer!['text'], contains('when does it expire'));
    expect(turn.answer!['text'], isNot(contains('tomorrow')));
    expect(turn.answer!['evidence'], hasLength(1));
    await reopen(turn.answer!);
  });

  test(
    'same effective time is not a conflict between assignment reports',
    () async {
      const one = 'Ari will run the Solace Circuit review on Tuesday at 14:20.';
      const two =
          'Nila will run the Solace Circuit review on Tuesday at 14:20.';
      const later = 'The Solace Circuit review starts at 16:40 on Wednesday.';
      const subject = 'Solace Circuit';
      const roles = 'Who runs the Solace Circuit review on Tuesday';
      const time = 'when does it start';
      await import({'one': one, 'two': two, 'later': later});
      final turn = await ask(
        '$roles, and $time?',
        (id) => {
          'components': [
            _component(
              time,
              [subject],
              'conflict',
              [id('Ari'), id('Nila'), id('Wednesday')],
            ),
          ],
        },
        fields: [
          _field(roles, [subject], [one, two]),
          _field(time, [subject], [one]),
        ],
      );
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final answer = turn.answer!;
      expect(answer['text'], contains('for “$roles” — “$two”'));
      expect(answer['text'], contains('for “$time” — “$one”'));
      expect(
        answer['text'],
        isNot(anyOf(contains('Wednesday'), contains('disagree'))),
      );
      expect(answer['evidence'], hasLength(2));
      await reopen(answer);
    },
  );

  test('truncated writer JSON preserves the verified original', () async {
    const original = 'The Juniper Room key is stored in drawer 3.';
    const question = 'Where is the Juniper Room key stored';
    await import({'source': original});
    final turn = await ask(
      '$question?',
      (_) => {},
      rawWriterReply: '{"components":[',
      fields: [
        _field(question, ['Juniper Room'], [original]),
      ],
    );
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    expect(turn.answer!['text'], contains(original));
    expect(turn.answer!['text'], isNot(contains('couldn’t verify')));
    await reopen(turn.answer!);
  });

  test('mixed fields keep personal recall local through consent and Forget', () async {
    const archive = 'The Cinder Pavilion team meets in Studio 6.';
    const question =
        'For Cinder Pavilion, what bag do I prefer, and where does the team meet?';
    const original = 'For Cinder Pavilion, I prefer a waxed satchel as my bag.';
    const saved = 'I prefer a waxed satchel.';
    const scope = 'Cinder Pavilion';
    final learning = personal.scripted(LiveProvider.openai, [
      (_, _) => personal.noAnswerEvidence,
      (_, _) => personal.proposals([
        personal.claim(
          original,
          statement: saved,
          key: 'bag',
          title: 'Bag',
          label: scope,
          scope: 'project',
        ),
      ]),
    ]);
    desktop.configure(
      SessionProvider(LiveProvider.openai, personal.model, personal.secret),
    );
    desktop.setPersonalMemoryEnabled(true);
    await desktop.ask(original, client: learning);
    learning.close();
    expect(desktop.personalMemory.entries(), hasLength(1));
    desktop.configure(offlineProvider());
    desktop.setPersonalMemoryEnabled(true);
    await import({'meeting': archive});
    Future<SavedTurn> askMixed(String prompt) => ask(
      prompt,
      (id) => {
        'components': [
          _component(
            'For Cinder Pavilion, where does the team meet',
            [scope],
            'stated',
            [id('Studio 6')],
          ),
        ],
      },
      fields: [
        _field('where does the team meet', [scope], [archive]),
      ],
      inspectRequest: (body) => expect(
        body,
        isNot(
          anyOf(
            contains('bag do I prefer'),
            contains('do I like to carry'),
            contains('waxed satchel'),
            contains('agp_search_personal_memory'),
          ),
        ),
      ),
    );

    final authorized = await askMixed(question);
    expect(authorized.answer!['text'], contains(saved));
    expect(authorized.answer!['meetingText'], contains(archive));
    expect(
      authorized.answer!['meetingText'],
      isNot(anyOf(contains(saved), contains('couldn’t verify'))),
    );
    expect(authorized.answer!['personalRecallSubject'], isNotNull);

    final ambiguous = await askMixed(
      'For Cinder Pavilion, what do I like to carry, and where does the team meet?',
    );
    expect(ambiguous.answer!['text'], contains('Cinder Pavilion · Bag'));
    expect(ambiguous.answer!['text'], isNot(contains(saved)));

    desktop.setPersonalMemoryEnabled(false);
    final disabled = await askMixed(question);
    expect(disabled.answer!['text'], isNot(contains('Personal preference')));
    desktop.setPersonalMemoryEnabled(true);
    desktop.personalMemory.forget(desktop.personalMemory.entries().single.id);
    final forgotten = await askMixed(question);
    expect(
      forgotten.answer!['text'],
      contains('couldn’t verify a saved personal preference'),
    );
    expect(forgotten.answer!['text'], isNot(contains(saved)));
    expect(forgotten.answer!['text'], contains(archive));
  });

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

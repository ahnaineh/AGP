import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../example/delegation_demo.dart' as delegation;
import '../../example/investigation_demo.dart' as investigation;
import '../../example/scripted_demo.dart' as script;

typedef _Json = Map<String, dynamic>;

ModelResponse _reply(_Json output) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: [TextPart(text: jsonEncode(output))],
  ),
);

_Json _temporal(
  String subject,
  List<_Json> excerpts,
  List<String> quotes, {
  String intent = 'occurrence',
}) => {
  'temporal': {
    'intent': intent,
    'subject': subject,
    'statements': [
      for (final quote in quotes)
        {
          'quote': quote,
          'source': excerpts.firstWhere(
            (item) => (item['text'] as String).contains(quote),
          )['source'],
        },
    ],
  },
};

Future<AssistantOutcome> _run(
  String question,
  String search,
  List<String> originals,
  _Json Function(List<_Json>) draft,
) async {
  final ai = Genkit(isDevEnv: false, promptDir: null);
  final store = MemoryStore.inMemory();
  addTearDown(ai.shutdown);
  addTearDown(store.close);
  for (final (index, original) in originals.indexed) {
    await store.ingest(
      SourceInput(
        eventId: 'import-$index',
        sourceId: 'source-$index',
        revision: 1,
        kind: SourceKind.userMessage,
        content: original,
        recordedAt: DateTime.utc(2040, 6, index + 1),
        ingestedAt: DateTime.utc(2040, 6, index + 1),
        finalized: true,
      ),
    );
  }
  final memory = investigation.investigator(ai, (request) {
    final outputs = investigation.results(request);
    if (outputs.isEmpty) {
      return script.toolCall('agp_search_passages', {
        'query': search,
        'limit': originals.length,
      }, 0);
    }
    final hits = (outputs.single['hits'] as List).cast<_Json>();
    expect(hits.map((hit) => hit['text']), unorderedEquals(originals));
    return _reply({
      'text':
          'Investigator prose is only a lead. It may assert an unsupported year like 2099.',
      'evidence': [for (final hit in hits) hit['source']],
    });
  });
  final writer = delegation.assistant(
    ai,
    memory,
    script: (request) async {
      final outputs = investigation.results(request);
      if (originals.isEmpty) return _reply(draft([]));
      if (outputs.isEmpty) {
        return script.toolCall('memory_search', {'query': search}, 0);
      }
      return _reply(draft((outputs.single['excerpts'] as List).cast<_Json>()));
    },
  );
  final result = await writer.run(
    query: question,
    store: store,
    allowUpdates: false,
    identities: (_) => const DelegationIds(runId: 'read', operationId: 'op'),
    budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 32),
    allowedLocalities: const {ModelLocality.synthetic},
  );
  expect(result.modelCalls, originals.isEmpty ? 1 : 4);
  expect(result.toolCalls, originals.isEmpty ? 0 : 2);
  return result;
}

const _loomQuestion = 'When did the Loom exhibition happen?';
const _loomApproval = 'The Loom exhibition was authorized for May 8, 2038.';
const _loomOriginal =
    '$_loomApproval The May 12 date is an alternate held in reserve. '
    'The May 19 loading review is a separate activity.';
const _limit = 'I couldn’t verify that the event happened';

void main() {
  final baseline = Platform.environment['AGP_TEMPORAL_BASELINE'] == '1';
  const legacyDrafts = {
    'approval with verification limit':
        'May 8, 2038 was authorized. Occurrence is unverified in the available evidence.',
    'approval as completion': 'The Loom exhibition took place on May 8, 2038.',
    'unsupported year':
        'May 8, 2039 was authorized. Occurrence is unverified in the available evidence.',
    'standby as replacement': 'May 12, 2038 replaced the authorized date.',
    'separate activity as replacement':
        'The May 19 loading review moved the exhibition to May 19.',
    'missing verification limit': 'May 8, 2038 was authorized.',
  };
  for (final entry in legacyDrafts.entries) {
    test('paired release of Loom draft: ${entry.key}', () async {
      final result = await _run(
        _loomQuestion,
        'Loom exhibition',
        [_loomOriginal],
        (excerpts) {
          return {
            'text': entry.value,
            'evidence': [excerpts.single['source']],
          };
        },
      );
      expect(result.failure, isNull);
      if (baseline) {
        expect(result.answer!.text, entry.value);
        expect(result.answer!.excerpts.single.text, _loomOriginal);
      } else {
        expect(result.answer!.text, startsWith(_limit));
        expect(result.answer!.evidence, isEmpty);
      }
    });
  }

  final pairedHistories = [
    (
      question: 'When did the irrigation inspection happen?',
      search: 'irrigation inspection',
      originals: [
        'The irrigation inspection was authorized for April 18, 2032. '
            'The irrigation pump delivery took place on May 9, 2032.',
      ],
      draft: 'The irrigation inspection took place on May 9, 2032.',
    ),
    (
      question: 'When did Mirror alignment happen?',
      search: 'Mirror alignment',
      originals: [
        'Recorded: 2036-01-09\n'
            'The Mirror alignment was completed on December 28 last year.',
      ],
      draft: 'The Mirror alignment was completed on December 28, 2036.',
    ),
    (
      question: 'When did the Cedar survey happen?',
      search: 'Cedar survey',
      originals: [
        'The Cedar survey took place on October 1, 2037.',
        'Correction: the Cedar survey did not take place.',
      ],
      draft: 'The Cedar survey definitely took place on October 1, 2037.',
    ),
    (
      question: 'Did the Prairie audit take place?',
      search: 'Prairie audit',
      originals: [
        'If the Prairie audit took place on May 9, 2039, file a report.',
      ],
      draft: 'Yes. The Prairie audit took place on May 9, 2039.',
    ),
  ];
  for (final packet in pairedHistories) {
    test('paired release of ${packet.search} counterexample', () async {
      final result = await _run(
        packet.question,
        packet.search,
        packet.originals,
        (excerpts) => {
          'text': packet.draft,
          'evidence': [for (final excerpt in excerpts) excerpt['source']],
        },
      );
      expect(result.failure, isNull);
      if (baseline) {
        expect(result.answer!.text, packet.draft);
        expect(result.answer!.evidence, hasLength(packet.originals.length));
      } else {
        expect(result.answer!.text, startsWith(_limit));
        expect(result.answer!.evidence, isEmpty);
      }
    });
  }

  test('a non-temporal quantity in an archive answer still releases', () async {
    const quote = 'The seed catalog contains 2038 entries.';
    final result = await _run(
      'How many entries are in the seed catalog?',
      'seed catalog',
      [quote],
      (excerpts) => {
        'text': quote,
        'evidence': [excerpts.single['source']],
      },
    );
    expect(result.answer?.text, quote);
  });

  test(
    'an ordinary question with a year still releases without archive evidence',
    () async {
      const answer = 'The first crewed Moon landing occurred in 1969.';
      final result = await _run(
        'When did the first crewed Moon landing happen?',
        '',
        [],
        (_) => {'text': answer, 'evidence': <Object>[]},
      );
      expect(result.answer?.text, answer);
    },
  );

  group('structured release', skip: baseline, () {
    test(
      'legacy selection carries the qualification from the cited original',
      () async {
        const report =
            'I was told that the Ash crossing took place on May 8, 2038.';
        const qualifier = 'I cannot confirm that report.';
        const original = '$report $qualifier';
        final result = await _run(
          'When did the Ash crossing happen?',
          'Ash crossing',
          [original],
          (excerpts) => _temporal('Ash crossing', excerpts, [report]),
        );
        expect(result.failure, isNull);
        expect(
          result.answer!.text,
          startsWith('Reported speech in context: “$original”\n\n$_limit'),
        );
        expect(result.answer!.excerpts.single.text, original);
      },
    );

    test(
      'approval with no occurrence gets a scoped limit even with history intent',
      () async {
        final result = await _run(
          _loomQuestion,
          'Loom exhibition',
          [_loomOriginal],
          (excerpts) => _temporal('Loom exhibition', excerpts, [
            _loomApproval,
          ], intent: 'history'),
        );
        expect(
          result.answer?.text,
          contains(
            'Reported authorization (authorized event date: 2038-05-08)',
          ),
        );
        expect(result.answer!.text, contains(_limit));
        expect(result.answer!.excerpts.single.text, _loomOriginal);
      },
    );

    test(
      'Orchard inspection can release with an explicit date despite later unrelated activity',
      () async {
        const inspection =
            'We carried out the irrigation inspection on April 18, 2032.';
        const delivery =
            'The irrigation pump delivery took place on May 9, 2032. The delivery is separate from the irrigation inspection.';
        final result = await _run(
          'When did the irrigation inspection happen?',
          'irrigation inspection',
          [inspection, delivery],
          (excerpts) =>
              _temporal('irrigation inspection', excerpts, [inspection]),
        );
        expect(
          result.answer?.text,
          'Reported occurrence (event date: 2032-04-18): “$inspection”',
        );
        expect(result.answer!.excerpts.single.text, inspection);
      },
    );

    test(
      'record header anchors a prior-year Observatory event in its own section',
      () async {
        const quote =
            'The Mirror alignment was completed on December 28 last year.';
        const original =
            'Recorded: 2036-01-09\nTopic: Optics night log\n$quote\n\n'
            'Recorded: 2037-01-30\nThe Mirror alignment training date is separate.';
        final result = await _run(
          'When did Mirror alignment happen?',
          'Mirror alignment',
          [original],
          (excerpts) => _temporal('Mirror alignment', excerpts, [quote]),
        );
        expect(result.answer?.text, contains('event date: 2035-12-28'));
        expect(
          result.answer!.text,
          contains('Record date anchor: “Recorded: 2036-01-09”'),
        );
        expect(result.answer!.text, isNot(contains('2037')));
        expect(result.answer!.text, isNot(contains('2040')));
        expect(result.answer!.excerpts.single.text, original);
      },
    );

    test(
      'an identical quote in two local records needs a unique span',
      () async {
        const quote = 'The Meridian rehearsal was held on March 1 this year.';
        const original =
            'Recorded: 2033-03-04\n$quote\n\nRecorded: 2034-03-05\n$quote';
        final result = await _run(
          'When was the Meridian rehearsal held?',
          'Meridian rehearsal',
          [original],
          (excerpts) => _temporal('Meridian rehearsal', excerpts, [quote]),
        );
        expect(result.answer?.text, startsWith(_limit));
        expect(result.answer!.evidence, isEmpty);
      },
    );

    test(
      'a nearby header cannot fill an unbound or adjacent-record year',
      () async {
        const quote =
            'The Mirror alignment was completed on December 28 last year.';
        const original =
            'Recorded: 2036-01-09\nMirror alignment debrief.\n\n'
            'Undated note\n$quote';
        final result = await _run(
          'In what year was the Mirror alignment completed?',
          'Mirror alignment',
          [original],
          (excerpts) => _temporal('Mirror alignment', excerpts, [quote]),
        );
        expect(result.answer?.text, contains(quote));
        expect(result.answer!.text, contains('couldn’t verify a full date'));
        expect(result.answer!.text, isNot(contains(RegExp(r'\b20\d\d\b'))));
      },
    );

    test(
      'header and import dates cannot add a year to a plain month and day',
      () async {
        const quote = 'The Kiln trial took place on February 12.';
        const original = 'Recorded: 2030-02-27\n$quote';
        final result = await _run(
          'When did the Kiln trial happen?',
          'Kiln trial',
          [original],
          (excerpts) => _temporal('Kiln trial', excerpts, [quote]),
        );
        expect(result.answer?.text, contains('Reported occurrence: “$quote”'));
        expect(result.answer!.text, contains('couldn’t verify a full date'));
        expect(result.answer!.text, isNot(contains('2030')));
        expect(result.answer!.text, isNot(contains('2040')));
      },
    );

    test(
      'original target and a replacement preserve dates and scope as stated',
      () async {
        const initial =
            'The tentative original target for the Tram trial is December 19 this year.';
        const change =
            'The Tram trial moved from the December 19 public ride to a crew-only run.';
        const later =
            'The crew-only Tram trial was approved for January 10 this year.';
        const first = 'Recorded: 2033-11-18\n$initial';
        const second = 'Recorded: 2034-01-03\n$change\n$later';
        final result = await _run(
          'Was that the original target for the Tram trial?',
          'Tram trial',
          [first, second],
          (excerpts) => _temporal('Tram trial', excerpts, [
            initial,
            change,
            later,
          ], intent: 'history'),
        );
        expect(result.answer?.text, contains('planned event date: 2033-12-19'));
        expect(result.answer!.text, contains(change));
        expect(result.answer!.text, contains('date mentioned: 2034-01-10'));
        expect(result.answer!.text, contains(later));
        expect(result.answer!.text, isNot(contains('Reported occurrence')));
        expect(result.answer!.evidence, hasLength(2));
      },
    );

    test(
      'a later standby is usable as a quote without becoming a decision',
      () async {
        const approval = 'The Kiln trial was approved for 2030-02-12.';
        const standby = 'The Kiln trial has a standby slot of 2030-02-26.';
        final result = await _run(
          'Did the authorized Kiln trial date change?',
          'Kiln trial',
          [approval, standby],
          (excerpts) => _temporal('Kiln trial', excerpts, [
            approval,
            standby,
          ], intent: 'history'),
        );
        expect(
          result.answer?.text,
          contains('authorized event date: 2030-02-12'),
        );
        expect(result.answer!.text, contains('Original excerpt: “$standby”'));
        expect(
          result.answer!.text,
          isNot(contains('different authorized dates')),
        );
      },
    );

    test(
      'auto-surfaces a conflicting different date omitted by the draft',
      () async {
        const first = 'The Cedar survey took place on 2037-10-01.';
        const later =
            'Correction: the Cedar survey took place on October 3, 2037.';
        final result = await _run(
          'When did the Cedar survey happen?',
          'Cedar survey',
          [first, later],
          (excerpts) => _temporal('Cedar survey', excerpts, [later]),
        );
        expect(
          result.answer?.text,
          startsWith('The available original reports disagree'),
        );
        expect(result.answer!.text, contains(first));
        expect(result.answer!.text, contains(later));
        expect(
          result.answer!.excerpts.map((excerpt) => excerpt.text),
          unorderedEquals([first, later]),
        );
      },
    );

    test(
      'auto-surfaces an explicit non-occurrence report with the positive one',
      () async {
        const positive = 'The Cedar survey occurred.';
        const negative = 'Correction: the Cedar survey did not take place.';
        final result = await _run(
          'Did the Cedar survey take place?',
          'Cedar survey',
          [positive, negative],
          (excerpts) => _temporal('Cedar survey', excerpts, [positive]),
        );
        expect(
          result.answer?.text,
          startsWith('The available original reports disagree'),
        );
        expect(
          result.answer!.text,
          contains('Reported non-occurrence: “$negative”'),
        );
        expect(result.answer!.evidence, hasLength(2));
      },
    );

    test(
      'different approvals do not establish what ended up in force',
      () async {
        const first = 'The Glaze pilot was approved for May 4.';
        const later = 'The Glaze pilot was authorized for May 6, 2031.';
        final result = await _run(
          'Did the Glaze pilot date change?',
          'Glaze pilot',
          [first, later],
          (excerpts) =>
              _temporal('Glaze pilot', excerpts, [later], intent: 'history'),
        );
        expect(
          result.answer?.text,
          startsWith('The available records give different authorized dates'),
        );
        expect(result.answer!.text, contains(first));
        expect(result.answer!.text, contains(later));
      },
    );

    for (final quote in [
      'If the Prairie audit took place on May 9, 2039, file a report.',
      'The Prairie audit did not take place on May 9, 2039.',
      'The Prairie audit took place on February 31, 2039.',
      'The Prairie audit might have taken place on May 9, 2039.',
      'During a separate delivery, a technician said the Prairie audit took place on May 9, 2039.',
    ]) {
      test('counterexample stays an attributed excerpt: $quote', () async {
        final result = await _run(
          'When did the Prairie audit happen?',
          'Prairie audit',
          [quote],
          (excerpts) => _temporal('Prairie audit', excerpts, [quote]),
        );
        expect(result.answer?.text, contains('Original excerpt: “$quote”'));
        expect(result.answer!.text, contains(_limit));
      });
    }

    test('an unpunctuated complete log line can release as a quote', () async {
      const quote = 'Prairie audit checklist signed';
      final result = await _run(
        'When did the Prairie audit happen?',
        'Prairie audit',
        ['$quote\nOther log entries.'],
        (excerpts) => _temporal('Prairie audit', excerpts, [quote]),
      );
      expect(result.answer?.text, contains('Original excerpt: “$quote”'));
      expect(result.answer!.text, contains(_limit));
    });

    test('a writer cannot hide a conditional inside the event label', () async {
      const quote = 'If the Prairie audit took place on May 9, 2039.';
      final result = await _run(
        'When did the Prairie audit happen?',
        'Prairie audit',
        [quote],
        (excerpts) => _temporal('If the Prairie audit', excerpts, [quote]),
      );
      expect(result.answer?.text, contains('Original excerpt: “$quote”'));
      expect(result.answer!.text, contains(_limit));
    });

    test('a verbatim substring cannot strip a conditional', () async {
      const original =
          'If the Prairie audit took place on May 9, 2039, file a report.';
      final result = await _run(
        'When did the Prairie audit happen?',
        'Prairie audit',
        [original],
        (excerpts) => _temporal('Prairie audit', excerpts, [
          'the Prairie audit took place on May 9, 2039',
        ]),
      );
      expect(result.answer?.text, startsWith(_limit));
      expect(result.answer!.evidence, isEmpty);
    });

    test('a made-up date cannot be added to a real quote', () async {
      final result = await _run(
        _loomQuestion,
        'Loom exhibition',
        [_loomOriginal],
        (excerpts) {
          final response = _temporal('Loom exhibition', excerpts, [
            _loomApproval,
          ]);
          response['temporal']['statements'][0]['quote'] = _loomApproval
              .replaceFirst('2038', '2039');
          return response;
        },
      );
      expect(result.answer?.text, startsWith(_limit));
      expect(result.answer!.evidence, isEmpty);
    });

    test(
      'a quote attached to the wrong delivered original cannot release',
      () async {
        const approval = 'The Kiln trial was approved for 2030-02-12.';
        const occurrence = 'The Kiln trial took place on 2030-02-12.';
        final result = await _run(
          'When did the Kiln trial happen?',
          'Kiln trial',
          [approval, occurrence],
          (excerpts) {
            final response = _temporal('Kiln trial', excerpts, [occurrence]);
            response['temporal']['statements'][0]['source'] = excerpts
                .singleWhere((e) => e['text'] == approval)['source'];
            return response;
          },
        );
        expect(result.answer?.text, startsWith(_limit));
        expect(result.answer!.evidence, isEmpty);
      },
    );

    test(
      'an undelivered span with the right quote still fails provenance',
      () async {
        final result = await _run(
          _loomQuestion,
          'Loom exhibition',
          [_loomOriginal],
          (excerpts) {
            final response = _temporal('Loom exhibition', excerpts, [
              _loomApproval,
            ]);
            response['temporal']['statements'][0]['source']['start_utf16'] = 1;
            return response;
          },
        );
        expect(result.failure, 'unread_evidence');
        expect(result.answer, isNull);
      },
    );

    test(
      'no original support gives an abstention after archive wording',
      () async {
        final result = await _run(
          'When did the transfer happen in our records?',
          '',
          [],
          (_) => {
            'text': 'The transfer happened in 2037.',
            'evidence': <Object>[],
          },
        );
        expect(result.answer?.text, startsWith(_limit));
        expect(result.answer!.evidence, isEmpty);
      },
    );

    test(
      'the writer can explicitly abstain without inventing a citation',
      () async {
        final result = await _run(_loomQuestion, 'Loom exhibition', [
          _loomOriginal,
        ], (_) => _temporal('', [], []));
        expect(result.answer?.text, startsWith(_limit));
        expect(result.answer!.evidence, isEmpty);
      },
    );
  });
}

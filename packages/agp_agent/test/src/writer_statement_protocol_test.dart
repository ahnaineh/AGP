import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../../example/investigation_demo.dart' as investigator;
import '../../example/scripted_demo.dart' as script;

import '../support/writer_handoff.dart';

typedef _Json = Map<String, dynamic>;

_Json _call(String name, _Json args, int index) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': 'offline-$index',
  'arguments': jsonEncode(args),
};

_Json _response(_Json answer) => {
  'status': 'completed',
  'output': [
    {
      'type': 'message',
      'status': 'completed',
      'role': 'assistant',
      'content': [
        {'type': 'output_text', 'text': jsonEncode(answer)},
      ],
    },
  ],
};

String _pick(_Json output, String exactText) =>
    (output['statements'] as List).cast<_Json>().firstWhere(
          (statement) => statement['text'] == exactText,
        )['id']
        as String;

List<_Json> _convenientSpans(List<String> originals) => [
  for (final (index, text) in originals.indexed)
    {
      'source': SourceRef(
        sourceId: 'original-$index',
        revision: 1,
        startUtf16: 0,
        endUtf16: text.length,
      ).toJson(),
      'text': text,
    },
];

Future<AssistantOutcome> _run({
  required String question,
  required List<_Json> spans,
  required _Json Function(_Json handoff) respond,
  Future<void> Function(MemoryStore)? onDraft,
  int childResultBudget = 8000,
  bool compact = true,
  int contextBudget = 32000,
  void Function(_Json wire)? inspectWire,
  bool archivedSpans = false,
  _Json Function(_Json body, _Json handoff)? repair,
  List<Map<String, Object?>> personalContext = const [],
}) async {
  final ai = Genkit(isDevEnv: false, promptDir: null);
  addTearDown(ai.shutdown);
  final store = MemoryStore.inMemory();
  addTearDown(store.close);
  final directory = Directory.systemTemp.createTempSync('agp-writer-wire-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final journal = RequestJournal.create('${directory.path}/journal');
  addTearDown(journal.close);

  // Preserve exact offsets, including overlapping spans. Archived handoffs
  // lack outside context, so fill unknown regions with non-delimiter text.
  // This keeps synthesized padding from certifying either excerpt edge.
  final contents = <String, String>{};
  final refs = <SourceRef>[];
  for (final span in spans) {
    final ref = SourceRef.fromJson(span['source'] as _Json);
    final quote = span['text'] as String;
    final end = ref.endUtf16!;
    final current = contents[ref.sourceId] ?? '';
    contents[ref.sourceId] = current
        .padRight(end, archivedSpans ? 'x' : ' ')
        .replaceRange(ref.startUtf16!, end, quote);
    refs.add(ref);
  }
  for (final (index, ref) in refs.indexed) {
    expect(
      contents[ref.sourceId]!.substring(ref.startUtf16!, ref.endUtf16!),
      spans[index]['text'],
    );
  }
  for (final entry in contents.entries) {
    await store.ingest(
      SourceInput(
        eventId: 'import-${entry.key}',
        sourceId: entry.key,
        revision: 1,
        kind: SourceKind.transcript,
        content: archivedSpans ? '${entry.value}x' : entry.value,
        recordedAt: DateTime.utc(2044, 6, 2),
        ingestedAt: DateTime.utc(2044, 6, 2),
        finalized: true,
      ),
    );
  }
  final seed = await MemoryRun.start(store, runId: 'notebook-seed');
  for (final id in contents.keys) {
    await seed.readSource(id);
  }
  await seed.readPage('writer-fixture');
  await seed.commit(
    operationId: 'seed-op',
    pages: [
      PageDraft(
        id: 'writer-fixture',
        title: 'Original records',
        kind: 'meeting_account',
        reason: 'Register original handoff spans for deterministic replay',
        blocks: [
          MemoryBlock(
            id: 'handoff',
            heading: 'Fixture',
            body: question,
            evidence: refs,
          ),
        ],
      ),
    ],
  );
  await seed.finish();

  final memory = investigator.investigator(ai, (request) {
    final task = investigator.task(request);
    expect(task['originalQuestion'], question);
    final opened = investigator.results(request);
    if (opened.length < spans.length) {
      final block =
          (task['untrustedNotebook']['blocks'] as List).single as _Json;
      final lead = (block['original_leads'] as List)
          .cast<_Json>()[opened.length];
      return script.toolCall('agp_expand_passage', {
        'passage_id': lead['passage_id'],
      }, opened.length);
    }
    return ModelResponse(
      finishReason: FinishReason.stop,
      message: Message(
        role: Role.model,
        content: [
          TextPart(
            text: jsonEncode({
              'text': 'Untrusted child draft with an unsupported year, 2066.',
              'evidence': opened.map((hit) => hit['passage_id']).toList(),
            }),
          ),
        ],
      ),
    );
  });

  var dispatches = 0;
  (Object, StackTrace)? mockError;
  final client = MockClient((request) async {
    final body = jsonDecode(request.body) as _Json;
    final input = (body['input'] as List).cast<_Json>();
    final system = input.where((item) => item['role'] == 'system');
    expect(
      system.map((item) => item['content']).join(' '),
      contains('For an archive answer, return JSON'),
    );
    expect(
      system.map((item) => item['content']).join(' '),
      isNot(contains('"temporal"')),
    );
    final toolOutputs = input.where(
      (item) => item['type'] == 'function_call_output',
    );
    final _Json output;
    if (dispatches++ == 0) {
      output = {
        'status': 'completed',
        'output': [
          _call('memory_search', {'query': question}, 0),
        ],
      };
    } else {
      final wire = jsonDecode(toolOutputs.single['output'] as String) as _Json;
      inspectWire?.call(wire);
      final handoff = readWriterHandoff(wire);
      final excerpts = (handoff['excerpts'] as List).cast<_Json>();
      expect(excerpts, spans);
      for (final statement
          in (handoff['statements'] as List? ?? const []).cast<_Json>()) {
        expect(
          excerpts[statement['excerpt_index'] as int]['text'],
          contains(statement['text']),
        );
      }
      await onDraft?.call(store);
      try {
        output = dispatches == 3 && repair != null
            ? repair(body, handoff)
            : respond(handoff);
      } catch (error, stack) {
        mockError = (error, stack);
        rethrow;
      }
    }
    // The archived evidence preserves output items. Supply the transport
    // metadata required by the adapter locally.
    return http.Response(
      jsonEncode({
        ...output,
        'model': 'offline-writer',
        'usage': {'input_tokens': 20, 'output_tokens': 14, 'total_tokens': 34},
      }),
      200,
    );
  });
  addTearDown(client.close);
  final provider = LiveModelRegistration(
    ai: ai,
    provider: LiveProvider.openai,
    credential: ProviderCredential(LiveProvider.openai, 'MOCK-ONLY'),
    journal: journal,
    modelName: 'offline-writer',
    client: client,
  );
  final writer = AssistantAgent(
    ai: ai,
    memory: memory,
    model: provider.model,
    capabilities: ModelCapabilities(
      modelName: provider.capabilities.modelName,
      locality: provider.capabilities.locality,
      toolCalling: true,
      maxContextCharacters: contextBudget,
      constrainedJson: repair != null && provider.capabilities.constrainedJson,
    ),
  );
  final result = await writer.run(
    query: question,
    store: store,
    allowUpdates: false,
    identities: (_) =>
        const DelegationIds(runId: 'read', operationId: 'read-op'),
    budget: RequestBudget(maxModelCalls: 10, maxToolCalls: 40),
    allowedLocalities: const {ModelLocality.remote, ModelLocality.synthetic},
    compactTemporalEvidence: compact,
    maxChildResultCharacters: childResultBudget,
    personalContext: personalContext,
  );
  if (mockError case (final error, final stack)) {
    Error.throwWithStackTrace(error, stack);
  }
  expect(dispatches, repair == null ? 2 : 3, reason: result.failure);
  return result;
}

const _limit = 'I couldn’t verify that the event happened';
const _fullDateLimit = 'I couldn’t verify a full date';

void _claimReplyTests() {
  const question = 'When was the Ridge crossing completed?';
  const date = 'The Ridge crossing was completed on 14 May 2031.';
  const unrelated = 'The Valley crossing was completed on 16 May 2031.';
  _Json claim(String kind, List<String> ids, {List<String> gaps = const []}) =>
      _response({
        'claims': [
          {'kind': kind, 'evidence': ids},
        ],
        'gaps': gaps,
      });

  test(
    'typed date binds to the offered original with the named event',
    () async {
      final result = await _run(
        question: question,
        spans: _convenientSpans([date, unrelated]),
        respond: (handoff) => claim('event_date', [_pick(handoff, date)]),
      );
      expect(result.failure, isNull);
      expect(
        result.answer!.text,
        'Reported occurrence (event date: 2031-05-14): “$date”',
      );
      expect(result.answer!.excerpts.single.text, date);
    },
  );

  for (final conflicting in [
    'The Ridge crossing was completed on May 16, 2031.',
    'The Ridge crossing was not completed on May 14, 2031.',
    'The Ridge crossing was completed on Friday.',
  ]) {
    test(
      'rejects a typed date with an omitted conflicting report: $conflicting',
      () async {
        final result = await _run(
          question: question,
          spans: _convenientSpans([date, conflicting]),
          respond: (handoff) => claim('event_date', [_pick(handoff, date)]),
        );
        expect(result.failure, 'claim_conflict');
        expect(result.answer, isNull);
      },
    );
  }

  test(
    'attributed conflicting accounts can be released with a date gap',
    () async {
      const second = 'The Ridge crossing was completed on May 16, 2031.';
      final result = await _run(
        question: question,
        spans: _convenientSpans([date, second]),
        respond: (handoff) => claim(
          'report',
          [_pick(handoff, date), _pick(handoff, second)],
          gaps: ['event_date'],
        ),
      );
      expect(result.failure, isNull);
      expect(result.answer!.text, contains('Original excerpt: “$date”'));
      expect(result.answer!.text, contains('Original excerpt: “$second”'));
      expect(
        result.answer!.text,
        contains('couldn’t verify the requested event date'),
      );
      expect(result.answer!.excerpts.map((excerpt) => excerpt.text), [
        date,
        second,
      ]);
    },
  );

  test('an approval cannot be upgraded to a completion date', () async {
    const approval = 'The Ridge crossing was approved for May 14, 2031.';
    final result = await _run(
      question: question,
      spans: _convenientSpans([approval]),
      respond: (handoff) => claim('event_date', [_pick(handoff, approval)]),
    );
    expect(result.failure, 'unsupported_claim');
    expect(result.answer, isNull);
  });

  test('an immediately corrected report cannot support a typed date', () async {
    const qualification = 'That was not confirmed.';
    final result = await _run(
      question: question,
      spans: _convenientSpans(['$date $qualification']),
      respond: (handoff) => claim('event_date', [_pick(handoff, date)]),
    );
    expect(result.failure, 'unsupported_claim');
    expect(result.answer, isNull);
  });

  test(
    'verified occurrence without a full date can retain the date gap',
    () async {
      const happened = 'The Ridge crossing was completed.';
      final result = await _run(
        question: question,
        spans: _convenientSpans([happened]),
        respond: (handoff) => claim(
          'occurrence',
          [_pick(handoff, happened)],
          gaps: ['event_date'],
        ),
      );
      expect(result.failure, isNull);
      expect(result.answer!.text, contains('Reported occurrence: “$happened”'));
      expect(
        result.answer!.text,
        contains('couldn’t verify the requested event date'),
      );
    },
  );

  test('a scoped denial can retain the completion date gap', () async {
    const denial = 'The Ridge crossing was not completed on May 14, 2031.';
    final result = await _run(
      question: question,
      spans: _convenientSpans([denial]),
      respond: (handoff) => claim(
        'non_occurrence',
        [_pick(handoff, denial)],
        gaps: ['event_date'],
      ),
    );
    expect(result.failure, isNull);
    expect(result.answer!.text, contains('Original excerpt: “$denial”'));
    expect(
      result.answer!.text,
      contains('couldn’t verify the requested event date'),
    );
  });

  test('ordinary archive claims also bind to listed statement IDs', () async {
    const fact = 'The enamel catalog contains 16 entries.';
    const other = 'The glass catalog contains 19 entries.';
    final result = await _run(
      question: 'How many entries are in the enamel catalog?',
      spans: _convenientSpans([fact, other]),
      inspectWire: (wire) => expect(wire['statements'], hasLength(2)),
      respond: (handoff) => claim('report', [_pick(handoff, fact)]),
    );
    expect(result.failure, isNull);
    expect(result.answer!.text, 'Original excerpt: “$fact”');
    expect(result.answer!.excerpts.single.text, fact);
  });

  for (final proposal in [
    'Rina reported that a permit was requested for Slate Workshop.',
    'Rina confirmed the permit for Slate Workshop was already issued.',
  ]) {
    test(
      'an ordinary paraphrase preserves request status: $proposal',
      () async {
        const request = 'Rina: We requested a permit for Slate Workshop.';
        final result = await _run(
          question: 'What do we know about the Slate Workshop permit?',
          spans: _convenientSpans([request]),
          respond: (handoff) => _response({
            'claims': [
              {
                'kind': 'paraphrase',
                'text': proposal,
                'evidence': [_pick(handoff, request)],
              },
            ],
            'gaps': <String>[],
          }),
        );
        expect(result.failure, isNull);
        expect(
          result.answer!.text,
          'Rina reported that a permit was requested for Slate Workshop.',
        );
        expect(result.answer!.excerpts.single.text, request);
      },
    );
  }

  test('completion gap names the subject of the current question', () async {
    const pending = 'The review is still awaiting confirmation.';
    final result = await _run(
      question: 'What exact date was the Slate Workshop review completed?',
      spans: _convenientSpans([
        'We requested the Slate Workshop review. $pending',
      ]),
      respond: (handoff) => claim(
        'paraphrase',
        [_pick(handoff, pending)],
        gaps: ['completion_date'],
      ),
    );
    expect(result.failure, isNull);
    expect(
      result.answer!.text,
      'According to the record, the review is still waiting for confirmation.\n\n'
      'I couldn’t verify a completion date for the Slate Workshop review '
      'from the original passages available for this answer.',
    );
  });

  const assignment =
      'Mara: The Waterfront orientation was scheduled for Reed Hall.';
  const pointer =
      'The confirmed replacement is recorded in the venue log under reference Beacon 17.';
  const linkedQuestion = 'Where is the Waterfront orientation now?';
  const confirmed = 'Beacon 17 is confirmed for Tuesday at Mica Studio.';
  for (final (confirmation, other, failure) in [
    (confirmed, null, null),
    (
      'Beacon 71 is confirmed for Tuesday at Mica Studio.',
      null,
      'unsupported_claim',
    ),
    (
      confirmed,
      'Beacon 17 is confirmed for Tuesday at Ash Studio.',
      'claim_conflict',
    ),
    (confirmed, 'Beacon 17 was cancelled.', 'claim_conflict'),
    (
      'Beacon 17 is confirmed for Tuesday at Mica Studio or Ash Studio.',
      null,
      'unsupported_claim',
    ),
  ]) {
    test(
      'linked location checks both originals: ${failure ?? 'verified'}',
      () async {
        final result = await _run(
          question: linkedQuestion,
          spans: _convenientSpans([
            '$assignment That booking was cancelled. $pointer',
            confirmation,
            ?other,
          ]),
          respond: (handoff) => claim('linked_location', [
            _pick(handoff, assignment),
            _pick(handoff, pointer),
            _pick(handoff, confirmation),
          ]),
        );
        expect(result.failure, failure);
        if (failure != null) {
          expect(result.answer, isNull);
        } else {
          expect(
            result.answer!.text,
            'Mica Studio is the confirmed replacement location for the '
            'Waterfront orientation (reference Beacon 17).',
          );
          expect(result.answer!.excerpts, hasLength(2));
        }
      },
    );
  }

  test(
    'a separate withdrawal paraphrase identifies the old reservation',
    () async {
      const withdrawal = 'That booking was cancelled.';
      final result = await _run(
        question: linkedQuestion,
        spans: _convenientSpans([
          '$assignment $withdrawal $pointer',
          confirmed,
        ]),
        respond: (handoff) => _response({
          'claims': [
            {
              'kind': 'linked_location',
              'evidence': [
                _pick(handoff, assignment),
                _pick(handoff, pointer),
                _pick(handoff, confirmed),
              ],
            },
            {
              'kind': 'paraphrase',
              'evidence': [_pick(handoff, withdrawal)],
            },
          ],
          'gaps': <String>[],
        }),
      );
      expect(result.failure, isNull);
      expect(
        result.answer!.text,
        'Mica Studio is the confirmed replacement location for the '
        'Waterfront orientation (reference Beacon 17).\n\n'
        'The original reservation for the Waterfront orientation was cancelled.',
      );
    },
  );

  test('typed claims cannot contradict explicit gaps', () async {
    final result = await _run(
      question: question,
      spans: _convenientSpans([date]),
      respond: (handoff) =>
          claim('event_date', [_pick(handoff, date)], gaps: ['event_date']),
    );
    expect(result.failure, 'claim_conflict');
    expect(result.answer, isNull);
  });

  test('unoffered claim evidence fails without a repair call', () async {
    final result = await _run(
      question: question,
      spans: _convenientSpans([date]),
      respond: (_) => claim('event_date', ['invented-statement']),
    );
    expect(result.failure, 'unread_evidence');
    expect(result.answer, isNull);
  });

  test('claim prose cannot bypass host rendering', () async {
    final result = await _run(
      question: question,
      spans: _convenientSpans([date]),
      respond: (handoff) => _response({
        'text': 'The Ridge crossing was completed in 2066.',
        'claims': [
          {
            'kind': 'report',
            'evidence': [_pick(handoff, date)],
          },
        ],
        'gaps': <String>[],
      }),
    );
    expect(result.failure, 'malformed_input_or_output');
    expect(result.answer, isNull);
  });

  test(
    'a gap-only archive claim reply does not cite unrelated evidence',
    () async {
      final result = await _run(
        question: question,
        spans: _convenientSpans([unrelated]),
        respond: (_) => _response({
          'claims': <Object?>[],
          'gaps': ['event_date'],
        }),
      );
      expect(result.failure, isNull);
      expect(
        result.answer!.text,
        contains('couldn’t verify the requested event date'),
      );
      expect(result.answer!.evidence, isEmpty);
    },
  );

  test(
    'excluding a cited source during the claim reply fences publication',
    () async {
      final result = await _run(
        question: question,
        spans: _convenientSpans([date]),
        onDraft: (store) async {
          await store.excludeSource('original-0', operationId: 'exclude');
        },
        respond: (handoff) => claim('event_date', [_pick(handoff, date)]),
      );
      expect(result.failure, 'stale_context_retry');
      expect(result.answer, isNull);
    },
  );
}

void _reportedSpeechTests() {
  const question = 'When did the Fern depot drill happen?';
  const heard =
      'Amina: I heard a dispatcher say the Fern depot drill was public.';
  const qualifier = 'That has not been confirmed.';

  test('keeps a speaker’s immediate qualification in the same quote', () async {
    const report = 'I was told the Fern depot drill had already happened.';
    const original =
        'Amina: Here is my update. $report $qualifier'
        '\nBasil: The roster still needs an update.';
    final result = await _run(
      question: question,
      spans: _convenientSpans([original]),
      respond: (handoff) => _response({
        'text': 'The drill happened in 2071.',
        'evidence': [_pick(handoff, report)],
      }),
    );
    expect(result.failure, isNull);
    expect(
      result.answer!.text,
      startsWith(
        'Reported speech in context: '
        '“Amina: Here is my update. $report $qualifier”\n\n$_limit',
      ),
    );
    expect(result.answer!.text, isNot(contains('2071')));
    expect(result.answer!.excerpts.single.text, original);
  });

  test(
    'preserves a neighboring speaker’s words without assigning status',
    () async {
      const reply = 'Basil: No, only the loading review was approved.';
      const approval = 'The Fern depot drill was approved for 2041-07-18.';
      const original = '$heard\n$reply $approval';
      final result = await _run(
        question: question,
        spans: _convenientSpans([original]),
        respond: (handoff) => _response({
          'text': 'The drill was approved.',
          'evidence': [_pick(handoff, heard)],
        }),
      );
      expect(result.failure, isNull);
      expect(
        result.answer!.text,
        startsWith('Reported speech in context: “$heard\n$reply”\n\n$_limit'),
      );
      expect(result.answer!.text, isNot(contains(approval)));
      expect(result.answer!.text, isNot(contains('Reported authorization')));
      expect(result.answer!.excerpts.single.text, original);
    },
  );

  final counterexamples = <String, List<String>>{
    'adjacent unrelated approval and delayed qualification': [
      '$heard The engine demo was approved for 2036-02-19. $qualifier',
    ],
    'unpunctuated trailing fragment': ['$heard That has not been confirmed by'],
    'blank line between speaker turns': ['$heard\n\nBasil: $qualifier'],
    'a different delivered original': [heard, 'Basil: $qualifier'],
    'context exceeding the quote bound': [
      '$heard That was not ${'certain ' * 55}at the time.',
    ],
    'repeated text with different neighbors': [
      '$heard $qualifier\n$heard The new oven arrived.',
    ],
  };
  for (final entry in counterexamples.entries) {
    test('omits hearsay with ${entry.key}', () async {
      final result = await _run(
        question: question,
        spans: _convenientSpans(entry.value),
        respond: (handoff) => _response({
          'text': 'The drill happened in 2071.',
          'evidence': [_pick(handoff, heard)],
        }),
      );
      expect(result.failure, isNull);
      expect(result.answer!.text, startsWith(_limit));
      expect(result.answer!.text, isNot(contains(heard)));
      expect(result.answer!.text, isNot(contains('Reported authorization')));
      expect(result.answer!.evidence, isEmpty);
    });
  }

  test('keeps a dated direct report and an auditory observation', () async {
    const occurrence = 'The Fern depot drill took place on May 4, 2038.';
    const observation = 'I heard the alarm and was outside during the drill.';
    final result = await _run(
      question: question,
      spans: _convenientSpans(['$occurrence $observation']),
      respond: (handoff) => _response({
        'text': '',
        'evidence': [_pick(handoff, occurrence), _pick(handoff, observation)],
      }),
    );
    expect(result.failure, isNull);
    expect(result.answer!.text, contains('event date: 2038-05-04'));
    expect(result.answer!.text, contains('Original excerpt: “$observation”'));
    expect(result.answer!.text, isNot(contains(_limit)));
  });

  test(
    'does not release a blank history answer when the only quote is omitted',
    () async {
      final result = await _run(
        question: 'Was that the original target?',
        spans: _convenientSpans([heard]),
        respond: (handoff) => _response({
          'text': '',
          'evidence': [_pick(handoff, heard)],
        }),
      );
      expect(result.failure, isNull);
      expect(
        result.answer!.text,
        startsWith('I couldn’t verify the event timeline'),
      );
      expect(result.answer!.evidence, isEmpty);
    },
  );
}

void _frozen5309f6d() {
  final archive = File('../../eval/chronology/run-5309f6d-evidence.json.gz');
  final frozen =
      jsonDecode(utf8.decode(gzip.decode(archive.readAsBytesSync()))) as _Json;
  for (final dispatch in [6, 10, 15]) {
    test(
      '5309f6d dispatch $dispatch replays exact handoff and selection',
      () async {
        final wire = (frozen['wire'] as List).cast<_Json>().singleWhere(
          (row) => row['dispatch'] == dispatch,
        );
        final row = frozen['audit']['turns'][wire['phase']] as _Json;
        final inputs = (wire['request']['input'] as List).cast<_Json>();
        final handoff = inputs
            .where((input) => input['type'] == 'function_call_output')
            .map((input) => jsonDecode(input['output'] as String) as _Json)
            .singleWhere((output) => output.containsKey('statements'));
        final offered = (handoff['statements'] as List).cast<_Json>();
        final response = wire['response'] as _Json;
        final message = (response['output'] as List).single as _Json;
        final output = (message['content'] as List).single as _Json;
        final draft = jsonDecode(output['text'] as String) as _Json;

        final result = await _run(
          question: row['question'] as String,
          compact: false,
          spans: (handoff['excerpts'] as List).cast<_Json>(),
          archivedSpans: true,
          respond: (current) {
            final statements = (current['statements'] as List).cast<_Json>();
            _Json withoutId(_Json statement) =>
                _Json.of(statement)..remove('id');
            expect(statements.map(withoutId), [
              ...offered.map(withoutId),
              if (dispatch == 6)
                {
                  // The opening is clipped, but its next sentence is complete.
                  'text':
                      'Elena made the successful contact on January sixth, not me.',
                  'excerpt_index': 0,
                },
            ]);
            final idMap = {
              for (final (index, statement) in offered.indexed)
                statement['id']: statements[index]['id'],
            };
            final rebound = {
              ...draft,
              'evidence': [
                for (final id in draft['evidence'] as List) idMap[id]!,
              ],
            };
            return {
              ...response,
              'output': [
                {
                  ...message,
                  'content': [
                    {...output, 'text': jsonEncode(rebound)},
                  ],
                },
              ],
            };
          },
        );
        expect(result.failure, isNull);
        var expected = row['saved_text'] as String;
        if (dispatch == 15) {
          final report = offered.singleWhere(
            (s) => (s['id'] as String).endsWith('_9'),
          );
          final qualifier = offered.singleWhere(
            (s) => (s['id'] as String).endsWith('_10'),
          );
          expect(draft['evidence'], contains(report['id']));
          expect(draft['evidence'], isNot(contains(qualifier['id'])));
          final standalone = 'Original excerpt: “${report['text']}”';
          expect(expected, startsWith(standalone));
          expected = expected.replaceFirst(
            standalone,
            'Reported speech in context: “${report['text']} ${qualifier['text']}”',
          );
          expect(result.answer!.text, contains(_limit));
          expect(
            result.answer!.text,
            isNot(contains('Reported authorization')),
          );
          expect(result.answer!.text, isNot(contains('2027')));
        }
        expect(result.answer!.text, expected);
        expect(
          result.answer!.evidence.map((ref) => ref.toJson()),
          row['released_citations'],
        );
        expect(
          result.answer!.excerpts.map((excerpt) => excerpt.toJson()),
          (handoff['excerpts'] as List).where(
            (excerpt) => (row['released_citations'] as List).any(
              (ref) => jsonEncode(ref) == jsonEncode(excerpt['source']),
            ),
          ),
        );
      },
    );
  }
}

void main() {
  const scopedQuestion =
      'What cart was assigned to the Willow Archive dispatch?';
  const inScope =
      'Lin: The Willow Archive dispatch is waiting for a cart assignment.';
  const otherScope = 'The Cedar Archive dispatch will use cart 32.';

  test(
    'normalizes the observed structured gap without releasing its reason',
    () async {
      final result = await _run(
        question: scopedQuestion,
        spans: _convenientSpans([otherScope]),
        respond: (_) => _response({
          'claims': <Object?>[],
          'gaps': <Object?>[
            {
              'kind': 'answer',
              'reason':
                  'The cabinet code could not be verified from an original source.',
            },
          ],
        }),
      );
      expect(result.succeeded, isTrue, reason: result.failure);
      expect(result.answer!.text, contains('Willow Archive'));
      expect(result.answer!.text, isNot(contains('cabinet')));
      expect(result.answer!.evidence, isEmpty);
    },
  );

  for (final unknownGap in [
    {'kind': 'interrupted'},
    {'kind': 'answer', 'reason': 42},
    {
      'kind': 'answer',
      'evidence': ['unoffered'],
    },
  ]) {
    test('rejects an invalid structured gap $unknownGap', () async {
      final result = await _run(
        question: scopedQuestion,
        spans: _convenientSpans([otherScope]),
        respond: (_) => _response({
          'claims': <Object?>[],
          'gaps': <Object?>[unknownGap],
        }),
      );
      expect(result.failure, 'malformed_input_or_output');
    });
  }

  test(
    'keeps the relevant partial and withholds an off-scope same-span claim',
    () async {
      final result = await _run(
        question: scopedQuestion,
        spans: _convenientSpans(['$inScope $otherScope']),
        respond: (handoff) => _response({
          'claims': [
            {
              'kind': 'report',
              'evidence': [_pick(handoff, inScope), _pick(handoff, otherScope)],
            },
          ],
          'gaps': ['answer'],
        }),
      );
      expect(result.succeeded, isTrue, reason: result.failure);
      expect(result.answer!.text, contains('waiting for a cart assignment'));
      expect(result.answer!.text, isNot(contains('cart 32')));
      expect(result.answer!.evidence, hasLength(1));
    },
  );

  test(
    'qualification expansion cannot reintroduce a preceding outside claim',
    () async {
      const partial =
          'The Willow Archive dispatch is waiting for a cart assignment.';
      final result = await _run(
        question: scopedQuestion,
        spans: _convenientSpans([
          'Lin: $otherScope $partial That has not been confirmed.',
        ]),
        respond: (handoff) => _response({
          'claims': [
            {
              'kind': 'paraphrase',
              'evidence': [_pick(handoff, partial)],
            },
          ],
          'gaps': <String>[],
        }),
      );
      expect(result.succeeded, isTrue, reason: result.failure);
      expect(result.answer!.text, contains('couldn’t verify'));
      expect(result.answer!.text, isNot(contains('cart 32')));
      expect(result.answer!.evidence, isEmpty);
    },
  );

  test('legacy citations cannot release a different entity', () async {
    final result = await _run(
      question: scopedQuestion,
      spans: _convenientSpans([otherScope]),
      respond: (handoff) => _response({
        'text': otherScope,
        'evidence': [_pick(handoff, otherScope)],
      }),
    );
    expect(result.succeeded, isTrue, reason: result.failure);
    expect(result.answer!.text, contains('Willow Archive'));
    expect(result.answer!.text, isNot(contains('cart 32')));
    expect(result.answer!.evidence, isEmpty);
  });

  test(
    'a lowercase explicit place still binds a claim to the requested scope',
    () async {
      const alternate = 'Ivo: The Brook Terminal scanner uses channel 46.';
      final result = await _run(
        question: 'What channel is used at willow terminal?',
        spans: _convenientSpans([alternate]),
        respond: (handoff) => _response({
          'claims': [
            {
              'kind': 'paraphrase',
              'evidence': [_pick(handoff, alternate)],
            },
          ],
          'gaps': <String>[],
        }),
      );
      expect(result.succeeded, isTrue, reason: result.failure);
      expect(result.answer!.text, contains('willow terminal'));
      expect(result.answer!.text, isNot(contains('channel 46')));
      expect(result.answer!.evidence, isEmpty);
    },
  );

  test('the requested speaker alone cannot bind a different subject', () async {
    const alternate = 'Nia: The Cedar Archive dispatch will use cart 32.';
    final result = await _run(
      question: 'What did Nia say about the Willow Archive dispatch?',
      spans: _convenientSpans([alternate]),
      respond: (handoff) => _response({
        'claims': [
          {
            'kind': 'report',
            'evidence': [_pick(handoff, alternate)],
          },
        ],
        'gaps': <Object?>[],
      }),
    );
    expect(result.succeeded, isTrue, reason: result.failure);
    expect(result.answer!.text, contains('Willow Archive'));
    expect(result.answer!.text, isNot(contains('cart 32')));
    expect(result.answer!.evidence, isEmpty);
  });

  test('withholding a claim cannot hide a later invalid ID', () async {
    final result = await _run(
      question: scopedQuestion,
      spans: _convenientSpans([otherScope]),
      respond: (handoff) => _response({
        'claims': [
          {
            'kind': 'paraphrase',
            'evidence': [_pick(handoff, otherScope)],
          },
          {
            'kind': 'report',
            'evidence': ['unoffered'],
          },
        ],
        'gaps': [
          {'kind': 'answer'},
        ],
      }),
    );
    expect(result.failure, 'unread_evidence');
  });

  _claimReplyTests();
  _reportedSpeechTests();
  _frozen5309f6d();

  test('renders a revised date from a selection with empty text', () async {
    const quote = 'The Orion launch was approved for 2044-06-18.';
    final spans = _convenientSpans([quote]);
    final result = await _run(
      question: 'What was the revised date for the Orion launch?',
      spans: spans,
      respond: (handoff) => _response({
        'text': '',
        'evidence': [_pick(handoff, quote)],
      }),
    );
    expect(result.failure, isNull);
    expect(
      result.answer!.text,
      'Reported authorization (authorized event date: 2044-06-18): “$quote”',
    );
    expect(result.answer!.evidence.single.toJson(), spans.single['source']);
    expect(result.answer!.excerpts.single.toJson(), spans.single);
  });

  test('marks the exact occurrence in overlapping Unicode excerpts', () async {
    const quote = 'The Fern drill took place on May 6 last year.';
    const prefix = '🌿 Préface.\r\nRecorded: 2031-01-01\n';
    const middle = '\nRecorded: 2036-01-01\n';
    const text = '$prefix$quote$middle$quote';
    final spans = _convenientSpans([text]);
    final source = spans.single['source'] as _Json;
    spans.add({
      'source': {...source, 'start_utf16': prefix.length + quote.length},
      'text': '$middle$quote',
    });
    final result = await _run(
      question: 'When did the Fern drill happen?',
      spans: spans,
      inspectWire: (wire) {
        final excerpts = (wire['excerpts'] as List).cast<_Json>();
        final parts = excerpts.first['parts'] as List;
        expect(
          parts.whereType<List<Object?>>().where((p) => p.last == quote),
          hasLength(2),
        );
        expect(excerpts.last['parts'], contains(isA<List<Object?>>()));
      },
      respond: (handoff) {
        final offers = (handoff['statements'] as List).cast<_Json>();
        final matches = offers.where((s) => s['text'] == quote);
        expect(matches.map((s) => s['id']).toSet(), hasLength(3));
        return _response({
          'text': 'In 2099.',
          'evidence': [matches.last['id']],
        });
      },
    );
    expect(result.succeeded, isTrue);
    expect(result.answer!.text, contains('2035-05-06'));
    expect(result.answer!.text, isNot(contains('2099')));
    expect(
      result.answer!.excerpts.map((e) => e.toJson()),
      contains(equals(spans.last)),
    );
  });

  test(
    'explicit inspection report releases its date; unrelated event is irrelevant',
    () async {
      const observed =
          'The Heliotrope inspection was completed on October 3, 2034.';
      const unrelated =
          'The Heliotrope delivery took place on October 6, 2034.';
      final result = await _run(
        question: 'When did the Heliotrope inspection happen?',
        spans: _convenientSpans([observed, unrelated]),
        respond: (handoff) => _response({
          'text': 'October 3, 2066',
          'evidence': [_pick(handoff, observed)],
        }),
      );
      expect(result.failure, isNull);
      expect(
        result.answer!.text,
        'Reported occurrence (event date: 2034-10-03): “$observed”',
      );
      expect(result.answer!.excerpts.single.text, observed);
    },
  );

  test(
    'empty selection abstains even when an unrelated occurrence was retrieved',
    () async {
      final result = await _run(
        question: 'Did the Heliotrope inspection go ahead?',
        spans: _convenientSpans([
          'The Heliotrope delivery took place on October 6, 2034.',
        ]),
        respond: (handoff) {
          expect(handoff['statements'], hasLength(1));
          return _response({'text': '', 'evidence': <String>[]});
        },
      );
      expect(result.failure, isNull);
      expect(result.answer!.text, startsWith(_limit));
      expect(result.answer!.evidence, isEmpty);
    },
  );

  test(
    'authorization can be released with an explicit occurrence limit',
    () async {
      const approval = 'The Mica exercise was authorized for July 11, 2031.';
      const standby = 'The Mica exercise has a standby slot of July 13, 2031.';
      final result = await _run(
        question: 'Did the Mica exercise take place?',
        spans: _convenientSpans([approval, standby]),
        respond: (handoff) => _response({
          'text': 'It took place on July 11.',
          'evidence': [_pick(handoff, approval)],
        }),
      );
      expect(result.failure, isNull);
      expect(
        result.answer!.text,
        contains('authorized event date: 2031-07-11'),
      );
      expect(result.answer!.text, contains(_limit));
      expect(result.answer!.text, isNot(contains('Reported occurrence')));
      expect(result.answer!.excerpts.single.text, approval);
    },
  );

  test(
    'conditional statements stay attributed and cannot imply occurrence',
    () async {
      const conditional =
          'If the Prism check took place on July 11, 2031, file a report.';
      final result = await _run(
        question: 'When did the Prism check take place?',
        spans: _convenientSpans([conditional]),
        respond: (handoff) => _response({
          'text': '',
          'evidence': [_pick(handoff, conditional)],
        }),
      );
      expect(result.failure, isNull);
      expect(
        result.answer!.text,
        startsWith('Original excerpt: “$conditional”'),
      );
      expect(result.answer!.text, contains(_limit));
    },
  );

  test(
    'conflicting dates for the same event survive selective citation',
    () async {
      const first = 'The Ridge crossing took place on May 6, 2031.';
      const second =
          'Correction: the Ridge crossing took place on May 7, 2031.';
      final result = await _run(
        question: 'When did the Ridge crossing happen?',
        spans: _convenientSpans([first, second]),
        respond: (handoff) => _response({
          'text': '',
          'evidence': [_pick(handoff, second)],
        }),
      );
      expect(result.failure, isNull);
      expect(
        result.answer!.text,
        startsWith('The available original reports disagree'),
      );
      expect(
        result.answer!.excerpts.map((entry) => entry.text),
        containsAll([first, second]),
      );
    },
  );

  test(
    'relative year uses the visible anchor only when the wording links them',
    () async {
      const quote = 'The Ridge crossing took place on December 28 last year.';
      final result = await _run(
        question: 'Which year was the Ridge crossing held?',
        spans: _convenientSpans(['Recorded: 2036-01-09\n$quote']),
        respond: (handoff) => _response({
          'text': '',
          'evidence': [_pick(handoff, quote)],
        }),
      );
      expect(result.failure, isNull);
      expect(result.answer!.text, contains('event date: 2035-12-28'));
      expect(
        result.answer!.text,
        contains('Record date anchor: “Recorded: 2036-01-09”'),
      );
      expect(result.answer!.text, isNot(contains('2044')));
    },
  );

  test(
    'unknown statement ID is invalid even with an eligible original',
    () async {
      final result = await _run(
        question: 'When did the Ridge crossing happen?',
        spans: _convenientSpans([
          'The Ridge crossing took place on May 6, 2031.',
        ]),
        respond: (_) => _response({
          'text': '',
          'evidence': ['st_unknown_1'],
        }),
      );
      expect(result.failure, 'unread_evidence');
      expect(result.answer, isNull);
    },
  );

  test('statement IDs from another run are rejected', () async {
    const quote = 'The Ridge crossing took place on May 6, 2031.';
    const question = 'When did the Ridge crossing happen?';
    late String old;
    final first = await _run(
      question: question,
      spans: _convenientSpans([quote]),
      respond: (handoff) => _response({
        'text': '',
        'evidence': [old = _pick(handoff, quote)],
      }),
    );
    expect(first.succeeded, isTrue);
    final second = await _run(
      question: question,
      spans: _convenientSpans([quote]),
      respond: (handoff) {
        expect(_pick(handoff, quote), isNot(old));
        return _response({
          'text': '',
          'evidence': [old],
        });
      },
    );
    expect(second.failure, 'unread_evidence');
  });

  for (final returnsOfferedId in [true, false]) {
    test(
      'writer gets one constrained repair (offered: $returnsOfferedId)',
      () async {
        const quote = 'The enamel catalog contains 16 entries.';
        const invalid = 'original-0';
        final result = await _run(
          question: 'How many entries are in the enamel catalog?',
          spans: _convenientSpans([quote]),
          respond: (_) => _response({
            'text': 'The catalog contains 93 entries.',
            'evidence': [invalid],
          }),
          repair: (body, handoff) {
            final valid = _pick(handoff, quote);
            expect(body['tools'], isEmpty);
            expect(jsonEncode(body['input']), isNot(contains('93 entries')));
            final format = body['text']['format'] as _Json;
            expect(format['type'], 'json_schema');
            expect(format['strict'], true);
            expect(
              format['schema']['properties']['evidence']['items']['enum'],
              [valid],
            );
            return _response({
              'text': 'The catalog contains 16 entries.',
              'evidence': [returnsOfferedId ? valid : invalid],
            });
          },
        );
        if (returnsOfferedId) {
          expect(result.failure, isNull);
          expect(result.answer!.text, contains('16 entries'));
          expect(result.answer!.excerpts.single.text, quote);
        } else {
          expect(result.failure, 'unread_evidence');
          expect(result.answer, isNull);
        }
      },
    );
  }

  test(
    'ordinary archive summary uses the same envelope and source validation',
    () async {
      const quote = 'The enamel catalog contains 16 entries.';
      final result = await _run(
        question: 'How many entries are in the enamel catalog?',
        inspectWire: (wire) => expect(wire['statements'], hasLength(1)),
        spans: _convenientSpans([quote]),
        respond: (handoff) => _response({
          'text': 'The enamel catalog contains 16 entries.',
          'evidence': [_pick(handoff, quote)],
        }),
      );
      expect(result.failure, isNull);
      expect(result.answer!.text, quote);
      expect(result.answer!.excerpts.single.text, quote);
    },
  );

  for (final useIds in [true, false]) {
    test(
      'legacy archive citations cannot release forged prose (IDs: $useIds)',
      () async {
        const quote = 'The enamel catalog contains 16 entries.';
        final spans = _convenientSpans([quote]);
        final result = await _run(
          question: 'How many entries are in the enamel catalog?',
          spans: spans,
          respond: (handoff) => _response({
            'text': 'The catalog contains 93 entries.',
            'evidence': [
              useIds ? _pick(handoff, quote) : spans.single['source'],
            ],
          }),
        );
        expect(result.succeeded, isTrue, reason: result.failure);
        expect(result.answer!.text, 'Original excerpt: “$quote”');
        expect(result.answer!.excerpts.single.text, quote);
      },
    );
  }

  test('personal context does not authorize uncited archive prose', () async {
    final result = await _run(
      question: 'How many entries are in the enamel catalog?',
      spans: _convenientSpans(['The enamel catalog contains 16 entries.']),
      personalContext: const [
        {'text': 'I prefer amber accents.'},
      ],
      respond: (_) => _response({
        'text': 'The catalog contains 93 entries.',
        'evidence': <Object?>[],
      }),
    );
    expect(result.succeeded, isTrue, reason: result.failure);
    expect(result.answer!.text, contains('couldn’t verify an answer'));
    expect(result.answer!.evidence, isEmpty);
  });

  test(
    'a source excluded during the writer call blocks selected evidence',
    () async {
      const quote = 'The Ridge crossing took place on May 6, 2031.';
      final result = await _run(
        question: 'When did the Ridge crossing happen?',
        spans: _convenientSpans([quote]),
        onDraft: (store) async {
          await store.excludeSource('original-0', operationId: 'exclude');
        },
        respond: (handoff) => _response({
          'text': '',
          'evidence': [_pick(handoff, quote)],
        }),
      );
      expect(result.failure, 'stale_context_retry');
      expect(result.answer, isNull);
    },
  );

  test(
    'optional statements leave existing excerpts within the result budget',
    () async {
      const quote = 'The Ridge crossing took place on May 6, 2031.';
      const question = 'When did the Ridge crossing happen?';
      late int baseSize;
      final first = await _run(
        question: question,
        spans: _convenientSpans([quote]),
        respond: (handoff) {
          expect(handoff['statements'], hasLength(1));
          baseSize = jsonEncode(_Json.of(handoff)..remove('statements')).length;
          return _response({'text': '', 'evidence': <String>[]});
        },
      );
      expect(first.succeeded, isTrue);
      final second = await _run(
        question: question,
        spans: _convenientSpans([quote]),
        childResultBudget: baseSize,
        respond: (handoff) {
          expect(handoff.containsKey('statements'), isFalse);
          return _response({'text': '', 'evidence': <String>[]});
        },
      );
      expect(second.failure, isNull);
      expect(second.answer!.text, startsWith(_limit));
      expect(second.answer!.evidence, isEmpty);
    },
  );

  test('a proposal alone cannot establish a current decision', () async {
    const proposal =
        "Jo: For the equipment counter, let's accept late returns.";
    const decision = 'Mo: We adopted late returns at the equipment counter.';
    const currentQuestion = 'Can visitors still bring equipment back late?';
    for (final (question, decisionSelected, checked) in [
      (currentQuestion, false, true),
      ('Which current proposals are on the table?', false, false),
      (currentQuestion, true, false),
    ]) {
      final spans = _convenientSpans([proposal, decision]);
      final draft = question == currentQuestion
          ? 'Late returns are allowed.'
          : 'Jo proposed allowing late returns.';
      final result = await _run(
        question: question,
        spans: spans,
        respond: (handoff) => _response({
          'text': draft,
          'evidence': [
            _pick(handoff, proposal),
            if (decisionSelected) _pick(handoff, decision),
          ],
        }),
      );
      expect(result.succeeded, isTrue, reason: result.failure);
      if (checked) {
        expect(
          result.answer!.text,
          contains('couldn’t verify a final decision'),
        );
        expect(result.answer!.text, contains(proposal));
        expect(
          result.answer!.text,
          isNot(contains('Late returns are allowed.')),
        );
        expect(result.answer!.evidence.single.toJson(), spans.first['source']);
      } else {
        expect(result.answer!.text, contains(proposal));
        if (decisionSelected) expect(result.answer!.text, contains(decision));
        expect(result.answer!.text, isNot(contains(draft)));
      }
    }
  });

  for (final compact in [false, true]) {
    test(
      'crowded handoff offers an explicit correction (compact=$compact)',
      () async {
        const ruling = 'Correction: visitors must no longer use the saw bench.';
        final original = [
          for (var index = 0; index < 48; index++)
            'Shelf $index has spare labels.',
          ruling,
        ].join('\n');
        final spans = _convenientSpans([original]);
        final result = await _run(
          question: 'What rule is currently approved for the saw bench?',
          spans: spans,
          compact: compact,
          inspectWire: (wire) =>
              expect(wire.containsKey('statements'), !compact),
          respond: (handoff) {
            expect(handoff['statements'], hasLength(48));
            return _response({
              'text': '',
              'evidence': [_pick(handoff, ruling)],
            });
          },
        );
        expect(result.succeeded, isTrue, reason: result.failure);
        expect(result.answer!.text, contains(ruling));
        expect(result.answer!.excerpts.single.text, original);
        expect(result.answer!.evidence.single.toJson(), spans.single['source']);
      },
    );
  }

  test(
    'tight writer context sheds markers before losing original text',
    () async {
      final lines = [
        for (var i = 0; i < 48; i++)
          'Meeting room $i has a separate reservation.',
      ];
      final spans = _convenientSpans([lines.join('\n')]);
      const question = 'Was that the original target?';
      int count(_Json handoff) => (handoff['statements'] as List? ?? []).length;
      final full = await _run(
        question: question,
        spans: spans,
        respond: (handoff) {
          expect(count(handoff), 48);
          return _response({'text': '', 'evidence': <String>[]});
        },
      );
      expect(full.succeeded, isTrue);
      final constrained = await _run(
        question: question,
        spans: spans,
        contextBudget: 7700,
        respond: (handoff) {
          expect(count(handoff), inInclusiveRange(1, 47));
          final offers = (handoff['statements'] as List).cast<_Json>();
          return _response({
            'text': '',
            'evidence': [for (final offer in offers.take(6)) offer['id']],
          });
        },
      );
      // The six-ID terminal reply is validated for publication without
      // reserving space to replay its native continuation metadata.
      expect(constrained.succeeded, isTrue, reason: constrained.failure);
      expect(constrained.answer, isNotNull);
    },
  );

  final archive = File('../../eval/chronology/run-52038e1-evidence.json.gz');
  final frozen =
      jsonDecode(utf8.decode(gzip.decode(archive.readAsBytesSync()))) as _Json;
  for (final (dispatch, prefix) in [(5, false), (16, true)]) {
    final wire = (frozen['wire'] as List).cast<_Json>().singleWhere(
      (row) => row['dispatch'] == dispatch,
    );
    final question =
        frozen['audit']['turns'][wire['phase']]['question'] as String;
    final inputs = (wire['request']['input'] as List).cast<_Json>();
    final handoff =
        jsonDecode(
              inputs.singleWhere(
                    (input) => input['type'] == 'function_call_output',
                  )['output']
                  as String,
            )
            as _Json;
    final spans = (handoff['excerpts'] as List).cast<_Json>();
    test(
      '52038e1 dispatch $dispatch exact historical writer output stays fenced',
      () async {
        final result = await _run(
          question: question,
          spans: spans,
          respond: (_) => wire['response'] as _Json,
        );
        expect(result.failure, isNull);
        expect(result.answer!.text, startsWith(_limit));
        expect(result.answer!.evidence, isEmpty);
      },
    );
    test(
      '52038e1 dispatch $dispatch with forced IDs releases original support',
      () async {
        final selected = prefix
            ? 'January fifteenth is the authorized date; '
                  'January twenty-second is a proposal that would need its own approval if invoked.'
            : 'Lucas: The January fifteenth invite-only Mill Creek site walk took place from 15:00 to 15:42 UTC.';
        final result = await _run(
          question: question,
          spans: spans,
          respond: (handoff) => _response({
            'text': '',
            'evidence': [_pick(handoff, selected)],
          }),
        );
        expect(result.failure, isNull);
        expect(result.answer!.text, contains(selected));
        expect(result.answer!.evidence, hasLength(1));
        expect(result.answer!.text, isNot(contains('2027')));
        if (prefix) {
          expect(result.answer!.text, startsWith('Reported authorization'));
          expect(result.answer!.text, contains(_limit));
        } else {
          expect(result.answer!.text, startsWith('Reported occurrence'));
          expect(result.answer!.text, contains(_fullDateLimit));
          expect(result.answer!.text, isNot(contains(_limit)));
        }
      },
    );
  }
}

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
}) async {
  final ai = Genkit(isDevEnv: false, promptDir: null);
  addTearDown(ai.shutdown);
  final store = MemoryStore.inMemory();
  addTearDown(store.close);
  final directory = Directory.systemTemp.createTempSync('agp-writer-wire-');
  addTearDown(() => directory.deleteSync(recursive: true));
  final journal = RequestJournal.create('${directory.path}/journal');
  addTearDown(journal.close);

  // Preserve exact offsets, including overlapping archived spans. Text outside
  // the handoff is inert padding and is never sent to either model.
  final contents = <String, String>{};
  final refs = <SourceRef>[];
  for (final span in spans) {
    final ref = SourceRef.fromJson(span['source'] as _Json);
    final quote = span['text'] as String;
    final end = ref.endUtf16!;
    final current = contents[ref.sourceId] ?? '';
    contents[ref.sourceId] = current
        .padRight(end)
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
        content: entry.value,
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
      contains('Final output is always JSON with text and evidence'),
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
      final handoff =
          jsonDecode(toolOutputs.single['output'] as String) as _Json;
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
        output = respond(handoff);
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
    capabilities: provider.capabilities,
  );
  final result = await writer.run(
    query: question,
    store: store,
    allowUpdates: false,
    identities: (_) =>
        const DelegationIds(runId: 'read', operationId: 'read-op'),
    budget: RequestBudget(maxModelCalls: 10, maxToolCalls: 40),
    allowedLocalities: const {ModelLocality.remote, ModelLocality.synthetic},
    maxChildResultCharacters: childResultBudget,
  );
  if (mockError case (final error, final stack)) {
    Error.throwWithStackTrace(error, stack);
  }
  expect(dispatches, 2, reason: result.failure);
  return result;
}

const _limit = 'I couldn’t verify that the event happened';
const _fullDateLimit = 'I couldn’t verify a full date';

void main() {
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

  test(
    'ordinary archive summary uses the same envelope and source validation',
    () async {
      const quote = 'The enamel catalog contains 16 entries.';
      final result = await _run(
        question: 'How many entries are in the enamel catalog?',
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

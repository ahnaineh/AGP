import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../../example/delegation_demo.dart' as delegation;
import '../../example/investigation_demo.dart' as demo;
import '../../example/scripted_demo.dart' as fixture;

typedef _Json = Map<String, dynamic>;

_Json _call(String name, _Json input, [int index = 0]) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': 'mock-$index',
  'arguments': jsonEncode(input),
};

_Json _cite(List<Object?> evidence) => {
  'type': 'message',
  'role': 'assistant',
  'status': 'completed',
  'content': [
    {
      'type': 'output_text',
      'text': jsonEncode({'text': 'Original evidence.', 'evidence': evidence}),
    },
  ],
};

void main() {
  late Genkit ai;
  late MemoryStore store;
  late RequestJournal journal;

  setUp(() async {
    ai = Genkit(isDevEnv: false, promptDir: null);
    store = MemoryStore.inMemory();
    addTearDown(ai.shutdown);
    addTearDown(store.close);
    final dir = Directory.systemTemp.createTempSync('agp-child-citations-');
    addTearDown(() => dir.deleteSync(recursive: true));
    journal = RequestJournal.create('${dir.path}/journal');
    addTearDown(journal.close);
    await demo.seedNotebook(store);
  });

  String notebookLead(_Json task) =>
      task['untrustedNotebook']['blocks'][0]['original_leads'][0]['passage_id']
          as String;

  Future<AssistantOutcome> run(
    FutureOr<_Json> Function(_Json task, List<_Json> results) child, {
    int searches = 1,
    bool continueInvestigation = false,
    required List<_Json> handoffs,
  }) async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as _Json;
      final input = (body['input'] as List).cast<_Json>();
      final task =
          jsonDecode(
                input.singleWhere((m) => m['role'] == 'user')['content']
                    as String,
              )
              as _Json;
      final results = [
        for (final item in input)
          if (item['type'] == 'function_call_output')
            jsonDecode(item['output'] as String) as _Json,
      ];
      return http.Response(
        jsonEncode({
          'model': 'offline-citations',
          'status': 'completed',
          'output': [await child(task, results)],
          'usage': {
            'input_tokens': 20,
            'output_tokens': 14,
            'total_tokens': 34,
          },
        }),
        200,
      );
    });
    addTearDown(client.close);
    final registration = LiveModelRegistration(
      ai: ai,
      provider: LiveProvider.openai,
      credential: ProviderCredential(LiveProvider.openai, 'MOCK-ONLY'),
      journal: journal,
      modelName: 'offline-citations',
      client: client,
    );
    final memory = MemoryAgent(
      ai: ai,
      model: registration.model,
      capabilities: registration.capabilities,
      boundedPassages: true,
    );
    final writer = delegation.assistant(
      ai,
      memory,
      script: (request) async {
        final outputs = demo.results(request);
        if (outputs.isNotEmpty) handoffs.add(outputs.last);
        if (outputs.length == searches) {
          return fixture.answer(
            refs: [
              for (final ref in outputs.last['evidence'] as List)
                Map<String, Object>.from(ref as Map),
            ],
          );
        }
        return fixture.toolCall('memory_search', {
          'query': 'launch',
          if (continueInvestigation && outputs.isNotEmpty)
            'investigation_id': outputs.last['investigation_id'],
        }, outputs.length);
      },
    );
    return writer.run(
      query: 'Summarize the launch notes.',
      store: store,
      allowUpdates: false,
      identities: (i) => DelegationIds(runId: 'child-$i', operationId: 'op-$i'),
      budget: RequestBudget(maxModelCalls: 10, maxToolCalls: 70),
      allowedLocalities: {ModelLocality.synthetic, ModelLocality.remote},
    );
  }

  for (final expandedOnly in [false, true]) {
    test(
      'canonical handoff: ${expandedOnly ? 'expansion only' : 'search and expansion'}',
      () async {
        final handoffs = <_Json>[];
        final deliveries = <_Json>[];
        final result = await run((task, outputs) {
          if (outputs.isEmpty) {
            return _call('agp_search_passages', {
              'query': 'launch',
              'limit': 1,
            });
          }
          if (outputs.length == 1) {
            deliveries.add(outputs.single['hits'][0] as _Json);
            return _call('agp_expand_passage', {
              'passage_id': notebookLead(task),
            }, 1);
          }
          deliveries.add(outputs.last);
          return _cite([
            if (!expandedOnly) deliveries.first['citation_handle'],
            deliveries.last['citation_handle'],
          ]);
        }, handoffs: handoffs);
        expect(result.failure, isNull);
        expect(deliveries.map((hit) => hit['passage_id']), ['p1', 'p2']);
        expect(
          deliveries.map((hit) => hit['citation_handle']),
          everyElement(isA<String>()),
        );
        expect(deliveries.first['source'], isNot(deliveries.last['source']));
        final selected = expandedOnly ? [deliveries.last] : deliveries;
        expect(handoffs.single['evidence'], [
          for (final hit in selected) hit['source'],
        ]);
        expect(handoffs.single['excerpts'], [
          for (final hit in selected)
            {'source': hit['source'], 'text': hit['text']},
        ]);
        expect(jsonEncode(handoffs.single), isNot(contains('citation_handle')));
      },
    );
  }

  for (final kind in [
    'legacy',
    'shortened',
    'navigation',
    'unseen',
    'discovery',
  ]) {
    test('child citation wire: $kind', () async {
      final handoffs = <_Json>[];
      final result = await run((task, outputs) {
        if (kind == 'discovery') return _cite([notebookLead(task)]);
        if (outputs.isEmpty) {
          return _call('agp_search_passages', {'query': 'launch', 'limit': 1});
        }
        final hit = outputs.single['hits'][0] as _Json;
        final ref = hit['source'] as _Json;
        final handle = hit['citation_handle'] as String;
        return _cite([
          switch (kind) {
            'legacy' => ref,
            'shortened' => {
              ...ref,
              'end_utf16': (ref['start_utf16'] as int) + 51,
            },
            'navigation' => hit['passage_id'],
            _ => '${handle.split('.').first}.99',
          },
        ]);
      }, handoffs: handoffs);
      if (kind == 'legacy') {
        expect(result.failure, isNull);
        expect(result.answer!.excerpts.single.text, demo.originalText);
      } else {
        expect(result.failure, 'child_unread_evidence');
        expect(result.answer, isNull);
        expect(handoffs, isEmpty);
      }
    });
  }

  for (final continued in [false, true]) {
    test(
      'replayed handle rejected in a ${continued ? 'continued' : 'new'} investigation',
      () async {
        final handoffs = <_Json>[];
        final deliveries = <_Json>[];
        final result = await run(
          (task, outputs) {
            final hints = task['untrustedInvestigationHints'] as _Json?;
            expect(hints != null, continued && deliveries.isNotEmpty);
            if (outputs.isEmpty) {
              final lead = hints == null
                  ? notebookLead(task)
                  : hints['checked_passages'][0]['passage_id'] as String;
              return _call('agp_expand_passage', {'passage_id': lead});
            }
            deliveries.add(outputs.single);
            return _cite([deliveries.first['citation_handle']]);
          },
          searches: 2,
          continueInvestigation: continued,
          handoffs: handoffs,
        );
        expect(result.failure, 'child_unread_evidence');
        expect(result.answer, isNull);
        expect(handoffs, hasLength(1));
        expect(deliveries, hasLength(2));
        expect(deliveries.first['source'], deliveries.last['source']);
        expect(deliveries.first['passage_id'], deliveries.last['passage_id']);
        expect(
          deliveries.first['citation_handle'],
          isNot(deliveries.last['citation_handle']),
        );
      },
    );
  }

  test('a current handle still requires source revalidation', () async {
    final handoffs = <_Json>[];
    final result = await run((task, outputs) async {
      if (outputs.isEmpty) {
        return _call('agp_expand_passage', {'passage_id': notebookLead(task)});
      }
      await store.ingest(
        SourceInput(
          eventId: 'launch-revision-2',
          sourceId: 'source-launch',
          revision: 2,
          kind: SourceKind.transcript,
          content: 'The launch is Monday.',
          recordedAt: DateTime.utc(2026, 11, 10),
          ingestedAt: DateTime.utc(2026, 11, 11),
          finalized: true,
          reason: 'Correct the launch date',
        ),
      );
      return _cite([outputs.single['citation_handle']]);
    }, handoffs: handoffs);
    expect(result.failure, 'child_context_conflict');
    expect(result.answer, isNull);
    expect(handoffs, isEmpty);
  });
}

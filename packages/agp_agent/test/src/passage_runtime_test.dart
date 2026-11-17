import 'dart:async';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../example/scripted_demo.dart' as fixture;

void main() {
  late Genkit ai;
  late MemoryStore store;
  late MemoryRun run;
  setUp(() async {
    ai = Genkit(isDevEnv: false, promptDir: null);
    store = MemoryStore.inMemory();
    await store.ingest(
      SourceInput(
        eventId: 'event',
        sourceId: 'source-1',
        revision: 1,
        kind: SourceKind.transcript,
        content:
            'Undispatched beginning.\n'
            '${'Background narrative.\n' * 500}'
            'The launch is Friday.\n'
            '${'Background narrative.\n' * 500}'
            'Undispatched ending.',
        recordedAt: DateTime.utc(2026),
        ingestedAt: DateTime.utc(2026),
        finalized: true,
      ),
    );
    run = await MemoryRun.start(store, runId: 'bounded', readOnly: true);
  });
  tearDown(() async {
    await ai.shutdown();
    await store.close();
  });

  Future<AgentOutcome> search(
    FutureOr<ModelResponse> Function(ModelRequest) script,
  ) {
    final model = ai.defineModel(
      name: 'passage-test',
      fn: (request, _) async => script(request),
    );
    return MemoryAgent(
      ai: ai,
      model: model,
      capabilities: const ModelCapabilities(
        modelName: 'passage-test',
        locality: ModelLocality.synthetic,
        toolCalling: true,
        maxContextCharacters: 6000,
      ),
      boundedPassages: true,
    ).search(
      run: run,
      query: 'When is the launch?',
      budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 15),
      allowedLocalities: {ModelLocality.synthetic},
    );
  }

  test(
    'read-only model investigates a long original using exact bounded evidence',
    () async {
      final result = await search((request) {
        expect(request.tools!.map((tool) => tool.name), [
          'agp_search_passages',
          'agp_expand_passage',
        ]);
        final responses = request.messages
            .where((m) => m.role == Role.tool)
            .toList();
        switch (responses.length) {
          case 0:
            return fixture.toolCall('agp_search_passages', {
              'query': 'laucnh',
            }, 0);
          case 1:
            final output =
                responses.single.content.single.toolResponse!.output as Map;
            final hit = (output['hits'] as List).single as Map;
            expect(hit['fuzzy_match'], isTrue);
            expect(hit['text'], contains('The launch is Friday.'));
            expect(hit['text'], isNot(contains('Undispatched')));
            return fixture.toolCall('agp_expand_passage', {
              'passage_id': hit['passage_id'],
              'direction': 'after',
            }, 1);
          default:
            final expansion =
                responses.last.content.single.toolResponse!.output as Map;
            expect(expansion['text'], isNot(contains('Undispatched')));
            return fixture.answer();
        }
      });
      expect(result.failure, isNull);
      final ref = result.answer!.evidence.single;
      expect(run.hasPassageEvidence(ref), isTrue);
      expect(run.hasReadSource(ref), isFalse);
    },
  );

  test(
    'a guessed handle from a same-turn search does not authorize expansion',
    () async {
      final result = await search(
        (_) => ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(
            role: Role.model,
            content: [
              ...fixture
                  .toolCall('agp_search_passages', {'query': 'launch'}, 0)
                  .message!
                  .content,
              ...fixture
                  .toolCall('agp_expand_passage', {'passage_id': 'p1'}, 1)
                  .message!
                  .content,
            ],
          ),
        ),
      );
      expect(result.failure, 'unobserved_passage');
      expect(
        run.hasPassageEvidence(SourceRef(sourceId: 'source-1', revision: 1)),
        isFalse,
      );
    },
  );

  test('empty lookup does not authorize a citation', () async {
    final result = await search(
      (request) => request.messages.any((message) => message.role == Role.tool)
          ? fixture.answer()
          : fixture.toolCall('agp_search_passages', {'query': 'unknowable'}, 0),
    );
    expect(result.failure, 'unread_evidence');
  });

  test('a correction after delivering a passage suppresses release', () async {
    final result = await search((request) async {
      if (!request.messages.any((message) => message.role == Role.tool)) {
        return fixture.toolCall('agp_search_passages', {'query': 'launch'}, 0);
      }
      await store.ingest(
        SourceInput(
          eventId: 'correction',
          sourceId: 'source-1',
          revision: 2,
          kind: SourceKind.transcript,
          content: 'The launch is Thursday.',
          recordedAt: DateTime.utc(2026),
          ingestedAt: DateTime.utc(2026),
          finalized: true,
          reason: 'Corrected launch date',
        ),
      );
      return fixture.answer();
    });
    expect(result.failure, 'context_conflict');
    expect(result.answer, isNull);
  });
}

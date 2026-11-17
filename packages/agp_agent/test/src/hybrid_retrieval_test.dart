import 'dart:async';
import 'dart:convert';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import '../../example/hybrid_delegation_demo.dart' as h;
import '../../example/scripted_demo.dart' as f;
import '../../example/delegation_demo.dart' as d;

class ProbeEncoder extends h.FixtureEncoder {
  Future<ProfileVector> Function(String)? onQuery;
  @override
  Future<ProfileVector> encodeQuery(String text) async {
    final callback = onQuery;
    if (callback == null) return super.encodeQuery(text);
    queries++;
    return callback(text);
  }
}

void main() {
  late Genkit ai;
  late MemoryStore store;
  late ProbeEncoder encoder;
  late RequestBudget budget;
  setUp(() async {
    ai = Genkit(isDevEnv: false, promptDir: null);
    store = MemoryStore.inMemory();
    encoder = ProbeEncoder();
    budget = RequestBudget(
      maxModelCalls: 10,
      maxToolCalls: 60,
      maxEncodingCalls: 2,
    );
    await store.ingest(f.syntheticSource());
  });
  tearDown(() async {
    await store.close();
    await ai.shutdown();
  });
  Future<void> index() async {
    await buildEmbeddingBatch(store, 'active', encoder);
    await store.activateEmbeddingGeneration('active');
  }

  HybridRetrievalCapability capability({
    String generation = 'active',
    int maxQuery = 256,
    ModelLocality locality = ModelLocality.synthetic,
    Duration timeout = const Duration(seconds: 5),
  }) => HybridRetrievalCapability(
    encoder: encoder,
    generationId: generation,
    locality: locality,
    maxQueryCharacters: maxQuery,
    timeout: timeout,
  );
  Future<AssistantOutcome> run({
    HybridRetrievalCapability? cap,
    String query = 'shipment',
    String tool = 'agp_retrieve_sources',
    int? limit,
    CancellationToken? cancel,
    int childCap = 8000,
  }) => h.delegate(
    ai,
    store,
    h.hybridAgent(
      ai,
      cap ?? capability(),
      query: query,
      tool: tool,
      limit: limit,
    ),
    budget,
    cancel: cancel,
    childCap: childCap,
  );

  test(
    'main -> memory -> encoding -> hybrid -> exact cited result with partial coverage',
    () async {
      await index();
      await store.ingest(
        SourceInput(
          eventId: 'e2',
          sourceId: 's2',
          revision: 1,
          kind: SourceKind.transcript,
          content: 'Unindexed unrelated note.',
          recordedAt: DateTime.utc(2026),
          ingestedAt: DateTime.utc(2026),
          finalized: true,
        ),
      );
      expect(await store.findSources('shipment'), isEmpty);
      final result = await run();
      expect(result.failure, isNull);
      expect(result.answer!.evidence.single.sourceId, 'source-1');
      expect(result.answer!.evidence.single.revision, 1);
      expect(result.answer!.text, 'The launch is Friday.');
      expect(result.encodingCalls, 1);
      expect(budget.encodingCalls, 1);
      expect(encoder.queries, 1);
      final coverage = result.retrievalCoverage.single!;
      expect(coverage.indexed, 1);
      expect(coverage.eligible, 2);
      expect(coverage.complete, isFalse);
      expect(jsonEncode(result.toMetadata()), isNot(contains('Friday')));
    },
  );
  test(
    'no active index is honest lexical-only fallback without inference',
    () async {
      final result = await run(query: 'launch');
      expect(result.succeeded, isTrue);
      expect(result.retrievalCoverage, [null]);
      expect(encoder.queries, 0);
    },
  );
  test('literal tool remains independent of encoder and its budget', () async {
    await index();
    budget = RequestBudget(maxModelCalls: 10, maxToolCalls: 60);
    final result = await run(query: 'launch', tool: 'agp_find_sources');
    expect(result.succeeded, isTrue);
    expect(result.retrievalCoverage, isEmpty);
    expect(encoder.queries, 0);
  });
  test('hybrid tool unavailable without explicit capability', () async {
    final result = await h.delegate(ai, store, h.hybridAgent(ai, null), budget);
    expect(result.failure, 'child_unknown_tool');
    expect(encoder.queries, 0);
  });
  for (final scenario in [
    'input',
    'limit',
    'locality',
    'budget',
    'generation',
  ]) {
    test('$scenario rejects before query inference', () async {
      await index();
      if (scenario == 'budget') {
        budget = RequestBudget(maxModelCalls: 10, maxToolCalls: 60);
      }
      final result = await run(
        cap: capability(
          maxQuery: scenario == 'input' ? 2 : 256,
          locality: scenario == 'locality'
              ? ModelLocality.remote
              : ModelLocality.synthetic,
          generation: scenario == 'generation' ? 'other-generation' : 'active',
        ),
        limit: scenario == 'limit' ? 21 : null,
      );
      expect(
        result.failure,
        {
          'input': 'child_encoding_input_budget',
          'limit': 'child_malformed_input_or_output',
          'locality': 'child_embedding_policy',
          'budget': 'child_encoding_budget',
          'generation': 'child_profile_mismatch',
        }[scenario],
      );
      expect(encoder.queries, 0);
      expect(result.answer, isNull);
    });
  }
  for (final scenario in [
    'failure',
    'wrong-profile',
    'bad-vector',
    'policy',
    'source',
  ]) {
    test('$scenario during encoding cannot release an answer', () async {
      await index();
      encoder.onQuery = (_) async {
        if (scenario == 'failure') throw StateError('private provider failure');
        if (scenario == 'policy') await store.setPolicyVersion(1, 2);
        if (scenario == 'source') {
          await store.deleteSource('source-1', operationId: 'delete');
        }
        return ProfileVector(
          profileId: scenario == 'wrong-profile' ? 'wrong' : encoder.profile.id,
          values: scenario == 'bad-vector' ? [double.nan, 0] : [1, 0],
        );
      };
      final result = await run();
      expect(result.succeeded, isFalse);
      expect(result.answer, isNull);
      expect(result.encodingCalls, 1);
      expect(
        result.failure,
        {
          'failure': 'child_execution_failed',
          'wrong-profile': 'child_profile_mismatch',
          'bad-vector': 'child_invalid_vector',
          'policy': 'child_policy_denied',
          'source': 'child_context_conflict',
        }[scenario],
      );
    });
  }
  test(
    'pending query cancellation returns promptly and discards late result',
    () async {
      await index();
      final entered = Completer<void>();
      final pending = Completer<ProfileVector>();
      final cancel = CancellationController();
      encoder.onQuery = (_) {
        entered.complete();
        return pending.future;
      };
      final outcome = run(cancel: cancel.token);
      await entered.future;
      cancel.cancel();
      final result = await outcome.timeout(const Duration(seconds: 2));
      expect(result.answer, isNull);
      expect(result.failure, 'cancelled');
      final calls = budget.modelCalls;
      pending.complete(
        ProfileVector(profileId: encoder.profile.id, values: [1, 0]),
      );
      await Future<void>.delayed(Duration.zero);
      expect(budget.modelCalls, calls);
      expect(budget.encodingCalls, 1);
    },
  );
  test('query capability timeout bounds an unresponsive encoder', () async {
    await index();
    encoder.onQuery = (_) => Completer<ProfileVector>().future;
    final result = await run(
      cap: capability(timeout: const Duration(milliseconds: 10)),
    ).timeout(const Duration(seconds: 2));
    expect(result.failure, 'child_encoding_deadline');
    expect(result.answer, isNull);
  });
  MemoryAgent<dynamic> customMemory(
    Future<ModelResponse> Function(ModelRequest) script,
  ) {
    final model = ai.defineModel(
      name: 'preflight',
      fn: (request, _) => script(request),
    );
    return MemoryAgent(
      ai: ai,
      model: model,
      hybridRetrieval: capability(),
      capabilities: ModelCapabilities(
        modelName: model.name,
        locality: ModelLocality.synthetic,
        toolCalling: true,
        maxContextCharacters: 32000,
      ),
    );
  }

  test('policy change before tool dispatch prevents encoding', () async {
    await index();
    final memory = customMemory((_) async {
      await store.setPolicyVersion(1, 2);
      return f.toolCall('agp_retrieve_sources', {'query': 'shipment'}, 0);
    });
    final result = await h.delegate(ai, store, memory, budget);
    expect(result.failure, 'child_policy_denied');
    expect(encoder.queries, 0);
  });
  test(
    'whole batch validation prevents inference before a malformed sibling',
    () async {
      await index();
      final memory = customMemory(
        (_) async => ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(
            role: Role.model,
            content: [
              ...f
                  .toolCall('agp_retrieve_sources', {'query': 'shipment'}, 0)
                  .message!
                  .content,
              ...f
                  .toolCall('agp_retrieve_sources', {
                    'query': 'shipment',
                    'limit': 1000,
                  }, 1)
                  .message!
                  .content,
            ],
          ),
        ),
      );
      final result = await h.delegate(ai, store, memory, budget);
      expect(result.failure, 'child_malformed_input_or_output');
      expect(encoder.queries, 0);
    },
  );
  test(
    'matching generation name with incompatible profile rejects before encoding',
    () async {
      final foreign = EmbeddingProfile.fromJson({
        ...encoder.profile.toJson(),
        'model_revision': 'foreign',
      });
      await store.createEmbeddingGeneration('active', foreign);
      await store.putEmbedding(
        'active',
        sourceId: 'source-1',
        revision: 1,
        inputHash: EmbeddingIndexStore.inputHash(f.syntheticSource().content),
        vector: ProfileVector(profileId: foreign.id, values: [1, 0]),
      );
      await store.activateEmbeddingGeneration('active');
      final result = await run();
      expect(result.failure, 'child_profile_mismatch');
      expect(encoder.queries, 0);
    },
  );
  test('generation switch during inference invalidates the run', () async {
    await index();
    await buildEmbeddingBatch(store, 'replacement', encoder);
    encoder.onQuery = (_) async {
      await store.activateEmbeddingGeneration('replacement');
      return ProfileVector(profileId: encoder.profile.id, values: [1, 0]);
    };
    final result = await run();
    expect(result.failure, 'child_context_conflict');
    expect(result.answer, isNull);
  });
  test(
    'sequential children share the encoding budget without hidden retry',
    () async {
      await index();
      budget = RequestBudget(
        maxModelCalls: 20,
        maxToolCalls: 100,
        maxEncodingCalls: 1,
      );
      var child = 0;
      final result = await d
          .assistant(ai, h.hybridAgent(ai, capability()))
          .run(
            query: 'Investigate shipment',
            store: store,
            allowUpdates: false,
            identities: (_) => DelegationIds(
              runId: 'child-${child++}',
              operationId: 'unused-$child',
            ),
            budget: budget,
            allowedLocalities: {ModelLocality.synthetic},
          );
      expect(result.failure, 'child_encoding_budget');
      expect(result.answer, isNull);
      expect(encoder.queries, 1);
      expect(result.encodingCalls, 1);
      expect(budget.encodingCalls, 1);
    },
  );
  test('bounded child output fails closed', () async {
    await index();
    final result = await run(childCap: 10);
    expect(result.failure, 'child_result_budget');
    expect(result.answer, isNull);
  });
}

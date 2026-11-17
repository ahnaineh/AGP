import 'dart:convert';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'scripted_demo.dart' as f;
import 'delegation_demo.dart' as d;

/// Synthetic fixture only: fixed vectors test dispatch/provenance, not relevance.
class FixtureEncoder implements EmbeddingEncoder {
  @override
  final profile = EmbeddingProfile(
    modelArtifact: 'agent-mechanics-fixture',
    modelRevision: 'v1',
    runtime: 'dart-synthetic',
    quantization: 'none',
    dimensions: 2,
    normalization: 'none',
    preprocessing: 'fixture-v1',
    queryInstruction: '',
    documentInstruction: '',
  );
  int queries = 0;
  @override
  Future<ProfileVector> encodeDocument(String text) async =>
      ProfileVector(profileId: profile.id, values: [1, 0]);
  @override
  Future<ProfileVector> encodeQuery(String text) async {
    queries++;
    return ProfileVector(profileId: profile.id, values: [1, 0]);
  }
}

MemoryAgent<dynamic> hybridAgent(
  Genkit ai,
  HybridRetrievalCapability? capability, {
  String tool = 'agp_retrieve_sources',
  String query = 'shipment',
  int? limit,
}) {
  final model = ai.defineModel(
    name: 'hybrid-fixture',
    fn: (request, _) async {
      final outputs = request.messages.where((m) => m.role == Role.tool);
      if (outputs.isEmpty) {
        return f.toolCall(tool, {'query': query, 'limit': ?limit}, 0);
      }
      final output = outputs.last.content.single.toolResponse!.output;
      final hits = tool == 'agp_retrieve_sources'
          ? (output as Map)['hits'] as List
          : output as List;
      if (hits.isEmpty) {
        return ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(
            role: Role.model,
            content: [TextPart(text: '{"text":"","evidence":[]}')],
          ),
        );
      }
      // Derive the citation from the actual tool result, never the fixture ID.
      final input = (hits.first as Map)['input'] as Map;
      return f.answer(
        refs: [
          {
            'id': input['source_id'] as String,
            'revision': input['revision'] as int,
          },
        ],
      );
    },
  );
  return MemoryAgent(
    ai: ai,
    model: model,
    hybridRetrieval: capability,
    capabilities: ModelCapabilities(
      modelName: model.name,
      locality: ModelLocality.synthetic,
      toolCalling: true,
      maxContextCharacters: 32000,
    ),
  );
}

Future<AssistantOutcome> delegate(
  Genkit ai,
  MemoryStore store,
  MemoryAgent<dynamic> memory,
  RequestBudget budget, {
  CancellationToken? cancel,
  DateTime? deadline,
  int childCap = 8000,
}) => d
    .assistant(
      ai,
      memory,
      script: (request) async {
        if (!request.messages.any((m) => m.role == Role.tool)) {
          return f.toolCall('memory_search', {
            'query': 'When is the shipment?',
          }, 0);
        }
        final result =
            request.messages.last.content.single.toolResponse!.output as Map;
        return f.answer(
          refs: (result['evidence'] as List)
              .map((r) => Map<String, Object>.from(r as Map))
              .toList(),
        );
      },
    )
    .run(
      query: 'When is the shipment?',
      store: store,
      allowUpdates: false,
      identities: (_) =>
          const DelegationIds(runId: 'hybrid-child', operationId: 'unused'),
      budget: budget,
      allowedLocalities: {ModelLocality.synthetic},
      cancel: cancel,
      deadline: deadline,
      maxChildResultCharacters: childCap,
    );

Future<void> main() async {
  final store = MemoryStore.inMemory();
  final ai = Genkit(isDevEnv: false, promptDir: null);
  try {
    await store.ingest(f.syntheticSource());
    final encoder = FixtureEncoder();
    await buildEmbeddingBatch(store, 'fixture-generation', encoder);
    await store.activateEmbeddingGeneration('fixture-generation');
    // A new source makes serving coverage partial; lexical lookup still sees it.
    await store.ingest(
      SourceInput(
        eventId: 'second-event',
        sourceId: 'unindexed',
        revision: 1,
        kind: SourceKind.transcript,
        content: 'Other meeting notes.',
        recordedAt: DateTime.utc(2026, 11, 11),
        ingestedAt: DateTime.utc(2026, 11, 11),
        finalized: true,
      ),
    );
    if ((await store.findSources('shipment')).isNotEmpty) {
      throw StateError('Fixture must require vector retrieval');
    }
    final outcome = await delegate(
      ai,
      store,
      hybridAgent(
        ai,
        HybridRetrievalCapability(
          encoder: encoder,
          generationId: 'fixture-generation',
          locality: ModelLocality.synthetic,
          maxQueryCharacters: 256,
        ),
      ),
      RequestBudget(maxModelCalls: 8, maxToolCalls: 50, maxEncodingCalls: 1),
    );
    if (!outcome.succeeded ||
        outcome.answer!.evidence.single.sourceId != 'source-1' ||
        outcome.encodingCalls != 1 ||
        outcome.retrievalCoverage.single!.complete) {
      throw StateError(
        'Hybrid delegation verification failed: ${outcome.failure}',
      );
    }
    print(
      jsonEncode({
        'mode': 'synthetic_mechanics_only',
        'provider_calls': 0,
        'model_downloads': 0,
        'result': outcome.toMetadata(),
      }),
    );
  } finally {
    await store.close();
    await ai.shutdown();
  }
}

import 'dart:convert';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';

SourceInput syntheticSource() => SourceInput(
  eventId: 'event-1',
  sourceId: 'source-1',
  revision: 1,
  kind: SourceKind.transcript,
  content: 'The launch is Friday.',
  recordedAt: DateTime.utc(2026, 11, 10),
  ingestedAt: DateTime.utc(2026, 11, 10),
  finalized: true,
);

final evidence = [
  {'id': 'source-1', 'revision': 1},
];
Map<String, Object?> proposal() => {
  'pages': [
    {
      'id': 'launch',
      'title': 'Launch',
      'reason': 'Record launch timing',
      'blocks': [
        {
          'id': 'timing',
          'heading': 'Timing',
          'body': 'The launch is Friday.',
          'evidence': evidence,
          'inference': false,
        },
      ],
    },
  ],
};

ModelResponse toolCall(String name, Object? input, int turn) => ModelResponse(
  finishReason: FinishReason.stop,
  usage: GenerationUsage(inputTokens: 10, outputTokens: 5),
  message: Message(
    role: Role.model,
    content: [
      ToolRequestPart(
        toolRequest: ToolRequest(name: name, ref: 'call-$turn', input: input),
      ),
    ],
  ),
);
ModelResponse answer({List<Map<String, Object>>? refs}) => ModelResponse(
  finishReason: FinishReason.stop, // Deliberately unknown usage on final turn.
  message: Message(
    role: Role.model,
    content: [
      TextPart(
        text: jsonEncode({
          'text': 'The launch is Friday.',
          'evidence': refs ?? evidence,
        }),
      ),
    ],
  ),
);

/// Script derives its state from each request, so concurrent runs share no
/// mutable conversation counter. It verifies real Genkit tool-response history.
ModelResponse script(ModelRequest request) {
  final outputs = request.messages.where((m) => m.role == Role.tool).toList();
  final update = request.messages
      .where((m) => m.role == Role.user)
      .first
      .text
      .startsWith('Update');
  final turn = outputs.length;
  if (turn == 0) return toolCall('agp_find_sources', {'query': 'launch'}, turn);
  if (turn == 1) {
    final result = outputs.last.content.single.toolResponse!.output as List;
    final id = ((result.single as Map)['input'] as Map)['source_id'];
    return toolCall('agp_read_source', {'id': id, 'revision': 1}, turn);
  }
  if (update && turn == 2) {
    return toolCall('agp_read_page', {'id': 'launch'}, turn);
  }
  if (update && turn == 3) {
    return toolCall('agp_propose_pages', proposal(), turn);
  }
  return answer();
}

MemoryAgent<dynamic> scriptedAgent(
  Genkit ai, {
  ModelResponse Function(ModelRequest)? fn,
  ModelLocality locality = ModelLocality.synthetic,
  bool tools = true,
}) {
  final model = ai.defineModel(
    name: 'scripted',
    fn: (request, _) async => (fn ?? script)(request),
  );
  return MemoryAgent(
    ai: ai,
    model: model,
    capabilities: ModelCapabilities(
      modelName: model.name,
      locality: locality,
      toolCalling: tools,
      maxContextCharacters: 32000,
    ),
  );
}

Future<void> main() async {
  final store = MemoryStore.inMemory();
  final ai = Genkit(isDevEnv: false, promptDir: null);
  try {
    await store.ingest(syntheticSource());
    final agent = scriptedAgent(ai);
    final budget = RequestBudget(maxModelCalls: 12, maxToolCalls: 30);
    final search = await agent.search(
      run: await MemoryRun.start(store, runId: 'demo-search', readOnly: true),
      query: 'When is the launch?',
      budget: budget,
      allowedLocalities: {ModelLocality.synthetic},
    );
    final update = await agent.update(
      run: await MemoryRun.start(store, runId: 'demo-update'),
      query: 'Update launch notes',
      operationId: 'demo-commit',
      budget: budget,
      allowedLocalities: {ModelLocality.synthetic},
    );
    final page = await store.readPage('launch');
    if (!search.succeeded ||
        !update.succeeded ||
        page?.revision != 1 ||
        page?.page?.blocks.single.body != 'The launch is Friday.') {
      throw StateError('Synthetic demonstration failed');
    }
    print(
      jsonEncode({
        'mode': 'synthetic_registered_model',
        'search': search.toMetadata(),
        'update': update.toMetadata(),
        'verified_page_id': page?.pageId,
        'verified_revision': page?.revision,
      }),
    );
  } finally {
    await store.close();
    await ai.shutdown();
  }
}

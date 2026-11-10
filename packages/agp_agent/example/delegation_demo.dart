import 'dart:convert';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'scripted_demo.dart' as f;

ModelResponse repeatedSearch(ModelRequest request) {
  final outputs = request.messages.where((m) => m.role == Role.tool).toList();
  if (outputs.length < 2) {
    return f.toolCall('memory_search', {'query': 'launch'}, outputs.length);
  }
  return f.answer();
}

AssistantAgent<dynamic, dynamic> assistant(
  Genkit ai,
  MemoryAgent<dynamic> memory, {
  Future<ModelResponse> Function(ModelRequest)? script,
  String name = 'main',
}) {
  final model = ai.defineModel(
    name: name,
    fn: (request, _) async =>
        script == null ? repeatedSearch(request) : await script(request),
  );
  return AssistantAgent(
    ai: ai,
    model: model,
    memory: memory,
    capabilities: ModelCapabilities(
      modelName: model.name,
      locality: ModelLocality.synthetic,
      toolCalling: true,
      maxContextCharacters: 32000,
    ),
  );
}

Future<void> main() async {
  final store = MemoryStore.inMemory();
  final ai = Genkit(isDevEnv: false, promptDir: null);
  try {
    await store.ingest(f.syntheticSource());
    final memory = f.scriptedAgent(ai);
    final budget = RequestBudget(maxModelCalls: 30, maxToolCalls: 150);
    var invocation = 0;
    Future<AssistantOutcome> execute(
      AssistantAgent<dynamic, dynamic> agent, {
      bool update = false,
    }) => agent.run(
      query: 'Investigate launch',
      store: store,
      allowUpdates: update,
      identities: (_) => DelegationIds(
        runId: 'child-${invocation++}',
        operationId: 'operation-$invocation',
      ),
      budget: budget,
      allowedLocalities: {ModelLocality.synthetic},
    );
    final search = await execute(assistant(ai, memory));
    final update = await execute(
      assistant(
        ai,
        memory,
        name: 'writer',
        script: (_) async =>
            f.toolCall('memory_update', {'query': 'Update launch notes'}, 0),
      ),
      update: true,
    );
    // Own commits invalidate accumulated context. A fresh run may read the
    // resulting state; it must not replay the update to recover missing prose.
    final fresh = await execute(assistant(ai, memory, name: 'fresh-reader'));
    final page = await store.readPage('launch');
    if (!search.succeeded ||
        !fresh.succeeded ||
        update.failure != 'stale_context_retry' ||
        update.receipts.length != 1 ||
        page?.revision != 1 ||
        page?.page?.blocks.single.body != 'The launch is Friday.') {
      throw StateError('Delegation verification failed');
    }
    print(
      jsonEncode({
        'mode': 'synthetic_registered_delegation',
        'search': search.toMetadata(),
        'update': update.toMetadata(),
        'fresh_read': fresh.toMetadata(),
        'verified_page_id': page!.pageId,
        'verified_revision': page.revision,
      }),
    );
  } finally {
    await store.close();
    await ai.shutdown();
  }
}

import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';

import 'delegation_demo.dart' as delegation;
import 'scripted_demo.dart' as fixture;

const notebookText = 'Launch planning synthesis records a Friday target.';
const recentNote = 'The catering team selected reusable cups.';
const originalText =
    'Planning: The launch is Friday. Recording tail to keep out of startup.';

Future<void> seedNotebook(MemoryStore store) async {
  for (final (id, title, original, body) in [
    ('launch', 'Launch planning', originalText, notebookText),
    ('catering', 'Recent catering', 'Please order reusable cups.', recentNote),
  ]) {
    await store.ingest(
      SourceInput(
        eventId: 'event-$id',
        sourceId: 'source-$id',
        revision: 1,
        kind: SourceKind.transcript,
        content: original,
        recordedAt: DateTime.utc(2026, 11, 10),
        ingestedAt: DateTime.utc(2026, 11, 10),
        finalized: true,
      ),
    );
    final run = await MemoryRun.start(store, runId: 'synthesis-$id');
    await run.readSource('source-$id');
    await run.readPage(id);
    await run.commit(
      operationId: 'publish-$id',
      pages: [
        PageDraft(
          id: id,
          title: title,
          kind: 'meeting_account',
          reason: 'Publish the synthesized account',
          blocks: [
            MemoryBlock(
              id: 'decision',
              heading: 'Decision',
              body: body,
              evidence: [
                SourceRef(
                  sourceId: 'source-$id',
                  revision: 1,
                  startUtf16: 0,
                  endUtf16: original.indexOf('.') + 1,
                ),
              ],
            ),
          ],
        ),
      ],
    );
    await run.finish();
  }
}

Map<String, dynamic> task(ModelRequest request) =>
    jsonDecode(request.messages.firstWhere((m) => m.role == Role.user).text)
        as Map<String, dynamic>;

List<Map<String, dynamic>> results(ModelRequest request) => [
  for (final message in request.messages.where((m) => m.role == Role.tool))
    message.content.single.toolResponse!.output as Map<String, dynamic>,
];

MemoryAgent<dynamic> investigator(
  Genkit ai,
  ModelResponse Function(ModelRequest) script,
) {
  final model = ai.defineModel(
    name: 'scripted-investigator',
    fn: (request, _) async => script(request),
  );
  return MemoryAgent(
    ai: ai,
    model: model,
    boundedPassages: true,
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
    await seedNotebook(store);
    final deliveries = <Map<String, dynamic>>[];
    final memory = investigator(ai, (request) {
      final outputs = results(request);
      if (outputs.isEmpty) {
        final payload = task(request);
        final hints = payload['untrustedInvestigationHints'] as Map?;
        final List<dynamic> leads = hints == null
            ? payload['untrustedNotebook']['blocks'][0]['original_leads']
                  as List
            : hints['checked_passages'] as List;
        return fixture.toolCall('agp_expand_passage', {
          'passage_id': leads.first['passage_id'],
        }, 0);
      }
      return fixture.answer(
        refs: [Map<String, Object>.from(outputs.single['source'] as Map)],
      );
    });
    final assistant = delegation.assistant(
      ai,
      memory,
      script: (request) async {
        final outputs = results(request);
        if (outputs.isEmpty) {
          return fixture.toolCall('memory_search', {'query': 'launch'}, 0);
        }
        if (outputs.length == 1) {
          return fixture.toolCall('memory_search', {
            'query': 'Verify the original launch decision',
            'investigation_id': outputs.single['investigation_id'],
          }, 1);
        }
        deliveries.addAll(outputs);
        return fixture.answer(
          refs: [Map<String, Object>.from(outputs.last['evidence'][0] as Map)],
        );
      },
    );
    final outcome = await assistant.run(
      store: store,
      query: 'What was the launch target?',
      identities: (i) => DelegationIds(runId: 'read-$i', operationId: 'op-$i'),
      allowUpdates: false,
      allowedLocalities: {ModelLocality.synthetic},
      budget: RequestBudget(maxModelCalls: 8, maxToolCalls: 50),
    );
    if (!outcome.succeeded ||
        deliveries.length != 2 ||
        deliveries.first['investigation_id'] !=
            deliveries.last['investigation_id']) {
      throw StateError('Scripted continuation failed: ${outcome.failure}');
    }
    print(
      jsonEncode({
        'mode': 'scripted_offline',
        'continued_same_investigation': true,
        'checked_passages': deliveries.last['progress']['checked_passages'],
        'evidence': outcome.answer!.evidence
            .map((ref) => ref.toJson())
            .toList(),
        'model_calls': outcome.modelCalls,
        'tool_calls': outcome.toolCalls,
        'internal_operations': outcome.internalOperations,
      }),
    );
  } finally {
    await ai.shutdown();
    await store.close();
  }
}

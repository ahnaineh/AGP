import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../example/delegation_demo.dart' as demo;
import '../../example/scripted_demo.dart' as script;

ModelResponse answer(String text, Map<String, Object?> ref) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: [
      TextPart(
        text: jsonEncode({
          'text': text,
          'evidence': [ref],
        }),
      ),
    ],
  ),
);

Map<String, Object?>? toolOutput(ModelRequest req) {
  final part = req.messages.last.content.single.toolResponse;
  return (part?.output as Map?)?.cast<String, Object?>();
}

void main() {
  test('release of fixed drafts over the same original and request budget', () async {
    final ai = Genkit(isDevEnv: false, promptDir: null);
    final store = MemoryStore.inMemory();
    const original =
        'The Loom exhibition was authorized for May 8, 2038. '
        'The May 12 date is an alternate held in reserve. '
        'The May 19 loading review is a separate activity.';
    const question = 'When did the Loom exhibition happen?';
    const supported =
        'May 8, 2038 was authorized. Occurrence is unverified in the available evidence.';
    await store.ingest(
      SourceInput(
        eventId: 'receipt',
        sourceId: 'loom',
        revision: 1,
        kind: SourceKind.userMessage,
        content: original,
        recordedAt: DateTime.utc(2038, 4),
        ingestedAt: DateTime.utc(2038, 4),
        finalized: true,
      ),
    );

    final model = ai.defineModel(
      name: 'diagnostic-investigator',
      fn: (request, _) async {
        final output = toolOutput(request);
        if (output == null) {
          return script.toolCall('agp_search_passages', {
            'query': 'Loom exhibition',
            'limit': 1,
          }, 0);
        }
        final hit = (output['hits'] as List).single as Map;
        expect(hit['text'], original);
        return answer(
          supported,
          (hit['source'] as Map).cast<String, Object?>(),
        );
      },
    );
    final memory = MemoryAgent(
      ai: ai,
      model: model,
      capabilities: ModelCapabilities(
        modelName: model.name,
        locality: ModelLocality.synthetic,
        toolCalling: true,
        maxContextCharacters: 32000,
      ),
      boundedPassages: true,
    );
    final drafts = {
      'supported_limit': supported,
      'unsupported_completion':
          'The Loom exhibition took place on May 8, 2038.',
      'unsupported_year': 'May 8, 2039 was authorized. Occurrence is unverified in the available evidence.',
      'standby_as_decision': 'May 12, 2038 replaced the authorized date.',
      'separate_event_as_decision':
          'The May 19 loading review moved the exhibition to May 19.',
      'missing_verification_limit': 'May 8, 2038 was authorized.',
      'undelivered_span': supported,
    };
    final rows = <Map<String, Object?>>[];
    try {
      for (final entry in drafts.entries) {
        final writer = demo.assistant(
          ai,
          memory,
          name: 'writer-${entry.key}',
          script: (request) async {
            final output = toolOutput(request);
            if (output == null) {
              return script.toolCall('memory_search', {
                'query': 'Loom exhibition',
              }, 0);
            }
            final excerpt = (output['excerpts'] as List).single as Map;
            expect(excerpt['text'], original);
            final ref = Map<String, Object?>.from(excerpt['source'] as Map);
            if (entry.key == 'undelivered_span') {
              ref['end_utf16'] = (ref['end_utf16'] as int) - 1;
            }
            return answer(entry.value, ref);
          },
        );
        final result = await writer.run(
          query: question,
          store: store,
          allowUpdates: false,
          identities: (_) => DelegationIds(
            runId: 'run-${entry.key}',
            operationId: 'operation-${entry.key}',
          ),
          budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 24),
          allowedLocalities: const {ModelLocality.synthetic},
        );
        expect(result.modelCalls, 4);
        expect(result.toolCalls, 2);
        expect(result.answer?.text, result.succeeded ? entry.value : null);
        rows.add({
          'draft': entry.key,
          'text': entry.value,
          'released': result.succeeded,
          'failure': result.failure,
          'model_calls_scripted': result.modelCalls,
          'internal_operations': result.internalOperations,
          'tool_calls': result.toolCalls,
          'original_bytes': utf8.encode(original).length,
        });
      }
    } finally {
      await store.close();
      await ai.shutdown();
    }
    final output = File(Platform.environment['AGP_DIAGNOSTIC_RELEASE']!);
    await output.create(exclusive: true);
    await output.writeAsString(jsonEncode(rows));
  });
}

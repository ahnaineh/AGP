import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';

import 'scripted_demo.dart' show syntheticSource;

/// One question through the real assistant loop. Offline tests inject the
/// registration's transport; this helper never reads the environment.
Future<Map<String, Object?>> executeScenario(
  Genkit ai,
  LiveModelRegistration registration,
) async {
  final store = MemoryStore.inMemory();
  try {
    await store.ingest(syntheticSource());
    final outcome =
        await AssistantAgent(
          ai: ai,
          model: registration.model,
          capabilities: registration.capabilities,
        ).answer(
          run: await AnswerRun.start(store, runId: 'live-demo'),
          question: 'When is the launch? Cite the source.',
          budget: RequestBudget(
            maxModelCalls: registration.limits.maxRequests ?? 24,
          ),
          allowedLocalities: {ModelLocality.remote},
          deadline: DateTime.now().add(const Duration(seconds: 90)),
        );
    final cited =
        outcome.answer?.sources.any(
          (r) => r.sourceId == 'source-1' && r.revision == 1 && !r.historical,
        ) ==
        true;
    return {
      'passed': outcome.succeeded && cited,
      'outcome': outcome.toMetadata(),
      'citation_verified': cited,
      'http_attempts': registration.attemptedRequests,
    };
  } finally {
    await store.close();
  }
}

/// Reads OPENAI_API_KEY or GEMINI_API_KEY from the environment.
Future<void> main(List<String> args) async {
  if (args.length != 6 ||
      args[0] != '--provider' ||
      args[2] != '--model' ||
      args[4] != '--output') {
    stdout.writeln(
      'dart run example/live_provider_demo.dart --provider openai|gemini --model MODEL_ID --output UNIQUE_PATH',
    );
    exitCode = args.length == 1 && args.single == '--help' ? 0 : 64;
    return;
  }
  final provider = switch (args[1]) {
    'openai' => LiveProvider.openai,
    'gemini' => LiveProvider.gemini,
    _ => throw const AgentFailure('cli_provider'),
  };
  final output = File(args[5])..createSync(exclusive: true);
  final journal = RequestJournal.create('${output.path}.journal.jsonl');
  final ai = Genkit(isDevEnv: false, promptDir: null);
  try {
    final key =
        Platform.environment[provider == LiveProvider.openai
            ? 'OPENAI_API_KEY'
            : 'GEMINI_API_KEY'];
    if (key == null) throw const AgentFailure('missing_credential');
    final result = await executeScenario(
      ai,
      LiveModelRegistration(
        ai: ai,
        provider: provider,
        credential: ProviderCredential(provider, key),
        journal: journal,
        modelName: args[3],
      ),
    );
    output.writeAsStringSync('${jsonEncode(result)}\n', flush: true);
    stdout.writeln(jsonEncode(result));
    if (result['passed'] != true) exitCode = 1;
  } finally {
    journal.close();
    await ai.shutdown();
  }
  await stdout.flush();
  exit(exitCode);
}

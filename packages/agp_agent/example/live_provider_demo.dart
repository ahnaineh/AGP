import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';

import 'scripted_demo.dart' show syntheticSource;

/// Offline tests inject the registration's transport; this helper never reads
/// environment. A single registration and budget cover the entire scenario.
Future<Map<String, Object?>> executeScenario(
  Genkit ai,
  LiveModelRegistration registration,
  String mode,
) async {
  final store = MemoryStore.inMemory();
  try {
    await store.ingest(syntheticSource());
    final memory = MemoryAgent(
      ai: ai,
      model: registration.model,
      capabilities: registration.capabilities,
    );
    final budget = RequestBudget(
      maxModelCalls: registration.limits.maxRequests,
      maxToolCalls: 100,
    );
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    final allowed = {ModelLocality.remote};
    final AgentOutcome outcome;
    if (mode == 'assistant') {
      outcome =
          await AssistantAgent(
            ai: ai,
            model: registration.model,
            capabilities: registration.capabilities,
            memory: memory,
          ).run(
            query:
                'Use memory_search to find when the launch is. Ask the memory agent to read the original source. Answer with its exact citation.',
            store: store,
            identities: (i) => DelegationIds(
              runId: 'live-child-$i',
              operationId: 'live-operation-$i',
            ),
            allowUpdates: false,
            allowedLocalities: allowed,
            budget: budget,
            deadline: deadline,
          );
    } else {
      final run = await MemoryRun.start(
        store,
        runId: 'live-$mode',
        readOnly: mode == 'search',
      );
      outcome = mode == 'search'
          ? await memory.search(
              run: run,
              query:
                  'Find when the launch is. Search and read the original source; answer with its exact citation.',
              budget: budget,
              allowedLocalities: allowed,
              deadline: deadline,
            )
          : await memory.update(
              run: run,
              operationId: 'live-update',
              query:
                  'Read source-1 revision 1 and read page launch (which may be absent). Then propose page launch titled Launch, with block timing, heading Timing, body The launch is Friday., citing source-1 revision 1. Commit using agp_propose_pages and answer with exact citation.',
              budget: budget,
              allowedLocalities: allowed,
              deadline: deadline,
            );
    }
    final page = mode == 'update' ? await store.readPage('launch') : null;
    final citationsVerified =
        outcome.answer?.evidence.any(
          (r) => r.sourceId == 'source-1' && r.revision == 1 && !r.historical,
        ) ==
        true;
    final pageVerified =
        page?.revision == 1 &&
        page?.page?.blocks.any(
              (b) =>
                  b.body == 'The launch is Friday.' &&
                  b.evidence.any(
                    (r) => r.sourceId == 'source-1' && r.revision == 1,
                  ),
            ) ==
            true;
    final passed =
        outcome.succeeded &&
        citationsVerified &&
        (mode != 'update' || (outcome.receipts.isNotEmpty && pageVerified)) &&
        (mode != 'assistant' || outcome.modelCalls >= 4);
    return {
      'mode': mode,
      'passed': passed,
      'outcome': outcome.toMetadata(),
      'citations_verified': citationsVerified,
      if (mode == 'update') 'page_verified': pageVerified,
      'http_attempts': registration.attemptedRequests,
      'reserved_usd': registration.reservedDollars,
    };
  } finally {
    await store.close();
  }
}

/// Host injects only OPENAI_API_KEY or GEMINI_API_KEY into this process.
/// Output and its .journal.jsonl sibling must both be fresh paths.
Future<void> main(List<String> args) async {
  if (args.length == 1 && args.single == '--help') {
    stdout.writeln(
      'dart run example/live_provider_demo.dart --provider openai|gemini --mode search|update|assistant --output UNIQUE_PATH --model EXPLICIT_MODEL_ID',
    );
    return;
  }
  final options = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    if (i + 1 >= args.length ||
        !['--provider', '--mode', '--output', '--model'].contains(args[i]) ||
        options.containsKey(args[i])) {
      throw const AgentFailure('cli_arguments');
    }
    options[args[i]] = args[i + 1];
  }
  final provider = switch (options['--provider']) {
    'openai' => LiveProvider.openai,
    'gemini' => LiveProvider.gemini,
    _ => throw const AgentFailure('cli_provider'),
  };
  final mode = options['--mode'];
  if (!['search', 'update', 'assistant'].contains(mode) ||
      options['--output']?.isNotEmpty != true ||
      options['--model']?.isNotEmpty != true) {
    throw const AgentFailure('cli_arguments');
  }
  final output = File(options['--output']!)..createSync(exclusive: true);
  final journal = RequestJournal.create('${output.path}.journal.jsonl');
  final ai = Genkit(isDevEnv: false, promptDir: null);
  try {
    final key =
        Platform.environment[provider == LiveProvider.openai
            ? 'OPENAI_API_KEY'
            : 'GEMINI_API_KEY'];
    if (key == null) throw const AgentFailure('missing_credential');
    final registration = LiveModelRegistration(
      ai: ai,
      provider: provider,
      credential: ProviderCredential(provider, key),
      journal: journal,
      modelName: options['--model']!,
    );
    final result = await executeScenario(ai, registration, mode!);
    output.writeAsStringSync('${jsonEncode(result)}\n', flush: true);
    stdout.writeln(jsonEncode(result));
    if (result['passed'] != true) exitCode = 1;
  } catch (e) {
    final result = {
      'status': 'failed',
      'failure': e is AgentFailure ? e.code : 'runner_failed',
    };
    output.writeAsStringSync('${jsonEncode(result)}\n', flush: true);
    stdout.writeln(jsonEncode(result));
    exitCode = 1;
  } finally {
    journal.close();
    await ai.shutdown();
  }
  // This isolated CLI owns no background work once host transactions, stores,
  // journal and instrumentation are closed. A cancelled transport can leave
  // provider-side work or runtime handles pending: its charge stays unknown.
  // End the process after durable results and stdout, rather than hanging.
  await stdout.flush();
  exit(exitCode);
}

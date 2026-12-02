# agp_agent

Runs the meeting assistant as one Genkit tool loop. `AssistantAgent` takes an `AnswerRun`, a model, and a `RequestBudget`. It returns an `AssistantOutcome` with a validated `AssistantAnswer` or a failure. `LiveModelRegistration` registers provider adapters. The package also exports meeting synthesis helpers.

The model chooses search, meeting and source reads, summary reads, and any host-provided note or personal-memory reads. These tools are read-only by default. The host issues citation handles and validates exact source spans and optional table, timeline, or chart rows. The loop compacts context, permits bounded tool error recovery, and reserves a final turn when the budget runs low.

```dart
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';

Future<AssistantOutcome> ask(
  Genkit ai,
  LiveModelRegistration registration,
  MemoryStore memory,
  String runId,
  String question,
) async {
  return AssistantAgent(
    ai: ai,
    model: registration.model,
    capabilities: registration.capabilities,
  ).answer(
    run: await AnswerRun.start(memory, runId: runId),
    question: question,
    budget: RequestBudget(),
    allowedLocalities: {ModelLocality.remote},
  );
}
```

This host function accepts a previously configured remote model. The desktop persists a successful answer through the memory store's citation fence. From this directory, run `dart pub get --enforce-lockfile` and `dart test`. [Tool contract](../../docs/platform/agent-execution.md).

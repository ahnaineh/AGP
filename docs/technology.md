# Technology and package selection memo

Status: **Dart/Flutter, Drift and Genkit Dart core selected**. Checked 2026-11-09 against official documentation, pub.dev metadata and published Dart source. Genkit core was accepted following the review. No AGP dependencies have been installed. Temporary dependency checks and selected fake-model tests were run; no live model benchmarks or paid calls were made. Versions identify inspected releases, not pins. Detailed implementation policies remain proposals.

## Recommendation

Use **Genkit Dart core** as the selected model/tool runtime, behind application-owned interfaces. Use Dart for the memory engine, agent coordination, chat context management and isolated evaluation; Flutter supplies the desktop host and UI. Drift is the agreed database layer over SQLite. Native capture and local inference may use bindings or external runtimes without introducing another language into app-owned memory logic.

The application owns canonical transcripts, narrative memory, chat events, jobs, permissions and commit receipts. Framework messages and checkpoints are adapters or derived state. Changing orchestration packages should not require changing the meaning of memory.

Genkit is the final architectural recommendation from this review, not a claim of superior model-answer quality or measured production performance. The accepted choice follows this review. Its Dart core is GA; the higher-level Agents API is beta and its reviewed SessionStore interface is experimental. Initially evaluate core generation, tools, streaming and middleware rather than adopting its entire session framework. [Stability](https://genkit.dev/docs/dart/api-stability/), [Agents status](https://genkit.dev/docs/dart/agents/run/), [middleware](https://genkit.dev/docs/dart/middleware/).

## Candidates reviewed

| Package / inspected release | Useful capabilities | Fit and reservations for AGP |
| --- | --- | --- |
| [genkit 1.0.1](https://pub.dev/packages/genkit) | Dart model/tool abstraction, structured generation, streaming, middleware, cancellation and turn limits; separate provider plugins. | Selected core runtime. Core primitives fit our policy-owned engine. Do not assume every TypeScript feature or shared-site navigation link exists in Dart. Reviewed source did not expose a ready-made chat compactor meeting our requirements. |
| [langchain 0.9.0](https://pub.dev/packages/langchain) | Chains, agents, retrieval abstractions, document tools, summary and token-buffer memory. | Viable, especially for retrieval utilities. Supplied conversation-memory policies do not replace evidence-backed meeting memory or our chat event store. RAG does not require adopting its entire stack. |
| [dartantic_ai 3.4.2](https://pub.dev/packages/dartantic_ai) | Multi-provider agents, typed tools/results, streaming and caller-supplied history. | Strong lean alternative for the same experiment. Application still owns durable state and compaction; common interfaces do not guarantee provider parity. |
| [dart_agent_core 2.1.9](https://pub.dev/packages/dart_agent_core) | Agent lifecycle, subagents, compressor interface, episodic archive/retrieval, recording/replay and evaluation support. | Revisit if its lifecycle removes substantial work. Supplied compressor targets coding tasks; its prompt, trigger and summary format are not AGP defaults. |
| [llm_dart 0.10.7](https://pub.dev/packages/llm_dart) | Provider abstraction and capability interfaces. | Alternative underneath a custom bounded agent loop. More orchestration, persistence and recovery responsibility remains ours. |
| [adk_dart 2026.11.9](https://pub.dev/packages/adk_dart) | Broad agent/session/event surface and substantive compaction implementation. | Community Dart port; evaluate Dart-specific maintenance and Flutter compatibility separately from Google's other ADK implementations. Broad scope is not automatically beneficial. |

Dartantic is an independent Dart project inspired by Pydantic AI, not an official port or a guarantee of feature parity. Its author also describes deriving the initial provider compatibility layer from LangChain.dart. That history does not require adopting the full LangChain framework. [Author account](https://sellsbrothers.com/page/2).

Source observations informing the recommendation:

- LangChain's token buffer prunes its backing chat history; its summary memory progressively summarizes conversation. These can operate on a derived working view, but should not directly own canonical history we promise to preserve. Reviewed files: `lib/src/memory/token_buffer.dart` and `summary.dart` in the published release / [project](https://github.com/davidmigloz/langchain_dart).
- dart_agent_core's compressor archives summarized messages and retains a recent tail, with function-result boundary handling. Its default prompt describes a coding task and filesystem state. The configurable interface is useful; defaults do not establish correct meeting/chat compaction. Reviewed file: `lib/src/agent/context_compressor.dart` in the published release / [project](https://github.com/memex-lab/dart_agent_core).
- Genkit's `SessionStore.saveSnapshot` uses an atomic mutation contract. A Drift adapter would need reconciliation with application state; framework snapshots do not make external tool effects transactional. Reviewed file: `lib/src/ai/agents/session.dart` in the published release / [project](https://github.com/genkit-ai/genkit-dart).

## Providers and model independence

Validate one selected API model and one same-machine model during the first runtime integration. Genkit has Dart OpenAI, Anthropic and Google plugins. The reviewed OpenAI plugin uses Chat Completions and allows custom base URLs and model definitions: a possible route to compatible local servers, not proof of complete local-model support. [OpenAI plugin](https://pub.dev/packages/genkit_openai), [Anthropic plugin](https://pub.dev/packages/genkit_anthropic), [Google plugin](https://pub.dev/packages/genkit_google_genai).

Adapters should declare tool calling, structured output, streaming, cancellation, context window, token counting, usage reporting, embedding dimensions and locality. Preserve provider-specific opaque continuation data where necessary; not every message or reasoning artifact can be translated between providers. Unsupported features need a tested conversion or clear unsupported outcome. Context and tool-result budgets are application policy applied before every call.

Record actual/estimated/unknown usage and monetary cost separately. Cancellation does not prove remote computation or billing stopped. A localhost endpoint does not establish local-only inference; verify the selected route. [Ollama API](https://docs.ollama.com/api/introduction).

## Storage and embedding decisions

Drift/SQLite is selected. See [desktop storage](platform/storage-and-lifecycle.md) for files, database isolation and recovery, and [embedding lifecycle](platform/embedding-index.md) for the agreed single-local-model default and explicit index migration. Model execution and Responses integration are maintained in [providers](platform/models-and-providers.md).

## Completed comparison and rationale

The user clarified that the desired runtime is an adaptive model/tool loop, not a predefined workflow graph. The recommendation does not require Genkit flows, hosted services, its beta Agents API, or a graph of agent steps.

**Selected: Genkit core for AGP.** The deciding capability is direct interception of each model/tool call, combined with explicit run cancellation and a configurable turn bound. These are useful for app-owned context assembly, compaction, shared budgets, evidence policy and tracing even when models choose their own next steps.

- **Versus dartantic_ai:** Genkit exposes these controls directly through its standard generation API and middleware. In dartantic_ai 3.4.2, `Agent.sendStream` owns a `while (!state.done)` loop and exposes history/output schema but no general per-run cancellation-token or max-turn argument. Dartantic does offer extensible orchestrators, selected through providers, so these features are possible through additional wrappers/subclasses or lower-level model use. Genkit requires less adaptation at this critical boundary. Dartantic wins on ready-made provider API breadth, including OpenAI Responses and a dedicated Ollama integration.
- **Versus LangChain.dart:** Genkit's generation/tool/middleware surface matches the loop we need more directly than adopting chain/retriever/conversation-memory abstractions around a custom memory engine. This is a fit judgment, not a claim that LangChain forces fixed workflows or that its Dart package is abandoned.
- **Versus dart_agent_core:** This is a credible competitor with run limits, cancellation and model hooks too. Its stateful agent, persistence, episodic memory, compressor, planner and subagent facilities provide more of a ready-made assistant. AGP already needs independent Drift state and evidence-specific memory/compaction policies; Genkit core gives us the relevant runtime seam with fewer package-owned state conventions to integrate. The default coding-oriented compressor would be replaced either way. This comparison is about architecture, not measured binary size or speed.
- **Versus llm_dart/direct SDKs:** These are good provider layers, but we would build more of the repeated tool execution, middleware, streaming-event and stop-handling machinery. Genkit supplies those facilities while allowing our own state and policy. Direct SDK adapters remain appropriate for gaps in an individual provider plugin.
- **Versus adk_dart:** The broad community port introduces another substantial agent/session framework without a demonstrated AGP requirement that offsets adopting its conventions. It is not rejected as nonfunctional; its session and compaction code is substantive.

### Accepted costs of the recommendation

The inspected `genkit_openai` 1.0.1 plugin uses Chat Completions. The subsequent [Responses decision](platform/models-and-providers.md) records upstream blockers, the reasoning/tool limitation and the adapter fallback agreed after this review. OpenAI Responses-specific functionality needs a separately implemented/verified adapter; do not advertise that functionality through this plugin. Dartantic is ahead here. Likewise, compatible local serving is a route to implement and verify, not proof of equivalent local-model behavior.

Core cancellation is cooperative. The inspected OpenAI plugin model path does not wire `ctx.cancel` into its HTTP call. Runtime cancellation must therefore be distinguished from immediate transport abort and billing termination. Before shipping, implement/verify provider transport cancellation and timeouts where needed; test stopping subsequent tool execution separately. This is an identified integration gap, not a claim that cancellation is solved end to end.

Use stable Genkit core APIs; its beta Agents/session APIs are outside this recommendation. We still implement chat compaction, canonical histories, source-linked narrative memory, durable jobs and transaction receipts. No reviewed framework supplies those AGP semantics automatically.

### Verification performed

A temporary Dart project outside AGP resolved `genkit 1.0.1` and `dartantic_ai 3.4.2` on Dart 3.13.5. This proves dependency resolution in that environment, not Flutter/Windows packaging. Both packages were included only for the review, not as the proposed production stack.

Executed the published Genkit tests in `generate_cancel_test.dart`, `generate_test.dart`, `middleware_test.dart`, `generate_stream_test.dart`, and `tool_result_test.dart`: all 100 selected tests passed. These cover fake-model generation, tool execution, middleware across turns, streaming, turn limits and cooperative cancellation. Also executed Dartantic's selected fake-model empty-after-tools guard test: passed. Test counts are not a comparative quality score; the suites have different scope and were chosen to check specific findings.

No cloud/local model quality, real HTTP cancellation, Windows build, Flutter release build, memory synthesis quality or production latency was verified. Review logs and resolved versions were kept outside the repository; no app code, fixture contracts or repository dependencies changed.

### Implementation consequence

Proceed with Genkit core as the selected baseline and focus the first implementation on application-owned context/run boundaries, fake-model replay and the two memory tools. Add one chosen provider adapter, then validate a local model path. Integration checks now verify a concrete choice; another open-ended framework comparison is not proposed. The [chat/context draft](subsystems/chat/context-and-compaction.md) remains a proposal requiring design work.

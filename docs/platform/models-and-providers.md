# Models, providers and on-device inference

Status: **Genkit core, provider independence and same-machine inference agreed; adapters and concrete models still to select/implement**.

## Selected runtime and ownership

Use Genkit Dart core for model generation, adaptive tool execution, streaming and model/tool middleware. The model chooses its next tool calls; no predefined workflow graph is required. The application owns context assembly, histories, memory, jobs, permissions, budget allocation and commit receipts. Genkit's beta Agents/session APIs are not part of the selected baseline. See the [completed framework review](../technology.md).

Provider independence applies to foreground chat, Memory-agent calls, synthesis, transcription, embeddings, optional reranking and evaluation. These stages may use different models. A provider adapter declares capabilities instead of pretending every model supports identical tool calling, structured output, multimodal input, token counting, context size or cancellation. Specialized audio/inference adapters need not be forced through a chat abstraction.

## Meaning of local

Local means inference on the user's own machine. It may be an embedded native runtime through FFI or a helper process started and managed by the app. A user-operated local server may be an optional future integration, but a separately installed/configured Ollama server is not a product prerequisite. The exact runtime, CPU/GPU support, quantization, installation and packaging strategy remain open.

A localhost URL alone does not prove local inference: a local process can forward requests remotely. Verify execution mode and outbound behavior. Distinguish initial model downloads/updates from inference; once artifacts are present, the local inference path should operate offline. The app must show missing artifacts or unsupported hardware honestly rather than silently routing to a cloud model.

A fully local processing policy covers transcription, embeddings, chat, maintenance, reranking and any evaluation judge. Selecting local chat alone does not imply other independently configured stages are local. The initial embedding default is local regardless of the selected chat provider. See [policy](data-policy.md).

## Proposed adapter behavior

Declare supported operations, model/version identity, context limits, token-counting method, streaming/tool protocol, output validation support, usage fields, locality and cancellation semantics. Validate capabilities before offering a model for a task. A tested conversion may be used where native structured output is unavailable; it must preserve validation and bounded retries.

Store canonical application events rather than only provider conversation IDs. Keep necessary provider-specific opaque continuation data separately, tied to its provider/model and retention policy. Provider switching reassembles context and cannot invent compatibility between reasoning artifacts. No API model switch automatically changes the embedding index.

Budget each call including nested memory calls, compaction and retries. Differentiate an app stop, prevention of subsequent calls, interruption of an in-flight transport, and remote compute/billing termination. The reviewed Genkit core has cooperative cancellation; the inspected OpenAI plugin did not wire the token into its HTTP call. Transport abort/timeouts remain an explicit implementation check.

## OpenAI Responses decision

**Keep Genkit; do not switch to Dartantic solely for Responses support and do not build a speculative temporary adapter during the design phase.** When implementing OpenAI integration, inspect the released plugin. Use upstream Responses support if suitable; otherwise implement a narrowly scoped Responses model adapter behind the same runtime boundary when required by the selected model/features. Do not rely on an undated upstream promise.

Research checked in this conversation on 2026-11-09: [Dart provider tracker #120](https://github.com/genkit-ai/genkit-dart/issues/120) points to [Dart Responses issue #372](https://github.com/genkit-ai/genkit-dart/issues/372), which remains open and waits for the [JavaScript design #6002](https://github.com/genkit-ai/genkit/issues/6002). These are plans, not evidence of a released Dart implementation.

The gap is material for modern OpenAI reasoning/tool use. OpenAI's current migration guide states that from GPT-5.4, Chat Completions tool calling does not support reasoning effort other than `none`. Responses-only models also cannot be served by the inspected Chat Completions plugin. Recheck selected-model capabilities at implementation time; avoid a permanent hard-coded rule derived from a changing model catalog. [Migration guide](https://developers.openai.com/api/docs/guides/migrate-to-responses).

A Responses adapter needs correctly ordered streaming events, function-call IDs/results, reasoning-item round trips, structured output, usage, cancellation and explicit storage policy. Changing only the URL is insufficient. Preserve provider-specific opaque data without making it canonical meeting memory. Replace a custom adapter with upstream support only after equivalent behavior is verified.

This does not block a transcript-first memory implementation with fake models and supported provider/model pairs. It does block advertising unsupported OpenAI reasoning/tool combinations as working. Provider selection and any paid run budgets remain separate implementation decisions.

## First integration evidence

Demonstrate the same memory/chat service boundary with a fake model, one selected API model and one same-machine model. Check an actual multi-call tool interaction, validated output, bounded failure, cancellation and policy behavior. Local evaluation must occur early; an interface named local is not evidence of local execution. Exact models, cases and performance thresholds remain proposals.

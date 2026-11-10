# Live provider compatibility results

Observed on Linux x64, Dart 3.13.5, 2026-11-10. Adapter implementation `b587527`; native CLI shutdown correction `66257fd`. All inputs were synthetic meeting text. Keys were injected privately and never committed or included in prompts, output, or journals.

## OpenAI: gpt-6.1-terra

- **Search passed:** four HTTP/model requests; host verified source-1 revision 1 in the answer's citations.
- **Notebook update passed:** three requests; a real commit receipt changed `launch` to revision 1, and stored text/evidence verified.
- **First nested-assistant run did not pass:** seven requests. Six returned usage; the last was cancelled with unknown usage. The failure result and journal were written, but the process remained alive until the outer 150-second timeout killed it. No receipt was produced. This failure is retained, not counted as a successful answer.
- **Nested-assistant recheck passed after the CLI exit correction:** six requests through the compiled native executable; the main assistant delegated to the Memory agent and released the exact verified citation. Reasoning usage and encrypted continuation were exercised in this run.

The isolated CLI now exits explicitly after awaited host transactions/stores, instrumentation and journal close, and output flushes. This bounds the process lifecycle after a finished outcome. It does not claim to fix every underlying transport handle or stop remote computation.

## Gemini: gemini-3.8-flash

The key authenticated and the model appeared in its model list. A search attempt and a separate update attempt each returned **HTTP 503** on the first generation request. Neither produced an answer, a commit or reported usage. Further Gemini testing was stopped for this batch. There was no paid fallback or automatic request retry. Real Gemini tool execution remains unverified; offline protocol tests pass.

## Budget and usage

The user authorized up to $5 of OpenAI credit and Gemini free-tier calls only. Each OpenAI scenario was admitted against a persistent host ledger using the full $1.8144 per-run ceiling plus prior retained reservations. Completed attempts retained their reservations; unused request capacity could be released. No new run could reset the batch cap. The batch also capped total OpenAI generation attempts at 24.

Actual OpenAI attempts: **20**. Retained conservative reservation: **$1.1236825**. This includes the failed/cancelled attempt; its charge remains unknown. Across the 19 requests with reported usage, the provider reported 10,295 input tokens and 684 output tokens, with reasoning included in output totals. These are partial observed token totals, not a complete invoice. Actual account billing was not queried. No further OpenAI calls are planned in this first batch.

Gemini had two failed attempts and no reported usage. The adapter's numerical reservation for these is $0.088135 under its generic conservative profile, explicitly marked unverified for Gemini; **that is not a Gemini charge**. The user identified the project as free-tier, and Google documents free-tier availability for the selected model. Project billing configuration cannot be inferred solely from an API key.

Metadata-only results, immutable per-run request journals and the aggregate host ledger remain in ignored `eval/runs/live-batch-20261110/`. They are not credentials or real meeting content. The summary above records all attempts, including failures.

## Reproduce and verification

Use [the package guide](../../packages/agp_agent/README.md) for explicit credential injection and fresh output paths. For example, with the selected key already in the process environment:

```sh
cd packages/agp_agent
dart run example/live_provider_demo.dart --provider openai --mode search --output /absolute/fresh/result.json
dart build cli --target example/live_provider_demo.dart --output /tmp/agp-live-native
/tmp/agp-live-native/bundle/bin/live_provider_demo --help
```

Modes are `search`, `update`, and `assistant`; providers are `openai` and `gemini`. Running these commands again requires remaining budget authorization and a host aggregate admission check; the CLI cap is per invocation, not per account.

84 agent tests and 55 memory tests pass locally. Strict analysis, formatting and enforced lockfile checks pass. Both providers' three scenarios pass against injected offline HTTP fixtures. Independent review found one Gemini prompt-feedback parsing bug, fixed with blocked/unblocked regressions before live calls. Native build and live OpenAI nested execution pass. CI verifies Linux/Windows offline behavior and CLI help without keys or live inference.

These are compatibility checks for tool iteration, exact provenance and commit handling. They are not a semantic memory-quality benchmark, a proof of same-machine inference, background synthesis, durable chat or compaction. See [provider policy and limits](../platform/live-providers.md).

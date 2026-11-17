# Live provider integration

> Current desktop integration (2026-11-17): model IDs are user-supplied and have no default. The CLI requires `--model`. Earlier model profiles and live evaluation records below are historical, not current availability, price, quality or access guarantees. The [desktop checkpoint](../../apps/agp/README.md) was verified offline only; it did not access credentials or make live calls.

Implemented and locally validated on `feat/live-provider-integration`, following PR #3 (merged at `e3fd37c`). This checkpoint connects real remote models to the existing controlled Genkit main/Memory-agent execution boundary. It does not change the requirement for same-machine inference or add silent provider fallback.

## Selected profiles and authorization

The first profiles are OpenAI `gpt-6.1-terra` and Google `gemini-3.8-flash`. The user authorized model choice, synthetic-meeting testing, up to $5 of OpenAI credit for the first batch, and Gemini free-tier use only. Availability was checked through authenticated model-list requests; this establishes access to the listed models, not successful tool calling or account billing state.

Terra tool calling requires the Responses API. Genkit OpenAI 1.0.1 still uses Chat Completions, so this checkpoint implements a narrow Responses adapter. A narrow Gemini adapter shares the same admission/journal boundary. Genkit core and the application-owned agent loop remain unchanged. Retain provider-specific opaque continuation data when required. Credentials are injected by the host, never committed, logged, included in model prompts, or supplied to delegated development agents.

## First-batch limits

No automatic retries or paid fallback. Each request is bounded by serialized input bytes, maximum output tokens and a deadline. A request admission record must be durable before network dispatch; unknown or failed requests retain their reservation. Provider-reported usage is recorded separately from conservative reservations and actual account billing.

The first OpenAI batch is limited to at most 24 generation requests in total across scenarios and attempts, with at most 60,000 serialized request bytes and 2,048 output tokens per request. At short-context Standard pricing, reserve using $2.50/M input and $7.50/M output, including protocol overhead and opaque-reasoning allowance. Each default eight-request run reserves at most $1.8144. Before starting each run, admit that full ceiling only if prior retained reservations plus the ceiling remain under $5; also admit at most 24 attempted generation requests across the batch. Completed runs retain every actual request reservation; only unattempted capacity is released. Do not enable built-in paid tools, elevated service tiers, regional endpoints or unbounded continuation. If the implemented adapter cannot enforce these limits, do not run it. Failed calls count; the cap does not reset when a process restarts.

Gemini calls use the user's stated free-tier project and stop on quota exhaustion. An API key alone does not prove a billing tier; there is no claim that this application can override billing configured in the Google project. Do not enable billing, switch projects, or fall back to a paid endpoint/model.

## Evidence boundary

Use synthetic transcripts only. Exercise actual tool request/response iteration and validated notebook commits; distinguish model output, host rejection, successful commits and final released answers. Preserve the known `stale_context_retry` boundary after an own update rather than calling it a successful completed chat request. A few live examples verify compatibility, not memory quality at scale.

Sources checked on 2026-11-10: [Terra model and tool support](https://developers.openai.com/api/docs/models/gpt-6.1-terra), [OpenAI API pricing](https://developers.openai.com/api/docs/pricing), [Gemini 3.8 Flash](https://ai.google.dev/gemini-api/docs/models/gemini-3.8-flash), [Gemini pricing/free tier](https://ai.google.dev/gemini-api/docs/pricing), [Genkit OpenAI package](https://pub.dev/packages/genkit_openai), and [Genkit Google package](https://pub.dev/packages/genkit_google_genai). Published prices and availability must be checked again for future evaluation batches.

## Observed delivery

The [live results](../demos/live-providers.md) record OpenAI search, update and nested-assistant successes, one cancelled OpenAI run, and two Gemini HTTP 503 failures. Gemini model-list access was verified, but successful real Gemini tool execution is not yet established. Offline coverage exercises both protocols. The library admits per registration; the aggregate first-batch ledger was enforced by the host outside the CLI.

The standalone CLI exits after all awaited host operations close and durable output, journal and stdout are flushed. This prevents a cancelled provider transport from indefinitely keeping the isolated process alive; it does not establish remote billing cancellation. Long-running application transport lifecycle remains a separate host concern.

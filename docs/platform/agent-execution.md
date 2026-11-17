# Memory-agent execution boundary

This implementation connects Genkit Dart core to the existing host-owned memory run. It is a pure Dart package, `packages/agp_agent`, separate from persistence and the future Flutter shell. It uses registered model references; the application decides which provider and model to register. Genkit's beta Agents/session APIs are not used.

## Responsibilities

The Memory agent investigates through controlled tools, while the host owns operation IDs, read sets, page revisions, processing-policy fences and commit receipts. Search receives a read-only run. Updates receive a writable run and a host-selected operation ID. Source text and notebook prose remain untrusted model input.

Related memory invocations share a request budget for model and tool calls. Each invocation has its own context history and `MemoryRun`; it must not reuse a finished run. Locality and tool-calling capabilities are explicit trusted-adapter declarations. A locality mismatch fails before the model is called; the runtime does not switch providers. Declaring `sameMachine` is not evidence of actual local inference.

The runtime uses Genkit's generation and tool-message protocol with host-controlled tool dispatch. Models cannot supply raw SQL, policy versions, read sets or commit identities. The entire tool batch is validated before execution, and final output is parsed before use. A proposal can use only evidence and current page reads delivered on earlier model turns; sibling reads in the same batch do not authorize a write. All citations must have been read through the current invocation. Final citations recheck current and exact revisions; older revisions require an explicit historical flag. Notebook search discovers current titles/headings/prose and retains dependency fences, but does not authorize citing unseen originals. Reference validation cannot establish whether the cited passage supports the answer's wording.

## Context and cancellation

Context limits are measured in serialized UTF-16 code units and explicitly labelled as characters, not tokens. Provider-reported usage is retained when available; unknown usage is not reported as zero. This is the execution boundary for later token accounting and context compaction, not an implementation of persistent chat or compaction.

No model text is streamed to the user before the final memory release gate. Cancellation stops further host work and answer release. Model and opt-in read-only query-encoding waits race the supplied cancellation token/deadline; a late provider result cannot re-enter tool dispatch. Host transactions are awaited so completed receipts are retained. Calling MemoryRun.cancel alone is cooperative between awaited steps. Transport cancellation remains adapter-dependent and does not establish that remote compute or billing stopped. A commit that has already succeeded retains its real receipt even if the subsequent generation is cancelled or fails.

The Genkit instance is supplied by trusted host code. Its plugins, telemetry, middleware and transport settings remain the host's responsibility. The runtime is not a sandbox for arbitrary provider/plugin code.

## Verification boundary

Tests and the scripted demo register deterministic models with Genkit and exercise actual tool request/response round trips, memory reads and notebook commits. They make no network model calls. Synthetic locality is kept distinct from same-machine inference.

These checks establish runtime behavior: model/tool budgets, protocol validation, reference checks, policy fences and receipt handling. They do not establish semantic understanding, prompt-injection resistance, real provider cancellation, or working local model packaging. API/local model selection, paid-run budgets, semantic evaluation and background synthesis remain separate integration work.

The selected package version is pinned in the package lockfile. The upstream [Genkit package](https://pub.dev/packages/genkit) and its installed source describe the runtime API; the application-specific contract remains owned here.

## Current callable surface

`MemoryAgent.search` requires a fresh read-only run; `update` requires a fresh writable run plus a host-issued operation ID. Both accept a shared `RequestBudget`, allowed localities, an optional cancellation token/deadline and a context-character cap. The runtime returns an `AgentOutcome` with the gated answer, committed receipts, stable failure code and usage metadata. See the [package contract](../../packages/agp_agent/README.md).

The default controlled tools are `agp_find_sources` (literal), `agp_find_pages`, `agp_read_source`, `agp_read_page`, and update-only `agp_propose_pages`. An explicit `HybridRetrievalCapability` additionally offers `agp_retrieve_sources` through `MemoryRun.retrieve`, with a host-injected encoder bound to an active generation/profile, separate query-encoding allowance, input/locality checks, timeout and policy/snapshot fences. Missing-index lexical fallback and partial structural coverage are reported to both agent layers; encoding/profile failures fail closed. See the [capability contract](../../packages/agp_agent/README.md#opt-in-hybrid-source-retrieval) and [offline demo](../demos/hybrid-memory-agent.md). One update invocation can commit one atomic set of pages. The current final-answer protocol requires evidence for nonempty prose; a typed not-found/insufficient-evidence answer protocol remains future work. The [main-assistant delegation layer](assistant-delegation.md) now wires controlled `memory_search`/`memory_update` tools to these calls. Application-wide public schemas and background scheduling remain separate work.

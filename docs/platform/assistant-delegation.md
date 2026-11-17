# Main assistant and Memory-agent delegation

Implemented execution checkpoint on `feat/assistant-memory-delegation`, following the merged [Memory-agent runtime](agent-execution.md). This document scopes the execution boundary; it does not approve the draft application-wide schemas or implement persistent chat, compaction, providers, or background synthesis.

## Ownership and flow

The main assistant receives the user's request and can investigate through repeated semantic memory searches or request an evidence-backed notebook update. Each call starts a fresh MemoryRun and separate Memory-agent history. The child may execute multiple internal retrieval/read tools before returning its bounded answer, exact source references and committed receipts. Its internal transcript is not copied into the main context.

The application supplies both registered models, their capability/locality declarations, the memory library, processing policy and permission to update. Tool arguments express the requested investigation or update; they cannot grant permissions, choose a provider, set budgets, supply operation IDs or replace read sets. The Dart entry point is `AssistantAgent.run`; provider-valid wire names are `memory_search` and `memory_update`. Both accept only a nonempty `query`. See the [package guide](../../packages/agp_agent/README.md) for exact host arguments.

A single request budget covers the main model, every child model and host/tool work. Each agent also enforces its own admitted-context bound. The runtime has no recursive agent delegation or automatic retries. A failed or cancelled update cannot be retried simply because the final answer is missing: the caller must inspect actual receipts.

## Context validity crosses agent boundaries

A child's successful answer is evidence-bearing context, not a permanent authorization to reuse its text. Before every main-model dispatch and final release, the host checks the memory/policy snapshot that supplied that context. Exact source references alone cannot validate arbitrary summary prose: a notebook or another contributing source may have changed.

A store mutation during the request, including a committed child update, requires explicit handling of prior context. This checkpoint stops with `stale_context_retry` and retained receipts; it does not automatically rebuild or replay context. Silently advancing the snapshot and continuing with old summaries is prohibited. Conservative invalidation is an explicit limitation until finer-grained context dependencies are implemented.

Final source citations must have been delivered by successful child calls in the same request. The host rechecks their eligibility and revision, requiring an explicit historical flag for older revisions. Structural reference validation does not establish that the answer's prose is supported. Conversational output with no memory citations must not be counted as verified meeting knowledge.

## Failure boundaries

Validate an entire model tool batch before executing any child operation. Unknown tools, duplicate correlation IDs, malformed arguments and unauthorized updates must fail before an earlier call in that batch can mutate memory. Runtime failures after a valid dispatch still retain any completed receipts.

Cancellation/deadlines stop further dispatch and final answer release, including when a model ignores cancellation. Host transactions are awaited so their durable outcomes remain visible. Transport termination and billing remain provider concerns. Oversized context fails explicitly; no arbitrary history truncation or implicit compaction is performed.

## Verification target

Registered scripted main and Memory-agent models exercise the actual Genkit protocol and real memory store, without network inference. Acceptance checks cover repeated delegation, shared budget exhaustion, permission denial, context invalidation across calls, exact final citations, cancellation after commit, malformed batches and isolated request histories. The [native demo](../demos/assistant-delegation.md) reports actual receipts and final stored revisions, distinguishing successful answers from committed updates followed by a stopped request.

Real provider/local model behavior and semantic quality require separate measured runs. This checkpoint adds execution plumbing to the whole application; it does not complete the memory research or chat subsystem.

## Hybrid retrieval opt-in

The host may supply a Memory agent with an explicit [hybrid capability](../../packages/agp_agent/README.md#opt-in-hybrid-source-retrieval). The public `memory_search`/`memory_update` inputs remain unchanged. Children return structural retrieval coverage and limitations alongside their answer/evidence/receipts when hybrid retrieval completed, within the existing child-result cap. Query encodings share a separate request allowance across children; it defaults to zero. No semantic understanding, exhaustive absence search or same-machine inference is established by the [synthetic demo](../demos/hybrid-memory-agent.md).

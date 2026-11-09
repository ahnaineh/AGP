# Memory architecture and boundaries

Status: **proposed internal design under the agreed memory architecture**. See the [application architecture](../../architecture.md) for other subsystems. The source store and provider/job facilities below are shared application services consumed through the memory host boundary.

## Logical components

1. **Host adapter:** accepts transcript revisions or explicit user messages; supplies trusted identity, timezone, policy, causal request ID, and cancellation.
2. **Source store:** retains meetings, source revisions, speaker mappings, and media references. It supports direct reads without an embedding index.
3. **Memory gateway:** exposes only `memory.search` and `memory.update` to the main assistant; validates envelopes, attaches authorized context, allocates child budgets, and records receipts.
4. **Memory agent runtime:** performs bounded investigation or editing using internal tools. Search has no mutation capabilities. Update can propose edits but cannot bypass the commit service.
5. **Retrieval service:** exact, lexical, semantic, metadata, and link traversal over sources and narrative pages. It returns revisions and coverage limitations.
6. **Notebook store:** versioned pages/blocks, links, source dependencies, interpretations, historical relationships, and small orientation views.
7. **Commit service:** validates edits, evidence references, policies, source generations, and expected page revisions; commits an atomic change set and outbox jobs.
8. **Background scheduler:** chooses synthesis/reorganization jobs; uses the same agent, retrieval, and commit primitives under a separate maintenance budget.
9. **Provider adapters:** model generation, embeddings, optional reranking; enforce stage-specific outbound policy and normalized usage reports.
10. **Evaluation harness:** injects synthetic events, runs queries/updates/background ticks, inspects state and traces, and scores checkpoints without an application UI.

## Ownership boundaries

The application owns records, IDs, history, permissions, policies, scheduling, and action execution. Models own proposed interpretations and search plans. Framework-managed conversation checkpoints are not the authoritative meeting archive or notebook.

The main assistant owns the user's conversational task. The Memory agent owns scoped investigation and maintenance. The main assistant may call memory again when the first evidence package leaves a meaningful gap. Memory agents do not recursively spawn another Memory agent or call the public memory gateway; they use internal tools. This prevents unbounded delegation cycles.

External calendar, messaging, and reminder tools are not exposed to the Memory agent. The live insight component can propose an action; the host executes it under a separate authorization policy.

## Search sequence

1. Main assistant submits semantic query and optional scope.
2. Gateway resolves trusted context and current policy, allocates shared budget, records read snapshot/generation.
3. Memory agent reads orientation if helpful, searches pages and sources, expands passages, follows links, and checks newer evidence or contradictions.
4. Gateway validates returned references and rechecks source eligibility before releasing results.
5. Main assistant receives structured findings/evidence and writes a response or asks a more focused memory question.

## Update sequence

1. Host persists the triggering source message/transcript before requesting synthesis.
2. Gateway attaches available source refs and validates provenance category.
3. Memory agent reads the triggering evidence, relevant pages, prior sources, and current versions.
4. Agent proposes a change set; application validates it and commits atomically or returns conflict/unsupported status.
5. Source-linked updated pages are immediately readable. Outbox jobs refresh derived search indexes and other affected views.
6. Receipt reports committed revisions, visibility, unresolved questions, and remaining jobs. Accepted work is not reported as committed work.

## Background sequence

Scheduler coalesces new source revisions by scope. A job handles unprocessed meetings, affected pages, or a specific maintenance need. It can search beyond its initial candidates when justified. It checkpoints work and may yield when a foreground update changes its read set. It never owns a separate truth store or silently overwrites newer foreground edits.

## Independent engine boundary

The engine must run with only a source-event stream, provider adapters (including deterministic fakes), a local storage adapter, and a controllable clock. Recorder, ASR, calendar, Flutter, and authenticated third-party services must not be required for memory correctness tests.

Proposed internal responsibilities (final Dart package layout remains open): `domain`, `storage`, `retrieval`, `agents`, `maintenance`, `providers`, `gateway`, `evaluation`. Domain types and contracts must not import UI or provider-specific types. Component names describe responsibilities, not a requirement to deploy microservices.

## Bounded context

Four context classes are assembled per run: stable behavior instructions; small relevant orientation; live user/meeting context; fetched evidence. Maintain independent budgets for them. Never preload all pages or all transcripts. Tool results include enough source context to reason, but omit unrelated private material. Summaries assist navigation; transcript retrieval remains a separate route.

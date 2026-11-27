# Decision register

Status vocabulary: **Agreed** reflects the conversation; **Proposed baseline** is an implementation specification to review and test; **Open** needs evidence or a product decision; **Deferred** is outside the initial application scope or first subsystem implementation.

## Agreed application decisions

| ID | Status | Decision and rationale |
| --- | --- | --- |
| A01 | Agreed | Personal assistant first; Windows or Linux acceptable; product name Yari, selected by the user on 2026-11-27; repository/internal identifier AGP. |
| A02 | Agreed | Local and API models supported according to user-selected processing policy. |
| A12 | Agreed | Complete docs before product code; memory must be evaluated and optimized in isolation. |
| A13 | Agreed | Repository private; AGP is not the app name. |
| A14 | Agreed | Dart for app-owned logic and Flutter for desktop UI; native bindings/runtime components are acceptable where needed. |
| A15 | Agreed | Drift for the local database layer. File locations, media lifecycle, encryption and backup details still need design. |
| A16 | Agreed | Genkit Dart core is the model/tool runtime. Do not adopt its beta Agents/session APIs or require a workflow graph. |
| A17 | Agreed | Provider independence remains a requirement; canonical app data and context policy do not depend on provider conversation IDs. |
| A18 | Agreed | Local inference means the user's own machine, embedded or app-managed. A separately configured local server is not required. No silent cloud fallback in local-only processing. |
| A19 | Agreed | Start with one tested local embedding model per memory library behind a replaceable interface, independent of chat-model selection. Exact model/runtime remain open. |
| A20 | Agreed | Warn before embedding-model changes; preserve original data and keep the old model/index serving while a replacement is built, then switch. Offer an explicit in-place rebuild only with a semantic-search downtime explanation. |
| A21 | Agreed | Memory is one subsystem of the complete application. Capture, transcription, chat, insights/actions and shared platform services have separate boundaries and research status. |
| A22 | Agreed | Keep Genkit despite the Responses gap. At OpenAI integration, use suitable upstream support or a narrow adapter when needed; no speculative adapter during design and no switch to Dartantic solely for this gap. |

## Agreed memory decisions

| ID | Status | Decision and rationale |
| --- | --- | --- |
| A03 | Agreed | Rich, agent-maintained narrative memory; structured records are complementary, not the memory's entire vocabulary. |
| A04 | Agreed | Searchable original history remains available independently of summaries. |
| A05 | Agreed | Two semantic tools for the main assistant: search and update. Memory agent performs iterative internal work. |
| A06 | Agreed | Both main assistant and Memory agent may make multiple calls; prompts and runtime limits must prevent loops. |
| A07 | Agreed | Background synthesis is separate from on-demand search/update but shares update semantics. |
| A08 | Agreed | Nested pages, cross-links, stable section references, and current versus pinned historical references. |
| A09 | Agreed | Current views change; original speech and the chronology of real changes are preserved under retention policy. Corrections differ from supersession. |
| A10 | Agreed | Source context should accompany updates when available; application can attach it. The Memory agent resolves and verifies evidence. |
| A11 | Agreed | Live insight/action proposals can evolve or disappear as discussion changes. Executed external actions are tracked separately. |

## Proposed engineering details

These proposals and existing schemas/tests have not been approved simply because the overall architecture or technology was accepted.

| ID | Status | Proposal |
| --- | --- | --- |
| P01 | Proposed baseline | One organizational parent per page with arbitrary cross-links, cycle prevention, stable IDs, and redirects. |
| P02 | Proposed baseline | Versioned block-oriented narrative documents in a local transactional store; file export is a view. |
| P03 | Proposed baseline | One authoritative writer service; optimistic version checks on every change set and source read set. |
| P04 | Proposed baseline | Read-only search agent and write-enabled update agent use a shared implementation with separate capability sets. |
| P05 | Proposed baseline | Linux-first capture experiment; not a settled platform commitment. Memory prototype remains OS-neutral. |
| P06 | Proposed baseline | Small orientation index, topic pages, meeting accounts, source archive; dynamic promotion/splitting is measured. |
| P07 | Proposed baseline | Evidence-only memory search response with structured findings; main assistant writes the final answer. |

## Open questions and resolved selection records

| ID | Question | Resolution method / gate |
| --- | --- | --- |
| O01 | Resolved: Dart agent framework | Genkit core selected in A16. Provider transport and Responses integration checks remain in the [model platform](platform/models-and-providers.md). |
| O02 | Search implementation and storage lifecycle? | Drift/SQLite agreed; evaluate FTS5, exact-vector baseline, extension packaging and desktop file/backup behavior. |
| O03 | First cloud/local chat, synthesis, and embedding models? | Capability and task-quality evaluation; no model selected or paid run authorized by this document. |
| O04 | Hardware and corpus scale targets? | Record available RAM/CPU/GPU and intended meetings/hours before setting performance gates. |
| O05 | Token budgets, maintenance frequency, ranking weights? | Held-out quality/cost experiments, not intuition alone. |
| O06 | Retention, encryption, backup defaults? | User-facing data policy and key-management design before real recordings. |
| O07 | Auto-grouping and ambiguous entities? | Conservative provisional links and user correction UX; evaluate false merges. |
| O08 | Action auto-execution and notification thresholds? | No auto-execution baseline; explicit future policy decision. |
| O09 | Client/service transport? | In-process first for evaluation; authenticated local IPC versus loopback API packaging spike. |
| O10 | Display language and Arabic/English mix? | Include multilingual scenarios; establish real target languages before model selection. |
| O11 | Chat context, compaction and session behavior? | Review the [design draft](subsystems/chat/context-and-compaction.md); exact event contracts, prompts, thresholds and initial chat UX remain open. |
| O12 | On-device inference runtime and distribution? | Select embedded/helper execution, artifact formats, CPU/GPU support and lifecycle on target hardware; no runtime chosen yet. |
| O13 | Capture/transcription implementation? | Select first OS, capture/detection path, ASR/diarization models and correction interface through subsystem research. |

## Deferred decisions

Shared team permissions, cloud hosting of the memory archive, multi-device conflict resolution, meeting bots versus system capture, production calendar/email/chat connectors, commercialization, and release channels. Do not present a suggested package or an illustrative numeric value as an agreement.

## Change procedure

The procedure below is a proposed engineering convention, not a separately approved contract/version policy. Record a decision ID, context, considered alternatives, evidence, chosen outcome, consequences, and superseded decision if any. A framework decision must not silently change public contracts or evidence semantics. Contract-breaking changes increment the contract minor version during pre-1.0 development and add migration/compatibility tests.

# Decision register

Status vocabulary: **Agreed** reflects the conversation; **Proposed baseline** is an implementation specification to review and test; **Open** needs evidence or a product decision; **Deferred** is outside the first memory implementation.

## Architectural decisions

| ID | Status | Decision and rationale |
| --- | --- | --- |
| A01 | Agreed | Personal assistant first; Windows or Linux acceptable; product name undecided, repository placeholder AGP. |
| A02 | Agreed | Local and API models supported according to user-selected processing policy. |
| A03 | Agreed | Rich, agent-maintained narrative memory; structured records are complementary, not the memory's entire vocabulary. |
| A04 | Agreed | Searchable original history remains available independently of summaries. |
| A05 | Agreed | Two semantic tools for the main assistant: search and update. Memory agent performs iterative internal work. |
| A06 | Agreed | Both main assistant and Memory agent may make multiple calls; prompts and runtime limits must prevent loops. |
| A07 | Agreed | Background synthesis is separate from on-demand search/update but shares update semantics. |
| A08 | Agreed | Nested pages, cross-links, stable section references, and current versus pinned historical references. |
| A09 | Agreed | Current views change; original speech and the chronology of real changes are preserved under retention policy. Corrections differ from supersession. |
| A10 | Agreed | Source context should accompany updates when available; application can attach it. The Memory agent resolves and verifies evidence. |
| A11 | Agreed | Live insight/action proposals can evolve or disappear as discussion changes. Executed external actions are tracked separately. |
| A12 | Agreed | Complete docs before product code; memory must be evaluated and optimized in isolation. |
| A13 | Agreed | Repository private; AGP is not the app name. |
| P01 | Proposed baseline | One organizational parent per page with arbitrary cross-links, cycle prevention, stable IDs, and redirects. |
| P02 | Proposed baseline | Versioned block-oriented narrative documents in a local transactional store; file export is a view. |
| P03 | Proposed baseline | One authoritative writer service; optimistic version checks on every change set and source read set. |
| P04 | Proposed baseline | Read-only search agent and write-enabled update agent use a shared implementation with separate capability sets. |
| P05 | Proposed baseline | Linux-first capture experiment; not a settled platform commitment. Memory prototype remains OS-neutral. |
| P06 | Proposed baseline | Small orientation index, topic pages, meeting accounts, source archive; dynamic promotion/splitting is measured. |
| P07 | Proposed baseline | Evidence-only memory search response with structured findings; main assistant writes the final answer. |

## Selection decisions still open

| ID | Question | Resolution method / gate |
| --- | --- | --- |
| O01 | Runtime language and agent framework? | Typed-loop versus Pydantic AI versus LangGraph spike using identical fixtures; see [technology memo](12-technology-options.md). |
| O02 | Transactional store and vector implementation? | SQLite/FTS candidate, exact-vector baseline and extension packaging/filter tests. |
| O03 | First cloud/local chat, synthesis, and embedding models? | Capability and task-quality evaluation; no model selected or paid run authorized by this document. |
| O04 | Hardware and corpus scale targets? | Record available RAM/CPU/GPU and intended meetings/hours before setting performance gates. |
| O05 | Token budgets, maintenance frequency, ranking weights? | Held-out quality/cost experiments, not intuition alone. |
| O06 | Retention, encryption, backup defaults? | User-facing data policy and key-management design before real recordings. |
| O07 | Auto-grouping and ambiguous entities? | Conservative provisional links and user correction UX; evaluate false merges. |
| O08 | Action auto-execution and notification thresholds? | No auto-execution baseline; explicit future policy decision. |
| O09 | Client/service transport? | In-process first for evaluation; authenticated local IPC versus loopback API packaging spike. |
| O10 | Display language and Arabic/English mix? | Include multilingual scenarios; establish real target languages before model selection. |

## Deferred decisions

Shared team permissions, cloud hosting of the memory archive, multi-device conflict resolution, meeting bots versus system capture, full Flutter architecture, production calendar/email/chat connectors, commercialization, and release channels. Do not present a suggested package or an illustrative numeric value as an agreement.

## Change procedure

Record a decision ID, context, considered alternatives, evidence, chosen outcome, consequences, and superseded decision if any. A framework decision must not silently change public contracts or evidence semantics. Contract-breaking changes increment the contract minor version during pre-1.0 development and add migration/compatibility tests.

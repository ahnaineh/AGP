# Review and implementation handoff

## Current delivery

Application documentation is organized around the full personal meeting assistant. Memory is the most developed subsystem; chat/context and live insights have draft designs, while capture/transcription have research outlines. Shared model execution, embeddings, files/process lifecycle, data policy and evaluation have their own documents.

Selected direction: Flutter/Dart, Drift/SQLite, Genkit core, provider independence, same-machine local inference, and one replaceable local embedding default. Model changes use the agreed warning and index-continuity approach. Concrete models/runtimes and detailed implementation contracts remain open.

A [pure Dart durable memory foundation](subsystems/memory/durable-foundation.md) now implements source revisions, notebook commits, dependency invalidation, lifecycle fences, durable jobs and source-only fixture import. Its dependency lockfile, generated Drift code and schema version 1 are committed. The [run/replay checkpoint](subsystems/memory/runs-and-replay.md) now adds host context tracking and isolated retrieval scoring. The [Genkit execution boundary](platform/agent-execution.md) now implements controlled Memory-agent search/update loops. Real provider adapters, semantic grading, capture integration and measured synthesis quality remain open. Framework research results below remain separate from AGP runtime tests.

The repository is private and AGP remains a placeholder name. No private report, real meeting data or credentials were added. Existing JSON schemas/examples and synthetic fixtures retain their original contents and paths; they are proposals, not implicitly accepted contracts/tests. Earlier numbered Markdown paths now forward to the maintained documents.

## Review focus

- Keep source evidence, narrative memory, canonical chat events and bounded working context distinct.
- Preserve iterative main/Memory-agent behavior and shared foreground budgets; background synthesis shares validated memory commits.
- Keep same-machine inference and API processing capability-aware, with no silent cloud fallback.
- Treat embedding profiles/index generations as a separate lifecycle from chat-model changes.
- Preserve source revisions, temporal meaning, deletion fences and evidence-linked suggestions through compaction and synthesis.
- Keep action proposals, authorization and verified execution separate.
- Validate each subsystem independently before claiming full application behavior.
- Keep unreviewed schemas, algorithms, cases and numeric thresholds visibly proposed.

## Documentation verification

Validation results are recorded here after checks. Structural validation demonstrates artifact consistency, not semantic correctness of a future implementation. A JSON Schema cannot prove a model interpretation is true or that a storage transaction is safe.

Initial baseline verification on 2026-11-09 (counts below precede the later Dart research and chat-context additions):

- 6 Draft 2020-12 schemas passed schema validation.
- All 7 contract examples passed their corresponding schemas.
- 5 representative malformed payloads were rejected: null committed revision, forged host-only owner field, changes in a non-commit receipt, invalid timestamp, and zero source revision.
- All 12 synthetic source events passed ingestion-schema validation.
- All 20 gold questions referenced source revisions available at their designated checkpoint across 10 checkpoints; update requests referenced visible evidence.
- All 64 local Markdown links resolved.
- All 16 JSON files parsed; 20 Markdown documents were present, including the index and directory guides.
- No absolute workstation paths, copied private report, credential literals, or unfinished TODO/FIXME placeholders were found in the documentation scan.

The installed generic schema validator initially lacked its optional date-time format checker. The malformed-timestamp test caught this. Validation was repeated with an explicit date-time checker and passed; future CI must assert format enforcement with negative cases rather than assuming `format` annotations are enforced automatically.

The original 16 operational scenarios are declarative future tests, not executed runtime tests. Those documentation checks do not verify storage or agent behavior; the later implementation checkpoint records its own runtime evidence.

## Framework review evidence

The technology review resolved Genkit 1.0.1 and Dartantic 3.4.2 in a temporary Dart project. The 100 selected Genkit fake-model/core tests and one selected Dartantic guard test passed. See the [review](technology.md) for exact test groups and limitations. No paid calls, real-provider cancellation, Windows/Flutter release build or AGP behavior was verified by those checks.

## Application restructuring verification

Verified on 2026-11-09 after restructuring:

- All 190 local Markdown links resolve.
- 31 maintained Markdown documents and 18 forwarding pages are present; old shared paths still resolve.
- All 16 JSON contract/example/evaluation artifacts parse and are byte-for-byte unchanged from the existing Git baseline.
- `git diff --check` passes.
- Stale runtime/database-selection statements were reconciled with the accepted Dart/Flutter, Drift and Genkit decisions.

This pass does not rerun semantic model evaluations, validate an AGP runtime, or approve existing fixture expectations. No application dependencies, production code, contract JSON or fixture data were added or changed.

## First implementation handoff

Read the [product overview](product/overview.md), [application architecture](architecture.md), [decision register](decisions.md), [roadmap](roadmap.md), and [memory subsystem index](subsystems/memory/README.md). Continue from the implemented [memory foundation](subsystems/memory/durable-foundation.md). Its internal contracts do not implicitly approve the public draft schemas. Host-owned read/context tracking and isolated retrieval replay now exist. The controlled Genkit Memory-agent runtime now exists; the [main-assistant delegation layer](platform/assistant-delegation.md) now exists as well. Next integrate explicit API/same-machine adapters, then measure synthesis with semantic grading.

At OpenAI integration, follow the [Responses decision](platform/models-and-providers.md), including upstream availability and adapter fallback. Before real recordings, resolve retention, processing policy, encryption/backup and capture permissions. Choose models and budgets for real model evaluations. Capture, transcription, complete chat UX, packaging and integrations still need their own research and acceptance evidence.

## Durable memory foundation verification — 2026-11-10

Implemented the [durable checkpoint](subsystems/memory/durable-foundation.md) on `feat/durable-memory-foundation`, with the [package guide](../packages/agp_memory/README.md) as the executable entry point.

Verified locally on Linux x64 with Dart 3.13.5:

- Dependency resolution with `--enforce-lockfile`, Drift generation and formatting checks pass.
- `dart analyze --fatal-infos` reports no issues; all 22 runtime tests pass.
- The schema exported from the database matches the committed version-1 snapshot.
- `dart build cli` produces a native Linux bundle. Import, source read, page commit, retry and reopened page read pass through that executable with JSON-only stdout. SQLite build hooks require this bundler rather than `dart compile exe`.
- The existing 12-event source fixture imports successfully. Repeating it against the same database leaves the sequence at 12; separate CLI processes can read both revisions of the corrected source.
- All 188 local Markdown links in the main index, maintained docs and package guide resolve; original contract/evaluation JSON artifacts remain byte-for-byte unchanged.
- `git diff --check` passes.

Independent code reviews identified and led to fixes for unavailable-page rebuilding and lease/target binding. Regression tests cover both deletion and exclusion rebuilds, transitive provenance, competing connections and expiration during commit validation.

CI is configured for Linux and Windows; the local results above do not establish Windows execution or packaged Flutter behavior. No semantic memory-quality benchmark, real-provider integration, secure erasure, backup restoration or power-loss test has been run. Existing design-fixture gold answers are not counted as passing tests.

## Guarded runs and retrieval replay verification

The next checkpoint adds automatic context/read tracking, source and page provenance, atomic sequence fencing, read-only evaluation runs, call budgets, cooperative cancellation and bounded adapter execution. It keeps current-head fences separate from exact historical originals consumed by an inference.

Locally verified on Linux with Dart 3.13.5: all 50 tests pass, strict analysis is clean, and database schema version 1 remains unchanged. The new tests cover release races, negative reads, cancellation during commit, read-only enforcement, historical provenance, fixture/scorer separation, invalid scoped citations, deadlines and export overwrite protection. The [demo](demos/memory-runs-and-replay.md) records the native CLI result; CI uploads synthetic per-OS replay artifacts. These results do not establish semantic answer correctness or implemented synthesis.

## Controlled Memory-agent runtime verification — 2026-11-10

PR #1 was merged at `bff9c78`; subsequent work is on `feat/memory-agent-runtime`. The documentation index moved to `docs/README.md`, while the root README now explains the project and executable checkpoints. Older numbered forwarding pages still resolve.

The [runtime](platform/agent-execution.md) injects a registered Genkit model and host-owned MemoryRun, controls iterative tools, applies shared budgets and context caps, validates citations, and preserves actual commit receipts across later failure. Current notebook prose is discoverable without treating unseen originals as read. Older final citations require an explicit historical flag. The runtime returns on token cancellation/deadline even if a provider ignores cancellation; this does not stop remote compute or billing.

Local Linux verification: 55 memory tests and 34 runtime tests pass; strict analysis, formatting and enforced lockfiles pass. A bundled native executable completes both search and notebook update and verifies the committed page. The [demo](demos/memory-agent-runtime.md) records the observed counters and receipt. New Linux/Windows CI covers the runtime package. No database migration, original contract JSON change, semantic quality score, real API inference or same-machine model execution is claimed.

Independent Sol review reproduced two batch-ordering bugs. Both were fixed before publication: proposals cannot use evidence/page reads from the same model response, and the entire request batch is validated before any tool executes. Regression tests verify no page/receipt is created for blind proposals or a later unknown tool, duplicate call ID or malformed input; valid batched reads still authorize a subsequent-turn commit. All 226 local Markdown links resolve.

## Main-assistant delegation checkpoint — 2026-11-10

PR #2 was merged at `2481b05`; continuation uses `feat/assistant-memory-delegation`. The [delegation boundary](platform/assistant-delegation.md) now connects an injected main model to repeated controlled Memory-agent calls. Each child owns a fresh MemoryRun; all main/child work shares one host budget. Tool batches validate before dispatch, final citations are limited to delivered child evidence, and commits remain visible through receipts even if later work stops.

A deliberate conservative limitation remains: an own committed update invalidates the main snapshot and returns `stale_context_retry` with its receipt. The host can start a fresh read-only request; it must not replay the update. The [native demo](demos/assistant-delegation.md) demonstrates this boundary explicitly rather than reporting the stopped request as a successful answer.

Locally verified: 57 agent tests, strict analysis, formatting, enforced lockfile and native Linux build/demo. Main/child usage is ordered per invocation, and concurrent invocations sharing a budget retain independent counts. No real provider inference, semantic quality evaluation, chat persistence/compaction or background synthesis is included. The original contract/fixture JSON and database schema are unchanged.

Independent Sol review found no actionable blockers. Both suites passed (57 agent and 55 memory tests), all 238 local Markdown links resolve, and the diff passes whitespace checks.

## Real-provider compatibility checkpoint — 2026-11-10

PR #3 merged at `e3fd37c`; work continued on `feat/live-provider-integration`. Narrow OpenAI Responses and Gemini adapters preserve provider-specific continuation, enforce request/input/output bounds, and flush admission journals before dispatch. Profiles and credentials remain explicit; there are no retries or fallbacks. See the [contract](platform/live-providers.md) and [complete live results](demos/live-providers.md).

OpenAI live search, notebook update and native nested delegation passed. One earlier nested run cancelled with unknown final-request usage and required outer process termination; the CLI exit correction and successful recheck are recorded separately. Gemini model access was verified, but both live requests returned HTTP 503, so real Gemini execution remains unverified. All attempts remain in the budget ledger: 20 OpenAI requests with $1.1236825 retained reservation, below the authorized $5; this is not actual billing. No paid Gemini fallback occurred.

Offline verification: 84 agent tests and 55 memory tests pass, strict analysis/formatting/lockfiles pass, and native CLI build/help succeeds. Independent review's prompt-feedback issue was fixed with regressions. This checkpoint does not establish semantic memory quality, local inference, persistent chat/compaction or synthesis. Original contract/fixture JSON and database schema remain unchanged.

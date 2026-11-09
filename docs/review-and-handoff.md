# Review and implementation handoff

## Current delivery

Application documentation is organized around the full personal meeting assistant. Memory is the most developed subsystem; chat/context and live insights have draft designs, while capture/transcription have research outlines. Shared model execution, embeddings, files/process lifecycle, data policy and evaluation have their own documents.

Selected direction: Flutter/Dart, Drift/SQLite, Genkit core, provider independence, same-machine local inference, and one replaceable local embedding default. Model changes use the agreed warning and index-continuity approach. Concrete models/runtimes and detailed implementation contracts remain open.

There is no AGP runtime, database migration, transcript runner, capture integration or measured memory-quality result yet. Framework research exercised published dependency tests separately; those are not AGP acceptance tests. Exact package versions have not been pinned in this repository.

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

The 16 operational scenarios are declarative future tests, not executed runtime tests. No agent, storage engine, synthesis loop, integration, or model benchmark has been implemented or verified by these checks.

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

Read the [product overview](product/overview.md), [application architecture](architecture.md), [decision register](decisions.md), [roadmap](roadmap.md), and [memory subsystem index](subsystems/memory/README.md). Review the minimum memory/chat contracts for the first checkpoint before implementing them. Start with a pure Dart transcript replay and fake providers; integrate a selected same-machine model early.

At OpenAI integration, follow the [Responses decision](platform/models-and-providers.md), including upstream availability and adapter fallback. Before real recordings, resolve retention, processing policy, encryption/backup and capture permissions. Choose models and budgets for real model evaluations. Capture, transcription, complete chat UX, packaging and integrations still need their own research and acceptance evidence.

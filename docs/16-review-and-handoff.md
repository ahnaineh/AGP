# Review and implementation handoff

## Delivery status

This is a documentation-only baseline. It includes requirements, architecture, narrative data model, synthesis/retrieval algorithms, tool contracts, starter agent instructions, consistency/privacy/live-action boundaries, technology candidates, isolated evaluation design, and synthetic fixtures. It does not contain an implemented engine, evaluated prompts, selected package versions, or measured model quality.

The user authorized a private repository named AGP as a placeholder. Product naming remains open. Do not publish private inputs or choose an open-source license without a separate decision.

## Review focus

- Narrative memory remains expressive; structured projections do not restrict what can be remembered.
- Evidence paths include revisions and distinguish corrections from supersession.
- Both agent levels can iterate under a single bounded foreground budget.
- On-demand and background updates share one commit path.
- Parent hierarchy, arbitrary cross-links, stable sections, and pinned evidence are different concepts.
- Deletion overrides revision retention and prevents in-flight resurrection.
- Local/API selection applies to every stage and derived context.
- Live suggestions are provisional; external actions require a separate current authorization/receipt.
- Evaluation is independent of the rest of the app and includes source-only baselines.
- Framework selection and the wider application research remain explicitly open.

## Documentation verification

Validation results are recorded here after checks. Structural validation demonstrates artifact consistency, not semantic correctness of a future implementation. A JSON Schema cannot prove a model interpretation is true or that a storage transaction is safe.

Verified on 2026-11-09:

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

## First implementation handoff

Read the [scope](01-scope-and-requirements.md), [decision register](02-decisions.md), [contracts](07-contracts.md), and [evaluation protocol](13-evaluation.md) first. Perform M0 selection work in the [implementation plan](14-implementation-plan.md). Preserve the public contract while selecting adapters. Start with fake providers and source-event replay, not microphone capture or UI.

Before real model runs, select models and explicit budgets. Before real meeting data, resolve retention, provider policy, encryption/backup, and source permissions. Before application integration, complete capture/transcription/desktop/integration research. These are substantive open decisions, not missing evidence that the whole app is already designed.

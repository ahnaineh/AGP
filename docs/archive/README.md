# Archive

This folder keeps obsolete material that is still worth a look.

## Old numbered pages

The docs once used numbered file names. Each numbered page later became a short "Moved" stub that pointed to the maintained page. The stubs held no other text, so they are gone. This table keeps the mapping, in case you follow an old link.

| Old path | Old title | Current page |
| --- | --- | --- |
| `docs/01-scope-and-requirements.md` | Scope and requirements | [Scope and requirements](../design/subsystems/memory/requirements.md) |
| `docs/02-decisions.md` | Decision register | [Decision register](../design/decisions.md) |
| `docs/03-architecture.md` | Architecture and boundaries | [Memory architecture](../design/subsystems/memory/architecture.md) |
| `docs/04-data-model.md` | Data and narrative-memory model | [Memory data model](../design/subsystems/memory/data-model.md) |
| `docs/05-synthesis.md` | Synthesis and maintenance | [Synthesis and maintenance](../design/subsystems/memory/synthesis.md) |
| `docs/06-retrieval.md` | Retrieval and context assembly | [Chunk retrieval](../design/subsystems/memory/retrieval.md) |
| `docs/09-runtime.md` | Memory runtime and consistency | [Memory runtime and consistency](../design/subsystems/memory/runtime.md) |
| `docs/10-live-insights.md` | Live meeting insights and action boundary | [Live meeting insights](../design/subsystems/insights/live-insights.md) |
| `docs/11-data-policy.md` | Privacy, processing policy, and lifecycle | [Data policy](../design/platform/data-policy.md) |
| `docs/12-technology-options.md` | Technology and package selection memo | [Technology memo](../research/technology.md) |
| `docs/13-evaluation.md` | Retrieval evaluation | [Retrieval evaluation](../evaluation/retrieval.md) |
| `docs/15-research.md` | Research sources and disclosure boundaries | [Research sources](../research/sources.md) |
| `docs/17-worked-memory-example.md` | Worked evidence example | [Worked evidence example](../design/subsystems/memory/worked-example.md) |
| `docs/18-chat-context-and-compaction.md` | Chat context and compaction | [Chat context and compaction](../design/subsystems/chat/context-and-compaction.md) |

Pages 07 (contracts), 08 (agent instructions), 14 (implementation plan) and 16 (review and handoff) were removed earlier, in commit 263792b. Their text is in Git history.

## Other moves

The December 2026 restructure moved every other page with `git mv`. Use `git log --follow <path>` to see a page's history from before the move.

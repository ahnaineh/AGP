# Memory subsystem

Memory develops an evidence-linked understanding of meetings for the wider [application](../../architecture.md). It owns narrative notebook maintenance and retrieval, and exposes `memory.search` and `memory.update` to the main assistant. It consumes canonical source revisions; it does not own recording, transcription, chat UX or external actions.

The high-level experience is agreed. Detailed algorithms, wire schemas, prompts and test cases remain proposed implementation specifications. Prior wording such as MUST does not override that status.

## Implementation status

The [durable foundation checkpoint](durable-foundation.md) records the implemented pure Dart source/notebook store, its internal contracts and tested boundaries. The [guarded run and replay checkpoint](runs-and-replay.md) adds context tracking and isolated literal-retrieval scoring. The two semantic tools, model execution, synthesis and semantic grading remain to be built.

## Detailed design

1. [Memory requirements](requirements.md)
2. [Internal architecture and host boundary](architecture.md)
3. [Data and narrative model](data-model.md)
4. [Synthesis and maintenance](synthesis.md)
5. [Retrieval and context assembly](retrieval.md)
6. [Proposed contracts](contracts.md)
7. [Agent instruction specifications](agent-instructions.md)
8. [Consistency, jobs and recovery](runtime.md)
9. [Isolated evaluation](evaluation.md)
10. [Memory implementation milestones](implementation-plan.md)
11. [Worked example](worked-example.md)

## Shared services and artifacts

Use the application [provider platform](../../platform/models-and-providers.md), [embedding lifecycle](../../platform/embedding-index.md), [storage](../../platform/storage-and-lifecycle.md) and [data policy](../../platform/data-policy.md). Main-assistant chat compaction is specified separately in the [chat draft](../chat/context-and-compaction.md).

[JSON schemas/examples](../../../contracts/README.md) and [synthetic evaluation fixtures](../../../eval/README.md) remain at their existing repository paths. They are memory design aids, not approved application-wide contracts or implemented tests. The source service's detailed entity proposals live here for now but serve other subsystems too.

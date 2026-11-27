# Yari documentation

[Project README](../README.md) · [Implementation roadmap](roadmap.md)

Latest Windows work: [validation checkpoint](windows-validation-checkpoint.md)
and [completed/pending checks](validation-status.md). Linux validation remains
required and explicitly deferred by the user.

**Yari is the product name. AGP remains the repository and internal package identifier.** The application will capture online or in-person meetings, transcribe them, maintain useful understanding over time, and answer questions with traceable evidence. Future capabilities include evolving live insights and authorized actions in other applications.

This repository contains **application design documentation, draft memory artifacts, a pure Dart memory foundation and a controlled agent runtime**. It does not yet contain the complete desktop application. Memory is one subsystem; it has the most detailed research so far. Capture, transcription, desktop lifecycle and integrations still need substantial design and validation.

The implemented [memory package](../packages/agp_memory/README.md) provides source revisions, evidence-linked notebook commits and durable job state. The [run gateway and replay harness](subsystems/memory/runs-and-replay.md) add host-owned provenance and isolated retrieval evaluation. The [agent runtime](platform/agent-execution.md) connects Genkit core to controlled memory investigation and updates. The [hybrid retrieval checkpoint](platform/embedding-index.md#implemented-checkpoint) adds durable source embedding generations and synthetic lexical/vector/fusion evaluation. The [opt-in hybrid Memory agent](demos/hybrid-memory-agent.md) connects an explicitly bounded query encoder to that retrieval path. See the [hybrid demo](demos/hybrid-retrieval.md), [agent demo](demos/memory-agent-runtime.md), [replay demo](demos/memory-runs-and-replay.md) and [storage checkpoint](subsystems/memory/durable-foundation.md).

## Start here

1. [Product overview and scope](product/overview.md)
2. [Whole-application architecture](architecture.md)
3. [Agreed decisions and open questions](decisions.md)
4. [Implementation roadmap](roadmap.md)
5. [Technology review and selected direction](technology.md)
6. [Review status and implementation handoff](review-and-handoff.md)

## Application subsystems

- [Capture and meeting sessions](subsystems/capture/README.md): online/in-person recording and meeting detection; research outline.
- [Transcription and speakers](subsystems/transcription/README.md): timestamped transcript revisions and diarization; research outline.
- [Chat and context management](subsystems/chat/context-and-compaction.md): main assistant, working context, history and compaction; design draft.
- [Memory](subsystems/memory/README.md): evidence-linked notebook, iterative retrieval, updates and background synthesis; detailed design draft.
- [Live insights and actions](subsystems/insights/live-insights.md): evolving suggestions, contradictions and external-action boundaries; design draft.

## Shared platform

- [Main assistant and Memory-agent delegation](platform/assistant-delegation.md)
- [Memory-agent execution boundary](platform/agent-execution.md)
- [Live provider integration and test limits](platform/live-providers.md)
- [Models, providers and on-device inference](platform/models-and-providers.md)
- [Embedding model and index lifecycle](platform/embedding-index.md)
- [Desktop storage and process lifecycle](platform/storage-and-lifecycle.md)
- [Data ownership, processing policy and deletion](platform/data-policy.md)
- [Application and subsystem evaluation](evaluation.md)
- [Research sources and evidence limits](research.md)

## Selected direction and document status

Flutter desktop UI; pure Dart application logic; Drift/SQLite for local structured storage; Genkit Dart **core** for the model/tool runtime. Provider independence and same-machine inference remain requirements. Start with one local embedding model per memory library behind a replaceable interface; its identity and runtime are not yet selected.

Only entries marked **Agreed** in the decision register are accepted decisions. Detailed contracts, JSON schemas, prompts, test scenarios, thresholds and migration algorithms remain proposals unless explicitly accepted. MUST/SHOULD in a draft express proposed implementation requirements, not approval or evidence that behavior exists. Selecting Genkit does not approve its beta Agents API or all existing draft contracts.

[Memory contract schemas](../contracts/README.md) and [synthetic evaluation fixtures](../eval/README.md) are draft implementation aids, not application-wide API contracts or executed acceptance tests. They remain unchanged by the application documentation restructuring.

No private meeting data, uploaded reports or credentials belong in Git. No paid model evaluation has been run. Framework research tests remain separate from the implemented [memory core](../packages/agp_memory/README.md) and [agent runtime](../packages/agp_agent/README.md); their observed checks are recorded in the [handoff](review-and-handoff.md). Earlier numbered document paths remain forwarding pages for shared-link compatibility; the links above point to the maintained documents.

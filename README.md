# AGP — personal meeting assistant

**AGP is a private repository placeholder, not the product name.** The application will capture online or in-person meetings, transcribe them, maintain useful understanding over time, and answer questions with traceable evidence. Future capabilities include evolving live insights and authorized actions in other applications.

This repository contains **application design documentation, draft memory artifacts, and a first pure Dart memory storage foundation**. It does not yet contain the complete desktop application. Memory is one subsystem; it has the most detailed research so far. Capture, transcription, desktop lifecycle and integrations still need substantial design and validation.

The implemented [memory package](packages/agp_memory/README.md) provides source revisions, evidence-linked notebook commits and durable job state. The [run gateway and replay harness](docs/subsystems/memory/runs-and-replay.md) add host-owned provenance and isolated retrieval evaluation. See the [demo results](docs/demos/memory-runs-and-replay.md) and [storage checkpoint](docs/subsystems/memory/durable-foundation.md).

## Start here

1. [Product overview and scope](docs/product/overview.md)
2. [Whole-application architecture](docs/architecture.md)
3. [Agreed decisions and open questions](docs/decisions.md)
4. [Implementation roadmap](docs/roadmap.md)
5. [Technology review and selected direction](docs/technology.md)
6. [Review status and implementation handoff](docs/review-and-handoff.md)

## Application subsystems

- [Capture and meeting sessions](docs/subsystems/capture/README.md): online/in-person recording and meeting detection; research outline.
- [Transcription and speakers](docs/subsystems/transcription/README.md): timestamped transcript revisions and diarization; research outline.
- [Chat and context management](docs/subsystems/chat/context-and-compaction.md): main assistant, working context, history and compaction; design draft.
- [Memory](docs/subsystems/memory/README.md): evidence-linked notebook, iterative retrieval, updates and background synthesis; detailed design draft.
- [Live insights and actions](docs/subsystems/insights/live-insights.md): evolving suggestions, contradictions and external-action boundaries; design draft.

## Shared platform

- [Models, providers and on-device inference](docs/platform/models-and-providers.md)
- [Embedding model and index lifecycle](docs/platform/embedding-index.md)
- [Desktop storage and process lifecycle](docs/platform/storage-and-lifecycle.md)
- [Data ownership, processing policy and deletion](docs/platform/data-policy.md)
- [Application and subsystem evaluation](docs/evaluation.md)
- [Research sources and evidence limits](docs/research.md)

## Selected direction and document status

Flutter desktop UI; pure Dart application logic; Drift/SQLite for local structured storage; Genkit Dart **core** for the model/tool runtime. Provider independence and same-machine inference remain requirements. Start with one local embedding model per memory library behind a replaceable interface; its identity and runtime are not yet selected.

Only entries marked **Agreed** in the decision register are accepted decisions. Detailed contracts, JSON schemas, prompts, test scenarios, thresholds and migration algorithms remain proposals unless explicitly accepted. MUST/SHOULD in a draft express proposed implementation requirements, not approval or evidence that behavior exists. Selecting Genkit does not approve its beta Agents API or all existing draft contracts.

[Memory contract schemas](contracts/README.md) and [synthetic evaluation fixtures](eval/README.md) are draft implementation aids, not application-wide API contracts or executed acceptance tests. They remain unchanged by the application documentation restructuring.

No private meeting data, uploaded reports or credentials belong in Git. No paid model evaluation has been run. Selected dependency tests were run separately during framework research; they are not tests of an AGP implementation. Earlier numbered document paths remain forwarding pages for shared-link compatibility; the links above point to the maintained documents.

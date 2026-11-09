# Whole-application architecture

Status: **agreed subsystem scope and technology direction; proposed component boundaries**. These are logical responsibilities, not a requirement for separate processes, services or databases.

## System shape

```mermaid
flowchart TD
    UI[Flutter desktop shell] --> Capture[Capture and meeting sessions]
    Capture --> ASR[Transcription and speaker attribution]
    ASR --> Sources[Canonical source and media records]
    UI --> Chat[Chat assistant and context manager]
    Sources --> Memory[Memory subsystem]
    Chat <--> Memory
    Sources --> Insights[Live insights]
    Memory --> Insights
    Insights --> Actions[Authorized action execution]
    Actions --> External[Calendar and future integrations]
    Chat --> Models[Provider adapters and local inference]
    Memory --> Models
    ASR --> Models
    Insights --> Models
```

Storage, processing policy, cancellation, job scheduling and evaluation span these components. Arrows describe information flow, not final APIs.

## Subsystems and ownership

| Component | Owns | Boundary |
| --- | --- | --- |
| Desktop shell | UI, tray/window behavior, user settings, notifications and permission flows. | Calls application services; widgets do not own memory or provider state. |
| Capture/session subsystem | Meeting identity/detection, recording state, microphone/system streams and media timelines. | Produces durable media/session records; does not infer meeting facts. |
| Transcription subsystem | ASR results, timestamps, diarization tracks and transcript corrections. | Publishes source revisions; a speaker label is not a confirmed person identity. |
| Canonical source service | Stable source IDs, revisions, eligibility, media references and direct passage access. | Shared evidence substrate for chat, memory and insights; accessible without vector search. |
| Chat subsystem | Conversation/run history, main-assistant loop, context assembly and compaction. | Calls the memory gateway; its summaries are not new primary meeting evidence. |
| Memory subsystem | Linked narrative notebook, retrieval, evidence-grounded updates and background synthesis. | Offers `memory.search` and `memory.update`; does not own capture, chat UI or external-action execution. |
| Insight/action subsystem | Provisional suggestions, contradictions, approval state and execution receipts. | An action proposal and an executed external effect are separate records. |
| Shared model platform | Capability-aware provider adapters, same-machine inference lifecycle and normalized usage. | Genkit core is the model/tool runtime; direct native/provider adapters may serve specialized modalities. |
| Shared data platform | Drift persistence, managed files, credentials, policy enforcement, recoverable jobs and backups. | Models propose changes; application services validate and commit them. |

The source service is a shared application responsibility even though its detailed proposed entities were first specified in the [memory data model](subsystems/memory/data-model.md). Exact ownership of physical tables and Dart package layout remains open; avoid duplicate source truth stores.

## Three histories that must remain distinct

- **Meeting evidence:** source transcripts/revisions and retained recordings.
- **Long-term memory:** interpretations, linked topic pages, chronology and references derived from evidence.
- **Chat history and working context:** conversation/run events plus bounded per-call context snapshots.

Changing a chat provider does not replace the source archive or rebuild embeddings. Compacting a conversation does not delete canonical chat events. Synthesizing a memory page does not replace the transcript. Retention and deletion policies apply across all three.

## Runtime boundaries

App-owned services and the isolated harness are pure Dart. Flutter hosts those services and supplies platform paths and lifecycle events. Capture and local inference may use native libraries through FFI or app-managed helper processes. Neither Genkit nor a Dart isolate supplies an OS background service by itself.

Use Genkit's core generation/tool/middleware APIs for adaptive tool loops. No fixed workflow graph, Firebase service, Google model, or beta Genkit Agents/session API is required by the selected direction. Shared budgets and authorization remain application policy. The main assistant and Memory agent can both iterate; background synthesis is a separately scheduled task using the same validated memory commit path.

## Proposed event flow

1. Capture finalizes media or imports a file; transcription emits versioned passages with timestamps.
2. Source service persists the revision and publishes an ingestion/change event.
3. Memory indexes/synthesizes eligible sources; live insights may react before final meeting closure.
4. Chat assembles a bounded context and asks memory for evidence as needed.
5. An approved action is executed by the action service, with idempotency and a receipt; neither a model answer nor a memory write proves success.
6. Corrections and deletion invalidate affected memory, indexes, chat checkpoints and suggestions through their source dependencies.

Event formats and interfaces across capture/transcription/chat/actions are still design work. Existing JSON contracts describe only the proposed memory boundary.

## Design entry points

[Memory](subsystems/memory/README.md), [chat/context](subsystems/chat/context-and-compaction.md), [capture](subsystems/capture/README.md), [transcription](subsystems/transcription/README.md), [insights](subsystems/insights/live-insights.md), [models](platform/models-and-providers.md), [storage](platform/storage-and-lifecycle.md), [embedding migration](platform/embedding-index.md), [policy](platform/data-policy.md).

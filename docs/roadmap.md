# Application implementation roadmap

Status: **proposed execution sequence; technology and product agreements are in the decision register**. This roadmap does not approve detailed contracts/tests or claim the entire application research is complete.

## 1. Finish the first implementation boundary

Review the draft memory tool/data contracts, chat/run event boundaries and context policy. Genkit core, Dart/Flutter and Drift are selected; another open-ended framework selection exercise is unnecessary. Choose the first provider/model pairs, hardware target and local inference approach. Embedding model choice remains a measured decision. Resolve only the interfaces needed for the first working checkpoint rather than freezing speculative application APIs.

## 2. Build an isolated memory checkpoint

The [durable foundation](subsystems/memory/durable-foundation.md) now implements source revisions, notebook commits, provenance/lifecycle fences, jobs and a source-only importer in pure Dart with Drift. Execution/read-set tracking and isolated retrieval replay now exist. The [live-provider checkpoint](platform/live-providers.md) has verified bounded OpenAI execution; Gemini tool execution and same-machine inference remain unverified. The [hybrid retrieval checkpoint](demos/hybrid-retrieval.md) now evaluates lexical, exact-vector and fused retrieval with explicitly synthetic vectors. Semantic grading remains open. Establish source revisions and evidence-linked notebook changes before model-generated synthesis. Follow the [memory milestones](subsystems/memory/implementation-plan.md), reviewing their proposed acceptance cases as implementation is scoped. UI and audio are not prerequisites.

## 3. Integrate agent execution and local embeddings

The [Memory-agent runtime](platform/agent-execution.md) now connects Genkit core to controlled tools, context bounds, cancellation and budgets using registered scripted models. The [main-assistant delegation checkpoint](platform/assistant-delegation.md) now demonstrates repeated Memory-agent calls with shared budgets and conservative freshness checks. Integrate one chosen API model and one same-machine model early. The versioned index boundary and source-only hybrid reference now exist, including an [opt-in Memory-agent query-encoding capability](demos/hybrid-memory-agent.md) with offline delegated citation tests. Select the local embedding default using representative retrieval/resource measurements independently of synthesis. The live-provider checkpoint includes a narrow Responses adapter; extend it only for capabilities that have explicit tests and provider validation.

## 4. Add chat history and context management

Build the minimum agreed chat UX and canonical event persistence, streaming outcomes, working-context assembly and compaction. Validate corrections, source references, tool groups and stop/restart behavior without relying on the Flutter shell. Evaluate compaction quality separately from long-term memory synthesis. Exact thread/edit/regeneration features remain open.

## 5. Complete capture/transcription and desktop research

Choose the first OS, capture mechanism, ASR/diarization models and distribution/lifecycle design. Build recording/import and transcription into the same source revision boundary. Establish managed media/model files, process ownership, resource scheduling and recovery before continuous recording. These tracks can progress alongside memory work after their interfaces are understood.

## 6. Integrate the application

Connect the Flutter UI to the tested services. Validate recording-to-transcript-to-memory-to-chat on representative permitted data and the target hardware. Add live provisional insights and controlled action execution when their authorization/contracts are ready. Calendar/Slack/Notion integration and automatic meeting detection require their own acceptance evidence.

## 7. Harden for regular personal use

Establish retention, encryption, backup/restore and deletion behavior; implement the embedding-model migration UX and recovery protocol; verify offline behavior, long-history quality, resource limits, release packaging and upgrades. Product naming, sharing and distribution remain separate decisions.

## Immediate next deliverable

The [run gateway and retrieval replay harness](subsystems/memory/runs-and-replay.md) now capture context/read sets, gate commits/releases and report deterministic retrieval metrics. The [controlled Memory-agent runtime](platform/agent-execution.md) now executes iterative searches and validated notebook updates through that boundary. The [live-provider checkpoint](platform/live-providers.md) now verifies OpenAI execution; Gemini live tool behavior remains unverified after HTTP 503 failures. The [hybrid checkpoint](demos/hybrid-retrieval.md) now provides durable staged indexes, exact cosine, lexical fusion and isolated synthetic replay. Next select and validate a same-machine embedding runtime/model through primary-source research, representative held-out retrieval and target-machine resource measurements. Validate Gemini availability and a same-machine chat adapter separately; semantic grading remains necessary before background synthesis. No paid evaluation or broad production API is authorized solely by this roadmap. The existing [review handoff](review-and-handoff.md) records what has actually been verified.

## Desktop integration track (2026-11-17)

The [Linux desktop checkpoint](demos/linux-desktop.md) runs the existing source/chat stores and read-only agents behind explicit transcript import and provider settings. It is an additional hands-on integration track, not a replacement or reduction of sections 1–7. Source import, lexical browsing and durable independent investigations have offline/native evidence; cross-turn context and effectful execution integration are still incomplete. Media storage from PR9 is included on the base without a capture connection. Keep all remaining feature and acceptance work above open.

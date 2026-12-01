# Application architecture

The Flutter desktop app owns the local workspace, provider settings, and user actions. Capture writes WAV tracks to the media library. Transcription turns selected audio into timestamped source revisions. The memory store indexes those revisions, and the chat store saves questions, answers, and citation references separately.

## Answering

1. **Send** creates or starts a run in `ChatStore`. `ChatContextAssembler` builds a bounded prompt from the conversation and checks eligible prior evidence.
2. `DesktopController` opens an `AnswerRun` and calls `AssistantAgent.answer` with the selected model. A single Genkit loop can find and read meetings, originals, and summaries. The desktop supplies note tools and, when enabled, personal-memory tools.
3. The host maps the model's citation handles to the exact original evidence shown during the run. The agent checks source availability at release and marks superseded revisions as historical.
4. The app rechecks cited sources under the memory write lock before completing the chat transaction. A withdrawn citation blocks the save. Reopening a citation checks the current source state again.

The loop uses a request budget and reserves a final response without tools. It can compact in-run context and recover from bounded tool errors. See the [tool surface](platform/agent-execution.md) and [chat context guide](subsystems/chat/context-and-compaction.md).

## Background work

The local E5 index provides optional semantic scores to the same chunk search used by the assistant. Lexical search uses the current transcript revisions directly. See the [embedding lifecycle](platform/embedding-index.md).

Background and on-demand synthesis use `MemoryRun` and a fenced publication path for machine-written meeting summaries. User notes and personal preferences have their own stores and editing controls. See the [memory subsystem](subsystems/memory/README.md).

Live transcription can feed the [recording heads-up](subsystems/capture/heads-up/README.md). Supported external writes use the desktop's [integration review](subsystems/integrations/desktop.md).

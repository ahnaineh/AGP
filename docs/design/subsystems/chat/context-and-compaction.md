# Chat context and compaction

Each Send assembles context from the local chat journal using `ChatContextAssembler`. It supplies the current question and a bounded portion of prior conversation. Prior answers whose evidence is unavailable are omitted from model context. The saved journal remains the place to revisit those turns and check their citations.

The host can summarize an eligible older prefix when assembling context. Compaction can use the chat model or an authorized override. If the provider cannot produce a usable summary, the desktop can send a bounded history without it. A saved conversation summary represents prior chat context. A new answer gets new citation handles from its own tool calls.

During the tool loop, the agent can compact earlier tool context to make room for later turns. Before dispatch and publication, the desktop checks that the chat context can still be used. An in-progress attempt recovered after interruption is shown in the journal. A new Send can use the existing conversation as history.

`ChatStore` fences writes with the current writer token. The desktop saves a completed answer and its evidence envelope in the chat transaction, under the separate memory citation fence. See the [chat package](../../../../packages/agp_chat/README.md) and [assistant execution](../../platform/agent-execution.md).

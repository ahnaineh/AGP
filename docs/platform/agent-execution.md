# Assistant execution

`AssistantAgent.answer` runs one Genkit loop for a question. The host supplies a model, request budget, cancellation/deadline, allowed processing localities, and an `AnswerRun`. The model picks tools and their arguments. The host bounds and validates the calls. A tool error can be returned to the model for recovery. Near the request limit, the agent forces a final turn with tools disabled.

| Tool | Purpose |
| --- | --- |
| `agp_search` | Search speaker-turn chunks with optional meeting, speaker, and time filters. |
| `agp_list_meetings` | List meetings, optionally within a date range. |
| `agp_read_source` | Read an original window by source and optional revision, chunk, or time. |
| `agp_find_summaries`, `agp_read_summary` | Find and read machine-written meeting summaries. |
| `agp_user_notes` | Read user notes for a meeting when the host supplies a reader. |
| `agp_personal_search` | Read preferences when the user enables personal memory for the session. |

Desktop Send and retry use these read-only tools. Library callers must explicitly pass `readOnly: false` and supply writers to expose note or personal-memory mutations. See the [threat model](../security/threat-model.md).

The host issues S handles for original sources, N for user notes, and P for personal memory. The model uses these handles in the answer. For source spans, the ledger records what the model saw and release tests whether the cited revisions remain available. Optional [presentations](../subsystems/chat/answer-presentations.md) need verbatim quotes.

The desktop rechecks cited sources under the memory write lock before publishing to the [chat journal](../subsystems/chat/context-and-compaction.md). The [package guide](../../packages/agp_agent/README.md) shows how to call the agent.

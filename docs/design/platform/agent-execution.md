# Assistant execution

`AssistantAgent.answer` runs one Genkit loop for a question. The host supplies a model, request budget, cancellation/deadline, allowed processing localities, and an `AnswerRun`. The model picks tools and their arguments. The host bounds and validates the calls. A tool error can be returned to the model for recovery. Near the request limit, the agent forces a final turn with tools disabled.

| Tool | Purpose |
| --- | --- |
| `agp_search` | Search speaker-turn chunks with optional meeting, speaker, and time filters. |
| `agp_list_meetings` | List meetings, optionally within a date range. |
| `agp_read_source` | Read an original window by source and optional revision, chunk, or time. |
| `agp_find_summaries`, `agp_read_summary` | Find and read machine-written meeting summaries. |
| `agp_user_notes` | Read user notes for a meeting when the host supplies a reader. |
| `agp_note_add`, `agp_note_revise` | Use the host's meeting-note writer when supplied. |
| `agp_personal_search`, `agp_personal_save`, `agp_personal_forget` | Use the host's personal-memory permissions when enabled. |

The host issues S handles for original sources, N for user notes, and P for personal memory. The model uses these handles in the answer. For source spans, the ledger records what the model saw and release tests whether the cited revisions remain available. Optional [presentations](../subsystems/chat/answer-presentations.md) need verbatim quotes.

The desktop rechecks cited sources under the memory write lock before publishing to the [chat journal](../subsystems/chat/context-and-compaction.md). The [package guide](../../../packages/agp_agent/README.md) shows how to call the agent.

## Tool contracts

Every tool takes one JSON object and returns one JSON object. A result larger than the per-call limit (7,000 characters by default, less when the context is nearly full) is shortened before the model sees it: passages are trimmed, summary blocks dropped from the end, and note lists paged with `next_offset`.

| Tool | Required input | Optional input | Returns | Tool-specific errors | Side effect |
| --- | --- | --- | --- | --- | --- |
| `agp_search` | `query` (or an empty query with `order` `newest`/`oldest`) | `meeting_ids`, `speakers`, `kinds` (`transcript`, `user_message`, `imported_document`), `from`/`before` (ISO dates), `at_from`/`at_to` (`mm:ss`), `order`, `exact`, `limit` 1–15 (default 8) | `passages`: each with `cite` (S…), `source_id`, `revision`, `chunk`, `meeting`, `when`, `at`, `speakers`, `text`; notes when semantic search or translation fell back | unknown `order` or `kind`; `limit` out of range; no query when ordering by relevance; bad date or time | None |
| `agp_list_meetings` | — | `from`, `before` | `meetings`: `id`, `title`, `started_at`, `speakers`, `duration` | bad date | None |
| `agp_read_source` | `source_id` | `revision`, `chunk` + `radius` 0–3 (default 1), `at_from`/`at_to` | `cite` (S…), `meeting_id`, `recorded_at`, `chunks`, `from`/`to`, `truncated`, `text`; `correction_reason` for a corrected revision | `radius` out of range; `not_found` when the source, range or revision is missing or removed | None |
| `agp_find_summaries` | `query` | — | `summaries`: `page_id`, `title` | — | None |
| `agp_read_summary` | `page_id` | — | `title`, `machine_written: true`, `blocks` | `not_found` | None |
| `agp_user_notes` | `meeting_id` | `offset` ≥ 0 | `notes`: `cite` (N…), `at`, `text`, `shortened`; `next_offset` when more remain | `offset` < 0; `not_found` outside the selected meeting | None |
| `agp_note_add` | `meeting_id`, `text` | `cite`: an S… handle the model was shown | `saved`: note handle and meeting | `cite` not a shown S… handle | Writes a note, after approval when the host asks for it; evidence is re-checked first |
| `agp_note_revise` | `note` (N… handle shown earlier), `text` | — | `revised`: note handle and meeting | `note` not a shown N… handle; the note changed since it was shown | Revises a note, after approval when asked |
| `agp_personal_search` | `query` | — | `entries`: `cite` (P…), `id`, `statement`, `topic`, `recorded_at`, `replaced` | — | None |
| `agp_personal_save` | `statement` | `topic`, `replaces` (an id the model was shown) | `saved`: the entry | `not_allowed` when saving is off; `replaces` not shown; statement too long | Saves a preference, after approval when asked |
| `agp_personal_forget` | `id` (shown earlier) | — | nothing, or `declined` | id not shown; `not_found` | Deletes a preference, after approval when asked |

Write tools are offered only when the host supplies a writer and the run is not read-only; personal-memory tools only when the user has turned them on. Integration tools from Calendar, Slack or MCP servers follow the same envelope and go through the same approval step. A declined approval is a normal result, `{"declined": true, "message": …}`, so the model tells the user and does not retry.

### Errors

| Error | When | What happens next | What the user sees |
| --- | --- | --- | --- |
| `invalid_arguments` | Input fails validation, does not match the schema, or uses a handle the model was not shown | Returned to the model as `{"error", "message"}`; it can correct the call | Nothing; the answer continues |
| `unknown_tool` | The model calls a tool that is not offered (including source deletion or URL fetch, which do not exist) | Returned with the list of available tools | Nothing |
| `not_found` | The requested source, range, summary, note scope or entry does not exist or was removed | Returned to the model | Nothing; if nothing is found the answer says so |
| `not_allowed` | A write the user has turned off | Returned to the model | The answer says it could not save |
| `budget_exhausted` | A batch asks for more tool calls than remain | Excess calls get this error and the model must answer with what it has | An answer marked "cut short by budget or context limits" |
| `evidence_withdrawn`, `evidence_unavailable`, `policy_denied` | Evidence was deleted or excluded mid-answer, a revision became unreadable, or policy forbids sending it | The run stops; nothing is published | An error on the turn; no answer is saved |
| `cancelled` | The user stops the turn or a deadline passes | The run stops | The turn ends without a saved answer |

Tests: [tool mistakes come back as errors the model can fix](../../../packages/agp_agent/test/src/assistant_test.dart), budget exhaustion, oversized batches and invalid personal saves in the same file; fabricated handles, unknown tools and withdrawn evidence in [prompt_injection_test.dart](../../../packages/agp_agent/test/src/prompt_injection_test.dart). Source: [tools.dart](../../../packages/agp_agent/lib/src/tools.dart), [assistant.dart](../../../packages/agp_agent/lib/src/assistant.dart).

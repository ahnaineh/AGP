# Interface failures: what the user sees

Each case sends a question through a real `DesktopController` to a scripted
model. The real chat widgets then show the result. The tests are in
[`apps/agp/test/desktop_interface_failures_test.dart`](../../../apps/agp/test/desktop_interface_failures_test.dart)
(13 tests). The workspace is a temp folder with one imported synthetic
transcript. No real people or meetings are involved.

The images are offscreen renders from that widget test. They use the real
widgets and fonts, in the light theme at 1100×700 logical pixels. They are not
captures of a running desktop build.

| Case | What the model or provider did | What the host did | What the user saw | What was saved |
|---|---|---|---|---|
| 1. Malformed tool call | Called `agp_search` with broken JSON (`{"query": "telescope`). A second test sends `query: 42`, which fails the schema. | Sent `invalid_arguments` back to the model. The model searched again and cited the passage. | The answer with citation [1]. Sources opens the exact passage. The reply details say "1 recovered mistake". ![Malformed tool call](01-malformed-tool-call.png) | The answer, with one citation pinned to revision 1 and to the exact span the model was shown. |
| 2. Fabricated citation | Cited `S99`, which it was never shown. | Asked again: "Your reply included citation handles you were not given." If the model never stops, the host removes `S99` and adds a note. | The corrected answer. If stripped, a note: "Removed 1 citation(s) to evidence the assistant was not shown." (no image) | Only citations the model was shown. `S99` is never saved. If a citation was stripped, the answer is saved as `partial`, because its claim is no longer cited. |
| 3. Empty or cut-off reply | Sent empty text every time. Or the reply was cut off by the output limit (`status: incomplete`, `max_output_tokens`, the Responses API form of `finish_reason: length`). | Asked again, up to 6 times. A reply cut off once was repaired on the next try. | Empty every time: "The model response did not match the adapter protocol." with Try again. The test finds the Try again button, then calls `c.retry` directly (it does not tap the button). That retry succeeds once the provider answers. Cut off every time: the readable start of the answer ("Jon will book the tele", not the raw JSON) with "The reply had no verified structure or citations." ![Empty and cut-off replies](03-truncated-reply.png) | Empty: nothing. Cut off every time: kept with status `partial` and no citations, never as a complete answer. |
| 4. Meeting deleted mid-answer | The model read a passage. The user then deleted that meeting before the final reply. Two more tests: an "All meetings" answer paused just before it commits, and Stop combined with a deletion or retention expiry. | Stopped the answer at once and recorded `evidence_withdrawn`. The final reply was never published, even when the deletion came while it was being committed. The first cause wins: Stop, then a deletion, stays "cancelled". | "A meeting the answer relied on was deleted or excluded while answering, so the answer was withheld." with Try again. After Stop: "Answer cancelled." ![Meeting deleted mid-answer](04-source-deleted.png) | No answer. After the transcript is imported again, the test calls `c.retry` directly (as in case 3), and it saves a cited answer for the new copy. |
| 5. Transcript revised mid-answer | Revision 2 arrived before the final reply, as live transcription would write it. The transcript edit dialog is refused while Duo answers. | Kept the citation on revision 1 and marked it historical. | The evidence panel says "Historical citation. A newer source revision exists. Ask again for current evidence." (no image) | The answer, with its citation pinned to revision 1 and marked historical. |

## Bugs these tests found, now fixed

- **Broken tool-argument JSON failed the whole answer.** The user saw "The
  provider request failed. Check network, model ID and account availability."
  The model never got a chance to fix the call. Now the OpenAI Responses and
  Chat Completions adapters pass the raw text on, and the model gets
  `invalid_arguments` like any other bad call.
- **Deleting a meeting mid-answer only said "Answer cancelled."** Now the chat
  says the meeting was deleted and the answer was withheld. The run is still
  cancelled, and Try again works as before.
- **A deletion could lose to the answer it should stop.** In an "All meetings"
  answer, the deletion first looked up which meeting each shown passage came
  from. That lookup waited for the answer's commit, so the answer was saved.
  Now a manual deletion cancels first, then decides the reason.
- **A deletion could relabel Stop.** The first cause is now kept, so Stop
  followed by a deletion or retention expiry still says "Answer cancelled."
- **Tool arguments that were valid JSON but not an object** (`[]`, `42`,
  `null`) failed the answer, and the OpenAI-compatible server path still
  failed on malformed JSON. Both now get `invalid_arguments`, with the original
  string replayed. Anthropic's native `tool_use.input` must still be an object.
- **A reply cut off every time showed raw JSON.** Now only the readable start
  of the `answer` (or `text`) string is saved, with JSON escapes decoded.
- **A stripped invented citation left the answer marked answered.** It is now
  `partial`, with the same removal note.
- **Gemini `MALFORMED_FUNCTION_CALL` and ChatGPT plan `response.incomplete`
  ended the answer.** The model is now asked to reply again, like a malformed
  reply. A plan reply cut off by the output limit is treated like the API's
  cut-off reply.

## Regenerate the images

From `apps/agp`:

```sh
AGP_INTERFACE_FAILURE_SCREENS="$PWD/../../docs/evaluation/interface-failures" \
  flutter test test/desktop_interface_failures_test.dart
```

Without the variable, the test writes nothing.

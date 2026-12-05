# Interface failures: what the user sees

Each case sends a question through a real `DesktopController` to a scripted
model. The real chat widgets then show the result. The tests are in
[`apps/agp/test/desktop_interface_failures_test.dart`](../../../apps/agp/test/desktop_interface_failures_test.dart)
(9 tests). The workspace is a temp folder with one imported synthetic
transcript. No real people or meetings are involved.

The images are offscreen renders from that widget test. They use the real
widgets and fonts, in the light theme at 1100×700 logical pixels. They are not
captures of a running desktop build.

| Case | What the model or provider did | What the host did | What the user saw | What was saved |
|---|---|---|---|---|
| 1. Malformed tool call | Called `agp_search` with broken JSON (`{"query": "telescope`). A second test sends `query: 42`, which fails the schema. | Sent `invalid_arguments` back to the model. The model searched again and cited the passage. | The answer with citation [1]. Sources opens the exact passage. The reply details say "1 recovered mistake". ![Malformed tool call](01-malformed-tool-call.png) | The answer, with one citation pinned to revision 1 and to the exact span the model was shown. |
| 2. Fabricated citation | Cited `S99`, which it was never shown. | Asked again: "Your reply included citation handles you were not given." If the model never stops, the host removes `S99` and adds a note. | The corrected answer. If stripped, a note: "Removed 1 citation(s) to evidence the assistant was not shown." (no image) | Only citations the model was shown. `S99` is never saved. |
| 3. Empty or cut-off reply | Sent empty text every time. Or the reply was cut off by the output limit (`status: incomplete`, `max_output_tokens`, the Responses API form of `finish_reason: length`). | Asked again, up to 6 times. A reply cut off once was repaired on the next try. | Empty every time: "The model response did not match the adapter protocol." with Try again. Try again works once the provider answers. Cut off every time: the cut-off text with "The reply had no verified structure or citations." ![Empty and cut-off replies](03-truncated-reply.png) | Empty: nothing. Cut off every time: kept with status `partial` and no citations, never as a complete answer. |
| 4. Meeting deleted mid-answer | The model read a passage. The user then deleted that meeting before the final reply. | Stopped the answer and recorded `evidence_withdrawn`. The final reply was never published. | "A meeting the answer relied on was deleted or excluded while answering, so the answer was withheld." with Try again. ![Meeting deleted mid-answer](04-source-deleted.png) | No answer. After the transcript is imported again, Try again saves a cited answer for the new copy. |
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

## Open

- When every reply is cut off, the partial answer shows the raw JSON fragment
  (`{"answer":"Jon will book the tele`). It is marked with a note and has no
  sources, but it is not readable. This is existing behaviour and is left
  unchanged here.

## Regenerate the images

From `apps/agp`:

```sh
AGP_INTERFACE_FAILURE_SCREENS="$PWD/../../docs/evidence/interface-failures" \
  flutter test test/desktop_interface_failures_test.dart
```

Without the variable, the test writes nothing.

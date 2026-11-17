# HarborPulse offline evaluation

The fictional HarborPulse revision 2 transcript contains 15 meetings and 186 blank-line-delimited passages. The revision 1 key contains 110 questions. The runner uses Python 3.10 or newer and the standard library. It reads both attachments in place and writes fresh, ignored artifacts under `eval/runs/`.

```sh
transcript=$(printf '%s\n' /home/ahnaineh/.t3/userdata/attachments/*021ca47d*)
key=$(printf '%s\n' /home/ahnaineh/.t3/userdata/attachments/*78d40b00*)
./eval/harborpulse.py baseline --transcript "$transcript" --key "$key" \
  --output eval/runs/harborpulse-baseline.json
./eval/harborpulse.py prepare-replay --transcript "$transcript" --key "$key" \
  --output eval/runs/harborpulse-live-packet.json
python3 -m unittest discover -s eval -p 'test_harborpulse.py' -v
```

## Lexical baseline

The standalone baseline ranks transcript passages with BM25 over lowercase words and hyphenated identifiers, using a fixed stop list and transcript order to break ties. It indexes only speaker turns. Every passage has its meeting ID, recorded time and original one-based line span. All questions run against the completed transcript. Time constraints appearing in question text are left to the retrieval or answer method.

Only question IDs and wording are projected from the key into ranking and replay preparation. Scoring joins the category and evidence markers after ranking. The test suite mutates answer prose, evidence and categories to check that rankings and replay bytes stay identical. The transcript parser rejects a misplaced or appended key.

| Top passages | Any listed meeting | All listed meetings | All listed meeting/speaker pairs |
| ---: | ---: | ---: | ---: |
| 1 | 55/105 | 46/105 | 42/105 |
| 5 | 94/105 | 84/105 | 82/105 |
| 10 | 102/105 | 97/105 | 96/105 |
| 20 | 105/105 | 103/105 | 103/105 |

The key identifies meetings and speakers, so these counts measure locator coverage. A passage can mention the right speaker in the right meeting without supporting the claim. The 5 questions marked unanswerable stay in the report with null coverage. The baseline generates no answers, and semantic status is ungraded.

## Parent replay handoff

`harborpulse-live-packet.json` contains eight fixed cases, Q009, Q047, Q053, Q072, Q094, Q105, Q109 and Q110. They cover a filing receipt, missed commitments, a false threshold event, an installation status, a demonstration outcome, and two abstention cases. Send only the current request's `payload`. Each contains the system instruction, the question and at most eight retrieved transcript passages with citation IDs. Keep the key and baseline report on the scoring side.

This packet defines a single-turn lexical-context replay. Its host limits are eight total provider requests, one per question, sequential dispatch, zero retries, a 45-second request timeout, and at most 512 output tokens per request. Each compact UTF-8 JSON payload is limited to 12,000 bytes. Read the limits from the packet and enforce them at the host boundary. Provider request wrappers require their own accounting. The parent must authorize the provider, model and budget and account for failed or uncertain attempts. The runner has no provider transport and reads no credentials.

The parent can save model results as a separate private JSON file with the SHA-256 of the exact packet bytes and one row per completed, failed or skipped question. Preserve the raw provider responses and attempt journal separately. For example, this is a scoring input with a skipped request.

```json
{
  "packet_sha256": "<sha256sum of harborpulse-live-packet.json>",
  "results": [{"question_id": "Q009", "status": "skipped"}]
}
```

For `answered` or `abstained`, include a nonempty `answer` string and a `citations` array of passage IDs. The offline scorer accounts for omitted rows as missing, checks cited IDs against the question's delivered passages, and measures locator coverage. It leaves answer accuracy, chronology and abstention ungraded. Raw answer prose stays in the parent-owned results.

```sh
./eval/harborpulse.py score-replay --transcript "$transcript" --key "$key" \
  --packet eval/runs/harborpulse-live-packet.json \
  --results eval/runs/harborpulse-live-results.json \
  --output eval/runs/harborpulse-live-citation-report.json
```

## First live replay

Eight OpenAI Responses requests (gpt-4.1-mini), no retries. Each question received only its lexical passage packet. Q009 failed request validation before answering: JSON mode required the input message itself to mention JSON. The remaining seven included that instruction. Four outcomes matched the key on inspection: Q047, Q072, Q094, and the Q105 abstention. Q053 identified the clock offset but added a causal explanation beyond the reference answer. Q109 incorrectly asserted a post-January-20 outcome when the transcript ends January 20. Q110 missed two required follow-ups and included unrelated actions. These are qualitative observations on a small development set, not a benchmark accuracy estimate. This replay uses the standalone BM25 runner, not the desktop Memory agent.

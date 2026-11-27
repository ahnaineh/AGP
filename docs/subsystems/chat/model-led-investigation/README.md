# Model-led Desktop investigation

Desktop Send keeps working while the model follows a distinct lead. The assistant and its Memory delegations share one usage counter. There is no preset number of provider requests, tools, semantic queries, or minutes per investigation. Explicit caller budgets still apply in bounded runs. A repeated identical action without progress can end with a model-stalled error. An exhausted search can finish with evidence and scoped gaps. Provider failures retain their own error codes.

## Token check-in

The first check-in is at 100,000 cumulative input plus output tokens. It appears before the next eligible model request. A request already in flight can take the total past the threshold, and a final answer can publish without a check-in when it needs no further request. Continue grants another 100,000 tokens from the displayed total. Stop dispatches nothing further. Check-ins have no timer.

The app counts each admitted Chat, Memory or conversation-compaction response once. It uses reported input and output or a reported total when one component is unavailable. Cached input and reasoning already included in those totals count once. When usage is missing or interrupted, the app shows an estimate based on serialized request bytes and allowances for completion and retained opaque reasoning. A crash can leave the estimate in place. This count is independent of provider billing.

Accounting and the pending prompt travel with the local investigation checkpoint. A paused turn reopens without sending a request. Continue preserves the visible turn and restores valid saved evidence. After an app restart it starts another numbered attempt. Old attempts created before token accounting do not have a persisted total.

## Context and genuine limits

At 75% of the adapter's working context allowance, the assistant and Memory investigator retire older complete exchanges. The bounded record preserves tool roles, queries, observed coverage, completed work and open leads where space permits. Span pointers carry exact source revision and UTF-16 offsets. Tool responses remain untrusted and citation publication still reopens the original under a freshness fence. Private query wording is kept out of the durable checkpoint.

When a provider rejects the context, the runtime tries a smaller context if it can retire more history. An irreducible request surfaces the provider capacity error. Running-history compaction makes zero additional model calls. Separate provider-backed conversation compaction contributes to the same usage ledger. The adapter still bounds individual payloads and completions and retains its 90-second transport timeout. Local embedding operations retain their individual input and timeout constraints.

## Verification

| Replay | Observed result |
| --- | --- |
| Long scripted Desktop Send | 130 requests, 122 tools, 183 internal operations and six delegations. 97 compactions included recovery from one injected provider context-overflow response. One exact revisioned citation reopened. |
| Scripted Terra over the Responses wire contract | 20 requests to 106,201 tokens and three requests after Continue. Zero requests while paused or reopening. Three requests carried compacted context. The same visible turn completed in two attempts at 115,970 tokens with one exact citation. Zero paid requests. |
| Saved archive copy with deterministic Desktop Send | Four requests, peak request 30,115 bytes, 12 packed search results, and three target spans. All three citations reopened from SQLite. The copy used a scripted transport. |
| Token boundary controls | The 99,999-token request allowed one more request. The next request reached 100,000 and paused. A later request overshot to 200,005. Duplicate Continue granted one interval. Missing usage remained labeled estimated after reopening. Stop dispatched zero additional requests. |

[Raw replay counts](replay-counts.json) contain the request and evidence counts. The archive contents and its original request journals stayed local. The screenshots use a synthetic fixture rendered through the Desktop Flutter widgets.

[Check-in](01-token-check-in.png) · [Completed turn](02-token-check-in-completed.png)

| Local suite | Passed | Optional skips |
| --- | ---: | ---: |
| Desktop | 290 | 12 |
| Agent | 342 | 8 |
| Memory | 158 | 2 |
| Chat | 55 | 0 |

All four static analyzers reported no issues. The scripted tests cover cancellation, changed source revisions and end-to-end whole-archive traversal. The offline archive replay used the ordinary Send button with an intercepted transport. Native package smoke coverage is reported separately from those replay results.

## Linux package

The amd64 package is `agp-meeting-notebook` version `0.1.1+model-led-investigation`, 116,082,294 bytes. SHA-256 is `5af19e59f99cc2900ce9b2dc2fc6901d2fea54e865aa073f1ebc53566214b302`. The runtime code last changed at `44d3eb7`.

Dependency resolution simulated an upgrade from the PR32 package. The extracted binary opened a native X11 window, created an isolated workspace, dispatched zero requests, and exited with status 0. A separate native UI automation attempt timed out before submitting the archival question. The offline Desktop widget replay above exercised Send, exact citation release, and reopening.

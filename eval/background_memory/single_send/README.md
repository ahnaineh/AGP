# Desktop single-Send overview replay

The candidate recovered **20/20 frozen overview takeaways in each arm**, up from **4/20** in the preserved prior desktop replay. Each Send reviewed all 13 eligible meetings in its history and made six intercepted chat requests. The prior Send reviewed the five newest meetings and made three intercepted requests.

| Across both histories, per arm | Prior off | Prior on | Single Send off | Single Send on |
|---|---:|---:|---:|---:|
| Eligible meetings reviewed | 10/26 | 10/26 | 26/26 | 26/26 |
| Gold takeaways opened in original excerpts | 4/20 | 4/20 | 20/20 | 20/20 |
| Gold takeaways handed to the writer | 4/20 | 4/20 | 20/20 | 20/20 |
| Gold takeaways cited and released | 4/20 | 4/20 | 20/20 | 20/20 |
| Overview citations reopened at exact spans | 4/4 | 4/4 | 20/20 | 20/20 |
| Exact citations reopened across all turns | 14/14 | 14/14 | 30/30 | 30/30 |
| Successful turns durable after reopen | 10/10 | 10/10 | 10/10 | 10/10 |
| Current accounts after corrections | 0/26 | 26/26 | 0/26 | 26/26 |
| Overview excerpts marked as account leads | 0 | 0 | 0 | 26 |
| Intercepted overview chat requests | 6 | 6 | 12 | 12 |
| Intercepted chat requests across all turns | 38 | 38 | 44 | 44 |
| Intercepted synthesis requests | 0 | 28 | 0 | 28 |
| External provider requests | 0 | 0 | 0 | 0 |

In Glass Canal and Copper Orchard separately, gold went from **2/10 to 10/10** at every stage. The candidate submitted five batches of 3, 3, 3, 3 and 1 meetings, then one writer selection. It exposed 13 original excerpts and handed off ten candidates per history. The candidate reported zero partial meetings, used zero model tools, hit neither the eight-request cap nor the candidate limit, and released no extra or forbidden overview lines. Across both arms, all 16 focused answers and their exact citations matched the baseline. These turns cover original vs replacement decisions, old vs corrected revisions, and abstention when event occurrence was unverified. The two revision-1 citations per arm remained readable after their revisions were superseded and were marked superseded upon reopening.

With synthesis on, the overview requests marked all 13 excerpts in each history as account leads. Off and on exposed the same original text at the same exact spans and produced identical overview text and citations. These fixtures therefore show no incremental account benefit. Treatment published 13 accounts per history after 14 requests, including one request for the corrected revision. Off retained import-triggered pending or superseded jobs, with zero synthesis dispatches or account publications.

## Exact overview citations

Ranges are half-open UTF-16 offsets in the indicated source revision. Each candidate span below was observed on the wire, bound to a writer candidate, released and reopened from desktop storage in both arms. ★ marks the spans also released by the prior overview. The [scored results](results.json) contain each exact gold quote and its per-stage evidence. The [request and persistence trace](trace.json.gz) contains verbatim excerpts, writer IDs, saved answers and reopen results.

| Glass Canal | Copper Orchard |
|---|---|
| `canal-barrier@1 [0,122)` | `orchard-struts@1 [0,121)` |
| `canal-grant@1 [0,114)` | `orchard-lease@1 [0,121)` |
| `canal-power@1 [0,127)` | `orchard-sensor@1 [0,138)` |
| `canal-water@1 [0,121)` | `orchard-heat@1 [0,120)` |
| `canal-parts@1 [0,153)` | `orchard-strain@1 [0,143)` |
| `canal-training@1 [0,130)` | `orchard-consent@1 [0,136)` |
| `canal-alarm@1 [0,107)` | `orchard-pager@1 [0,110)` |
| `canal-storage@2 [0,104)` | `orchard-meter@2 [0,113)` |
| ★ `canal-access@1 [0,128)` | ★ `orchard-crew@1 [0,126)` |
| ★ `canal-records@1 [0,103)` | ★ `orchard-retention@1 [0,109)` |

## Saved progress and failure controls

- The four uninterrupted Sends wrote checkpoints at 0, 3, 6, 9, 12 and 13 visited meetings. The last callback saved the candidates before final selection. The complete checkpoint in the published answer superseded that sidecar on reopen. All four reopened with no pending overview.
- Separate fresh profiles used the same frozen import and correction frontiers. Glass Canal was cancelled while the third batch request was blocked. Copper Orchard returned a synthetic HTTP 503 on that request. Both checks ran with accounts off and on. The durable turn statuses were respectively `cancelled / cancelled` and `failed / provider_http`. Each journal recorded three admissions and their outcomes. All four interrupted turns exposed no released answer or partial evidence card.
- All four interruptions preserved a pending checkpoint at 6/13 with three exact candidates. Reopening preserved the journal and checkpoint and sent zero requests. Explicitly sending “Continue the overview” started at meetings 7–9, reviewed meetings 7–13 in three batch requests, and made one writer request. The writer received all three saved candidates and selected all ten gold takeaways with exact citations. Each interruption plus continuation consumed seven chat requests. The prior replay supplied no comparable interruption or checkpoint data.
- The candidate trace keeps request bodies and responses from the mock, chat and synthesis request journals, and the saved progress snapshots. Request ledger reservations are synthetic bookkeeping. Provider usage and charges were zero.

## Method and attribution

The replay uses `DesktopController.ask`, the desktop Send handler’s entry point, plus production import, background synthesis, durable publication and citation reopening. The controls use the controller’s cancel and explicit continuation paths. The runner uses a new profile per arm, offline dependencies, a loopback-only namespace, an HTTP-client override, and the in-process Responses mock. The fixture JSON is copied byte-for-byte. Gold stays outside the worker and enters only post-run scoring.

The candidate batch extractor executes the same frozen probe used for the prior sample. The only reply adaptation selects numeric IDs from the candidate writer payload in supplied order, capped at ten. The prior writer also selects in supplied order. The adapter reproduced all **104** frozen chat and synthesis responses when fed the archived requests. The runtime supplies different excerpt sets, candidate ordering and request counts. The baseline is a preserved desktop trace, rescored from frozen inputs and gold. Both snapshots report the same Git HEAD, but 25 runtime files have different hashes and one file appears only in the candidate. The gain is an observed end-to-end coverage improvement under the scripted policy. This comparison does not isolate individual code changes or estimate equal-request-budget performance. Each fixture is a short, authored history. The run does not measure live inference, larger-archive quality or GUI interactions.

## Reproduce

From the shared checkout with Linux, Flutter, Dart, cached dependencies, system SQLite, `unshare` and `ip`:

```sh
cd eval/background_memory
sha256sum -c fixtures.sha256
sha256sum -c single_send/baseline.sha256
cd single_send
sha256sum -c SHA256SUMS
python3 run.py /tmp/agp-single-send-trace.json.gz
python3 score.py /tmp/agp-single-send-trace.json.gz /tmp/agp-single-send-results.json
```

The [baseline manifest](baseline.sha256) covers the frozen fixtures and baseline source, score, review and trace artifacts. [SHA256SUMS](SHA256SUMS) covers this follow-up. The trace contains the full per-file source hashes for its disposable runtime snapshot. Three fresh desktop runs agreed on every ordinary scored row and all interruption outcomes. Concurrent edits to `passage_search.dart` produced different hashes across the snapshots and continued after the published snapshot. The [verification record](verification.json) records the snapshot differences and six scorer corruption checks.

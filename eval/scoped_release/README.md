# Project authorization and archive release replay

The candidate starts from tree `bda7d8b7f8bc8e6924d51039ea37f475c50a0892`, the local merge of PR44 `413dbf693158bd8ef431f37bf1630741d51707a8` and PR45 `b978b56619db780b17d4479921013e4635bab0da`. The comparison uses that same tree and writer scripts before the candidate changes. The eight unchanged reviewer questions and originals are in [freeze.json](reviewer/freeze.json), SHA-256 `20f36fe5ece14c39d80b03a5b3c956bc5dc32d938b1883d7be09204c4b9a9e27`. Full serialized mock request bodies are emitted by the replay. The cooperative harness treats an absent statement array as an empty offer. Corpus, questions, and selection rules are otherwise preserved.

```sh
eval/scoped_release/replay.sh /tmp/scoped-release-replay
python3 eval/scoped_release/audit.py /tmp/scoped-release-replay
```

## First Send

Each cell goes through the production Flutter Send button, SQLite, archive retrieval, release, and citation reopening with scripted HTTP replies. The offline top-hit comparison returns only the first lexical opening from the pinned replay. The completion scorer checks answer terms, source identity, and the exact reopened text against the unchanged fixture. It applies the strict expected outcome for the negative attribution.

| Case | Pinned combination, broad writer | Candidate, same writer |
|---|---|---|
| June 5 and June 15 | Mixed scopes and asked for a year | Cedar then willow, both exact originals |
| After the mid-June switch | East basalt and Harbor willow | Willow, effective boundary and original |
| Did Omar select basalt for the original Harbor? | Mixed Harbor and East | Reports the unsupported attribution and cites Harbor's willow decision. The frozen target requires an explicit East comparison, so this remains partial. |
| Who signed off on copper? | Returned unrelated excerpts | Reported insufficient evidence, with no unrelated citations |
| Reopen Inez's correction | Opened only the correction announcement | Opened the announcement and the new value together, including after restart |
| Harbor East | Basalt | Basalt, exact East span |
| Neighbor after restart | Clarification | Harbor willow with effective date and exact original |
| Neighbor in a fresh chat | Clarification | Clarification without an investigation |

The top lexical hit and the pinned broad writer each completed **2/8**. The candidate completed **7/8** in each synthesis setting. The date controls resolved the left and right sides separately. On the tied day, the answer cited both originals and reported the disagreement. The new [controls](novel-controls.json) cover unrelated and unseen project names, positively supported attribution, exact dates and tied changes. The Desktop test also checks an independently supported owner beside a conflicted choice. Seven archive cases run under each of five reply formats, including an abstention and omitted fields. A separate Send test inspects the foreground, investigator, writer and learning bodies for new and ambiguous personal scopes and reopens both project values after restart.

| Frozen cases, 0–7 | Pinned chat requests / UTF-8 bytes | Candidate chat requests / UTF-8 bytes |
|---|---:|---:|
| Synthesis and learning off | 34 / 295,832 | 32 / 244,925 |
| Both on | 34 / 352,683 | 32 / 270,245 |

With both features enabled, each arm additionally used 21 meeting-synthesis requests and 10 personal learning requests for these cases. Each corpus was isolated. The archive comparison for case 0 plus case 3 stayed at eight chat requests. It went from 69,631 to 61,419 chat bytes with synthesis off and from 83,321 to 67,749 with both features on. Tokens in the replay are fixtures. The local neighbor resolution and the fresh-chat clarification remove two chat requests from the eight-case sequence.

## Authorization checks

- The new Tern Loom Bay Send exposed the Tern Loom value on both the pinned chat and learning wires. The candidate omitted both disclosures. The tests also exercised lowercase scope declarations, explicit multi-project comparisons, and corrected and superseded values after reopening.
- For the four original Harbor inquiries, no candidate chat or personal-learning body contained the East marker. Explicit East lookups still open East evidence. Consent-based background meeting synthesis processes eligible original meetings independently of the chat question. The synthetic marker still appeared there. Transcript text itself cannot establish a configured access policy.
- The archive scope check applies to supported choice forms with a named subject. It withholds unbound and mixed-subject openings for those requests. Search budget and original wording still constrain what the host can establish. Yearless dates use a single recording year among admitted subject records. If the recordings do not establish a single year, the release requests clarification. Neighbor lookup uses a unique prefix-related subject among the local matches and can still ask the user to name the project.

## Verification boundaries

The replay and tests exercise the host and provider serialization with synthetic content. Linux native smoke also built the application and reached a fresh first frame after hot restart using a verified local E5 bundle. Successful Terra routing, answer quality, latency, tokens, and charges remain unmeasured. The authorized OpenRouter credits and key metadata requests returned HTTP 200. Account credits less usage were −$0.202823487, so no inference request used the prior $0.25 pilot allowance.

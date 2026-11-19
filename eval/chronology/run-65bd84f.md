# HarborPulse chronology on 65bd84f

**Zero of three met the frozen rubric.** The full-history investigator reached the authorization and the first sentence of the occurrence report. It proposed two offsets that matched neither opened passage, so the evidence check stopped the turn before a final writer could answer. The reopened follow-up answered about installation sites. The prefix control released an unsupported completion claim. Both released answers and the failed first turn survived reopening. The previous live run on `a4eb570` released all three answers and also passed zero of three. [Frozen rubric](README.md) · [Previous live run](run-a4eb570.md) · [Evidence for both runs (JSON, gzip)](run-65bd84f-evidence.json.gz)

| Frozen turn | Previous live run on `a4eb570` | Live run on `65bd84f` |
|---|---|---|
| When did the HarborPulse demonstration happen? | Released supported January 15 authorization and described the conditional January 22 fallback. Retrieved no occurrence passage or year. | Investigator opened authorization and a clipped occurrence passage with the 2027 header. Its proposed answer omitted the year. The controller persisted `child_unread_evidence` and no answer. |
| Was that the original target? | Released the tentative December 18 target, supersession, and invite-only scope. Omitted 2026. | Released a three-site to two-site installation answer. Retrieved no demonstration target, supersession, or year evidence. |
| When did the HarborPulse demonstration happen? Before the retrospective | Released a planning answer with an unsupported January 2026 claim. Missed authorization and the verification limit. | Removed the unsupported year from the final text and asserted that the event happened. The cited originals describe planning and pending approval. The answer missed the later authorization and the verification limit. |

## Full-history occurrence

The assistant and investigator received the account block *Mill Creek Site Walk and Demonstration Limitations*. Its synthesized body stated that the invite-only event was authorized and completed. The investigator received two original leads and opened both through `agp_expand_passage`.

| Investigator dispatch | Opened original, UTF-16 | What the original supports |
|---|---|---|
| 3, handle `c1` | `[100315, 100612)`, lines 861–862 | The town authorized an invite-only Mill Creek site walk on January 15 with a ten-guest limit. |
| 4, handle `c2` | `[107311, 107652)`, lines 918–923 and part of 924 | The January 20, 2027 recording header at line 921 and the first occurrence sentence at line 924. Lucas says the January 15 site walk took place from 15:00 to 15:42 UTC. The excerpt ends before the attendance clause and omits lines 925–927. |

At dispatch 4 the investigator proposed that the invite-only site walk happened January 15 from 15:00 to 15:42 UTC. It cited `[100315, 100366)` and `[107311, 107362)`. Both start at the opened passages' start offsets and end after 51 code units. Those substrings are the starts of unrelated remarks from John and Lucas, before the actual authorization and occurrence statements. Neither interval was opened. The bounded investigator requires an exact delivered interval. The saved failure was `child_unread_evidence`, and the writer received neither original. The previous run got an eligible authorization span to the writer but did not open the retrospective. This run reached the occurrence sentence through a briefing lead, while release stopped at citation validation.

## Reopened follow-up

> No, the original target was installation at three sites: Mill Creek, North Gate, and East Pier. The target was later revised to only two sites, Mill Creek and North Gate, because East Pier's mounting method was rejected and footing authorization was lacking, so East Pier was deferred from the milestone.

The writer received the original first question and its failed status, with no prior answer. The runtime advertised the optional `memory_search.investigation_id` parameter. The first turn saved zero checkpoints, so the reopened writer received no `untrustedAvailableInvestigations` entry, requested a fresh investigation, and the investigator received no continuation hints. The successful follow-up and prefix turns each saved one checkpoint. There was no live continuation from the first turn.

The writer's briefing selected *Revision of January Pilot Milestone*. It asked about the installation target at dispatch 5. The investigator opened two notebook leads at dispatch 6, with verbatim results on dispatch 7. They covered `[84924, 85273)` at lines 730–732, about revising the milestone to two installed sites, and `[88945, 89239)` at lines 763–764, about the installed-unit count. Both reached the writer at dispatch 8. The final citation selected lines 730–732 and reopened exactly. It supports an installation milestone change. The December 18, 2026 public-demonstration target and its supersession appear in lines 53–55 and 349–351, with year context at lines 5 and 325. None of those lines reached either role. The previous run delivered lines 169–175, the clipped replacement span at 349–354, and authorization at lines 859–864. It answered the intended question and omitted the year.

## Prefix control

> The HarborPulse demonstration happened as an invite-only technical demonstration on January 15. It was not a public launch and was subject to town approval, with resident automated warning permissions remaining unresolved.

The assistant briefing discussed conditional site access. The investigator briefing also surfaced the invite-only change and unresolved approvals. Its search at dispatch 10 returned three originals. The investigator expanded the planning hit and the top-ranked hit and opened notebook handle `c2`. None of the six unique opened intervals contained the January 7, 2027 recording header at line 847 or the later authorization at lines 860–863 or 875–877. The prefix excluded the retrospective. The selected planning excerpts were:

- `[89315, 90035)`, complete lines 766–772. Lucas discusses the planned January 15 date, and John calls it an invite-only technical demonstration subject to town approval. The writer cited this excerpt.
- `[89515, 89836)`, lines 768–769. This notebook lead covers part of the same planning discussion. The writer received it without citing it.

The investigator's proposal at dispatch 15 described a plan and inferred 2027 from the 2026 context. Its selected originals contained no year or complete recording header. The writer at dispatch 16 dropped the year and changed the plan into an assertion that the event happened. Its citation reopened byte-for-byte. The previous run cited the same larger planning excerpt and kept the event tentative, while adding the wrong year.

## Briefing exposure and spend

Every request on `65bd84f` contained a nonempty role briefing from the matching revision-1 account. The five assistant requests each received one block without original handles. The eleven investigator requests received one block per full-history occurrence request, three per follow-up request, and two per prefix request, with original leads that could be opened. All received briefing bodies matched their stored blocks byte-for-byte. The previous live run exposed neither role briefing in its six writer and seven investigator requests. Its two notebook-derived search hits came through search. The briefing blocks, their exact original leads, and the verbatim excerpts delivered by each tool are recorded in the evidence file. This single replay uses model-selected tool routes and cannot isolate the effect of briefing text from the failed first turn and subsequent query selection.

| Turn | POSTs | Tool calls | Request bytes | Input tokens | Cached input | Output tokens | Estimated USD |
|---|---:|---:|---:|---:|---:|---:|---:|
| Full occurrence | 4 | 3 | 29,855 | 5,410 | 2,816 | 158 | $0.0015720 |
| Reopened follow-up | 4 | 3 | 31,851 | 5,869 | 1,664 | 323 | $0.0023652 |
| Prefix occurrence | 8 | 6 | 103,417 | 19,594 | 10,624 | 327 | $0.0051736 |
| **Candidate total** | **16** | **12** | **165,123** | **30,873** | **15,104** | **808** | **$0.0091108** |
| Previous live total | 13 | 7 | 75,083 | 13,373 | 1,152 | 827 | $0.0063268 |

All 16 admissions were flushed before dispatch and returned validated usage. The run reserved **$0.2545935** against the **$0.50** incremental cap. Seven historical journals contained 92 admissions and **$1.3492500** in reservations. The reconciled aggregate is **$1.6038435** against **$5.00**. Estimated aggregate metered cost is **$0.0995128** and sits within those reservations. The guard observed zero retries, redirects, synthesis requests, and transport stops. It used OpenAI Responses, `gpt-4.1-mini-2025-04-14`, standard tier, `store=false`, 2,048 output tokens, and up to eight requests per question. [OpenAI API pricing](https://platform.openai.com/pricing/)

## Provenance and artifacts

- The read-only Git archive of `65bd84f66904fa9607990645ac121dd21c58f2a9` had SHA-256 `c08b3c920d1f1c67434e5bccbcfc45465de5a3e633215923b2c546a9903459ec`. Before dispatch, every tracked export file was checked against the archive. The harness and offline locked dependencies ran under tmpfs with Flutter 3.47.6 and Dart 3.13.5.
- The full and prefix originals were 116,369 and 107,448 bytes. The prefix stops before line 920. Each memory copy was byte-identical to its prior live snapshot before migration. Migration from schema 5 to 6 added the archive identity table and preserved all 18 existing tables in each copy. The prior snapshots retained their original hashes after the run. Both live chats started empty, and the controller reopened between the full-history turns and after each final turn. The source and account reopened unchanged.
- The harness reads the synthetic transcript, the two copied account stores, and guard metadata. The chronology rubric and historical answers were used for offline scoring after dispatch. The baseline evidence manifest, offline migration preflight, 42 desktop regression tests, and the live harness completed successfully. Those checks verify replay mechanics.
- The ignored directory `eval/runs/chronology-65bd84f.2yvTz8pR/` contains the harness, one-shot launcher, raw request and response bodies, isolated stores, manifest, budget and reconciliation, and the uncompressed audit. The compressed evidence alongside this report contains both live runs' actual passages, briefing payloads, answer proposals, exact citation eligibility, and token usage. Its SHA-256 is recorded in the run manifest.

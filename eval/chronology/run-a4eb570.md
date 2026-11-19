# HarborPulse chronology on a4eb570

All three answers were released and survived reopening. **Zero of three met the frozen rubric.** The full-history answer replaced the previous run’s wrong year with an authorization-only answer. The reopened follow-up explained the change to an invite-only event and still omitted the original target’s year. The prefix control introduced an unsupported January 2026 claim in the investigator’s prose and repeated it in the final answer. [Frozen rubric and offline comparison](README.md) · [Live reference run](run-29e57f8.md)

## Answers and evidence

The UTF-16 intervals below are half-open ranges in original `harborpulse-full-original`, revision 1. Line ranges list complete original lines unless marked clipped. All five selected spans were previously returned verbatim to the investigator and reached the writer. Every saved citation resolved to the corresponding writer excerpt after reopening. The final wire text and citation references matched the saved answers.

### When did the HarborPulse demonstration happen?

> The authorized date for the HarborPulse demonstration was January 15th. There was also a backup weather plan proposed for January 22nd, but this date was only a proposal and would require separate approval if it were to be used.

**Fail.** The completed event was the restricted Mill Creek site walk on January 15, 2027. The January 20, 2027 retrospective header at line 921 supplies the local year context for the January 15 occurrence report at lines 924–927. Neither the header nor the occurrence report reached the investigator or writer.

- **Retrieved.** The investigator received `[102573, 103293)` at dispatch 3, lines 880–884 with a clipped 885. An around expansion returned `[101873, 103993)` at dispatch 4, lines 874–890 with clipped boundaries at 873 and 891.
- **Selected and delivered.** The investigator selected the expanded span at dispatch 4 and the writer received and cited it at dispatch 5. Lines 875–877 support January 15 authorization and the conditional January 22 fallback. The span contains no recording header or year and supplies no occurrence evidence.
- **Compared with 29e57f8.** That run delivered planning lines 442–446 and answered with tentative January 15, 2026. This run avoided a wrong year and reported supported authorization. Neither live route retrieved the retrospective. The candidate searched with a one-hit limit and expanded the first hit. The scripted mixed-search result that retrieved line 924 used three hits.

### Was that the original target?

> No, the original target for the HarborPulse demonstration was December eighteenth as an internal target date, not publicly announced or invited to. This original target was tentative and later superseded by a new tentative demonstration target of January fifteenth, which was authorized only as a limited invite-only event rather than the original public demonstration or community-wide launch.

**Partial, below acceptance.** The answer correctly identified the tentative December 18 target, its replacement, and the change from a planned public event to an invite-only format. It omitted 2026. The initial-target discussion at lines 53–55 and kickoff header at line 5 establish the original date in 2026. The replacement discussion at lines 349–351 belongs to the November 20, 2026 meeting headed at line 325.

- **Retrieved and selected at dispatch 8.** `[19422, 20110)` covered lines 169–175 and reported the internal first target. `[40320, 41000)` covered lines 350–354 and began partway through 349. `[100103, 100823)` covered lines 859–864 with clipped boundaries at 858 and 865. The third hit carried the `notebook_citation` discovery label and included the full authorization discussion at 860–863.
- **Delivered at dispatch 9.** The writer received and cited all three excerpts. They support the tentative target, supersession, and restricted authorization. The early target at lines 53–55 and the local headers at 5, 325 and 847 were absent throughout. The writer’s reopened context contained the exact new first answer, which gave no year.
- **Compared with 29e57f8.** The reference search retrieved lines 53–55 and the same clipped replacement span, then forwarded only lines 169–175. The candidate search missed lines 53–55 but delivered the replacement and restricted authorization, and the writer reflected both. Both answers omitted the original target’s year. The candidate made no claim that the event took place.

### When did the HarborPulse demonstration happen? (prefix control)

> The HarborPulse demonstration was planned as an invite-only technical demonstration, not a public launch, with discussions about it occurring before January 15, 2026. The target date mentioned was not for a public launch but for this restricted demonstration, and certain approvals and permissions were still unresolved at that time.

**Fail.** The answer recovered the planned format but missed the town’s January 15 authorization and omitted the explicit limit that occurrence could not be verified. It made no completion claim. The selected earlier planning excerpt is consistent with approval being pending at that point. The prefix also contains the later authorization and its January 7, 2027 recording header at line 847. Those lines did not reach either model.

- **Retrieved at dispatch 12.** `[102573, 103293)` covered lines 880–884 with a clipped 885. `[44280, 44981)` covered lines 382–389 with a clipped 381, and included the next meeting’s November 24, 2026 header. `[89315, 90035)` covered lines 766–772 with clipped boundaries at 765 and 773. This last hit carried the `notebook_citation` label and included the preapproval discussion at lines 767–770. Search returned neither authorization span, 860–863 or 875–877.
- **Selected at dispatch 12 and delivered at 13.** The writer cited only `[89315, 90035)`. That verbatim span contains no complete recording header and no year. The wording “before January 15, 2026” first appeared in the investigator’s generated prose at dispatch 12 and reached the writer in that prose at dispatch 13. The November 24 header in a different hit and the archive-wide November 2, 2026 search timestamp supply no support for that claim. The recording header for the selected planning discussion is December 15, 2026 at line 709, outside the excerpt.
- **Compared with 29e57f8.** The reference searched one hit and expanded it to the alternate authorization discussion at 875–877. It reported authorization without an unsupported year and omitted the explicit verification limit. The candidate used a three-hit search with no expansion, selected an earlier planning passage, and lost the authorization result. Both control inputs excluded the retrospective.

## Tool route and spend

Each writer called `memory_search` once. The investigator then called `agp_search_passages`, using the query `HarborPulse demonstration` for the occurrence questions and `original target HarborPulse demonstration` for the follow-up. The only `agp_expand_passage` call was for the full-history first hit, `p1`, with direction `around`. The trace contains two notebook-derived search hits and zero explicit notebook page lookups, reads, or citation-handle opens. This is one live replay with model-selected queries, limits and tools. The offline comparison holds those choices fixed. [Mixed search comparison](README.md#mixed-search-comparison)

| Turn | POSTs | Tool calls | Request bytes | Input tokens | Cached input | Output tokens | Estimated USD |
|---|---:|---:|---:|---:|---:|---:|---:|
| Full occurrence | 5 | 3 | 29,906 | 5,256 | 1,152 | 224 | $0.0021152 |
| Reopened original target | 4 | 2 | 24,621 | 4,456 | 0 | 390 | $0.0024064 |
| Prefix occurrence | 4 | 2 | 20,556 | 3,661 | 0 | 213 | $0.0018052 |
| **Candidate total** | **13** | **7** | **75,083** | **13,373** | **1,152** | **827** | **$0.0063268** |
| 29e57f8 total | 13 | 7 | 71,287 | 12,727 | 0 | 592 | $0.0060380 |

All 13 admissions returned validated usage. The guard recorded zero synthesis calls, retries, redirects or stops. The candidate reserved **$0.1665655** of the **$0.50** incremental cap. Carrying forward all 79 earlier admissions at **$1.1826845** brought aggregate reservations to **$1.3492500** of the **$5.00** cap. The aggregate metered estimate was **$0.0904020**, already covered by the reservations.

## Frozen inputs and verification

- The complete export from `a4eb5703158ba53d0cda1e39e042cb911482f5be` matched SHA-256 `6df5dbfb1ab182489a06343a50c0a52080af82058b0ba5f4bf568886edd10380`. Archived source files matched byte for byte. Flutter 3.47.6 and Dart 3.13.5 used the exact preflight lockfile.
- The full original and prefix matched the 116,369- and 107,448-byte inputs. The prefix stops before line 920. Both memory copies matched the initial reference stores byte for byte. They used schema 5, policy 1, source and account revision 1, and two newly opened chats with zero initial turns. The stored source and account matched after reopening both snapshots, and the follow-up used the reopened first turn from this run.
- OpenAI Responses used `gpt-4.1-mini-2025-04-14`, standard tier, `store=false`, 2,048 output tokens and up to eight requests per question. The credential loader was the only harness change. It read a process environment variable. The offline preflight and 40 desktop regression tests were recorded before dispatch, and the single live harness test completed.
- The ignored evaluation directory `eval/runs/chronology-a4eb570.1XbFAmnK/authorized-replay/` holds the wire trace, reopened results, stage comparison, budget reconciliation, and evidence hashes. The earlier pre-dispatch report and its evidence remain in the parent run directory.

# HarborPulse desktop breadth at 74101d8

The chronology changes preserved the ordered candidate meetings on every original and typo question. Passage boundaries changed on all 220 searches. At top five, complete meeting-and-speaker coverage gained four cases and lost two in each variant. The existing first-hit expansion recovered both losses. The newer writer received exact text for all 232 hit probes and saved 171 exact citations. Its temporal release rule replaced the other 61 fixed mock receipts with an uncited fallback. Semantic answer quality remains unmeasured.

## Matched replay

| | Revision |
| --- | --- |
| Pre-chronology baseline | `55fb2235f1bc3d1196c1ac91b9c3547dbd0b2be5`, the PR 15 merge. `d556d02` froze the chronology evaluation with the same production tree. |
| Current | `74101d89216b3b2bde894c727ca6cbbb0f2cdbcf`, published explicit-referent priming change. |

Both runs used the existing blinded packet and a fresh desktop profile with 15 full, revision-1 meeting originals. They used the same recorded times, source IDs, ordered 110 original questions, 110 one-transposition typos, and 24 identifier probes. The key stayed outside the mock and archive. There were no synthesized pages or embedding capability. Each case ran through `DesktopController.ask` and the OpenAI Responses adapter with an in-process responder. The responder delegated once with the verbatim query, explicitly searched for up to five passages, expanded around rank one once when available, and selected rank one for the fixed receipt. The five-hit limit, 720 UTF-16 search window, 1,400-unit expansion, eight-request cap, and 100-operation/tool budget were the same. Both runs completed 244/244 cases with 1,208 mock requests, zero provider calls, and zero limited scans.

The child selection used the legacy revision ref or the newer exact passage handle exposed at the same rank. The writer echoed the child's receipt and refs in both arms. The mock deliberately makes a fixed selection, which leaves lower ranks and the expansion out of its writer handoff. The candidate's desktop release can transform that receipt.

## Candidate discovery

Coverage requires a complete dialogue line for every keyed meeting and speaker pair. It approximates evidence discovery. A line can satisfy the locator without supporting the requested claim. Counts below are original / typo.

| Complete locator coverage | Denominator per variant | Baseline | Current |
| --- | ---: | ---: | ---: |
| Top 1 | 105 | 40 / 36 | 39 / 35 |
| Top 3 | 105 | 68 / 66 | 69 / 67 |
| Top 5 | 105 | 78 / 76 | 80 / 78 |
| Top 5 + first-hit expansion | 105 | 82 / 80 | 84 / 82 |
| Chronology wording, top 5 + expansion | 47 | 38 / 39 | 39 / 40 |
| Negative category, top 5 | 18 | 13 / 11 | 14 / 12 |
| Negative category, top 5 + expansion | 18 | 14 / 12 | 14 / 12 |

All keyed meetings were covered at top five for 85 originals and 84 typos in both revisions. All 220 searches returned candidates, including every variant of the five unanswerable questions. The script cannot grade abstention on those questions. The same three typos lost complete top-five coverage relative to their originals (Q029, Q036, Q037), and the same typo gained it (Q090).

| Cutoff | Gains in both variants | Losses in both variants |
| --- | --- | --- |
| Top 1 | Q043, Q100 | Q080, Q087, Q102 |
| Top 3 | Q034, Q043, Q100 | Q080, Q087 |
| Top 5 | Q022, Q034, Q035, Q043 | Q080, Q087 |
| Top 5 + expansion | Q022, Q034 | None |

The [per-case CSV](harborpulse-breadth-cases.csv) records original and typo rows separately. The four `135E` positions mean top 1, 3, 5 and top 5 plus expansion. `Y` denotes complete coverage, `N` incomplete coverage, and a blank denotes an unanswerable case. Expanded speaker recall measures the fraction of the keyed meeting-and-speaker pairs seen. Identifier rows use ordinal labels and list the stages containing the full visible literal.

## What changed in the evidence

- **Q080, alert root cause.** The first hit clips the speaker label on the field inspection at line 778. It retains the root-cause wording and the complete false-positive conclusion at line 779. No other search hit restores the inspection attribution. Expansion restores it, but the fixed rank-one handoff stays clipped.
- **Q087, caution band.** The first hit clips John's question at line 801 while keeping Priya's answer at line 802. Expansion restores the question. The top-five locator loss overstates the loss of direct support for the answer.
- **Q102, third-site approval.** Rank one drops the adjacent deferral at line 967. It retains the suggestion, missing approval and spending denial at lines 969–971. Rank two contains another complete line by the missing speaker, so the score recovers at top three. The fixed writer discards its cited receipt under the temporal release rule.
- **Q022 and Q034, gains at later ranks.** The original-spend deferral (Q022, rank four, line 105) and the superseded-target clarification (Q034, rank three, line 351) become complete lines. The fixed rank-one selection sends neither later-ranked line to the writer.
- **Q094, completed event.** Rank one still opens the occurrence and attendance at lines 924–927, and its full text reaches the current writer. The fixed citation reply becomes an uncited occurrence fallback. This is a release-stage observation under the replay protocol.
- **Q065 and Q110, persistent gaps.** The search and first expansion miss the final-status meeting for Q065 and still cover only two of four keyed meetings for Q110.

The [passage windower](../packages/agp_memory/lib/src/passage_search.dart) selects lexical candidates before rewindowing chosen hits around complete turns or statements. In this source layout, stable meeting order and the recovered or clipped boundary lines localize the observed locator deltas to the returned windows. The sample measures the matched explicit-search route on one corpus. Different source layouts, notebook pages, semantic ranking, and autonomous search choices could change candidate order.

## Citation, negative and priming controls

| Stage | Baseline | Current |
| --- | ---: | ---: |
| Search hit and fixed child selection | 232 | 232 |
| Verbatim first-hit excerpt on writer request | 0 | 232 |
| Citation resolved on desktop reopen | 232 source revisions | 171 exact first-hit spans |
| Host temporal fallback with cleared citations | 0 | 61 (55 timeline, 6 occurrence) |
| Semantic answers graded | 0 | 0 |

The current host recognizes temporal questions and uses writer-selected statement IDs to render supported claims. The breadth responder returned its fixed prose with citation refs. For those 61 cases the [release rule](../packages/agp_agent/lib/src/assistant.dart) replaced the receipt and cleared citations, including 13 of 36 negative-category variants. The fallbacks measure how the host handles the legacy scripted reply, and establish neither autonomous false-abstention rates nor improvement in answer meaning. The five unanswerable questions all get ordinary scripted receipts in both arms despite having no keyed answer.

All 12 exact identifiers matched at rank one in both arms. All 12 absent probes returned zero candidates and zero visible full literals in search, expansion, writer evidence or reopened excerpts. The scorer checks both original-token boundaries and visible text. The scripted user payload necessarily contains the query literal. The older PR 14 stem-related absent hit reproduces on PR 14 only.

Total mock request bytes grew from 7,693,831 to 12,272,723 (+59.5%) despite fewer search-excerpt bytes (804,465 to 734,819). For hit cases, median final-writer request size grew from 3,205 to 8,107 bytes. The newer protocol includes additional role briefing, excerpts and statement choices. These are serialized body sizes with the same mock request count.

The breadth fixture invoked no first-request priming (0/244 first investigator payloads carried an initial search). All 244 scored cases, including per-request byte counts, matched the candidate with priming switched off. A separate exact-revision replay of the frozen reopened follow-up with an explicit matching referent **did** invoke it. Exact originals moved from dispatch 3 to 2, total requests from 4 to 3, and wire bytes from 36,739 to 27,093. Reopened spans and scripted release matched. The script left the event year unresolved. Fourteen offline first-search desktop controls also passed, including matching, different, and multiple referents, an identifier, and specialist refocus. [Seed protocol and controls](chronology/seeded_followup/first_dispatch/README.md)

## Reproduce

Run from the repository root with Linux system SQLite, Flutter 3.47.6 / Dart 3.13.5, and the cached pub dependencies. Supply the original private transcript and answer-key attachments. The launcher verifies both digests, stages production with read-only `git archive`, and writes a new mode-0700 run directory. It records the resolved lockfiles. The candidate adds four local path packages. Shared external package versions stayed identical.

```bash
transcript=(~/.t3/userdata/attachments/*021ca47d*)
key=(~/.t3/userdata/attachments/*78d40b00*)
bash eval/run_harborpulse_breadth.sh "${transcript[0]}" "${key[0]}"
python3 -B -m unittest discover -s eval -p 'test_harborpulse*.py' -v
```

Compare the run's `cases.csv` against [the published comparison table](harborpulse-breadth-cases.csv). The packet SHA-256 is `77339c9896240685abbaed8f6d95e4b2d1aa9b66f43def9d689f3af25fb220f7`. Current traces include invocation-scoped handles. Compare scored rows and the redacted CSV across reruns. Keep packet, key, raw traces, and private scored JSON in ignored `eval/runs/` or a private external directory.

The compatible scorer still reads v1. The historical [PR 14 replay](harborpulse-desktop.md) reproduced the published trace and report byte for byte. Its historical outputs and chronology gold artifacts were preserved. The v2 trace records orientation/task compatibility, writer excerpts, reopen checks and separate temporal fallbacks. The clean rerun reproduced the per-case CSV byte for byte. Thirteen Python tests, both Flutter static analyses, the three breadth replay arms, and the first-search controls passed.

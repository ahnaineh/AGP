# Original-target and change retrieval

A single decision-aware passage search put both dates and both scopes in the first two slots for **7/7** synthetic cases with a keyed replacement, up from **2/7**. It retained **15/15** explicitly grounded date spans, up from **10/15**. A controlled probe on the saved HarborPulse stores returned identical spans in both arms. The synthetic improvement supports a narrow retrieval route for named events. The HarborPulse result leaves implicit event names and missing year anchors open.

## What the saved run established

In [run-2744a41](../run-2744a41.md), the reopened follow-up found line 171, the December 18 calendar entry, but missed both the tentative public format at lines 53–55 and the scope and date change at lines 349–351. The occurrence turn cited January 15 authorization and occurrence. Its January 20, 2027 recording header came from the retrospective, and the selected event sentence gave no literal year or relative year binding. The prefix released January 15 authorization and a conditional January 22 fallback, with occurrence withheld. All the saved citations reopened exactly.

For calibration, one search per arm was run on disposable copies of the preflight stores from the same replay. The follow-up used the recorded tool query, with the candidate receiving the event phrase from the preceding question. Both arms returned lines 169–175, 258–266 and 760–767. Neither recovered the missing proposal or replacement, and no decision slot was filled. The critical lines refer to the demonstration without the project-qualified event phrase. An implicit name is insufficient for the narrow ranking rule. The full occurrence query returned lines 955–961, 442–446 and 916–925 in both arms. The prefix query returned 880–885, 381–389 and 765–773 in both arms. These last two calls are occurrence-route controls and cover only the first search. The live run used additional notebook or expansion calls. All calibration citations reopened exactly. There was no inference replay.

## Blinded offline comparison

Eleven newly authored histories and one prefix of the Finch history yield twelve cases. The input generator shuffles cases with a fixed seed and gives the Dart worker only an opaque ID, the event phrase used in the query, the search query and the eligible original. The scoring key is read by Python after retrieval. The histories, cases and key were hashed before the first run. The candidate rules were refined once after scoring, so these same cases are development evidence with key isolation during retrieval.

Both arms use the same current production memory store, query, source, one search, three-hit maximum and 5,600-byte search packet cap. The simulated writer handoff takes the first two hits under a 2,600-byte cap in both arms. Actual bytes are JSON passage data, excluding model protocol and handles. Every returned span is independently reopened after the search. The fixtures use a single source containing several meeting records, with identical neutral padding to separate the records. Source timestamps are deliberately unrelated to the event dates. The synthetic store has no notebook pages. The saved-store calibration exercises the ordinary lexical and notebook discovery path on an existing account.

| Complete support | Default search, first 3 | Decision search, first 3 | Default handoff, first 2 | Decision handoff, first 2 |
| --- | ---: | ---: | ---: | ---: |
| Initial target wording | 10/10 | 10/10 | 10/10 | 10/10 |
| Initial scope | 10/10 | 10/10 | 10/10 | 10/10 |
| Replacement date and scope | 6/7 | 7/7 | 2/7 | 7/7 |
| Both decisions, including both scopes | 6/7 | 7/7 | 2/7 | 7/7 |
| Explicitly grounded date spans | 14/15 | 15/15 | 10/15 | 15/15 |
| Cases with every available grounded date span | 8/9 | 9/9 | 4/9 | 9/9 |

- Maple, Quartz, Wren and Sable already had the replacement in the default three-hit pool. The decision route brought it into the first two slots. Finch gained the replacement in the search pool itself. Cedar and Opal passed both handoffs. Opal's indirect calendar wording used default ranking for the replacement.
- Quartz explicitly says “this year.” Wren's January 2045 record explicitly says “December 30 last year.” The scorer requires each relative phrase and its own record header in a single exact span. Quartz's December 2037 record also names a January 2038 event directly. Cedar's January 4 proposal has no year. Brine says “this year” in an undated record after a boundary. Neither missing year earned date-anchor credit.
- Neither arm surfaced Finch occurrence in the full-history change search. The prefix physically excludes the change and closeout. Both arms returned the initial plan and one of the two keyed approval/fallback lines within the top three. The prefix preserved eligibility and exposed a coverage gap.
- The broad first prototype used the event phrase and a change cue anywhere on the same line. It promoted a campus-specific Reed drill as a replacement for the unqualified event. Requiring the named subject in the change construction cleared that decision slot and retained the gains. The lexical backfill still contains a campus-specific record. Aspen's parallel milestone was also a lexical hit, with zero decision slots. Plover returned zero hits in both arms. Across all cases, the handoff contained 6 versus 3 keyed distractor lines. These are exposure counts.
- Default versus decision total search bytes were 27,019 versus 17,623. Two-slot handoff bytes were 19,254 versus 9,911. Maximum per-case search packets were 2,814 versus 2,202 bytes, with handoff maxima of 1,898 versus 1,288 bytes.

## Runtime and verification

The delegated investigator can prioritize up to one proposal and one replacement window on its first unscoped, multi-hit search for a supported, named timing question. A reopened follow-up takes its event phrase from the adjacent eligible question. The ranking pass uses the same active originals and scan bounds as lexical retrieval. Each window is at most 720 UTF-16 code units and can include one nearby line on either side. A local `Recorded:` line can travel with explicit relative-year wording when both fit in the window. Recording timestamps, source IDs and dates in adjacent records supply no event year. Remaining slots and later searches use ordinary discovery. Named phrases, English decision wording, local context width and ranking ties limit coverage. The ranker does not resolve aliases or adjudicate competing claims.

Scripted investigator and writer tests selected the two decisions and their exact scope sentences through the normal tool path. The production release rendered the bound December date as 2036 despite a 2037 recording header and discarded an unsupported 2055 assertion. The reopened timing follow-up retained the yearless January proposal. A current-revision test covered exact scalar-safe offsets, meeting filtering, correction and exclusion of separate sources. Named change questions enter the existing temporal release gate. The evidence validation, year binding and release rules are unchanged. These checks establish retrieval and release behavior for the supplied selections. They do not measure generated answers or generated evidence selection.

The offline check uses Bash, Python 3.10+, cached locked Dart dependencies and system SQLite.

```bash
output=$(mktemp -d)/results.json
bash eval/chronology/decision_retrieval/run.sh "$output"
diff -u eval/chronology/decision_retrieval/results.json "$output"
```

[Per-case results](results.json) · [Frozen fixtures](fixtures.sha256) · [Worker](retrieve_test.dart) · [Scorer](evaluate.py)

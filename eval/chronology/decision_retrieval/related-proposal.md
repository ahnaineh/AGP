# Recovering the proposal behind a date change

On both saved HarborPulse stores, the first ordinary three-hit search now returns the original public demonstration proposal, the calendar entry and the replacement discussion. The scripted writer released the December eighteenth proposal, its tentative status and access conditions, and the January fifteenth replacement. It left the event year unresolved. The full expanded replacement, including the small site walk and its safety conditions, reached the writer, although its six selected statements omitted that site-walk description. [Per-arm passages, handoff references and released answers](related-proposal-results.json)

## Why date search alone was insufficient

The recorded investigator searched for `original target HarborPulse demonstration` and expanded all three results. The second expansion opened the explicit replacement. The first and third opened the calendar and a later authorization. None reached the original proposal. The full original contains 14 lines with “December eighteenth,” including a device return, alert measurements and an incident classification. Lines 53–55 contain the independent public-date proposal and its qualifications. Line 171 pairs the old date with the first demonstration target in the internal calendar. Line 350 explicitly replaces that date with January fifteenth as the tentative demonstration target. Each of these project-local records has a HarborPulse meeting title. [Recorded actions and transcript offsets](../run-6b9594f.md)

The implementation checks for a unique, nonoverlapping proposal while the existing named-decision search scans current originals. An opening must fit inside a retained search hit. Its calendar date or explicitly replaced date must match the proposal’s literal wording, and both clauses must attach the date to the requested event. A label in the hit identifies the visible anchor handle and shared date. The investigator must still assess identity and scope from the two originals. This uses ordinary source text and the subject of the question. It requires no ordered records, annotated decisions, externally supplied date or second model-written query.

Cross-source matching requires the full event name in both originals. A two-word subject can use its unqualified event noun within one source when both unqualified mentions have local meeting titles beginning with its project name. Ambiguous proposal matches, unsupported qualifiers, incomplete scans and more than 64 eligible clauses suppress promotion. A direct named proposal takes priority. A successful match uses the last available backfill slot, which can displace notebook evidence. An early prototype preserved the notebook hit at the expense of the explicit replacement. Keeping the earlier search hits recovered both decisions on replay.

## Matched replay

Both arms used the repository’s real memory, investigator, tool adapter, writer handoff and release code with scripted provider responses. The baseline used an export of `28cfee0` with only the comparison test copied in. Each arm reopened the preceding failed question and searched the exact recorded query. The script expanded each returned hit in order. It selected the labeled proposal when offered, falling back to the first hit, and handed off the second hit and its expanded original. The writer used the same generic decision-word filter and six-statement cap in both arms. Search received no offsets, source IDs, expected answers or scoring key. Every search result, expansion, writer excerpt and released citation reopened exactly.

| Frozen store | Baseline third hit | Candidate third hit | Search hits JSON, baseline → candidate | Local replay elapsed, baseline → candidate |
| --- | --- | --- | ---: | ---: |
| Full | Later authorization, 100103–100823 | Proposal, 6248–6711 | 3,234 → 3,060 bytes | 107 → 108 ms |
| Pre-retrospective | Notebook citation, 84738–85458 | Proposal, 6248–6711 | 3,229 → 3,060 bytes | 68 → 72 ms |

Each replay used seven scripted model calls, five tool calls including delegation, and 23 internal operations. The calendar and replacement search intervals stayed at 19422–20110 and 40320–41000. Both writers received the expanded replacement at 39600–41720. Times are single local samples from the follow-up harness, including context setup, and bytes measure serialized hits only. This experiment measures evidence delivery and scripted selection. Autonomous selection, provider latency and deadline completion remain unmeasured.

## Independent histories and boundaries

- A Kestrel crossing calendar and a separately stored proposal both named July 8. A Larch induction change replaced April sixth with April ninth, and an independent proposal named the older date. Each investigator searched only “schedule update.” Both candidates delivered the proposal and attendance conditions to release. Both baseline runs returned the schedule entry alone. Each arm used four scripted model calls and two tool calls per history.
- Removing the Kestrel proposal left a same-date east crossing and a schedule. Both releases disclosed missing initial terms. A year in a source record header supplied no event year in any of these runs.
- An Aster survey prefix with a listing alone returned no proposal. The extended archive included a survey proposal and same-date decoys under another meeting title, a qualified backup survey, a relative year, an unrelated return, a disavowal and a coastal-team qualifier. Only the requested proposal was promoted. Correcting the original invalidated the open run and removed the lead from a fresh search. Two distinct eligible proposals caused abstention.
- The search uses existing limits of 256 active sources, 256 KiB per source, 1,048,576 UTF-16 units in total and 720 units per returned window. It can include two following nonmetadata lines for context. The extra matching work uses the same fetched rows within the same fenced read. Explicit dates must use matching spellings. Local aliases, paraphrases, mixed clauses, qualified events and proposals outside the eligible prefix can remain unresolved. A shared date and event phrase cannot establish which of several indistinguishable real-world events occurred.
- Full suites passed with 241 agent tests and 141 memory tests. Two optional attachment-dependent memory tests skipped. Both analyzers passed. The existing twelve-case decision-retrieval report reproduced byte-for-byte.

## Reproduce

Run from the checkout root with cached Dart dependencies and system SQLite. The tests copy each SQLite store before opening it. The source files retained SHA-256 `43508fcdeac975fac114af8dbf80669c6f2f19e712f088bceb1a6aea6d1f51b6` (full) and `698844a7f5f200e5185f24abc1afe422aac0072c0f98409d1506d60493810366` (prefix).

```bash
export AGP_FROZEN_PREFLIGHT="$PWD/eval/runs/chronology-6b9594f.FxU6MnyY/preflight"
pattern='local date proposal|independent proposal'
(cd packages/agp_agent && dart test test/src/child_citation_test.dart -n "$pattern" -r expanded)
(cd packages/agp_memory && dart test test/src/passage_search_test.dart)

baseline_dir=$(mktemp -d)
git archive 28cfee0 packages | tar -x -C "$baseline_dir"
cp packages/agp_agent/test/src/child_citation_test.dart "$baseline_dir/packages/agp_agent/test/src/"
cat >> "$baseline_dir/packages/agp_agent/pubspec.yaml" <<'YAML'

hooks:
  user_defines:
    sqlite3:
      source: system
YAML
(cd "$baseline_dir/packages/agp_agent" && dart pub get --offline --enforce-lockfile &&
  AGP_RELATED_BASELINE=1 dart test test/src/child_citation_test.dart -n "$pattern" -r expanded)
```

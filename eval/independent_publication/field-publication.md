# Archive field publication

Production Desktop now takes checked field mappings from the existing investigator response, before the writer runs. The investigator associates each requested field with complete original sentences. The host resolves the sentences to offered IDs from the same handoff, validates subject anchors and recording cutoff, and reopens the exact UTF-16 spans before publication. A saved writer checkpoint retains the checked offer IDs and reopens the originals under the existing revision fence.

| Writer behavior | Desktop publication |
| --- | --- |
| An assignee quote is selected for a size field, or the writer omits the assignee entirely | Independent field mappings control the two labels. An unmapped question part gets an explicit gap. A scope-eligible excerpt without an independent mapping can appear as an attributed excerpt. |
| Two quotes name different assignees but share a time | The checked time has its own evidence. Competing records retain their original wording, and the writer's status cannot declare a conflict. |
| A later quote discusses a different field or period | The later recording date gives it no power to supersede the earlier record. If a checked original explicitly records a replacement, the quote carries that evidence. |
| The writer adds free prose, returns an older envelope, or produces malformed JSON | The checked handoff still publishes. When the handoff has no field checks and the request has one recognizable subject, recovery can show scoped originals as unassigned excerpts. Prose from the writer never enters the answer. |

The check runs in the existing investigator request. There is no verification retry or extra model turn on the normal path. Field relevance, implicit subdivisions of one clause, and semantic relationships still depend on reading the originals. The host fills coverage gaps for independently phrased question parts and withholds host declarations of conflict and supersession. A qualification remains visible as a partial excerpt. Where two readings are plausible, the output preserves the attribution and the original wording.

Mixed personal and archive questions keep the personal request, matching values, and local clarification choices out of archive requests and meeting-note text. A precise local match can establish a local follow-up anchor. An authorized scope with an unmatched property can offer a choice by label. The recorded ferry example still has a personal gap because the singular request fails the exact saved project label and its wording does not bind the saved property. The meeting part still reports its supported excerpt.

## Development verification

The PR56 independent review supplied the original scripted writer replies. The native replay uses those same replies, where the old investigator response supplied no field checks. The native results show safe fallback. The controller controls separately exercise the new investigator contract and verify that a writer's omissions or labels cannot displace checked facets. The metamorphic controls vary facts, domains, dates, and roles.

Run the focused regressions from `apps/agp`.

```sh
flutter test test/desktop_independent_publication_test.dart \
  test/desktop_mixed_publication_test.dart \
  test/desktop_personal_outcome_test.dart \
  test/desktop_personal_memory_continuity_test.dart
```

The broader Desktop run surfaced the same transfer-selection and compaction-size failures at the candidate and pinned PR56. Two timing-sensitive tests from the broad run passed when rerun serially.

The installed private provider profile exposed no OpenRouter connection. The secure credential request timed out. Funded native Terra first Sends and provider dispatches were zero. Incremental paid spend was $0.00000000. Cumulative exposure is $2.14647120 under the $2.50 guard, leaving $0.35352880. Live model behavior remains unmeasured.

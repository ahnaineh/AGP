# Structured archive answer development proof

Production Desktop Send uses one archive writer reply after an archive read.
The writer splits the request, identifies subject and site anchors, and selects
offered originals for each component. A component records its status and can
carry a gap, a distinct earlier account, or two competing accounts. The release
stage uses original wording and reopens exact citations. Ordinary facts,
typed records, and multi-site results use the same reply and publication path.

PR55 at `d359164` remains the comparison branch. The new branch removes the
two recently added question and fact grammars. The older reply protocol remains
available to existing controller integrations and scripted regression fixtures.
The product desktop launcher selects the component protocol explicitly.

## Release and authorization

1. The current model runs the existing archive search and gets the same host-issued
   statement offers. Search suggestions and summaries carry no authority to cite.
2. The current writer supplies request fragments, literal anchors, a status, and
   eligible offer IDs. The host bounds the reply, checks literal scope and a
   supported recording-date cutoff, and validates newer-to-earlier recording
   order when the writer proposes supersession. Two different quotations are
   required for a conflict. Qualification stays visible in the released text.
3. A user-authored note is attributed and gets its own revision citation.
   A note-only component retains a gap for the original. The existing
   personal-memory authorization and outbound context rules still apply.
4. The agent reopens every quoted UTF-16 span against the archive frontier.
   Desktop checks that frontier again during the chat commit and checks personal
   and note revisions before completion. The native check reopened the durable
   answer and citations from SQLite after closing and relaunching.

Relevance, coverage, conflict and supersession still depend on the writer
reading the originals correctly. The host establishes quote and source identity
and conservative scope boundaries. A compatible-name match alone cannot certify
semantic entailment, and the search packet can omit pertinent records. Explicit
cutoffs use the existing archive date parser, whose supported forms include ISO
dates.

## Development verification

| Check | Result |
| --- | --- |
| Same offered original, simpler existing route and component route | Both published and cited the same exact span in a four-call scripted exchange. |
| Component replay | Ten cases include changed names, wording and values, concurrent sites, a revision, a conflict, an explicit gap, a qualified record, an as-of cutoff, wrong-event selections, a fabricated ID, and deletion during writing. |
| Native Linux Send with scripted transport | Two actual Send clicks on saved fictional transcripts. The ordinary answer published 1 quote and the combined answer published 4. All 5 citations reopened exactly after restart. |
| Broad Desktop suite | Two existing failures reproduced at PR55 `d359164` with the same outcomes. The transfer assertion releases the inspection line. The chat compaction fixture measures 14,562 bytes against a 14,500-byte bound. |

The [scripted native Send record](structured-native-scripted.json) contains the
fictional inputs, writer selections, durable output, and reopened citations.
The [native screenshot](structured-native-scripted.png) shows the compound
answer. The displayed model is a configured route whose response transport was
scripted during these two checks.

Live OpenRouter verification was blocked at credential preflight. The earlier
temporary credential disappeared during a local session restart, and two secure
re-entry requests timed out. Native build attempts were interrupted by the
restart and a download failure. The retry packaged an existing verified E5
bundle. Zero paid requests were admitted. Aggregate exposure stayed
`$2.14647120` under the `$2.50` guard. Independent acceptance is pending.

## Reproduce the scripted component checks

```sh
cd apps/agp
flutter test test/desktop_independent_publication_test.dart
```

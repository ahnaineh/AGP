# Shared branch integration audit

The scope baseline and candidate logged the same nine agent failures. The paired desktop logs also showed two notebook fixture failures. The current shared branch already included fixes for those eleven failures when this audit started. Running the full desktop suite exposed another thirteen failures in the deadline and partial-evidence fixtures.

## Before and after

| Cases | Earlier behavior | Verified behavior |
| --- | --- | --- |
| Agent synthesis test load (1) | The fixture read `PageSnapshot.status`, which the model does not expose. | The fixture checks `PageSnapshot.health == EvidenceHealth.supported` and still checks page revisions, blocks, and their source spans. |
| Agent current notebook claim (1) | The fixture assumed citation list order matched the order in which the investigator read the originals. The writer returned both expected sources in reverse order. | The fixture requires exactly the same two sources in either order, the exact answer and UTF-16 source spans, and exclusion of the western-branch distractor. |
| Agent stale notebook claim (1) | The scripted fallback selected the first broadly matching hit and returned the identifier check. | The revision 2 transcript now uses the question's “pause” wording so the script's term matcher picks the repaired hinge. It verifies a fresh original search, no automatic opening of the stale lead, and release from revision 2. This is fixture evidence for current-revision routing. |
| Agent exact identifier (1) | The scripted investigator could not consume the literal lookup's array response and failed with `child_model_protocol`. | The script consumes the array, opens the source handle, and verifies the original hinge-check text and exact citation. The runtime wire shape is unchanged. |
| Agent weekday release (5) | The temporal classifier treated weekday-only reports as generic excerpts. The release missed retraction context and could not distinguish a scoped denial from a same-event conflict. | Runtime classifies weekday reports and denials without inventing a calendar date. Independent events stay separate, a different-weekday denial stays scoped, a same-event same-weekday denial shows disagreement, and an immediately retracted report retains its correction and verification limit. Existing offer priority is preserved. |
| Desktop resumed follow-up (1) | The fixture expected exactly one checkpoint entry. A run can check multiple spans. | The expected original reference must be present in the saved hints. The fixture still rejects prior original text in the fresh task and checks the exact newly reopened citation. |
| Desktop chronology drill-down (1) | The fixture expected the original to stay out of the investigator payload until explicit expansion. The host now opens a relevant block's bounded original at startup. | The main model still starts without the original. The investigator receives the expected block, quote, and nearby context. Explicit expansion and release still verify the exact UTF-16 citation. |
| Desktop deadline and partial evidence (13) | The fixture's heading matched the whole question, qualifying for an automatic opening that included its supposedly unopened sentinel. Mock dispatches stopped early, before exercising the evidence fences. | The fixture puts the match in the page title and uses a weaker block heading. It asserts that startup delivers leads without an original. The same tool sequence and assertions still cover exact reopening, empty lead-only and unread-draft results, cancellation, revision and policy fences, and persisted evidence invalidation. |

The comparison used `agent-baseline-full.log`, `agent-check-full.log`, `paired-baseline.log`, and `verified.log` from the scope runs. The five weekday failures were reproduced with the old `temporal_release.dart` substituted into the otherwise current snapshot. The three drill-down cases and the two desktop notebook cases use the shared fixture fixes. This audit changed the deadline fixture. An additional writer test load error in earlier scratch logs came from an omitted frozen evidence file. The combined snapshot included that file and ran the writer tests.

## Verification

| Suite | Passed | Skipped | Static analysis |
| --- | ---: | ---: | --- |
| `agp_agent` | 295 | 8 | Clean |
| `agp_memory` | 147 | 2 | Clean |
| `agp_chat` | 45 | 0 | Clean |
| Flutter desktop | 149 | 4 | Clean |
| **Total** | **636** | **14** | |

The full desktop suite went from 136 passed and 13 failed to 149 passed and zero failed. The four suites used one disposable source snapshot of the working tree based on `58dbe35`, including in-progress app and package changes and the required checked-in evaluation fixtures. The snapshot excluded local build and Dart tool caches. Dependency resolution was offline with lockfile enforcement. Tests used installed system SQLite and scripted model transports. The fourteen fixture-dependent skips were the default for the run.

To replay, copy `apps` and `packages` to a temporary directory, excluding `.dart_tool`, `build`, and generated Flutter files. Copy `eval/fixtures` and the `run-5309f6d`, `run-52038e1`, and `run-6b9594f` compressed evidence files from `eval/chronology`. Configure `hooks.user_defines.sqlite3.source: system` in the temporary package manifests that do not already specify it. In each Dart package above, run `dart pub get --offline --enforce-lockfile`, `dart test -j 3 --reporter expanded`, and `dart analyze --fatal-infos`. In `apps/agp`, run `flutter pub get --offline --enforce-lockfile`, `flutter test --no-pub -j 3 --reporter expanded`, and `flutter analyze --no-pub --fatal-infos`.

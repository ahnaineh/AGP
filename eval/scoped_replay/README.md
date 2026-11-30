# Scoped conversation and archive replay

Base revision `cfc1a49a76cc66c2e738365bd880e3fe5ed47b73` (PR52).

- The Desktop reclassifies legacy personal teaching turns before assembling context. It projects a mixed turn to its archive question and masks old personal requests. An older answer after a potentially private turn loses its model-written prose and tool metadata, while ordinary user requests remain available. Persisted summaries are reused only under the same history policy. The local journal, explicit preference follow-ups, and normal new dialogue remain available.
- A named scope in the actual assertion can disambiguate a scope from a purpose. Legacy rows are resolved against their originals, with original ranges checked against journal submissions. An unambiguous same-scope property can retain its slot through a correction even if the proposal suggests a new key. Explicit valid selections can still correct several independent properties. Ambiguous scopes and contradictory source records cannot authorize provider access or a conversational Forget.
- A distributed assignment creates a separate property lookup for each evidenced site. The release can retain a verified assignment after an empty writer selection and state a gap for a missing assignment at a named site. An adjacent archive question can supply the item for a short follow-up. Its previous answer supplies no claims.

## Local reproduction

Run from `apps/agp` with the pinned Flutter SDK.

```sh
flutter test --no-pub --concurrency=1 \
  test/desktop_personal_memory_test.dart \
  test/desktop_personal_memory_continuity_test.dart \
  test/desktop_personal_outcome_test.dart \
  test/desktop_mixed_publication_test.dart \
  test/desktop_record_intent_test.dart \
  test/desktop_scoped_release_test.dart
```

The test cases include an ordinary legacy journal holding both a personal assertion and a later paraphrased answer, a topic row adjacent to the requested project, a misleading attribute label, a correction with a changed proposed key, and a distributed assignment with a writer gap.

## Captured handoff comparison

The PR52 investigator had both assignments in its selected passages. Its writer selected the two exact handles. The recorded release printed a generic group gap and zero citations. The simpler offline extraction yields the Slip assignment, anchored by source `minutes-2` revision 1 at UTF-16 range 66–159, and the Slope assignment, anchored by `minutes-3` revision 1 at range 0–78. Each range includes the subject-bearing sentence and the assignment immediately following it. Extraction does not invoke a model or improve retrieval.

Run the comparison against the retained PR52 review directory. The entity names and predicate are evaluation inputs.

```sh
python3 eval/scoped_replay/compare_handoff.py \
  "$PR52_REVIEW/exact-matched-6" "$PR52_REVIEW/frozen.json" \
  --name 'Alder Slip' --name 'Alder Slope' \
  --predicate '[A-Z][a-z]+ will carry the switchboard diagrams\.'
```

## Live reproduction

Use the native runner and the frozen pack in the evidence directory. Build the app using that directory's `driver.dart` as `lib/review_driver.dart` with the same verified E5 assets. The smoke launcher passes all user requests through the desktop Send button. The transport records each paid POST and settles that request against the provider receipt. The admission check requires the pinned Terra model, OpenAI upstream, no fallback and a price cap. It reserves before dispatch. Use an independently authorized private credential file for any rerun.

Run preflight on closed copies with `preflight_test.dart` and `check_corrected_test.dart` before dispatch. The shared and legacy workspaces preserve the same original journal entries as the PR52 captures. The learning cohort starts empty and preserves what its first attempts actually write. Use `reopen_test.dart` to verify saved citations after restart and `evidence.py` to audit all POSTs, including dialogue replay. First attempts, cold repeats, and conditional legacy controls are reported separately.

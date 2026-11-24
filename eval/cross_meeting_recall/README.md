# Offline cross-meeting retrieval and restart replay

The replay imports seven synthetic meeting records and asks six questions
through `DesktopController.ask`. Each mode uses the same questions, original
revisions, five-hit retrieval limit, and three-excerpt handoff. Both modes use
literal lookup for exact identifiers. The E5 encoder and index run locally.
The investigator and writer use scripted Responses messages in an isolated
network namespace with disposable profiles and the pinned E5 bundle.

The controller closes and reopens between the two pickup questions. The
replay checks that the first answer and its citations survive reopening and
that E5 serves the second question using its saved configuration. It also
reopens all released citations, checks the exact original revision and
half-open UTF-16 span, and verifies meeting IDs and recording timestamps in
cross-meeting writer excerpts. A recording timestamp dates the account.

## Six independent questions, seven evidence anchors per mode

| Snapshot and mode | Gold source in top 5 | Anchor opened | Anchor reached writer | Anchor quoted and cited |
| --- | ---: | ---: | ---: | ---: |
| Merged baseline, lexical | 6/7 | 5/7 | 5/7 | 4/7 |
| Merged baseline, E5 hybrid | 7/7 | 6/7 | 5/7 | 5/7 |
| Workspace before subject corroboration, lexical | 6/7 | 6/7 | 6/7 | 5/7 |
| Workspace before subject corroboration, E5 hybrid | 7/7 | 7/7 | 6/7 | 6/7 |
| Current workspace, lexical | 6/7 | 6/7 | 6/7 | 5/7 |
| Current workspace, E5 hybrid | 7/7 | 7/7 | 7/7 | 6/7 |

- Both workspace modes moved the exact-lookup window to a late identifier and
  cited its correct location. The absent identifier returned no hits,
  excerpts, or citations.
- After restart, E5 delivered and cited both pickup accounts. Lexical
  delivered both accounts, but its scripted writer quoted the proposal and a
  draft poster. The lexical answer omitted the later time, walk-in constraint,
  and reason even though its citations reopened correctly.
- On the more elliptical pickup question, lexical missed the caretaker's
  correction. E5 opened it fifth in the baseline and first workspace replay.
  The three-excerpt handoff left it out. The updated selector can promote a
  contrary account that uses a four-word subject phrase corroborated by the
  first two openings. In the current workspace replay the correction moved
  from fifth to third and reached the writer. The scripted writer still
  quoted the earlier proposal and rota. A regression test covers a subject
  beyond the first twelve query terms and a similar phrase from another site.
- All 14 released citations in the current replay reopened exactly. The
  hybrid mode used four local encodings and 29 mocked requests. The lexical
  mode used 25 mocked requests. Neither made an external provider request.

An exact quote with a supporting citation counts as an extractive result.
Autonomous tool choice and answer quality require a generative model run.
No local generative model was available for this replay.

## Full matched workspace replay

The last replay completed 37 questions per mode on the current checkout.
Each mode used the same 41 gold anchors. All 59 released citations reopened
at the exact original revision and UTF-16 range.

| Mode | Gold source in top 5 | Anchor opened | Anchor reached writer | Anchor quoted and cited |
| --- | ---: | ---: | ---: | ---: |
| Lexical | 32/41 | 30/41 | 30/41 | 21/41 |
| Native E5 hybrid | 41/41 | 36/41 | 36/41 | 23/41 |

The first full run delivered three of eight Bellwether paraphrase anchors to
the writer. Two anchors shared the same top semantic opening, but a lower
chunk displaced it based on query terms scattered across separate lines.
Requiring two query terms on one complete line for a lower-ranked chunk
restored both anchors, for five of eight. The aggregate scores for the
other groups held across the rerun. The scripted writer still produced
zero exact quoted-and-cited Bellwether paraphrase anchors.

The final app tests covered exact overview retries, scoped oldest-to-newest
overviews, notebook investigations, and deadline evidence. They passed 62
desktop tests. The targeted memory and agent suites passed 31 and 79 tests.
Nine optional archived-fixture tests skipped. Targeted analysis passed for
the changed memory and agent files.

## Reproduction

Run from the checkout root with the pinned E5 bundle and cached Dart and
Flutter dependencies. Use new output directories on the build volume.

```sh
flock /tmp/agp-recovery-build.lock python3 -B eval/cross_meeting_recall/run.py \
  /path/to/build/independent-baseline --arm baseline --independent-only \
  --install /path/to/model-root
flock /tmp/agp-recovery-build.lock python3 -B eval/cross_meeting_recall/run.py \
  /path/to/build/independent-workspace --arm workspace --independent-only \
  --install /path/to/model-root
python3 -B eval/cross_meeting_recall/score.py \
  /path/to/build/independent-baseline /path/to/build/independent-workspace \
  --output /path/to/build/independent-scores.json
```

Use `--matched` to run the larger frozen matrix in both modes. The
[compact independent rerun scores](measured/packaged-independent-summary.json)
report the merged base and integrated workspace.

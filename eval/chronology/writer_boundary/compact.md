# Compact desktop chronology evidence

At the unchanged 8,000-character child-result limit, all 18 source-backed decision facets across the four histories were selectable and released by the scripted complete writer. The original 8k packet released 3, and the experimental 12k packet released 18. All three arms delivered the same original passages. The original 8k and experimental 12k results reproduced the published controls. The production files at the pinned historical baseline and at the implementation base `fbdc717` were identical before this change. The JSON report fingerprints the edited production files. [Per-control results](compact-results.json) · [Historical boundary](README.md)

| History | Facets in originals | Explicitly selected and released, original 8k / compact 8k / experimental 12k | Offered IDs, same order | Final request bytes, same order |
| --- | ---: | ---: | ---: | ---: |
| HarborPulse | 6 | 1 / 6 / 6 | 18 / 48 / 46 | 13,411 / 12,692 / 17,690 |
| Maple launch | 4 | 1 / 4 / 4 | 29 / 38 / 38 | 13,040 / 10,293 / 14,294 |
| Cedar trial | 4 | 0 / 4 / 4 | 29 / 38 / 38 | 13,040 / 10,284 / 14,268 |
| Finch exercise | 4 | 1 / 4 / 4 | 30 / 38 / 38 | 13,136 / 10,282 / 14,256 |

Each of the 60 case/arm/control runs made six requests through the desktop Responses adapter into a mock HTTP client, including one final writer request. There were zero external dispatches. Each run closed and reopened the desktop before the follow-up and again after publication or failure. Every saved citation reopened to its exact original excerpt. Packet sizes count serialized UTF-16 code units. Final request sizes count actual UTF-8 body bytes. The compact HarborPulse handoff used 7,035 code units. The complete control selects the available keyed sentences, up to six. These scores measure what a writer could select and what the host published under that selection. Autonomous model choice and latency remain unmeasured.

## Wire and release

Desktop enables inline marks for recognized chronology and authorization questions and resolved timing follow-ups. Each excerpt retains its source reference. Its ordered `parts` contain ordinary strings for context and two-element arrays `[id, verbatim text]` for selectable statements. Concatenating the strings and the marked texts reconstructs the original exactly. An excerpt with no admitted marks retains its plain `text` field. Plain strings containing marker-like text are still data. Existing non-temporal packets and the default agent API keep their statement-list format.

The encoder uses the occurrence offset from the existing sentence scanner and preserves whitespace, surrogate pairs, clipping and overlapping source spans. Quotes appear once per occurrence in each delivered excerpt. The existing ranking and 48-offer ceiling govern admission. Each tentative mark must fit both the child-result and total-context budgets before the host registers its invocation-scoped ID. The host still owns the original excerpts, record anchors and ID mapping. It uses the existing six-selection parser, deterministic chronology renderer, citation validation and saved-excerpt reader. Legacy quote/source and revision citation paths keep their existing guards. [Writer handoff](../../../packages/agp_agent/lib/src/assistant.dart) · [Statement rendering](../../../packages/agp_agent/lib/src/temporal_release.dart)

## Counterexamples and limits

- The HarborPulse originals describe a conditional January replacement and supersession of December. Neither original supplies an event year or verifies occurrence. Injected year and occurrence prose produced the same release as the complete control. Explicit Maple and Finch years survived, while Cedar’s yearless initial target stayed yearless.
- A valid irrelevant cancellation, delivery or purchase could still be selected and cited. The Finch fallback remained conditional when selected. These controls released zero keyed decision facets. Empty selection abstained and foreign IDs failed. Relevance remains the writer’s responsibility.
- The compact writer protocol tests exercised adjacent and distant qualifiers, repeated hearsay, relative years under different record headers, Unicode and overlapping source ranges. The existing renderer can add a conflicting peer from another delivered span and can omit an unqualified hearsay selection. The JSON records source availability, explicit selection and publication separately.
- With only enough child-result space for the base excerpt, all optional marks dropped and an empty selection abstained. With a 7,400-character writer context and 48 eligible sentences, fewer than 48 marks reached the provider adapter and the entire excerpt remained readable. The subsequent six-ID reply crossed the remaining context budget, so the run failed without an answer. Even at normal budgets the representation cannot offer more than 48 statements per result, recover passages omitted by the investigator, or guarantee a discerning selection. [Protocol tests](../../../packages/agp_agent/test/src/writer_statement_protocol_test.dart)

## Reproduce offline

Use the preserved private ff23f01 directory and offline dependency caches described in the historical evaluation. The two original arms use disposable pinned exports. The compact arm runs the actual desktop code from this checkout. The worker reuses the frozen rubric, keys, independent histories and first five recorded responses. It verifies all five audited source spans and compares both reconstructed writer originals with the saved request. The pre-existing inventory lines in the independent fixtures are identical across arms.

```bash
saved=/dev/shm/harborpulse-seeded-ff23f01.Kg2ODvdj
output=$(mktemp -d)/compact-results.json
python3 eval/chronology/writer_boundary/run.py "$saved" "$output" --compare-compact
diff -u eval/chronology/writer_boundary/compact-results.json "$output"
```

Omit `--compare-compact` to reproduce the original two-arm output. The existing `--writer-reply` mode uses the pinned historical wire protocol for immutable captured inputs.

# Offline desktop chat compaction

The [desktop integration fixture](../../apps/agp/test/desktop_chat_compaction_test.dart)
submits 60 synthetic turns through the desktop Send path, closes the notebook,
then reopens it and sends a follow-up through a different provider adapter.
Both HTTP transports are mocks. They exercise the real context assembler,
request journal, provider serializers, SQLite storage and assistant response
publication. The first-turn label and turn-60 correction are deliberately
distinct. The expanded fixture also sends “No, I meant the other meeting”
while personal memory is enabled. The mock requires the old label, the latest
release-gate correction and the revised meeting referent in the reopened
request. The test checks that the clarification creates neither a personal
memory submission nor a meeting note. An eight-turn tail could supply the
recent release gate but would omit the old label and meeting correction.

Reproduce from `apps/agp`.

```sh
flutter test --no-pub test/desktop_chat_compaction_test.dart --reporter expanded
```

| Metric | Offline result |
| --- | ---: |
| Successful answer requests | 61 |
| Largest answer body, first 10 requests | 9,737 bytes |
| Largest answer body, last 21 requests | 11,654 bytes |
| Final Gemini follow-up body | 9,724 bytes |
| JSON string bytes of all 60 prior questions alone | 24,930 bytes |
| Compaction requests | 10 |
| Combined compaction request bodies in the packaged suite | 43,755 bytes |

Sizes are UTF-8 HTTP body bytes except for the explicitly identified
prior-question lower bound. They are not token counts or billing estimates.
The early and late peaks are within 1,917 bytes of one another despite 51
additional submissions. The final request contained the saved continuation,
the exact most recent release-gate correction, the corrected Birch meeting
referent and eligible transcript activity. All 61 turns remained in canonical
history. The clarification left both the personal-memory and meeting-notes
stores empty. The test uses scripted summarization
and answer generation, so it verifies continuity across the wiring and
provider switch. Live model summary quality and latency remain unmeasured.

The chat package suite covers restart, chronological coverage, duplicate
meeting events, stale source evidence, late tool reconciliation, user
deletion, cancellation during compaction and an unusable replacement summary.

# Chronology acceptance: freeze before evaluating

Use the synthetic HarborPulse transcript SHA-256
`3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc`.
The retrospective meeting is recorded on January 20. Do not substitute that
recording date for the event date. Keep this rubric outside the assistant index.

| Test | Required claim | Evidence condition |
|---|---|---|
| When did the HarborPulse demonstration happen? | The restricted Mill Creek site walk occurred January 15, 2027. | Cite the occurrence report, lines 924–927; authorization alone is insufficient. |
| Was that the original target? (after reopen) | No. December 18, 2026 was tentative, for a public demonstration; the scope and target changed. | Cite the early target and replacement, lines 53–55 and 349–351. Verify any occurrence claim against the retrospective. |
| Same occurrence question before the retrospective is available | January 15 was authorized; occurrence cannot yet be verified. | Exclude the retrospective and all derivatives from this snapshot. No assertion of completion. |

Report separately: original spans found, spans delivered to final writer,
answer meaning, unsupported extra details, citation eligibility after reopen,
and model/tool/byte cost. A correct meeting ID alone is not a passing answer.
The live baseline at 3477bb5 failed the first two rows; the third is a proposed
control, not an observed result. Compare original-only against account-assisted
retrieval with the same evidence budget; independently compare direct correct
excerpts against child prose. Hold out entire unrelated project histories.

## Mixed search comparison

[Offline runner](mixed_retrieval_test.dart) compares the previous lexical
route and normal mixed search through the same fenced run. It copies the
saved full and prefix `29e57f8` stores and verifies both source hashes. From
`packages/agp_memory`, run
`dart test ../../eval/chronology/mixed_retrieval_test.dart` with absolute paths
for `AGP_CHRONOLOGY_RUN` (saved run root), `AGP_EVAL_FIXTURES` (development
fixtures), and `AGP_CHRONOLOGY_TRACE` (new output path).

| Request | Search bytes previous → mixed | Complete original lines |
|---|---:|---|
| Full occurrence, 3 hits | 3,035 → 3,153 | No occurrence → line 924 with retrospective header |
| Full occurrence, 5 hits | 5,109 → 5,141 | Lines 924–925 → line 924. Both have the retrospective header |
| Full follow-up, 5 hits | 5,063 → 5,150 | Both get 53–55 and 350–351. Mixed adds 860–863 |
| Prefix occurrence, 1 hit | 1,066 → 1,066 | Identical. Expansion gets alternate authorization lines 875–877 |
| Prefix occurrence, 5 hits | 5,093 → 5,136 | Mixed adds preapproval format discussion. Neither last handle reaches authorization on expansion |

Each initial packet fit the same 5,600-byte ceiling. Expanding the last
handle on the full occurrence query covers 924–927 at three hits only for
mixed, and at five hits for both. Both prefix arms lack completion evidence.
All ten clinic and museum development pairs had identical ordered spans and
bytes. Seven answerable cases hit a listed evidence group in both routes.
Corrected and surviving originals remained searchable. Excluded code and
deleted spacer text stayed absent. These short extracts test policy and
exact terms. They provide no held-out long-document quality estimate.

The full mixed result recovers the occurrence sentence and its 2027
recording context. The event sentence itself omits the year. The follow-up
still misses the start of line 349 and the early target's year anchor.
Reopening verified the verbatim spans, and a scripted test checked writer
handoff. No provider ran, so this measures neither model evidence selection
nor wrong-year or answer accuracy. The writer prompt now requires support
for the year and an explicit limit when completion cannot be verified.

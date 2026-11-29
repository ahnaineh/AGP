# PR40 record release and private recall replay

Base: [PR40 at `1ad04e3af5162448e5089859176fad53b066c081`](https://github.com/ahnaineh/AGP/commit/1ad04e3af5162448e5089859176fad53b066c081).

## Why release failed

PR40 extracted a record subject from the question, inferred facets again during release, and sent legacy time replies through the chronology branch. The subject grammar could absorb the schedule predicate while the record grammar failed to bind that predicate to the clock. A vague crew briefing fell through to generic excerpt release, which lacked a way to account for an obsolete location or a missing approver.

The writer handoff, structured and compatibility replies, and note-report path now share one record request. It carries subject and meeting scope, requested fields, and temporal intent for each field. The clock grammar treats schedule predicates consistently in questions and records. An unnamed role binds only when the admitted originals identify a unique matching subject. The host associates offered IDs with fields from their original spans. The writer chooses IDs, and release projects the supported fields, suppresses contradicted or superseded values, and accounts for missing requested fields. Source revision, passage offsets and the existing publication fences still govern citations.

A successful scoped preference recall writes a local entry ID. The next eligible turn can use that ID after restart, provided it is still the adjacent conversation turn, memory is enabled, and the scoped slot and predecessor are live and unambiguous. The provider receives the authorized current or corrected entry. The local ID and private answer echoes stay out of the request and compaction history.

## Frozen independent replay

The independent review directory is `~/Documents/Codex/2026-11-29/pr40-independent-1ad04e3/`. The three reviewer test files ran unchanged alongside the committed regressions. The frozen manifest SHA-256 is `69aa523a316c7c9376fd9bc415453bacd39cc3a20122a14ca3cc60796d8fb8d2`.

| Scripted writer selection | Independent PR40 baseline | Candidate saved result |
| --- | --- | --- |
| Correct crew clock-in | Time abstention, zero citations | 06:40, one reopened revision-1 passage. The Desktop widget displayed the saved answer. |
| Picnic clock-in | Abstention, zero citations | Time gap, zero citations. |
| Transfer and clock-in | Quay N and 06:40, approval omitted | Quay N and 06:40, two reopened passages, explicit approval gap. |
| Original quay and clock-in | Quay L and 06:40, no current-location gap | 06:40, one reopened passage, explicit current-location and approval gaps. |
| Implicit history followed by implicit current after restart | Neither preference supplied | History wire carried only paper slips as corrected. Current wire carried only QR cards. The scripted echo displayed the supplied value. |

All four archive cases used four mock adapter requests and three tool calls apiece on both revisions. Candidate totals were 34,558–34,783 request bytes per case, an increase of 350–579 bytes in the matched cases. The ordinary positive used 18 internal operations, up from 17, and the other three cases retained their prior counts. These are serialized request bytes and host operation counts. No provider tokens were measured.

## Variant and regression coverage

- Twelve added archive cases cover inverted clock questions, possessive clock fields, subject-last clock requests, a same-subject administrative time, overlapping names, known and missing approval, obsolete and wrong-subject places, mixed selected facts across meetings, conflicting confirmations and a compound question with two distinct subjects. Existing cases also cover quantities, signer and supervisor gaps, aliases, legacy replies, and explicit rejected-option history.
- Direct, delegated, synthesis and compaction payloads were inspected by the desktop tests. The focused recall run inspected 24 mock requests. The persisted-history controls check private echo suppression, cross-scope and cross-notebook isolation, no recall after opt-out and restart, deletion, and Forget after restart. The frozen continuity mock echoes the saved wording, so it does not verify historical tense in generated prose.
- Network-isolated verification passed 138 selected Desktop tests with one live case skipped, and 343 agent tests with eight optional cases skipped. The agent run used the system SQLite library via a temporary local build-hook setting. Targeted static analysis and `git diff --check` passed.

## Next review boundary

The record adapters recognize bounded English forms. An unresolved role or unbound field yields a gap. A compound record question anchored to competing subjects can still produce a partial answer. Evidence outside the admitted originals cannot settle a conflict or establish absence. Implicit preference recall requires a saved adjacent scoped anchor. Older turns without an anchor and turns omitted by context assembly require an explicit scoped question.

The investigator and writer were scripted, with zero external provider requests. Today's `billing_not_active` receipt remains the latest live evidence. Repeat the frozen sample through normal Desktop Send when billing is available to evaluate autonomous selection, first-answer quality, generated wording, metered usage and latency.

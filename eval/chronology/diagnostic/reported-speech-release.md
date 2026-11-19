# Reported speech in temporal answers

In the frozen prefix turn, the writer received the complete planning excerpt
`[88615, 90735)` and both Lucas sentences. It selected the secondhand
public-launch claim and two later planning statements. The release renderer
printed each selection separately and left out Lucas’s immediate qualification.
Both authorization passages were outside the delivered evidence.
[Frozen run and dispatch records](../run-5309f6d.md)

The release renderer now checks selected statements for recognizable
secondhand speech. It can quote a contiguous block through the immediately
following sentence when that sentence has a qualification cue in the same
line or in the next labeled speaker turn. The block includes the visible
speaker prefix and is limited to 420 UTF-16 code units. The renderer labels
the block as reported speech in context and keeps its existing excerpt
citation. The block supplies no occurrence, authorization, or normalized date.
If the text is repeated, clipped, separated by a blank line, lacks the local
cue, or exceeds the bound, the renderer omits the selected hearsay.

This is an English wording and proximity rule. Its label describes how the
text is presented. The renderer does not decide whether the neighboring
speaker corroborated or corrected the claim. Separate excerpts, multi-turn
exchanges, and unrecognized phrasing can leave a qualification unavailable to
the rule. The renderer uses evidence the writer already received.

## Offline comparison

The regression reads the original compressed evidence directly. It replays
dispatches 6, 10 and 15 through the production assistant with mock transport.
Each replay uses the exact question, delivered excerpt text and references, and
archived response. The test checks every offered statement in order and maps
its archived ID to the corresponding per-run ID. The draft and selection order
are preserved. It checks the release text and all cited excerpts against the
captured run. The fixture isolates the final-writer boundary. It does not rerun
retrieval, model inference, or a desktop chat reopen.
[Replay test](../../../packages/agp_agent/test/src/writer_statement_protocol_test.dart)

| Dispatch | Result |
| --- | --- |
| 6, full history | Saved answer and citations match exactly. The event year remains unresolved. |
| 10, reopened follow-up | Saved answer and citation match exactly. The fixed selections still concern the wrong event. |
| 15, prefix | The first quote now includes Lucas’s next sentence, “That is not what we agreed today.” The other quotes, occurrence abstention, and exact citation match the capture. Authorization was outside the packet. |

A read-only archive of `5309f6d` reproduced the two controls and failed the
prefix regression at the standalone hearsay quote. The current release passed
all three checks. The prefix remains partial under the frozen chronology
rubric because the required authorization never reached the writer.

Independent examples cover a mid-turn qualification, a labeled neighboring
speaker, a legacy quote selection, an adjacent unrelated approval, delayed
qualification, clipped text, a blank line, a different original, quote length,
duplicate text, an auditory observation, a dated direct report, and scoped
abstention when the only selection is omitted.

From `packages/agp_agent` with cached dependencies on Linux, both checks ran
in a network-isolated namespace. The full agent package passed 220 tests and
static analysis had no diagnostics.

```sh
unshare --user --map-root-user --net dart test
unshare --user --map-root-user --net dart analyze --fatal-infos
```

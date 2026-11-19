# Seeded original-target tool replay

The first three search hits gained the complete tentative public target (lines 53–55) and two replacement lines (350–351). The recorded expansion choices carried the public target to the scripted writer. The released text still missed the requested answer.

## Causal comparison

The published writer delegated “original target for HarborPulse demonstration” with referent “HarborPulse demonstration”. The investigator searched “HarborPulse demonstration” with the default limit of three and then expanded ranks three and one. The follow-up host took the event name from the adjacent occurrence question and dropped the writer query. The passage search therefore got the topic and the named-decision heuristic, but its lexical ranking lacked the original-target terms. [Published trace](../run-5a713be/report.md)

Both desktop runs staged the same digest-verified failed prior turn and revision-1 archive. The baseline used production code from `28dc7c4`. The candidate used the edits in this change. Both sent the recorded writer and child arguments unchanged and mapped the recorded expansion handles to their original ranks in the new invocation. The unchanged limits yielded three search hits, two expansions, four tool calls, six mock model dispatches, and 21 internal operations per arm. Every measured original was checked against the frozen transcript at its UTF-16 offsets. [Baseline](baseline.json) · [Candidate](candidate.json)

| Boundary | Baseline half-open UTF-16 ranges | Candidate half-open UTF-16 ranges |
| --- | --- | --- |
| Search ranks 1, 2, 3 | 102573–103293, 44280–44981, 107121–107841 | 19080–19800, 40320–41000, 6248–6711 |
| Recorded expansions, ranks 3 then 1 | 106421–108541, 101873–103993 | 5420–7539, 18380–20500 |
| Scripted writer handoff and reopened citations | Same two expanded ranges | Same two expanded ranges |

The baseline reproduced all five published openings. On the patched runtime, removing only the decision wording from the writer query also restored all five intervals, both scripted handoffs and the baseline release text. This isolates the effect of writer intent with fixed child choices, archive, budgets and seed.

Rank two starts partway through line 349. Lines 350–351 contain the replacement wording, but the candidate misses the full replacement and restricted-format range. Neither recorded expansion opens rank two. The candidate also loses the baseline retrospective occurrence range at lines 924–927. The fixed hit budget trades that occurrence evidence for decision evidence on this follow-up.

## Handoff and release

The published fifth dispatch had no verified response. The original investigator selected nothing, the writer received no original, and reopen found no answer. In both offline arms the mock investigator instead hands off its two expansions and the mock writer selects the first six offered statements by position. The candidate citations reopen verbatim and include lines 53–55. Its selected text concerns equipment and outreach, omits the December 18, 2026 target and the restricted site walk, and reports a coverage gap. Neither scripted release satisfies the frozen question. Autonomous selection and answer quality remain unmeasured. [Verbatim candidate release and per-stage scores](candidate.json)

## Scope and controls

The host keeps the writer query local to the bounded investigation. A named decision question supplies the subject. To reuse the writer's intent, its wording must contain that subject and its extra content words must come from the question. A matching bare-topic search can use those words to rerank existing lexical windows once. A different focused child query gets ordinary retrieval when the scoped writer intent is available. The reranker gives one exact-term weight per distinct matching modifier in windows with local subject wording or project-qualified record shorthand. It cannot admit intent-only lexical candidates. Existing notebook lookup, source eligibility, meeting filters, exclusions, single-hit requests, and expansion limits still apply. Matching is conservative for paraphrases, punctuation, aliases and event qualifiers. A lexical hit can still concern a parallel event. Ranking supplies leads for verification.

Independent Oriole/Finch fixtures exercised a topic-only child, a topic-only writer, different-project and qualified parallel delegations, an actual qualified parallel record, a plan explicitly retained, a focused lookup, an exact identifier, a one-hit budget, meeting scope, an excluded source and an absent identifier. The unchanged plan ranked ahead of the repeated topic summary only with in-scope intent. Neither the excluded source nor the absent identifier produced answer evidence. [Delegated controls](../../../../packages/agp_agent/test/src/child_citation_test.dart)

A separate adapter test injects a connection failure before any response, verifies one admission, the generic failure and retained unknown charge. It establishes local handling. The live dispatch's receipt, timing cause and remote usage remain unknown. [Transport test](../../../../packages/agp_agent/test/src/live_provider_test.dart)

## Reproduction

From the checkout root with the saved failed-seed directory and cached Flutter dependencies, run the following with fresh output paths. Both invocations use a mock HTTP client with sockets disabled. Gold scoring takes place after the desktop worker exits.

```bash
python3 -B eval/chronology/seeded_followup/replay_calls.py \
  eval/runs/chronology-f3ded2d.m4jmoyvb /tmp/decision-intent.json
python3 -B eval/chronology/seeded_followup/replay_calls.py --topic-only-control \
  eval/runs/chronology-f3ded2d.m4jmoyvb /tmp/decision-topic.json
```

The first output should equal `candidate.json`. The control verifies the published openings and matches `baseline.json` outside its intentionally ablated writer query. To reproduce the before-change arm, use the same test and replay launcher with production sources from `28dc7c4`.

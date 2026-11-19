# Offline orientation replay at 3e3b363

Completed all 30 cells across six scenarios and three arms. The scripted probes exercised AGP's production `AssistantAgent`, `MemoryAgent`, notebook and exact-passage tools, continuation validation, chat context assembly, and fenced answer publication. There were zero provider calls and zero embedding calls. The replay used in-memory SQLite, real runtime tool schemas, and notebook pages seeded from visible fixture metadata.

## Observed mechanics

Each arm ran seven fresh turns and three continued turns. Searches, page reads, and exact reads below count model-requested tools. The trace also records delegation requests and runtime internal operation counts.

| Arm | Turn mode | Dispatches | Page searches | Page reads | Exact reads | Supporting spans reached final writer |
|---|---|---:|---:|---:|---:|---:|
| Current guidance | Fresh | 42 | 7 | 8 | 8 | 8/8 |
| Current guidance | Continued | 18 | 3 | 2 | 3 | 2/2 |
| Revised guidance | Fresh | 42 | 7 | 8 | 8 | 8/8 |
| Revised guidance | Continued | 18 | 3 | 2 | 3 | 2/2 |
| Revised guidance and briefings | Fresh | 29 | 1 | 0 | 8 | 8/8 |
| Revised guidance and briefings | Continued | 16 | 2 | 1 | 3 | 2/2 |

- **Context and evidence.** Every assistant request carried the exact current question. The current arm's base and follow-up prompts matched the native prompts. Both revised arms used the same frozen revision. The shared runtime instructions and tool schemas were present across arms. The briefing arm delivered distinct native role payloads on all 22 assistant and 23 investigator dispatches. The other arms delivered neither briefing. The investigator and final writer received all ten designated supporting spans per arm, including all five designated older originals. All 30 emitted citations matched exact UTF-16 excerpts delivered to their final writer.
- **Briefing work and exposure.** The scripted investigator opened original handles from startup metadata when available. Across ten turns, adding briefings reduced page searches from 10 to 3 and page reads from 10 to 1, with 11 exact reads in each arm. Distractor source provenance reached the assistant in 7 of 8 applicable briefing-arm cells and the investigator in 8 of 8. The respective counts in each unbriefed arm were 0 and 1. These exposures were page metadata and leads. The probe opened and cited zero distractor originals.
- **Paired calibration follow-ups.** In the unbriefed arms the fresh follow-up repeated the original project search (`Vellum`). The continued follow-up reused the checkpoint ID, carried the checked passage into the investigator, and issued the more focused `Vellum sleeves` search. The search count remained one and the exact-read count rose from one to two because the probe reopened the earlier lamp passage. Both briefing-arm follow-ups skipped page search and page reads. The continued briefing arm still reopened the same earlier passage. No arm repeated a search, page read, or exact read within a turn. Cross-turn matching uses exact normalized operation targets, so query refinement counts as a different search.
- **Corrections and deletion.** In all six affected cells the assistant saw an opaque checkpoint ID and prior-turn number even though its underlying passage was now stale or deleted. The scorer records 9 stale and 9 deleted continuation provenance hits across the repeated assistant contexts. The runtime rejected each attempted resume with `investigation_unavailable` and the probe retried without the ID. Neither obsolete passage nor its literal answer marker reached the investigator, final answer, or supporting context. Chat context recorded `unverifiedEvidence` and omitted the earlier answer. Correction cited revision 2 (23 mm) in every arm. Deletion emitted the probe's verification-limit statement with zero citations. The host also attempted exact reads and explicit old-page reads. The old originals were unavailable as current citations. The old corrected notebook revision was still readable when named explicitly and marked `stale`. The old page tied to the deleted source was unavailable. The model probe did not request the explicit old revision.
- **Retrospective control.** Each before/after scenario began with an independent store and the same question. Approval reached every final writer. The retrospective source and its protected date appeared only after insertion. All three before cells cited only the approval excerpt. All three after cells also cited the retrospective. The before cells produced no future provenance or protected literal hits.
- **Budget.** All cells stayed within 12 dispatches, 12,000 bytes per request, and 48,000 bytes per turn. Observed maxima were 7 dispatches, 10,554 bytes per request, and 44,862 bytes per turn in the scorer's canonical payload. The parallel full Genkit request audit peaked at 9,458 and 41,515 bytes respectively. Dispatches included tool schemas, shared runtime wording, and cumulative tool history. The earlier serialized tool-call attempt for the current arm's calibration continuation was blocked at request 7 because the projected total was 52,541 payload bytes and 48,419 wire bytes. The recorded run batches independent tool requests across all arms using the runtime's existing batch path.

## Interpretation

The probe uses fixture topic vocabulary, exact titles, and returned passages. It ignores the system prose and assistant briefing when choosing actions. Its investigator explicitly prefers startup original handles and changes the query when continuation hints are present. The observed work differences describe that policy and the context the production runtime made available. The run provides no estimate of prompt quality, model answer accuracy, or real-user gains. Answer annotations and semantic grades were omitted.

The adapter replaces the base and follow-up prompts and strips briefing fields for the first two arms at the Genkit boundary. Those arms still execute the production startup lookup before stripping, so lower model-visible bytes and fewer tool calls do not measure startup work saved. Pages were seeded from project, meeting, and topic metadata with original spans as provenance. No synthesis job or live desktop/provider path ran. Archive validation covers these fixture snapshots and the listed protected markers.

## Reproduce

Run from the repository root on Linux with Dart, the locked packages already in the local pub cache, system SQLite, `unshare`, and Bubblewrap. The verified run used Dart 3.13.5. The runner exports pinned production code into a temporary directory under `/tmp`, analyzes and compiles offline, then launches one network-isolated worker per scenario and arm. The worker receives one current packet at a time over stdin. It has no access to the fixture tree, rubric, other arm output, or provider environment. Evidence delivery and protected marker checks read the rubric only from the Python scorer after the trace is frozen.

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s eval/orientation -v
PYTHONDONTWRITEBYTECODE=1 python3 eval/orientation/run_runtime.py /tmp/orientation-trace.json.gz
PYTHONDONTWRITEBYTECODE=1 python3 eval/orientation/score.py /tmp/orientation-trace.json.gz --mechanics-only > /tmp/orientation-mechanics.json
cmp eval/orientation/runtime-mechanics.json /tmp/orientation-mechanics.json
```

Two clean builds produced byte-identical mechanics reports. The raw traces matched after a consistent renaming of the randomly generated investigation IDs. The trace includes raw requests plus audit fields for native context before the adapter's filtering. Use `requests[].wire` or `requests[].payload` to inspect context actually delivered to the probe.

- [Frozen trace](runtime-trace.json.gz) SHA-256 `98299b5e4ecc72d7c6aacd24047983d56f4503507032dc5c76476dc60a14c465`
- [Mechanics report](runtime-mechanics.json) SHA-256 `638a5e887aff4c36787e8174f76c863996b3f3573d8044322d2da35ce199bebe`

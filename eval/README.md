# Isolated memory evaluation pack

This directory contains **specification fixtures**. The [implemented replay runner](../docs/subsystems/memory/runs-and-replay.md) now executes source/lifecycle/checkpoint steps and measures literal retrieval plus an explicit-encoder lexical/vector/hybrid reference; synthesis and semantic grading remain unimplemented. All people, dialogue, and projects in the seed history are synthetic. This pack covers the memory subsystem; wider evaluation boundaries are in the [application evaluation plan](../docs/evaluation.md).

- [Evaluation acceptance v2](../docs/evaluation-milestone-v2.md): separate ranked retrieval/citation scoring, versioned acceptance and three independent development histories (15 questions). Semantic acceptance remains ungraded.
- [Launch history](fixtures/launch-history.json): source events, ordered steps, and checkpoint questions with expected propositions/evidence.
- [Hybrid retrieval mechanics](fixtures/hybrid-retrieval.json): eight development checkpoint questions covering paraphrase, rare identifiers, temporal evidence, late arrival, correction and deletion. The [demo](../docs/demos/hybrid-retrieval.md) compares top-1 retrieval using a deliberately synthetic dictionary.
- [Baseline experiment profile](configs/baseline.json): proposed reproducible run settings and comparison variants.
- [Operational cases](fixtures/operational-cases.json): 16 declarative reliability, policy, and lifecycle scenarios for the future runner.
- [Evaluation specification](../docs/subsystems/memory/evaluation.md): harness interfaces, metrics, data splits, acceptance gates, and optimization method.
- [HarborPulse standalone evaluation](harborpulse.md) covers 110 questions on a separate synthetic transcript, with a lexical baseline and a bounded answer replay packet.
- [HarborPulse desktop passage replay](harborpulse-desktop.md) records the merged desktop path on all 110 questions and their paired typos, with exact identifier controls and a protocol for integrated route comparisons.
- [HarborPulse desktop breadth after chronology changes](harborpulse-breadth.md) compares the frozen pre-chronology desktop route with `74101d8`, with per-case locator, citation and first-request controls.
- [Seeded HarborPulse original-target follow-up](chronology/seeded_followup/README.md) reopens one verified prior turn in the desktop and checks original delivery and citation persistence offline.

The complete runner must replay steps in order into an empty store, enforce source visibility at each checkpoint, run configured maintenance only when instructed, execute checkpoint questions, and compare findings/evidence with gold expectations. Gold fields are for the scorer only and must not be placed in agent prompts, searchable memory, or provider context.

The harness clock is monotonic: advance it to at least each ingested event's ingestion time, never backward when a late-arriving event has an earlier timestamp. Recorded event time remains independent. Explicit clock-advance steps in future fixtures test expiry and deadlines. Every checkpoint must record both the harness time and the visible source frontier.

See the [observed demo and executable command](../docs/demos/memory-runs-and-replay.md). Unsupported synthesis/update steps are explicitly reported; the existing operational scenarios and experiment profile remain proposals. Outputs belong in ignored `eval/runs/` or another private artifact location. No real meeting data, provider credentials, or unrestricted paid evaluation is included.

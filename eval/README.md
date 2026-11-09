# Isolated memory evaluation pack

This directory contains **specification fixtures**, not an implemented runner or measured benchmark. All people, dialogue, and projects in the seed history are synthetic. This pack covers the memory subsystem; wider evaluation boundaries are in the [application evaluation plan](../docs/evaluation.md).

- [Launch history](fixtures/launch-history.json): source events, ordered steps, and checkpoint questions with expected propositions/evidence.
- [Baseline experiment profile](configs/baseline.json): proposed reproducible run settings and comparison variants.
- [Operational cases](fixtures/operational-cases.json): 16 declarative reliability, policy, and lifecycle scenarios for the future runner.
- [Evaluation specification](../docs/subsystems/memory/evaluation.md): harness interfaces, metrics, data splits, acceptance gates, and optimization method.

The runner to implement must replay steps in order into an empty store, enforce source visibility at each checkpoint, run configured maintenance only when instructed, execute checkpoint questions, and compare findings/evidence with gold expectations. Gold fields are for the scorer only and must not be placed in agent prompts, searchable memory, or provider context.

The harness clock is monotonic: advance it to at least each ingested event's ingestion time, never backward when a late-arriving event has an earlier timestamp. Recorded event time remains independent. Explicit clock-advance steps in future fixtures test expiry and deadlines. Every checkpoint must record both the harness time and the visible source frontier.

Do not infer an engine exists from these files. Future commands and executable entry points should be documented only after implementation. Outputs belong in ignored `eval/runs/` or another private artifact location. No real meeting data, provider credentials, or unrestricted paid evaluation is included.

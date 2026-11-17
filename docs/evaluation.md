# Application and subsystem evaluation

Status: **independent memory evaluation agreed; additional application evaluation boundaries proposed**.

Keep the memory engine evaluable in pure Dart without Flutter, microphone capture, ASR or external integrations. The [memory evaluation specification](subsystems/memory/evaluation.md) defines the detailed proposed harness and quality metrics; the [fixture pack](../eval/README.md) contains runnable synthetic retrieval cases alongside draft operational scenarios. The [hybrid demo](demos/hybrid-retrieval.md) measures mechanics only; real-model semantic quality remains unvalidated.

Other components need separate evidence so failures can be attributed correctly:

| Area | Evidence to gather |
| --- | --- |
| Capture | Real device/system audio, recording state, stop/reconnect/suspend behavior and media recovery. |
| Transcription | Word/name/timestamp accuracy, speaker attribution and corrected-source propagation. |
| Memory | Retrieval coverage, evidence fidelity, synthesis drift, chronology, deletion and growth. |
| Chat/context | Constraint preservation through compaction, tool-protocol validity, provider switching, interruption and recovery. |
| Embeddings | Same-machine inference, retrieval quality/resource use and safe index migration. |
| Provider runtime | Multi-step tools, streaming, structured output, capability failures, policy and cancellation behavior per adapter. |
| Insights/actions | Suggestion revision/withdrawal, conflicting evidence and distinction between proposal, authorization and verified effect. |
| Desktop/storage | Responsive UI, process/model lifecycle, disk failures, backup/restore and Windows/Linux packaging. |

Use deterministic fake providers for state/control checks and selected real models for semantic quality. Provider tests, subsystem tests and full application/device tests establish different things. A passing mocked tool test does not prove real provider cancellation, local-only execution or captured audio quality.

Proposed evaluation layers: pure Dart component tests; transcript-replay subsystem evaluation; provider conformance; then desktop/device end-to-end validation. Keep prompt, model, embedding, chunking and context-policy versions in run metadata so optimization comparisons are reproducible. Hardware and monetary budgets, exact cases and numeric acceptance thresholds remain open.

Local-model checks belong in the first functional integration, rather than being postponed until after cloud-only behavior shapes the architecture. Fully local profiles must not use a remote judge or hidden cloud fallback. Do not add real user meetings or raw traces to the repository.

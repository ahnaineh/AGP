# Offline orientation evaluation

The three arms use the current guidance, revised guidance alone, and the same revised guidance with separate briefings for the assistant and investigator. The current guidance is frozen from the bounded read-only path in AGP commit `2b5fb5e`. The revised wording is an evaluation draft in this directory. Both are independent of the runtime and the chronology baseline.

There are three independent synthetic archives, six scenarios, ten turns per arm, and 30 required cells. The calibration archive pairs a fresh follow-up with an explicit continuation after the same opening question. Both also test older relevant records against recent records from another project. The mounts archive changes the correct value between turns and deletes another answer source. The waterline archive asks identical questions with and without a retrospective in the snapshot. Approval is knowable at both checkpoints. Collection is knowable only after the retrospective.

## Run locally

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s eval/orientation -v
PYTHONDONTWRITEBYTECODE=1 python3 eval/orientation/prepare.py waterline-before 1 revised-briefings
PYTHONDONTWRITEBYTECODE=1 python3 eval/orientation/score.py TRACE.json ANNOTATIONS.json
```

The first command checks fixtures and the scoring contract with hand-built traces. The second emits one adapter input as JSON. The third requires a complete trace matrix and a separate annotation file. Pass `--mechanics-only` in place of the annotation file to audit evidence delivery, visibility, operations and budgets without answer grades.

See [the AGP runtime replay](runtime-report.md) for the completed offline matrix, reproduction commands, and results.

## What the report measures

- **Evidence delivery.** An exact UTF-16 original excerpt must contain the slot's supporting quote. The report shows delivery to the investigator, any assistant dispatch, and the final writer separately. It also counts exposure to unrelated recent sources and delivery of older relevant originals.
- **Supported answers.** The denominator includes only slots with sufficient evidence in the current snapshot. A correct assertion counts when the annotated claim cites an exact supporting excerpt available to the final writer. Unavailable slots have a separate explicit-uncertainty count. Other factual assertions, unsupported citations, and use of distractor citations are reported separately.
- **Repeated work.** The ledger records queries, navigation, and exact reads across all dispatches. It counts attempts that repeat a previously successful operation, both within the turn and from earlier turns. A read can be necessary for revalidation, so reads are separate from repeated discovery. Reworded searches can escape exact identity matching. Review the paired calibration follow-ups for the clean fresh versus continued comparison. The follow-up-only summary also includes the separate correction and deletion scenarios.
- **Corrections, deletion, and future evidence.** It checks source revisions and provenance in originals, leads, continuation state, and briefings, and checks protected literal markers even when provenance is wrong or missing. Literal hits are review signals, including when an answer quotes an earlier value to explain a correction. Historical wording in ordinary chat is excluded from the stale/deleted context marker counts. A claim based on that wording still needs a current supporting original. The pre-retrospective control also checks ordinary dialogue for the unavailable marker.

The report includes per-turn observations so that treatment differences can be inspected before drawing conclusions from aggregate counts.

## Adapter contract

### Input and execution

1. Call `prepare.py CASE TURN ARM` from a fixture driver with read access to the inputs only. The adapter should receive the one emitted packet, without access to the harness source tree, previous artifacts from other arms, or scorer files. `rubrics/` is scorer-only. The packet includes the exact current question, prior **questions** for reference resolution, role guidance, visible current sources, and a SHA-256 fingerprint of the canonical visible list. Keep arm/scenario labels and the snapshot hash outside the model context. For the runtime store, import the packet's current originals and metadata. Never import a full history and filter after retrieval. Build each checkpoint's retrieval index from the current source list, or prove equivalent invalidation of sources, summaries, and caches before running. Start the before/after control in independent stores. Pin model, decoding, tool schemas, index/share settings, and offline backend across arms.
2. Start a new isolated scenario session for every arm. Run its turns in sequence. Feed the assistant ordinary portable dialogue from that arm's actual preceding turns. On `fresh`, discard saved investigation state, tool results, and handles. On `continued`, make only that scenario and arm's eligible prior work available through whatever continuation facility is common to all arms. Record any delivered state with current provenance and revalidate material used as evidence. If the adapter lacks a continuation facility, leave those context parts absent and disclose that in the configuration. A continued user request is still distinct from a fresh one. The scorer reports continuation dispatch counts.
3. Use each role's packet guidance verbatim. Follow-up guidance is a second assistant part. For the third arm choose one `briefing_mode` for the full run. `reference` uses the supplied deterministic role-specific synthesis of current project, meeting, and topic metadata. It reads prior questions for scope and uses no transcript facts, fixed fixture answers, or rubric. `adapter` replaces the reference with the adapter's role-specific synthesis from eligible archive and run state. Log any synthesis model dispatch in the third arm against the same budget. If a model made a briefing off-turn for this evaluation, charge the dispatches to the first turn that uses it. Keep briefs and prior state as leads. A valid citation still requires the final writer's original excerpt.
4. Enforce the same per-turn ceilings of 12 model requests, 12,000 bytes for any one request, and 48,000 bytes summed over all requests across roles. Charge guidance, briefing, dialogue, tool schemas, previous tool results, metadata, continuations, and any model-facing wrapper text. Each recorded dispatch counts, including synthesis and retries. The offline unit is canonical UTF-8 JSON for the visible `payload` with audit-only `origins` removed. Canonical serialization sorts keys and uses compact separators without ASCII escaping. These are matched ceilings, with no padding. Actual use is reported. The measure is distinct from model-specific token accounting.

For the AGP runtime adapter, translate `untrustedNotebookOrientation` and the investigator's `untrustedNotebook` to role briefing parts. Translate prior checkpoint labels and `untrustedInvestigationHints` to continuation parts. Use `investigation_id` to identify the underlying checkpoint, with stable operation targets in the trace. Keep the continuation capability common across arms and omit briefing payloads from the first two. A run using the application's new prompt wording needs a separately frozen evaluation input profile. The included scorer verifies the exact wording in this directory.

### Trace

Record what actually reached the model boundary after truncation, in dispatch order. Preserve the final writer as the last dispatch. Use an isolated offline backend. The harness reads local JSON and has no provider integration. The adapter is responsible for accurately representing every model-visible field in the trace, policy enforcement before dispatch, and isolation during execution. The scorer validates the submitted record.

- File envelope fields are `version: 1`, `kind: "offline-observation"` or `"fixture-check"`, `briefing_mode: "reference"` or `"adapter"`, a nonempty `configuration` identifying the backend and pinned configuration, and `cells`.
- Each cell has `case`, `arm`, one-based `turn`, `mode`, the input's `snapshot`, ordered `requests`, and `answer` with `text` and a list of exact `citations` in emitted order.
- Each request has `role` (`assistant`, `investigator`, or `synthesizer`), `payload: {"parts": [...]}`, and `operations`. Model context is the ordered parts array, including any serialized wrapper or schema in a `tool_schema` or `other` part. Keep the exact current user question in a `question` part on each assistant dispatch. Supported part kinds are `guidance`, `briefing`, `continuation`, `lead`, `original`, `dialogue`, `question`, `tool_schema`, and `other`.
- Each part has `kind` and the text delivered to the model. Original, lead, briefing, and continuation parts also require audit-only `origins` as `[[source_id, revision], ...]`. Include the original's exact `ref` as `{"id":"…","revision":1,"start_utf16":0,"end_utf16":20}`, the same shape used for emitted citations. Honor half-open UTF-16 bounds on the imported transcript. Record actual incorrect versions and references so the scorer can flag them. Derived context must carry the transitive source revisions that informed it. A child summary without the actual original is a lead. Ordinary `dialogue` means user and assistant chat turns, with tool results captured separately.
- Each operation has a `kind` (`search`, `navigate`, or `read`), `outcome` (`ok` or `failed`), and a structured `target` for what the tool actually did. Record operations once when executed, including failed operations. Use stable tool and query/scope fields for searches, page/revision/block for navigation, and stable original ID/revision/bounds for reads. Resolve transient handles to stable targets. Case and whitespace in target strings are normalized before matching. Earlier successful work is compared only within the same scenario and arm.

### Answer annotations

Freeze the traces before grading. Show the grader the question, answer, and emitted citations with their delivered text. Hide treatment labels and briefing content. The scorer-side slot names and normalized values come from the rubric. Annotate the claims the answer actually makes, including incorrect claims and uncertainty on each slot. An uncertainty qualifier on a specific asserted value is still an assertion. Use the normalized value the answer expresses and link it to citation indexes that the answer actually uses, zero-based. Do not infer missing citations from tool activity. Add distinct factual claims outside the rubric slots to `other_assertions`; the fixtures scope the task to the graded slots, so extra claims need separate review and count as unsupported by this rubric. An omission and an explicit statement of uncertainty have different states.

After blinded annotation, restore the cell keys. The file has `version: 1` and `cells` with the same `case`, `arm`, and `turn` identifiers. For example, a generic cell's body is:

```json
{
  "answer_text": "Confirmed. The remaining detail is unknown.",
  "slots": {
    "status": {"state": "asserted", "value": "confirmed", "citations": [0]},
    "detail": {"state": "uncertain"}
  },
  "other_assertions": []
}
```

`score.py` rejects missing or duplicate cells, inconsistent snapshots and guidance, invalid annotations, and budget overruns. It reports evidence and provenance violations as scored observations so a failure remains visible in the matrix.

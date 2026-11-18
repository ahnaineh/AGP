# Opt-in desktop meeting synthesis

In the desktop notebook, select a meeting and open **Meeting account**. Opening the account and inspecting job receipts are local reads. With an explicitly connected session provider, **Synthesize once** authorizes one attempt for that meeting and up to one model request. The confirmation text names the provider and model and explains the evidence disclosure and possible charge. Import, startup, provider connection and notebook browsing never run synthesis. After a failed request another attempt requires another click, subject to the worker's retry delay and attempt limit.

The worker claims the selected meeting's oldest available synthesis job and reads all active, finalized source heads. It can cover up to 100 sources and 32,000 serialized UTF-8 bytes of worker input, including an existing account. The complete prompt must also fit the selected adapter's 32,000-character context limit and wire budget. These are admission ceilings. The extra prompt framing and JSON encoding can reduce the amount of transcript that fits. The provider has 60 seconds and a 2,048-output-token cap.

The model receives current evidence in recorded order. It proposes short account blocks citing numbered sources. The host maps those numbers to exact source revisions and fixes the account identity. A supported prior account can guide consistency only when its evidence still matches the current manifest. A transcript correction replaces the previous source revision in model input. A later source can document a change of decision while retaining evidence of the earlier proposal and its conditions. Source links prove which originals the proposal cited. They require reading the cited text to verify the interpretation.

The dialog shows the current account, exact citations and the 20 most recent source-trigger jobs, including blocked outcomes and coverage on completed receipts. If a proposed account is identical, the worker records coverage and a no-change receipt without a new account revision. An unchanged result requires an identical validated proposal. There is no semantic equivalence check. The local request journal records provider/model, reported usage when available and reservation metadata. It omits transcript content, generated prose and credentials. The journal filename records the prompt version. The durable job receipt is the authority for publication.

An oversized meeting is blocked with an explicit reason. The original remains complete and available through transcript browsing and passage investigations. Blocked jobs are visible after restart. **Run next window step** can resume a job blocked by the full-meeting size limit.

## Long meeting windows

**Run next window step** authorizes one stage for the selected meeting. A stage sends either one window of original text or a reconciliation packet containing timeline notes and the exact original spans they cite. Each click can make one provider request with the same 60-second and 2,048-output-token limits as the short path. Progress shows how many windows have been reviewed. After the final window, click once more to reconcile and publish.

The planner covers all eligible originals in recorded order, with one boundary span shared by adjacent windows. Spans use half-open UTF-16 offsets into exact source revisions. A plan has up to 12 windows and starts from at most 512 source heads and 256,000 serialized source bytes. The planner first tries smaller windows, then repacks within a larger window budget if needed. The window and provider packet budgets can produce a lower effective limit. Each window records one or two short notes. Reconciliation receives the spans those notes selected. The result links every account block to one or more of those exact original spans.

The archive checkpoints validated notes and the reconciled proposal locally. Resume uses the same provider, model, prompt version, source heads and processing policy. Failed or interrupted admissions count toward three attempts per stage, including attempts whose provider outcome is unknown. A saved proposal can resume publication without another request. Corrections, exclusions, deletions and policy changes discard affected checkpoints. The lease-bound commit checks full current coverage before publishing the account and its receipt together.

The offline HarborPulse replay exercised all 15 original meeting texts and the complete attachment as a single imported original with a scripted executor. It interrupted a window after the first checkpoint, reopened the archive and verified that only the unfinished stage reran. It also checked coverage against the original text and that the account appeared only after reconciliation. The desktop integration test exercises the same adapter and action with a local mock transport. These tests cover scheduling, citation identity and publication. The completeness and accuracy of real-model accounts remain ungraded.

To repeat the scripted replay, set `transcript` to the HarborPulse revision 2 transcript attachment and run from the repository root.

```sh
transcript=$(realpath "$transcript")
packet=$(mktemp)
PYTHONPATH=eval python3 - "$transcript" "$packet" <<'PY'
import json
from pathlib import Path
import sys

from harborpulse_desktop import parse_transcript, source_originals

text = Path(sys.argv[1]).read_text()
originals = source_originals(text, parse_transcript(text))
Path(sys.argv[2]).write_text(json.dumps([source.wire() for source in originals.values()]))
PY
(cd packages/agp_memory && AGP_HARBORPULSE_SOURCES="$packet" \
  AGP_HARBORPULSE_TRANSCRIPT="$transcript" dart test test/src/synthesis_windows_test.dart)
rm "$packet"
```

### Live HarborPulse check (3477bb5)

A single 116,369-byte import survived reopen. With GPT-4.1 mini, five of eight
windows checkpointed; the sixth returned a 273-byte note against the 220-byte
limit. The job deferred without publishing an account. The subsequent desktop
investigation missed the January 15, 2027 Mill Creek event. A follow-up after
reopen recovered the tentative December 18 target but failed to explain the
supersession. Both answers cited the transcript revision. The 18 requests had
zero retries. This is a failed chronology acceptance case.

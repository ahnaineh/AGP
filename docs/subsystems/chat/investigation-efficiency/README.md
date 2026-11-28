# Investigation efficiency

The Desktop investigation loop identifies repeated original spans, passes exact evidence straight to the writer, and can recall a compacted handoff without starting another child. The writer and investigator choose when to finish from the evidence and the remaining leads. The 100,000-token check-in, provider request limits, cancellation, citation fences and user-authorized same-turn continuation still apply.

## What the saved run establishes

| Installed PR #33 run | Observed |
| --- | ---: |
| Successful provider requests across the initial run and two authorized continuations | 53 |
| Provider-reported input / output / total tokens | 294,523 / 11,680 / 306,203 |
| Provider transport time, sum / median | 211.57 s / 3.81 s |
| Final answers at the saved check-in | 0 |
| Checked references retained / references containing the answer | 4 / 2 |
| Cached search outcomes / hit records / distinct exact spans | 32 / 71 / 34 |
| Cached outcomes with no hits | 13 |

Transport time excludes check-in waits and local work. The 37 repeated hit records are measured within the retained cache only. A cached hit can be clipped before model dispatch, so cache hits do not prove which originals the model saw. The saved journal contains usage and transport metadata. It cannot establish which turns belonged to the writer or why a model chose to continue.

## Send and resume paths

- **New Send.** The Desktop assembles conversation context and sends the question to the main assistant. A focused delegation opens originals in a read-only child. That child must select evidence before the main assistant gets a handoff. Whole-archive traversal remains a separate route.
- **Continue in the running app.** The pending dispatch resumes in the same invocation. Model and tool history still exist and automatic compaction retires earlier exchanges as needed.
- **Continue after reopening.** The Desktop reloads the same visible turn. Its durable work records are revalidated against the current source revisions and generations. It can reload an eligible compacted chat prefix without dispatching another summarizer. Resuming a turn covered by a saved prefix invalidates that prefix.
- **PR #33 failure modes.** Different searches could give the same exact span fresh handles, even with no new evidence. The main assistant received only child-selected originals, so a checked span did not guarantee writer visibility. Compaction could retain only the first excerpt of a handoff, hiding a later correction while preserving an exact citation ledger the model could not read. A repeat delegation then returned a status without the lost excerpt.
- **Candidate.** Stable span handles use revision, offsets and generation. New-span counts describe what survived packing and what the turn had already checked. Checked originals reopen on resume within the context budget. The child can hand off evidence IDs and gaps without repeating the originals in prose. Compaction keeps whole reads while they fit and then records span outlines. The writer can recall an omitted handoff for the same delegation scope with its original offer IDs and no child calls. This is a navigation mechanism. All released citations still pass the original source checks.

The investigator is instructed to check concrete counter-leads for later reassignment, supersession, different referents, and actual approval of a proposal. Zero new spans cannot establish absence. Models still decide which distinct evidence to pursue and which original claims support the answer.

## Benchmark design

The control implementation is PR #33 at `f08e2d97`. The public harness injects local responses through the real Desktop Send button. Both revisions receive the same fixture archives, questions, actions and writer-selection policy for the fixed control. The adaptive script allows the new-span signal to trigger evidence review after an unchanged read. It has the same fallback on both revisions and still follows the available scoped alternative. Its fallback count is a test condition only.

The fixtures cover an ordinary assignment, a later correction, a scoped gap with a different-entity decoy, a conditional dispute, a proposal beside an approved assignment for the requested subject, and a three-link redirect. Assertions distinguish opened originals, writer-visible originals, answer text and exact citations reopened from storage. The scripted selection has access to fixture-specific expected evidence. It is a plumbing and wire comparison.

For private-archive testing, the source databases were opened read-only and snapshotted with SQLite backup. Tests mutate only disposable local copies and substitute a scripted transport for all model calls. The published metrics contain no archive content or identifiers for its sources. Private replay logs and fixture-selection code stay local.

### Matched synthetic Send

Six fixture cases ran twice per policy and revision with the suites idle. Revisions alternated in baseline–candidate–candidate–baseline order. All 48 runs passed the answer and exact citation assertions.

| Metric over 12 sends per column | Fixed PR #33 | Fixed candidate | Adaptive PR #33 | Adaptive candidate |
| --- | ---: | ---: | ---: | ---: |
| Model requests | 56 | 56 | 116 | 68 |
| Search calls | 20 | 20 | 80 | 32 |
| Estimated input tokens | 118,816 | 120,210 | 322,086 | 159,124 |
| Estimated output tokens | 7,020 | 7,020 | 9,584 | 3,394 |
| Median writer request bytes | 9,948 | 9,185 | 10,150 | 9,289 |
| Median Send latency (ms) | 197.2 | 175.2 | 285.4 | 183.3 |
| Median mock transport time per Send (ms) | 3.2 | 3.1 | 6.8 | 3.9 |
| Exact citations reopened | 20 | 20 | 20 | 20 |

At fixed actions, the writer request became smaller while total input grew slightly. With the adaptive script, the unchanged-span observation caused earlier handoff and cut four requests per case. This deliberate policy response measures the usefulness of the signal with evidence and stopping rules held fixed. It does not predict how often a live model will make the same choice. Timing measures the button-to-saved-answer path on this machine with mock transport. See [per-run counts](scripted-send-counts.json).

### Private archive and checkpoint

| Matched local script, one run per revision | PR #33 | Candidate |
| --- | ---: | ---: |
| Fresh Send requests | 4 | 4 |
| Fresh Send estimated input / output tokens | 17,440 / 755 | 17,765 / 755 |
| Fresh Send button to saved answer | 990 ms | 1,067 ms |
| Fresh Send expected original spans / exact citations reopened | 3 / 3 | 3 / 3 |
| Saved check-in dispatches before Continue | 0 | 0 |
| Saved check-in Continue requests | 9 | 9 |
| Saved check-in estimated input tokens | 48,510 | 49,405 |
| Saved check-in Continue to saved answer | 1,152 ms | 1,025 ms |
| Saved check-in retained spans reopened / final citations reopened | 4 / 1 | 4 / 1 |

Fresh Send used the same fixed, batched discovery and scripted writer on both revisions. Continue used the same adaptive script on both revisions. It reopened all four retained spans but followed six search variants before the scripted handoff on both revisions. Those variants continued returning distinct exact spans, so the new-span signal did not cut that replay short. The candidate added about 2% estimated input in both private replays. These are single-run local timings without provider inference.

Token estimates use the per-request UTF-8 byte length divided by four and rounded up, including the input request envelope and excluding the output response envelope. Private check-in replay recorded input estimates only. The historical provider journal is the only source of actual metered tokens. Mock response usage fields in the regression suite are synthetic accounting fixtures.

### Linux artifact

- Debian amd64 version `0.1.2+investigation-efficiency`, built from runtime revision `fe511ed48cf86441f130f1742cab6a77825ec80a`. Subsequent changes are test and evidence only.
- SHA-256 `edd8279a99ce44c9963271df268223e4b70b4cc85785cf13ec6a44e6e403dec3`.
- Package metadata and checksum verified. APT simulated an upgrade from the installed PR #33 build. The extracted app launched in an isolated native X11 workspace, opened its SQLite journal, made zero provider requests, and exited cleanly.

## Acceptance still open

No live candidate inference was run. There is no measured paid-model quality, latency, or token improvement for HP-104. The scripted policy chooses evidence and the answer deterministically. Repeated queries that return different spans can still consume work even when those spans add little semantic value. Novel spans and ranked results cannot establish archive completeness. A correction or redirect outside the searched scope can still be missed. The private archive and checkpoint remained local, and no paid calls were made.

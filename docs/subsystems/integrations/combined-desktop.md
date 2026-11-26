# Combined desktop release review

## Included commits

| Component | Commit |
| --- | --- |
| Base on `origin/main` | `70b88fd3a9b88a00cca54a3bca656835d2e9ae49` |
| Calendar and Slack, PR #23 | `d242cc3f1e998e4f543e9465c625585035cdf8fc` |
| Heads-up, PR #24 | `ee4bd90ab2938ea4497b573f70a7cf4830a6081c` |
| Shared provider roles, PR #25 | `af83d24281c8cc73019e51169ae1914d2e8227cf` |
| Sourced desktop chat, PR #26 | `d322f0538d1d09af4638805b63d7bff119919d2c` |

PR #22 remains open at `285da5741a1ecdbb76dbe3f583dc9adbc3dc99b4`. A temporary merge with the combined code had one conflict in `desktop_speech_run.dart`. The tested resolution computes PR22's gap boundaries from the packed capture ranges before the PR25 provider dispatch. It passes those boundaries to local speech and preserves the OpenRouter route-revalidation checks. The resolved tree passed analysis and 21 tests. A Windows process-tree test was skipped on Linux.

## Calendar flow

In Meetings, open a follow-up, expand the source quotes or earlier versions, and select **Calendar draft**. The draft derives fields from the cited speaker turns. It supports explicit offset-qualified timestamps and fully dated UTC time ranges. Attendees require an explicit invitation list of email addresses. Relative dates, missing time zones, unresolved identities, and competing values need manual review. Corrections use the newly cited speech. The approved snapshot is scoped to the connected account and primary calendar.

| Synthetic check | Observed result |
| --- | --- |
| Proposal, agreement and correction | The same item retained its earlier quotes. The agreement supported December 1. The correction supplied December 2, 14:00–14:30 with +02:00 offsets, Asia/Beirut, and one explicit address. |
| Edit and authorization | The edited title reached the final review. Entering and cancelling that review left writes at zero. Create and invite made one write. |
| Lost response, retry and restart | The fixture recorded the event but returned a transport error. Review recovered the original event through its deterministic ID. Reopening the workspace kept the title and dismissal. An altered request using the same item ID was rejected. The original details reopened the event, with one create request total. |
| Role routing | The detector used the inherited route and the separately authorized override with its pinned upstream. A locked or disconnected override produced zero dispatches. Clearing the override restored inheritance. |
| Settings | The desktop navigation opened Chat provider, Connections, Transcription, Memory & notes, Integrations, and Advanced. |
| Chat | Desktop Send and the sourced presentation retain exact citation reopening and composer follow-up. The shared approval fixture exercises a Slack action with a chat-namespaced ID. The production chat catalog has no external action intent. |

The screenshots come from the normal Flutter `AgpApp` entry surface with synthetic finalized turns and controlled HTTP responses. Calendar OAuth used a local loopback callback. The event address, account and link are fixtures.

- [Prefilled draft from the correction](evidence/01-sourced-calendar-draft.png)
- [Final account, schedule, and invitation authorization](evidence/02-calendar-authorization.png)
- [Recovered event and reopened source history](evidence/03-calendar-confirmed.png)

## Native and live boundaries

PR24's [native softpipe capture replay](../capture/heads-up/evidence/native-softpipe-results.json) produced five durable updates from six scripted checks. Finalized-turn-to-write median was 3.06 s, with a 3.04–3.11 s range. Both native exits were clean. The transport was scripted ASR and model HTTP. PR26's [native catalog replay](../chat/evidence/native-results.json) exercised Desktop Send, evidence, bookmarks, and reopen with a scripted provider.

Reopening the seeded chart citation and immediately closing the application under default Xvfb software rendering reproduced SIGSEGV in 4 of 8 initial combined-build trials. A native fault probe located two observed fault addresses inside `libLLVM.so.21.1` on the PR26 build. The isolated answer presentation replay now defaults to Mesa softpipe, matching the heads-up replay. The combined packaged build before the chart-validation adjustment reopened the saved citation and exited cleanly in all three immediate-close trials under softpipe. Production renderer selection follows the desktop environment.

Local desktop analysis reported no issues. The focused run passed 55 tests across the heads-up detector, integration service, provider connections, answer presentations, speech, and synthesis. The combined checks used the build-volume SDK, pub cache, and isolated scratch under the shared build lock. GitHub Actions reported that the job did not start because of the account billing or spending limit. The combined Calendar and Settings verification used synthetic transports. Live invitations, Slack delivery, and microphone transcription remain unverified.

## Independent live Terra trials on the pinned component branches

| Pinned component | Live provider with synthetic input |
| --- | --- |
| PR #24 `ee4bd90` | Four detections passed with native low reasoning. The proposal produced no visible item. Agreement, correction and conflict retained one stable item, with 7 of 7 exact timed speaker quotes after reopening. Finalized-turn ingestion to SQLite took a median of 6.464 s, with a 5.519–8.862 s range (n=4). |
| PR #26 `d322f053` | Desktop Send completed in 11.529 s with four successful requests and a grounded 17/9 answer. Both revision-1 citations reopened. Terra returned the correct chart intent, and the host rejected the source sentence because its validator required the count clause at the start. PR26 omitted reasoning effort. The trial applied a test-only outgoing low setting. |

The first PR26 Send attempt failed after the harness reused a closed HTTP client. The corrected run stayed within the same trial ceiling. Across both pinned trials, there were 10 admitted attempts, 9 HTTP 200 responses, $0.540771 reserved, and approximately $0.013158 estimated from observed usage.

The combined branch accepts a bounded named-meeting lead-in such as “At this Saffron Lantern triage” before the exact count clause. The release still requires the literal value, metric, exact source revision, and unqualified original statement. The regression exercises Desktop Send, the 17/9 chart, exact citations, save/reopen, and fallback for an invented count. All five desktop presentation tests passed after this adjustment with scripted transport. A live rerun on the combined branch is pending.

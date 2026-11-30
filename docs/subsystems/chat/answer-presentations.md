# Desktop answer presentations

Desktop Send can show a sourced timeline, evidence table, or count chart alongside the original written answer. The assistant chooses an optional presentation when it helps answer the question. Try asking for an evidence table, a timeline of full dates, or a chart of a count that several meetings report in the same words.

Select an entry to open its cited revision, copy its excerpt, or draft a follow-up. Use the adjacent filter to search within the view. The filter and selection are local to the current view. A follow-up goes into the regular composer and runs when you press Send. Use Bookmark on a saved answer to find it again through the Bookmarks filter.

## Reading a sourced reply

The written answer appears above its optional interactive view. Expanding a chart or timeline entry places its source actions directly under that entry. In a new mixed reply, each evidence button sits with the personal preference or meeting records it supports. A meeting gap can appear alongside a verified preference. Older saved answers use their original text and source controls.

These screenshots show the Linux desktop app reopened on synthetic saved conversations, using scripted provider responses during fixture creation.

- [Mixed answer](evidence/sourced-thread/mixed-answer.png)
- [Original preference submission](evidence/sourced-thread/personal-original.png)
- [Original meeting transcript](evidence/sourced-thread/meeting-original.png)
- [Selected chart row and transcript](evidence/sourced-thread/chart-source.png)
- [Verified preference with a meeting gap](evidence/sourced-thread/meeting-gap.png)

## Integration contract

- `AssistantAgent.run(offerPresentation: true)` advertises the optional intent in the existing final claims request. The presentation arrives in the same model response as the claims.
- `AssistantAnswer.presentation` is a versioned `AnswerPresentation` with up to six rows. It uses distinct statement IDs accepted by the claim writer. The original passage must reopen under the same archive fence as the text answer. Timeline labels are literal full dates and sort by calendar date. Chart bars represent literal comparable counts with the same metric phrase and retain the original wording for inspection.
- `SavedTurn.presentation` restores the optional version 1 payload from the existing answer envelope. Old answers and invalid presentation payloads still show the written answer and available citations. Reopening a saved surface requires no provider call.
- `DesktopAnswerSurface` compiles this payload into the app's A2UI 1.0 catalog, using `a2ui_core` and `a2ui_flutter`. The three components expose host callbacks `onOpenSource`, `onCopy`, and `onFollowUp`. The app resolves citations and handles each callback locally. The assistant selects from these three view shapes and the host constructs the components and action handlers.
- `DesktopController.setTurnBookmarked` writes local chat metadata. Deletion removes the bookmark and its answer in the same chat transaction.

## Synthetic fixture replay

From `apps/agp`, with the pinned Linux build dependencies and E5 model available:

```sh
flutter test test/desktop_answer_presentation_test.dart
flutter build linux --release --target tool/native_answer_presentation.dart
dbus-run-session -- xvfb-run -a -s '-screen 0 1280x900x24 -nolisten tcp' \
  python3 tool/verify_desktop_answer_presentation.py \
  build/linux/x64/release/bundle/agp /path/to/evidence /path/to/new-workspace
```

The replay uses two invented transcripts and an in-process scripted HTTP adapter. The fixture exercises Desktop Send, source search, original passage reopening, final claims, the native Flutter catalog, bookmark persistence, and text fallback. It is an offline check of the adapter and host behavior.

## Linux review results

The x64 release replay used the real Desktop Send button and local SQLite workspace under Xvfb at 1280 × 900. The six sends used an in-process scripted provider with two synthetic transcripts. Timing starts when Send marks the controller busy and ends at the first frame after completion. The first send was cold.

| Send | Observed result | Time to frame | Provider requests |
| --- | --- | ---: | ---: |
| Timeline | Ordered 19 May before 22 May 2031, both scheduled dates | 3.43 s | 4 |
| Table | Two original statements with meeting labels | 1.39 s | 4 |
| Chart | Exact counts of 12 and 8 open tickets | 1.16 s | 4 |
| Follow-up | Selected excerpt reopened and cited by the new answer | 1.10 s | 4 |
| Invalid chart | Rejected the invented 80 and retained the original 8 and both citations in text | 1.20 s | 4 |
| Table repeat | Saved, bookmarked, and visible after reopening | 1.28 s | 4 |

Filter, selection, citation, copy, draft, bookmarking, and reopening each used zero provider requests. Sending the draft then ran the normal investigation. The numbers above are single observations of scripted transport and local work. [Raw timings and exact citation spans](evidence/native-results.json).

| Native view | Screenshot |
| --- | --- |
| Dated original statements | [Timeline](evidence/01-timeline.png) |
| Verbatim rows | [Evidence table](evidence/02-table.png) |
| Comparable counts | [Chart](evidence/03-chart.png) |
| Filtering and actions | [Selected entry](evidence/04-filter-selection.png) |
| Reopened original | [Exact citation](evidence/05-exact-citation.png) |
| Rejected presentation | [Text fallback](evidence/06-text-fallback.png) |
| Reopened workspace | [Saved bookmark](evidence/08-reopened.png) |
| Extracted production entry point, provider disconnected | [Reopened chart citation](evidence/09-production-reopen.png) |

![Native chart showing 12 open tickets at Triage Monday and 8 at Triage Thursday](evidence/03-chart.png)

The release archive passed SHA-256 verification. The extracted production entry point opened a saved surface and its exact citation with the provider disconnected. Two direct production smoke runs exited with SIGSEGV after closing the window in isolated X11. The same interaction exited normally under GDB. Both launches of the scripted release target exited cleanly.

Live provider selection quality and latency, large archives, and non-Linux desktop platforms remain unverified. The formatting gates already report changes on the base commit for the desktop app, agent, and chat packages.

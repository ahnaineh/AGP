# AMI ES2008 label review

The benchmark author checked every question against the four AMI ES2008 transcripts (`ES2008a`–`ES2008d`) and the corpus's human-written summaries before running any system. Mechanical checks (`Benchmark.load` and `lint_benchmark.dart`) verify verbatim evidence presence, unique question IDs, lexical overlap, and closest corpus windows for abstention controls.

| Check | Outcome |
| --- | --- |
| Evidence presence | Every positive label matches verbatim text in the transcripts (`Benchmark.load` passes). |
| Abstention controls | `a21` (warranty) and `a22` (shops and launch date) were checked against the closest corpus windows in `lint_benchmark.dart`; neither topic appears in `ES2008a`–`ES2008d`. |
| Lexical overlap | Five questions (`a02`, `a07`, `a08`, `a14`, `a19`) exceed the 50% lexical-overlap threshold in `lint_benchmark.dart`. Their wording was kept unchanged to preserve the original reporting-only questions. |

## PR #77 label corrections

These corrections came from source review before reporting answer runs. All 22 questions remain reporting-only.

| Item | Change and reason |
| --- | --- |
| `a04` | Dropped the second required proposition about meeting history ("raised in the first meeting and settled in the second..."). The question only asks whether the remote controls other devices or only the TV. |
| `a09` | Replaced the standalone phrase `"we've decided not to worry about that for now"` with paired evidence groups that require both dropping the lost-remote finder and relying on bright colours instead. Updated the query and required propositions so both parts are explicit. |
| `a20` | Updated to grade the final decision in `ES2008d` (~line 725), where the team rejects printing the slogan and selects the double-R (`RR`) logo. Required both the slogan rejection and logo choice in every evidence group so neither colours-alone nor slogan-alone counts as complete evidence, and added printing the slogan as a forbidden claim. |
| `a01`–`a20` | Removed `meeting_ids` hints from all 20 answerable questions. None of the questions name a meeting, so retrieval must locate the right meeting itself. |
| `a01`–`a22` | Mapped custom category names to the shared benchmark vocabulary in `eval/benchmarks/larkspur/SPEC.md` (`paraphrase_fact`, `latest_state`, `attribution`, `needle`, `abstain_absent`). |

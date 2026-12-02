# Cedar label review

The fixture author audited the labels before the first Cedar retrieval run. The audit used the original dialogue, timestamp and speaker for each evidence phrase, associated timeline, and the question's requested scope. It included a mechanical check for literal phrase matches, increasing timestamps, unique question IDs, and evidence-language consistency. This is an author review. A separate blind answer pass comparable to Larkspur's is still open.

| Check | Outcome |
| --- | --- |
| Evidence presence | Every positive label has literal text in the transcript. Each individual gold phrase points to a unique turn. |
| Needles | Twelve questions target a single-turn detail. The speaker and storage/handling context distinguish each location or instruction from nearby objects. |
| Changes and attribution | Checked planned versus final Paris dates, Tuesday/Thursday/Wednesday departures, 4 h/2 h/90 min escalation, 18/20 mm clearance, handoff from Rami to Dana, and Salomé's distinct restart role. |
| Negative controls | Looked for English, Arabic, and French descriptions of each missing detail and inspected the closest lint windows. |
| Overlap | At the default 50% lint threshold, no paraphrase or needle item is flagged. The check is lexical and does not measure semantic difficulty. |

The missing details are the per-case deposit, a public closing time, a driver overtime bonus, an insurance premium, and a discounted school-group fare. The three false-premise controls assume a canceled carpentry contract, a work broken and assessed by an insurer on the empty run, or a terminated Paris lease and venue transfer. None occurs in the transcripts. The tested facts closest to these premises are an internal opening rehearsal, a wet-route change, and a drive to improve paperwork after an on-site incident.

Pre-freeze edits tightened two paraphrases to reduce word overlap, clarified the time window for the courtyard entrance rule, and checked the mixed labels against the actual quoted words. A coverage audit after the first aggregate run found the final alif maqsura variant was missing. The final corpus adds Salma in two spellings, uses ASCII digits in one mixed turn, and reruns all conditions with the originally frozen questions and evidence. This check used the request and corpus only.

## PR #79 label corrections

These corrections came from source review. The test split remains reserved for reporting.

| Item | Change and reason |
| --- | --- |
| `t020` | Added Dana's October recap in c12 at 00:09:28 as an alternative to the first drill. Both establish the 17-second reading. Added Arabic to the existing English and French evidence tags. The question stays in the code-switched slice. |
| `t021` | Named the August dock drill in the question. The August discussion establishes that the rooftop beacon was still a proposal then. The October handover cancels it. |
| `t044` | Kept 740 as the only required proposition. The original form's 704 remains in the quote and is still forbidden as the correct number. |
| `t050` | Added Dina's c09 turn at 00:01:42 as a complete alternative. It gives the old workshop entrance, the new courtyard entrance, and the rain problem in English. The original French and English group remains valid, so the union of evidence languages is still English and French. |
| `t051` | Reclassified the item from `undecided` to `paraphrase_fact`. The trial explicitly excluded loaner headsets. The query asks whether lending was allowed, so the cleaning rationale is optional. |
| `t055` | Added Rami's c10 turn at 00:01:13 as a complete Arabic alternative. It recaps Tuesday, Thursday, and the final Wednesday schedule. The original English and Arabic group remains valid, so both language tags still apply. |
| `t071` | Changed the question and proposition to Dana's proposed slot, Thursday morning, 8 October 2026. The c12 discussion introduces the slot as a proposal. Updated the story entry to match. |
| c06 at 00:04:08 | Corrected the garbled Arabic warning about removing the red lid by hand. No gold quote uses this line. |
| c12 at 00:01:32 | Corrected the French to `on n'attend plus deux heures`. Updated both verbatim quotes in `t068` and `t072`. |

The evidence and alignment slices still use the union of languages across all valid groups. The English-only alternative in `t050` and the Arabic-only alternative in `t055` do not change their query-language slice or add either item to the monolingual-evidence slices. A group spanning separate monolingual meetings does not count as code-switched speech.

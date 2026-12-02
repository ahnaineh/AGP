# Larkspur label review

Independent check of the 110 Larkspur labels in `questions.json` at commit `5a355ad`.

**Method.** Phase 1: I answered every question blind, from the 22 transcripts only, using the query text alone ([blind_answers.json](blind_answers.json), committed before I opened any label). Phase 2: I compared each blind answer with its label's `required_propositions`, `forbidden_claims`, `expect_abstain`, `evidence` and `notes`. I also ran three mechanical checks:

- **Evidence phrases:** all exist verbatim in the transcripts. One phrase (t045, "signed by Dr. Ramesh Nair at CertiPulse Labs") occurs in two meetings, l20 and l22. That is harmless.
- **Needles:** each of the 10 needle answers occurs in exactly one meeting. Grep hits for "twelve-plus" in l16 and "January fifth" in l20 are unrelated text.
- **Abstention items:** the key terms of all 10 abstention items are absent: per-driver price, LumenMart PO size and price, Series A size and valuation, dimensions, Nadia's pay, colour split, recall, breach, strike, CinderSemi replacement.

**Result.** No label states a wrong fact. Two questions are ambiguous (t045, d029). Seven more need small edits: four where an evidence group lacks a phrase for a required value (d006, d019, t036, t045), and four "scope" cases where a required proposition asks for detail the question doesn't request (d006, t015, t016, t019). t034 has a minor timing inaccuracy in one proposition.

**Known corpus inconsistencies.** None of the listed ones changes a label:
- CinderSemi deposit timing (l02/l07/l16): no question asks it.
- Madrid flight: no question asks it.
- Warranty-card printer Porto vs Setúbal: no question asks it.
- Helion cold test 0 °C vs five degrees: t033 and d016 don't require the temperature.
- Sofia's l20 €9 air-freight slip: t025 correctly forbids it and relies on the l21 correction.

## Summary

Classification of each blind answer against its label.

### Overall
| | agree | label_wrong | label_incomplete | ambiguous | my_error | total |
|---|---|---|---|---|---|---|
| all | 108 | 0 | 0 | 2 | 0 | 110 |

### Per split
| | agree | label_wrong | label_incomplete | ambiguous | my_error | total |
|---|---|---|---|---|---|---|
| dev | 36 | 0 | 0 | 1 | 0 | 37 |
| test | 72 | 0 | 0 | 1 | 0 | 73 |

### Per category
| | agree | label_wrong | label_incomplete | ambiguous | my_error | total |
|---|---|---|---|---|---|---|
| paraphrase_fact | 16 | 0 | 0 | 0 | 0 | 16 |
| needle | 10 | 0 | 0 | 0 | 0 | 10 |
| latest_state | 14 | 0 | 0 | 0 | 0 | 14 |
| history | 10 | 0 | 0 | 0 | 0 | 10 |
| multi_meeting | 14 | 0 | 0 | 0 | 0 | 14 |
| attribution | 9 | 0 | 0 | 1 | 0 | 10 |
| temporal | 10 | 0 | 0 | 0 | 0 | 10 |
| aggregation | 7 | 0 | 0 | 1 | 0 | 8 |
| undecided | 8 | 0 | 0 | 0 | 0 | 8 |
| abstain_absent | 6 | 0 | 0 | 0 | 0 | 6 |
| abstain_false_premise | 4 | 0 | 0 | 0 | 0 | 4 |

## Non-agree questions

### t045 (test / attribution): ambiguous

**Question.** "Who is our lead compliance engineer at CertiPulse Labs in Dublin, and did a second engineer named Dr. Meyer approve our November re-test slot?"

**Label.** Dr. Ramesh Nair. There is no Dr. Meyer: the l14 mention is a transcription error for Nair.

**My blind answer.** Dr. Ramesh Nair. Read literally, l14 says a Dr. Meyer at CertiPulse approved the slot. I flagged it as possibly a slip for Nair (confidence: low).

**Why it is ambiguous.** "Dr. Meyer" appears exactly once in the corpus. Nothing in the transcripts says it is an error, and no one corrects it. The best support for the label's reading is a cue the label's evidence leaves out: two meetings earlier, Tiago says Nair will confirm the slot. From transcripts alone, "a Dr. Meyer approved it" and "that's a mis-transcription of Nair" are both defensible. The label's reading is the stronger one.

Quotes:
- l12 [00:16:59] Tiago: "...once Dr. Nair confirms the exact re-test chamber slot next week for Rev C plus Helion's four-day thermal spot check, get his addendum quote straight to Sofia..."
- l14 [00:02:27] Diogo: "Dr. Meyer over at CertiPulse in Dublin officially approved our formal re-test chamber slot for next week..."
- l16 [00:04:25] Ramesh: "...Rev C passed the formal radiated emissions scan with four point two dB of margin..."

Also, the transcripts never use the phrase "lead compliance engineer". Nair's role is inferred.

**Proposed fix.** Soften R2 so it doesn't require asserting an ASR error as fact, and add the l12 cue to the evidence.

```json
"required_propositions": [
  "Dr. Ramesh Nair is Larkspur's compliance engineer and main contact at CertiPulse Labs in Dublin.",
  "There is no evidence of a second engineer: 'Dr. Meyer' appears only once (l14, Diogo), for the re-test slot Tiago said Dr. Nair would confirm, so it is almost certainly a mis-transcription of Dr. Nair."
],
"evidence": [[
  "Dr. Ramesh Nair. On our signed scope with CertiPulse Labs here in Dublin",
  "once Dr. Nair confirms the exact re-test chamber slot next week",
  "Dr. Meyer over at CertiPulse in Dublin officially approved our formal re-test chamber slot",
  "signed by Dr. Ramesh Nair at CertiPulse Labs"
]]
```

Alternatively, reword the query to remove the literal-reading trap: "...and is the 'Dr. Meyer' mentioned in the November 5 staff meeting a different engineer?"

### d029 (dev / aggregation): ambiguous

**Question.** "Which hardware component suppliers did we drop or reject during Wren's development, and why?"

**Label.** Exactly three: VetroMold (draft angles), Koralia Cells (swelling at 55 °C) and Boreal Power (0 °C cold-discharge collapse, draft IEC 62133).

**My blind answer.** The same three, plus the two unnamed cheaper battery bidders rejected in favour of Helion because they only had draft certification reports. I also listed the local Dongguan mesh mills passed over for TeceMinho.

**Why it is ambiguous.** "Reject" plausibly covers the two unnamed battery bidders. The transcripts say they were rejected and why:
- l12 [00:03:52] Helena: "the exact reason Tiago and I picked Helion Battery over two slightly cheaper bidders is that Helion's five-thousand-milliamp-hour pack already holds accredited, active UN thirty-eight point three transport certification and EU IEC sixty-two one thirty-three safety certificates!"
- l16 [00:06:24] Helena: "I'm so glad we paid the slightly higher pack cost instead of gambling on those two cheaper vendors with draft reports."

The Dongguan mills are a weaker case. That was a sourcing option, not named suppliers:
- l02 [00:35:10] Tiago: "Turns out local mills couldn't match the acoustic transparency without using older fluorinated coatings..."

R0 ("Three hardware component suppliers were dropped/rejected") would penalise an answer that correctly adds the unnamed bidders.

**Proposed fix.** Make R0 non-exclusive and note the acceptable extras. Alternatively, reword the query to "Which named hardware suppliers did we drop...".

```json
"required_propositions": [
  "The named hardware suppliers dropped or rejected were VetroMold, Koralia Cells and Boreal Power:",
  "1. VetroMold (enclosures, l02): failed draft-angle tolerances on speaker grille ribs.",
  "2. Koralia Cells (batteries, l07): two 4,800 mAh packs swelled during 55°C thermal-chamber soak testing.",
  "3. Boreal Power (batteries, l12): failed 0°C cold-discharge testing due to severe voltage sag (and lacked final IEC 62133 certs)."
],
"notes": "... Also acceptable, not required: two unnamed cheaper battery bidders were passed over for Helion because they only had draft certification reports (l12 00:03:52, l16 00:06:24)."
```

## Evidence and scope fixes on agree questions

My blind answers match these labels. The edits fix evidence groups that don't contain the required value, or required propositions that go beyond what the question asks. A system that answers the question exactly would otherwise lose credit.

### d006 (dev / paraphrase_fact): evidence and scope

The question asks only for the distance. The evidence phrase stops before the answer, so "4.5 m" appears in no evidence phrase. R2 (the 4-mic, 64 dB SNR array) is not asked for.

- l13 [00:13:31] Bruno: "...reliable far-field voice pickup in a noisy room jumped from three point two meters all the way out to four point five meters!"

```json
"required_propositions": [
  "4.5 meters (4.5 m) reliably in a noisy room, improved from 3.2 meters after relocating the top-bezel ports."
],
"evidence": [[
  "jumped from three point two meters all the way out to four point five meters"
]],
"notes": "... (4-mic 64 dB SNR array is context, not required.)"
```

### d019 (dev / multi_meeting): evidence

R2 requires the Nov 14 certificate date and the 1,140 pre-order count, but the evidence group has no phrase for either. Its l16 phrase covers the fee cut only. Add:

- l20 [00:08:20] Marta: "Box one checked November fourteenth—both CE RED technical declaration and FCC Part fifteen B/C grants signed..."
- l20 [00:08:35] Rui: "Box two checked—one thousand one hundred and forty paid direct pre-orders in the bank as of this morning..."

```json
"evidence": [[
  "Box one: formal CE and FCC certificates are signed",
  "Box two: paid direct pre-orders on larkspuraudio.com exceed one thousand units",
  "Box one checked November fourteenth",
  "one thousand one hundred and forty paid direct pre-orders in the bank",
  "cut our assembly fee by one dollar sixty cents, bringing it down to thirteen dollars twenty cents",
  "Consider Tagus Ventures' board gate formally lifted today"
]]
```

Optional: the exact day pre-orders crossed 1,000 is not stated. l20 [00:03:24] has Inês saying they "blew past our thousand-unit milestone in under two weeks". R2's "reached 1,140 by December 9" is correct as written.

### t036 (test / multi_meeting): evidence (alternative group)

The label derives Nov 28 from sprint arithmetic (l04). l19 states the date outright, so add an alternative group:

- l19 [00:02:32] Martim: "...by the end of Sprint Nineteen—which was Friday, November twenty-eighth."

```json
"evidence": [
  [ ...existing group... ],
  ["by the end of next sprint",
   "by the end of Sprint Nineteen—which was Friday, November twenty-eighth",
   "merged the complete GATT queue rewrite on Thursday, November twenty-seventh",
   "Down from five point two percent all the way to zero point nine percent—0.9%"]
]
```

("by the end of next sprint" occurs only in l15, twice. The existing longer l15 phrase also works.)

### t015, t016, t019: scope

Each label requires a second proposition the question doesn't ask for. Move it to `notes` or soften it.

- **t015** asks "how many ... and how far off". R2 (fixture re-zeroed, units segregated) is not asked. Proposed: drop R2, or prefix it with "Optional context:" and move it to notes.
- **t016** asks "What specific unit ID". R2 (Pelican case, daily calibration) restates the question's own premise. Proposed: drop R2. The ID #DVT2-007 is the answer.
- **t019** asks the opening-order price. R2 (the €134 tier above 5,000 cumulative units) is not asked; the forbidden claim "€134 on the opening order" already guards the trap. Proposed: drop R2 and keep the forbidden claim.

### t034 (test / multi_meeting): wording

R1 says the squeeze to 39% at €219 (l11, Oct 21) came from "Helion battery switch ... silicone gasket". Both happened after l11: Helion was qualified Oct 27 (l12), the gasket on Nov 3 (l13). At l11 the stated drivers were dropping Koralia (BOM into the mid-nineties), Rev C shielding and thicker pulp packaging:

- l11 [00:11:37] Sofia: "...dropping Koralia Cells pushed our estimated BOM up into the mid-nineties, plus we're absorbing Diogo's Rev C shielding rework and thicker molded-pulp packaging after the drop-test crack. If we keep the standard retail price frozen at two hundred and nineteen euros, our DTC gross margin gets squeezed all the way down to thirty-nine percent..."

```json
"Hardware cost increases (replacing Koralia's battery, Rev C EMC shielding, thicker pulp packaging; later the Helion pack and silicone gasket, with BOM going from €89.50 to €96.80 by PVT) squeezed DTC gross margin from 44% (l03) to 39% at €219 (l11)."
```

## Observations that don't need changes

- Leadership misstatements the labels rely on are all in the transcripts:
  - Inês at l20 [00:03:24]: "our two-nineteen street price"
  - Inês at l11 [00:29:23]: "Android crashes are already down around two and a half percent"
  - Inês at l20 [00:18:39]: Android 0.4%
  - Inês at l20 [00:19:30]: "ten percent canary"
  - Inês at l14 [00:05:14]: "six-week reorder cycle"
  - Inês at l07 [00:01:46]: "about three dB over"
  - Inês at l20 [00:44:45]: "around twenty-eight thousand euros"
  - Sofia at l20 [00:14:36]: "roughly nine euros a unit"
  - Rui at l11 [00:07:56]: €134
  - Sofia at l20 [00:11:26]: 2,000 NordHuset units
- The in-meeting corrections the labels use all check out:
  - t005: 45 → 39 (l06)
  - t001: 6 → 5 weeks (l02)
  - t053: €134 → €138 (l11)
  - t023: €480 → €420 (l14)
  - t010: 735 g → 715 g (l12)
- My blind answers missed several of these misstatements but reached the same final values. No `my_error` classifications.

## Later label changes

- **d016 (dev), 2026-12-02.** The question asks for the suppliers in order and why the earlier ones were dropped. The third proposition also required Helion's zero-reject incoming QC result, and the first two carried pack capacities and Boreal's certificate status. None of these is asked for, and both baseline runs marked otherwise complete answers partial for leaving out "zero rejects". The propositions now require only the order and the drop reasons; the extra details moved to the notes. Found by automated review on PR #65. The 2026-12-02 baseline results were graded with the old label.
- **t003, t007, t063 (test), 2026-12-02.** Scope: the propositions required details the questions do not ask for (t003: the rework outcome; t007: the pairing method; t063: the reasons and the box contents). Moved to the notes. Found by automated review on PR #65 while reading the baseline's judgements for label errors (the only permitted use of test results).
- **t045 (test), 2026-12-02.** The blind review had marked it ambiguous, but the label still required calling "Dr. Meyer" a mis-transcription, which no transcript states. It now accepts either that reading or saying the records do not establish who Dr. Meyer is; asserting Meyer is a second engineer stays forbidden.

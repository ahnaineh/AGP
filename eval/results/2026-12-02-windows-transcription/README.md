# Windows recording and Arabic–English transcription pilot, 2026-12-02

Manual pilot of Windows recording and Arabic–English transcription using the PR #64 branch
(`feat/windows-capture`, Desktop validation run #312, artifact `agp-windows-x64`) before
PR #64 merged into `main` as commit `019bb05`. Tested on a Windows 11 x64 laptop with live
cloud transcription by Aseel Mousa, with AI assistance for driving the app and writing up
results.

**Scope.** This is a one-speaker pilot with a different recording per configuration, so it
does not support choosing a default provider. Some misses in the tables below come from
passage splitting rather than transcription itself (for example, numbers split across two
passages, or an Arabic negation separated from its verb).

**Summary.** Windows recording works and survives a network cut. English transcription is
accurate. Mixed Arabic–English speech is not reliable: depending on the provider and
language setting, whole phrases in one language are dropped or garbled **without any warning**,
and numbers and verb tenses can change. Separately, AGP splits transcript passages mid-sentence,
which breaks exact search and can separate a negation from its verb.

## Setup

| Item | Value |
| --- | --- |
| Build | PR #64 branch (`feat/windows-capture`, run #312, `agp-windows-x64`), tested before merge into `main` as `019bb05` (`main` build `554876b` used for W1) |
| Machine | Windows 11 x64 laptop |
| Microphone route | Microphone Array (Intel Smart Sound Technology for Digital Microphones), default |
| System audio route | Speaker (Realtek Audio), default, stereo |
| Providers | Deepgram Nova-3 (free signup credit); Speechmatics Enhanced (free tier) |
| Speaker | One person (the tester), reading prepared scripts in a normal room |

API keys were entered as session-only keys (not saved to the keyring) and are not in this report.

## 1. Windows capture and app behaviour

| # | Check | Expected | Actual | Result |
| --- | --- | --- | --- | --- |
| W1 | Transcription settings on the `main` build | Usable on Windows | Settings → Transcription shows "Transcription requires a Linux recording workspace" | Expected for `main`; PR #64 needed |
| W2 | Audio routes list the default devices by name | Both listed | Microphone Array and Speaker (Realtek) listed and saved | Pass |
| W3 | Record ~1 min, check Saved media | Mic mono + system stereo WAVs, similar length | 4 WAVs, 30 s segments; mic 53.58 s (mono), system 54.04 s (stereo) | Pass |
| W4 | Open AGP while another AGP instance holds the workspace | Clear, non-destructive error | "Workspace unavailable… Existing data was not reset." | Pass |
| W5 | Launch AGP again while it is already open | Bring existing window forward | A second window opens showing "Workspace unavailable" | Usability issue |
| W6 | Record button | Start capture, ideally with clear state | Starts recording immediately once routes are saved (no confirmation) | Note |
| W7 | Meeting date display | Local time zone (Asia/Beirut) | Shown as UTC | Note |
| W8 | Live interim text on Windows | Visible while speaking | No live text seen in the window during recording | Gap (Linux shows it in the tray/overlay; Windows has none) |
| W9 | Cloud upload consent | Ask before sending audio | "Send saved audio to Deepgram/Speechmatics?" shown before each upload; live mode asks once per session | Pass |
| W10 | Changing the transcription provider | Keep chosen language | Language resets to English | Note |

Not tested: USB device unplug, microphone privacy block, Teams/Zoom meeting offer,
local Faster Whisper engine (no local model install on this laptop).

## 2. Live transcription with a network cut (Deepgram, English)

Steps: enable "Live · automatically this session", start recording, speak, turn Wi‑Fi off
for about 10 s, turn it back on, speak, stop.

| Expected (docs) | Actual | Result |
| --- | --- | --- |
| Local recording keeps running | 10 WAVs saved, "0 recorded discontinuities" | Pass |
| Interrupted live transcript stays out of the archive | Meeting shows "Transcription needs retry"; no partial passages saved | Pass |
| Saved-audio run can recover | "Retry transcription" sent the saved WAVs and saved the transcript | Pass |

## 3. Transcript passages and search

English script (read once, Deepgram, English):

> "...We agreed to spend twelve hundred and fifty dollars on the cloud servers, not two thousand..."

Transcribed text was accurate apart from four small errors
(`Okay`→`K.`, `servers`→`service`, `thousand`→`thousands`, `Aseel`→`Asil`), but the passage
boundary fell inside the number:

| Passage | Text |
| --- | --- |
| 9.68–21.29 s | "...We agreed to spend twelve hundred and" |
| 21.29–33.04 s | "fifty dollars on the cloud service, not two thousands..." |

| Search in "Find exact words across transcripts" | Matches |
| --- | --- |
| `fifty dollars` | 1 |
| `twelve hundred and fifty` | **0** |

The same split appeared later between an Arabic negation and its verb (section 4). Passages
appear to be cut by time window, not at sentence boundaries.

## 4. Arabic–English code-switching pilot

Ten prepared sentences (4 Arabic, 3 English, 3 mixed), each carrying one fact that must
survive. The same speaker read them once per configuration, as a separate recording each
time, so the audio differs between runs and cannot establish a default provider. A sentence
scores ✅ if its key fact is intact, ⚠️ if present but damaged, ❌ if lost or its meaning
changed. Some ⚠️ rows come from mid-sentence passage splitting rather than transcription
errors (for example, M2 kept the right numbers but split the sentence across two passages,
and A4 and M3 split a negation from its verb).

| # | Sentence | Key fact |
| --- | --- | --- |
| A1 | الاجتماع الجاي يوم التلاتا الساعة أربعة. | Tuesday, 4 o'clock |
| A2 | الميزانية صارت ألفين وخمسمية دولار. | 2,500 dollars |
| A3 | رامي رح يبعت العقد بكرا الصبح. | Rami, will send (future), tomorrow morning |
| A4 | ما وافقنا على السعر الجديد. | Negation: we did not agree |
| E1 | The client wants the demo on March fifteenth. | March 15 |
| E2 | We will hire two developers next month. | two, next month |
| E3 | Maya already finished the design files. | Maya, already finished |
| M1 | خلّينا نعمل الـ deadline يوم الجمعة، and we send the invoice on Monday. | Friday + Monday |
| M2 | The budget is ألف دولار بس، مش ألفين. | 1,000 not 2,000 |
| M3 | علي رح يخلّص الـ report، بس ما رح يبعته قبل الـ meeting. | will finish (future) + will not send (negation) |

| # | Deepgram Nova-3 · Arabic + English | Deepgram Nova-3 · Multilingual | Speechmatics Enhanced · Arabic + English |
| --- | --- | --- | --- |
| A1 | ⚠️ "Tuesday" became "3" | ✅ | ✅ |
| A2 | ✅ 2500 | ✅ 2500 | ✅ 2500 |
| A3 | ✅ | ❌ "tomorrow" became "the day after tomorrow" | ✅ |
| A4 | ✅ | ⚠️ "ما" and "وافقنا…" in separate passages | ✅ |
| E1 | ❌ sentence missing | ⚠️ "wants" became "wins"; date correct | ✅ "March 15th" |
| E2 | ✅ | ✅ | ✅ |
| E3 | ✅ | ✅ | ✅ |
| M1 | ✅ | ✅ | ✅ |
| M2 | ⚠️ numbers correct, sentence split across two passages | ✅ | ❌ "1000" became "100" |
| M3 | ✅ (English words written in Arabic script) | ⚠️ negation in a separate passage | ✅ (final word "meeting" dropped) |
| **Key facts intact** | **7 / 10** | **6 / 10** | **9 / 10** |

### Earlier free-form attempts

Before the scripted comparison, three mixed sentences were read with Deepgram Nova-3:

- **Language = English:** the Arabic parts were dropped entirely, including the budget figure;
  only the English remained ("So the meeting is tomorrow at three, and Ali will send the report.").
- **Language = Arabic + English:** in one attempt a full English sentence was dropped; in another,
  the Arabic phrase "رجع النت، والميزانية ألف دولار" became "LeChannet will mean January elf dollar."
- In two attempts "علي يخلّص" (Ali will finish) was transcribed as "خلص" (finished), changing the tense.

In every case the app showed no warning that speech had produced no text or uncertain text.

## Findings

1. **Silent loss in mixed-language speech.** Whole phrases in one language can disappear or be
   replaced by unrelated words, and the user is not told. For Lebanese users who mix Arabic and
   English, the assistant can then answer confidently from an incomplete transcript.
2. **Meaning-changing errors.** Numbers (1000→100), dates (tomorrow→day after tomorrow) and
   verb tense (will finish→finished) changed in some runs.
3. **Mid-sentence passage splits.** Splits break exact-phrase search and can put a negation and
   its verb in different passages; a passage read alone then says the opposite.
4. **Defaults favour English.** The language defaults to English and resets to English when the
   provider changes.
5. **Windows capture and network recovery work as documented.**

## Observations and follow-up ideas

| Area | Observation | Detail from this pilot |
| --- | --- | --- |
| Language setting & providers | Keep the chosen language when switching providers; run a controlled same-audio test before choosing a default provider | Language resets to English on provider switch; this pilot used separate recordings per configuration (9/10 vs 7/10 and 6/10) |
| Passage boundaries | Cutting passages at sentence or speaker-turn boundaries would avoid mid-sentence splits | Avoids broken exact-phrase searches (numbers split across passages) and separated negations |
| Silent-loss visibility | Warning when speech produces no text, or marking low-confidence words, would surface silent drops | Mixed-language drops happened without any warning |
| Audio verification | Playing the original audio for a cited passage would let users verify critical facts | Helps catch changed numbers, dates, and verb tenses |
| Windows live view | Showing live interim text in the Windows window would match Linux | Windows showed no live text while recording |
| Single-instance launch | Focusing the existing window on a second launch would avoid a confusing error | Second launch opened a "Workspace unavailable" window |

To evaluate fixes cleanly, re-run the same ten sentences on shared recordings and compare the counts above.

## Limitations

One speaker, one laptop microphone, ten short read sentences, one recording per
configuration. Each configuration used a new recording, so audio differs between runs and
this pilot does not support choosing a default provider. Some misses reflect passage
splitting rather than transcription accuracy. In one early attempt the speaker read the
script differently; that run was repeated and only the repeat is reported. These are pilot
observations to surface failure modes and motivate fixes, not a formal accuracy measurement.

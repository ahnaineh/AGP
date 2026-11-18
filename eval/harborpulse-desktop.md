# HarborPulse desktop passage replay

This replay exercised the PR 14 merge, `fbd7a9b5db4ba70a3819ba13d16fe1deac0d41e9`, with Flutter 3.47.6 and Dart 3.13.5 on Linux. It imported 15 meeting originals with their recorded UTC times using `DesktopController.importTranscript`. Each original contained that meeting’s full dialogue in its original order, with the envelope metadata stored separately. Every question used the complete archive. The script passed each question verbatim to `DesktopController.ask`, delegated once, searched for up to five passages, and expanded around the first hit once. The OpenAI adapter received an in-process HTTP mock. The mock handled 1,209 requests. There were zero live provider requests.

## Locator results

All 244 desktop runs completed. These included 110 original questions, 110 questions with one adjacent-letter transposition, and 24 identifier probes. All 220 question searches returned hits and none reported a limited scan. The five unanswerable questions also returned hits in both variants.

Coverage counts below use the 105 answerable questions per variant. A meeting and speaker pair receives credit when a delivered window includes a complete dialogue line by that speaker in that meeting.

| Windows | Any listed meeting, original / typo | All listed meetings, original / typo | All listed meeting and speaker pairs, original / typo |
| --- | --- | --- | --- |
| Top 1 | 54 / 51 | 44 / 40 | 40 / 36 |
| Top 3 | 87 / 84 | 75 / 72 | 69 / 66 |
| Top 5 | 95 / 94 | 84 / 83 | 77 / 75 |
| Top 5 plus first-hit expansion | 95 / 94 | 84 / 83 | 81 / 79 |

- At top five, 74 pairs retained complete meeting and speaker coverage. Q029, Q036, and Q037 lost it, Q090 gained it, and 27 had incomplete coverage in both variants. At least one window had the runtime fuzzy flag in 63 original and 102 typo searches. The flag can reflect a fuzzy match to any query term.
- The chronology subset uses 49 original questions selected by time and event-status wording. Of its 47 answerable questions, top-five plus expansion delivered all listed meeting and speaker pairs for 37 originals and 38 typos. The exact `negative` key category contains 18 questions, with the same coverage for 14 originals and 12 typos. Some chronology questions are also in the negative or unanswerable groups.
- Each of 12 exact identifier probes found the full literal at rank one. None of 12 absent controls returned its full literal. The absent `HP-103-R` returned five windows that contained `HP-103`. The merged tokenizer treats the numeric stem and trailing letter as separate terms. The scorer checks full identifiers against the original source boundaries, including when a window ends in the middle of an identifier.

## Evidence review

The mock released a fixed transport receipt citing the first located source, or an empty response on zero hits. Saved citation checks establish reference eligibility through the desktop path. Answer correctness requires separate claim-level review. The script produced no semantic answers to grade.

A spot check of the returned original-question windows illustrates what the locator counts can miss. Line spans refer to the transcript attachment.

| Case | Observed evidence |
| --- | --- |
| Q009 and Q010 | Q009 rank one includes Elena’s filing time and MUN-447, together with the receipt’s filing-only restriction (lines 264–269). Filing and access require separate conclusions. |
| Q022 and Q023 | Q022 rank four includes the November 6 deferral. Q023 ranks the later approval meeting first. An unqualified approval would collapse two distinct dates. |
| Q047 | Rank one carries John’s promise. Rank two contains John’s missed action and Omar’s November 27 notice (lines 463–468). |
| Q065 | The five hits and expansion omit the January 20 meeting. The leading hit shows HP-104 as a spare at an earlier checkpoint (lines 855–860). |
| Q072 | The expansion contains the statement that East Pier had no installed sensor and the clamp method was rejected (lines 801–817). The returned windows still miss one key-listed meeting. |
| Q094 | Rank one includes the January 15 event, start and end times, and attendance (lines 924–927). |
| Q105 and Q109 | Q105 has hardware hits with no established radio chip model. Q109 has earlier status and January 20 planning discussion, with no later observed outcome. Both call for an explicit unknown in a semantic answer. |
| Q110 | The five windows and expansion cover only two of four listed meetings. The result leaves gaps in the sequence of missed and reassigned actions. |

## Reproduce

Run from the repository root. Python 3.10+, Flutter with Dart 3.13.5, dependencies in the local package cache, and Linux system SQLite were used. Exporting production code from the merge commit allows the baseline to stay reproducible while integration edits proceed.

```bash
root=$PWD
transcript=(~/.t3/userdata/attachments/*021ca47d*)
key=(~/.t3/userdata/attachments/*78d40b00*)
mkdir -p "$root/eval/runs"
run=$(mktemp -d "$root/eval/runs/desktop-replay.XXXXXX")
snapshot=$(mktemp -d)
rev=fbd7a9b5db4ba70a3819ba13d16fe1deac0d41e9

python3 eval/harborpulse_desktop.py prepare --transcript "${transcript[0]}" \
  --key "${key[0]}" --output "$run/packet.json"

git archive "$rev" apps/agp packages | tar -x -C "$snapshot"
mkdir -p "$snapshot/eval/desktop_passage"
cp eval/desktop_passage/{pubspec.yaml,pubspec.lock,analysis_options.yaml} \
  "$snapshot/eval/desktop_passage/"
cp -R eval/desktop_passage/test "$snapshot/eval/desktop_passage/"
(
  cd "$snapshot/eval/desktop_passage"
  flutter pub get --offline --enforce-lockfile &&
    HARBORPULSE_PACKET="$run/packet.json" HARBORPULSE_TRACE="$run/trace.json" \
    flutter test --no-pub --reporter expanded
)

python3 eval/harborpulse_desktop.py score --transcript "${transcript[0]}" \
  --key "${key[0]}" --trace "$run/trace.json" --output "$run/report.json"
python3 -m unittest discover -s eval -p 'test_harborpulse*.py' -v
```

The packet contains source bodies and query text. The trace binds to the exact packet SHA-256 and captures returned windows, request tool menus, and saved receipt. The scorer revalidates UTF-16 offsets against the imported original and joins key categories and evidence locators after replay. Mutating key categories, answer prose, or evidence markers leaves the packet byte-identical. The report records fixture, packet, and trace digests, per-case offsets, failure codes, and paired outcomes. Two executions produced byte-identical traces. Keep raw artifacts under the ignored runs directory.

## Integrated route comparison

Use the frozen PR 14 replay as an external control. Compare four separately initialized stores using a single pinned integrated revision and the same packet, original bodies, timestamps, script and request budgets.

| Route cell | Synthesized pages at question time | Source embedding generation at question time |
| --- | --- | --- |
| P0 E0 | No pages | No active generation |
| P1 E0 | Same fixed set of committed pages as P1 E1 | No active generation |
| P0 E1 | No pages | Same complete active generation as P1 E1 |
| P1 E1 | Same fixed set of committed pages as P1 E0 | Same complete active generation as P0 E1 |

- Build pages from transcript originals before the replay using the current synthesis and commit path. The builder receives no questions, key material, or retrieval results. Freeze the page and evidence-revision manifest and verify the same pages in both P1 stores. Generated page prose counts as a lead. Credit primary locator or citation coverage only for original spans the route actually delivered.
- Use one declared local encoder, profile, chunker, and generation for E1, with complete current-source coverage verified before replay. Record the artifact and manifest identities. A deterministic fixture encoder can verify tool routing if labeled separately. Evaluate retrieval quality with a real, fixed local encoder. E0 records no active generation, zero encoder dispatches, and the lexical fallback when the integrated route exposes it. Report an unavailable tool separately from an available tool returning no results.
- Replay each cell with the same query order and isolated question context. Freeze the controller policy for page lookup, ranked source leads, bounded passage search and expansion before examining scores. Keep the maximum delivered windows and context budget the same, and log actual windows, UTF-16 characters, tool calls, encoder calls, truncation, and stopped runs. Report direct passage results and page or embedding lead results separately, then measure the combined original evidence delivered within the budget.
- Calculate paired deltas for P1 E0 versus P0 E0, P0 E1 versus P0 E0, P1 E1 versus each single-feature cell, and the integrated P0 E0 versus the frozen baseline. Keep original and typo variants paired. Include the exact-identifier controls and chronology, negative, and unanswerable slices. For a historical checkpoint experiment, build both pages and embeddings from the same prefix of visible originals and exclude later sources from all four cells.
- If a fixed offline answer model is available, freeze its model, prompt, and generation settings across cells. Blind the reviewer to route and grade claim correctness, necessary fact coverage, ownership and dates, proposal versus approval versus completion, unsupported assertions, and abstention. Check whether each material claim is entailed by the original cited span. Record failed, missing, and partially correct answers separately. Publish locator and semantic metrics with their own denominators. The current scripted baseline provides locator comparisons only.

This run covers the merged PR 14 control. The four integrated cells are a comparison protocol awaiting an integrated replay.

On the integration branch, passage tokenization retains trailing hyphenated or underscored identifier segments. Replaying the same 244 cases with the expanded tool menu and the same scripted passage route returned all 12 present identifiers at rank one and zero hits for all 12 absent controls, including HP-103-R. This verifies identifier retrieval; it does not measure autonomous routing or answer quality.

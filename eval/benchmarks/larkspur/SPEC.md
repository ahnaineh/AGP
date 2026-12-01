# Larkspur benchmark: specification

A harder, held-out benchmark for the AGP meeting-memory assistant. The
existing `qamar-pilot` benchmarks are saturated (0.97–1.00 live), so they can
no longer tell two designs apart. Larkspur must be hard enough that a strong
system scores well below 1.0, and built so that no part of the system can be
tuned to its wording.

Everything here is fictional. Do not reuse names, products or events from
`qamar-pilot` or from any real company.

## The setting

**Larkspur Audio** is a 40-person hardware startup in Lisbon making its first
product: **Wren**, a battery-powered smart speaker. The corpus covers about
four months (2025-09-01 to 2025-12-19) of internal meetings while Wren moves
from engineering validation to its first retail shipment.

Workstreams, each with recurring meetings:
1. **Hardware and supply chain**: enclosure, battery, speaker driver, the
   contract manufacturer, component suppliers, certification (CE, FCC).
2. **Firmware and app**: wake word, Wi-Fi pairing, over-the-air updates, the
   companion app, a crash-rate problem.
3. **Go-to-market**: price, retail partners, launch date, marketing, a
   pre-order campaign, customer-support setup.
4. Plus leadership meetings (weekly staff, two board-prep meetings) where all
   three workstreams are summarised, sometimes inaccurately.

## People

About 12 recurring people, plus 4 to 6 who appear once or twice (a supplier
rep, a retail buyer, a certification lab contact, an investor, a candidate).
Required traps:
- Two people with similar first names (for example **Marta** and **Martim**)
  on different teams.
- One person leaves mid-way and their responsibilities move to someone else.
- One external person whose name the transcript gets wrong once (an ASR
  error, such as "Mr. Okafor" transcribed as "Mr. O'Connor").
- Roles must be inferable from what people say, not from a cast list.

## What makes it hard (required ingredients)

Every item below must appear several times across the corpus. The fact ids
in the story file (see below) must make each instance traceable.

1. **Paraphrase gap.** Facts are said the way people talk ("we'd be eating
   about eleven percent on every unit"), never in the wording a question
   would use ("What is the margin hit?"). Numbers are mostly spoken ("two
   hundred and nineteen euros"), sometimes written ("€219").
2. **Decisions that change.** At least 8 facts change two or more times
   (price, launch date, battery supplier, retail partner list, OTA rollout
   percentage, ...). Some changes are explicit ("we're moving launch to..."),
   some implicit (a later meeting simply uses a new number).
3. **Corrections.** A fact stated wrongly and corrected later in the same
   meeting or in a later meeting ("sorry, that was six weeks, not eight").
4. **Needles.** At least 10 facts said once, in passing, deep in a long
   meeting, surrounded by unrelated talk.
5. **Near-duplicates.** Numbers and names that look alike but belong to
   different things: lead times for different parts, two prices (retail vs
   wholesale), two dates (pre-order opens vs ships), two crash rates (iOS vs
   Android), two suppliers with similar names.
6. **Proposals that never land.** At least 6 ideas proposed and discussed but
   never decided, or explicitly dropped. Questions about their "final
   decision" must be answered with "it wasn't decided" or "it was dropped".
7. **Leadership summaries that are slightly wrong.** In the staff or board-prep
   meetings someone misstates a workstream fact, and the workstream meeting has
   the truth. Gold answers follow the more authoritative and more recent
   statement. Decide which in the story file.
8. **Cross-meeting chains.** At least 10 answers that need two or three
   meetings together ("Did the battery change affect the certification
   timeline?").
9. **Who said what.** Attribution matters: objections, commitments, and
   who owns an action item, including items that are handed over.
10. **Time.** Relative dates ("end of next sprint", "the Tuesday after the
    trade show") whose absolute date follows from the meeting date. Some
    questions about when in a meeting something was said.
11. **Realistic speech.** Disfluencies, interruptions, people talking past
    each other, small talk, jokes, off-topic tangents, occasional ASR errors.
    Not every turn is informative. About 60–70% of each long meeting is
    discussion no question will ask about.

## Corpus shape

- 20 to 24 meetings. Mix of long meetings (45–60 min, 35–55k characters),
  medium (20–30 min, 15–25k) and short standups (5–10 min, 4–8k). Total
  roughly 500–700k characters.
- File format exactly as `eval/README.md` describes: `id`, `title`,
  `started_at` (ISO UTC), `timezone: Europe/Lisbon`, `---`, then lines like
  `[00:12:31] Marta: text`. Timestamps strictly increasing within a meeting.
- Meeting ids: `l01` ... `l24`, in chronological order; files
  `meetings/l01-<slug>.txt`.

## Questions

About 120 questions: 40 `dev`, 80 `test`. Each category split about 1:2
between dev and test.

| Category | Count | What it tests |
|---|---|---|
| `paraphrase_fact` | 16 | One fact, asked with almost no shared words |
| `needle` | 10 | A fact said once in passing |
| `latest_state` | 14 | Current value of a fact that changed |
| `history` | 10 | How or how many times something changed, in order |
| `multi_meeting` | 14 | Needs two or three meetings |
| `attribution` | 10 | Who said, objected, committed or owns |
| `temporal` | 10 | Relative-date resolution, when in a meeting, what happened before or after X |
| `aggregation` | 8 | Lists or counts across the corpus ("which suppliers did we drop?") |
| `undecided` | 8 | Proposals that never landed; the answer is that no decision was made |
| `abstain_absent` | 6 | Plausible, on-topic, but the records do not say |
| `abstain_false_premise` | 4 | The question assumes something that never happened |

Rules for questions:
- Write each question from the story file, the way a team member would ask it a
  week later. Do not copy transcript wording.
- `required_propositions`: atomic, checkable statements. 1–4 per question.
- `forbidden_claims`: the tempting wrong answers (a stale value, the
  near-duplicate number, the misstated leadership summary). Required for
  `latest_state`, `history`, near-duplicate and leadership-summary questions.
- `evidence`: groups of short verbatim phrases (5–15 words) copied exactly
  from the transcripts. A group must contain every phrase needed for the
  answer (one per meeting for multi-meeting questions). Give alternative
  groups when the answer is stated in more than one place.
- `meeting_ids`: only when the question itself names a meeting ("in the
  October board prep..."); otherwise omit, so the system must search.
- Abstention questions: `expect_abstain: true`, empty `evidence`, and the
  answer must truly be absent. Check every likely wording in the transcripts.
- Each question also carries `fact_ids` (story-file fact ids it depends on). The loader
  accepts this field and rejects any other unknown one.

## Files

```
eval/benchmarks/larkspur/
  SPEC.md            this file
  story.json         the story: people, facts with full timelines, meeting plan
  meetings/l01-....txt
  questions.json     {id, description, questions: [...]}
  README.md          how it was built, validation results, known issues
```

`story.json` shape:

```json
{
  "people": [{"name": "...", "role": "...", "team": "...", "notes": "..."}],
  "facts": [
    {"id": "F01", "topic": "retail price",
     "timeline": [
       {"meeting": "l03", "value": "€199", "how": "proposed by ...", "kind": "proposed|decided|changed|corrected|misstated|dropped|mentioned"}
     ],
     "final": "€219 (decided l17)", "traps": ["wholesale price €131 is a near-duplicate"]}
  ],
  "meetings": [
    {"id": "l01", "title": "...", "started_at": "2025-09-02T08:30:00Z",
     "length": "long|medium|short", "attendees": ["..."],
     "beats": [{"fact": "F01", "what": "Rui proposes €199, Marta objects ..."}],
     "filler": ["office move logistics", "a joke about the coffee machine", "..."]}
  ]
}
```

## Validation (done after authoring, before any system runs on it)

1. `Benchmark.load` passes: every gold phrase is in a transcript.
2. Lexical-overlap report: for `paraphrase_fact` and `needle`, the query
   shares few content words with its evidence. Rewrite outliers.
3. Abstention check: search the transcripts for the key terms of every
   abstention question.
4. Oracle check: a strong model is given the relevant meetings (from the story file) in full
   and answers each question. Disagreements with the labels are reviewed and
   either the label or the transcript is fixed.

## Hold-out rule

The `test` split is for reporting only. Nobody tunes prompts, retrieval or
chunking by looking at test questions or test failures. Look at test failures
only to find label errors, and record every label change in README.md with
its reason.

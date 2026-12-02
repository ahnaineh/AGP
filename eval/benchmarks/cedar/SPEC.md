# Cedar

Cedar tests how AGP finds original evidence and answers questions across English, Lebanese Arabic, and French. The meetings and people are fictional.

Nacre Loom is a 31-person Beirut company working with a Paris partner office to tour an exhibition of paper sculpture. From 14 July to 6 October 2026, the teams design reusable transport cases, rehearse custody handovers, work through a loading incident, update visitor access, and set an opening date. The [story file](story.json) tracks speakers, source timestamps, and which decisions replace earlier ones.

## Corpus

| Conversation | Meetings | Language |
| --- | --- | --- |
| Dispatch design, custody workshop, visitor rehearsal | c01, c05, c09 | English |
| Fabrication, courtyard access, route operations | c02, c06, c10 | Lebanese Arabic with formal Arabic readouts |
| Venue layout, image rights, installation approval | c03, c07, c11 | French |
| Dock drill, incident review, final handover | c04, c08, c12 | Arabic, English, and French within turns and sentences |

The twelve transcripts use the shared AGP meeting format. Nine shorter calls run about 10–12 minutes and three workshops run 31–34 minutes. Meeting length comes from the timestamped dialogue, including setup, interruptions, and unrelated work. The corpus is about 89,000 transcript characters including timestamps and speaker names.

The transcripts carry spelling variation that a recorder might introduce. For example, vibration is written as `الاهتزاز` and `الإهتزاز`, the cradle as `الحاضنة` and `الحاضنه`, and the Arjawan card as `أُرجوان` and `ارجوان`. Salma is rendered as `سلمى` and `سلمي`. Arabic-Indic and ASCII digits both appear, and words carry attached definite articles and conjunctions. Rami appears as رامي in Arabic turns and Salomé as سالومي or Salomé. A few informal turns use Arabizi. Names, narrow date gaps, and similar numbers can confuse retrieval even when the question and evidence share a language.

## Questions and labels

[questions.json](questions.json) contains 108 questions across all 11 Larkspur categories. There are 36 development questions and 72 test questions. Eight are abstention controls, including six in test.

Each answerable question has one or more groups of verbatim evidence. One complete group is sufficient. Groups can require several spans within or across meetings. Required propositions specify what a correct answer must establish. Forbidden claims identify plausible mistakes such as obsolete dates, transposed seal numbers, or confused custody roles. Relative dates use the date and timezone in the transcript header. The benchmark labels use English for grading regardless of the query language.

The language of the question is `query_language`. The union of languages in the labeled evidence is `evidence_languages`, which is empty for abstention controls. Where at least one gold passage itself switches languages, `code_switched_evidence` is true. Questions that join monolingual passages from different languages can have multiple evidence language tags without switched speech.

| Evaluation slice | Test n |
| --- | ---: |
| English / Arabic / French query | 23 / 23 / 20 |
| English / Arabic / French monolingual evidence | 16 / 15 / 15 |
| Same-language query and monolingual evidence | 16 |
| Cross-lingual query and monolingual evidence | 30 |
| Switched speech in evidence | 17 |
| Any answerable test question | 66 |

The query slices include switched evidence. Three questions combine monolingual evidence in different languages and count in the overall and query totals. The evidence-language and alignment slices use monolingual gold so their interpretation stays consistent.

Lexical overlap, chronological corrections, answerability, and spelling variation were checked before the first Cedar retrieval run. See the [label review](review/label_review.md).

## Held-out use

Use `dev` for development and `test` for reporting. Inspect test failures only to identify label errors. Record any corrected label and its reason in the review note. Keep Cedar terminology, phrasing, translations, and spelling forms out of product heuristics or dictionaries. The checked-in labels support later answer evaluation, including abstention.

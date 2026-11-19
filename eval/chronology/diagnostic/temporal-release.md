# Temporal answer release

The [frozen diagnostic](README.md) isolated a failure after retrieval. The
Loom approval packet had exact, eligible originals, yet both historical
writers released a completion, an invented year and two unsupported schedule
changes. The later [65bd84f report](../run-65bd84f.md) also recorded a completion
claim released from plans and pending approval. This change addresses what the
bounded assistant can release from its delivered passages.

## Release contract

The bounded assistant accepts a temporal reply in place of ordinary
`text` and `evidence`. The question remains natural language. The registered
writer model chooses an intent, a literal event label and up to six statements.
Each statement carries the exact reference of its delivered excerpt.

```json
{
  "temporal": {
    "intent": "occurrence",
    "subject": "inspection",
    "statements": [
      {
        "quote": "The inspection took place on May 4, 2038.",
        "source": {"id": "original", "revision": 1, "start_utf16": 0, "end_utf16": 41}
      }
    ]
  }
}
```

- The host matches each quote to a unique statement in its referenced original.
  It renders attributed statements and its own status and uncertainty text.
  Invented or ambiguous quotes yield abstention. An undelivered reference fails
  with `unread_evidence`. Every released citation still goes through exact
  reopening and the final source, policy and chat fence.
- For supported English statement forms, the host distinguishes a plan, an
  authorization, an occurrence report and an explicit non-occurrence report.
  Other wording, complete log lines and scope changes can be quoted verbatim. A quote with an
  unwitnessed left boundary receives no status label. The host preserves
  supersession evidence as quoted and leaves inference about decision authority
  to the interpretation of those records.
- The host normalizes valid ISO or English month-day-year dates in recognized
  statements. Month and day alone stay yearless. Explicit `this year` and
  `last year` resolve against a preceding `Recorded: YYYY-MM-DD` header in the
  same excerpt and section, within 2,048 UTF-16 units. A blank line ends the
  section. The rendered anchor is labeled as the record date. If the quote
  contains one locally anchored relative date in other wording, it can be
  rendered as a date mentioned in the quote. Source metadata and prior answers
  supply no event years.
- Recognized reports for the same literal label are compared across originals
  delivered to the writer. The host can surface a conflicting date or explicit
  denial omitted from the draft, and shows competing authorized dates without
  deciding which approval was in force. An authorization-only reply to an
  occurrence question retains the approval and states the verification limit.
  An empty selection yields a scoped abstention.
- If archive use and common date or status cues identify a legacy prose draft
  as temporal, the host substitutes a scoped abstention after citation
  validation. Ordinary conversation and non-temporal archive replies can
  continue to use `text` and `evidence`.

The guard adds no model dispatches or archive searches. It scans the excerpts
already admitted to the context budget. Conflict citations use the existing
charged reopens. The protocol is independent of the registered model provider
and the persisted answer still contains text and exact source references.

The rules cover a finite set of date and statement forms. Their determinism
establishes quote identity and supported normalization for those forms.
Event-label selection, alias and instance resolution, semantic interpretation
of qualifications or corrections elsewhere, and search coverage remain
uncertain. The prose guard can miss paraphrases and can abstain on a correct
legacy draft. Free-form reports may appear as attributed quotes with an
explicit verification limit. The comparison covers writer-delivered evidence
and can miss conflicts in excerpts the investigator omitted or did not find.

## Offline comparison

[The test suite](../../../packages/agp_agent/test/src/temporal_release_test.dart)
runs the production assistant and investigator with scripted Genkit model
responses and in-memory SQLite. The paired legacy drafts use the same original
text, question, and four model calls and two model tool dispatches. Both archived
heads and the current-work baseline at `65bd84f` released all six drafts with
their original prose. At `65bd84f` four additional drafts also released,
including the wrong activity, the record year used as an event year, an
unqualified completion across conflicting reports, and a conditional recast
as occurrence. The current release guard abstains on all ten legacy drafts.
The supported Loom approval is recovered through a structured selection of the
same original, with its date and an explicit occurrence limit.

| Independent source packet | Current structured outcome |
| --- | --- |
| Loom approval, reserve slot and unrelated loading review | May 8, 2038 releases as an authorized date with occurrence unverified. |
| Orchard inspection and later equipment delivery | April 18, 2032 releases as a reported inspection occurrence. |
| Observatory January retrospective | December 28, 2035 releases with the separate January 2036 record anchor. |
| Adjacent, duplicate and incomplete date context | No year is supplied from a different section, a duplicated quote or import metadata. |
| Tram original target and scope change | Both dated originals are shown as stated, including the public-to-crew scope change. |
| Kiln standby date | The standby stays a quote alongside the authorized date. |
| Cedar and Glaze conflicting reports | The cited answer shows competing reports, including originals the draft omitted. |
| Conditional, modal, negated, invalid-calendar and attributed counterexamples | The original language can be quoted. The host withholds an affirmative occurrence label. |
| Wrong original, invented quote, unseen span, missing evidence | Scoped abstention or a provenance failure, depending on which check fails. |

A quantity such as 2,038 entries in an archive answer and an ordinary
non-archive historical question also release. These cases test the guard
against overreach. The independent packets exercise the specified fixtures
with fixed drafts and give no estimate of live model selection quality.

Run from `packages/agp_agent` in a disposable tmpfs copy with cached
dependencies and system SQLite. For the baseline, copy the same test into a
`git archive 65bd84f` export and set `AGP_TEMPORAL_BASELINE=1`. That mode
exercises the paired legacy and non-temporal comparisons. The structured
cases require the current runtime.

```sh
dart pub get --offline --enforce-lockfile
dart analyze --fatal-infos
dart test test/src/temporal_release_test.dart
```

The agent manifest in each disposable build can append the following to use
the installed SQLite during the native build hook.

```yaml
hooks:
  user_defines:
    sqlite3:
      source: system
```

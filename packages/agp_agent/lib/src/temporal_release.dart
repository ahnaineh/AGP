part of 'runtime.dart';

const _temporalInstructions =
    'For archive questions about when an event happened, its year, what was '
    'authorized, or changes to an event timeline, use the temporal reply instead '
    'of text/evidence. Example: {"temporal":{"intent":"occurrence","subject":"inspection",'
    '"statements":[{"quote":"The inspection took place on May 4, 2038.",'
    '"source":{"id":"original","revision":1,"start_utf16":0,"end_utf16":41}}]}}. '
    'Use intent occurrence to answer whether/when an event happened, or history '
    'for plans, decisions, and changes. Copy a literal event label shared by the '
    'relevant originals and up to six complete verbatim sentences with their exact '
    'delivered excerpt references. Select both sides of a disagreement and both '
    'decisions when explaining a replacement. Include adjacent recording context '
    'in a delivered excerpt for explicit this year/last year wording. '
    'The host will quote the originals and qualify their date and status. '
    'Use an empty statements list when there is no relevant original. '
    'Never use prior answers or source metadata to supply an event year.';

const _temporalAbstention =
    'I couldn’t verify the event timeline from the original passages available for this answer.';
const _occurrenceLimit =
    'I couldn’t verify that the event happened from the original passages available for this answer.';

final _occurrenceQuestion = RegExp(
  r'\b(?:when|(?:what|which) (?:date|day|year)|did|has|have|had|was|were)\b[^?\n]*'
  r'\b(?:happen(?:ed)?|occur(?:red)?|(?:take|took|taken) place|'
  r'(?:was |been )?(?:held|completed|carried out))\b|'
  r'\b(?:so|and) (?:it|that) (?:happened|occurred|took place)\b',
  caseSensitive: false,
);
final _dateQuestion = RegExp(
  r'^\s*when\b|\b(?:what|which) (?:date|day|year)\b',
  caseSensitive: false,
);
final _historyQuestion = RegExp(
  r'\b(?:what year|original target|original date|date change(?:d)?|'
  r'when\b[^?\n]*\b(?:approved|authorized|scheduled|planned|moved))\b|'
  r'^(?:did|was|were|has)\b[^?\n]*\b(?:approve[ds]?|authoriz(?:e|ed)|cancel(?:led|ed))\b',
  caseSensitive: false,
);
final _archiveQuestion = RegExp(
  r'\b(?:our (?:notes|records|archive)|(?:the|this) (?:transcript|meeting notes|archive))\b',
  caseSensitive: false,
);
final _temporalProse = RegExp(
  r'\b(?:took place|(?:event |actually )?(?:happened|occurred)|'
  r'(?:was|were) (?:held|completed|carried out)|'
  r'(?:in|on|by|during|since) (?:1[0-9]{3}|2[0-9]{3})|'
  r'(?:1[0-9]{3}|2[0-9]{3})\s*[–—-]\s*\d{2}-\d{2}|'
  r'(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|'
  r'jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)'
  r'\.? \d{1,2}(?:st|nd|rd|th)?|'
  r'(?:date|target) (?:moved|changed|was replaced)|superseded|'
  r'(?:was|were|is) (?:approved|authorized|scheduled) (?:for|on))\b',
  caseSensitive: false,
);

bool _needsTemporalReply(String question, String draft, bool usedArchive) {
  final occurrence = _occurrenceQuestion.hasMatch(question);
  final history =
      _historyQuestion.hasMatch(question) || _dateQuestion.hasMatch(question);
  return (usedArchive &&
          (occurrence || history || _temporalProse.hasMatch(draft))) ||
      ((occurrence || history) && _archiveQuestion.hasMatch(question));
}

typedef _ReleasedTemporal = ({String text, List<SourceRef> refs});

_ReleasedTemporal _temporalReply(
  Object? input,
  String question,
  Map<String, EvidenceExcerpt> delivered,
) {
  final value = _object(input);
  _keys(value, ['intent', 'subject', 'statements']);
  final intent = value['intent'];
  final subject = (value['subject'] as String).trim();
  final selections = value['statements'] as List;
  if ((intent != 'occurrence' && intent != 'history') ||
      selections.length > 6 ||
      subject.length > 120 ||
      _referentControlCharacters.hasMatch(subject) ||
      (subject.isEmpty && selections.isNotEmpty)) {
    throw const FormatException('Invalid temporal reply');
  }
  final asksOccurrence =
      intent == 'occurrence' || _occurrenceQuestion.hasMatch(question);
  if (selections.isEmpty) {
    return (
      text: asksOccurrence ? _occurrenceLimit : _temporalAbstention,
      refs: [],
    );
  }

  final reader = _TemporalStatements(subject);
  final statements = delivered.map(
    (key, excerpt) => MapEntry(key, reader.read(excerpt).toList()),
  );
  final selected = <_TemporalStatement>[];
  for (final selection in selections) {
    final item = _object(selection);
    _keys(item, ['quote', 'source']);
    final ref = SourceRef.fromJson(_object(item['source']));
    final original = statements[_refKey(ref)];
    if (original == null) throw const AgentFailure('unread_evidence');
    final quote = item['quote'] as String;
    final matches = original.where((line) => line.quote == quote);
    // Repeated text can appear in different dated sections of the same passage.
    if (matches.length == 1) selected.add(matches.single);
  }
  if (selected.length != selections.length) {
    return (
      text: asksOccurrence ? _occurrenceLimit : _temporalAbstention,
      refs: [],
    );
  }

  // Look for disagreements in all originals the writer received, including
  // originals omitted from its draft. This is bounded by admitted context.
  final peers = statements.values.expand((lines) => lines).toList();
  final occurrence = peers.where(
    (line) => line.status == _TemporalStatus.occurred,
  );
  final approvals = peers.where(
    (line) => line.status == _TemporalStatus.approved,
  );
  final denials = peers.where((line) => line.status == _TemporalStatus.denied);
  final occurrencePair = _differentDates(occurrence);
  final approvalPair = _differentDates(approvals);
  final reportedOccurrence = selected.where(
    (line) => line.status == _TemporalStatus.occurred,
  );
  final compareOccurrence =
      asksOccurrence ||
      selected.any(
        (line) =>
            line.status == _TemporalStatus.occurred ||
            line.status == _TemporalStatus.denied,
      );
  final compareApproval = selected.any(
    (line) => line.status == _TemporalStatus.approved,
  );
  final contradictoryReports = occurrence.isNotEmpty && denials.isNotEmpty;
  final conflict =
      compareOccurrence && (occurrencePair.isNotEmpty || contradictoryReports);
  final competingApprovals = compareApproval && approvalPair.isNotEmpty;

  final shown = <(String, _EventDate?), _TemporalStatement>{};
  for (final line in [
    ...selected,
    if (conflict) ...occurrencePair,
    if (conflict && contradictoryReports) ...[occurrence.first, denials.first],
    if (competingApprovals) ...approvalPair,
  ]) {
    shown.putIfAbsent((line.quote, line.date), () => line);
  }

  return (
    text: [
      if (conflict) 'The available original reports disagree on occurrence or its date. I couldn’t verify a single account.',
      if (competingApprovals) 'The available records give different authorized dates for the event. I couldn’t verify from those dates which approval was in force.',
      ...shown.values.map((line) => line.render()),
      if (asksOccurrence && !conflict && reportedOccurrence.isEmpty)
        _occurrenceLimit
      else if (_dateQuestion.hasMatch(question) &&
          !conflict &&
          !competingApprovals &&
          !(asksOccurrence ? reportedOccurrence : selected).any(
            (line) => line.date?.year != null,
          ))
        'I couldn’t verify a full date from the original passages available for this answer.',
    ].join('\n\n'),
    refs: shown.values.map((line) => line.source).toList(),
  );
}

List<_TemporalStatement> _differentDates(Iterable<_TemporalStatement> lines) {
  _TemporalStatement? first, full;
  for (final line in lines) {
    final date = line.date;
    if (date == null) continue;
    first ??= line;
    if (first.date!.month != date.month || first.date!.day != date.day) {
      return [first, line];
    }
    if (date.year == null) continue;
    full ??= line;
    if (full.date!.year != date.year) return [full, line];
  }
  return const [];
}

enum _TemporalStatus {
  occurred('Reported occurrence'),
  approved('Reported authorization'),
  planned('Reported plan'),
  denied('Reported non-occurrence'),
  excerpt('Original excerpt');

  const _TemporalStatus(this.label);
  final String label;
}

typedef _EventDate = ({int? year, int month, int day});
typedef _RecordAnchor = ({int year, String header, int end});

class _TemporalStatement {
  const _TemporalStatement(
    this.source,
    this.quote,
    this.status,
    this.date,
    this.anchor,
  );
  final SourceRef source;
  final String quote;
  final _TemporalStatus status;
  final _EventDate? date;
  final _RecordAnchor? anchor;

  String render() {
    final event = date;
    final iso = event?.year == null
        ? null
        : DateTime.utc(
            event!.year!,
            event.month,
            event.day,
          ).toIso8601String().split('T').first;
    final label = switch ((status, iso)) {
      (_TemporalStatus.occurred, final date?) =>
        '${status.label} (event date: $date)',
      (_TemporalStatus.approved, final date?) =>
        '${status.label} (authorized event date: $date)',
      (_TemporalStatus.planned, final date?) =>
        '${status.label} (planned event date: $date)',
      (_TemporalStatus.excerpt, final date?) =>
        '${status.label} (date mentioned: $date)',
      _ => status.label,
    };
    final record = anchor?.header;
    return '$label: “$quote”${record == null ? '' : '\nRecord date anchor: “$record”'}';
  }
}

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

final _monthPattern = _months.join('|');
final _literalDate = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})$|^(' +
      _monthPattern +
      r') (\d{1,2})(?:, (\d{4})| (this|last) year)?$',
  caseSensitive: false,
);
final _relativeMention = RegExp(
  r'\b(?:' + _monthPattern + r') \d{1,2} (?:this|last) year\b',
  caseSensitive: false,
);
final _recordHeader = RegExp(
  r'^Recorded: (\d{4}-\d{2}-\d{2})$',
  caseSensitive: false,
);
// A model-supplied label must not swallow an attribution or conditional
// prefix and make the remaining words look like an occurrence statement.
final _nominalLabel = RegExp(
  r"^[\p{L}\p{N}]+(?:[ '’\-][\p{L}\p{N}]+)*$",
  unicode: true,
);
final _clauseInLabel = RegExp(
  r'\b(?:if|unless|whether|that|when|said|says|told|claimed|claims|reported|reports|'
  r'believed|believes|thought|assumed|suggested|stated|heard|might|could|would|should|'
  r'alleged|allegedly|supposedly|denied|denies)\b',
  caseSensitive: false,
);
final _statementBoundary = RegExp(r'[.!?]+(?=\s|$)|\r?\n');

_EventDate? _calendarDate(int? year, int month, int day) {
  if (year != null && (year < 1 || year > 9999)) return null;
  final date = DateTime.utc(year ?? 2000, month, day);
  return date.month == month && date.day == day
      ? (year: year, month: month, day: day)
      : null;
}

class _TemporalStatements {
  _TemporalStatements(String subject)
    : canLabelStatus =
          _nominalLabel.hasMatch(subject) && !_clauseInLabel.hasMatch(subject),
      label = RegExp(
        '(?:^|[^\\p{L}\\p{N}])${RegExp.escape(subject)}(?=\$|[^\\p{L}\\p{N}])',
        caseSensitive: false,
        unicode: true,
      ) {
    final event = '(?:the )?${RegExp.escape(subject)}';
    final occurrence =
        '(?:$event (?:took place|happened|occurred|was (?:completed|held|carried out))|'
        'we (?:completed|held|carried out) $event)';
    undatedOccurrence = RegExp(
      '^(?:correction: )?$occurrence\\.\$',
      caseSensitive: false,
    );
    final prefixes = {
      _TemporalStatus.occurred: '$occurrence (?:on )?',
      _TemporalStatus.approved:
          '(?:(?:approved: |authorized: )?$event (?:was authorized for|is authorized for|'
          'was approved for|is approved for)|(?:authorized: |approved: )$event '
          '(?:can proceed on|may go ahead on)) ',
      _TemporalStatus.planned:
          '(?:(?:the )?(?:tentative )?(?:original )?target for $event (?:is|was)|'
          '$event was (?:tentatively )?scheduled for) ',
    };
    // Status labels require a whole, narrowly phrased statement. Qualifications
    // and other phrasing still have an attributed, verbatim release path.
    dates = {
      for (final entry in prefixes.entries)
        entry.key: RegExp(
          '^(?:correction: )?${entry.value}(.+)\\.\$',
          caseSensitive: false,
        ),
    };
    denied = RegExp(
      "^(?:correction: )?$event (?:(?:did not|didn[’']t) (?:happen|occur|take place)|"
      "never (?:happened|occurred|took place)|was not (?:completed|held|carried out))\\.\$",
      caseSensitive: false,
    );
  }

  final RegExp label;
  final bool canLabelStatus;
  late final Map<_TemporalStatus, RegExp> dates;
  late final RegExp denied, undatedOccurrence;

  Iterable<_TemporalStatement> read(EvidenceExcerpt excerpt) sync* {
    final text = excerpt.text;
    var start = 0;
    var lineStart = 0;
    var leftBoundary = excerpt.source.startUtf16 == 0;
    _RecordAnchor? record;
    for (final end in _statementBoundary.allMatches(text)) {
      final quote = text.substring(start, end.end).trim();
      if (end[0]!.endsWith('\n')) {
        final line = text.substring(lineStart, end.start).trim();
        if (line.isEmpty) record = null;
        if (line.toLowerCase().startsWith('recorded:')) {
          record = null;
          final raw = _recordHeader.firstMatch(line)?[1];
          if (raw != null &&
              (lineStart > 0 || excerpt.source.startUtf16 == 0)) {
            final year = _date(raw, null).$1?.year;
            if (year != null) record = (year: year, header: line, end: end.end);
          }
        } else if (label.hasMatch(quote)) {
          // A complete log line can remain useful without sentence punctuation.
          yield _TemporalStatement(
            excerpt.source,
            quote,
            _TemporalStatus.excerpt,
            null,
            null,
          );
        }
        lineStart = end.end;
      } else if (label.hasMatch(quote)) {
        final local = record;
        final anchor = local != null && start - local.end <= 2048
            ? local
            : null;
        yield leftBoundary
            ? _classify(excerpt.source, quote, anchor)
            : _TemporalStatement(
                excerpt.source,
                quote,
                _TemporalStatus.excerpt,
                null,
                null,
              );
      }
      leftBoundary = true;
      start = end.end;
    }
  }

  _TemporalStatement _classify(
    SourceRef source,
    String quote,
    _RecordAnchor? anchor,
  ) {
    if (canLabelStatus) {
      for (final entry in dates.entries) {
        final tail = entry.value.firstMatch(quote)?[1];
        if (tail == null) continue;
        final (date, used) = _date(tail, anchor);
        if (date != null) {
          return _TemporalStatement(source, quote, entry.key, date, used);
        }
      }
      if (denied.hasMatch(quote)) {
        return _TemporalStatement(
          source,
          quote,
          _TemporalStatus.denied,
          null,
          null,
        );
      }
      if (undatedOccurrence.hasMatch(quote)) {
        return _TemporalStatement(
          source,
          quote,
          _TemporalStatus.occurred,
          null,
          null,
        );
      }
    }
    // A differently scoped or phrased statement can still carry a date
    // mention. Resolve the literal relative expression, without assigning an
    // event status or interpreting the date's relationship to the question.
    final mentions = anchor == null
        ? const <RegExpMatch>[]
        : _relativeMention.allMatches(quote);
    final (date, used) = mentions.length == 1
        ? _date(mentions.single[0]!, anchor)
        : (null, null);
    return _TemporalStatement(
      source,
      quote,
      _TemporalStatus.excerpt,
      date,
      used,
    );
  }

  (_EventDate?, _RecordAnchor?) _date(String text, _RecordAnchor? anchor) {
    final match = _literalDate.firstMatch(text);
    if (match == null) return (null, null);
    if (match[1] case final isoYear?) {
      return (
        _calendarDate(
          int.parse(isoYear),
          int.parse(match[2]!),
          int.parse(match[3]!),
        ),
        null,
      );
    }
    final month =
        _months.indexWhere(
          (name) => name.toLowerCase() == match[4]!.toLowerCase(),
        ) +
        1;
    final relative = match[7]?.toLowerCase();
    final year = relative == null
        ? int.tryParse(match[6] ?? '')
        : anchor == null
        ? null
        : anchor.year - (relative == 'last' ? 1 : 0);
    final date = _calendarDate(year, month, int.parse(match[5]!));
    return (date, date?.year != null && relative != null ? anchor : null);
  }
}

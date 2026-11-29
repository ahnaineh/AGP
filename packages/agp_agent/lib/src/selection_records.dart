part of 'runtime.dart';

// A choice has three arguments: subject, item and selected value. Parse the
// relationship before considering any search result or writer proposal.
final _scopedChoice = RegExp(
  '^(?:for (?:the )?($_recordName), +)?'
  '($_recordName) (selected|chose|picked|approved|authorized|adopted|signed off on|'
  r'did not (?:select|choose|pick|approve|authorize|adopt|sign off on)) '
  '(.+?)(?: for (?:the )?($_recordName))?[.!]?\$',
  caseSensitive: false,
  unicode: true,
);
final _subjectChoice = RegExp(
  '^(?:the )?($_recordName) (?:(now) )?(?:uses?|adopts?|'
  r'(?:has )?switch(?:es|ed) to|(?:has )?switch(?:es|ed) from .+? to) (.+?)[.!]?$',
  caseSensitive: false,
  unicode: true,
);
final _choiceArgument = RegExp(
  r'^(?:(?:the|an?) )?([\p{L}\p{N}_-]+(?: [\p{L}\p{N}_-]+){1,5}?)'
  r'(?: for (?:the )?(?:\d|January|February|March|April|May|June|July|August|'
  r'September|October|November|December)\b.*)?$',
  unicode: true,
  caseSensitive: false,
);
// A field can occur as the predicate object or as a named subject's
// attribute. The item is read from the original, independent of vocabulary.
final _choiceProperty = RegExp(
  '^(?:correction: )?(?:the )?($_recordName)(?:[’\x27]s)? '
  r'([\p{L}][\p{L}\p{N}_-]*) (?:(?:is|was) (now )?|'
  r'(?:(?:has )?changed|changes|(?:has )?switched|switches) from (.+?) to )'
  r'([\p{L}\p{N}_-]+(?: [\p{L}\p{N}_-]+){0,5})[.!]?$',
  caseSensitive: false,
  unicode: true,
);
final _choiceSubjectFrame = RegExp(
  r'\b(?:appl(?:y|ies) to|should|settle (?:on|for)) (?:the )?(.+?)'
  r'(?= (?:use|select|choose|as of|on|before|after)\b|[?,;]|$)',
  caseSensitive: false,
);
final _choiceCorrection = RegExp(
  '^(?:correction: )?($_recordName) (?:corrected|revised|amended) (?:the )?'
  r'(.+?) (?:decision|choice|selection)[.!]?$',
  caseSensitive: false,
  unicode: true,
);
final _choiceQuestion = RegExp(
  r'^(?:what|which) (?:is (?:the )?)?(.+?)\s+'
  r'(?:appl(?:y|ies)|should|did (?:we|they) (?:select|choose|pick|settle)|'
  r'(?:did|does|will) .+? (?:use|select|choose))\b',
  caseSensitive: false,
);
final _choiceApproval = RegExp(
  r'^who (?:selected|chose|picked|approved|authorized|adopted|signed off on) '
  r'(?:the |an? )?(.+?) for (?:the )?([^?]+)',
  caseSensitive: false,
);
final _choiceCheck = RegExp(
  '^(?:did|didn[’\x27]t) ($_recordName) (?:not )?(?:select|choose|pick|approve|'
  r'authorize|adopt|sign off on) (?:the |an? )?(.+?) for (?:the )?([^?]+)',
  caseSensitive: false,
  unicode: true,
);
final _correctionOpening = RegExp(
  r'^open\b.+?\b(?:where|in which)\s+(.+?) (?:corrected|revised|amended)\b',
  caseSensitive: false,
);
final _choiceRelative = RegExp(
  r'\b(before|after)\b[^?;]*\b(?:switch|change|correction|revision)\b',
  caseSensitive: false,
);
final _choiceDates = RegExp(
  '\\b(?:as of |on |and |versus |vs\\. )'
  '(\\d{4}-\\d{2}-\\d{2}|(?:$_monthNames) \\d{1,2}(?:,? \\d{4})?)\\b',
  caseSensitive: false,
);
final _choiceSubjectModifier = RegExp(
  r'^(?:original|other) ',
  caseSensitive: false,
);
final _genericChoice = RegExp(
  r'\b(?:what did (?:we|they) (?:settle (?:on|for)|choose|select|pick))\b',
  caseSensitive: false,
);

final _adjacentProject = RegExp(
  r'^(?:(?:and )?what about|how about) (?:its|the) neighbou?r(?:ing)? project\?$',
  caseSensitive: false,
);

typedef _ChoiceRecord = ({
  String subject,
  String displaySubject,
  String item,
  String value,
  String? actor,
  String? priorValue,
  bool denied,
  bool change,
});

_ChoiceRecord? _choiceRecord(String clause) {
  final assertion = _withoutEffectiveDate(clause);
  final actor = _scopedChoice.firstMatch(assertion);
  final subject = _subjectChoice.firstMatch(assertion);
  final property = _recordFact(clause)?.values.isNotEmpty == true
      ? null
      : _choiceProperty.firstMatch(assertion);
  final scoped = actor != null && (actor[1] != null || actor[5] != null);
  final value = scoped ? actor[4] : subject?[3] ?? property?[5];
  if (value == null ||
      _recordCondition.hasMatch(value) ||
      _recordPlace.hasMatch(value) ||
      _recordClock.hasMatch(value)) {
    return null;
  }
  final argument = property != null
      ? value
      : _choiceArgument.firstMatch(value)?[1];
  if (argument == null || _recordNonassertion.hasMatch(argument)) return null;
  final label = scoped ? actor[1] ?? actor[5]! : subject?[1] ?? property![1]!;
  final subjectKey = _recordLabel(label);
  if (!_usableRecordLabel(subjectKey) ||
      _scopeFunctionWords.contains(subjectKey)) {
    return null;
  }
  return (
    subject: subjectKey,
    displaySubject: label,
    item: property?[2]?.toLowerCase() ?? _scopeTokens(argument).last,
    value: argument,
    actor: scoped ? actor[2] : null,
    priorValue: property?[4],
    denied: scoped && actor[3]!.toLowerCase().startsWith('did not'),
    change:
        _effectiveDate(clause) != null ||
        _isRecordRevision(clause) ||
        (!scoped && subject?[2] != null) ||
        property?[3] != null ||
        property?[4] != null,
  );
}

final class _ChoiceQuestion {
  _ChoiceQuestion(String question, String referent, {this.relatedTo})
    : approval = _choiceApproval.firstMatch(question),
      check = _choiceCheck.firstMatch(question),
      item = _choiceQuestion.firstMatch(question)?[1],
      framedSubject = _choiceSubjectFrame.firstMatch(question)?[1],
      correction = _correctionOpening.firstMatch(question)?[1],
      relative = _choiceRelative.firstMatch(question)?[1]?.toLowerCase(),
      dates = _choiceDates
          .allMatches(question)
          .map((match) => match[1]!)
          .toList(),
      general = _genericChoice.hasMatch(question),
      names = _requestedScopeNames(referent).map(_recordLabel).toSet();

  final RegExpMatch? approval, check;
  final String? item, correction, relative, framedSubject;
  final List<String> dates;
  final bool general;
  final String? relatedTo;
  final Set<String> names;
  String? get namedSubject {
    final name = (approval?[2] ?? check?[3] ?? framedSubject)
        ?.replaceFirst(_choiceSubjectModifier, '')
        .trim();
    // In "the Harbor project", project is a role noun. A capitalized
    // "Harbor Project" can itself be the complete entity name.
    return name != null &&
            name.endsWith(' project') &&
            _capitalizedScopeWord.hasMatch(name)
        ? name.substring(0, name.length - ' project'.length)
        : name;
  }

  bool get active =>
      relatedTo != null ||
      approval != null ||
      check != null ||
      correction != null ||
      general ||
      (item != null &&
          _requestedRecordFacets('Which $item').isEmpty &&
          (names.isNotEmpty ||
              namedSubject != null ||
              dates.isNotEmpty ||
              relative != null));
  String? get requestedValue => approval?[1] ?? check?[2];

  bool _names(String subject, String wording) =>
      subject == wording ||
      (!wording.contains(' ') && subject.endsWith(' $wording'));

  Set<String> subjects(Set<String> available) {
    if (relatedTo case final name?) {
      final anchor = _recordLabel(name);
      if (!available.contains(anchor)) return {};
      return available
          .where(
            (subject) =>
                subject != anchor &&
                (anchor.startsWith('$subject ') ||
                    subject.startsWith('$anchor ')),
          )
          .toSet();
    }
    if (namedSubject case final name?) {
      return available
          .where((subject) => _names(subject, _recordLabel(name)))
          .toSet();
    }
    return available
        .where(
          (subject) => names.any(
            (name) =>
                _names(subject, name) &&
                !names.any(
                  (other) => other != name && _mentionsRecord(other, name),
                ),
          ),
        )
        .toSet();
  }

  // This governs original disclosure for recognized choice requests. Each
  // independently addressed name is considered whole, including a novel suffix.
  // Openings without a bound choice remain discovery material for other
  // archive question types.
  bool get scoped =>
      active &&
      (names.isNotEmpty || namedSubject != null || correction != null);

  bool allowsOpening(EvidenceExcerpt excerpt) {
    if (!scoped || relatedTo != null) return true;
    final lines = _writerStatements(excerpt).toList();
    final subjectsFound = {
      for (final line in lines)
        if (_choiceRecord(_claimClause(line)) case final record?)
          record.subject,
    };
    if (correction case final actor?) {
      return lines.any(
        (line) =>
            _recordLabel(
              _choiceCorrection.firstMatch(_claimClause(line))?[1] ?? '',
            ) ==
            _recordLabel(actor),
      );
    }
    final bound = {
      ...subjectsFound,
      for (final line in lines)
        if (_recordFact(_claimClause(line)) case final record?
            when record.values.isNotEmpty)
          record.subject,
    };
    if (bound.isEmpty) return false;
    final matching = subjects(bound);
    return matching.length == 1 && matching.length == bound.length;
  }
}

typedef _ChoiceOriginal = ({
  _ChoiceRecord record,
  EvidenceExcerpt excerpt,
  _TemporalStatement line,
  _EffectiveDate? effective,
  _TemporalStatement? correction,
});

DateTime? _calendarDay(String wording, int? year) {
  final (date, _) = _parseTemporalDate(wording, null);
  if (date == null) return null;
  final resolved = date.year ?? year;
  return resolved == null ? null : DateTime.utc(resolved, date.month, date.day);
}

final class _ChoiceAssessment {
  _ChoiceAssessment(
    this.question,
    this.now,
    Iterable<EvidenceExcerpt> originals,
  ) {
    if (!question.active) return;
    for (final excerpt in originals) {
      for (final line in _writerStatements(excerpt)) {
        final clause = _claimClause(line);
        final record = _choiceRecord(clause);
        if (record == null || _reportedSpeech.hasMatch(line.quote)) continue;
        final prior = _previousClaimStatement(line, excerpt);
        final correction =
            prior != null && _choiceCorrection.hasMatch(_claimClause(prior))
            ? prior
            : null;
        rows.add((
          record: record,
          excerpt: excerpt,
          line: line,
          effective: _effectiveDate(clause),
          correction: correction,
        ));
      }
    }
  }

  final _ChoiceQuestion question;
  final DateTime? now;
  final rows = <_ChoiceOriginal>[];

  bool get applies =>
      question.active &&
      (rows.isNotEmpty ||
          question.check != null ||
          question.approval != null ||
          question.dates.isNotEmpty ||
          question.correction != null);

  DateTime? _effective(_ChoiceOriginal row, int? year) => row.effective == null
      ? row.excerpt._recordedAt?.toUtc()
      : _calendarDay(row.effective!.wording, year);

  _ReleasedTemporal release(void Function(SourceRef, String) narrow) {
    final refs = <String, SourceRef>{};
    final lines = <String>[];
    void cite(_ChoiceOriginal row, {bool includeCorrection = false}) {
      final start = includeCorrection
          ? row.correction!.start!
          : row.line.start!;
      final end = row.line.start! + row.line.quote.length;
      final originalStart = row.excerpt.source.startUtf16!;
      final ref = SourceRef(
        sourceId: row.line.source.sourceId,
        revision: row.line.source.revision,
        historical: row.line.source.historical,
        startUtf16: originalStart + start,
        endUtf16: originalStart + end,
      );
      narrow(ref, row.excerpt.text.substring(start, end));
      refs[_refKey(ref)] = ref;
    }

    final correctionActor = question.correction;
    final subjects = correctionActor == null
        ? question.subjects(rows.map((row) => row.record.subject).toSet())
        : {
            for (final row in rows)
              if (row.correction case final prior?
                  when _recordLabel(
                        _choiceCorrection.firstMatch(_claimClause(prior))![1]!,
                      ) ==
                      _recordLabel(correctionActor))
                row.record.subject,
          };
    if (subjects.length != 1) {
      return (
        text: subjects.isEmpty
            ? _archiveAnswerLimit
            : 'Which project should I use for this decision?',
        refs: [],
      );
    }
    final subjectKey = subjects.single;
    final scoped = rows
        .where((row) => row.record.subject == subjectKey)
        .toList();
    final subject = scoped.first.record.displaySubject;
    final years = scoped
        .map((row) => row.excerpt._recordedAt?.toUtc().year)
        .nonNulls
        .toSet();
    final year = years.length == 1 ? years.single : null;
    if (correctionActor != null) {
      final corrected = scoped
          .where(
            (row) =>
                row.correction != null &&
                _recordLabel(
                      _choiceCorrection.firstMatch(
                        _claimClause(row.correction!),
                      )![1]!,
                    ) ==
                    _recordLabel(correctionActor),
          )
          .toList();
      if (corrected.length == 1) {
        final row = corrected.single;
        cite(row, includeCorrection: true);
        lines.add('“${row.correction!.quote} ${row.line.quote}”');
      } else {
        lines.add(
          'I couldn’t verify a unique correction in the available originals.',
        );
      }
      return (text: lines.join('\n\n'), refs: refs.values.toList());
    }

    final requested = question.requestedValue;
    if (requested != null) {
      final key = _recordLabel(requested);
      final actor = question.check?[1];
      final matching = scoped
          .where(
            (row) =>
                (actor == null ||
                    _recordLabel(row.record.actor ?? '') ==
                        _recordLabel(actor)) &&
                _mentionsRecord(row.record.value, key),
          )
          .toList();
      final affirmative = matching.where((row) => !row.record.denied).toList();
      final denied = matching.where((row) => row.record.denied).toList();
      if (affirmative.isNotEmpty && denied.isNotEmpty) {
        lines.add(
          'The available originals disagree about that selection for $subject.',
        );
        cite(affirmative.first);
        cite(denied.first);
      } else if (affirmative.isNotEmpty) {
        final named = affirmative
            .where((row) => row.record.actor != null)
            .toList();
        final actors = named
            .map((row) => _recordLabel(row.record.actor!))
            .toSet();
        if (actors.isNotEmpty) {
          if (actors.length > 1) {
            lines.add(
              'The available originals name different people for this decision.',
            );
          }
          for (final row in named.take(_maxSelectedStatements)) {
            lines.add('“${row.line.quote}”');
            cite(row);
          }
        }
      } else if (denied.isNotEmpty) {
        lines.add('“${denied.first.line.quote}”');
        cite(denied.first);
      }
      if (lines.isEmpty) {
        lines.add(
          'I couldn’t verify that selection for $subject from the available originals.',
        );
        // A different recorded selection is useful context for a yes/no
        // question, but cannot establish that a person never made a choice.
        if (actor != null) {
          final options = scoped.where((row) => !row.record.denied).toList();
          final candidates = _choicesAt(options, now, year);
          for (final row in candidates.take(_maxSelectedStatements)) {
            lines.add('“${row.line.quote}”');
            cite(row);
          }
        }
      }
      return (text: lines.join('\n\n'), refs: refs.values.toList());
    }

    final usable = scoped.where((row) => !row.record.denied).toList();
    final items = usable.map((row) => row.record.item).toSet();
    final requestedItems = question.item == null || question.general
        ? items
        : items.where((item) => _mentionsRecord(question.item!, item)).toSet();
    final selectedItems =
        requestedItems.isEmpty && items.length == 1 && question.relative != null
        ? items
        : requestedItems;
    if (selectedItems.isEmpty) {
      return (text: _archiveAnswerLimit, refs: []);
    }
    for (final item in selectedItems) {
      final options = usable.where((row) => row.record.item == item).toList();
      final dates = question.dates;
      if (dates.isEmpty && question.relative != null) {
        final changes = options
            .where((row) => row.record.change)
            .map((row) => _effective(row, year))
            .nonNulls
            .toSet();
        if (changes.length != 1) {
          lines.add('I couldn’t verify which change sets the date for $item.');
          continue;
        }
        final date = changes.single;
        _renderAt(
          question.relative == 'before'
              ? date.subtract(const Duration(microseconds: 1))
              : date,
          '${question.relative == 'before' ? 'Before' : 'After'} '
          '${date.toIso8601String().split('T').first}',
          item,
          options,
          year,
          lines,
          cite,
        );
      } else if (dates.isEmpty) {
        _renderAt(now, null, item, options, year, lines, cite);
      } else {
        for (final wording in dates) {
          final date = _calendarDay(wording, year);
          if (date == null) {
            lines.add('Which year should I use for $wording?');
            continue;
          }
          final label = date.toIso8601String().split('T').first;
          _renderAt(
            DateTime.utc(
              date.year,
              date.month,
              date.day + 1,
            ).subtract(const Duration(microseconds: 1)),
            label,
            item,
            options,
            year,
            lines,
            cite,
          );
        }
      }
    }
    return (text: lines.join('\n\n'), refs: refs.values.toList());
  }

  List<_ChoiceOriginal> _choicesAt(
    List<_ChoiceOriginal> options,
    DateTime? date,
    int? year,
  ) {
    final eligible = options.where((row) {
      final effective = _effective(row, year);
      return effective != null && date != null && !effective.isAfter(date);
    }).toList();
    final values = <String, _ChoiceOriginal>{};
    for (final row in eligible) {
      final effective = _effective(row, year)!;
      if (eligible.any(
        (other) =>
            other.record.change &&
            (other.record.priorValue == null ||
                _recordLabel(other.record.priorValue!) ==
                    _recordLabel(row.record.value)) &&
            _datesOrdered(
              effective,
              _effective(other, year),
              byCalendarDay: row.effective != null || other.effective != null,
            ),
      )) {
        continue;
      }
      values[_recordLabel(row.record.value)] = row;
    }
    return values.values.toList();
  }

  void _renderAt(
    DateTime? date,
    String? label,
    String item,
    List<_ChoiceOriginal> options,
    int? year,
    List<String> lines,
    void Function(_ChoiceOriginal) cite,
  ) {
    final candidates = _choicesAt(options, date, year);
    final prefix = label == null ? '' : '$label — ';
    if (options.any(
      (row) => row.effective != null && _effective(row, year) == null,
    )) {
      lines.add(
        '${prefix}I couldn’t verify when the recorded change to $item takes effect.',
      );
    }
    if (candidates.isEmpty) {
      lines.add('${prefix}I couldn’t verify the applicable $item.');
      return;
    }
    if (candidates.length > 1) {
      lines.add(
        '${prefix}The available originals disagree about $item: '
        '${candidates.take(_maxSelectedStatements).map((row) => row.record.value).join(' or ')}.',
      );
    } else {
      final row = candidates.single;
      final subject = question.relatedTo == null
          ? ''
          : '${row.record.displaySubject}: ';
      final effective = label == null && row.effective != null
          ? ' (effective ${row.effective!.wording})'
          : '';
      lines.add('$prefix$subject${row.record.value}$effective.');
    }
    for (final row in candidates.take(_maxSelectedStatements)) {
      cite(row);
    }
  }
}

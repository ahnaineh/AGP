part of 'runtime.dart';

// A named subject is an anchor, not proof of the predicate. Keep the
// question's whole name (including directional qualifiers), independent of
// tool queries, search rank, model prose, and source metadata.
final _scopeWord = RegExp(
  r"[\p{L}\p{N}]+(?:[-’'][\p{L}\p{N}]+)*",
  unicode: true,
);
final _capitalizedScopeWord = RegExp(r'^\p{Lu}', unicode: true);
final _scopeBreak = RegExp(r'[^ \t-]');
const _scopeFunctionWords = {
  'a',
  'an',
  'and',
  'are',
  'at',
  'about',
  'by',
  'can',
  'could',
  'did',
  'do',
  'does',
  'for',
  'from',
  'has',
  'have',
  'how',
  'i',
  'in',
  'is',
  'of',
  'on',
  'or',
  'our',
  'should',
  'the',
  'to',
  'was',
  'we',
  'were',
  'what',
  'when',
  'where',
  'which',
  'who',
  'why',
  'will',
  'would',
  'yes',
  'no',
  'if',
  'it',
  'that',
  'these',
  'this',
  'those',
};
final _scopeContrast = RegExp(
  r'\b(?:but|while|whereas)\b|;|[.!?]\s+',
  caseSensitive: false,
);
final _scopeReference = RegExp(
  r'^(?:the|that|this|these|those|it|they|its|their)\b',
  caseSensitive: false,
);
final _scopeAnaphoraBreak = RegExp(r'\n[ \t]*\r?\n');

const _scopeQualifiers = {
  'east',
  'west',
  'north',
  'south',
  'eastern',
  'western',
  'northern',
  'southern',
  'upper',
  'lower',
  'indoor',
  'outdoor',
};
final _scopeDigits = RegExp(r'\d');
final _scopePossessive = RegExp(r"['’]s$", caseSensitive: false);

List<String> _scopeNames(String text) {
  final names = <String>{};
  var parts = <String>[];
  var end = 0;
  String? qualifier;
  void flush() {
    if (parts.isNotEmpty) names.add(parts.join(' '));
    parts = [];
  }

  for (final match in _scopeWord.allMatches(text)) {
    final word = match[0]!;
    if (_scopeBreak.hasMatch(text.substring(end, match.start))) {
      flush();
      qualifier = null;
    }
    end = match.end;
    final lower = word.toLowerCase();
    if (!_capitalizedScopeWord.hasMatch(word) ||
        _scopeFunctionWords.contains(lower) ||
        _weekdays.any((day) => day.toLowerCase() == lower) ||
        _scopeMonths.contains(lower)) {
      flush();
      qualifier = _scopeQualifiers.contains(lower) ? word : null;
      continue;
    }
    if (qualifier case final prefix?) parts.add(prefix);
    qualifier = null;
    parts.add(word.replaceFirst(_scopePossessive, ''));
  }
  flush();
  return names.toList(growable: false);
}

const _scopeMonths = {
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
};

List<String> _scopeTokens(String text) => _scopeWord
    .allMatches(text.toLowerCase())
    .map((word) => word[0]!.replaceFirst(_scopePossessive, ''))
    .toList();

final _explicitPlace = RegExp(
  r'^(?:what|which|who)\b.+\bat\s+([^,?!]+)\?$',
  caseSensitive: false,
);

final _reportSubject = RegExp(
  r'\b(?:say|report|mention|write|said|reported|mentioned|wrote)\s+'
  r'(?:about|regarding)\s+([^?!]+)\?$',
  caseSensitive: false,
);

bool _nameAppearsMidClause(String name, String question) =>
    _scopeWord.allMatches(question).any((word) {
      if (word[0]!.replaceFirst(_scopePossessive, '') != name) return false;
      final before = question.substring(0, word.start);
      final currentLine = before
          .substring(before.lastIndexOf('\n') + 1)
          .trimRight();
      return currentLine.isNotEmpty &&
          !'.!?'.contains(currentLine[currentLine.length - 1]);
    });

final _numberedMeetingLocator = RegExp(
  r'\b(?:in|during) (?:the )?(meeting [0-9]+)[.!?]*$',
  caseSensitive: false,
);

String? _requestedMeetingLocator(String question) {
  final match = _numberedMeetingLocator.firstMatch(question.trim());
  if (match == null ||
      _scopeNames(question.trim().substring(0, match.start)).isNotEmpty) {
    return null;
  }
  return match[1];
}

final _scopeListDirective = RegExp(
  r'(?:^|(?<=[.!?]\s))(?:(?:please )?(?:cover|include|compare|list) )',
  caseSensitive: false,
);

List<String> _requestedScopeNames(String question) {
  if (_requestedMeetingLocator(question) case final title?) return [title];
  // A speaker named in the framing cannot anchor a different subject.
  final reported = _reportSubject.firstMatch(question.trim())?[1];
  if (reported != null) {
    final subjects = _scopeNames(reported);
    if (subjects.isNotEmpty) return subjects;
  }
  // An imperative introducing a list belongs to the request, not the name.
  final names = _scopeNames(question.replaceAll(_scopeListDirective, ''))
      .where((name) {
        // An initial capital is insufficient for a one-word proper name.
        return name.contains(' ') ||
            (!_scopeDigits.hasMatch(name) &&
                _nameAppearsMidClause(name, question));
      })
      .toList(growable: false);
  if (names.isNotEmpty) return names;
  final place = _explicitPlace.firstMatch(question.trim())?[1];
  if (place == null) return const [];
  final tokens = _scopeTokens(place);
  return tokens.length >= 2 && tokens.length <= 5 ? [place] : const [];
}

final class _QuestionClaimScope {
  _QuestionClaimScope(
    this.question, {
    String? request,
    this.currentStatus = false,
    bool canonicalRecords = false,
    DateTime? recordAsOf,
    this.meetingId,
  }) : request = request ?? question,
       names = _requestedScopeNames(question),
       choice = _ChoiceQuestion(request ?? question, question),
       record = _RecordQuestion(
         request ?? question,
         question,
         canonical: canonicalRecords,
         now: recordAsOf,
       );

  final String question, request;
  final bool currentStatus;
  final _RecordQuestion record;
  late final facets = _ScopedFacets(request, asOf: record.explicitAsOf);
  final _ChoiceQuestion choice;
  Set<_ClaimGap> get requestedFields => record.typed
      ? record.fields
      : Set.unmodifiable(
          record.fields.where(
            (field) =>
                field == _ClaimGap.signer ||
                field == _ClaimGap.owner ||
                (currentStatus &&
                    (field == _ClaimGap.location || field == _ClaimGap.time)),
          ),
        );
  final _bound = <(String, int?), _RecordFact?>{};
  String? _resolvedRole;
  String? _resolvedEvent;
  String? get recordSubject => record.role != null
      ? _resolvedRole
      : record.structured || record.canonical
      ? _resolvedEvent
      : record.subject;

  Map<String, Object?> recordRequest({bool forInvestigator = false}) => {
    'subject': forInvestigator
        ? record.proposedSubject ?? recordSubject
        : recordSubject,
    if ((record.structured || record.canonical) && record.role == null)
      'binding': forInvestigator ? 'proposal' : _eventBinding,
    if (record.explicitAsOf)
      'as_of': record.asOf?.toIso8601String().split('T').first,
    if (record.timeAction case final action?) 'time_action': action.name,
    'requested_fields': {
      for (final field in record.fields)
        field.wireName: record.intent(field)!.name,
    },
  };

  final String? meetingId;

  final List<String> names;
  Map<String, _RecordAlias> aliases = const {};

  _RecordFact? bind(_TemporalStatement line, EvidenceExcerpt excerpt) =>
      _bound.putIfAbsent((
        _refKey(excerpt.source),
        line.start,
      ), () => _bindRecord(line, excerpt));

  String _eventBinding = 'unverified';

  void admitOriginals(Iterable<EvidenceExcerpt> excerpts) {
    final inScope = excerpts.where(
      (excerpt) => meetingId == null || excerpt._meetingId == meetingId,
    );
    facets.admit(inScope);
    if ((record.fields.isNotEmpty || record.decisionBrief) &&
        (record.canonical ||
            (record.typed && (record.structured || record.role != null)))) {
      final subjects = <String>{};
      for (final excerpt in inScope) {
        for (final line in _writerStatements(excerpt)) {
          if (_reportedSpeech.hasMatch(line.quote)) continue;
          if (bind(line, excerpt) case final fact?
              when record.role == null ||
                  fact.values.keys.any(record.fields.contains)) {
            subjects.add(fact.subject);
          }
        }
      }
      if (record.role != null) {
        final roles = subjects.where(record.matchesRole).toList();
        _resolvedRole = roles.singleOrNull;
      } else {
        _resolveEvent(subjects, inScope);
      }
    }
    aliases = switch (recordSubject) {
      final subject? => _evidencedRecordAliases(subject, inScope),
      null => const {},
    };
  }

  void _resolveEvent(Set<String> subjects, Iterable<EvidenceExcerpt> excerpts) {
    _resolvedEvent = null;
    _eventBinding = 'unverified';
    final completeNames = {...names.map(_recordLabel), ?record.subject};
    final named = subjects.where(
      (subject) =>
          _mentionsRecord(question, subject) &&
          !completeNames.any((name) => name.startsWith('$subject ')),
    );
    // Do not treat a contained name as a second event if only the longer
    // name is mentioned. Keep independent mentions of both names ambiguous.
    final tokens = ' ${_scopeTokens(question).join(' ')} ';
    final maximal = named.where((subject) {
      var remainder = tokens;
      for (final longer in named) {
        if (longer != subject && _mentionsRecord(longer, subject)) {
          remainder = remainder.replaceAll(' $longer ', '  ');
        }
      }
      return remainder.contains(' $subject ');
    }).toSet();
    final String? proposed;
    if (record.canonical) {
      record.hasGroundedSubject = false;
      final referenced = <String>{
        ...maximal,
        for (final subject in subjects)
          ..._evidencedRecordAliases(subject, excerpts).keys.where(
            (alias) =>
                _mentionsRecord(question, alias) &&
                !maximal.any(
                  (name) => name != alias && _mentionsRecord(name, alias),
                ),
          ),
      };
      final primary = record.subject;
      final candidate = referenced.contains(primary)
          ? primary
          : referenced.firstOrNull;
      if (candidate != null) {
        final equivalents = _evidencedRecordAliases(candidate, excerpts);
        final distinct = referenced
            .where((name) => !equivalents.containsKey(name))
            .toSet();
        if (distinct.length > 1 &&
            !(primary == candidate && record.separatelyNames(distinct))) {
          _eventBinding = 'ambiguous';
          // Force an explicit gap instead of releasing an arbitrary excerpt.
          record.hasGroundedSubject = true;
          return;
        }
      }
      proposed = candidate;
    } else {
      proposed = record.proposedSubject;
    }
    if (proposed == null) return;
    final alternateNames = _evidencedRecordAliases(proposed, excerpts);
    final matching = subjects
        .where(
          (subject) =>
              subject == proposed || alternateNames.containsKey(subject),
        )
        .toSet();
    if (!record.canonical &&
        maximal.any((subject) => !matching.contains(subject))) {
      _eventBinding = 'ambiguous';
      return;
    }
    _resolvedEvent = matching.isEmpty ? null : proposed;
    if (_resolvedEvent != null) {
      record.hasGroundedSubject = true;
      _eventBinding = 'grounded';
    }
  }

  bool namesRecord(String subject) =>
      subject == recordSubject || aliases.containsKey(subject);
  bool get active => names.isNotEmpty || recordSubject != null;

  bool _matches(String text) {
    final wording = ' ${_scopeTokens(text).join(' ')} ';
    return [
      if (recordSubject case final subject?) subject else ...names,
      ...aliases.keys,
    ].any((name) => wording.contains(' ${_scopeTokens(name).join(' ')} '));
  }

  bool _hasCompetingVariant(String text) {
    final candidates = _scopeNames(text).map(_scopeTokens);
    return names.map(_scopeTokens).any((requested) {
      if (requested.length < 2) return false;
      return candidates.any(
        (other) =>
            other.length == requested.length &&
            other.first != requested.first &&
            other.skip(1).join(' ') == requested.skip(1).join(' ') &&
            !_matches(other.join(' ')),
      );
    });
  }

  bool allowsExpandedQuote(String quote) {
    if (!active) return true;
    return !_hasCompetingVariant(quote) &&
        !quote
            .split(_scopeContrast)
            .any(
              (part) =>
                  !_matches(part) &&
                  _scopeNames(part).any((name) => name.contains(' ')),
            );
  }

  bool supportsNote(
    MeetingNoteEvidence note,
    Map<String, EvidenceExcerpt> originals,
  ) {
    if (!active) return true;
    if (_hasCompetingVariant(note.text)) return false;
    final excerpt = originals[_refKey(note.openedSource)];
    if (excerpt == null) return false;
    final anchor = note.passageAnchor;
    return _writerStatements(excerpt).any((line) {
      if (!supports(line, excerpt)) return false;
      final anchorStart = anchor?.startUtf16;
      final anchorEnd = anchor?.endUtf16;
      if (anchorStart == null || anchorEnd == null) return true;
      final start = excerpt.source.startUtf16! + line.start!;
      return start < anchorEnd && start + line.quote.length > anchorStart;
    });
  }

  bool supports(_TemporalStatement statement, EvidenceExcerpt excerpt) {
    if (meetingId != null && excerpt._meetingId != meetingId) return false;
    if (facets.fact(statement) != null) return true;
    return !facets.complete && supportsRecord(statement, excerpt);
  }

  bool supportsRecord(_TemporalStatement statement, EvidenceExcerpt excerpt) {
    if (meetingId != null && excerpt._meetingId != meetingId) return false;
    if (record.typed && recordSubject == null) return false;
    if (!active || (meetingId != null && recordSubject == null)) return true;
    final clause = _claimClause(statement);
    if (bind(statement, excerpt) case final fact? when recordSubject != null) {
      return namesRecord(fact.subject) &&
          !clause.split(_scopeContrast).any((part) {
            final other = _recordFact(part.trim());
            return other != null &&
                !const {'it', 'they', 'this', 'that'}.contains(other.subject) &&
                !namesRecord(other.subject);
          });
    }
    if (_hasCompetingVariant(clause)) return false;
    if (_matches(clause) || _matches(statement.quote)) {
      // A separate attributed assertion about an alternate subject is not
      // grounded by an in-scope clause elsewhere in the same sentence.
      return !clause
          .split(_scopeContrast)
          .any(
            (part) => !_matches(part) && _scopeNames(part.trim()).isNotEmpty,
          );
    }

    if (!_scopeReference.hasMatch(clause) || _scopeNames(clause).isNotEmpty) {
      return false;
    }
    final preceding = _previousClaimStatement(statement, excerpt);
    if (preceding == null) return false;
    if (recordSubject != null) {
      final fact = _recordFact(_claimClause(preceding));
      return fact != null && namesRecord(fact.subject);
    }
    return _matches(preceding.quote) && !_hasCompetingVariant(preceding.quote);
  }
}

_TemporalStatement? _previousClaimStatement(
  _TemporalStatement statement,
  EvidenceExcerpt excerpt,
) {
  final start = statement.start;
  if (start == null || _speakerPrefix(statement.quote) != null) return null;
  // A definite reference can inherit the immediately preceding verified
  // statement in the same speaker turn. A chapter header, next speaker, or
  // distant mention cannot bind it to the requested entity.
  final preceding = _writerStatements(excerpt)
      .where(
        (line) =>
            line.start != null && line.start! + line.quote.length <= start,
      )
      .lastOrNull;
  if (preceding == null) return null;
  final between = excerpt.text.substring(
    preceding.start! + preceding.quote.length,
    start,
  );
  return between.trim().isEmpty && !_scopeAnaphoraBreak.hasMatch(between)
      ? preceding
      : null;
}

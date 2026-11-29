part of 'runtime.dart';

// These relations are read from complete original statements. The questions
// identify independent facets. Neither a speaker name in the question nor
// proximity to a commitment makes that speaker the owner of another item.
final _itemOwnerRequest = RegExp(
  r'^who (?:owns|owned|will own|is responsible for) (?:the )?([^,;?]+)',
  caseSensitive: false,
);
final _itemDeadlineRequest = RegExp(
  r'\b(?:when (?:is it due|does it need to be done)|'
  r'(?:what|when) is (?:its|the) deadline)\b',
  caseSensitive: false,
);
final _separateDutyRequest = RegExp(
  r'\bwhat (?:separate |other )?(?:action|task|commitment|duty) did (.+?) '
  r'(?:agree|commit|promise) to\b',
  caseSensitive: false,
);
final _currentChoiceRequest = RegExp(
  r'^(?:which|what) ([^,;?]+?) (?:(?:are we (?:using|going with)|'
  r'did we (?:choose|select|pick)) (?:now|currently)|'
  r'(?:is|are) (?:in use|selected|the current choice))\b',
  caseSensitive: false,
);
final _priorChoiceRequest = RegExp(
  r'\b(?:which|what) (?:choice|option|one|selection) (?:did it replace|'
  r'was replaced|was it replacing|came before it)\b',
  caseSensitive: false,
);
final _preservedDutyRequest = RegExp(
  r'\b(?:task|commitment|action|duty|obligation) '
  r'(?:still stands|stays? in effect|remains(?: in effect| unchanged)?)\b',
  caseSensitive: false,
);
final _itemDeadline = RegExp(
  '^(?:the )?($_recordName) (?:is due|must be (?:done|completed)) '
  r'(?:by )?([^.!?]+)[.!]?$',
  unicode: true,
  caseSensitive: false,
);
final _deadlineValue = RegExp(
  '\\b(?:${_weekdays.join('|')}|$_monthPattern|today|tomorrow|'
  r'\d{4}-\d{2}-\d{2})\b',
  caseSensitive: false,
);
final _noOwner = RegExp(
  r'^(?:nobody|no one) (?:took|accepted|has|assumed) (?:ownership|responsibility)'
  r'|^(?:it|this) (?:is|remains|was left) unassigned',
  caseSensitive: false,
);
final _explicitUnassigned = RegExp(
  '^(?:the )?($_recordName) (?:has no (?:owner|assignee)|'
  r'(?:is|remains|was left) unassigned)[.!]?$',
  caseSensitive: false,
  unicode: true,
);
final _commitment = RegExp(
  '^($_partyName) (?:will|committed to|agreed to) '
  r'([^.!?]+?)(?: (?:by|on|at|before|no later than) ([^.!?]+))?[.!]?$',
  unicode: true,
);
final _withdrawnCommitment = RegExp(
  '^($_partyName) (?:will not|will no longer|no longer has to|'
  r'is no longer expected to|is no longer going to) (.+?)[.!]?$',
  unicode: true,
);
final _notAuthoritative = RegExp(
  r'\b(?:not (?:approved|confirmed|adopted)|rejected|withdrawn|cancelled|canceled)\b',
  caseSensitive: false,
  unicode: true,
);
final _earlierChoice = RegExp(
  '^(?:We|$_partyName) (?:selected|chose|picked|approved) (?:the )?'
  '($_recordName) for (?:the )?($_recordName)[.!]?\$',
  unicode: true,
);
final _confirmedChoiceChange = RegExp(
  '^(?:(?:Correction: )?(?:Replace|We (?:are replacing|replaced)) '
  '(?:the )?($_recordName) with (?:the )?($_recordName) '
  'for (?:the )?($_recordName))[.!]?\$',
  unicode: true,
  caseSensitive: false,
);
final _onlyChoiceChange = RegExp(
  '^(?:the )?($_recordName) (?:decision|choice|selection) '
  r'(?:is|was) the only change[.!]?$',
  unicode: true,
  caseSensitive: false,
);
final _nonOperative = RegExp(
  r'\b(?:might|could|would|may|maybe|tentative(?:ly)?|proposed|draft|'
  r'example|simulat\w*|unconfirmed|cancel\w*|withdraw\w*|retract\w*)\b',
  caseSensitive: false,
);

typedef _CompoundOriginal = ({
  _TemporalStatement line,
  EvidenceExcerpt excerpt,
});

final class _CompoundClaims {
  _CompoundClaims(_QuestionClaimScope scope, Iterable<EvidenceExcerpt> sources)
    : item = _itemOwnerRequest.firstMatch(scope.request.trim()),
      duty = _itemDeadlineRequest.hasMatch(scope.request)
          ? _separateDutyRequest.firstMatch(scope.request)
          : null,
      choice = _priorChoiceRequest.hasMatch(scope.request)
          ? _currentChoiceRequest.firstMatch(scope.request.trim())
          : null {
    if (!applies) return;
    for (final excerpt in sources) {
      if (scope.meetingId != null && excerpt._meetingId != scope.meetingId) {
        continue;
      }
      for (final line in _writerStatements(excerpt)) {
        final clause = _claimClause(line);
        if (_reportedSpeech.hasMatch(line.quote) ||
            _recordCondition.hasMatch(clause)) {
          continue;
        }
        rows.putIfAbsent((
          _revisionKey(line.source),
          _originalStart(line),
          line.quote,
        ), () => (line: line, excerpt: excerpt));
      }
    }
    if (item != null && duty != null) _bindItem(item![1]!, duty![1]!);
    if (choice case final request?) {
      _bindChoice(request[1]!, _preservedDutyRequest.hasMatch(scope.request));
    }
  }

  final RegExpMatch? item, duty, choice;
  final rows = <((String, int, bool), int, String), _CompoundOriginal>{};
  final _facets = <String, List<_CompoundOriginal>>{};
  final _lines = <String>[];

  Iterable<(_CompoundOriginal, RegExpMatch)> _matching(RegExp pattern) sync* {
    for (final row in rows.values) {
      final clause = _claimClause(row.line);
      if (!_isAsserted(clause)) continue;
      if (pattern.firstMatch(clause) case final match?) yield (row, match);
    }
  }

  bool _isAsserted(String clause) =>
      !_nonOperative.hasMatch(clause) && !_recordNonassertion.hasMatch(clause);

  bool _timed(String? wording) =>
      wording != null &&
      (_deadlineValue.hasMatch(wording) || _recordClock.hasMatch(wording));

  bool _label(String wording, String requested) =>
      _recordLabel(wording) == _recordLabel(requested);

  bool _valueForItem(String value, String item) {
    final tokens = _scopeTokens(value);
    return tokens.length > 1 &&
        _recordLabel(value) != _recordLabel(item) &&
        (_mentionsRecord(value, item) || _mentionsRecord(item, value));
  }

  void _fact(String facet, String text, List<_CompoundOriginal> evidence) {
    _lines.add(text);
    _facets[facet] = evidence;
  }

  void _gap(String facet) => _lines.add(
    'I couldn’t verify $facet from the available meeting records.',
  );

  void _bindItem(String subject, String actor) {
    final deadlines = {
      for (final (row, match) in _matching(_itemDeadline))
        if (_label(match[1]!, subject) &&
            (_deadlineValue.hasMatch(match[2]!) ||
                _recordClock.hasMatch(match[2]!)))
          _recordLabel(match[2]!): row,
    };
    final unassigned = {
      for (final (row, match) in _matching(_explicitUnassigned))
        if (_label(match[1]!, subject)) row: <_CompoundOriginal>[row],
    };
    for (final (row, match) in _matching(_noOwner)) {
      if (match.end < _claimClause(row.line).length - 1) continue;
      final prior = _previousClaimStatement(row.line, row.excerpt);
      final event = prior == null
          ? null
          : _itemDeadline.firstMatch(_claimClause(prior))?[1];
      if (event != null &&
          _label(event, subject) &&
          deadlines.values.any(
            (deadline) =>
                _originalStart(deadline.line) == _originalStart(prior!) &&
                _sameOriginal(deadline.excerpt, row.excerpt),
          )) {
        unassigned[row] = [(line: prior!, excerpt: row.excerpt), row];
      }
    }
    final owners = {
      for (final row in rows.values)
        if (_recordFact(_claimClause(row.line)) case final fact?
            when _label(fact.subject, subject) &&
                _isAsserted(_claimClause(row.line)) &&
                fact.values.containsKey(_ClaimGap.owner))
          _recordLabel(fact.values[_ClaimGap.owner]!): row,
    };
    if (unassigned.isNotEmpty && owners.isEmpty) {
      _fact('owner', 'The $subject was unassigned.', unassigned.values.first);
    } else if (unassigned.isEmpty && owners.length == 1) {
      _fact('owner', owners.values.single.line.quote, [owners.values.single]);
    } else {
      _gap('who owns the $subject');
    }
    if (deadlines.length == 1) {
      final row = deadlines.values.single;
      _fact('deadline', row.line.quote, [row]);
    } else {
      _gap('the deadline for the $subject');
    }
    final duties = {
      for (final (row, match) in _matching(_commitment))
        if (_label(match[1]!, actor) &&
            !_mentionsRecord(match[2]!, _recordLabel(subject)) &&
            !_disputedCommitment(row, match))
          _recordLabel(_claimClause(row.line)): (row, match),
    };
    if (duties.length == 1) {
      final (duty, match) = duties.values.single;
      _fact('duty', duty.line.quote, [duty]);
      if (!_timed(match[3])) _gap('when that commitment is due');
    } else {
      _gap('the separate commitment and timing for $actor');
    }
  }

  void _bindChoice(String item, bool wantsDuty) {
    final changes = {
      for (final (row, match) in _matching(_confirmedChoiceChange))
        if (_valueForItem(match[1]!, item) &&
            _valueForItem(match[2]!, item) &&
            !_label(match[1]!, match[2]!))
          (
            _recordLabel(match[3]!),
            _recordLabel(match[1]!),
            _recordLabel(match[2]!),
          ): (
            row,
            match,
          ),
    };
    final earlier = _matching(
      _earlierChoice,
    ).where((entry) => _valueForItem(entry.$2[1]!, item)).toList();
    if (changes.length != 1) {
      _gap('the current $item and its predecessor');
      if (wantsDuty) _gap('which separate commitment still stands');
      return;
    }
    final (change, terms) = changes.values.single;
    final subject = terms[3]!;
    final candidates = earlier
        .where(
          (entry) =>
              _label(entry.$2[2]!, subject) && _label(entry.$2[1]!, terms[1]!),
        )
        .toList();
    // A choice elsewhere can be a decoy. Without a named transaction in the
    // question, require one coherent transaction in the opened material.
    if (earlier.any((entry) => !_label(entry.$2[2]!, subject)) ||
        earlier.any(
          (entry) =>
              !_label(entry.$2[1]!, terms[1]!) &&
              !_label(entry.$2[1]!, terms[2]!),
        )) {
      _gap('a unique current $item and predecessor');
      if (wantsDuty) _gap('which separate commitment still stands');
      return;
    }
    if (rows.values.any((row) {
      final clause = _claimClause(row.line);
      return _notAuthoritative.hasMatch(clause) &&
          _mentionsRecord(clause, _recordLabel(terms[2]!)) &&
          _mentionsRecord(clause, _recordLabel(subject));
    })) {
      _gap('a confirmed current $item');
      if (wantsDuty) _gap('which separate commitment still stands');
      return;
    }
    final previous = candidates.firstOrNull?.$1;
    _fact(
      'choice',
      'The record replaces ${terms[1]} with ${terms[2]} for the $subject.',
      [change, ?previous],
    );
    if (!wantsDuty) return;

    // The change and its limiting statement must share a continuous turn.
    // The earlier duty must share the original that established the old
    // choice. A nearby task in another section or another meeting cannot
    // inherit this continuity.
    final limit = _matching(_onlyChoiceChange)
        .where((entry) {
          final (row, match) = entry;
          return _label(match[1]!, item) &&
              _sameOriginal(row.excerpt, change.excerpt) &&
              _previousClaimStatement(row.line, row.excerpt)?.source ==
                  change.line.source &&
              _previousClaimStatement(row.line, row.excerpt)?.start ==
                  change.line.start;
        })
        .firstOrNull
        ?.$1;
    final duties = <String, (_CompoundOriginal, RegExpMatch)>{};
    if (previous != null &&
        limit != null &&
        previous.excerpt._meetingId != null &&
        previous.excerpt._meetingId == change.excerpt._meetingId) {
      for (final (duty, match) in _matching(_commitment)) {
        if (_sameOriginal(duty.excerpt, previous.excerpt) &&
            _previousClaimStatement(duty.line, duty.excerpt)?.start ==
                previous.line.start &&
            !_mentionsRecord(match[2]!, _recordLabel(item)) &&
            !_disputedCommitment(duty, match)) {
          duties[_recordLabel(_claimClause(duty.line))] = (duty, match);
        }
      }
    }
    if (duties.length == 1 && limit != null) {
      final (duty, match) = duties.values.single;
      _fact(
        'duty',
        'The separate commitment still stands: “${duty.line.quote}”',
        [duty, limit],
      );
      if (!_timed(match[3])) _gap('when that commitment is due');
    } else {
      _gap('which separate commitment still stands');
    }
  }

  bool _disputedCommitment(_CompoundOriginal original, RegExpMatch duty) {
    for (final row in rows.values) {
      final clause = _claimClause(row.line);
      if (_withdrawnCommitment.firstMatch(clause) case final withdrawal?
          when _label(withdrawal[1]!, duty[1]!) &&
              _mentionsRecord(withdrawal[2]!, _recordLabel(duty[2]!))) {
        return true;
      }
      if (row.excerpt._meetingId != original.excerpt._meetingId ||
          !_isAsserted(clause)) {
        continue;
      }
      if (_commitment.firstMatch(clause) case final other?
          when _label(other[2]!, duty[2]!) &&
              (!_label(other[1]!, duty[1]!) ||
                  (_timed(duty[3]) &&
                      _timed(other[3]) &&
                      !_label(other[3]!, duty[3]!)))) {
        return true;
      }
    }
    return false;
  }

  bool get applies => (item != null && duty != null) || choice != null;

  bool supports(_TemporalStatement line) => _facets.values.any(
    (evidence) => evidence.any(
      (row) =>
          _revisionKey(row.line.source) == _revisionKey(line.source) &&
          _originalStart(row.line) == _originalStart(line) &&
          row.line.quote == line.quote,
    ),
  );

  ({String text, List<SourceRef> refs}) release(
    void Function(SourceRef, String) narrow,
  ) {
    final refs = <String, SourceRef>{};
    for (final row in _facets.values.expand((evidence) => evidence)) {
      final line = row.line;
      final start = _originalStart(line);
      final ref = SourceRef(
        sourceId: line.source.sourceId,
        revision: line.source.revision,
        historical: line.source.historical,
        startUtf16: start,
        endUtf16: start + line.quote.length,
      );
      narrow(ref, line.quote);
      refs[_refKey(ref)] = ref;
    }
    return (text: _lines.join('\n\n'), refs: refs.values.toList());
  }
}

part of 'runtime.dart';

// Independent operational questions can share one project without sharing
// a predicate or a subject. Each facet below binds its own original.
enum _OperationalField {
  schedule,
  responsibility,
  delivery,
  reservations,
  action,
  originalDate,
  revisedDate,
}

typedef _OperationalRequest = ({
  _OperationalField field,
  String item,
  bool deadline,
});

typedef _OperationalRow = ({
  _CompoundOriginal original,
  _TemporalStatement? anchor,
  bool changes,
  String value,
});

final _operationalScope = RegExp(
  r'^(?:for|at|in|on) ([^,?!]+?)(?:, *| +(?=(?:how|who|what|when|which)\b))|\s+(?:for|at|in|on) ([^,?!]+)[?]$',
  caseSensitive: false,
);
final _operationalBoundary = RegExp(
  r'[,;] *(?:and +)?|[?!]\s+|\s+and\s+(?=(?:(?:by|on) )?(?:when|who|what|which)\b)',
  caseSensitive: false,
);
final _operationalOwner = RegExp(
  r'^who (?:handles?|owns?|has|(?:is|was) responsible for|(?:is|was) assigned to) (?:the )?(.+)$',
  caseSensitive: false,
);
final _operationalDelivery = RegExp(
  r'^who (?:(?:still )?owes|(?:is |will be )?(?:carrying|bringing|delivering|submitting|providing)) (?:the )?(.+)$',
  caseSensitive: false,
);
final _operationalSchedule = RegExp(
  r'^when (?:does|do|will) (?:the )?(.+?) (?:open|start|begin)(?: now)?$|'
  r'^what (?:opening|start) time did we (?:settle on|agree on|decide on) for (?:the )?(.+)$',
  caseSensitive: false,
);
final _reservationQuestion = RegExp(
  r'^how many ([\p{L}-]+(?: [\p{L}-]+)*?) (?:(?:are|were|have been) (?:reserved|booked)|did (.+?) (?:reserve|book))$',
  caseSensitive: false,
  unicode: true,
);
final _reservationCount = RegExp(
  r'^(?:has |have |had )?(?:reserved|booked) ([\w-]+) ([\p{L}-]+(?: [\p{L}-]+){0,3})[.!]?$|'
  r'^([\w-]+) ([\p{L}-]+(?: [\p{L}-]+){0,3}) (?:are|were|have been) (?:reserved|booked)[.!]?$',
  caseSensitive: false,
  unicode: true,
);
final _cardinal = RegExp(
  r'^(?:\d+|zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|'
  r'thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|'
  r'(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:-[a-z]+)?)$',
  caseSensitive: false,
);
// The question and source must share the predicate and the complete
// object. Limit the source to a named actor making a direct assertion.
final _actionQuestion = RegExp(
  r'^who (?:(?:is|will) )?(\w+) (?:the )?(.+)$',
  caseSensitive: false,
);
final _actionAssertion = RegExp(
  '^($_partyName) '
  r'(?:(?:will|is) )?([a-z]+) (?:the )?(.+?)[.!]?$',
  unicode: true,
);
final _notAction = RegExp(
  r'^(?:not|never|might|may|could|should|said|reported|suggested|asked|thinks?|probably|possibly)$',
  caseSensitive: false,
);
final _questionAnaphor = RegExp(r' (?:there|here)$', caseSensitive: false);
final _dateRevisionRequest = RegExp(
  r'^what (?:was the original date|date was (?:it|.+) originally scheduled for)'
  r'(?:,? and)?[ ,]+what(?: date)? (?:did it move to|was the revised date)$',
  caseSensitive: false,
);
final _dateSubjectRequest = RegExp(
  r'^(?:for|at|in|on) (?:the )?([^,]+), ',
  caseSensitive: false,
);
final _scheduledAssertion = RegExp(
  r'^(?:the )?(.+?) (?:was scheduled for|was originally set for|was originally planned for) (.+?)[.]$',
  caseSensitive: false,
);
final _rescheduledAssertion = RegExp(
  r'^(?:the )?(.+?) (?:was )?(?:moved|shifted|rescheduled) to (.+?)[.]$',
  caseSensitive: false,
);
final _dayMonthWithoutYear = RegExp(
  '^([0-9]{1,2}) ($_monthPattern)\$',
  caseSensitive: false,
);
final _explicitNoCustodian = RegExp(
  r'^(.+?) (?:has|have) no assigned custodian[.!]?$',
  caseSensitive: false,
);
final _custodianQuestion = RegExp(
  r'^who (?:now )?has (?:custody of|responsibility for) (?:the )?(.+)$',
  caseSensitive: false,
);
final _operationalDeadline = RegExp(
  r'^(?:when|on what day|by when)$',
  caseSensitive: false,
);
final _operationalAssignment = RegExp(
  '^($_partyName) '
  r'(?:handles?|owns?|is responsible for|is assigned to) (?:the )?(.+?)[.!]?$',
  unicode: true,
);
final _operationalDuty = RegExp(
  '^($_partyName) (?:must|will|agreed to|committed to|is to) '
  r'(?:carry|bring|deliver|submit|provide|file|send) (?:the )?(.+?)'
  r'(?: (?:on|by|at|before) ([^.!?]+))?[.!]?$',
  unicode: true,
);
final _operationalUnassigned = RegExp(
  r'^(?:no one|nobody) (?:has been|was|is) assigned (?:to )?(?:the )?(.+?)(?: yet)?[.!]?$',
  caseSensitive: false,
);
final _operationalClock = RegExp(
  r'^(?:change|move|shift|update) (?:the )?(.+?)(?: opening| start)? to (.+?)[.!]?$|'
  r'^(?:the )?(.+?) (?:will )?(?:open[s]?|start[s]?|begin[s]?) at (.+?)[.!]?$',
  caseSensitive: false,
);
final _scopePrefix = RegExp(
  r'^(?:for|at|in|on) (?:the )?',
  caseSensitive: false,
);
final _articlePrefix = RegExp(r'^the ', caseSensitive: false);

final class _OperationalFacets {
  _OperationalFacets(this.scope, Iterable<EvidenceExcerpt> originals) {
    if (scope.record.explicitAsOf ||
        _asksForTentativeTerms.hasMatch(scope.request) ||
        scope.names.length != 1 ||
        scope.meetingId != null) {
      return;
    }
    final question = scope.request.trim();
    final name = scope.names.single;
    final locator = _operationalScope.firstMatch(question);
    final normalizedName = _recordLabel(name);
    final parsed = <_OperationalRequest>[];
    var wording = question.replaceFirst(RegExp(r'\?$'), '');
    if (locator != null &&
        _recordLabel(locator[1] ?? locator[2]!) == normalizedName) {
      wording = locator[1] != null
          ? wording.substring(locator.end)
          : wording.substring(0, locator.start);
    } else if (!_mentionsRecord(question, normalizedName)) {
      return;
    }
    final dateSubject = _dateSubjectRequest.firstMatch(question);
    if (dateSubject != null &&
        _mentionsRecord(dateSubject[1]!, normalizedName)) {
      final clauses = question
          .substring(dateSubject.end)
          .replaceFirst(RegExp(r'\?$'), '')
          .split(_operationalBoundary);
      if (clauses.length >= 2 &&
          _dateRevisionRequest.hasMatch('${clauses[0]}, ${clauses[1]}')) {
        final event = _item(dateSubject[1]!, name);
        for (final field in [
          _OperationalField.originalDate,
          _OperationalField.revisedDate,
        ]) {
          parsed.add((field: field, item: event, deadline: false));
        }
        wording = clauses.skip(2).join(', ');
      }
    }
    for (final part
        in wording.isEmpty
            ? const <String>[]
            : wording.split(_operationalBoundary)) {
      final clause = part.trim();
      final owner =
          _operationalOwner.firstMatch(clause) ??
          _custodianQuestion.firstMatch(clause);
      if (owner case final match?
          when !clause.toLowerCase().startsWith('who has ') ||
              _custodianQuestion.hasMatch(clause)) {
        parsed.add((
          field: _OperationalField.responsibility,
          item: _item(match[1]!, name),
          deadline: false,
        ));
      } else if (_operationalDelivery.firstMatch(clause) case final match?) {
        parsed.add((
          field: _OperationalField.delivery,
          item: _item(match[1]!, name),
          deadline: false,
        ));
      } else if (_operationalSchedule.firstMatch(clause) case final match?) {
        parsed.add((
          field: _OperationalField.schedule,
          item: _item(match[1] ?? match[2]!, name),
          deadline: false,
        ));
      } else if (_reservationQuestion.firstMatch(clause) case final match?) {
        if (match[2] != null && _recordLabel(match[2]!) != normalizedName) {
          _fullyParsed = false;
          continue;
        }
        parsed.add((
          field: _OperationalField.reservations,
          item: _item(match[1]!, name),
          deadline: false,
        ));
      } else if (_operationalDeadline.hasMatch(clause) &&
          parsed.lastOrNull?.field == _OperationalField.delivery) {
        final past = parsed.removeLast();
        parsed.add((field: past.field, item: past.item, deadline: true));
      } else if (_actionQuestion.firstMatch(clause) case final match?
          when !_notAction.hasMatch(match[1]!)) {
        parsed.add((
          field: _OperationalField.action,
          item: _actionItem(match[1]!, match[2]!, name),
          deadline: false,
        ));
      } else {
        // Keep independently verified facets for structured release.
        // An incomplete parse cannot bypass the writer.
        _fullyParsed = false;
      }
    }
    if (parsed.isEmpty || parsed.any((request) => request.item.isEmpty)) return;
    _requested.addAll(parsed);
    for (final excerpt in originals) {
      for (final line in _writerStatements(excerpt)) {
        final clause = _claimClause(line);
        if (_reportedSpeech.hasMatch(line.quote) ||
            _nonOperative.hasMatch(clause) ||
            _recordCondition.hasMatch(clause)) {
          continue;
        }
        final direct = _anchors(clause, name);
        final preceding = _previousClaimStatement(line, excerpt);
        final anchor = direct ? null : preceding;
        if (!direct &&
            (anchor == null || !_anchors(_claimClause(anchor), name))) {
          continue;
        }
        final scoped = _scopeNames(clause);
        // A namesake mention elsewhere in a sentence cannot override a
        // neighboring project's assertion. A party in the predicate is OK.
        final body = direct ? _stripScope(clause, name) : clause;
        if (scoped.any(
          (other) =>
              _recordLabel(other) != normalizedName &&
              (_scopePrefix.hasMatch(body) ||
                  _scopeTokens(other).length > 1 &&
                      !_assignmentParty(body, other)),
        )) {
          continue;
        }
        if (body.contains(';') || _scopeContrast.hasMatch(body)) continue;
        for (final request in _requested) {
          final fact = _match(request, body, name);
          if (fact == null) {
            // An unparsed assertion about the same item might change the
            // answer. Keep the full writer path for that case.
            // The other half of a date revision is an independent fact.
            final siblingDate = switch (request.field) {
              _OperationalField.originalDate => _rescheduledAssertion,
              _OperationalField.revisedDate => _scheduledAssertion,
              _ => null,
            };
            if (siblingDate?.hasMatch(body) == true) continue;
            final mentionedItem = request.field == _OperationalField.action
                ? request.item.split(' ').skip(1).join(' ')
                : request.item;
            if (_mentionsRecord(body, mentionedItem) ||
                (request.field == _OperationalField.responsibility &&
                    _mentionsRequestedAction(body, request.item))) {
              _unresolved.add(request);
            }
            continue;
          }
          (_rows[request] ??= []).add((
            original: (line: line, excerpt: excerpt),
            anchor: anchor,
            changes: fact.$2,
            value: fact.$1,
          ));
        }
      }
    }
  }

  final _QuestionClaimScope scope;
  final _requested = <_OperationalRequest>{};
  bool _fullyParsed = true;
  final _rows = <_OperationalRequest, List<_OperationalRow>>{};
  final _unresolved = <_OperationalRequest>{};

  static bool _assignmentParty(String body, String name) =>
      (_operationalAssignment.firstMatch(body)?[1] ??
          _operationalDuty.firstMatch(body)?[1] ??
          _actionAssertion.firstMatch(body)?[1]) ==
      name;

  static String _item(String wording, String project) => _recordLabel(
    _stripScope(wording, project).replaceFirst(_questionAnaphor, ''),
  );

  static String _actionItem(String verb, String object, String project) {
    var action = verb.toLowerCase();
    if (action.endsWith('ies') && action.length > 4) {
      action = '${action.substring(0, action.length - 3)}y';
    } else if (action.endsWith('ing') && action.length > 5) {
      action = action.substring(0, action.length - 3);
      if (RegExp(r'([b-df-hj-np-tv-z])\1$').hasMatch(action)) {
        action = action.substring(0, action.length - 1);
      }
    } else if (action.endsWith('s') &&
        action.length > 3 &&
        !action.endsWith('ss')) {
      action = action.substring(0, action.length - 1);
    }
    return '$action ${_item(object, project)}';
  }

  static bool _anchors(String clause, String project) {
    if (!_mentionsRecord(clause, _recordLabel(project))) return false;
    final normalized = _scopeTokens(project);
    return !_scopeNames(clause).any((name) {
      final words = _scopeTokens(name);
      return words.length > normalized.length &&
          _mentionsRecord(name, _recordLabel(project));
    });
  }

  static String _stripScope(String text, String project) {
    final name = RegExp.escape(project);
    final scoped = RegExp(
      "^(?:(?:for|at|in|on) (?:the )?)?(?:the )?$name(?:['’]s)?[, ]+|"
      "\\s+(?:for|at|in|on) (?:the )?$name(?=[.!]?\$)",
      caseSensitive: false,
    );
    var result = text.replaceAll(scoped, '').trim();
    // An imperative's direct object can contain the project possessive.
    result = result.replaceFirstMapped(
      RegExp(
        "^(change|move|shift|update) (?:the )?$name(?:['’]s)? ",
        caseSensitive: false,
      ),
      (m) => '${m[1]} ',
    );
    return result.replaceFirst(_articlePrefix, '');
  }

  (String, bool)? _match(
    _OperationalRequest request,
    String body,
    String name,
  ) {
    bool same(String value) => _item(value, name) == request.item;
    bool sameTask(String value) =>
        same(value) || _sameAction(_item(value, name), request.item);
    switch (request.field) {
      case _OperationalField.schedule:
        final clock = _operationalClock.firstMatch(body);
        if (clock == null || !same(clock[1] ?? clock[3]!)) return null;
        final value = clock[2] ?? clock[4]!;
        if (_recordClock.stringMatch(value) != value) return null;
        return (value, clock[1] != null);
      case _OperationalField.responsibility:
        final assignment = _operationalAssignment.firstMatch(body);
        if (assignment != null && sameTask(assignment[2]!)) {
          return (assignment[1]!, false);
        }
        final unassigned =
            (_operationalUnassigned.firstMatch(body) ??
            _explicitUnassigned.firstMatch(body) ??
            _explicitNoCustodian.firstMatch(body));
        if (unassigned != null && sameTask(unassigned[1]!)) {
          return ('unassigned', false);
        }
      case _OperationalField.delivery:
        final duty = _operationalDuty.firstMatch(body);
        if (duty != null && same(duty[2]!)) {
          return (
            '${duty[1]}${request.deadline ? ' ${duty[3] ?? ''}' : ''}'.trim(),
            false,
          );
        }
      case _OperationalField.action:
        final assertion = _actionAssertion.firstMatch(body);
        if (assertion != null &&
            !_notAction.hasMatch(assertion[2]!) &&
            _actionItem(assertion[2]!, assertion[3]!, name) == request.item) {
          return (assertion[1]!, false);
        }
      case _OperationalField.originalDate:
      case _OperationalField.revisedDate:
        final date =
            (request.field == _OperationalField.originalDate
                    ? _scheduledAssertion
                    : _rescheduledAssertion)
                .firstMatch(body);
        if (date != null && same(date[1]!)) {
          final wording = date[2]!;
          final dayFirst = _dayMonthWithoutYear.firstMatch(wording);
          final calendarWording = dayFirst == null
              ? wording
              : '${dayFirst[2]} ${dayFirst[1]}';
          if (_parseTemporalDate(calendarWording, null).$1 != null) {
            return (wording, false);
          }
        }
      case _OperationalField.reservations:
        final count = _reservationCount.firstMatch(body);
        if (count != null && same(count[2] ?? count[4]!)) {
          final amount = count[1] ?? count[3]!;
          if (_cardinal.hasMatch(amount)) return (amount, false);
        }
    }
    return null;
  }

  _OperationalRow? _resolved(_OperationalRequest request) {
    if (_unresolved.contains(request)) return null;
    final rows = _rows[request] ?? const [];
    final viable = rows.where((row) {
      final stamp = row.original.excerpt._recordedAt;
      return !rows.any((other) {
        final next = other.original.excerpt._recordedAt;
        return other.changes &&
            stamp != null &&
            next != null &&
            next.isAfter(stamp);
      });
    }).toList();
    return viable.map((row) => row.value.toLowerCase()).toSet().length == 1
        ? viable.first
        : null;
  }

  bool get complete =>
      _fullyParsed &&
      _requested.isNotEmpty &&
      _requested.any((request) => _resolved(request) != null) &&
      _requested.every((request) {
        final row = _resolved(request);
        if (row == null) {
          return request.field == _OperationalField.reservations &&
              !_unresolved.contains(request) &&
              !_rows.containsKey(request);
        }
        if (!request.deadline) return true;
        final clause = _claimClause(row.original.line);
        return _deadlineValue.hasMatch(clause) || _recordClock.hasMatch(clause);
      });

  static bool _mentionsRequestedAction(String body, String item) {
    final nominal = _nominalAction.firstMatch(item);
    if (nominal == null) return false;
    final object = RegExp.escape(nominal[1]!);
    final action = RegExp.escape(nominal[2]!);
    return RegExp(
      '\\b$action(?:s|es|ed|ing)? (?:the )?$object\\b',
      caseSensitive: false,
    ).hasMatch(body);
  }

  static final _nominalAction = RegExp(r'^(.+) (\w+?)(?:ion|ment)$');

  // Compare an action and its nominal form without dropping any object
  // words. Keep order within the object phrase.
  static bool _sameAction(String a, String b) {
    final action = RegExp(r'^(\w+) (?:the )?(.+)$').firstMatch(a);
    final noun = _nominalAction.firstMatch(b);
    return action != null &&
        noun != null &&
        action[1] == noun[2] &&
        action[2] == noun[1];
  }

  String? get missingReservationCount {
    final missing = _requested
        .where(
          (request) =>
              request.field == _OperationalField.reservations &&
              _resolved(request) == null,
        )
        .singleOrNull;
    if (missing == null) return null;
    return 'how many ${missing.item} were reserved for ${scope.names.single}';
  }

  _OperationalRow? unassignment(_TemporalStatement line) {
    for (final request in _requested) {
      if (request.field != _OperationalField.responsibility) continue;
      final row = _resolved(request);
      if (row?.value == 'unassigned' &&
          _sameStatement(row!.original.line, line)) {
        return row;
      }
    }
    return null;
  }

  static bool _sameStatement(_TemporalStatement a, _TemporalStatement b) =>
      _refKey(a.source) == _refKey(b.source) &&
      a.start == b.start &&
      a.quote == b.quote;

  bool supports(_TemporalStatement line) => _requested.any((request) {
    final row = _resolved(request);
    return row != null && _sameStatement(row.original.line, line);
  });

  SourceRef cite(
    _OperationalRow row,
    void Function(SourceRef, String)? recordCitation,
  ) {
    final (line: line, excerpt: excerpt) = row.original;
    final start = row.anchor?.start ?? line.start!;
    final end = line.start! + line.quote.length;
    final quote = excerpt.text.substring(start, end);
    final source = SourceRef(
      sourceId: line.source.sourceId,
      revision: line.source.revision,
      historical: line.source.historical,
      startUtf16: excerpt.source.startUtf16! + start,
      endUtf16: excerpt.source.startUtf16! + end,
    );
    recordCitation?.call(source, quote);
    return recordCitation == null ? line.source : source;
  }

  _ReleasedTemporal release(void Function(SourceRef, String) recordCitation) {
    final text = <String>{};
    final refs = <SourceRef>[];
    for (final request in _requested) {
      final row = _resolved(request);
      if (row == null) {
        text.add(
          'I couldn’t verify how many ${request.item} were reserved '
          'for ${scope.names.single} from the available records.',
        );
        continue;
      }
      refs.add(cite(row, recordCitation));
      text.add(row.original.line.quote);
    }
    return (text: text.join('\n\n'), refs: refs);
  }
}

// A distributed assignment has a separate evidence slot for each requested
// entity. A group name can discover members but cannot stand in for one.
final _collectiveDuty = RegExp(
  r'\b(both|each of the) ([^,.!?]+?) (?:sites|branches|locations|projects)\b',
  caseSensitive: false,
);
final _distributedItem = RegExp(
  r'^(?:the )?([^.!?]+?) (?:are|is) (?:needed|required|due)\b',
  caseSensitive: false,
);
final _dutyReference = RegExp(
  r'^(?:them|it|each(?: (?:set|one|copy))?|the same(?: (?:set|item))?)$',
  caseSensitive: false,
);

final _dutyBoundary = RegExp(r'[.!?]\s+');
final _dutyScopeConnector = RegExp(
  r' (?:for|at|in|on|across|to) $',
  caseSensitive: false,
);

(String, String)? _dutyClause(String text) {
  final clause = text.trim().replaceFirst(RegExp(r'[?!.]$'), '');
  final match = _actionQuestion.firstMatch(clause);
  return match == null || _notAction.hasMatch(match[1]!)
      ? null
      : (match[1]!, match[2]!);
}

(String, String)? _dutyParts(String text) => text
    .split(_dutyBoundary)
    .expand((sentence) => sentence.split(_operationalBoundary))
    .map(_dutyClause)
    .nonNulls
    .singleOrNull;

String? _resolveDutyFollowUp(String query, String? previous) {
  if (previous == null || _requestedScopeNames(query).length != 1) return null;
  final locator = _operationalScope.firstMatch(query.trim());
  final project = locator?[1] ?? locator?[2];
  if (locator == null || project == null) return null;
  final current =
      (locator[1] == null
              ? query.substring(0, locator.start)
              : query.substring(locator.end))
          .replaceFirst(RegExp(r'^(?:and|so) ', caseSensitive: false), '');
  final parts = _dutyParts(current);
  if (parts == null || !_dutyReference.hasMatch(parts.$2)) return null;
  final prior = _dutyParts(previous);
  if (prior == null ||
      _dutyReference.hasMatch(prior.$2) ||
      _OperationalFacets._actionItem(parts.$1, '', '') !=
          _OperationalFacets._actionItem(prior.$1, '', '')) {
    return null;
  }
  final oldProject = _operationalScope.firstMatch(previous);
  final object = oldProject?[2] == null
      ? prior.$2
      : _OperationalFacets._stripScope(prior.$2, oldProject![2]!);
  return 'Who ${parts.$1} the $object at $project?';
}

_ReleasedTemporal? _distributedDuties(
  _QuestionClaimScope scope,
  Iterable<EvidenceExcerpt> excerpts, {
  required void Function(SourceRef, String) recordCitation,
}) {
  final request = scope.request;
  final group = _collectiveDuty.firstMatch(request);
  if (scope.meetingId != null ||
      scope.record.explicitAsOf ||
      _asksForTentativeTerms.hasMatch(request)) {
    return null;
  }
  final names = <String>{};
  final (String, String) parts;
  String object;
  if (group != null) {
    final clauses = request.trim().split(_dutyBoundary);
    if (clauses.length > 2) return null;
    final duty = _dutyClause(clauses.last);
    if (duty == null || _operationalBoundary.hasMatch(clauses.last)) {
      return null;
    }
    parts = duty;
    final normalizedGroup = _scopeTokens(group[2]!);
    if (normalizedGroup.isEmpty) return null;
    if (_dutyReference.hasMatch(parts.$2)) {
      if (clauses.length != 2 || !_collectiveDuty.hasMatch(clauses.first)) {
        return null;
      }
      final antecedent = _distributedItem.firstMatch(clauses.first)?[1];
      if (antecedent == null) return null;
      object = antecedent;
    } else {
      final attached = _collectiveDuty.firstMatch(parts.$2);
      if (clauses.length != 1 ||
          attached == null ||
          attached.end != parts.$2.length) {
        return null;
      }
      final prefix = parts.$2.substring(0, attached.start);
      if (!_dutyScopeConnector.hasMatch(prefix)) return null;
      object = prefix.replaceFirst(_dutyScopeConnector, '');
    }
    for (final excerpt in excerpts) {
      for (final line in _writerStatements(excerpt)) {
        for (final name in _scopeNames(_claimClause(line))) {
          final words = _scopeTokens(name);
          if (words.length > normalizedGroup.length &&
              words.take(normalizedGroup.length).join(' ') ==
                  normalizedGroup.join(' ')) {
            names.add(name);
          }
        }
      }
    }
    if (group[1]!.toLowerCase() == 'both' && names.length > 2) return null;
  } else {
    final locator = _operationalScope.firstMatch(request);
    final raw = locator?[1] ?? locator?[2];
    if (locator == null || raw == null || scope.names.length < 2) return null;
    final predicate = locator[1] == null
        ? request.substring(0, locator.start)
        : request.substring(locator.end);
    if (_operationalBoundary.hasMatch(predicate) ||
        _dutyBoundary.hasMatch(predicate)) {
      return null;
    }
    final duty = _dutyClause(predicate);
    if (duty == null) return null;
    parts = duty;
    object = parts.$2;
    // Every member must appear in the scope phrase.
    final members = raw.split(
      RegExp(r'\s+(?:and|as well as)\s+', caseSensitive: false),
    );
    if (members.length != scope.names.length ||
        !members.every((member) => scope.names.contains(member.trim()))) {
      return null;
    }
    names.addAll(members.map((member) => member.trim()));
  }
  if (names.isEmpty ||
      names.length > _maxSelectedStatements ||
      object.trim().isEmpty) {
    return null;
  }
  final text = <String>[];
  final refs = <SourceRef>[];
  for (final name in names) {
    final facets = _OperationalFacets(
      _QuestionClaimScope('For $name, who ${parts.$1} the $object?'),
      excerpts,
    );
    final field = facets._requested.singleOrNull;
    final row = field == null ? null : facets._resolved(field);
    if (row == null) {
      text.add('I couldn’t verify who ${parts.$1} the $object for $name.');
    } else {
      text.add('$name — ${_claimClause(row.original.line)}');
      refs.add(facets.cite(row, recordCitation));
    }
  }
  if (group != null && group[1]!.toLowerCase() == 'both' && names.length == 1) {
    text.add(
      'I couldn’t verify who ${parts.$1} the $object at the other ${group[2]} site.',
    );
  }
  return (text: text.join('\n\n'), refs: refs);
}

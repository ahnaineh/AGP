part of 'runtime.dart';

// Independent operational questions can share one project without sharing
// a predicate or a subject. Each facet below binds its own original.
enum _OperationalField { schedule, responsibility, delivery }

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
  r'^(?:for|at|in|on) ([^,?!]+), *|\s+(?:for|at|in|on) ([^,?!]+)[?]$',
  caseSensitive: false,
);
final _operationalBoundary = RegExp(
  r'[,;] *(?:and +)?|\s+and\s+(?=(?:(?:by|on) )?(?:when|who|what|which)\b)',
  caseSensitive: false,
);
final _operationalOwner = RegExp(
  r'^who (?:handles?|owns?|(?:is|was) responsible for|(?:is|was) assigned to) (?:the )?(.+)$',
  caseSensitive: false,
);
final _operationalDelivery = RegExp(
  r'^who (?:(?:still )?owes|(?:is |will be )?(?:bringing|delivering|submitting|providing)) (?:the )?(.+)$',
  caseSensitive: false,
);
final _operationalSchedule = RegExp(
  r'^when (?:does|do|will) (?:the )?(.+?) (?:open|start|begin)(?: now)?$|'
  r'^what (?:opening|start) time did we (?:settle on|agree on|decide on) for (?:the )?(.+)$',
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
  r'(?:bring|deliver|submit|provide|file|send) (?:the )?(.+?)'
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
    for (final part in wording.split(_operationalBoundary)) {
      final clause = part.trim();
      if (_operationalOwner.firstMatch(clause) case final match?) {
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
      } else if (_operationalDeadline.hasMatch(clause) &&
          parsed.lastOrNull?.field == _OperationalField.delivery) {
        final past = parsed.removeLast();
        parsed.add((field: past.field, item: past.item, deadline: true));
      } else {
        // Unparsed conjuncts retain the normal writer/release path.
        return;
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
            if (_mentionsRecord(body, request.item)) _unresolved.add(request);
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
  final _rows = <_OperationalRequest, List<_OperationalRow>>{};
  final _unresolved = <_OperationalRequest>{};

  static bool _assignmentParty(String body, String name) =>
      (_operationalAssignment.firstMatch(body)?[1] ??
          _operationalDuty.firstMatch(body)?[1]) ==
      name;

  static String _item(String wording, String project) =>
      _recordLabel(_stripScope(wording, project));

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
    switch (request.field) {
      case _OperationalField.schedule:
        final clock = _operationalClock.firstMatch(body);
        if (clock == null || !same(clock[1] ?? clock[3]!)) return null;
        final value = clock[2] ?? clock[4]!;
        if (_recordClock.stringMatch(value) != value) return null;
        return (value, clock[1] != null);
      case _OperationalField.responsibility:
        final assignment = _operationalAssignment.firstMatch(body);
        if (assignment != null && same(assignment[2]!)) {
          return (assignment[1]!, false);
        }
        final unassigned =
            (_operationalUnassigned.firstMatch(body) ??
            _explicitUnassigned.firstMatch(body));
        if (unassigned != null && same(unassigned[1]!)) {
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
      _requested.isNotEmpty &&
      _requested.every((request) {
        final row = _resolved(request);
        if (row == null) return false;
        if (!request.deadline) return true;
        final clause = _claimClause(row.original.line);
        return _deadlineValue.hasMatch(clause) || _recordClock.hasMatch(clause);
      });

  bool supports(_TemporalStatement line) => _requested.any((request) {
    final row = _resolved(request);
    return row != null &&
        _refKey(row.original.line.source) == _refKey(line.source) &&
        row.original.line.start == line.start &&
        row.original.line.quote == line.quote;
  });

  _ReleasedTemporal release(void Function(SourceRef, String) recordCitation) {
    final text = <String>{};
    final refs = <SourceRef>[];
    for (final request in _requested) {
      final row = _resolved(request)!;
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
      recordCitation(source, quote);
      refs.add(source);
      text.add(line.quote);
    }
    return (text: text.join('\n\n'), refs: refs);
  }
}

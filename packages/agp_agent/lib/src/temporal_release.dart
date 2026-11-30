part of 'runtime.dart';

const _inlineSelection =
    'In memory_search.excerpts, parts are verbatim text in reading order. '
    'A pair [ID, text] marks selectable text. Plain strings are context only.';
const _listSelection =
    'Use IDs from memory_search.statements. Each names verbatim text from '
    'an original excerpt (excerpt_index is zero-based).';

const _currentDecisionInstructions =
    'For current decisions, read the full original excerpts before answering. '
    'Use the operative decision, instruction, or correction for the same subject '
    'and scope. A proposal or a draft repeating it does not establish policy. '
    'A later suggestion does not replace a decision. If accounts conflict '
    'and the originals do not resolve them, state the disagreement. If a final '
    'decision is unverified, say what the originals do establish and name the gap. '
    'Cite the IDs supporting the operative terms or disagreement. If decisive '
    'text has no selectable ID, seek a selectable passage or explain the limit. ';

String _statementInstructions({
  required bool compact,
  required _QuestionClaimScope scope,
}) =>
    'For an archive answer, return JSON {"claims":[{"kind":"paraphrase","evidence":["<statement ID>"]}],"gaps":[]}. '
    '${compact ? _inlineSelection : _listSelection} '
    'Use up to six IDs. Paraphrase uses one ID. Report quotes originals. '
    'For linked_location select three IDs in order: assignment naming the event, '
    'replacement pointer, matching confirmation. For occurrence, non_occurrence or event_date, '
    'cite one explicit original about the named event. Recording dates do not date events. '
    'Gaps are strings: completion_date, event_date, occurrence, decision, answer. '
    '${scope.currentStatus || scope.record.typed ? _facetGaps : ''}'
    'If no relevant fact is supported: {"claims":[],"gaps":["answer"]}. '
    '${scope.record.typed ? 'Select each supported field for the requested subject. ' : 'Exclude unrelated entities. '}'
    'Keep relevant partials. Select named duties, deadlines, and explicit '
    'unassignment independently. In subject-linked originals, verify the '
    'adjacent wording binds the duty to the requested project. IDs marked '
    'needs_subject_link lack a verified binding for ordinary reports. '
    'Child prose and open questions guide selection only. '
    '${scope.currentStatus || _asksCurrentDecision(scope.request) ? _currentDecisionInstructions : ''}'
    '${scope.currentStatus ? _currentStatusInstructions : ''}'
    'Conversation JSON: {"text":"reply","evidence":[]}.';

const _currentStatusInstructions =
    'Treat current_status_review as the scope of search. Read newer and '
    'earlier records together. Cite independent requested facts that remain '
    'in force, including a later statement preserving an earlier term when '
    'both are needed. Report what changed separately from what stayed in effect. ';

const _facetGaps =
    'Account for each requested facet with evidence or a gap. '
    'Specific gaps include location, time, quantity, capacity, signer, approver, owner, supervisor, assignee. ';

const _maxSelectedStatements = 6;
const _maxOfferedStatements = 48;
const _maxStatementLength = 420;

SchemanticType<Object?> _statementSelectionSchema(Iterable<String> ids) =>
    SchemanticType.from<Object?>(
      jsonSchema: {
        'type': 'object',
        'additionalProperties': false,
        'required': ['text', 'evidence'],
        'properties': {
          'text': {'type': 'string'},
          'evidence': {
            'type': 'array',
            'maxItems': _maxSelectedStatements,
            'items': {'type': 'string', 'enum': ids.toList()},
          },
        },
      },
      parse: (value) => value,
    );

String _newStatementScope() {
  final random = Random.secure();
  return base64Url.encode(List.generate(12, (_) => random.nextInt(256)));
}

const _temporalAbstention =
    'I couldn’t verify the event timeline from the original passages available for this answer.';
const _occurrenceLimit =
    'I couldn’t verify that the event happened from the original passages available for this answer.';
const _archiveAnswerLimit =
    'I couldn’t verify an answer from the original meeting passages I found.';

String _releaseLegacyReports(String draft, Iterable<String> originals) {
  final quotes = originals.toSet();
  if (quotes.contains(draft)) return draft;
  if (quotes.isEmpty) return _archiveAnswerLimit;
  return quotes.map((quote) => 'Original excerpt: “$quote”').join('\n\n');
}

final _occurrenceQuestion = RegExp(
  r'\b(?:when|(?:what|which) (?:date|day|year)|did|has|have|had|was|were)\b[^?\n]*'
  r'\b(?:happen(?:ed)?|occur(?:red)?|(?:take|took|taken) place|'
  r'(?:was |been )?(?:held|completed|carried out)|(?:go|went|gone) ahead)\b|'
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
final _authorizationQuestion = RegExp(
  r'^\s*(?:what|which|who)\b[^?\n]*\b(?:approve[ds]?|authoriz(?:e|ed))\b',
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
      _historyQuestion.hasMatch(question) ||
      _dateQuestion.hasMatch(question) ||
      _namedDecisionTopic(question, null) != null;
  return (usedArchive &&
          (occurrence || history || _temporalProse.hasMatch(draft))) ||
      ((occurrence || history) &&
          _archiveQuestion.hasMatch(question) &&
          !isPersonalMemoryReferentClarification(question));
}

final _currentDecisionQuestion = RegExp(
  r'\b(?:current|currently|still|now|final decision|settled|in effect|'
  r'(?:later|new) (?:decision|rule|policy)|have we decided|did we decide)\b|'
  r'^\s*(?:so )?(?:can|may|should) (?!you\b)',
  caseSensitive: false,
);
final _asksForTentativeTerms = RegExp(
  r'\b(?:what|which) (?:(?:was|were|is|are) )?'
  r'(?:(?:the|still|current|earlier|initial|original) )*'
  r'(?:proposed|suggested|proposals?|drafts?|suggestions?)\b',
  caseSensitive: false,
);
final _tentativeOpening = RegExp(
  r"^(?:for [^,.!?]+,\s*)?(?:let['’]s|(?:i|we) (?:propose|suggest)|"
  r"how about|what if|could we|(?:the )?(?:draft|proposal) (?:says|lists|has))\b",
  caseSensitive: false,
);
final _decisionInSameStatement = RegExp(
  r'\b(?:agreed|approved|adopted|confirmed|decided|voted|go with|settle on|stick with)\b',
  caseSensitive: false,
);

bool _asksCurrentDecision(String question) =>
    _currentDecisionQuestion.hasMatch(question) &&
    !_asksForTentativeTerms.hasMatch(question);

String _releaseCurrentDecision(
  String question,
  String draft,
  List<_TemporalStatement> selected,
) {
  if (selected.isEmpty || !_asksCurrentDecision(question)) {
    return draft;
  }
  final onlyTentative = selected.every((line) {
    final clause = line.quote.substring(_speakerPrefix(line.quote)?.end ?? 0);
    return _tentativeOpening.hasMatch(clause) &&
        !_decisionInSameStatement.hasMatch(clause);
  });
  if (!onlyTentative) return draft;

  // Selected suggestions alone cannot justify a claim about the operative
  // decision. Preserve their value without treating other passages as cited.
  return [
    'I couldn’t verify a final decision from the passages cited for this answer.',
    for (final quote in selected.map((line) => line.quote).toSet())
      'Original excerpt: “$quote”',
  ].join('\n\n');
}

typedef _ReleasedTemporal = ({String text, List<SourceRef> refs});

enum _ClaimGap {
  eventDate('event_date', 'the requested event date'),
  completionDate('completion_date', 'the requested completion date'),
  occurrence('occurrence', 'whether the event occurred'),
  decision('decision', 'the operative decision'),
  signer('signer', 'who signed'),
  approver('approver', 'who gave approval'),
  owner('owner', 'who owns the requested item'),
  supervisor('supervisor', 'who supervises it'),
  capacity('capacity', 'the requested capacity'),
  quantity('quantity', 'the agreed quantity'),
  assignee('assignee', 'a named assignee'),
  location('location', 'the requested location'),
  time('time', 'the requested time'),
  answer('answer', 'the full answer');

  const _ClaimGap(this.wireName, this.label);
  final String wireName;
  final String label;
}

_ClaimGap _parseClaimGap(Object? wire) {
  // Accept the structured shape seen on the wire. Model prose in its optional
  // reason never controls release, citations, or run status.
  final Object? kind;
  if (wire is Map<String, dynamic>) {
    _keys(wire, ['kind', 'reason']);
    if (wire.containsKey('reason')) {
      final reason = wire['reason'];
      if (reason is! String || reason.length > 512) {
        throw const FormatException('Invalid archive claim gap reason');
      }
    }
    kind = wire['kind'];
  } else {
    kind = wire;
  }
  return _ClaimGap.values.firstWhere(
    (candidate) => candidate.wireName == kind,
    orElse: () => throw const FormatException('Unknown archive claim gap'),
  );
}

_ReleasedTemporal _releaseClaims(
  Map<String, dynamic> value,
  Map<String, _TemporalStatement> offered,
  Map<String, EvidenceExcerpt> delivered,
  _QuestionClaimScope scope, {
  void Function(SourceRef, String)? onNarrowCitation,
  _OnPresentationEvidence? onPresentationEvidence,
}) {
  final question = scope.question;
  final currentStatus = scope.currentStatus;
  final datedRecords =
      currentStatus &&
      delivered.values.map((e) => e._meetingId).nonNulls.toSet().length > 1;
  _keys(value, ['claims', 'gaps']);
  final claims = value['claims'] as List<Object?>;
  final gaps = (value['gaps'] as List<Object?>).map(_parseClaimGap).toSet();
  if (claims.length > _maxSelectedStatements ||
      (claims.isEmpty && gaps.isEmpty)) {
    throw const FormatException('Invalid archive claim reply');
  }

  final lines = <String>{};
  final supported = <_ClaimGap>{};
  final refs = <SourceRef>[];
  final scopedRecords = _RecordRelease(
    scope: scope,
    originals: delivered,
    offered: offered,
  );
  final facets = scope.facets;
  final requested = scopedRecords.requested.difference(facets.fields);
  if (facets.fields.contains(_ClaimGap.eventDate) &&
      !_recordClock.hasMatch(question) &&
      !RegExp(
        r'\b(?:time|hour|clock)\b',
        caseSensitive: false,
      ).hasMatch(question)) {
    requested.remove(_ClaimGap.time);
    gaps.remove(_ClaimGap.time);
  }
  final operational = _OperationalFacets(scope, delivered.values);
  final excerptsToRelease =
      <
        String,
        ({
          _TemporalStatement line,
          bool paraphrase,
          bool report,
          String? proposed,
        })
      >{};
  var withheld = false;
  final peers = <String, List<_TemporalStatement>>{};
  final linkedContext = <String, List<_ArchiveContextLine>>{};
  var selectionCount = 0;
  for (final claim in claims) {
    final item = _object(claim);
    final kind = item['kind'];
    final paraphrase = kind == 'paraphrase';
    _keys(item, ['kind', 'evidence', if (paraphrase) 'text']);
    final proposed = item['text'] as String?;
    final report = kind == 'report';
    final linked = kind == 'linked_location';
    final status = switch (kind) {
      'occurrence' || 'event_date' => _TemporalStatus.occurred,
      'non_occurrence' => _TemporalStatus.denied,
      'report' || 'paraphrase' || 'linked_location' => null,
      _ => throw const FormatException('Unknown archive claim kind'),
    };
    final ids = item['evidence'] as List<Object?>;
    selectionCount += ids.length;
    if (ids.isEmpty ||
        selectionCount > _maxSelectedStatements ||
        (!report && ids.length != (linked ? 3 : 1))) {
      throw const FormatException('Invalid archive claim evidence');
    }
    final statements = <_TemporalStatement>[];
    for (final id in ids.cast<String>()) {
      final original = offered[id];
      if (original == null) throw const AgentFailure('unread_evidence');
      final line = _presentStatement(original, delivered);
      if (line == null) throw const AgentFailure('unsupported_claim');
      statements.add(line);
      if (status != null) {
        final event = line.event;
        if (line.status != status ||
            event == null ||
            (kind == 'event_date' && line.date?.year == null)) {
          throw const AgentFailure('unsupported_claim');
        }
        if (!_namesClaimEvent(question, event)) {
          throw const AgentFailure('claim_scope_mismatch');
        }
        if (gaps.contains(_ClaimGap.occurrence) ||
            (status == _TemporalStatus.occurred &&
                line.date?.year != null &&
                (gaps.contains(_ClaimGap.eventDate) ||
                    gaps.contains(_ClaimGap.completionDate)))) {
          throw const AgentFailure('claim_conflict');
        }
        final sameEvent = peers.putIfAbsent(
          event,
          () => delivered.values
              .expand(_writerStatements)
              .where((candidate) => candidate.event == event)
              .map((candidate) => _presentStatement(candidate, delivered))
              .nonNulls
              .toList(),
        );
        final reports = sameEvent.where(
          (peer) => peer.status == _TemporalStatus.occurred,
        );
        final denials = sameEvent.where(
          (peer) => peer.status == _TemporalStatus.denied,
        );
        if (status == _TemporalStatus.occurred
            ? _differentDates(reports).isNotEmpty ||
                  _differentWeekdays(reports) ||
                  denials.any((peer) => _contradictsOccurrence(line, peer))
            : reports.any((peer) => _contradictsOccurrence(peer, line))) {
          throw const AgentFailure('claim_conflict');
        }
      }
    }
    if (linked) {
      // Verify the chain even when a canonical disagreement overrides it.
      final location = _releaseLinkedLocation(question, statements, delivered);
      if (scopedRecords.disagreement(_ClaimGap.location) != null ||
          (scopedRecords.canonical &&
              (scope.record.explicitAsOf ||
                  statements.any(
                    (line) => _effectiveDate(_claimClause(line)) != null,
                  )))) {
        continue;
      }
      lines.add(location);
      supported.add(_ClaimGap.location);
      refs.addAll(statements.map((line) => line.source));
      continue;
    }
    for (final (index, line) in statements.indexed) {
      final excerpt = delivered[_refKey(line.source)]!;
      final provedWithdrawal =
          paraphrase &&
          _scopedWithdrawal(line, excerpt, scope) &&
          _withdrawnAssignment.hasMatch(_claimClause(line));
      final id = ids[index] as String;
      final inScope =
          status != null ||
          scope.supports(line, excerpt) ||
          ((paraphrase || report) && operational.unassignment(line) != null);
      if (paraphrase || report) {
        final context = _linkedArchiveContext(
          line,
          excerpt,
          scope,
          delivered.values,
        );
        if (context.isNotEmpty) linkedContext[id] = context;
      }
      if (!inScope && !linkedContext.containsKey(id) && !provedWithdrawal) {
        withheld = true;
        continue;
      }
      excerptsToRelease.putIfAbsent(
        ids[index] as String,
        () => (
          line: line,
          paraphrase: paraphrase,
          report: report,
          proposed: proposed,
        ),
      );
    }
  }
  // The writer's IDs have now passed the usual protocol and provenance checks.
  // Resolve explicit ordinary slots against all opened originals so a writer
  // omission or a competing value cannot silently decide the result.
  if (_IndependentProperties.parse(scope) case final properties?
      when onPresentationEvidence == null &&
          gaps.every((gap) => gap == _ClaimGap.answer) &&
          claims.every(
            (claim) =>
                const {'report', 'paraphrase'}.contains(_object(claim)['kind']),
          )) {
    return properties.release(delivered, scope, onNarrowCitation);
  }

  final renderedRecords = <(_ClaimGap, String)>{};
  SourceRef citeRecord(_RecordOffer row, Set<_ClaimGap> facets, String quote) {
    final line = row.line;
    final fact = row.fact;
    final excerpt = delivered[_refKey(line.source)]!;
    var citation = line.source;
    final direct = _recordFact(_claimClause(line));
    final start = line.start;
    final originalStart = line.source.startUtf16;
    // A self-contained record can reopen the selected statement even if
    // the delivered passage also contains an unrelated event. Keep context
    // for inherited details, attribution and adjacent qualifications.
    if (onNarrowCitation != null &&
        (scope.record.canonical || scope.record.structured) &&
        row.rejection == null &&
        quote == line.quote &&
        direct?.subject == fact.subject &&
        facets.every((facet) => direct?.values[facet] == fact.values[facet]) &&
        start != null &&
        originalStart != null &&
        excerpt.text.startsWith(quote, start)) {
      citation = SourceRef(
        sourceId: line.source.sourceId,
        revision: line.source.revision,
        historical: line.source.historical,
        startUtf16: originalStart + start,
        endUtf16: originalStart + start + quote.length,
      );
      onNarrowCitation(citation, quote);
    }
    return citation;
  }

  bool renderRecord(
    _RecordOffer row, {
    String? selectedId,
    bool timeOnly = false,
    _ClaimGap? onlyField,
  }) {
    final fact = row.fact;
    final line = row.line;
    final facets = scopedRecords.surviving(row);
    if (timeOnly) facets.retainAll({_ClaimGap.time});
    if (onlyField != null) facets.retainAll({onlyField});
    final excerpt = delivered[_refKey(line.source)]!;
    final qualified = _followingClaimQualification(
      line,
      excerpt,
      continuity: currentStatus,
    );
    final quote = qualified != null && scope.allowsExpandedQuote(qualified)
        ? qualified
        : line.quote;
    if (facets.isEmpty) return false;
    if (row.rejection != null ||
        fact.state == _RecordState.rejected ||
        fact.state == _RecordState.proposed) {
      final lead = row.rejection != null || fact.state == _RecordState.rejected
          ? 'The option was rejected.'
          : 'The record describes a proposal.';
      final option =
          fact.state == _RecordState.rejected &&
              _recordRejection.hasMatch(_claimClause(line))
          ? _previousClaimStatement(line, excerpt)?.quote ?? line.quote
          : line.quote;
      lines.add('$lead “$option”');
    } else if (_recordCondition.hasMatch(quote)) {
      if (facets.length != fact.values.length) return false;
      lines.add('The record gives a condition: “$quote”');
    } else if (fact.state == _RecordState.planned) {
      if (facets.length != fact.values.length) return false;
      lines.add('The record describes this plan: “$quote”');
    } else if (!timeOnly &&
        facets.length == fact.values.length &&
        (fact.emptyOwner ||
            _recordActor.hasMatch(_claimClause(line)) ||
            (fact.changesField &&
                _recordMovement.hasMatch(_claimClause(line)) &&
                !_claimClause(line).toLowerCase().contains(' from ')))) {
      lines.add(line.quote);
    } else {
      for (final facet in facets) {
        final value = fact.values[facet]!;
        if (!renderedRecords.add((facet, value))) continue;
        final assertion = switch (facet) {
          _ClaimGap.location =>
            scopedRecords.operative(facet) && fact.changesField
                ? 'The record confirms the move to $value.'
                : scope.record.intent(facet) == _RecordIntent.historical
                ? 'The earlier recorded location was $value.'
                : currentStatus ||
                      scope.record.canonical ||
                      scope.record.structured
                ? 'The recorded location is $value.'
                : 'The location was $value.',
          _ClaimGap.time =>
            timeOnly ||
                    (currentStatus &&
                        fact.values.containsKey(_ClaimGap.location) &&
                        !facets.contains(_ClaimGap.location))
                ? 'Previously recorded time: $value.'
                : 'The recorded time is $value.',
          _ClaimGap.capacity =>
            value.endsWith(' limit')
                ? 'The record lists a $value.'
                : 'The recorded capacity is $value.',
          _ClaimGap.quantity => 'The agreed quantity was $value.',
          _ClaimGap.owner => '$value is listed as the owner.',
          _ClaimGap.signer => '$value signed.',
          _ClaimGap.approver => '$value is identified as the approver.',
          _ClaimGap.supervisor => '$value is listed as the supervisor.',
          _ => throw StateError('Unsupported record field'),
        };
        final effective = row.effective;
        lines.add(
          effective == null || !scope.record.canonical
              ? assertion
              : '${assertion.substring(0, assertion.length - 1)} (effective ${effective.wording}).',
        );
      }
    }
    if (qualified != null &&
        currentStatus &&
        scope.allowsExpandedQuote(qualified)) {
      final offset = qualified.indexOf(line.quote);
      if (offset >= 0) {
        final continuation = qualified
            .substring(offset + line.quote.length)
            .trim();
        if (_timingUnchanged.hasMatch(continuation)) lines.add(continuation);
      }
    }
    supported.addAll(facets);
    final citation = citeRecord(row, facets, quote);
    refs.add(citation);
    if (row.rejection case final rejection?) refs.add(rejection.source);
    if (scope.aliases[fact.subject] case final alias?) {
      lines.add('The record identifies the alternate name: “${alias.wording}”');
      refs.add(alias.source);
    }
    // The optional presentation consumes originals, not projected fields.
    // Do not pass through a compound sentence containing an obsolete field.
    if (selectedId != null &&
        onPresentationEvidence != null &&
        facets.length == fact.values.length &&
        row.rejection == null &&
        scope.allowsExpandedQuote(quote) &&
        excerpt.text.contains(quote)) {
      onPresentationEvidence(selectedId, (
        source: citation,
        quote: quote,
        meetingId: excerpt._meetingId,
        qualified:
            qualified != null || line.quote != offered[selectedId]!.quote,
      ));
    }
    return true;
  }

  final facetResult = facets.release(
    excerptsToRelease.values
        .where((selection) => selection.report || selection.paraphrase)
        .map((selection) => selection.line),
    lines,
    refs,
    onNarrowCitation,
  );
  gaps.removeAll(facetResult.covered);
  gaps.addAll(facets.fields.difference(facetResult.covered));
  if (facets.complete && facetResult.released) gaps.remove(_ClaimGap.answer);

  final linkedQuotes = linkedContext.values.expand((quotes) => quotes).toSet();
  for (final entry in excerptsToRelease.entries) {
    final id = entry.key;
    final selection = entry.value;
    final line = selection.line;
    final paraphrase = selection.paraphrase;
    final report = selection.report;
    final proposed = selection.proposed;
    final excerpt = delivered[_refKey(line.source)]!;
    if (linkedContext[id] case final context?) {
      for (final (quote, source) in context) {
        final report = 'Original excerpt: “$quote”';
        if (!lines.contains(report)) lines.add(report);
        refs.add(source);
      }
      continue;
    }
    if (linkedQuotes.contains((line.quote, line.source))) continue;
    if ((paraphrase || report) &&
        (facets.fact(line) != null || facets.complete)) {
      continue;
    }
    // A verified disposition is independent of the dated record's fields.
    if (operational.unassignment(line) case final disposition?
        when report || paraphrase) {
      lines.add(line.quote);
      refs.add(operational.cite(disposition, onNarrowCitation));
      supported.add(_ClaimGap.owner);
      continue;
    }
    final historicalWithdrawal =
        paraphrase &&
        requested.contains(_ClaimGap.location) &&
        _withdrawnAssignment.hasMatch(_claimClause(line)) &&
        _scopedWithdrawal(line, excerpt, scope);
    if (scopedRecords.active &&
        (report || paraphrase) &&
        !historicalWithdrawal) {
      final row = scopedRecords.candidates[id];
      if (row == null) {
        withheld = true;
        continue;
      }
      withheld |= !renderRecord(row, selectedId: id);
      final operative =
          scopedRecords.datedCounterpart(row) ??
          scopedRecords.explicitReplacement(row) ??
          row;
      if (operative != row) renderRecord(operative);
      if (scopedRecords.unchangedTime(operative) case final prior?) {
        renderRecord(prior, timeOnly: true);
      }
      continue;
    }
    final qualification =
        paraphrase ||
            (report && currentStatus) ||
            onPresentationEvidence != null
        ? _followingClaimQualification(line, excerpt, continuity: currentStatus)
        : null;
    final quote =
        qualification != null && scope.allowsExpandedQuote(qualification)
        ? qualification
        : line.quote;
    if (paraphrase) {
      if (qualification != null && !scope.allowsExpandedQuote(qualification)) {
        if (gaps.isEmpty) gaps.add(_ClaimGap.answer);
        continue;
      }
      final verified = _ordinaryParaphrase(line, excerpt, qualification);
      lines.add(proposed == verified ? proposed! : verified);
    } else {
      final recorded = datedRecords ? excerpt._recordedAt : null;
      final label = recorded == null
          ? 'Original excerpt'
          : 'Excerpt recorded ${recorded.toUtc().toIso8601String().split('T').first} UTC';
      lines.add(report ? '$label: “$quote”' : line.render());
    }
    final fact = _bindRecord(line, excerpt);
    if (fact != null &&
        (scope.recordSubject == null || scope.namesRecord(fact.subject))) {
      supported.addAll(fact.values.keys);
      if (fact.emptyOwner) supported.remove(_ClaimGap.owner);
    }
    refs.add(line.source);
    if (scope.aliases[fact?.subject] case final alias?) {
      lines.add('Alias in the original record: “${alias.wording}”');
      refs.add(alias.source);
    }
    if (onPresentationEvidence != null &&
        scope.allowsExpandedQuote(quote) &&
        excerpt.text.contains(quote)) {
      onPresentationEvidence(id, (
        source: line.source,
        quote: quote,
        meetingId: excerpt._meetingId,
        qualified: qualification != null || line.quote != offered[id]!.quote,
      ));
    }
  }
  if (scope.choice.scoped && scopedRecords.active) {
    // A decision and a separate requested field can use different originals.
    // Complete the independent field from a unique operative original even
    // when the writer omitted it while selecting the decision evidence.
    for (final field in requested.difference(supported)) {
      if (scopedRecords.briefCurrent(field) case final row?) {
        renderRecord(row, onlyField: field);
      }
    }
  }
  if (scope.record.decisionBrief) {
    var changes = 0;
    for (final field in requested) {
      final row = scopedRecords.briefCurrent(field);
      if (row == null || scopedRecords.disagreement(field) != null) continue;
      if (!supported.contains(field)) renderRecord(row, onlyField: field);
      if (!scopedRecords.briefFields.contains(field)) continue;
      if (scopedRecords.briefPredecessor(row, field) case final previous?) {
        final priorValue = previous.fact.values[field]!;
        final effective = previous.effective?.wording;
        final suffix = effective == null ? '' : ' (effective $effective)';
        lines.add(
          'Earlier plan for ${_gapLabel(field, scope)}: $priorValue$suffix.',
        );
        refs.add(citeRecord(previous, {field}, previous.line.quote));
        changes++;
      }
    }
    if (changes == 0) {
      lines.add('I couldn’t verify what changed from the earlier plan.');
    }
  }
  if (withheld && lines.isEmpty && gaps.isEmpty && requested.isEmpty) {
    gaps.add(_ClaimGap.answer);
  }
  for (final facet in requested) {
    for (final record in scopedRecords.unknownEffective(facet).take(1)) {
      lines.add(
        'I couldn’t verify the effective date of the change to ${_gapLabel(facet, scope)}.',
      );
      refs.add(citeRecord(record, {facet}, record.line.quote));
    }
    final dispute = scopedRecords.disagreement(facet);
    if (dispute == null) continue;
    final (first, second) = dispute;
    String describe(_RecordOffer row) {
      final value = row.fact.values[facet]!;
      final date = row.effective?.wording;
      return date == null ? value : '$value (effective $date)';
    }

    final a = describe(first);
    final b = describe(second);
    lines.add(
      'The available originals disagree about '
      '${_gapLabel(facet, scope)}. One records $a and another records $b.',
    );
    for (final record in [first, second]) {
      refs.add(citeRecord(record, {facet}, record.line.quote));
      if (scope.aliases[record.fact.subject] case final alias?) {
        refs.add(alias.source);
      }
    }
    supported.add(facet);
  }
  for (final facet in requested) {
    if (supported.contains(facet)) {
      // A generic follow-up can retain a writer's explicit ambiguity about
      // which role the user meant, even when a related role was recorded.
      if (scope.recordSubject == null) continue;
      gaps.remove(facet);
      if (facet == _ClaimGap.signer || facet == _ClaimGap.owner) {
        if (_gapLabel(_ClaimGap.assignee, scope) == facet.label) {
          gaps.remove(_ClaimGap.assignee);
        }
      }
    } else {
      gaps.add(facet);
    }
  }
  if (scopedRecords.active &&
      supported.isNotEmpty &&
      requested.every(supported.contains)) {
    gaps.remove(_ClaimGap.answer);
  }
  if (scope.record.explicitAsOf && scope.record.asOf == null) {
    lines.add(
      'Which date should I use for the as-of lookup? Please include the year.',
    );
  }
  final reservation = operational.missingReservationCount;
  if (reservation != null && !supported.contains(_ClaimGap.quantity)) {
    gaps.remove(_ClaimGap.answer);
    gaps.add(_ClaimGap.quantity);
  }
  if (gaps.isNotEmpty) {
    final labels = gaps
        .map(
          (gap) => gap == _ClaimGap.quantity && reservation != null
              ? reservation
              : _gapLabel(gap, scope),
        )
        .toSet();
    lines.add(
      'I couldn’t verify ${labels.join(' or ')} '
      'from the original passages available for this answer.',
    );
  }
  return (text: lines.join('\n\n'), refs: refs);
}

final _completionSubject = RegExp(
  r'^(?:when|(?:on )?what (?:exact )?(?:date|day)) was (?:the )?(.+) completed[?]$',
  caseSensitive: false,
);

final _signerQuestion = RegExp(
  r'\b(?:who (?:signed(?! off\b)|will sign|signs(?! off\b)|countersigned|countersigns)|whose signature|(?:identify|name) (?:the )?sign(?:er|atory))\b',
  caseSensitive: false,
);
final _ownerQuestion = RegExp(
  r'\b(?:who (?:owns|owned|will own|(?:is|was) (?:the owner|responsible)|has (?:ownership|responsibility))|(?:identify|name) (?:the )?owner)\b',
  caseSensitive: false,
);
String _gapLabel(_ClaimGap gap, _QuestionClaimScope scope) {
  final question = scope.question;
  if (gap == _ClaimGap.location &&
      scope.record.role != null &&
      scope.record.intent(gap) == _RecordIntent.operative) {
    return 'the current location';
  }
  if (gap == _ClaimGap.assignee) {
    final signer = scope.requestedFields.contains(_ClaimGap.signer);
    final owner = scope.requestedFields.contains(_ClaimGap.owner);
    if (signer != owner) {
      return signer ? _ClaimGap.signer.label : _ClaimGap.owner.label;
    }
  }
  if (_completionSubject.firstMatch(question.trim()) case final match?
      when gap == _ClaimGap.completionDate) {
    final subject = match[1]!;
    if (_eventLabel(subject)) return 'a completion date for the $subject';
  }
  if (gap == _ClaimGap.signer &&
      RegExp(r'\bcountersign', caseSensitive: false).hasMatch(question)) {
    return 'who countersigned';
  }
  if (gap == _ClaimGap.answer) {
    final names = scope.names;
    if (names.isNotEmpty) {
      return 'the requested information about ${names.join(' or ')}';
    }
  }
  return gap.label;
}

String _claimClause(_TemporalStatement line) =>
    line.quote.substring(_speakerPrefix(line.quote)?.end ?? 0);

String? _claimSpeaker(_TemporalStatement line, EvidenceExcerpt excerpt) {
  final start = line.start;
  if (start == null) return null;
  // Use the last verified line separator rather than a sentence boundary.
  final prefix = excerpt.text.substring(0, start);
  final separator = _speakerLineBreak.allMatches(prefix).lastOrNull;
  final turnStart = separator?.end ?? 0;
  if (turnStart == 0 && !excerpt._statementEdges.startsLine) return null;
  return _speakerPrefix(excerpt.text, turnStart)?[1];
}

final _firstPerson = RegExp(r'\b(?:I|we|my|our)\b', caseSensitive: false);
final _speakerLineBreak = RegExp(r'[\r\n\x85\u2028\u2029]');

final _requestReport = RegExp(r'^We requested (an? [^.!?]+) for ([^.!?]+)\.$');
final _awaiting = RegExp(
  r'^(The [\p{L}\p{N} -]+? (?:is|are) (?:still )?)awaiting\b',
  unicode: true,
);

// Only perform local transformations with a known reading. Keep first-person
// wording and multi-speaker qualifications in their full original form.
bool _scopedWithdrawal(
  _TemporalStatement line,
  EvidenceExcerpt excerpt,
  _QuestionClaimScope scope,
) {
  final previous = _previousClaimStatement(line, excerpt);
  final subject = previous == null
      ? null
      : _originalAssignment.firstMatch(_claimClause(previous))?[1];
  return subject != null &&
      (scope.namesRecord(_recordLabel(subject)) ||
          _namesClaimEvent(scope.question, subject));
}

String _ordinaryParaphrase(
  _TemporalStatement line,
  EvidenceExcerpt excerpt,
  String? qualification,
) {
  if (qualification != null) return 'Original excerpt: “$qualification”';
  final clause = _claimClause(line);
  final speaker =
      _speakerPrefix(line.quote)?[1] ??
      (_firstPerson.hasMatch(clause) ? _claimSpeaker(line, excerpt) : null);
  if (line.status == _TemporalStatus.reportedSpeech || clause.contains('\n')) {
    return 'Original excerpt: “${line.quote}”';
  }
  if (_requestReport.firstMatch(clause) case final requested?
      when speaker != null) {
    final object = requested[1]!;
    final purpose = requested[2]!;
    if (_eventLabel(object) && _eventLabel(purpose)) {
      return '$speaker reported that $object was requested for $purpose.';
    }
  }
  if (_awaiting.hasMatch(clause)) {
    final rewritten = clause
        .replaceFirstMapped(_awaiting, (match) => '${match[1]}waiting for')
        .replaceFirst(' and this record gives no ', '. The record gives no ');
    final attributed = rewritten.replaceFirst('The ', 'the ');
    return 'According to ${speaker ?? 'the record'}, $attributed';
  }
  if (_withdrawnAssignment.firstMatch(clause) case final withdrawal?) {
    final start = line.start;
    final previous = start == null
        ? null
        : _writerStatements(
            excerpt,
          ).takeWhile((candidate) => candidate.start! < start).lastOrNull;
    if (previous != null &&
        excerpt.text
            .substring(previous.start! + previous.quote.length, start!)
            .trim()
            .isEmpty) {
      final event = _originalAssignment.firstMatch(_claimClause(previous))?[1];
      if (event != null && _eventLabel(event)) {
        return 'The original reservation for the $event ${withdrawal[1]}.';
      }
    }
    return 'Original excerpt: “${line.quote}”';
  }
  return speaker == null ? clause : '$speaker reported: $clause';
}

String? _followingClaimQualification(
  _TemporalStatement line,
  EvidenceExcerpt excerpt, {
  bool continuity = false,
}) => _immediateQualification(
  line.quote,
  excerpt,
  hearsay: false,
  offset: line.start,
  continuity: continuity,
);

final _originalAssignment = RegExp(
  r'^(?:The )?(.+?) was scheduled for [^.!?]+\.$',
  caseSensitive: false,
);
final _withdrawnAssignment = RegExp(
  r'^(?:That|The) (?:reservation|booking|arrangement) '
  r'(fell through|was cancel(?:l)?ed)\.$',
  caseSensitive: false,
);
final _replacementReference = RegExp(
  r'^(?:The )?confirmed replacement (?:is in|is recorded in|can be found in) '
  r'[^.!?]+ under reference ([^.!?]+)\.$',
  caseSensitive: false,
);
final _locationQualifier = RegExp(
  r'\b(?:or|except|pending|subject|instead|tentative|provisional|unconfirmed)\b',
  caseSensitive: false,
);

String _releaseLinkedLocation(
  String question,
  List<_TemporalStatement> statements,
  Map<String, EvidenceExcerpt> delivered,
) {
  final [assignment, pointer, confirmation] = statements;
  final event = _originalAssignment.firstMatch(_claimClause(assignment))?[1];
  final reference = _replacementReference.firstMatch(_claimClause(pointer))?[1];
  final original = delivered[_refKey(assignment.source)]!;
  if (event == null ||
      !_eventLabel(event) ||
      !_namesClaimEvent(question, event) ||
      reference == null ||
      !_eventLabel(reference) ||
      _refKey(assignment.source) != _refKey(pointer.source) ||
      pointer.source.sourceId == confirmation.source.sourceId ||
      assignment.start == null ||
      pointer.start == null ||
      assignment.start! + assignment.quote.length > pointer.start!) {
    throw const AgentFailure('unsupported_claim');
  }
  final between = original.text
      .substring(assignment.start! + assignment.quote.length, pointer.start!)
      .trim();
  if (between.isNotEmpty && !_withdrawnAssignment.hasMatch(between)) {
    throw const AgentFailure('unsupported_claim');
  }
  final handle = RegExp.escape(reference);
  final booking = RegExp(
    '^$handle is confirmed for (?:${_weekdays.join('|')}|\\d{4}-\\d{2}-\\d{2}) '
    '(?:in|at) ([^.!?;]+)(?:; the [^.!?;]+ has issued the new booking)?\\.\$',
    caseSensitive: false,
  );
  String? location(_TemporalStatement line) {
    if (_followingClaimQualification(line, delivered[_refKey(line.source)]!) !=
        null) {
      return null;
    }
    final value = booking.firstMatch(_claimClause(line))?[1];
    return value != null &&
            _eventLabel(value) &&
            !_locationQualifier.hasMatch(value)
        ? value
        : null;
  }

  final selectedLocation = location(confirmation);
  if (selectedLocation == null) throw const AgentFailure('unsupported_claim');
  final rejectedBooking = RegExp(
    '^$handle (?:is|was) (?:not confirmed|cancel(?:l)?ed|void)\\b',
    caseSensitive: false,
  );
  if (delivered.values.expand(_writerStatements).any((candidate) {
    final other = location(candidate);
    return rejectedBooking.hasMatch(_claimClause(candidate)) ||
        (other != null &&
            other.toLowerCase() != selectedLocation.toLowerCase());
  })) {
    throw const AgentFailure('claim_conflict');
  }
  return '$selectedLocation is the confirmed replacement location for the '
      '$event (reference $reference).';
}

bool _namesClaimEvent(String question, String event) => RegExp(
  '(?:^|[^\\p{L}\\p{N}])${RegExp.escape(event)}(?=\$|[^\\p{L}\\p{N}])',
  caseSensitive: false,
  unicode: true,
).hasMatch(question);

bool _differentWeekdays(Iterable<_TemporalStatement> reports) {
  final weekdays = {
    ...reports.map((report) => report.weekday).nonNulls,
    for (final report in reports)
      if (report.date case final date? when date.year != null)
        _weekdays[DateTime.utc(date.year!, date.month, date.day).weekday - 1],
  };
  return weekdays.length > 1;
}

String _timelineLimit(String question) => _occurrenceQuestion.hasMatch(question)
    ? _occurrenceLimit
    : _temporalAbstention;

_ReleasedTemporal _releaseStatements(
  String question,
  List<_TemporalStatement> selected,
  Iterable<EvidenceExcerpt> delivered,
) {
  final events = selected
      .where((line) => !_reportedSpeech.hasMatch(line.quote))
      .map((line) => line.event)
      .nonNulls
      .toSet();
  return _renderTimeline(
    question,
    selected,
    events.isEmpty
        ? const []
        : delivered
              .expand(_writerStatements)
              .where((line) => events.contains(line.event)),
    delivered,
    asksOccurrence: _occurrenceQuestion.hasMatch(question),
  );
}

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
      selections.length > _maxSelectedStatements ||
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
  return _renderTimeline(
    question,
    selected,
    statements.values.expand((lines) => lines),
    delivered.values,
    asksOccurrence: asksOccurrence,
  );
}

_ReleasedTemporal _renderTimeline(
  String question,
  List<_TemporalStatement> selections,
  Iterable<_TemporalStatement> peers,
  Iterable<EvidenceExcerpt> delivered, {
  required bool asksOccurrence,
}) {
  final originals = {
    for (final excerpt in delivered) _refKey(excerpt.source): excerpt,
  };
  final scope = _QuestionClaimScope(question);
  final selected = [
    for (final candidate in selections)
      if (_presentStatement(candidate, originals) case final line?
          when !scope._hasCompetingVariant(line.quote))
        line,
  ];
  // Compare reports about each selected event independently. A separate event
  // with its own date is not a conflicting report.
  final byEvent = <String?, List<_TemporalStatement>>{};
  for (final line in peers) {
    if (scope._hasCompetingVariant(line.quote) ||
        _reportedSpeech.hasMatch(line.quote)) {
      continue;
    }
    if ((line.status == _TemporalStatus.occurred ||
            line.status == _TemporalStatus.denied) &&
        _presentStatement(line, originals)?.status != line.status) {
      continue;
    }
    (byEvent[line.event] ??= []).add(line);
  }
  var dateConflict = const <_TemporalStatement>[];
  var occurrenceConflict = const <_TemporalStatement>[];
  var competing = const <_TemporalStatement>[];
  for (final group in byEvent.values) {
    final relevant = selected.where((line) => line.event == group.first.event);
    final occurred = group.where(
      (line) => line.status == _TemporalStatus.occurred,
    );
    final denials = group.where(
      (line) => line.status == _TemporalStatus.denied,
    );
    if (asksOccurrence ||
        relevant.any(
          (line) =>
              line.status == _TemporalStatus.occurred ||
              line.status == _TemporalStatus.denied,
        )) {
      if (dateConflict.isEmpty) dateConflict = _differentDates(occurred);
      if (occurrenceConflict.isEmpty && denials.isNotEmpty) {
        for (final report in occurred) {
          final denial = denials
              .where((line) => _contradictsOccurrence(report, line))
              .firstOrNull;
          if (denial != null) {
            occurrenceConflict = [report, denial];
            break;
          }
        }
      }
    }
    if (competing.isEmpty &&
        relevant.any((line) => line.status == _TemporalStatus.approved)) {
      competing = _differentDates(
        group.where((line) => line.status == _TemporalStatus.approved),
      );
    }
  }
  final reportedOccurrence = selected.where(
    (line) => line.status == _TemporalStatus.occurred,
  );
  final conflict = dateConflict.isNotEmpty || occurrenceConflict.isNotEmpty;
  final competingApprovals = competing.isNotEmpty;

  final shown = <(String, _EventDate?), _TemporalStatement>{};
  for (final line in [
    ...selected,
    ...dateConflict,
    ...occurrenceConflict,
    ...competing,
  ]) {
    shown.putIfAbsent((line.quote, line.date), () => line);
  }
  if (shown.isEmpty) {
    return (
      text: asksOccurrence ? _occurrenceLimit : _temporalAbstention,
      refs: [],
    );
  }

  return (
    text: [
      if (conflict)
        'The available original reports disagree on occurrence or its date. I couldn’t verify a single account.',
      if (competingApprovals)
        'The available records give different authorized dates for the event. I couldn’t verify from those dates which approval was in force.',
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

// Speech-report cues. Keep auditory reports such as "heard the alarm" out
// unless the wording also attributes a claim.
final _reportedSpeech = RegExp(
  r'\b(?:heard (?:that\b|(?:it|there) (?:was|were|is|had|would)\b|'
  r'(?:the|a|an) (?:(?!and |or |but |then )[\p{L}]+ ){1,4}(?:was|were|is|had|would)\b|'
  r'(?:[\p{L}]+ ){1,4}(?:say|said|tell|told|claim|claimed|report|reported)\b)|'
  r'(?:was|were|been|got) told\b|'
  r'(?:someone|somebody|people) (?:said|told|claimed|reported)\b|'
  r'rumou?rs?\b|hearsay\b|word has it\b|'
  r'reportedly\b|allegedly\b|supposedly\b|second[ -]?hand\b)',
  caseSensitive: false,
  unicode: true,
);

final _qualificationCue = RegExp(
  r"^(?:(?:but )?(?:that|this|it|the (?:report|claim|rumou?r)) "
  r"(?:is|was|has been|remains|has|had|does|did|will) "
  r"(?:not\b|never\b|unconfirmed\b|uncertain\b|incorrect\b|wrong\b|false\b)|"
  r"(?:that|this|it) (?:isn|wasn|hasn|doesn|didn|won)['’]t\b|"
  r"correction:|no,|"
  r"(?:I|we) (?:cannot|can['’]t|could not|couldn['’]t) confirm\b)",
  caseSensitive: false,
);
final _continuityCue = RegExp(
  r'^(?:the )?(?:timing|time|date|schedule|slot|location|scope|conditions?) '
  r'(?:is|are|was|were|remain(?:s|ed)?) '
  r'(?:unchanged|the same|still in effect)\b',
  caseSensitive: false,
);
final _clarificationPrefix = RegExp(r'^to be clear,\s*', caseSensitive: false);

_TemporalStatement? _presentStatement(
  _TemporalStatement line,
  Map<String, EvidenceExcerpt> originals,
) {
  final hearsay = _reportedSpeech.hasMatch(line.quote);
  if (!hearsay &&
      line.status != _TemporalStatus.occurred &&
      line.status != _TemporalStatus.denied) {
    return line;
  }
  final excerpt = originals[_refKey(line.source)];
  final context = excerpt == null
      ? null
      : _immediateQualification(
          line.quote,
          excerpt,
          hearsay: hearsay,
          offset: hearsay ? null : line.start,
        );
  if (context == null) return hearsay ? null : line;
  if (context.length > _maxStatementLength) return null;
  return _TemporalStatement(
    line.source,
    context,
    hearsay ? _TemporalStatus.reportedSpeech : _TemporalStatus.excerpt,
    null,
    null,
  );
}

String? _immediateQualification(
  String quote,
  EvidenceExcerpt excerpt, {
  required bool hearsay,
  int? offset,
  bool continuity = false,
}) {
  final original = excerpt.text;
  final start = offset ?? original.indexOf(quote);
  if (start < 0 ||
      (offset == null && original.indexOf(quote, start + 1) >= 0)) {
    return null;
  }
  final end = start + quote.length;
  if (!'.!?'.contains(original[end - 1])) return null;

  // Pair only within this delivered excerpt. A new turn needs a visible
  // speaker label, and a blank line or metadata ends the local context.
  final boundaries = _completeDelimiters(excerpt, end).iterator;
  if (!boundaries.moveNext()) return null;
  var followingStart = end;
  final acrossLine = boundaries.current.namedGroup('lineBreak') != null;
  if (acrossLine) {
    if (original.substring(end, boundaries.current.start).trim().isNotEmpty) {
      return null;
    }
    followingStart = boundaries.current.end;
    if (!boundaries.moveNext()) return null;
  }
  final following = boundaries.current;
  if (following.namedGroup('lineBreak') != null) return null;
  final next = original.substring(followingStart, following.end).trim();
  final speaker = acrossLine ? _speakerPrefix(next) : null;
  if (acrossLine && speaker == null) return null;
  final clause = next.substring(speaker?.end ?? 0);
  final clarification = _clarificationPrefix.firstMatch(clause);
  final wording = clause.substring(clarification?.end ?? 0);
  if (!(hearsay && clarification != null) &&
      !_qualificationCue.hasMatch(wording) &&
      !(continuity && !acrossLine && _continuityCue.hasMatch(wording))) {
    return null;
  }

  // Keep the speaker's literal prefix if the selection started mid-turn.
  final turnStart = start == 0 ? 0 : original.lastIndexOf('\n', start - 1) + 1;
  final startsTurn = turnStart > 0 || excerpt._statementEdges.startsLine;
  final contextStart = startsTurn && _speakerPrefix(original, turnStart) != null
      ? turnStart
      : start;
  return original.substring(contextStart, following.end);
}

bool _contradictsOccurrence(
  _TemporalStatement occurrence,
  _TemporalStatement denial,
) {
  if (denial.weekday case final weekday?) return occurrence.weekday == weekday;
  final denialDate = denial.date;
  if (denialDate == null) return true;
  final occurrenceDate = occurrence.date;
  return occurrenceDate != null &&
      occurrenceDate.month == denialDate.month &&
      occurrenceDate.day == denialDate.day &&
      (occurrenceDate.year == null ||
          denialDate.year == null ||
          occurrenceDate.year == denialDate.year);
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
  reportedSpeech('Reported speech in context'),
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
    this.anchor, {
    this.event,
    this.start,
    this.weekday,
  });
  final SourceRef source;
  final String quote;
  final _TemporalStatus status;
  final _EventDate? date;
  final _RecordAnchor? anchor;
  final String? event;
  final int? start; // UTF-16 offset within the delivered excerpt.
  final String? weekday; // A reported weekday alone cannot anchor a date.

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
      // A date-scoped denial retains its scope in the verbatim excerpt.
      (_TemporalStatus.denied, _) when event != null =>
        _TemporalStatus.excerpt.label,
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
final _dayFirstDate = RegExp(
  '^(\\d{1,2}) ($_monthPattern) (\\d{4})\$',
  caseSensitive: false,
);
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
const _weekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];
final _weekday = RegExp('^(?:${_weekdays.join('|')})\$', caseSensitive: false);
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
  r'\b(?:if|unless|whether|that|when|said|says|told|claim(?:ed|s)?|reported|reports|'
  r'believed|believes|thought|assumed|suggested|stated|heard|might|could|would|should|'
  r'alleged|allegedly|supposedly|denied|denies|never|not|'
  r'suppos(?:e|ing)|imagin(?:e|ing)|assum(?:e|ing)|pretend|'
  r'presume|consider|hypothetical(?:ly)?)\b',
  caseSensitive: false,
);
Iterable<RegExpMatch> _completeDelimiters(
  EvidenceExcerpt excerpt, [
  int start = 0,
]) => SourceStatementEdges.delimiters
    .allMatches(excerpt.text, start)
    .where(
      (match) =>
          match.end < excerpt.text.length ||
          excerpt._statementEdges.endsDelimiter,
    );

Iterable<({int start, int end, bool newline})> _completeStatementEnds(
  EvidenceExcerpt excerpt,
) sync* {
  var end = 0;
  for (final match in _completeDelimiters(excerpt)) {
    end = match.end;
    yield (
      start: match.start,
      end: end,
      newline: match.namedGroup('lineBreak') != null,
    );
  }
  final length = excerpt.text.length;
  if (excerpt._statementEdges.reachesSourceEnd && end < length) {
    yield (start: length, end: length, newline: false);
  }
}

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
      "never (?:happened|occurred|took place)|was not (?:completed|held|carried out))"
      r"(?: on (.+))?\.$",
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
    var leftBoundary = excerpt._statementEdges.startsStatement;
    var lineAligned = excerpt._statementEdges.startsLine;
    _RecordAnchor? record;
    for (final end in _completeStatementEnds(excerpt)) {
      final quote = text.substring(start, end.end).trim();
      if (end.newline) {
        final line = text.substring(lineStart, end.start).trim();
        if (line.isEmpty) record = null;
        if (line.toLowerCase().startsWith('recorded:')) {
          record = null;
          final raw = _recordHeader.firstMatch(line)?[1];
          if (raw != null && lineAligned) {
            final year = _parseTemporalDate(raw, null).$1?.year;
            if (year != null) record = (year: year, header: line, end: end.end);
          }
        } else if (leftBoundary && label.hasMatch(quote)) {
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
        lineAligned = true;
      } else if (leftBoundary && label.hasMatch(quote)) {
        final local = record;
        final anchor = local != null && start - local.end <= 2048
            ? local
            : null;
        yield _classify(excerpt.source, quote, anchor);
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
        final (date, used) = _parseTemporalDate(tail, anchor);
        if (date != null) {
          return _TemporalStatement(source, quote, entry.key, date, used);
        }
        if (entry.key == _TemporalStatus.occurred && _weekday.hasMatch(tail)) {
          return _TemporalStatement(
            source,
            quote,
            entry.key,
            null,
            null,
            weekday: tail.toLowerCase(),
          );
        }
      }
      if (denied.firstMatch(quote) case final match?) {
        final tail = match[1];
        final (date, used) = tail == null
            ? (null, null)
            : _parseTemporalDate(tail, anchor);
        final weekday = tail != null && _weekday.hasMatch(tail)
            ? tail.toLowerCase()
            : null;
        if (tail == null || date != null || weekday != null) {
          return _TemporalStatement(
            source,
            quote,
            _TemporalStatus.denied,
            date,
            used,
            weekday: weekday,
          );
        }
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
        ? _parseTemporalDate(mentions.single[0]!, anchor)
        : (null, null);
    return _TemporalStatement(
      source,
      quote,
      _TemporalStatus.excerpt,
      date,
      used,
    );
  }
}

(_EventDate?, _RecordAnchor?) _parseTemporalDate(
  String text,
  _RecordAnchor? anchor,
) {
  final spoken = _spokenDate.firstMatch(text);
  final dayFirst = _dayFirstDate.firstMatch(text);
  final day = spoken == null
      ? null
      : _ordinalDays.indexOf(spoken[2]!.toLowerCase()) + 1;
  final normalized = dayFirst != null
      ? '${dayFirst[2]} ${dayFirst[1]}, ${dayFirst[3]}'
      : spoken != null
      ? '${spoken[1]} $day${text.substring(spoken.end)}'
      : text;
  final match = _literalDate.firstMatch(normalized);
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

// Preserve every code unit, including whitespace and unselectable text. Each
// marked pair belongs to one excerpt even when source intervals overlap.
class _MarkedExcerpt {
  _MarkedExcerpt(this.excerpt);
  final EvidenceExcerpt excerpt;
  final marks = SplayTreeMap<int, (String, String)>();

  void add(String id, _TemporalStatement statement) {
    marks[statement.start!] = (id, statement.quote);
  }

  void remove(_TemporalStatement statement) => marks.remove(statement.start);

  Map<String, Object?> toJson() {
    if (marks.isEmpty) return excerpt.toJson();
    final parts = <Object>[];
    var cursor = 0;
    for (final entry in marks.entries) {
      final (id, quote) = entry.value;
      if (cursor < entry.key) {
        parts.add(excerpt.text.substring(cursor, entry.key));
      }
      parts.add([id, quote]);
      cursor = entry.key + quote.length;
    }
    if (cursor < excerpt.text.length) parts.add(excerpt.text.substring(cursor));
    return {'source': excerpt.source.toJson(), 'parts': parts};
  }
}

// Explicit revisions deserve a citation slot when an excerpt is crowded.
// These are offer-order hints only. They do not settle scope or authority.
final _explicitRevision = RegExp(
  r"^(?:correction\s*:|(?:i|we) (?:withdraw|retract|rescind)\b)|"
  r"\b(?:can|may|must|will|should) no longer\b|"
  r"\b(?:is|are|was|were) (?:withdrawn|retracted|rescinded|superseded)\b",
  caseSensitive: false,
);

Iterable<(int, _TemporalStatement)> _interleaveStatements(
  List<EvidenceExcerpt> excerpts, {
  required bool prioritizeRevisions,
  String? question,
}) sync* {
  final terms = question == null
      ? const <String>{}
      : _scopeTokens(question)
            .where(
              (term) =>
                  !_scopeFunctionWords.contains(term) &&
                  (term.length >= 4 || _scopeDigits.hasMatch(term)),
            )
            .toSet();
  // Keep report and decision statements available when many generic lines
  // compete for space. Interleave excerpts so one long excerpt cannot fill it.
  final pending = excerpts.map((excerpt) {
    // Identical statements with the same interpretation in one excerpt
    // need only one selectable ID. Other excerpts retain their provenance.
    final seen = <(String, String?, _TemporalStatus, String?, _EventDate?)>{};
    final statements = _writerStatements(excerpt)
        .where(
          (line) => seen.add((
            line.quote,
            line.anchor?.header,
            line.status,
            line.event,
            line.date,
          )),
        )
        .toList();
    // Keep the existing chronology tier first and the order in each tier.
    final datedOrTyped = <_TemporalStatement>[];
    final revisions = <_TemporalStatement>[];
    final other = <_TemporalStatement>[];
    for (final line in statements) {
      if (line.status != _TemporalStatus.excerpt && line.weekday == null) {
        datedOrTyped.add(line);
      } else if (prioritizeRevisions &&
          _explicitRevision.hasMatch(
            line.quote.substring(_speakerPrefix(line.quote)?.end ?? 0),
          )) {
        revisions.add(line);
      } else {
        other.add(line);
      }
    }
    final ordered = [...datedOrTyped, ...revisions, ...other];
    if (terms.isEmpty) return ordered.iterator;
    final scores = <int, int>{};
    final ranked =
        ordered.indexed.map((entry) {
          final start = entry.$2.start!;
          final lineStart = start == 0
              ? 0
              : excerpt.text.lastIndexOf('\n', start - 1) + 1;
          final score = scores.putIfAbsent(lineStart, () {
            final lineEnd = excerpt.text.indexOf('\n', lineStart);
            final line = excerpt.text.substring(
              lineStart,
              lineEnd < 0 ? excerpt.text.length : lineEnd,
            );
            // Adjacent sentences in the same original line often share a
            // referent. This only orders offers and cannot authorize a claim.
            return _scopeTokens(line)
                .toSet()
                .intersection(terms)
                .fold(
                  0,
                  (score, term) =>
                      score + (_scopeDigits.hasMatch(term) ? 4 : 1),
                );
          });
          return (index: entry.$1, statement: entry.$2, score: score);
        }).toList()..sort((a, b) {
          final relevance = b.score.compareTo(a.score);
          return relevance == 0 ? a.index.compareTo(b.index) : relevance;
        });
    return ranked.map((entry) => entry.statement).iterator;
  }).toList();
  var advanced = true;
  while (advanced) {
    advanced = false;
    for (final (index, iterator) in pending.indexed) {
      if (iterator.moveNext()) {
        advanced = true;
        yield (index, iterator.current);
      }
    }
  }
}

// Split originals on verified sentence, line or source boundaries.
Iterable<_TemporalStatement> _writerStatements(EvidenceExcerpt excerpt) sync* {
  final text = excerpt.text;
  var lineStart = 0;
  var start = 0;
  var completeStart = excerpt._statementEdges.startsStatement;
  var lineAligned = excerpt._statementEdges.startsLine;
  _RecordAnchor? record;
  for (final end in _completeStatementEnds(excerpt)) {
    final quote = text.substring(start, end.end).trim();
    if (end.newline) {
      final line = text.substring(lineStart, end.start).trim();
      if (line.isEmpty || _recordMetadata.hasMatch(line)) {
        if (line.isEmpty ||
            line.startsWith('Meeting:') ||
            line.startsWith('Recorded:')) {
          record = null;
        }
        if (_writerRecordDate.firstMatch(line) case final header?) {
          final year = _parseTemporalDate(header[1]!, null).$1?.year;
          if (year != null && lineAligned) {
            record = (year: year, header: line, end: end.end);
          }
        }
        start = end.end;
      }
    }
    if (completeStart &&
        start < end.end &&
        quote.isNotEmpty &&
        quote.length <= _maxStatementLength &&
        !_recordMetadata.hasMatch(quote)) {
      final speaker = lineAligned && start == lineStart
          ? _speakerPrefix(quote)
          : null;
      final clause = quote.substring(speaker?.end ?? 0);
      final local = record;
      final anchor = local != null && start - local.end <= 2048 ? local : null;
      yield _classifyWriterStatement(
        excerpt.source,
        quote,
        clause,
        anchor,
        text.indexOf(quote, start),
      );
    }
    if (end.newline) {
      lineStart = end.end;
      lineAligned = true;
    }
    completeStart = true;
    start = end.end;
  }
}

final _recordMetadata = RegExp(
  r'^(?:Meeting|Recorded|Speaker identity|Topic):',
);
final _writerRecordDate = RegExp(
  r'^Recorded: (\d{4}-\d{2}-\d{2})(?:T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z)?$',
);
final _speakerLabel = RegExp(r'^([A-Z][a-z]+): ', multiLine: true);
final _notSpeaker = RegExp(
  r'^(?:Draft|Example|Hypothetical|Scenario|Suppose|Imagine|Assume|If|Unless|Assuming|'
  r'Supposing|Imagining|Pretend|Presume|Consider|Hypothetically|'
  r'Proposed|Proposal|Tentative|Rumor|Unconfirmed|Unverified|Hypothesis|'
  r'Assumption|Simulation|Question|Note|Correction|Hearsay|Allegedly|Reportedly|'
  r'Supposedly|Authorized|Approved|Meeting|Recorded|Topic)$',
);

Match? _speakerPrefix(String text, [int start = 0]) {
  final match = _speakerLabel.matchAsPrefix(text, start);
  return match == null || _notSpeaker.hasMatch(match[1]!) ? null : match;
}

final _eventBeforeStatus = RegExp(
  r'^(?:correction: )?(?:the )?(.+?) (?:took place|happened|occurred|'
  r'was (?:completed|held|carried out|authorized|approved|scheduled)|'
  r'is (?:authorized|approved)|was tentatively scheduled|did not|'
  r'didn[’\x27]t|never|was not)\b',
  caseSensitive: false,
);
final _eventAfterVerb = RegExp(
  r'^(?:correction: )?we (?:completed|held|carried out) (?:the )?(.+?)(?: on |\.$)',
  caseSensitive: false,
);
final _eventAsTarget = RegExp(
  r'^(?:correction: )?(?:the )?(?:tentative )?(?:original )?target for '
  r'(?:the )?(.+?) (?:is|was) ',
  caseSensitive: false,
);
final _timedOccurrence = RegExp(
  r'^the (.+) took place from (?:[01]\d|2[0-3]):[0-5]\d to '
  r'(?:[01]\d|2[0-3]):[0-5]\d UTC\.$',
  caseSensitive: false,
);
final _activeAuthorization = RegExp(
  r'^the (.+?) (?:authorized|approved) (?:an? |the )?(.+?) on (.+?)'
  r'(?:, with a maximum of [^.]+)?\.$',
  caseSensitive: false,
);
final _authorizedDate = RegExp(
  r'^(.+?) is the authorized date(?:; [^.;]+)?\.$',
  caseSensitive: false,
);
final _leadingEventDate = RegExp(
  '^((?:$_monthPattern) [a-z0-9-]+(?:, \\d{4})?) (.+)\$',
  caseSensitive: false,
);
const _ordinalDays = [
  'first',
  'second',
  'third',
  'fourth',
  'fifth',
  'sixth',
  'seventh',
  'eighth',
  'ninth',
  'tenth',
  'eleventh',
  'twelfth',
  'thirteenth',
  'fourteenth',
  'fifteenth',
  'sixteenth',
  'seventeenth',
  'eighteenth',
  'nineteenth',
  'twentieth',
  'twenty-first',
  'twenty-second',
  'twenty-third',
  'twenty-fourth',
  'twenty-fifth',
  'twenty-sixth',
  'twenty-seventh',
  'twenty-eighth',
  'twenty-ninth',
  'thirtieth',
  'thirty-first',
];
final _spokenDate = RegExp(
  '^($_monthPattern) (${_ordinalDays.join('|')})(?=,| |\$)',
  caseSensitive: false,
);

bool _eventLabel(String event) =>
    _nominalLabel.hasMatch(event) && !_clauseInLabel.hasMatch(event);

_TemporalStatement _classifyWriterStatement(
  SourceRef source,
  String quote,
  String clause,
  _RecordAnchor? anchor,
  int start,
) {
  _TemporalStatement statement(
    _TemporalStatus status,
    _EventDate? date,
    _RecordAnchor? used, [
    String? event,
    String? weekday,
  ]) => _TemporalStatement(
    source,
    quote,
    status,
    date,
    used,
    event: event?.toLowerCase(),
    start: start,
    weekday: weekday,
  );

  final event =
      _eventBeforeStatus.firstMatch(clause)?[1] ??
      _eventAfterVerb.firstMatch(clause)?[1] ??
      _eventAsTarget.firstMatch(clause)?[1];
  if (event != null && _eventLabel(event)) {
    final classified = _TemporalStatements(
      event,
    )._classify(source, clause, anchor);
    if (classified.status != _TemporalStatus.excerpt) {
      return statement(
        classified.status,
        classified.date,
        classified.anchor,
        event,
        classified.weekday,
      );
    }
  }

  if (_timedOccurrence.firstMatch(clause) case final match?) {
    final named = match[1]!;
    final dated = _leadingEventDate.firstMatch(named);
    final subject = dated?[2] ?? named;
    final date = dated == null ? null : _parseTemporalDate(dated[1]!, null).$1;
    if (_eventLabel(subject) && (dated == null || date != null)) {
      return statement(_TemporalStatus.occurred, date, null, subject);
    }
  }
  if (_activeAuthorization.firstMatch(clause) case final match?
      when _eventLabel(match[1]!) && _eventLabel(match[2]!)) {
    final (date, _) = _parseTemporalDate(match[3]!, anchor);
    if (date != null) {
      // "On" can date the approval itself. Preserve the wording verbatim.
      return statement(_TemporalStatus.approved, null, null, match[2]);
    }
  }
  if (_authorizedDate.firstMatch(clause) case final match?) {
    final (date, used) = _parseTemporalDate(match[1]!, anchor);
    if (date != null) return statement(_TemporalStatus.approved, date, used);
  }
  final mentions = anchor == null
      ? const <RegExpMatch>[]
      : _relativeMention.allMatches(clause);
  final (date, used) = mentions.length == 1
      ? _parseTemporalDate(mentions.single[0]!, anchor)
      : (null, null);
  return statement(_TemporalStatus.excerpt, date, used);
}

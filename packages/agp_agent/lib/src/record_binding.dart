part of 'runtime.dart';

// Each recognized record binds a predicate to its argument, rather than to
// every name somewhere in the quotation. Unknown constructions remain usable
// as excerpts, but cannot on their own fill a typed facet.
typedef _RecordFact = ({
  String subject,
  Map<_ClaimGap, String> values,
  bool emptyOwner,
});

String _recordLabel(String text) =>
    _scopeTokens(text.replaceFirst(_recordArticle, '')).join(' ');

final _recordArticle = RegExp(r'^the\s+', caseSensitive: false);
const _recordName = r"[\p{L}\p{N}][\p{L}\p{N} ’'_-]{0,79}?";
const _aliasMarker = r'(?:also (?:called|named|known as)|aka|a\.k\.a\.|alias)';
final _inlineRecordAlias = RegExp(
  '^(?:correction: )?($_recordName)'
  '(?:\\s+\\($_aliasMarker\\s+($_recordName)\\)|,\\s*$_aliasMarker\\s+($_recordName),)',
  caseSensitive: false,
  unicode: true,
);
final _standaloneRecordAlias = RegExp(
  '^($_recordName) (?:is $_aliasMarker|goes by) ($_recordName)[.!]?\$',
  caseSensitive: false,
  unicode: true,
);

bool _usableRecordLabel(String label) =>
    label.isNotEmpty &&
    !_scopeTokens(
      label,
    ).any((word) => const {'or', 'and', 'if', 'not'}.contains(word));

typedef _RecordAlias = ({
  String subject,
  String alias,
  String wording,
  SourceRef source,
});

// Learn only direct naming assertions in complete, opened original statements.
// In particular, a shortened prefix of the defining subject cannot supply an
// alias, and one name asserted for competing subjects is ambiguous.
Map<String, _RecordAlias> _evidencedRecordAliases(
  String subject,
  Iterable<EvidenceExcerpt> excerpts,
) {
  final all = <_RecordAlias>[];
  for (final excerpt in excerpts) {
    for (final line in _writerStatements(excerpt)) {
      final clause = _claimClause(line);
      final match =
          _inlineRecordAlias.firstMatch(clause) ??
          _standaloneRecordAlias.firstMatch(clause);
      if (match == null) continue;
      final canonical = _recordLabel(match[1]!);
      final alternate = _recordLabel(
        match[2] ?? (match.groupCount == 3 ? match[3]! : ''),
      );
      if (canonical != alternate &&
          _usableRecordLabel(canonical) &&
          _usableRecordLabel(alternate)) {
        all.add((
          subject: canonical,
          alias: alternate,
          wording: match[0]!,
          source: line.source,
        ));
      }
    }
  }
  return {
    for (final link in all)
      if (link.subject == subject &&
          all.every(
            (other) => other.alias != link.alias || other.subject == subject,
          ))
        link.alias: link,
    for (final link in all)
      if (link.alias == subject &&
          all.every(
            (other) => other.alias != subject || other.subject == link.subject,
          ))
        link.subject: link,
  };
}

final _whereWhenSubject = RegExp(
  r'\b(?:where(?: and when)?|when(?: and where)?) '
  r'(?:is|are|does|will) (?:the )?([^,;?]+?)(?= now\b| currently\b| '
  r'in (?:the|its|our) (?:[\w-]+ )*process\b| '
  r'(?:run|depart|arrive|operate|dock|meet|take place)\b|[,;?]|$| '
  r'and (?:who|what|when|where|which)\b)',
  caseSensitive: false,
);
final _ownerSubject = RegExp(
  r'^\s*(?:who (?:owns|will own)|who is responsible for) (?:the )?([^,;?]+)'
  r'(?=[,;?]|$)',
  caseSensitive: false,
);
final _locationQuestion = RegExp(
  r'\bwhere\b|\b(?:what|which) (?:is (?:the )?)?'
  r'(?:location|venue|dock|bay|pier|room|gate)\b',
  caseSensitive: false,
);
final _timeQuestion = RegExp(
  r'\bwhen\b|\b(?:what|which) (?:is (?:the )?)?(?:time|slot)\b',
  caseSensitive: false,
);

final _namedFacetSubject = RegExp(
  r'\b(?:location|venue|dock|bay|pier|room|gate|time|slot|owner) (?:of|for) '
  r'(?:the )?([^,;?]+?)(?= now\b| currently\b|[,;?]|$| '
  r'and (?:who|what|when|where|which)\b)',
  caseSensitive: false,
);

String? _recordQuestionSubject(String question) {
  final wording =
      _whereWhenSubject.firstMatch(question)?[1] ??
      _namedFacetSubject.firstMatch(question)?[1] ??
      _ownerSubject.firstMatch(question)?[1];
  if (wording == null) return null;
  final subject = _recordLabel(wording);
  return _usableRecordLabel(subject) &&
          !_scopeFunctionWords.contains(subject) &&
          (subject.contains(' ') ||
              _requestedScopeNames(
                question,
              ).any((name) => _recordLabel(name) == subject)) &&
          subject.split(' ').length <= 8
      ? subject
      : null;
}

Set<_ClaimGap> _requestedRecordFacets(
  String question, {
  required bool current,
}) => {
  if (_signerQuestion.hasMatch(question)) _ClaimGap.signer,
  if (_ownerQuestion.hasMatch(question)) _ClaimGap.owner,
  if (current && _locationQuestion.hasMatch(question)) _ClaimGap.location,
  if (current &&
      _timeQuestion.hasMatch(question) &&
      !_occurrenceQuestion.hasMatch(question))
    _ClaimGap.time,
};

final _recordVerb = RegExp(
  '^(?:correction: )?(?:the )?($_recordName) '
  r'((?:has |had )?(?:moved|shifted|relocated|switched|transferred) (?:from|to)|'
  r'(?:will |now |still )?(?:uses?|docks?|departs?|arrives?|meets?|operates?|runs?)|'
  r'(?:is|was|will be|remains) (?:at|in|on|based at|located at|scheduled for|assigned to)|'
  r'(?:is now|is still) (?:at|in)|'
  r'(?:has|keeps|retains|approved|confirmed|lists))\b\s*(.*)$',
  caseSensitive: false,
  unicode: true,
);
final _recordOwner = RegExp(
  '^(?:correction: )?(?:the )?($_recordName)'
  '(?: (?:at|in) ($_recordName))? '
  r'(?:belongs (?:solely |exclusively )?to|'
  r'is (?:now )?owned by|'
  r'is (?:now )?the responsibility of) '
  r'(.+?)\s*[.!]?$',
  caseSensitive: false,
  unicode: true,
);
final _recordActor = RegExp(
  '^(?:correction: )?($_recordName) '
  r'(owns|signed|is responsible for) (?:the )?'
  '($_recordName)[.!]?\$',
  caseSensitive: false,
  unicode: true,
);
final _recordOwnerOf = RegExp(
  '^(?:correction: )?(?:the )?owner of ($_recordName) (?:is|was|is now) '
  r'(.+?)\s*[.!]?$',
  caseSensitive: false,
  unicode: true,
);
final _recordOwnerField = RegExp(
  r'^(?:the )?owner(?: field)?(?:\s*[:=]\s*|\s+is\s+)([^;.!?]+)[.!]?$',
  caseSensitive: false,
);
final _unknownRole = RegExp(
  r'^(?:blank|empty|none|unknown|unassigned|unset|tbd|n/?a|'
  r'not (?:set|assigned|recorded|listed|known|confirmed)|to be (?:named|confirmed))$',
  caseSensitive: false,
);
final _namedRole = RegExp(
  r'^(?:\p{Lu}[\p{L}\p{M}’\x27-]*)(?: \p{Lu}[\p{L}\p{M}’\x27-]*){0,4}$',
  unicode: true,
);
final _recordPlace = RegExp(
  r'^(?:the )?(?:dock|pier|bay|gate|room|berth|platform|hall|site|building|warehouse|'
  r'terminal|hangar|lot|stage|desk|station|track)\s+[\p{L}\p{N}_-]+',
  caseSensitive: false,
  unicode: true,
);
final _locationVerb = RegExp(
  r' (?:at|in)$|^(?:has |had )?(?:moved|shifted|relocated|switched|transferred) to$',
);
final _recordClock = RegExp(
  r'\b(?:[01]?\d|2[0-3]):[0-5]\d(?:\s*[ap]\.?m\.?)?|'
  r'\b(?:0?[1-9]|1[0-2])\s*[ap]\.?m\.?\b|\b(?:noon|midnight)\b',
  caseSensitive: false,
);
final _recordCondition = RegExp(
  r'\b(?:only if|if|unless|provided|pending|subject to|after approval)\b',
  caseSensitive: false,
);
final _recordNonassertion = RegExp(
  r'^(?:if|unless|maybe|perhaps|draft|proposal|example|hypothetical)\b|'
  r'\b(?:might|may|could|proposed|tentative|not|never|rumou?r)\b',
  caseSensitive: false,
);

_RecordFact? _recordFact(String clause) {
  final parts = clause.split(';').map((part) => part.trim()).toList();
  var first = parts.first;
  if (_inlineRecordAlias.firstMatch(first) case final alias?) {
    first = '${alias[1]}${first.substring(alias.end)}';
  }
  final condition = _recordCondition.firstMatch(first);
  final assertion = first.substring(0, condition?.start ?? first.length).trim();
  if (_recordNonassertion.hasMatch(assertion)) return null;
  final values = <_ClaimGap, String>{};
  var emptyOwner = false;
  final String label;
  if (_recordActor.firstMatch(assertion) case final actor?) {
    label = actor[3]!;
    if (_namedRole.hasMatch(actor[1]!)) {
      values[actor[2]!.toLowerCase() == 'signed'
              ? _ClaimGap.signer
              : _ClaimGap.owner] =
          actor[1]!;
    }
  } else if ((_recordOwner.firstMatch(assertion) ??
          _recordOwnerOf.firstMatch(assertion))
      case final ownership?) {
    label = ownership[1]!;
    final owner = ownership[ownership.groupCount]!;
    emptyOwner = _unknownRole.hasMatch(owner);
    if (_namedRole.hasMatch(owner) && !emptyOwner) {
      values[_ClaimGap.owner] = owner;
    }
    final placeArgument = ownership.groupCount == 3 ? ownership[2] : null;
    if (_recordPlace.firstMatch(placeArgument ?? '') case final place?) {
      values[_ClaimGap.location] = place[0]!;
    }
  } else if (_recordVerb.firstMatch(assertion) case final predicate?) {
    label = predicate[1]!;
    final verb = predicate[2]!.toLowerCase();
    final argument = predicate[3]!;
    _bindPlaceAndTime(verb, argument, values);
  } else {
    return null;
  }
  for (final part in parts.skip(1)) {
    final field = _recordOwnerField.firstMatch(part)?[1]?.trim();
    if (field == null) continue;
    emptyOwner |= _unknownRole.hasMatch(field);
    if (_namedRole.hasMatch(field) && !_unknownRole.hasMatch(field)) {
      values[_ClaimGap.owner] = field;
    }
  }
  final subject = _recordLabel(label);
  if (!_usableRecordLabel(subject)) return null;
  return (subject: subject, values: values, emptyOwner: emptyOwner);
}

final _locationArgument = RegExp(r'^(?:to|from|at|in) ', caseSensitive: false);
final _replacementDestination = RegExp(r'\bto\s+', caseSensitive: false);
final _placeOrScheduleVerb = RegExp(
  r'\b(?:use[sd]?|docks?|departs?|arrives?|meets?|operates?|runs?|'
  r'scheduled for|approved|confirmed)\b',
);

void _bindPlaceAndTime(
  String verb,
  String argument,
  Map<_ClaimGap, String> values,
) {
  // A location or time must be the predicate's argument or an adjacent
  // schedule field. A place inside a description of a related item cannot
  // be promoted by spotting a place name somewhere in the sentence.
  final locator = _locationVerb.hasMatch(verb);
  final from = verb.endsWith(' from');
  final move = _replacementDestination.firstMatch(argument);
  if (from && move == null) return;
  if (!locator && !from && !_placeOrScheduleVerb.hasMatch(verb)) return;
  final argumentStart = from ? move!.end : 0;
  final destination = argument
      .substring(argumentStart)
      .replaceFirst(_locationArgument, '');
  final place = _recordPlace.firstMatch(destination);
  if (place != null) {
    values[_ClaimGap.location] = place[0]!;
  } else if ((locator || from) &&
      !_recordClock.hasMatch(destination) &&
      _namedRole.hasMatch(destination.replaceFirst(RegExp(r'[.!]$'), ''))) {
    values[_ClaimGap.location] = destination.replaceFirst(RegExp(r'[.!]$'), '');
  }
  final timing = place == null
      ? destination
      : destination
            .substring(place.end)
            .trimLeft()
            .replaceFirst(_locationArgument, '');
  if (_recordClock.matchAsPrefix(timing) case final clock?) {
    values[_ClaimGap.time] = clock[0]!;
  }
}

_RecordFact? _bindRecord(_TemporalStatement line, EvidenceExcerpt excerpt) {
  final clause = _claimClause(line);
  final field = _recordOwnerField.firstMatch(clause)?[1]?.trim();
  final direct = _recordFact(clause);
  final inherited =
      direct != null &&
      const {'it', 'they', 'this', 'that'}.contains(direct.subject);
  if (field == null && !inherited) return direct;
  final previous = _previousClaimStatement(line, excerpt);
  if (previous == null) return null;
  final parent = _recordFact(_claimClause(previous));
  if (parent == null) return null;
  return (
    subject: parent.subject,
    values: field == null
        ? direct!.values
        : {
            if (_namedRole.hasMatch(field) && !_unknownRole.hasMatch(field))
              _ClaimGap.owner: field,
          },
    emptyOwner: field == null
        ? direct!.emptyOwner
        : _unknownRole.hasMatch(field),
  );
}

typedef _RecordOffer = ({
  String id,
  _TemporalStatement line,
  _RecordFact fact,
  DateTime? recordedAt,
});

final _timingUnchanged = RegExp(
  r'\b(?:timing|time|schedule|slot) (?:is |was |remains? )?'
  r'(?:unchanged|the same)\b',
  caseSensitive: false,
);

/// Applies explicit corrections to the selected facts and bounds recovery to
/// statements already offered to the writer. An older time travels with a
/// newer location only when the correction explicitly keeps the schedule.
final class _CurrentRecordRelease {
  _CurrentRecordRelease({
    required this.scope,
    required this.originals,
    required this.requested,
    required Map<String, _TemporalStatement> offered,
  }) {
    if (scope.recordSubject == null || requested.isEmpty) return;
    for (final entry in offered.entries) {
      final line = _presentStatement(entry.value, originals);
      if (line == null) continue;
      final excerpt = originals[_refKey(line.source)]!;
      if (!scope.supports(line, excerpt)) continue;
      final fact = _bindRecord(line, excerpt);
      if (fact == null || !scope.namesRecord(fact.subject)) continue;
      candidates[entry.key] = (
        id: entry.key,
        line: line,
        fact: fact,
        recordedAt: excerpt._recordedAt,
      );
    }
  }

  final _QuestionClaimScope scope;
  final Map<String, EvidenceExcerpt> originals;
  final Set<_ClaimGap> requested;
  final candidates = <String, _RecordOffer>{};

  // A null replacement preserves the original wording and its conditions.
  Map<String, ({String text, Set<_ClaimGap> facets})?> reconcile(
    Set<String> selected,
  ) {
    final output = {
      for (final id in selected)
        id: null as ({String text, Set<_ClaimGap> facets})?,
    };
    if (candidates.isEmpty) return output;
    final surviving = <String, Set<_ClaimGap>>{};
    final superseded = <String, Set<_ClaimGap>>{};
    _RecordOffer? location;
    for (final facet in requested) {
      final matching = candidates.values
          .where(
            (row) =>
                row.fact.values.containsKey(facet) ||
                (facet == _ClaimGap.owner && row.fact.emptyOwner),
          )
          .toList();
      final chosen = matching
          .where((row) => selected.contains(row.id))
          .toList();
      final newest = _latestUnique(matching, facet);
      final correction =
          newest != null &&
          (_isRecordRevision(_claimClause(newest.line)) ||
              (facet == _ClaimGap.owner &&
                  (newest.fact.emptyOwner ||
                      _currentRole.hasMatch(_claimClause(newest.line)))));
      final winning = [
        if (newest != null &&
            (chosen.isEmpty ||
                (correction && chosen.any((row) => _after(newest, row)))))
          newest
        else
          ...chosen,
      ];
      if (facet == _ClaimGap.location && winning.length == 1) {
        location = winning.single;
      }
      for (final row in [...chosen, ...winning]) {
        final oldTime =
            facet == _ClaimGap.time &&
            location != null &&
            _isRecordRevision(_claimClause(location.line)) &&
            _after(location, row);
        final supported =
            winning.contains(row) &&
            (!oldTime ||
                (!location.fact.values.containsKey(_ClaimGap.time) &&
                    _keepsTime(location) &&
                    !_recordCondition.hasMatch(row.line.quote)));
        if (supported) {
          (surviving[row.id] ??= {}).add(facet);
          if (oldTime && row.fact.values.containsKey(_ClaimGap.location)) {
            (superseded[row.id] ??= {}).add(_ClaimGap.location);
          }
        } else {
          (superseded[row.id] ??= {}).add(facet);
        }
      }
    }
    for (final entry in superseded.entries) {
      output.remove(entry.key);
    }
    for (final entry in surviving.entries) {
      if (!output.containsKey(entry.key) &&
          output.length >= _maxSelectedStatements) {
        continue;
      }
      final row = candidates[entry.key]!;
      if (superseded.containsKey(entry.key)) {
        // A correction can retire one field without retiring the others.
        // Only project literals out of unqualified text.
        if (_recordCondition.hasMatch(row.line.quote)) continue;
        final retained = {
          for (final facet in entry.value) facet: ?row.fact.values[facet],
        };
        if (retained.isEmpty) continue;
        output[entry.key] = (
          text: retained.entries
              .map(
                (field) =>
                    'Previously recorded ${field.key.wireName}: ${field.value}.',
              )
              .join(' '),
          facets: retained.keys.toSet(),
        );
      } else {
        output.putIfAbsent(entry.key, () => null);
      }
    }
    return output;
  }

  bool _keepsTime(_RecordOffer row) {
    final excerpt = originals[_refKey(row.line.source)]!;
    final original =
        _followingClaimQualification(row.line, excerpt, continuity: true) ??
        row.line.quote;
    return _timingUnchanged.hasMatch(original);
  }

  bool _after(_RecordOffer a, _RecordOffer b) =>
      a.recordedAt != null &&
      b.recordedAt != null &&
      a.recordedAt!.isAfter(b.recordedAt!);

  _RecordOffer? _latestUnique(List<_RecordOffer> rows, _ClaimGap facet) {
    if (rows.isEmpty) return null;
    final latest = rows
        .where((row) => !rows.any((other) => _after(other, row)))
        .toList();
    final values = latest.map((row) => row.fact.values[facet]).toSet();
    return values.length == 1 ? latest.first : null;
  }
}

final _currentRole = RegExp(r'\b(?:now|new owner)\b', caseSensitive: false);

bool _isRecordRevision(String clause) =>
    _explicitRevision.hasMatch(clause) || _recordMovement.hasMatch(clause);

final _recordMovement = RegExp(
  r'\b(?:moved|shifted|relocated|switched|transferred) (?:from|to)\b',
  caseSensitive: false,
);

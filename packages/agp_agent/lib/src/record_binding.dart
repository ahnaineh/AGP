part of 'runtime.dart';

// Each recognized record binds a predicate to its argument, rather than to
// every name somewhere in the quotation. Unknown constructions remain usable
// as excerpts, but cannot on their own fill a typed facet.
typedef _RecordFact = ({
  String subject,
  Map<_ClaimGap, String> values,
  bool emptyOwner,
  _RecordState state,
  bool changesField,
});

enum _RecordState { recorded, confirmed, planned, proposed, rejected }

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

// Share the schedule predicates between questions and affirmative records.
const _scheduleAction =
    r'clock(?:s)? in|check(?:s)? in|report(?:s)?(?: for duty)?|'
    r'starts?(?: work| duty| its shift)?|begins?(?: work| duty| its shift)?|'
    r'departs?|leaves?|sails?|arrives?|operates?|docks?|meets?|runs?|take(?:s)? place';

final _whereWhenSubject = RegExp(
  r'\b(?:where(?: and when)?|when(?: and where)?) '
  r'(?:is|are|do|does|will|should|must) (?:the )?([^,;?]+?)(?= now\b| currently\b| '
  r'in (?:the|its|our) (?:[\w-]+ )*process\b| '
  '($_scheduleAction)\\b|[,;?]|\$| '
  r'and (?:who|what|when|where|which)\b)',
  caseSensitive: false,
);
final _ownerSubject = RegExp(
  r'^\s*(?:who (?:owns|will own)|who is responsible for) (?:the )?([^,;?]+)'
  r'(?=[,;?]|$)',
  caseSensitive: false,
);
final _locationQuestion = RegExp(
  r"\bwhere\b|\b(?:what|which)(?:['’]s)? (?:(?:is|the|current|latest) ){0,3}"
  r'(?:location|venue|dock|quay|bay|pier|room|gate|berth)\b',
  caseSensitive: false,
);
final _timeQuestion = RegExp(
  r'\bwhen\b|\b(?:what|which) (?:is (?:the )?)?(?:(?:start|departure|arrival|check.in|clock.in) )?(?:time|slot)\b',
  caseSensitive: false,
);

const _namedFacet =
    r'location|venue|dock|quay|bay|pier|room|gate|berth|'
    r'(?:start |departure |arrival |check.in |clock.in )?time|slot|owner|quantity|capacity';
final _possessiveFacetSubject = RegExp(
  "^(?:what|which)(?:['’]s| is) (?:the )?($_recordName)['’]s (?:$_namedFacet)\\b",
  caseSensitive: false,
  unicode: true,
);
final _timeInversion = RegExp(
  r'\b(?:at )?(?:what|which) time (?:does|do|will|did|should|must) (?:the )?'
  '($_recordName) ($_scheduleAction)\\b',
  caseSensitive: false,
  unicode: true,
);
final _namedFacetSubject = RegExp(
  '\\b(?:$_namedFacet) (?:of|for) '
  r'(?:the )?([^,;?]+?)(?= now\b| currently\b|[,;?]|$| '
  r'and (?:who|what|when|where|which)\b)',
  caseSensitive: false,
);

final _quantityQuestion = RegExp(
  r'\bhow many\b|\b(?:what|which) (?:is (?:the )?)?quantity\b',
  caseSensitive: false,
);
final _capacityQuestion = RegExp(
  r'\b(?:capacity|passenger limit|load limit|maximum load)\b|\bhow (?:many|much)\b[^?;]*\b(?:carry|hold|fit)\b',
  caseSensitive: false,
);
final _supervisorQuestion = RegExp(
  r"\bwho (?:supervises|oversees|(?:is|'s) in charge)\b|\b(?:who is the|name the) supervisor\b|\bwho's in charge\b",
  caseSensitive: false,
);
final _quantitySubject = RegExp(
  r'\b(?:did|does|will) (?:the )?([^,;?]+?) (?:agree|authorize|approve|order|'
  r'commit|request|need)\b|\b(?:was|were) (?:agreed|approved|authorized) for '
  r'(?:the )?([^,;?]+?)(?=[,;?]| and (?:who|what|which)\b|$)',
  caseSensitive: false,
);
final _placeUsingSubject = RegExp(
  r'\b(?:location|venue|dock|quay|bay|pier|room|gate|berth) (?:is|will) (?:the )?'
  r'([^,;?]+?) (?:currently )?(?:using|use|at|assigned)\b',
  caseSensitive: false,
);

final _optionQuestion = RegExp(
  r'\b(?:which|what) (?:location|venue|dock|quay|bay|pier|room|gate|berth) '
  r'(?:was|were) (?:proposed|suggested|rejected|considered) for (?:the )?'
  r'([^,;?]+?)(?=[,;?]|$)',
  caseSensitive: false,
);

bool _asksRecordOptions(String question) =>
    _optionQuestion.hasMatch(question) ||
    _asksForTentativeTerms.hasMatch(question);

String? _recordQuestionSubject(String question) {
  final quantity = _quantityQuestion.hasMatch(question)
      ? _quantitySubject.firstMatch(question)
      : null;
  final wording =
      _timeInversion.firstMatch(question)?[1] ??
      _possessiveFacetSubject.firstMatch(question)?[1] ??
      _placeUsingSubject.firstMatch(question)?[1] ??
      _whereWhenSubject.firstMatch(question)?[1] ??
      _namedFacetSubject.firstMatch(question)?[1] ??
      _ownerSubject.firstMatch(question)?[1] ??
      _optionQuestion.firstMatch(question)?[1] ??
      quantity?[1] ??
      quantity?[2];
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

final _approverQuestion = RegExp(
  r"\bwho (?:approved|authorized|authorised|gave (?:the )?(?:go-ahead|green light)|signed off on)\b"
  r"|\b(?:identify|name) (?:the )?approver\b",
  caseSensitive: false,
);
final _operationalPlan = RegExp(
  r'\b(?:what should|what (?:does|do)) (?:the )?([^,;?]+?) '
  r'(?:plan (?:for|around)|prepare for|expect|need to know)\b',
  caseSensitive: false,
);
final _roleModifier = RegExp(r'^(?:(?:incoming|outgoing|oncoming|next) )+');
final _explicitPastRecord = RegExp(
  r'\b(?:originally|previously|initially|at the time)\b|'
  r'^\s*(?:when|where) (?:was|were|did)\b',
  caseSensitive: false,
);

enum _RecordIntent { operative, historical, options }

enum _ScheduleAction { checkIn, start, leave, arrive, meeting, operate }

final _schedulePredicates = {
  _ScheduleAction.checkIn: RegExp(r'^(?:(?:clock|check)s? in|reports?)\b'),
  _ScheduleAction.start: RegExp(r'^(?:starts?|begins?)\b'),
  _ScheduleAction.leave: RegExp(r'^(?:departs?|leaves?|sails?)\b'),
  _ScheduleAction.arrive: RegExp(r'^(?:arrives?|docks?)\b'),
  _ScheduleAction.meeting: RegExp(r'^(?:meets?|takes? place)\b'),
  _ScheduleAction.operate: RegExp(r'^(?:operates?|runs?)\b'),
};

_ScheduleAction? _scheduleCategory(String wording) => _schedulePredicates
    .entries
    .where((entry) => entry.value.hasMatch(wording.toLowerCase()))
    .firstOrNull
    ?.key;

const _recordFields = {
  _ClaimGap.approver,
  _ClaimGap.signer,
  _ClaimGap.owner,
  _ClaimGap.supervisor,
  _ClaimGap.quantity,
  _ClaimGap.capacity,
  _ClaimGap.location,
  _ClaimGap.time,
};

final class _RecordRequest {
  _RecordRequest.parse(Object? wire) {
    final value = _object(wire);
    _keys(value, ['event', 'fields']);
    final label = _string(value['event']);
    if (label.length > 80 || _referentControlCharacters.hasMatch(label)) {
      throw const FormatException('Invalid record event');
    }
    event = label.trim();
    final requested = _object(value['fields']);
    if (requested.isEmpty) {
      throw const FormatException('Missing record fields');
    }
    fields = {
      for (final entry in requested.entries)
        _recordFields.firstWhere(
          (field) => field.wireName == entry.key,
          orElse: () => throw const FormatException('Unknown record field'),
        ): _RecordIntent.values.firstWhere(
          (intent) => intent.name == entry.value,
          orElse: () => throw const FormatException('Unknown record intent'),
        ),
    };
  }

  late final String event;
  late final Map<_ClaimGap, _RecordIntent> fields;

  static Map<String, Object> get schema => {
    'type': 'object',
    'additionalProperties': false,
    'required': ['event', 'fields'],
    'properties': {
      'event': {'type': 'string', 'minLength': 1, 'maxLength': 80},
      'fields': {
        'type': 'object',
        'minProperties': 1,
        'additionalProperties': {
          'type': 'string',
          'enum': _RecordIntent.values.map((intent) => intent.name).toList(),
        },
      },
    },
  };
}

final _recordQuestionClauses = RegExp(
  r'[,;]\s+(?:and )?|\s+and\s+(?=(?:who|what|which|how)\b)',
  caseSensitive: false,
);

({String label, bool named})? _recordRole(String question) {
  final wording = _operationalPlan.firstMatch(question)?[1];
  if (wording == null) return null;
  final role = _recordLabel(wording).replaceFirst(_roleModifier, '');
  return _usableRecordLabel(role) && !_scopeFunctionWords.contains(role)
      ? (label: role, named: _scopeNames(wording).isNotEmpty)
      : null;
}

/// Resolve each requested field once. A role is bound only by the admitted
/// originals, independent of writer selection.
final class _RecordQuestion {
  _RecordQuestion(String question, String scopeQuestion)
    : subject = _recordQuestionSubject(scopeQuestion),
      roleReference = _recordRole(scopeQuestion) {
    final action =
        _timeInversion.firstMatch(scopeQuestion)?[2] ??
        _whereWhenSubject.firstMatch(scopeQuestion)?[2];
    timeAction = action == null ? null : _scheduleCategory(action);
    for (final clause in question.split(_recordQuestionClauses)) {
      final intent = _asksRecordOptions(clause)
          ? _RecordIntent.options
          : _explicitPastRecord.hasMatch(clause)
          ? _RecordIntent.historical
          : _RecordIntent.operative;
      final namedSubject = clause == scopeQuestion
          ? subject
          : _recordQuestionSubject(clause);
      for (final field in _requestedRecordFacets(clause)) {
        _intents.putIfAbsent(field, () => intent);
        if (namedSubject != null) {
          (_subjects[field] ??= {}).add(namedSubject);
        }
      }
    }
  }

  String? _structuredSubject;
  bool _hasStructuredRequest = false;

  final String? subject;
  final ({String label, bool named})? roleReference;
  String? get effectiveSubject => subject ?? _structuredSubject;
  bool get structured => _hasStructuredRequest;

  // The same actor can have several different clock values. Preserve an
  // explicit action in the ordinary question as part of the event key.
  late final _ScheduleAction? timeAction;

  // The model can read the user's wording to identify facets, but it cannot
  // introduce a different event or override a locally recognized intent.
  void accept(_RecordRequest request, String originalQuestion) {
    if (_hasStructuredRequest) return;
    _hasStructuredRequest = true;
    final event = _recordLabel(request.event);
    final literal = RegExp(
      r'(?<![\p{L}\p{N}])' + RegExp.escape(request.event) + r'(?![\p{L}\p{N}])',
      caseSensitive: false,
      unicode: true,
    );
    if (_usableRecordLabel(event) &&
        !_scopeFunctionWords.contains(event) &&
        literal.hasMatch(originalQuestion) &&
        roleReference == null) {
      _structuredSubject = event;
    }
    for (final entry in request.fields.entries) {
      _intents.putIfAbsent(entry.key, () => entry.value);
    }
  }

  String? get role => roleReference?.label;
  final _intents = <_ClaimGap, _RecordIntent>{};
  final _subjects = <_ClaimGap, Set<String>>{};
  Set<_ClaimGap> get fields => _intents.keys.toSet();

  bool get typed =>
      (subject != null || role != null || _hasStructuredRequest) &&
      _intents.isNotEmpty;
  _RecordIntent? intent(_ClaimGap field) => _intents[field];

  bool appliesTo(_ClaimGap field, bool Function(String) namesRecord) =>
      (_subjects[field] ?? const <String>{}).every(namesRecord);

  bool matchesRole(String subject) {
    final reference = roleReference!;
    return subject == reference.label ||
        (!reference.named && subject.endsWith(' ${reference.label}'));
  }
}

Set<_ClaimGap> _requestedRecordFacets(String question) => {
  if (_signerQuestion.hasMatch(question)) _ClaimGap.signer,
  if (_approverQuestion.hasMatch(question)) _ClaimGap.approver,
  if (_ownerQuestion.hasMatch(question)) _ClaimGap.owner,
  if (_supervisorQuestion.hasMatch(question)) _ClaimGap.supervisor,
  if (_capacityQuestion.hasMatch(question)) _ClaimGap.capacity,
  if (_quantityQuestion.hasMatch(question) &&
      !_capacityQuestion.hasMatch(question))
    _ClaimGap.quantity,
  if (_locationQuestion.hasMatch(question) ||
      _facetPossession(
        question,
        'location|venue|dock|quay|bay|pier|room|gate|berth',
      ) ||
      _operationalPlan.hasMatch(question))
    _ClaimGap.location,
  if ((_timeQuestion.hasMatch(question) ||
          _facetPossession(question, 'time|slot') ||
          _operationalPlan.hasMatch(question)) &&
      !_occurrenceQuestion.hasMatch(question))
    _ClaimGap.time,
};

bool _facetPossession(String question, String fields) => RegExp(
  "['’]s (?:(?:start|departure|arrival|check.in|clock.in) )?(?:$fields)\\b",
  caseSensitive: false,
).hasMatch(question);

final _historicalLocation = RegExp(
  r'\b(?:originally|initially|first) (?:assigned|booked)\b',
  caseSensitive: false,
);

final _recordVerb = RegExp(
  '^(?:correction: )?(?:the )?($_recordName) '
  r'((?:has |had )?(?:moved|shifted|relocated|switched|transferred) (?:from|to)|'
  '(?:will |now |still )?(?:uses?|$_scheduleAction)|'
  r'(?:is|was|will be|remains) (?:at|in|on|based at|located at|scheduled for|assigned to|originally assigned(?: to)?|initially assigned(?: to)?)|'
  r'(?:is now|is still) (?:at|in)|'
  r'was (?:first |initially |originally )?booked (?:into|in|at)|'
  r'(?:has|keeps|retains|approved|confirmed|selected|chose|ratified|lists))\b\s*(.*)$',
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
  r'(owns|signed|approved|authorized|authorised|gave the go-ahead for|signed off on|is responsible for) (?:the )?'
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
  r'^(?:the )?(?:dock|quay|pier|bay|gate|room|berth|platform|hall|site|building|warehouse|'
  r'terminal|hangar|lot|stage|desk|station|track)\s+[\p{L}\p{N}_-]+',
  caseSensitive: false,
  unicode: true,
);
final _locationVerb = RegExp(
  r' (?:at|in|into)$|^(?:has |had )?(?:moved|shifted|relocated|switched|transferred) to$',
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

// Recognize the value and its argument separately from surface word order.
// These adapters parse bounded record forms. A textual mention alone cannot
// authorize a field or make an option operative.
const _placeValue =
    r'(?:dock|quay|pier|bay|gate|room|berth|platform|hall|site|building|warehouse|'
    r'terminal|hangar|lot|stage|desk|station|track) [\p{L}\p{N}_-]+';
const _quantityValue = r'[0-9]+(?:[.,][0-9]+)?(?: [\p{L}]+)?';
const _decisionVerb =
    r'confirmed|ratified|approved|authorized|assigned|agreed|adopted|'
    r'considered|floated|suggested|proposed|rejected|voted down|withdrawn';

final _valueFirst = RegExp(
  '^(?:for (?:the )?($_recordName),\\s*)?'
  '(?:transfer to |move to |the )?($_placeValue|$_quantityValue)'
  ' (?:was |were |is )?(?:initially )?($_decisionVerb)'
  '(?: for (?:the )?($_recordName))?(?: in lieu of ($_placeValue))?[.!]?'
  r'$',
  caseSensitive: false,
  unicode: true,
);
final _subjectQuantity = RegExp(
  '^(?:the )?($_recordName) (?:agreed to|approved|authorized|confirmed|ordered|committed to)'
  ' ($_quantityValue)[.!]?'
  r'$',
  caseSensitive: false,
  unicode: true,
);
final _recordDetail = RegExp(
  r'^(?:(?:the|its) )?(capacity|limit|departure|departure time|time|'
  r'supervisor|person in charge)(?: (?:is|was|remains) |:\s*)(?:(now) )?([^;.!?]+)[.!]?$',
  caseSensitive: false,
);
final _namedClock = RegExp(
  "^(?:the )?($_recordName)(?:['’]s)? "
  r'(?:start|departure|arrival|clock.in|check.in)? ?time (?:is|was|remains) (.+?)\.?$',
  caseSensitive: false,
  unicode: true,
);
final _recordSupervisor = RegExp(
  '^(?:the )?($_recordName) (?:is|was) (?:supervised|overseen) by '
  '($_recordName)[.!]?'
  r'$',
  caseSensitive: false,
  unicode: true,
);
final _personLimit = RegExp(
  r'^a ([\w-]+-person limit)[.!]?$',
  caseSensitive: false,
);
final _recordConfirmation = RegExp(
  r'^(?:approved|confirmed|selected|chose|ratified)$',
  caseSensitive: false,
);
final _recordRejection = RegExp(
  r'^(?:it|that|the (?:proposal|suggestion|option)) (?:was |is )?'
  r'(?:rejected|voted down|withdrawn|declined)[.!]?$',
  caseSensitive: false,
);

_RecordState _stateForVerb(String verb) => switch (verb.toLowerCase()) {
  'considered' ||
  'floated' ||
  'suggested' ||
  'proposed' => _RecordState.proposed,
  'rejected' || 'voted down' || 'withdrawn' => _RecordState.rejected,
  'assigned' => _RecordState.recorded,
  _ => _RecordState.confirmed,
};

_RecordFact? _valueFirstFact(String clause) {
  final match = _valueFirst.firstMatch(clause);
  if (match == null) return null;
  final subject = _recordLabel(match[1] ?? match[4] ?? '');
  final value = match[2]!;
  if (!_usableRecordLabel(subject)) return null;
  final field = _recordPlace.hasMatch(value)
      ? _ClaimGap.location
      : _ClaimGap.quantity;
  final state = _stateForVerb(match[3]!);
  return (
    subject: subject,
    values: {field: value},
    emptyOwner: false,
    state: state,
    changesField:
        state == _RecordState.confirmed &&
        (match[5] != null ||
            clause.toLowerCase().startsWith('transfer to ') ||
            clause.toLowerCase().startsWith('move to ')),
  );
}

_RecordFact? _recordFact(String clause) {
  if (_valueFirstFact(clause) case final reverse?) return reverse;
  if (_subjectQuantity.firstMatch(clause) case final quantity?) {
    return (
      subject: _recordLabel(quantity[1]!),
      values: {_ClaimGap.quantity: quantity[2]!},
      emptyOwner: false,
      state: _RecordState.confirmed,
      changesField: false,
    );
  }
  if (_namedClock.firstMatch(clause) case final match?
      when _recordClock.stringMatch(match[2]!) == match[2]) {
    return (
      subject: _recordLabel(match[1]!),
      values: {_ClaimGap.time: match[2]!},
      emptyOwner: false,
      state: _RecordState.recorded,
      changesField: false,
    );
  }
  if (_recordSupervisor.firstMatch(clause) case final match?
      when _namedRole.hasMatch(match[2]!)) {
    return (
      subject: _recordLabel(match[1]!),
      values: {_ClaimGap.supervisor: match[2]!},
      emptyOwner: false,
      state: _RecordState.recorded,
      changesField: false,
    );
  }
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
  var confirmed = false;
  var planned = false;
  final String label;
  if (_recordActor.firstMatch(assertion) case final actor?
      when !_recordPlace.hasMatch(actor[3]!)) {
    label = actor[3]!;
    if (_namedRole.hasMatch(actor[1]!)) {
      final field = switch (actor[2]!.toLowerCase()) {
        'signed' => _ClaimGap.signer,
        'owns' || 'is responsible for' => _ClaimGap.owner,
        _ => _ClaimGap.approver,
      };
      values[field] = actor[1]!;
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
    confirmed =
        _recordConfirmation.hasMatch(verb) ||
        verb.startsWith('now ') ||
        verb.startsWith('is now ');
    planned = verb.startsWith('will ');
    if (_personLimit.firstMatch(argument) case final limit?
        when const {'has', 'keeps', 'retains'}.contains(verb)) {
      values[_ClaimGap.capacity] = limit[1]!;
    }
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
  final location = values[_ClaimGap.location];
  final changesField =
      _isRecordRevision(clause) ||
      (location != null &&
          _replacedRecordLocation(assertion, location) != null);
  return (
    subject: subject,
    values: values,
    emptyOwner: emptyOwner,
    state: changesField || confirmed
        ? _RecordState.confirmed
        : planned
        ? _RecordState.planned
        : _RecordState.recorded,
    changesField: changesField,
  );
}

final _locationArgument = RegExp(r'^(?:to|from|at|in) ', caseSensitive: false);
final _replacementDestination = RegExp(r'\bto\s+', caseSensitive: false);
final _placeOrScheduleVerb = RegExp(
  '\\b(?:uses?|$_scheduleAction|'
  r'scheduled for|approved|confirmed|selected|chose|ratified)\b',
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
  if (_recordClock.matchAsPrefix(timing) case final clock?
      when !_recordConfirmation.hasMatch(verb) || place != null) {
    values[_ClaimGap.time] = clock[0]!;
  }
}

_RecordFact? _bindRecord(_TemporalStatement line, EvidenceExcerpt excerpt) {
  final clause = _claimClause(line);
  final field = _recordOwnerField.firstMatch(clause)?[1]?.trim();
  final detail = _recordDetail.firstMatch(clause);
  if (_previousClaimStatement(line, excerpt) case final previous?
      when _recordRejection.hasMatch(clause)) {
    final proposed = _recordFact(_claimClause(previous));
    if (proposed != null && proposed.state == _RecordState.proposed) {
      return (
        subject: proposed.subject,
        values: proposed.values,
        emptyOwner: false,
        state: _RecordState.rejected,
        changesField: false,
      );
    }
  }
  final direct = _recordFact(clause);
  final inherited =
      direct != null &&
      const {'it', 'they', 'this', 'that'}.contains(direct.subject);
  if (field == null && detail == null && !inherited) return direct;
  // An unlabelled field can inherit only through adjacent fields in the
  // same opened original and speaker turn. Another subject resets the link.
  var previous = _previousClaimStatement(line, excerpt);
  _RecordFact? parent;
  for (var distance = 0; previous != null && distance < 4; distance++) {
    final text = _claimClause(previous);
    parent = _recordFact(text);
    if (parent != null &&
        !const {'it', 'they', 'this', 'that'}.contains(parent.subject)) {
      break;
    }
    parent = null;
    if (!_recordDetail.hasMatch(text) && !_recordOwnerField.hasMatch(text)) {
      break;
    }
    previous = _previousClaimStatement(previous, excerpt);
  }
  if (parent == null) return null;
  final values = <_ClaimGap, String>{...?direct?.values};
  if (field != null &&
      _namedRole.hasMatch(field) &&
      !_unknownRole.hasMatch(field)) {
    values[_ClaimGap.owner] = field;
  }
  if (detail != null) {
    final value = detail[3]!.trim();
    switch (detail[1]!.toLowerCase()) {
      case 'capacity' || 'limit':
        if (RegExp(
          '^$_quantityValue'
          r'$',
          unicode: true,
        ).hasMatch(value)) {
          values[_ClaimGap.capacity] = value;
        }
      case 'departure' || 'departure time' || 'time':
        if (_recordClock.stringMatch(value) == value) {
          values[_ClaimGap.time] = value;
        }
      case 'supervisor' || 'person in charge':
        if (_namedRole.hasMatch(value) && !_unknownRole.hasMatch(value)) {
          values[_ClaimGap.supervisor] = value;
        }
    }
  }
  return (
    subject: parent.subject,
    values: values,
    emptyOwner: field != null && _unknownRole.hasMatch(field),
    state:
        parent.state == _RecordState.proposed ||
            parent.state == _RecordState.rejected
        ? parent.state
        : detail?[2] != null
        ? _RecordState.confirmed
        : direct?.state ?? _RecordState.recorded,
    changesField: detail?[2] != null || (direct?.changesField ?? false),
  );
}

typedef _RecordOffer = ({
  _TemporalStatement line,
  _RecordFact fact,
  String? meetingId,
  DateTime? recordedAt,
  _TemporalStatement? rejection,
});

final _timingUnchanged = RegExp(
  r'\b(?:timing|time|schedule|slot) (?:is |was |remains? )?'
  r'(?:unchanged|the same)\b',
  caseSensitive: false,
);

/// Binding and release use the same original, subject and field model for
/// ordinary lookups and current-status questions. Unselected facts may
/// invalidate an obsolete value. They cannot stand in for a decoy selection.
final class _RecordRelease {
  _RecordRelease({
    required this.scope,
    required this.originals,
    required Map<String, _TemporalStatement> offered,
  }) {
    if (!active) return;
    for (final entry in offered.entries) {
      final line = _presentStatement(entry.value, originals);
      if (line == null) continue;
      final row = _bind(line);
      if (row != null) candidates[entry.key] = row;
    }
  }

  _RecordOffer? _bind(_TemporalStatement line) {
    if (line.start == null || _reportedSpeech.hasMatch(line.quote)) return null;
    final excerpt = originals[_refKey(line.source)]!;
    if (scope.meetingId != null && scope.meetingId != excerpt._meetingId) {
      return null;
    }
    final fact = scope.bind(line, excerpt);
    if (fact == null || !scope.supports(line, excerpt)) return null;
    final next = fact.state == _RecordState.proposed
        ? _writerStatements(excerpt)
              .where(
                (candidate) =>
                    _previousClaimStatement(candidate, excerpt)?.start ==
                    line.start,
              )
              .firstOrNull
        : null;
    return (
      line: line,
      fact: fact,
      meetingId: excerpt._meetingId,
      recordedAt: excerpt._recordedAt,
      rejection: next != null && _recordRejection.hasMatch(_claimClause(next))
          ? next
          : null,
    );
  }

  final _QuestionClaimScope scope;
  final Map<String, EvidenceExcerpt> originals;
  Set<_ClaimGap> get requested => scope.requestedFields;
  bool operative(_ClaimGap field) =>
      scope.record.intent(field) == _RecordIntent.operative;
  final candidates = <String, _RecordOffer>{};
  late final List<_RecordOffer> _allRecords = originals.values
      .expand(_writerStatements)
      .map(_bind)
      .nonNulls
      .toList();
  bool get active => scope.record.typed;

  bool _matchesField(_RecordOffer row, _ClaimGap field) {
    if (field != _ClaimGap.time || scope.record.timeAction == null) return true;
    final verb = _recordVerb.firstMatch(_claimClause(row.line))?[2];
    if (verb == null) return true;
    final recordedAction = _scheduleCategory(
      verb.replaceFirst(RegExp(r'^(?:will|now|still) '), ''),
    );
    return recordedAction == null || recordedAction == scope.record.timeAction;
  }

  Set<_ClaimGap> surviving(_RecordOffer row) {
    final option =
        row.rejection != null ||
        row.fact.state == _RecordState.rejected ||
        row.fact.state == _RecordState.proposed;
    return {
      for (final field in row.fact.values.keys)
        if (requested.contains(field) &&
            _matchesField(row, field) &&
            scope.record.appliesTo(field, scope.namesRecord) &&
            option == (scope.record.intent(field) == _RecordIntent.options) &&
            _supportsRelation(row, field))
          field,
    };
  }

  bool _supportsRelation(_RecordOffer row, _ClaimGap field) {
    final explicitlyHistorical =
        field == _ClaimGap.location &&
        _historicalLocation.hasMatch(_claimClause(row.line));
    return switch (scope.record.intent(field)) {
      _RecordIntent.operative =>
        !explicitlyHistorical &&
            !_obsolete(row, field) &&
            (!scope.record.structured || !_contested(row, field)),
      _RecordIntent.historical =>
        !scope.record.structured ||
            explicitlyHistorical ||
            _obsolete(row, field),
      _RecordIntent.options || null => true,
    };
  }

  bool _contested(_RecordOffer row, _ClaimGap field) {
    final selected = row.fact.values[field]!.toLowerCase();
    return _allRecords.any((other) {
      final value = other.fact.values[field];
      return value != null &&
          value.toLowerCase() != selected &&
          _matchesField(other, field) &&
          other.rejection == null &&
          other.fact.state != _RecordState.proposed &&
          other.fact.state != _RecordState.rejected &&
          !(field == _ClaimGap.location &&
              _historicalLocation.hasMatch(_claimClause(other.line))) &&
          !_obsolete(other, field);
    });
  }

  bool _obsolete(_RecordOffer row, _ClaimGap facet) {
    final value = row.fact.values[facet];
    return _allRecords.any((other) {
      if (!_matchesField(other, facet)) return false;
      if (other.fact.state != _RecordState.confirmed &&
          !(facet == _ClaimGap.owner && other.fact.emptyOwner)) {
        return false;
      }
      final next = other.fact.values[facet];
      if (next?.toLowerCase() == value?.toLowerCase() ||
          (next == null &&
              !(facet == _ClaimGap.owner && other.fact.emptyOwner))) {
        return false;
      }
      final directReplacement =
          facet == _ClaimGap.location &&
          next != null &&
          value != null &&
          _replacedRecordLocation(
                _claimClause(other.line),
                next,
              )?.toLowerCase() ==
              value.toLowerCase();
      if (_revisionKey(other.line.source) == _revisionKey(row.line.source)) {
        final start = (row.line.source.startUtf16 ?? 0) + row.line.start!;
        final nextStart =
            (other.line.source.startUtf16 ?? 0) + other.line.start!;
        if ((other.fact.changesField || directReplacement) && nextStart > start)
          return true;
        return !row.fact.changesField &&
            !other.fact.changesField &&
            row.fact.state == _RecordState.confirmed;
      }
      if (other.recordedAt == null || row.recordedAt == null) return false;
      // A later confirmation resolves this field only. A simultaneous conflicting
      // confirmation in a different meeting leaves the selected value disputed.
      return other.recordedAt!.isAfter(row.recordedAt!) ||
          ((directReplacement || other.meetingId != row.meetingId) &&
              other.recordedAt == row.recordedAt);
    });
  }

  _RecordOffer? explicitReplacement(_RecordOffer row) {
    if (!operative(_ClaimGap.location)) return null;
    final earlier = row.fact.values[_ClaimGap.location];
    if (earlier == null ||
        !_obsolete(row, _ClaimGap.location) ||
        row.fact.state == _RecordState.proposed ||
        row.fact.state == _RecordState.rejected) {
      return null;
    }
    final linked = candidates.values.where((other) {
      if (!other.fact.changesField ||
          other.fact.state != _RecordState.confirmed ||
          !surviving(other).contains(_ClaimGap.location)) {
        return false;
      }
      final clause = _claimClause(other.line);
      return RegExp(
        '(?:from|in lieu of) ${RegExp.escape(earlier)}'
        r'(?:[ .!]|$)',
        caseSensitive: false,
      ).hasMatch(clause);
    }).toList();
    return linked.length == 1 ? linked.single : null;
  }

  /// Preserve a legacy combined schedule claim when the selected move
  /// explicitly says the timing is unchanged and a unique earlier time is
  /// already in the writer's original handoff.
  _RecordOffer? unchangedTime(_RecordOffer row) {
    if (!operative(_ClaimGap.location) ||
        !operative(_ClaimGap.time) ||
        !row.fact.changesField ||
        row.recordedAt == null ||
        !surviving(row).contains(_ClaimGap.location)) {
      return null;
    }
    final excerpt = originals[_refKey(row.line.source)]!;
    final quote =
        _followingClaimQualification(row.line, excerpt, continuity: true) ??
        row.line.quote;
    if (!_timingUnchanged.hasMatch(quote)) return null;
    final prior = candidates.values
        .where(
          (other) =>
              other.recordedAt?.isBefore(row.recordedAt!) == true &&
              surviving(other).contains(_ClaimGap.time) &&
              !_recordCondition.hasMatch(other.line.quote),
        )
        .toList();
    return prior
                .map((other) => other.fact.values[_ClaimGap.time])
                .toSet()
                .length ==
            1
        ? prior.first
        : null;
  }
}

// Match a direct replacement of the location bound by this predicate.
// A contrast elsewhere in the sentence is insufficient.
String? _replacedRecordLocation(String clause, String destination) => RegExp(
  '${RegExp.escape(destination)} instead of ($_placeValue)'
  r'[.!]?\s*$',
  caseSensitive: false,
  unicode: true,
).firstMatch(clause)?[1];

bool _isRecordRevision(String clause) =>
    _explicitRevision.hasMatch(clause) || _recordMovement.hasMatch(clause);

final _recordMovement = RegExp(
  r'\b(?:moved|shifted|relocated|switched|transferred) (?:from|to)\b',
  caseSensitive: false,
);

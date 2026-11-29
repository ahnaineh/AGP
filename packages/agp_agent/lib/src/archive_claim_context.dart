part of 'runtime.dart';

// A question can name the old party as its anchor and ask for the replacement.
// Such a request authorizes the new party only through an explicit, topical
// link in the original, not by expanding the subject set for other claims.
final _replacementPartyQuestion = RegExp(
  r'\b(?:which|what) (?:vendor|supplier|provider|contractor|partner)\b'
  r'[^?!.]{0,120}\b(?:commit(?:ted)? to|cho(?:ose|se)|go with|select(?:ed)?|'
  r'pick(?:ed)?|approve(?:d)?|switch(?:ed)? to|settle(?:d)? on)\b'
  r'([^?!.]*)',
  caseSensitive: false,
);
const _partyName = r'\p{Lu}[\p{L}\p{N}_-]*(?: \p{Lu}[\p{L}\p{N}_-]*){0,4}';
final _partySwitch = RegExp(
  r'^(?:Given [^,.!?]+, )?(?:I|We) '
  r'(?:(?:am |are |support |agreed to |decided to )?'
  r'(?:switch(?:ing|ed)?|chang(?:e|ing|ed)|mov(?:e|ing|ed))) '
  r'(?:the |our )?([^.!?,]{1,80}?) from '
  '($_partyName) to ($_partyName)'
  r'(?=[,.!]|$)',
  unicode: true,
);
final _partyApproval = RegExp(
  r'^(?:I|We) (?:approve[d]?|authorize[d]?|authorise[d]?|confirm(?:ed)?) '
  r'(?:the |an? )?'
  '($_partyName) '
  r'([^,.!?]+)',
  unicode: true,
);
final _orderArtifact = RegExp(r'\b(?:purchase order|contract|work order)\b');
final _amount = RegExp(
  r'^(?:[\d$€£]|(?:one|two|three|four|five|six|seven|eight|nine|ten)\b)',
);
final _orderDelegation = RegExp(
  '^$_partyName '
  r'(?:may|will|can|is authorized to) '
  r'(?:place|issue|sign|execute|submit) (?:it|the (?:purchase |work )?order|'
  r'the contract)\b',
  unicode: true,
);
final _topicToken = RegExp(r'\b\w{4,}\b');
const _maxPartyLinkGap = 480;
const _maxSupplementalApproval = 320;

Set<String> _partyTopicTerms(String text) => {
  for (final match in _topicToken.allMatches(text.toLowerCase()))
    if (!_scopeFunctionWords.contains(match[0]) &&
        !const {
          'actually',
          'still',
          'vendor',
          'supplier',
          'provider',
          'contractor',
          'partner',
          'old',
          'new',
          'also',
        }.contains(match[0]))
      match[0]!
          .replaceFirst(RegExp(r'ies$'), 'y')
          .replaceFirst(RegExp(r's$'), ''),
};

typedef _ArchiveContextLine = (String, SourceRef);

bool _sameOriginal(EvidenceExcerpt a, EvidenceExcerpt b) =>
    _revisionKey(a.source) == _revisionKey(b.source) &&
    a._generation == b._generation &&
    a._meetingId == b._meetingId;

int _originalStart(_TemporalStatement line) =>
    line.source.startUtf16! + line.start!;

bool _coveredPartyLink(
  _TemporalStatement transfer,
  EvidenceExcerpt approval,
  int end,
  Iterable<EvidenceExcerpt> originals,
) {
  var covered = _originalStart(transfer) + transfer.quote.length;
  if (end < covered || end - covered > _maxPartyLinkGap) return false;
  final adjacent =
      originals.where((original) => _sameOriginal(original, approval)).toList()
        ..sort((a, b) => a.source.startUtf16!.compareTo(b.source.startUtf16!));
  for (final original in adjacent) {
    final start = original.source.startUtf16!;
    if (start > covered) return false;
    final until = min(end, original.source.endUtf16!);
    if (until <= covered) continue;
    final between = original.text.substring(covered - start, until - start);
    if (between.split('\n').any(_recordMetadata.hasMatch)) return false;
    covered = until;
    if (covered == end) return true;
  }
  return covered == end;
}

// A bare authorization can inherit the transaction from a nearby, topical
// switch by the same recorded speaker. An explicit artifact topic must agree
// with that switch. A shared vendor name alone does not bind two contracts.
bool _approvalArtifactMatches(String object, Set<String> topic) {
  final artifact = _orderArtifact.firstMatch(object);
  if (artifact == null) return false;
  final modifier = object.substring(0, artifact.start).trim();
  if (modifier.isNotEmpty &&
      _partyTopicTerms(modifier).intersection(topic).isEmpty) {
    return false;
  }
  final rest = object.substring(artifact.end).trim();
  if (rest.isEmpty) return true;
  if (!rest.startsWith('for ')) return false;
  final purpose = rest.substring(4);
  if (_amount.hasMatch(purpose)) return true;
  return _partyTopicTerms(purpose).intersection(topic).isNotEmpty;
}

_TemporalStatement? _linkedPartyApproval(
  _TemporalStatement line,
  EvidenceExcerpt excerpt,
  _QuestionClaimScope scope,
  Iterable<EvidenceExcerpt> originals,
) {
  if (scope.record.typed ||
      (scope.meetingId != null && scope.meetingId != excerpt._meetingId)) {
    return null;
  }
  final request = _replacementPartyQuestion.firstMatch(scope.request);
  final approval = _partyApproval.firstMatch(_claimClause(line));
  final speaker = _claimSpeaker(line, excerpt);
  if (request == null || approval == null || speaker == null) return null;
  final terms = _partyTopicTerms(request[1]!);
  final anchors = scope.names.map(_recordLabel).toSet();
  if (terms.isEmpty || anchors.isEmpty) return null;

  final replacements = <String>{};
  _TemporalStatement? link;
  final party = _recordLabel(approval[1]!);
  var conflictingSwitch = -1;
  for (final original in originals) {
    if (scope.meetingId != null && scope.meetingId != original._meetingId) {
      continue;
    }
    for (final candidate in _writerStatements(original)) {
      final clause = _claimClause(candidate);
      final transfer = _partySwitch.firstMatch(clause);
      if (transfer == null || _recordNonassertion.hasMatch(clause)) continue;
      final from = _recordLabel(transfer[2]!);
      final to = _recordLabel(transfer[3]!);
      if (!anchors.contains(from) || to == from) continue;
      final topic = _partyTopicTerms(transfer[1]!);
      final relevant = topic.intersection(terms).isNotEmpty;
      if (relevant) replacements.add(to);
      if (!_sameOriginal(original, excerpt) ||
          _claimSpeaker(candidate, original) != speaker ||
          !_coveredPartyLink(
            candidate,
            excerpt,
            _originalStart(line),
            originals,
          )) {
        continue;
      }
      // A closer switch by this speaker for the same old party can
      // disambiguate a bare order in favor of a different transaction.
      if (!relevant) {
        conflictingSwitch = max(conflictingSwitch, _originalStart(candidate));
        continue;
      }
      if (to == party &&
          _approvalArtifactMatches(approval[2]!, topic) &&
          (link == null || _originalStart(candidate) > _originalStart(link))) {
        link = candidate;
      }
    }
  }
  return link != null &&
          replacements.length == 1 &&
          _originalStart(link) > conflictingSwitch
      ? link
      : null;
}

_TemporalStatement? _linkedOrderDelegation(
  _TemporalStatement approval,
  EvidenceExcerpt excerpt,
) {
  final next = _writerStatements(
    excerpt,
  ).skipWhile((line) => line.start! <= approval.start!).firstOrNull;
  if (next == null || !_orderDelegation.hasMatch(next.quote)) return null;
  final between = excerpt.text.substring(
    approval.start! + approval.quote.length,
    next.start!,
  );
  return between.trim().isEmpty && !_speakerLineBreak.hasMatch(between)
      ? next
      : null;
}

// Recover a single missing, evidenced approval from the investigator's open
// originals before sampling general context. Keep only complete statements
// from the same speaker, so a neighboring discussion cannot ride along.
Iterable<(SourceRef, String)> _supplementalPartyApprovals(
  _QuestionClaimScope scope,
  List<EvidenceExcerpt> selected,
  Iterable<EvidenceExcerpt> opened,
) sync* {
  if (!_replacementPartyQuestion.hasMatch(scope.request)) return;
  final originals = [...selected, ...opened];
  for (final excerpt in opened) {
    for (final line in _writerStatements(excerpt)) {
      if (selected.any(
        (other) =>
            _sameOriginal(other, excerpt) &&
            other.source.startUtf16! <= _originalStart(line) &&
            other.source.endUtf16! >= _originalStart(line) + line.quote.length,
      )) {
        continue;
      }
      final link = _linkedPartyApproval(line, excerpt, scope, originals);
      if (link == null ||
          !selected.any(
            (item) => _refKey(item.source) == _refKey(link.source),
          )) {
        continue;
      }
      // Retain a whitespace-only seam to the selected passage when the
      // archive split falls just before the approval's speaker turn.
      final prefix = excerpt.text.substring(0, line.start!);
      final start = prefix.length <= 16 && prefix.trim().isEmpty
          ? 0
          : line.start!;
      final last = _linkedOrderDelegation(line, excerpt) ?? line;
      final end = last.start! + last.quote.length;
      if (end - start > _maxSupplementalApproval) continue;
      final source = excerpt.source;
      final ref = SourceRef(
        sourceId: source.sourceId,
        revision: source.revision,
        historical: source.historical,
        startUtf16: source.startUtf16! + start,
        endUtf16: source.startUtf16! + end,
      );
      // Require the narrowed range and shortlist to retain the full link.
      // The caller reopens the exact span against the archive before use.
      final text = excerpt.text.substring(start, end);
      final narrowed = EvidenceExcerpt._(
        ref,
        text,
        excerpt._statementEdges,
        excerpt._meetingId,
        excerpt._recordedAt,
        excerpt._generation,
      );
      if (_coveredPartyLink(link, narrowed, _originalStart(line), [
        ...selected,
        narrowed,
      ])) {
        yield (ref, text);
      }
    }
  }
}

// A contemporary, same-speaker contrast can explain a different person's
// duty without treating it as an assignment of the requested item.
final _assignmentContextRequest = RegExp(
  r'\b(?:assign(?:ed|ment)|owner(?:ship)?|responsib\w+)\b[^?!.]*[?!.]'
  r'.{0,180}\b(?:context|who were they talking about|who did they mean)\b',
  caseSensitive: false,
);
final _itemIdentifier = RegExp(
  r'\b[A-Za-z][A-Za-z0-9]*[-_][0-9][A-Za-z0-9-]*\b',
);
final _roleContextCue = RegExp(
  r'\b(?:once|after|when|if|until) '
  '$_partyName '
  r'(?:completes?|finishes?|signs?|checks?|reviews?|runs?|installs?|'
  r'inspects?|verif(?:y|ies)|delivers?|submits?)\b',
  unicode: true,
);
final _separateDisposition = RegExp(
  r'\b(?:stays?|remains?|is kept|was kept|will stay|will remain)\b',
  caseSensitive: false,
);

Iterable<(_TemporalStatement, _TemporalStatement)> _assignmentContext(
  String question,
  EvidenceExcerpt excerpt,
) sync* {
  if (!_assignmentContextRequest.hasMatch(question)) return;
  final target = _itemIdentifier
      .allMatches(question)
      .map((match) => match[0]!.toLowerCase())
      .toSet()
      .singleOrNull;
  if (target == null) return;
  for (final status in _writerStatements(excerpt)) {
    if (!_mentionsRecord(_claimClause(status), target) ||
        !_separateDisposition.hasMatch(_claimClause(status))) {
      continue;
    }
    final duty = _previousClaimStatement(status, excerpt);
    if (duty == null || _speakerPrefix(duty.quote) == null) continue;
    final clause = _claimClause(duty);
    if (_tentativeOpening.hasMatch(clause) ||
        _recordNonassertion.hasMatch(clause) ||
        !_roleContextCue.hasMatch(clause)) {
      continue;
    }
    final other = _itemIdentifier
        .allMatches(clause)
        .map((match) => match[0]!.toLowerCase())
        .toSet();
    if (other.isNotEmpty && !other.contains(target)) yield (duty, status);
  }
}

List<_ArchiveContextLine> _linkedArchiveContext(
  _TemporalStatement line,
  EvidenceExcerpt excerpt,
  _QuestionClaimScope scope,
  Iterable<EvidenceExcerpt> originals,
) {
  if (scope.meetingId != null && scope.meetingId != excerpt._meetingId) {
    return const [];
  }
  for (final (duty, status) in _assignmentContext(scope.request, excerpt)) {
    if (line.start == duty.start || line.start == status.start) {
      return [
        (
          excerpt.text.substring(
            duty.start!,
            status.start! + status.quote.length,
          ),
          excerpt.source,
        ),
      ];
    }
  }
  // A writer may select the delegated action itself. It can carry its
  // authorization only when the exact preceding statement proves the same link.
  var approval = line;
  if (_orderDelegation.hasMatch(line.quote)) {
    final preceding = _previousClaimStatement(line, excerpt);
    if (preceding == null ||
        _linkedOrderDelegation(preceding, excerpt)?.start != line.start) {
      return const [];
    }
    approval = preceding;
  }
  final link = _linkedPartyApproval(approval, excerpt, scope, originals);
  if (link == null) return const [];
  final delegation = _linkedOrderDelegation(approval, excerpt);
  return [
    (link.quote, link.source),
    (approval.quote, approval.source),
    if (delegation != null) (delegation.quote, delegation.source),
  ];
}

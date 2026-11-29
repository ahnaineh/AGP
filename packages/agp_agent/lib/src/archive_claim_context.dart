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
  r'\b(?:switch(?:ing|ed)?|chang(?:e|ing|ed)|mov(?:e|ing|ed)) '
  r'(?:the |our )?([^.!?,]{1,80}?) from '
  '($_partyName) to ($_partyName)'
  r'(?=[,.!])',
  unicode: true,
);
final _partyApproval = RegExp(
  r'^(?:I|We) (?:approve|authorize|authorise|confirm) (?:the |an? )?'
  '($_partyName) '
  r'([^,.!?]+)',
  unicode: true,
);
final _orderArtifact = RegExp(r'\b(?:purchase order|contract|work order)\b');
final _topicToken = RegExp(r'\b\w{4,}\b');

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

_TemporalStatement? _linkedPartyApproval(
  _TemporalStatement line,
  EvidenceExcerpt excerpt,
  _QuestionClaimScope scope,
  Iterable<EvidenceExcerpt> delivered,
) {
  if (scope.record.typed ||
      (scope.meetingId != null && scope.meetingId != excerpt._meetingId)) {
    return null;
  }
  final request = _replacementPartyQuestion.firstMatch(scope.request);
  final approval = _partyApproval.firstMatch(_claimClause(line));
  final speaker = _speakerPrefix(line.quote)?[1];
  if (request == null ||
      approval == null ||
      speaker == null ||
      scope._hasCompetingVariant(line.quote)) {
    return null;
  }
  final artifact = _orderArtifact.firstMatch(approval[2]!)?[0];
  if (artifact == null) return null;
  final terms = _partyTopicTerms(request[1]!);
  final anchors = scope.names.map(_recordLabel).toSet();
  if (terms.isEmpty || anchors.isEmpty) return null;
  final replacements = <String>{};
  _TemporalStatement? link;
  for (final original in delivered) {
    if (scope.meetingId != null && scope.meetingId != original._meetingId) {
      continue;
    }
    for (final candidate in _writerStatements(original)) {
      final clause = _claimClause(candidate);
      final transfer = _partySwitch.firstMatch(clause);
      if (transfer == null ||
          _recordNonassertion.hasMatch(clause) ||
          _tentativeOpening.hasMatch(clause) ||
          !anchors.contains(_recordLabel(transfer[2]!)) ||
          scope._hasCompetingVariant(candidate.quote) ||
          !scope.allowsExpandedQuote(candidate.quote) ||
          _partyTopicTerms(transfer[1]!).intersection(terms).isEmpty) {
        continue;
      }
      final replacement = _recordLabel(transfer[3]!);
      replacements.add(replacement);
      if (original == excerpt &&
          replacement == _recordLabel(approval[1]!) &&
          candidate.start! < line.start! &&
          _speakerPrefix(candidate.quote)?[1] == speaker &&
          _orderArtifact
              .allMatches(clause)
              .any((match) => match[0] == artifact)) {
        link = candidate;
      }
    }
  }
  return replacements.length == 1 ? link : null;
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

List<String> _linkedArchiveContext(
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
        excerpt.text.substring(
          duty.start!,
          status.start! + status.quote.length,
        ),
      ];
    }
  }
  final link = _linkedPartyApproval(line, excerpt, scope, originals);
  if (link == null) return const [];
  final qualification = _followingClaimQualification(line, excerpt);
  return qualification == null || scope.allowsExpandedQuote(qualification)
      ? [link.quote, qualification ?? line.quote]
      : const [];
}

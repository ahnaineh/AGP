part of 'runtime.dart';

final _propertyList = RegExp(
  r'^for ([^,]+),\s*(?:give|list|report) (?:both )?([^.!?]+)[.!?]',
  caseSensitive: false,
);
final _propertyTargets = RegExp(
  r'^\s*(?:cover|include|for) ([^.!?]+)[.!?]?$',
  caseSensitive: false,
);
final _recordedProperty = RegExp(
  r'^(?:what|which) (?:the )?([^,.!?]+?) (?:was|were|is) '
  r'(?:recorded|reported|listed) (?:for|at) ([^,.!?]+)[.!?]?$',
  caseSensitive: false,
);
final _eachSubject = RegExp(
  r'^each \p{L}+$',
  unicode: true,
  caseSensitive: false,
);
final _propertyJoin = RegExp(r',\s*(?:and )?|\s+and\s+', caseSensitive: false);
final _propertyDeterminer = RegExp(
  r'^(?:the|its|their) ',
  caseSensitive: false,
);
final _propertyLabel = RegExp(r'^[\p{L} -]+$', unicode: true);
final _countProperty = RegExp(r'^number of (.+)$|^(.+) count$');
final _descriptorProperty = RegExp(r'^(.+) (?:colou?r|material)$');
final _propertyCountValue = RegExp(
  r'^(?:has|have|holds|contains) ([0-9]+) (.+)$',
);
final _propertyDescriptorValue = RegExp(r'^(?:uses|has) (?:an? |the )?(.+)$');
final _propertyStatement = RegExp(r'^(?:is|was|were|are|equals|reads) (.+)$');
final _propertyQualifier = RegExp(
  r'\b(?:no |not |never|only|approx\w*|at (?:least|most)|up to|pending|'
  r'tentative\w*|provisional\w*|unless|except|if|but|or)\b|[,;]',
  caseSensitive: false,
);

/// Ordinary property lists have one slot per subject and property. Keep them
/// out of the single-event record resolver. An explicit distributive request
/// licenses the cross product. A bare "respectively" request does not.
final class _IndependentProperties {
  const _IndependentProperties(this.subjects, this.properties);

  final List<String> subjects, properties;

  static _IndependentProperties? parse(_QuestionClaimScope scope) {
    if (scope.currentStatus ||
        scope.record.typed ||
        scope.record.explicitAsOf) {
      return null;
    }
    final question = scope.request.trim();
    final list = _propertyList.firstMatch(question);
    final scalar = _recordedProperty.firstMatch(question);
    if (list == null && scalar == null) return null;
    final String targets;
    final String fields;
    if (list != null) {
      final target = list[1]!.trim();
      final rest = question.substring(list.end).trim();
      if (_eachSubject.hasMatch(target)) {
        final explicit = _propertyTargets.firstMatch(rest)?[1];
        if (explicit == null) return null;
        targets = explicit;
      } else {
        if (rest.isNotEmpty) return null;
        targets = target;
      }
      fields = list[2]!;
    } else {
      targets = scalar![2]!;
      fields = scalar[1]!;
    }
    final subjects = targets.split(_propertyJoin).map((x) => x.trim()).toList();
    final properties = fields
        .split(_propertyJoin)
        .map((text) => text.trim().replaceFirst(_propertyDeterminer, ''))
        .toList();
    if (subjects.length * properties.length > _maxSelectedStatements ||
        subjects.any(
          (subject) =>
              !_scopeNames(subject).any((name) => name == subject) ||
              !scope.names.contains(subject),
        ) ||
        properties.any(
          (field) =>
              !_propertyLabel.hasMatch(field) ||
              _scopeTokens(field).length > 6 ||
              _scopeTokens(field).any(
                (word) => _scopeFunctionWords.contains(word) && word != 'of',
              ),
        )) {
      return null;
    }
    return _IndependentProperties(subjects, properties);
  }

  String? _value(String clause, String subject, String property) {
    final text = clause.trim().toLowerCase().replaceFirst(
      RegExp(r'[.!?]$'),
      '',
    );
    final name = subject.toLowerCase();
    final field = property.toLowerCase();
    // Require the requested subject in the predicate itself, not the title,
    // speaker's name, or a mention elsewhere in the passage.
    for (final prefix in [
      "$name's $field ",
      '$name’s $field ',
      'the $field for $name ',
      '$field for $name ',
      '$name $field ',
    ]) {
      if (text.startsWith(prefix)) {
        return _propertyStatement.firstMatch(text.substring(prefix.length))?[1];
      }
    }
    if (!text.startsWith('$name ')) return null;
    final predicate = text.substring(name.length + 1);
    final count = _countProperty.firstMatch(field);
    if (count != null) {
      final unit = count[1] ?? count[2]!;
      final match = _propertyCountValue.firstMatch(predicate);
      if (match != null) {
        final actual = match[2]!;
        if (_unit(actual) == _unit(unit)) return match[1];
      }
      return null;
    }
    final descriptor = _descriptorProperty.firstMatch(field)?[1];
    if (descriptor != null) {
      final object = _propertyDescriptorValue.firstMatch(predicate)?[1];
      if (object != null && object.endsWith(' $descriptor')) {
        final modifier = object.substring(
          0,
          object.length - descriptor.length - 1,
        );
        if (_scopeTokens(modifier).length == 1 &&
            _propertyLabel.hasMatch(modifier)) {
          return modifier;
        }
      }
    }
    return null;
  }

  static String _unit(String text) => text.endsWith('ies')
      ? '${text.substring(0, text.length - 3)}y'
      : text.replaceFirst(RegExp(r'(?<!s)s$'), '');

  _ReleasedTemporal release(
    Map<String, EvidenceExcerpt> delivered,
    _QuestionClaimScope scope,
    void Function(SourceRef, String)? recordCitation,
  ) {
    final originalLines = [
      for (final excerpt in delivered.values)
        if (scope.meetingId == null || scope.meetingId == excerpt._meetingId)
          for (final line in _writerStatements(excerpt)) (line, excerpt),
    ];
    final lines = <String>{};
    final refs = <SourceRef>{};
    for (final subject in subjects) {
      for (final property in properties) {
        final known = <String, (_TemporalStatement, EvidenceExcerpt, String)>{};
        final qualified =
            <String, (_TemporalStatement, EvidenceExcerpt, String)>{};
        for (final (line, excerpt) in originalLines) {
          final clause = _claimClause(line);
          final value = _value(clause, subject, property);
          if (value == null) continue;
          final following = _followingClaimQualification(line, excerpt);
          final quote = following ?? line.quote;
          final attributed =
              _claimSpeaker(line, excerpt) != null ||
              line.status == _TemporalStatus.reportedSpeech;
          final limited =
              following != null ||
              attributed ||
              _recordCondition.hasMatch(clause) ||
              _propertyQualifier.hasMatch(clause) ||
              _nonOperative.hasMatch(clause) ||
              _recordNonassertion.hasMatch(clause);
          final bucket = limited ? qualified : known;
          bucket.putIfAbsent(
            limited ? quote : value,
            () => (line, excerpt, quote),
          );
        }
        final label = 'the $property for $subject';
        if (known.length > 1) {
          lines.add('The available originals disagree about $label.');
        } else if (known.isEmpty || qualified.isNotEmpty) {
          lines.add(
            'I couldn’t verify $label from the original passages available for this answer.',
          );
        }
        for (final (line, excerpt, quote) in [
          ...known.values,
          ...qualified.values,
        ]) {
          lines.add(
            known.length == 1 && qualified.isEmpty
                ? _ordinaryParaphrase(line, excerpt, null)
                : 'Original excerpt: “$quote”',
          );
          var ref = line.source;
          if (recordCitation != null &&
              quote == line.quote &&
              _claimSpeaker(line, excerpt) == null &&
              line.start != null &&
              ref.startUtf16 != null) {
            final start = ref.startUtf16! + line.start!;
            ref = SourceRef(
              sourceId: ref.sourceId,
              revision: ref.revision,
              historical: ref.historical,
              startUtf16: start,
              endUtf16: start + quote.length,
            );
            recordCitation(ref, quote);
          }
          refs.add(ref);
        }
      }
    }
    return (text: lines.join('\n\n'), refs: refs.toList());
  }
}

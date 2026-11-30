part of 'runtime.dart';

const _archiveComponentInstructions = '''
After memory_search, return {"components":[{"question":"exact request fragment",
"anchors":["exact subject or site from the request"],"status":"stated",
"evidence":["statement ID"]}]}. This is the only final archive reply format.
For conversation with no archive read, use {"text":"reply","evidence":[]}.
Use one exact request fragment for each independent part. When the question
lists multiple named sites, each site name can be its own fragment.
Copy identifying words into anchors, including every applicable site, event,
item, or person that distinguishes this part. An anchor may come from another
part of the same question. For an explicit follow-up it may come from its
provided antecedent. Leave anchors empty only for genuinely unscoped parts
or gaps. For an open-ended list, reuse the fragment and add "instance" copied
from the original (the full site name). It must contain a request anchor.
Choose evidence for each part after reading the surrounding original text.
Each cited account must establish the anchors and the requested relation, not
merely mention the names. A title or timestamp cannot establish the relation.
Use these statuses:
- stated: a supported original account, including an explicit negative, or
  multiple statements needed together for one finding.
- historical: a supported earlier state specifically requested by the user.
- limited: relevant evidence is tentative, conditional, attributed or otherwise
  insufficient. Use gap when no evidence establishes even a useful partial.
- conflict: at least two distinct eligible accounts disagree on this same part.
- superseded: exactly two accounts, newer then earlier, for the same part.
  Use only if the newer record explicitly replaces the earlier one. If the
  change and old value appear in one statement, use stated for that statement.
- gap: no evidence IDs. Always include an explicit gap for any unsupported part.
- note: one user note ID, as an attributed report alongside the original result
  or gap for that part. Notes cannot establish a transcript fact on their own.
Select at most six distinct evidence IDs across up to twelve components.
Use only offered IDs. Do not supply draft text, invented values, or gap reasons.
The app will show original wording. Preserve qualifications, avoid irrelevant
and outdated accounts, honor the requested cutoff, and do not infer that
an event occurred from a plan, approval, recording date, or lack of evidence.
''';

const _componentAssessment =
    'Use the required reply format, including gaps for any unsupported parts.';

enum _ComponentStatus {
  stated,
  historical,
  limited,
  conflict,
  superseded,
  gap,
  note,
}

const _maxArchiveComponents = 12;
const _maxQuestionFragment = 320;

String _componentText(Object? value) {
  final text = _string(value);
  if (text.length > _maxQuestionFragment ||
      text.trim() != text ||
      _referentControlCharacters.hasMatch(text) ||
      _scopeTokens(text).isEmpty) {
    throw const FormatException('Invalid archive component wording');
  }
  return text;
}

// These checks compare literal tokens. They do not interpret the request,
// equate aliases, or infer that a statement entails a requested relationship.
bool _componentAnchor(String text, String anchor) {
  final tokens = _scopeTokens(text).join(' ');
  final label = _scopeTokens(anchor).join(' ');
  // A larger proper name cannot serve as the exact named anchor.
  final extended = _scopeNames(text)
      .map((name) => _scopeTokens(name).join(' '))
      .where((name) => name != label && _mentionsRecord(name, label));
  var remaining = ' $tokens ';
  for (final name in extended) {
    remaining = remaining.replaceAll(' $name ', '  ');
  }
  return remaining.contains(' $label ');
}

typedef _ComponentOriginal = ({
  String id,
  EvidenceExcerpt excerpt,
  SourceRef ref,
  String quote,
  bool qualified,
});

_ArchiveClaimRelease _releaseArchiveComponents(
  Map<String, dynamic> reply,
  Map<String, _TemporalStatement> offers,
  Map<String, EvidenceExcerpt> originals,
  Map<String, MeetingNoteEvidence> notes,
  _QuestionClaimScope scope, {
  required void Function(SourceRef, String) onNarrowCitation,
  required _OnPresentationEvidence onPresentationEvidence,
}) {
  _keys(reply, ['components']);
  final components = reply['components'];
  if (components is! List ||
      components.isEmpty ||
      components.length > _maxArchiveComponents) {
    throw const FormatException('Invalid archive components');
  }
  final lines = <String>{};
  final refs = <SourceRef>[];
  final noteRefs = <NoteCitation>[];
  final selections = <String>{};
  final seen = <(String, String, String?, bool)>{};
  final notesRequiringOriginal = <(String, String, String?, bool), String>{};
  final cutoff = scope.record.explicitAsOf ? scope.record.asOf : null;

  final nextDay = cutoff?.add(const Duration(days: 1));

  bool admitted(EvidenceExcerpt excerpt) =>
      (scope.meetingId == null || scope.meetingId == excerpt._meetingId) &&
      (!scope.record.explicitAsOf ||
          (nextDay != null && excerpt._recordedAt?.isBefore(nextDay) == true));

  _ComponentOriginal? original(String id, List<String> anchors) {
    final offered = offers[id];
    if (offered == null) throw const AgentFailure('unread_evidence');
    final excerpt = originals[_refKey(offered.source)];
    if (excerpt == null) throw const AgentFailure('unread_evidence');
    if (!admitted(excerpt)) return null;
    final line = _presentStatement(offered, originals);
    if (line == null) return null;
    final qualifier = _followingClaimQualification(offered, excerpt);
    final quote = qualifier ?? line.quote;
    final start = quote == offered.quote
        ? offered.start
        : excerpt.text.indexOf(quote);
    if (start == null ||
        start < 0 ||
        !excerpt.text.startsWith(quote, start) ||
        (quote != offered.quote && excerpt.text.lastIndexOf(quote) != start)) {
      return null;
    }
    if (!anchors.every((anchor) => _componentAnchor(quote, anchor))) {
      return null;
    }
    final base = excerpt.source.startUtf16;
    if (base == null) return null;
    return (
      id: id,
      excerpt: excerpt,
      ref: SourceRef(
        sourceId: excerpt.source.sourceId,
        revision: excerpt.source.revision,
        historical: excerpt.source.historical,
        startUtf16: base + start,
        endUtf16: base + start + quote.length,
      ),
      quote: quote,
      qualified: qualifier != null || line.quote != offered.quote,
    );
  }

  for (final item in components) {
    final row = _object(item);
    _keys(row, ['question', 'anchors', 'instance', 'status', 'evidence']);
    final fragment = _componentText(row['question']);
    final anchors = (row['anchors'] as List).map(_componentText).toList();
    final instance = row.containsKey('instance')
        ? _componentText(row['instance'])
        : null;
    final ids = (row['evidence'] as List).map(_string).toList();
    final names = _requestedScopeNames(fragment);
    final requiredAnchors = <String>{
      ?instance,
      for (final anchor in {...names, ...anchors})
        if (instance == null ||
            !_mentionsRecord(instance, _recordLabel(anchor)) ||
            (names.contains(anchor) && _scopeTokens(anchor).length > 1))
          anchor,
    }.toList();
    final status = _ComponentStatus.values.firstWhere(
      (value) => value.name == row['status'],
      orElse: () => throw const FormatException('Invalid component status'),
    );
    final note = status == _ComponentStatus.note;
    final key = (
      fragment,
      (anchors.toList()..sort()).join('\n'),
      instance,
      note,
    );
    selections.addAll(ids);
    if (!scope.request.contains(fragment) ||
        anchors.length > 6 ||
        anchors.toSet().length != anchors.length ||
        anchors.any(
          (anchor) =>
              !_componentAnchor(scope.request, anchor) &&
              !_componentAnchor(scope.question, anchor),
        ) ||
        (instance != null &&
            !anchors.any(
              (anchor) => _mentionsRecord(instance, _recordLabel(anchor)),
            )) ||
        ids.toSet().length != ids.length ||
        selections.length > _maxSelectedStatements ||
        !seen.add(key) ||
        !switch (status) {
          _ComponentStatus.gap => ids.isEmpty,
          _ComponentStatus.note => ids.length == 1,
          _ComponentStatus.conflict => ids.length >= 2,
          _ComponentStatus.superseded => ids.length == 2,
          _ => ids.isNotEmpty,
        }) {
      throw const FormatException('Invalid archive component');
    }
    final label = instance == null ? '“$fragment”' : '“$fragment” ($instance)';
    final gap = 'I couldn’t verify “$fragment” from the available originals.';
    final missingAnchor =
        scope.meetingId == null &&
        scope.names.isNotEmpty &&
        !scope.names.any(
          (name) => {
            ...names,
            ...anchors,
          }.any((anchor) => _componentAnchor(anchor, name)),
        );
    if (note) {
      final entry = notes[ids.single];
      if (entry == null || entry.author != 'user') {
        throw const AgentFailure('unread_evidence');
      }
      final excerpt = originals[_refKey(entry.openedSource)];
      if (!missingAnchor &&
          excerpt != null &&
          admitted(excerpt) &&
          scope.supportsNote(entry, originals) &&
          requiredAnchors.every(
            (anchor) => _componentAnchor(entry.text, anchor),
          )) {
        lines.add(_renderNoteReport(entry));
        notesRequiringOriginal[(key.$1, key.$2, key.$3, false)] = gap;
        noteRefs.add(
          NoteCitation._(
            entry.meetingId,
            entry.noteId,
            entry.revision,
            entry.author,
          ),
        );
      } else {
        lines.add(gap);
      }
      continue;
    }
    final eligible = ids
        .map((id) => original(id, requiredAnchors))
        .whereType<_ComponentOriginal>()
        .toList();
    if (missingAnchor) eligible.clear();
    if (eligible.isEmpty) {
      lines.add(gap);
      continue;
    }
    final complete = eligible.length == ids.length;
    final distinctive = eligible.map((row) => row.quote).toSet().length;
    final newer = eligible.first.excerpt._recordedAt;
    final earlier = eligible.last.excerpt._recordedAt;
    final verifiedOrder =
        status != _ComponentStatus.superseded ||
        (complete &&
            distinctive == 2 &&
            newer != null &&
            earlier != null &&
            newer.isAfter(earlier));
    final fullySupported =
        complete &&
        verifiedOrder &&
        (status != _ComponentStatus.conflict || distinctive >= 2);
    final limited =
        status == _ComponentStatus.limited ||
        eligible.any((row) => row.qualified);
    if (!fullySupported || limited) lines.add(gap);
    if (status == _ComponentStatus.conflict && fullySupported) {
      lines.add('The cited originals disagree about $label.');
    }
    for (final row
        in status == _ComponentStatus.superseded && fullySupported && !limited
            ? eligible.take(1)
            : eligible) {
      final prefix = switch (status) {
        _ComponentStatus.historical => 'Earlier record',
        _ComponentStatus.superseded when fullySupported && !limited =>
          'Later record',
        _ => 'Original excerpt',
      };
      lines.add('$prefix for $label — “${row.quote}”');
      refs.add(row.ref);
      onNarrowCitation(row.ref, row.quote);
      if (fullySupported && !limited && status == _ComponentStatus.stated) {
        onPresentationEvidence(row.id, (
          source: row.ref,
          quote: row.quote,
          meetingId: row.excerpt._meetingId,
          qualified: false,
        ));
      }
    }
  }
  for (final entry in notesRequiringOriginal.entries) {
    if (!seen.contains(entry.key)) lines.add(entry.value);
  }
  return (text: lines.join('\n\n'), refs: refs, notes: noteRefs);
}

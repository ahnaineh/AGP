part of 'runtime.dart';

// A scoped facet carries the requested relation, its object, and its site.
// The speaker, the site, and the object are separate arguments.
typedef _FacetSlot = ({_ClaimGap field, String item, String site});
typedef _FacetFact = ({
  _FacetSlot slot,
  _TemporalStatement line,
  EvidenceExcerpt excerpt,
  String value,
  String? replaces,
  String identity,
  bool inherited,
});

final _facetBoundary = RegExp(
  r'[,;]\s*(?:and )?(?=(?:who|what|which|how|when|where)\b)|'
  r'\s+and\s+(?=(?:who|what|which|how|when|where)\b)',
  caseSensitive: false,
);
final _sitePrefix = RegExp(r'^(?:at|in) ([^,]+),\s*', caseSensitive: false);
final _siteSuffix = RegExp(r'\s+(?:at|in) (.+)$', caseSensitive: false);
final _facetArticle = RegExp(r'^(?:the|its) ', caseSensitive: false);
final _locationRead = RegExp(
  r'^where (?:is|are|can (?:i|we) find) (.+)$',
  caseSensitive: false,
);
final _custodyRead = RegExp(
  r'^who (?:has|holds|is holding) (.+?)(?: now| currently)?$',
  caseSensitive: false,
);
final _countRead = RegExp(
  r'^how many (.+?) (?:are|were) (?:headed|going|being brought|being delivered) to (.+)$',
  caseSensitive: false,
);
final _signerRead = RegExp(r'^who signed (?:for )?(.+)$', caseSensitive: false);
final _dateRead = RegExp(r'^when (?:is|will be) (.+)$', caseSensitive: false);
final _sitesJoin = RegExp(r'\s+and\s+|,\s*', caseSensitive: false);
final _siteGroup = RegExp(r'^each (.+) site$', caseSensitive: false);
final _siteReference = RegExp(r'\b(?:its|there)$', caseSensitive: false);
final _facetLocation = RegExp(
  r'^(.*?) (?:is|are|was|were) (?:now )?(?:stored|kept|located) (?:in|at|on) (.+)$',
  caseSensitive: false,
);
final _facetCustody = RegExp(
  '^($_partyName) (?:now )?(?:has|holds|is holding) (.+)\$',
  unicode: true,
);
final _facetTransfer = RegExp(
  '^($_partyName) (?:has )?(?:taken|took) over (.+?) from ($_partyName)\$',
  unicode: true,
);
final _facetCount = RegExp(
  r'^.+? (?:is|are|will be) (?:bringing|delivering) (\d+) (.+?) to (.+)$',
  caseSensitive: false,
);
final _facetSigning = RegExp(
  '^($_partyName) signed (?:for )?(.+)\$',
  unicode: true,
);
final _facetUnsigned = RegExp(
  r'^(.+) (?:is|remains|was) (?:unsigned|not signed)$',
  caseSensitive: false,
);
final _facetCalendar = RegExp(
  r'^(.+?) (?:is (?:now )?on|is scheduled for|was (?:initially )?scheduled for) '
  r'([^,]+?)(?:, replacing (.+))?$',
  caseSensitive: false,
);
final _facetBooking = RegExp(
  r'^(?:we|they) (?:initially |originally )?(?:booked|scheduled) (.+?) for (.+)$',
  caseSensitive: false,
);
final _facetPast = RegExp(
  r'\b(?:initially|originally|previously|formerly)\b',
  caseSensitive: false,
);
final _facetShort = RegExp(r'^[\p{L}\p{N}][\p{L}\p{N} -]*$', unicode: true);

_EventDate? _facetDate(String wording) {
  final dayFirst = _dayMonthWithoutYear.firstMatch(wording);
  return _parseTemporalDate(
    dayFirst == null ? wording : '${dayFirst[2]} ${dayFirst[1]}',
    null,
  ).$1;
}

String _facetLabel(String text) =>
    _recordLabel(text.trim().replaceFirst(_facetArticle, ''));

/// Applies the same evidence check when offering a statement and releasing a
/// selection. Each slot compares only originals about the same relation.
final class _ScopedFacets {
  _ScopedFacets(String request, {required bool asOf}) {
    if (asOf) return;
    var question = request.trim().replaceFirst(RegExp(r'\?$'), '');
    final leading = _sitePrefix.firstMatch(question);
    String? site = leading?[1];
    if (leading != null) question = question.substring(leading.end);
    final clauses = question.split(_facetBoundary);
    var parsed = 0;
    final dates = <String>[];
    for (final clause in clauses) {
      final count = _countRead.firstMatch(clause);
      if (count != null && _namedSite(count[2]!)) {
        site = count[2]!;
        if (_add(_ClaimGap.quantity, count[1]!, site)) parsed++;
        continue;
      }
      final date = _dateRead.firstMatch(clause);
      if (date != null && clauses.length > 1) {
        dates.add(date[1]!);
        continue;
      }
      final location = _locationRead.firstMatch(clause);
      final custody = _custodyRead.firstMatch(clause);
      final signer = _signerRead.firstMatch(clause);
      final item = location?[1] ?? custody?[1] ?? signer?[1];
      if (item == null) continue;
      final suffix = _siteSuffix.firstMatch(item);
      final explicit =
          suffix?[1] ?? (item.startsWith('its ') ? site : leading?[1]);
      if (explicit == null) continue;
      final object = suffix == null ? item : item.substring(0, suffix.start);
      final group = custody == null
          ? null
          : _siteGroup.firstMatch(explicit)?[1];
      final sites = group == null
          ? explicit.split(_sitesJoin)
          : ['${_facetLabel(group)} *'];
      if (group == null && !sites.every(_namedSite)) continue;
      final field = location != null
          ? _ClaimGap.location
          : custody != null
          ? _ClaimGap.owner
          : _ClaimGap.signer;
      if (sites.every((name) => _add(field, object, name))) {
        parsed++;
        site = sites.singleOrNull;
      }
    }
    if (slots.isNotEmpty) {
      for (final date in dates) {
        if (_add(_ClaimGap.eventDate, date, '')) parsed++;
      }
    }
    complete = parsed == clauses.length;
  }

  static bool _namedSite(String text) => _scopeNames(text).contains(text);
  bool complete = false;
  final slots = <_FacetSlot>{};
  final _rows = <(String, int?), _FacetFact>{};

  bool _add(_ClaimGap field, String item, String site) {
    final label = _facetLabel(item);
    if (!_facetShort.hasMatch(label) || _scopeTokens(label).length > 8) {
      return false;
    }
    slots.add((
      field: field,
      item: label,
      site: site.endsWith(' *') ? site : _facetLabel(site),
    ));
    return true;
  }

  bool _siteMatches(String request, String actual) => request.endsWith(' *')
      ? actual.startsWith(request.substring(0, request.length - 1)) &&
            _scopeTokens(actual).length == _scopeTokens(request).length + 1
      : actual == request;

  void admit(Iterable<EvidenceExcerpt> originals) {
    _rows.clear();
    if (slots.isEmpty) return;
    for (final excerpt in originals) {
      for (final line in _writerStatements(excerpt)) {
        final fact = _bind(line, excerpt);
        if (fact != null) {
          _rows[(_refKey(line.source), line.start)] = fact;
        }
      }
    }
  }

  _FacetFact? fact(_TemporalStatement line) =>
      _rows[(_refKey(line.source), line.start)];

  _FacetFact? _bind(_TemporalStatement line, EvidenceExcerpt excerpt) {
    var clause = _claimClause(line).trim().replaceFirst(RegExp(r'[.!]$'), '');
    if (line.status == _TemporalStatus.reportedSpeech ||
        _reportedSpeech.hasMatch(line.quote) ||
        _nonOperative.hasMatch(clause) ||
        _recordCondition.hasMatch(clause) ||
        (_recordNonassertion.hasMatch(clause) &&
            !_facetUnsigned.hasMatch(clause)) ||
        _followingClaimQualification(line, excerpt) != null) {
      return null;
    }
    final prefix = _sitePrefix.firstMatch(clause);
    if (prefix != null) clause = clause.substring(prefix.end);
    String? site = prefix?[1];
    var inherited = false;
    String? inheritSite([String? nickname]) {
      final names = <String>{};
      var previous = _previousClaimStatement(line, excerpt);
      while (previous != null) {
        final wording = _claimClause(
          previous,
        ).replaceFirst(RegExp(r'[.!]$'), '');
        final explicitSite =
            _sitePrefix.firstMatch(wording)?[1] ??
            _facetCount.firstMatch(wording)?[3] ??
            _siteSuffix.firstMatch(wording)?[1];
        if (explicitSite != null && _namedSite(explicitSite)) {
          names.add(_facetLabel(explicitSite));
        }
        for (final name in _scopeNames(wording)) {
          final label = _facetLabel(name);
          final words = _scopeTokens(label);
          final candidates = slots.expand((slot) {
            if (_siteMatches(slot.site, label)) return [label];
            if (slot.site.endsWith(' *') &&
                words.length > 2 &&
                _siteMatches(slot.site, words.take(2).join(' ')) &&
                slots.any(
                  (query) =>
                      query.field == _ClaimGap.eventDate &&
                      _eventMatches(query.item, label),
                )) {
              return [words.take(2).join(' ')];
            }
            return const <String>[];
          });
          names.addAll(candidates);
        }
        previous = _previousClaimStatement(previous, excerpt);
      }
      final result = names.singleOrNull;
      if (result == null ||
          (nickname != null &&
              !_mentionsRecord(result, _facetLabel(nickname)))) {
        return null;
      }
      inherited = true;
      return result;
    }

    (String, String?) scopedItem(String argument) {
      final suffix = _siteSuffix.firstMatch(argument);
      final actual = suffix?[1];
      if (actual != null && _namedSite(actual)) {
        if (site != null && _facetLabel(site) != _facetLabel(actual)) {
          return (argument, null);
        }
        return (argument.substring(0, suffix!.start), actual);
      }
      return (argument, site);
    }

    final location = _facetLocation.firstMatch(clause);
    final transfer = _facetTransfer.firstMatch(clause);
    final custody = _facetCustody.firstMatch(clause);
    final count = _facetCount.firstMatch(clause);
    final signed = _facetSigning.firstMatch(clause);
    final unsigned = _facetUnsigned.firstMatch(clause);
    final calendar = _facetCalendar.firstMatch(clause);
    final booking = _facetBooking.firstMatch(clause);
    late final _ClaimGap field;
    late final String item;
    late final String value;
    String? replaces;
    if (location != null) {
      field = _ClaimGap.location;
      (item, site) = scopedItem(location[1]!);
      value = location[2]!;
    } else if (transfer != null || custody != null) {
      field = _ClaimGap.owner;
      (item, site) = scopedItem((transfer ?? custody)![2]!);
      if (transfer != null && site == null) site = inheritSite();
      value = (transfer ?? custody)![1]!;
      replaces = transfer?[3];
    } else if (count != null) {
      field = _ClaimGap.quantity;
      item = count[2]!;
      site = _namedSite(count[3]!) ? count[3]! : inheritSite(count[3]!);
      value = count[1]!;
    } else if (signed != null || unsigned != null) {
      field = _ClaimGap.signer;
      (item, site) = scopedItem(signed?[2] ?? unsigned![1]!);
      if (site == null && _siteReference.hasMatch(item)) {
        site = inheritSite();
      }
      value = signed?[1] ?? 'unsigned';
    } else if (calendar != null || booking != null) {
      field = _ClaimGap.eventDate;
      item = (calendar ?? booking)![1]!;
      value = (calendar ?? booking)![2]!;
      replaces = calendar?[3];
      if (_facetDate(value) == null) return null;
      if (replaces != null && _facetDate(replaces) == null) {
        return null;
      }
    } else {
      return null;
    }
    if (!_facetShort.hasMatch(value) && field != _ClaimGap.eventDate) {
      return null;
    }
    final object = _facetLabel(
      item.replaceFirst(RegExp(r' there$', caseSensitive: false), ''),
    );
    final place = site == null ? '' : _facetLabel(site);
    final matches = slots.where(
      (slot) =>
          slot.field == field &&
          (field == _ClaimGap.eventDate
              ? _eventMatches(slot.item, object)
              : _siteMatches(slot.site, place) &&
                    (slot.item == object ||
                        (field == _ClaimGap.quantity &&
                            object.endsWith(' ${slot.item}')))),
    );
    final slot = matches.singleOrNull;
    if (slot == null) return null;
    return (
      slot: slot,
      line: line,
      excerpt: excerpt,
      value: value,
      replaces: replaces,
      identity: field == _ClaimGap.eventDate ? object : place,
      inherited: inherited,
    );
  }

  bool _eventMatches(String requested, String event) {
    if (requested == event) return true;
    // An abbreviated site and event type can only resolve within the same
    // explicitly requested site group, and release requires one event ID.
    final words = _scopeTokens(requested);
    final actual = _scopeTokens(event);
    return words.length == 2 &&
        actual.length >= 3 &&
        actual[1] == words.first &&
        actual.last == words.last &&
        slots.any((slot) => slot.site == '${actual.first} *');
  }

  Set<_ClaimGap> get fields => slots.map((slot) => slot.field).toSet();

  ({Set<_ClaimGap> covered, bool released}) release(
    Iterable<_TemporalStatement> selected,
    Set<String> lines,
    List<SourceRef> refs,
    void Function(SourceRef, String)? narrow,
  ) {
    final selectedFacts = selected.map(fact).nonNulls.toSet();
    final covered = <_ClaimGap>{...fields};
    var released = false;
    for (final slot in slots) {
      final originals = _rows.values.where((row) => row.slot == slot);
      final identities = originals.map((row) => row.identity).toSet();
      final siteGroup = slot.site.endsWith(' *');
      if ((!siteGroup && identities.length != 1) ||
          (siteGroup && identities.length < 2)) {
        covered.remove(slot.field);
      }
      for (final identity in identities) {
        if (!siteGroup && identities.length != 1) break;
        final peers = originals.where((row) => row.identity == identity);
        final eligible = peers.where((row) {
          if (_facetPast.hasMatch(_claimClause(row.line))) return false;
          return !peers.any(
            (next) =>
                next != row &&
                next.replaces != null &&
                _facetLabel(next.replaces!) == _facetLabel(row.value),
          );
        }).toList();
        final values = eligible.map((row) => _facetLabel(row.value)).toSet();
        final row = eligible.where(selectedFacts.contains).firstOrNull;
        if (values.length != 1 || row == null) {
          covered.remove(slot.field);
          continue;
        }
        released = true;
        lines.add(
          row.inherited ? '${row.identity}: ${row.line.quote}' : row.line.quote,
        );
        var ref = row.line.source;
        final start = row.line.start;
        final offset = ref.startUtf16;
        if (narrow != null &&
            start != null &&
            offset != null &&
            !row.inherited) {
          ref = SourceRef(
            sourceId: ref.sourceId,
            revision: ref.revision,
            historical: ref.historical,
            startUtf16: offset + start,
            endUtf16: offset + start + row.line.quote.length,
          );
          narrow(ref, row.line.quote);
        }
        refs.add(ref);
      }
    }
    return (covered: covered, released: released);
  }
}

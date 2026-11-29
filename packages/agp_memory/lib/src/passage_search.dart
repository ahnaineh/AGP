part of 'memory_store.dart';

enum PassageDirection { around, before, after }

/// Verbatim primary evidence from a current source revision. Offsets are
/// half-open UTF-16 code unit offsets into the canonical source content.
class SourcePassage {
  SourcePassage._({
    required this.source,
    required this.generation,
    required this.meetingId,
    required this.recordedAt,
    required this.start,
    required this.end,
    required this.text,
    required this.hasMoreAfter,
    required this.statementEdges,
    this.hasFuzzyMatch = false,
  });

  final SourceRef source;
  final int generation, start, end;
  final String? meetingId;
  final DateTime recordedAt;
  final String text;
  final bool hasMoreAfter, hasFuzzyMatch;
  final SourceStatementEdges statementEdges;
  bool get hasMoreBefore => start > 0;

  Map<String, Object?> toJson() => {
    'source': source.toJson(),
    if (meetingId != null) 'meeting_id': meetingId,
    'recorded_at': recordedAt.toIso8601String(),
    'start_utf16': start,
    'end_utf16': end,
    'text': text,
    'has_more_before': hasMoreBefore,
    'has_more_after': hasMoreAfter,
    if (hasFuzzyMatch) 'fuzzy_match': true,
  };
}

typedef RelatedProposal = ({
  SourcePassage passage,
  SourcePassage anchor,
  String sharedDate,
});

class PassageSearchResult {
  PassageSearchResult._(
    List<SourcePassage> hits, {
    required this.scanLimited,
    this.notebookPassage,
    this.relatedProposal,
    this.decisionPassages = const [],
    this.initialCandidate,
    this.replacementCandidate,
  }) : hits = List.unmodifiable(hits);

  final List<SourcePassage> hits;
  final bool scanLimited;

  /// The original reached via notebook discovery, if one was selected.
  final SourcePassage? notebookPassage;

  /// Independent original with matching local date and event wording.
  /// A discovery lead, without a claim of event identity or chronology.
  final RelatedProposal? relatedProposal;

  /// Original windows ranked for proposal or replacement wording.
  final List<SourcePassage> decisionPassages;
  // Both cues may fall within a single delivered window.
  final SourcePassage? initialCandidate, replacementCandidate;
}

const _passageWidth = 720;
const _passageStride = 360;
const _expansionWidth = 1400;
const _maxPassageSourceBytes = 256 * 1024;
const _maxScanCharacters = 1048576;
const _maxScanSources = 256;
const _passageNotebookPages = 8;
const _passageNotebookRefs = 24;

const _sourcePassageRows = '''
SELECT s.id, s.revision, s.generation, s.meeting_id, v.recorded_at,
       substr(CAST(v.content AS BLOB), 1, ?) AS content,
       length(CAST(v.content AS BLOB)) AS content_bytes
FROM source_heads s
JOIN source_versions v ON v.source_id = s.id AND v.revision = s.revision
WHERE s.state = 'active'
''';

extension PassageSearch on MemoryStore {
  /// Bounded, same-track context for a retained recording mark.
  Future<List<SourcePassage>> nearbyRecordingPassages({
    required String meetingId,
    required String track,
    required String epoch,
    required int offsetMs,
  }) async {
    final prefix = 'asr/$meetingId/$track/$epoch/';
    const start = r"json_extract(v.payload, '$.start_ms')";
    const end = r"json_extract(v.payload, '$.end_ms')";
    const finalized = r"json_extract(v.payload, '$.finalized')";
    final rows = await _rows(
      '''
      $_sourcePassageRows AND s.meeting_id=? AND s.kind='transcript'
        AND substr(s.id, 1, length(?))=?
        AND $finalized=1
        AND $start >= 0 AND $end > $start AND $start < ? AND $end > ?
      ORDER BY max($start - ?, ? - $end, 0), abs($start - ?), s.id LIMIT 3
      ''',
      [
        2160,
        meetingId,
        prefix,
        prefix,
        offsetMs + 15000,
        offsetMs - 15000,
        offsetMs,
        offsetMs,
        offsetMs,
      ],
    );
    return [
      for (final row in rows)
        if (_passageContent(row) case (final text, final limited))
          if (text.isNotEmpty)
            _makePassage(
              row,
              text,
              0,
              _passageBoundary(text, math.min(720, text.length)),
              sourceLimited: limited,
            ),
    ];
  }

  /// Bounded lexical scan over active originals. Exact words rank above
  /// single-edit variants. With notebook discovery, an unscoped multi-term
  /// search can reserve its last slot for one nonoverlapping cited original
  /// when that preserves the exact query terms covered by the raw hits.
  /// A named [decisionTopic] can prioritize one original proposal window and
  /// one change window within the same scan and hit limit. With [outside],
  /// both lexical and notebook results skip overlaps with that original.
  /// [after] restricts lexical matches to the same revision and to text past
  /// the observed passage. Source position is not an event date.
  Future<PassageSearchResult> searchPassages(
    String query, {
    int limit = 3,
    String? meetingId,
    bool includeNotebook = false,
    String? decisionTopic,
    String? rankingIntent,
    SourcePassage? outside,
    SourcePassage? after,
    String? outsideMeetingId,
    List<String> outsideMeetingAliases = const [],
  }) => _db.transaction(() async {
    if (query.trim().isEmpty ||
        query.length > 256 ||
        limit < 1 ||
        limit > 5 ||
        (outsideMeetingAliases.isNotEmpty &&
            (outsideMeetingId == null ||
                outsideMeetingAliases.length > 3 ||
                outsideMeetingAliases.any(
                  (alias) => alias.length > 80 || _passageTerms(alias).isEmpty,
                ))) ||
        (outsideMeetingId != null &&
            (meetingId != null ||
                after != null ||
                includeNotebook ||
                decisionTopic != null)) ||
        (meetingId != null &&
            (meetingId.trim().isEmpty || meetingId.length > 256))) {
      _fail('invalid_request', 'Invalid passage search query, scope or limit');
    }
    final terms = _passageTerms(query);
    if (terms.isEmpty) return PassageSearchResult._([], scanLimited: false);

    // For a cross-meeting subject check, require the same complete phrase.
    // Fuzzy matches and individual matching words are only navigation leads.
    const separator = r'[^\p{L}\p{N}]';
    final subjects = <(RegExp, List<String>)>[
      if (outsideMeetingId != null)
        for (final label in [query, ...outsideMeetingAliases])
          (
            RegExp(
              '(?:^|$separator)'
              '${_passageWord.allMatches(label).map((m) => RegExp.escape(m[0]!)).join(r'[ \t_/-]+')}'
              '(?=\$|$separator)',
              unicode: true,
              caseSensitive: false,
            ),
            _passageTerms(label),
          ),
    ];
    final decision =
        outside == null && after == null && limit > 1 && decisionTopic != null
        ? _DecisionPassages.forTopic(decisionTopic)
        : null;
    final related = decision == null ? null : _RelatedProposals(decisionTopic!);
    // Intent can rerank eligible lexical windows. The original query still
    // determines candidate eligibility, notebook lookup and scope.
    final intentTerms =
        decision != null &&
            rankingIntent != null &&
            rankingIntent.length <= 256 &&
            meetingId == null
        ? _passageTerms(rankingIntent).where((t) => !terms.contains(t))
        : const <String>[];
    final modifiers = intentTerms.take(12 - terms.length).toSet();
    final matches = <_RankedWindow>[];
    final tokenScores = <String, ({int term, int score})?>{};
    var charactersLeft = _maxScanCharacters;
    var sourcesLeft = _maxScanSources;
    var scanLimited = false;
    String? cursor;
    scan:
    while (true) {
      final pageSize = math.min(8, sourcesLeft + 1);
      final rows = await _rows(
        '$_sourcePassageRows'
        '${meetingId == null ? '' : 'AND s.meeting_id = ? '}'
        '${outsideMeetingId == null ? '' : 'AND s.meeting_id != ? '}'
        '${cursor == null ? '' : 'AND s.id > ? '}'
        '${after == null ? '' : 'AND s.id = ? '}'
        'ORDER BY s.id LIMIT ?',
        [
          _maxPassageSourceBytes,
          ?meetingId,
          ?outsideMeetingId,
          ?cursor,
          ?after?.source.sourceId,
          pageSize,
        ],
      );
      for (final row in rows) {
        if (sourcesLeft == 0 || charactersLeft == 0) {
          scanLimited = true;
          break scan;
        }
        cursor = row.read<String>('id');
        sourcesLeft--;
        final (raw, byteLimited) = _passageContent(row);
        final end = _passageBoundary(raw, math.min(charactersLeft, raw.length));
        charactersLeft -= end;
        final sourceLimited = byteLimited || end < raw.length;
        scanLimited |= sourceLimited;
        final source = raw.substring(0, end);
        related?.consider(row, source, sourceLimited);
        decision?.consider(row, source, sourceLimited);
        final matchingSubjects = subjects
            .where((subject) => subject.$1.hasMatch(source))
            .toList();
        if (subjects.isNotEmpty && matchingSubjects.isEmpty) continue;
        final lexical = subjects.isEmpty
            ? _rankPassages(row, source, sourceLimited, terms, tokenScores)
            : matchingSubjects.expand(
                (subject) => _rankPassages(
                  row,
                  source,
                  sourceLimited,
                  subject.$2,
                  // Scores are scoped to the phrase's own term list.
                  outsideMeetingAliases.isEmpty ? tokenScores : {},
                ).where((window) => subject.$1.hasMatch(window.passage.text)),
              );
        matches.addAll(
          modifiers.isEmpty
              ? lexical
              : _rankDecisionIntent(
                  lexical,
                  source,
                  decisionTopic!,
                  modifiers,
                  related!,
                ),
        );
      }
      if (rows.length < pageSize) break;
    }
    if (after != null) {
      matches.removeWhere(
        (candidate) =>
            candidate.passage.source.revision != after.source.revision ||
            candidate.passage.generation != after.generation ||
            candidate.matchStart < after.end,
      );
    }
    matches.sort((a, b) {
      if (outsideMeetingId != null) {
        final date = b.passage.recordedAt.compareTo(a.passage.recordedAt);
        if (date != 0) return date;
      }
      final score = b.score.compareTo(a.score);
      if (score != 0) return score;
      if (after != null) return b.matchStart.compareTo(a.matchStart);
      final date = b.passage.recordedAt.compareTo(a.passage.recordedAt);
      if (date != 0) return date;
      final id = a.passage.source.sourceId.compareTo(b.passage.source.sourceId);
      return id != 0 ? id : a.passage.start.compareTo(b.passage.start);
    });

    final decisionPassages = decision?.select() ?? const <SourcePassage>[];
    final hits = [...decisionPassages];
    final lexicalHits = <SourcePassage, _RankedWindow>{};
    final excluded = [?outside];
    final matchedMeetings = <String?>{};
    for (final candidate in matches) {
      if (outsideMeetingId != null &&
          !matchedMeetings.add(candidate.passage.meetingId)) {
        continue;
      }
      if (hits.length == limit) {
        if (outsideMeetingId != null) scanLimited = true;
        break;
      }
      if (_overlapsPassage(candidate.passage, excluded) ||
          _overlapsPassage(candidate.passage, hits)) {
        continue;
      }
      hits.add(candidate.passage);
      lexicalHits[candidate.passage] = candidate;
    }

    SourcePassage? notebookPassage;
    if (includeNotebook &&
        after == null &&
        limit > math.max(1, decisionPassages.length) &&
        meetingId == null &&
        terms.length > 1 &&
        !terms.any(_containsNumber.hasMatch)) {
      final retainedHits = hits.take(limit - 1);
      final (candidate, limited) = await _notebookPassage(query, terms, [
        ?outside,
        ...retainedHits,
      ]);
      scanLimited |= limited;
      if (candidate != null &&
          !hits.any((hit) => _samePassage(hit, candidate)) &&
          (hits.length < limit ||
              _preservesQueryCoverage(
                hits.last,
                candidate,
                retainedHits,
                terms,
              ))) {
        if (hits.length == limit) hits.removeLast();
        hits.add(candidate);
        notebookPassage = candidate;
      }
    }
    // Only spend a backfill slot. Keep the opening used to derive the
    // pivot and directly ranked decisions. The last backfill can be a notebook hit.
    RelatedProposal? proposal;
    SourcePassage? proposalPivot;
    if (!scanLimited && decision?._initial == null && related != null) {
      final index = hits.lastIndexWhere((p) => !decisionPassages.contains(p));
      if (hits.length < limit || index >= 0) {
        final retained = [...hits];
        if (hits.length == limit) retained.removeAt(index);
        final found = related.fromOpenings(retained, hits);
        if (found != null) {
          proposal = found.proposal;
          proposalPivot = found.pivot;
          if (hits.length == limit) {
            final displaced = hits.removeAt(index);
            if (displaced == notebookPassage) notebookPassage = null;
          }
          hits.add(proposal.passage);
        }
      }
    }
    // Keep ranking, slot selection and discovery based on their original
    // windows. Only change what is opened for a selected lexical hit.
    for (var i = 0; i < hits.length; i++) {
      final selected = hits[i];
      final ranked = lexicalHits[selected];
      if (ranked == null) continue;
      final relatedAnchor = identical(selected, proposal?.anchor);
      final opening = ranked.withContext([
        ...excluded,
        ?after,
        for (var j = 0; j < hits.length; j++)
          if (j != i) hits[j],
      ], pivot: relatedAnchor ? proposalPivot : null);
      hits[i] = opening;
      if (proposal != null && relatedAnchor) {
        proposal = (
          passage: proposal.passage,
          anchor: opening,
          sharedDate: proposal.sharedDate,
        );
      }
    }
    return PassageSearchResult._(
      hits,
      scanLimited: scanLimited,
      notebookPassage: notebookPassage,
      relatedProposal: proposal,
      decisionPassages: List.unmodifiable(decisionPassages),
      initialCandidate: decision?.covering(decision._initial, decisionPassages),
      replacementCandidate: decision?.covering(
        decision._replacement,
        decisionPassages,
      ),
    );
  });

  Future<(SourcePassage?, bool)> _notebookPassage(
    String query,
    List<String> terms,
    Iterable<SourcePassage> protectedHits,
  ) async {
    final ranked = await _searchNotebook(
      query,
      limit: _passageNotebookPages + 1,
      forPassages: true,
    );
    var limited =
        ranked.scanLimited || ranked.hits.length > _passageNotebookPages;
    final lexicalVocabulary = {
      for (final hit in protectedHits) ..._passageVocabulary(hit.text),
    };
    final seen = <(String, int, int?, int?)>{};
    for (final hit in ranked.hits.take(_passageNotebookPages)) {
      final snapshot = await readNotebookPage(
        hit.pageId,
        revision: hit.revision,
      );
      final page = snapshot?.page;
      if (page == null) continue;
      final blocks = {for (final block in page.blocks) block.id: block};
      for (final id in hit.matchingBlockIds) {
        SourcePassage? best;
        var bestOverlap = -1;
        var bestNovelty = -1;
        for (final ref in blocks[id]!.evidence.where(
          (ref) => _searchableNotebookRef(page, ref),
        )) {
          final key = (
            ref.sourceId,
            ref.revision,
            ref.startUtf16,
            ref.endUtf16,
          );
          if (seen.contains(key)) continue;
          if (seen.length == _passageNotebookRefs) return (best, true);
          seen.add(key);
          final passage = ref.startUtf16 == null
              ? await _readShortNotebookOriginal(ref)
              : await _readCitedPassage(ref, withContext: true);
          if (passage == null) {
            limited = true;
            continue;
          }
          if (_overlapsPassage(passage, protectedHits)) continue;
          final overlap = _notebookTermMatches(passage.text, terms).length;
          // Within the same relevant block, prefer originals that contribute
          // additional vocabulary when query coverage ties.
          final novelty = _passageVocabulary(
            passage.text,
          ).difference(lexicalVocabulary).length;
          if (overlap > bestOverlap ||
              (overlap == bestOverlap && novelty > bestNovelty)) {
            best = passage;
            bestOverlap = overlap;
            bestNovelty = novelty;
          }
        }
        if (best != null) return (best, limited);
      }
    }
    return (null, limited);
  }

  /// A whole-source lead can supply exact evidence only when the complete
  /// current original fits in one passage.
  Future<SourcePassage?> _readShortNotebookOriginal(SourceRef ref) async {
    const maxBytes = _passageWidth * 3;
    final rows = await _rows(
      '$_sourcePassageRows AND s.id = ? AND s.revision = ? '
      'AND length(CAST(v.content AS BLOB)) BETWEEN 1 AND ?',
      [maxBytes, ref.sourceId, ref.revision, maxBytes],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final (text, limited) = _passageContent(row);
    if (limited || text.length > _passageWidth) return null;
    return _makePassage(row, text, 0, text.length, sourceLimited: false);
  }

  /// Reads a bounded original at a ranked source offset. A chunk end and query
  /// permit lexical corroboration inside the selected semantic chunk.
  Future<SourcePassage?> openRankedPassage(
    SourceRead lead,
    int offset, {
    int? chunkEnd,
    String? query,
    String? literal,
  }) async {
    final rows = await _rows(
      '$_sourcePassageRows AND s.id = ? AND s.revision = ? AND s.generation = ?',
      [_maxPassageSourceBytes, lead.sourceId, lead.revision, lead.generation],
    );
    if (rows.isEmpty || offset < 0) return null;
    final (text, limited) = _passageContent(rows.single);
    if (offset >= text.length) return null;
    var start = _passageBoundary(text, offset);
    if (literal != null) {
      // SQLite lower() folds only ASCII. Keep offsets in the original string.
      final match = _sqliteFold(text).indexOf(_sqliteFold(literal));
      if (match < 0 || literal.length > _passageWidth) return null;
      final matchEnd = match + literal.length;
      final openingEnd = _passageBoundary(
        text,
        math.min(text.length, start + _passageWidth),
      );
      if (matchEnd > openingEnd) {
        start = _passageBoundary(
          text,
          math.max(
            0,
            math.min(
              match - (_passageWidth - literal.length) ~/ 2,
              text.length - _passageWidth,
            ),
          ),
          forward: true,
        );
      }
    }
    if (chunkEnd != null &&
        query != null &&
        chunkEnd > start + _passageWidth &&
        chunkEnd <= text.length) {
      start = _corroboratedChunkStart(text, start, chunkEnd, query, limited);
    }
    final end = _passageBoundary(
      text,
      math.min(start + _passageWidth, text.length),
    );
    return _makePassage(rows.single, text, start, end, sourceLimited: limited);
  }

  /// Reopens the referenced scalar-aligned span of a current original.
  /// A short citation can also be opened with its surrounding original text.
  Future<SourcePassage?> readCitedPassage(
    SourceRef ref, {
    bool withContext = false,
  }) => _readCitedPassage(ref, withContext: withContext);

  Future<SourcePassage?> _readCitedPassage(
    SourceRef ref, {
    bool withContext = false,
  }) async {
    final start = ref.startUtf16;
    final end = ref.endUtf16;
    if (ref.historical ||
        start == null ||
        end == null ||
        end - start > _passageWidth + (withContext ? 0 : _expansionWidth)) {
      return null;
    }
    // Include one code unit of lookahead for exact citations so a delimiter
    // at the edge can be checked against the source. Keep the UTF-8 byte cap.
    final rows =
        await _rows('$_sourcePassageRows AND s.id = ? AND s.revision = ?', [
          math.min(
            _maxPassageSourceBytes,
            math.min(
                  end + (withContext ? _passageWidth : 1),
                  _maxPassageSourceBytes,
                ) *
                3,
          ),
          ref.sourceId,
          ref.revision,
        ]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    final (text, limited) = _passageContent(row);
    if (end > text.length ||
        !_scalarBoundary(text, start) ||
        !_scalarBoundary(text, end)) {
      return null;
    }
    if (!withContext) {
      return _makePassage(row, text, start, end, sourceLimited: limited);
    }
    // Keep the entire citation in a regular-width original window. Nearby
    // text can supply attribution or qualifications absent from the citation.
    final centered = (start + end - _passageWidth) ~/ 2;
    final windowStart = _passageBoundary(
      text,
      math.max(0, centered),
      forward: true,
    );
    final windowEnd = _passageBoundary(
      text,
      math.min(text.length, windowStart + _passageWidth),
    );
    return _makePassage(
      row,
      text,
      windowStart,
      windowEnd,
      sourceLimited: limited,
    );
  }

  /// Expands a host-produced anchor on the same current revision and generation.
  Future<SourcePassage?> expandPassage(
    SourcePassage anchor, {
    PassageDirection direction = PassageDirection.around,
  }) => _db.transaction(() async {
    final rows = await _rows(
      '$_sourcePassageRows AND s.id = ? AND s.revision = ? AND s.generation = ?',
      [
        math.min(
          _maxPassageSourceBytes,
          (anchor.end + _expansionWidth + 1) * 3,
        ),
        anchor.source.sourceId,
        anchor.source.revision,
        anchor.generation,
      ],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final (text, sourceLimited) = _passageContent(row);
    if (anchor.end > text.length ||
        text.substring(anchor.start, anchor.end) != anchor.text) {
      return null;
    }
    final padding =
        (_passageWidth + _expansionWidth - (anchor.end - anchor.start)) ~/ 2;
    final (start, end) = switch (direction) {
      PassageDirection.before => (
        _passageBoundary(
          text,
          math.max(0, anchor.start - _expansionWidth),
          forward: true,
        ),
        anchor.start,
      ),
      PassageDirection.after => (
        anchor.end,
        _passageBoundary(
          text,
          math.min(text.length, anchor.end + _expansionWidth),
        ),
      ),
      PassageDirection.around => (
        _passageBoundary(
          text,
          math.max(0, anchor.start - padding),
          forward: true,
        ),
        _passageBoundary(text, math.min(text.length, anchor.end + padding)),
      ),
    };
    if (start == end) return null;
    return _makePassage(row, text, start, end, sourceLimited: sourceLimited);
  });
}

String _sqliteFold(String text) =>
    text.replaceAllMapped(RegExp(r'[A-Z]'), (match) => match[0]!.toLowerCase());

(String, bool) _boundedPassagePrefix(String text) {
  if (text.length <= _maxPassageSourceBytes ~/ 3) return (text, false);
  final bytes = const Utf8Encoder().convert(text);
  return _decodePassagePrefix(
    bytes,
    math.min(bytes.length, _maxPassageSourceBytes),
    bytes.length > _maxPassageSourceBytes,
  );
}

int? _selectRankedPassage(
  String text,
  Iterable<MatchingChunk> chunks,
  Set<String> terms,
  bool limited,
) {
  int? best;
  var bestScore = 0;
  for (final chunk in chunks) {
    if (chunk.start >= text.length) continue;
    final start = _passageBoundary(text, chunk.start);
    // A lower-ranked chunk needs query terms together on a complete line.
    // Across a long transcript, scattered overlaps can be incidental.
    final requireCoOccurrence = best != null;
    final opening =
        chunk.end > start + _passageWidth && chunk.end <= text.length
        ? _bestChunkStart(
            text,
            start,
            chunk.end,
            terms,
            limited,
            requireCoOccurrence: requireCoOccurrence,
          )
        : start;
    final score = _completeLineScore(
      text,
      opening,
      terms,
      limited,
      requireCoOccurrence: requireCoOccurrence,
    );
    // Cosine order breaks ties. A semantic-only query retains the first opening.
    if (best == null || score > bestScore) {
      best = opening;
      bestScore = score;
    }
  }
  return best;
}

int _corroboratedChunkStart(
  String text,
  int chunkStart,
  int chunkEnd,
  String query,
  bool limited,
) => _bestChunkStart(
  text,
  chunkStart,
  chunkEnd,
  _passageTerms(query).toSet(),
  limited,
);

int _completeLineScore(
  String text,
  int start,
  Set<String> terms,
  bool sourceLimited, {
  bool requireCoOccurrence = false,
}) {
  if (terms.length < 2) return 0;
  final end = _passageBoundary(
    text,
    math.min(start + _passageWidth, text.length),
  );
  final window = text.substring(start, end);
  final counts = <String, int>{};
  var matchedLines = 0;
  void considerLine(int from, int to) {
    final matches = <String>{};
    for (final match in _passageWord.allMatches(window.substring(from, to))) {
      final term = match[0]!.toLowerCase();
      if (!terms.contains(term)) continue;
      matches.add(term);
      counts.update(term, (count) => math.min(count + 1, 3), ifAbsent: () => 1);
    }
    if (matches.length >= 2) matchedLines++;
  }

  var from = 0;
  var completeStart = start == 0 || _precedingLineBreak(text, start) < start;
  for (final newline in _passageLineEnd.allMatches(window)) {
    if (completeStart) considerLine(from, newline.start);
    from = newline.end;
    completeStart = true;
  }
  final completeEnd = end == text.length
      ? !sourceLimited
      : _passageLineEnd.matchAsPrefix(text, end) != null;
  if (completeStart && completeEnd) considerLine(from, window.length);
  if (counts.length < 2 || (requireCoOccurrence && matchedLines == 0)) {
    return 0;
  }
  // Distinct terms lead. Prefer more complete matching lines on a tie.
  // At most 12 terms contribute, with each term capped at three occurrences.
  return (counts.length * (_passageWidth + 1) + matchedLines) * 37 +
      counts.values.fold(0, (total, count) => total + count);
}

int _bestChunkStart(
  String text,
  int chunkStart,
  int chunkEnd,
  Set<String> terms,
  bool limited, {
  bool requireCoOccurrence = false,
}) {
  if (terms.length < 2) return chunkStart;

  var best = chunkStart;
  var bestScore = _completeLineScore(
    text,
    best,
    terms,
    limited,
    requireCoOccurrence: requireCoOccurrence,
  );
  final last = chunkEnd - _passageWidth;
  const stride = _passageWidth ~/ 4;
  for (
    var offset = math.min(chunkStart + stride, last);
    ;
    offset = math.min(offset + stride, last)
  ) {
    final start = _contextBoundary(text, offset);
    final candidate = _completeLineScore(
      text,
      start,
      terms,
      limited,
      requireCoOccurrence: requireCoOccurrence,
    );
    if (candidate > bestScore) {
      best = start;
      bestScore = candidate;
    }
    if (offset == last) return best;
  }
}

// Surface an independently worded account when it shares the subject of the
// first opening and introduces a different stance. These cues order leads
// only. The investigator still checks identity, scope, and attribution.
final _contraryCue = RegExp(
  r"\b(?:no|not|never|can['’]t|cannot|won['’]t|denied|rejected|declined|cancel(?:ed|led)|object(?:ed|ion))\b",
  caseSensitive: false,
);

typedef _PassageFeatures = ({
  Set<String> terms,
  Set<String> contraryTerms,
  Set<String> otherTerms,
  Set<String> contrarySubjects,
  Set<String> otherSubjects,
});

_PassageFeatures _passageFeatures(
  String text,
  int start,
  Set<String> terms,
  Set<String> subjectTerms,
) {
  final end = _passageBoundary(
    text,
    math.min(start + _passageWidth, text.length),
  );
  final contraryTerms = <String>{};
  final otherTerms = <String>{};
  final contrarySubjects = <String>{};
  final otherSubjects = <String>{};
  for (final line in text.substring(start, end).split(_passageLineEnd)) {
    final words = _passageWord
        .allMatches(line.toLowerCase())
        .map((match) => match[0]!)
        .toList();
    if (!words.any(subjectTerms.contains)) continue;
    final contrary = _contraryCue.hasMatch(line);
    final overlap = words.toSet().intersection(terms);
    if (overlap.length >= 2) {
      (contrary ? contraryTerms : otherTerms).addAll(overlap);
    }
    final subjects = contrary ? contrarySubjects : otherSubjects;
    for (var i = 0; i + 3 < words.length; i++) {
      final phrase = words.sublist(i, i + 4);
      if (phrase.any(subjectTerms.contains) &&
          !phrase.any(_commonWords.contains)) {
        subjects.add(phrase.join(' '));
      }
    }
  }
  return (
    terms: contraryTerms.union(otherTerms),
    contraryTerms: contraryTerms,
    otherTerms: otherTerms,
    contrarySubjects: contrarySubjects,
    otherSubjects: otherSubjects,
  );
}

List<RetrievalHit> _diversifyRankedPassages(
  List<RetrievalHit> hits,
  Map<RetrievalHit, _PassageFeatures> features,
) {
  // Keep the top two leads and the membership of the first five. The third
  // slot can surface an alternative account before same-facet repetitions.
  if (hits.length < 4 || features[hits.first] == null) return hits;
  final first = features[hits.first]!;
  final second = features[hits[1]];
  final contrary = first.contraryTerms.union(second?.contraryTerms ?? {});
  final ordinary = first.otherTerms.union(second?.otherTerms ?? {});
  final seen = first.terms.union(second?.terms ?? {});
  // A correction can use different wording from the query. Require a phrase
  // repeated in both openings as well as a contrary cue on the matching line.
  final repeatedSubjects = first.otherSubjects
      .intersection(second?.otherSubjects ?? {})
      .difference(first.contrarySubjects)
      .difference(second?.contrarySubjects ?? {});
  int priority(RetrievalHit hit) {
    final feature = features[hit];
    if (feature == null) return 0;
    final shared = feature.terms.intersection(seen);
    final sameSubjectCorrection = feature.contrarySubjects.any(
      repeatedSubjects.contains,
    );
    if (shared.length < 2 && !sameSubjectCorrection) return 0;
    final alternative =
        sameSubjectCorrection ||
        feature.contraryTerms
                .difference(contrary)
                .intersection(ordinary)
                .length >=
            2 ||
        feature.otherTerms.difference(ordinary).intersection(contrary).length >=
            2;
    return (alternative ? 13 : 0) + feature.terms.difference(seen).length;
  }

  var best = 2;
  var bestPriority = priority(hits[best]);
  for (var i = 3; i < math.min(5, hits.length); i++) {
    final candidate = priority(hits[i]);
    if (candidate > bestPriority) {
      best = i;
      bestPriority = candidate;
    }
  }
  if (best != 2) hits.insert(2, hits.removeAt(best));
  return hits;
}

bool _overlapsPassage(SourcePassage passage, Iterable<SourcePassage> hits) =>
    hits.any(
      (hit) =>
          hit.source.sourceId == passage.source.sourceId &&
          hit.source.revision == passage.source.revision &&
          hit.start < passage.end &&
          passage.start < hit.end,
    );

bool _samePassage(SourcePassage left, SourcePassage right) =>
    left.source.sourceId == right.source.sourceId &&
    left.start == right.start &&
    left.end == right.end;

bool _preservesQueryCoverage(
  SourcePassage displaced,
  SourcePassage candidate,
  Iterable<SourcePassage> retained,
  List<String> terms,
) {
  // A synthesis window can omit material discussion. Keep the raw opening
  // when a notebook substitution would discard its distinctive query wording.
  final covered = _notebookTermMatches(candidate.text, terms);
  for (final passage in retained) {
    covered.addAll(_notebookTermMatches(passage.text, terms));
  }
  return covered.containsAll(_notebookTermMatches(displaced.text, terms));
}

Set<String> _passageVocabulary(String text) => _passageWord
    .allMatches(text.toLowerCase())
    .map((match) => match[0]!)
    .toSet()
    .difference(_commonWords);

bool _eligibleNotebookRef(SourceRef ref) =>
    !ref.historical &&
    ref.startUtf16 != null &&
    ref.endUtf16! - ref.startUtf16! <= _passageWidth;

bool _searchableNotebookRef(PageDraft page, SourceRef ref) =>
    _eligibleNotebookRef(ref) ||
    (page.kind == 'meeting' && !ref.historical && ref.startUtf16 == null);

/// SQLite text substring stops at NUL. Slice UTF-8 bytes and keep the original
/// BOM and scalar boundaries so offsets still refer to the stored text.
(String, bool) _passageContent(QueryRow row) {
  final bytes = row.read<Uint8List>('content');
  final limited = bytes.length < row.read<int>('content_bytes');
  return _decodePassagePrefix(bytes, bytes.length, limited);
}

(String, bool) _decodePassagePrefix(Uint8List bytes, int end, bool limited) {
  if (limited) {
    var lead = end - 1;
    while (bytes[lead] & 0xc0 == 0x80) {
      lead--;
    }
    final byte = bytes[lead];
    final width = byte < 0x80
        ? 1
        : byte < 0xe0
        ? 2
        : byte < 0xf0
        ? 3
        : 4;
    if (lead + width > end) end = lead;
  }
  final hasBom =
      end >= 3 && bytes[0] == 0xef && bytes[1] == 0xbb && bytes[2] == 0xbf;
  final decoded = utf8.decode(Uint8List.sublistView(bytes, 0, end));
  return (hasBom ? '\ufeff$decoded' : decoded, limited);
}

// Keep hyphenated identifiers such as "AB-120" intact. A different number
// under the same prefix is a different search term.
final _passageWord = RegExp(
  r'\p{L}+[-_]\p{N}[\p{L}\p{N}]*(?:[-_][\p{L}\p{N}]+)*|[\p{L}\p{N}]+',
  unicode: true,
);
final _containsNumber = RegExp(r'\p{N}', unicode: true);
final _lettersOnly = RegExp(r'^\p{L}+$', unicode: true);
const _commonWords = {
  'a',
  'an',
  'and',
  'are',
  'as',
  'at',
  'be',
  'been',
  'by',
  'did',
  'do',
  'does',
  'for',
  'from',
  'had',
  'has',
  'have',
  'how',
  'i',
  'in',
  'is',
  'it',
  'of',
  'on',
  'or',
  'should',
  'that',
  'the',
  'their',
  'there',
  'they',
  'this',
  'to',
  'was',
  'were',
  'what',
  'when',
  'where',
  'which',
  'who',
  'will',
  'with',
  'would',
  'you',
};

List<String> _passageTerms(String query) {
  final words = _passageWord
      .allMatches(query)
      .map((match) => match[0]!.toLowerCase())
      .toSet();
  final meaningful = words.difference(_commonWords);
  return (meaningful.isEmpty ? words : meaningful).take(12).toList();
}

// A standalone recording header also starts a new record.
final _decisionRecordHeader = RegExp(
  r'^Meeting:[ \t]*([^\r\n]*)(?:\r?\nRecorded:[^\r\n]*)?|^Recorded:[^\r\n]*',
  multiLine: true,
);

// Lexical windows arrive in offset order. A project-qualified meeting header
// permits local event shorthand until the next record. Cross-record windows
// and unrelated lexical matches retain their ordinary score.
Iterable<_RankedWindow> _rankDecisionIntent(
  Iterable<_RankedWindow> windows,
  String source,
  String subject,
  Set<String> modifiers,
  _RelatedProposals related,
) sync* {
  final named = RegExp(
    r'(?:^|[.!?:]\s*|\b(?:the|a|an|our|for)\s+)' +
        RegExp.escape(subject) +
        r'\b',
    multiLine: true,
    caseSensitive: false,
  );
  final headers = _decisionRecordHeader.allMatches(source).iterator;
  var next = headers.moveNext() ? headers.current : null;
  var projectRecord = false;
  for (final window in windows) {
    final passage = window.passage;
    while (next != null && next.start <= passage.start) {
      projectRecord = related.project.hasMatch(next[1] ?? '');
      next = headers.moveNext() ? headers.current : null;
    }
    final scoped =
        (next == null || next.start >= passage.end) &&
        (named.hasMatch(passage.text) ||
            (projectRecord &&
                related.shorthand?.hasMatch(passage.text) == true));
    // Each distinct exact modifier has the weight of one exact lexical term.
    final bonus = scoped
        ? _passageVocabulary(passage.text).intersection(modifiers).length * 32
        : 0;
    window.score += bonus;
    yield window;
  }
}

Iterable<_RankedWindow> _rankPassages(
  QueryRow row,
  String text,
  bool sourceLimited,
  List<String> terms,
  Map<String, ({int term, int score})?> tokenScores,
) sync* {
  final anchors = <({int start, int end, int term, int score})>[];
  for (final token in _passageWord.allMatches(text)) {
    // A scan cut at the end of a token cannot establish an exact word.
    if (sourceLimited && token.end == text.length) break;
    final word = token[0]!.toLowerCase();
    if (!tokenScores.containsKey(word)) {
      tokenScores[word] = _matchPassageWord(word, terms);
    }
    final match = tokenScores[word];
    if (match != null) {
      anchors.add((
        start: token.start,
        end: token.end,
        term: match.term,
        score: match.score,
      ));
    }
  }
  if (anchors.isEmpty) return;

  var first = 0;
  for (var offset = 0; offset < text.length; offset += _passageStride) {
    final start = _lineBoundary(text, offset);
    final end = _lineBoundary(
      text,
      math.min(start + _passageWidth, text.length),
    );
    while (first < anchors.length && anchors[first].start < start) {
      first++;
    }
    if (first == anchors.length) break;
    final best = List<int>.filled(terms.length, 0);
    var count = 0;
    var matchEnd = 0;
    for (var i = first; i < anchors.length && anchors[i].start < end; i++) {
      final anchor = anchors[i];
      if (anchor.end <= end) {
        best[anchor.term] = math.max(best[anchor.term], anchor.score);
        count++;
        matchEnd = anchor.end;
      }
    }
    if (count > 0) {
      final relevance = best.fold<int>(0, (sum, score) => sum + score);
      yield _RankedWindow(
        row: row,
        text: text,
        sourceLimited: sourceLimited,
        matchStart: anchors[first].start,
        matchEnd: matchEnd,
        passage: _makePassage(
          row,
          text,
          start,
          end,
          sourceLimited: sourceLimited,
          hasFuzzyMatch: best.contains(1),
        ),
        score: relevance * 16 + math.min(count, 8),
      );
    }
    if (end == text.length) break;
  }
}

class _RankedWindow {
  _RankedWindow({
    required this.row,
    required this.text,
    required this.sourceLimited,
    required this.matchStart,
    required this.matchEnd,
    required this.passage,
    required this.score,
  });

  final QueryRow row;
  final String text;
  final bool sourceLimited;
  final int matchStart, matchEnd;
  final SourcePassage passage;
  int score;

  SourcePassage withContext(
    Iterable<SourcePassage> neighbors, {
    SourcePassage? pivot,
  }) {
    // The original clause that justified a related-proposal slot must
    // remain visible alongside the lexical matches in its opening.
    final first = pivot == null
        ? matchStart
        : math.min(matchStart, pivot.start);
    final last = pivot == null ? matchEnd : math.max(matchEnd, pivot.end);
    var lower = 0;
    var upper = text.length;
    for (final other in neighbors) {
      if (other.source.sourceId != passage.source.sourceId ||
          other.source.revision != passage.source.revision) {
        continue;
      }
      if (other.end <= first) lower = math.max(lower, other.end);
      if (other.start >= last) upper = math.min(upper, other.start);
    }
    final (start, end) = _contextWindow(
      text,
      first,
      last,
      lower: lower,
      upper: upper,
      sourceLimited: sourceLimited,
    );
    // Downstream readers can verify a complete first turn from a literal
    // preceding line break. Include it when the span has room.
    final lineBreak = _precedingLineBreak(text, start);
    final from = lineBreak >= lower && end - lineBreak <= _passageWidth
        ? lineBreak
        : start;
    return _makePassage(
      row,
      text,
      from,
      end,
      sourceLimited: sourceLimited,
      hasFuzzyMatch: passage.hasFuzzyMatch,
    );
  }
}

final _passageLineEnd = RegExp(r'\r\n|[\r\n\x85\u2028\u2029]');
const _statementPunctuation = '.!?؟۔。！？';
const _statementClosers = r'''"'”’»）)]''';
final _passageStatementEnd = RegExp(
  r'''(?:[.!?؟۔]+["'”’»）)\]]*(?=\s|$)|[。！？]+["'”’»）)\]]*)''',
);

/// Statement boundaries verified against the source around a verbatim span.
/// These flags do not disclose the text beyond the span.
class SourceStatementEdges {
  const SourceStatementEdges._({
    required this.startsLine,
    required this.startsStatement,
    required this.endsDelimiter,
    required this.reachesSourceEnd,
  });

  static final delimiters = RegExp(
    '(?<lineBreak>${_passageLineEnd.pattern})|${_passageStatementEnd.pattern}',
  );

  final bool startsLine, startsStatement, endsDelimiter, reachesSourceEnd;

  factory SourceStatementEdges.fromSource(
    String text,
    int start,
    int end, {
    bool sourceLimited = false,
  }) {
    var left = start;
    while (left > 0) {
      final previous = text[left - 1];
      if (_passageLineEnd.hasMatch(previous) || previous.trim().isNotEmpty) {
        break;
      }
      left--;
    }
    final startsLine =
        left == 0 ||
        (_passageLineEnd.hasMatch(text[left - 1]) &&
            _endsDelimiter(text, left));
    final reachesSourceEnd = end == text.length && !sourceLimited;
    return SourceStatementEdges._(
      startsLine: startsLine,
      startsStatement: startsLine || _endsDelimiter(text, left),
      endsDelimiter:
          (reachesSourceEnd || end < text.length) && _endsDelimiter(text, end),
      reachesSourceEnd: reachesSourceEnd,
    );
  }

  static bool _endsDelimiter(String text, int end) {
    if (end == 0) return false;
    final previous = text[end - 1];
    if (_passageLineEnd.hasMatch(previous)) {
      return previous != '\r' || end == text.length || text[end] != '\n';
    }
    var start = end;
    while (start > 0 && _statementClosers.contains(text[start - 1])) {
      start--;
    }
    final punctuationEnd = start;
    while (start > 0 && _statementPunctuation.contains(text[start - 1])) {
      start--;
    }
    return start < punctuationEnd &&
        _passageStatementEnd.matchAsPrefix(text, start)?.end == end;
  }
}

int _precedingLineBreak(String text, int offset) {
  if (offset == 0) return offset;
  final before = offset - 1;
  if (_passageLineEnd.matchAsPrefix(text, before)?.end != offset) return offset;
  return _contextBoundary(text, before);
}

(int, int) _contextWindow(
  String text,
  int matchStart,
  int matchEnd, {
  required int lower,
  required int upper,
  required bool sourceLimited,
}) {
  // Inspect at most one window of context on each side. A local slice or a
  // truncated source does not itself establish a turn or statement boundary.
  final origin = _contextBoundary(
    text,
    math.max(lower, matchStart - _passageWidth),
    forward: true,
  );
  final limit = _contextBoundary(
    text,
    math.min(upper, matchEnd + _passageWidth),
  );
  final local = text.substring(origin, limit);
  final first = matchStart - origin;
  final last = matchEnd - origin;
  final completeEnd = limit == text.length && !sourceLimited;
  var blockStart = 0;
  var blockEnd = local.length;
  final lines = <int>[];
  var lineStart = 0;
  var knownStart = origin == 0 || _precedingLineBreak(text, origin) != origin;
  if (knownStart) lines.add(0);
  for (final lineBreak in _passageLineEnd.allMatches(local)) {
    if (sourceLimited &&
        limit == text.length &&
        lineBreak.end == local.length &&
        local.codeUnitAt(lineBreak.start) == 0x0d &&
        lineBreak.end - lineBreak.start == 1) {
      break; // The scan may have stopped between CR and LF.
    }
    if (knownStart &&
        local.substring(lineStart, lineBreak.start).trim().isEmpty) {
      if (lineBreak.end <= first) blockStart = lineBreak.end;
      if (lineStart >= last) blockEnd = math.min(blockEnd, lineStart);
    }
    lines.add(lineBreak.end);
    lineStart = lineBreak.end;
    knownStart = true;
  }
  if (completeEnd) lines.add(local.length);
  for (final header in _decisionRecordHeader.allMatches(local)) {
    if (header.start <= first) blockStart = math.max(blockStart, header.start);
    if (header.start >= last) blockEnd = math.min(blockEnd, header.start);
  }

  final center = (first + last - _passageWidth) ~/ 2;
  final preferred = center
      .clamp(blockStart, math.max(blockStart, blockEnd - _passageWidth))
      .toInt();
  (int, int)? aligned(List<int> edges) {
    (int, int)? best;
    num bestDistance = double.infinity;
    var right = 0;
    for (final start in edges) {
      if (start < blockStart) continue;
      if (start > first) break;
      while (right + 1 < edges.length &&
          edges[right + 1] <= math.min(blockEnd, start + _passageWidth)) {
        right++;
      }
      final end = edges[right];
      if (end < last) continue;
      final distance =
          (start - preferred).abs() +
          (end - math.min(blockEnd, preferred + _passageWidth)).abs();
      if (distance < bestDistance) {
        best = (origin + start, origin + end);
        bestDistance = distance;
      }
    }
    return best;
  }

  final wholeTurns = aligned(lines);
  if (wholeTurns != null) return wholeTurns;
  for (final statement in _passageStatementEnd.allMatches(local)) {
    if (statement.end < local.length || completeEnd) {
      lines.add(statement.end);
    }
  }
  lines.sort();
  final wholeStatements = aligned(lines);
  if (wholeStatements != null) return wholeStatements;

  final start = _contextBoundary(text, origin + preferred, forward: true);
  final end = _contextBoundary(
    text,
    math.min(origin + blockEnd, start + _passageWidth),
  );
  return (start, end);
}

int _contextBoundary(String text, int offset, {bool forward = false}) {
  if (offset > 0 &&
      offset < text.length &&
      text.codeUnitAt(offset - 1) == 0x0d &&
      text.codeUnitAt(offset) == 0x0a) {
    return offset + (forward ? 1 : -1);
  }
  return _passageBoundary(text, offset, forward: forward);
}

({int term, int score})? _matchPassageWord(String word, List<String> terms) {
  final exact = terms.indexOf(word);
  if (exact != -1) return (term: exact, score: 2);
  if (word.length < 3 || word.length > 48 || !_lettersOnly.hasMatch(word)) {
    return null;
  }
  for (var i = 0; i < terms.length; i++) {
    final term = terms[i];
    if (term.length >= 4 &&
        term.length <= 48 &&
        _lettersOnly.hasMatch(term) &&
        _oneEditApart(word, term)) {
      return (term: i, score: 1);
    }
  }
  return null;
}

/// One insertion, deletion, substitution or adjacent transposition.
bool _oneEditApart(String left, String right) {
  if ((left.length - right.length).abs() > 1) return false;
  final shorter = left.length <= right.length ? left : right;
  final longer = left.length <= right.length ? right : left;
  var i = 0;
  while (i < shorter.length && shorter.codeUnitAt(i) == longer.codeUnitAt(i)) {
    i++;
  }
  if (shorter.length != longer.length) {
    return shorter.substring(i) == longer.substring(i + 1);
  }
  if (i == shorter.length) return false;
  return shorter.substring(i + 1) == longer.substring(i + 1) ||
      (i + 1 < shorter.length &&
          shorter.codeUnitAt(i) == longer.codeUnitAt(i + 1) &&
          shorter.codeUnitAt(i + 1) == longer.codeUnitAt(i) &&
          shorter.substring(i + 2) == longer.substring(i + 2));
}

SourcePassage _makePassage(
  QueryRow row,
  String text,
  int start,
  int end, {
  required bool sourceLimited,
  bool hasFuzzyMatch = false,
}) => SourcePassage._(
  source: SourceRef(
    sourceId: row.read<String>('id'),
    revision: row.read<int>('revision'),
  ),
  generation: row.read<int>('generation'),
  meetingId: row.readNullable<String>('meeting_id'),
  recordedAt: DateTime.fromMicrosecondsSinceEpoch(
    row.read<int>('recorded_at'),
    isUtc: true,
  ),
  start: start,
  end: end,
  text: text.substring(start, end),
  hasMoreAfter: end < text.length || sourceLimited,
  statementEdges: SourceStatementEdges.fromSource(
    text,
    start,
    end,
    sourceLimited: sourceLimited,
  ),
  hasFuzzyMatch: hasFuzzyMatch,
);

int _lineBoundary(String text, int offset) {
  if (offset == 0 || offset == text.length) return offset;
  final safe = _passageBoundary(text, offset);
  final newline = text.lastIndexOf('\n', safe - 1);
  return newline >= math.max(0, safe - 80) ? newline + 1 : safe;
}

int _passageBoundary(String text, int offset, {bool forward = false}) =>
    _scalarBoundary(text, offset) ? offset : offset + (forward ? 1 : -1);

// Decision cues are for ranking original text. They do not assert status,
// pair an event across aliases, or supply an event year.
final _conditionalDecision = RegExp(
  r'\b(?:if|unless|might|could|would|fallback|standby)\b',
  caseSensitive: false,
);
const _decisionMonth =
    r'(?:January|February|March|April|May|June|July|August|September|October|November|December)';
final _decisionDate = RegExp(
  r'\b(?:\d{4}-\d{2}-\d{2}|' + _decisionMonth + r' \d{1,2})\b',
  caseSensitive: false,
);
final _relativeDecisionDate = RegExp(
  r'\b' + _decisionMonth + r' \d{1,2} (?:this|last) year\b',
  caseSensitive: false,
);
final _recordedDecisionHeader = RegExp(
  r'^Recorded: \d{4}-\d{2}-\d{2}(?:T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z)?$',
);
final _decisionMetadata = RegExp(
  r'^(?:Meeting|Recorded|Speaker identity|Topic):',
);

typedef _DecisionMatch = ({SourcePassage passage, bool dated});

class _DecisionPassages {
  _DecisionPassages(this.initial, this.replacement);

  static _DecisionPassages? forTopic(String topic) {
    if (topic.length > 256) return null;
    final words = _passageWord
        .allMatches(topic)
        .map((word) => word[0]!)
        .toList();
    if (words.length < 2 || words.length > 8) return null;
    final subject = '(?:the )?${words.map(RegExp.escape).join(r'\s+')}';
    // Restrict the subject of the decision to the requested phrase. A
    // qualified name containing it can denote a parallel event.
    const clauseStart = r'(?:^|:\s+|[.!?]\s+)';
    return _DecisionPassages(
      RegExp(
        r'\b(?:original|initial|first) (?:target|date) for '
        '$subject (?:is|was)\\b|'
        r'\b(?:originally|initially) (?:planned|scheduled) '
        '$subject for\\b|'
        '$clauseStart$subject was (?:originally|initially) (?:planned|scheduled) for\\b|'
        r'\bproposed (?:(?:a|an) )?(?:(?:public|private|tentative|restricted) )?'
        '$subject (?:for|on)\\b',
        caseSensitive: false,
      ),
      RegExp(
        r'\b(?:moved|rescheduled|replaced) '
        '$subject(?: target| date)? (?:to|with)\\b|'
        '$clauseStart$subject (?:(?:target|date) changed|'
        '(?:was )?(?:moved|rescheduled)) to\\b',
        caseSensitive: false,
      ),
    );
  }

  final RegExp initial, replacement;
  _DecisionMatch? _initial, _replacement;

  SourcePassage? covering(_DecisionMatch? match, List<SourcePassage> selected) {
    if (match == null) return null;
    final candidate = match.passage;
    return selected.firstWhere(
      (p) =>
          p.source.sourceId == candidate.source.sourceId &&
          p.start <= candidate.start &&
          p.end >= candidate.end,
    );
  }

  List<SourcePassage> select() {
    final first = _initial?.passage;
    final later = _replacement?.passage;
    if (first == null) return [?later];
    if (later == null || first.source.sourceId != later.source.sourceId) {
      return [first, ?later];
    }
    if (first.start <= later.start && later.end <= first.end) return [first];
    if (later.start <= first.start && first.end <= later.end) return [later];
    return [first, later];
  }

  void consider(QueryRow row, String text, bool limited) {
    int? header;
    var previousStart = 0;
    var start = 0;
    while (start < text.length) {
      final newline = text.indexOf('\n', start);
      if (newline == -1 && limited) break;
      final end = newline < 0 ? text.length : newline + 1;
      final line = text.substring(start, end).trim();
      if (line.isEmpty ||
          line.startsWith('Meeting:') ||
          line.startsWith('Recorded:')) {
        header = _recordedDecisionHeader.hasMatch(line) ? start : null;
        previousStart = end;
      } else if (_decisionMetadata.hasMatch(line)) {
        previousStart = end;
      } else if (line.length <= _passageWidth) {
        final changed =
            replacement.hasMatch(line) && !_conditionalDecision.hasMatch(line);
        if (changed || initial.hasMatch(line)) {
          final nextNewline = text.indexOf('\n', end);
          final nextEnd = nextNewline == -1
              ? (limited ? end : text.length)
              : nextNewline + 1;
          final next = text.substring(end, nextEnd).trim();
          final windowEnd =
              next.isEmpty ||
                  _decisionMetadata.hasMatch(next) ||
                  nextEnd - start >= _passageWidth
              ? end
              : nextEnd;
          final anchor = header;
          final windowStart =
              anchor != null &&
                  windowEnd - anchor < _passageWidth &&
                  _relativeDecisionDate.hasMatch(line)
              ? anchor
              : windowEnd - previousStart < _passageWidth
              ? previousStart
              : start;
          // Include the preceding newline when possible so the consumer can
          // see a complete first line even inside a larger imported archive.
          final from = windowStart == 0 ? 0 : windowStart - 1;
          if (windowEnd - from <= _passageWidth) {
            final candidate = (
              passage: _makePassage(
                row,
                text,
                from,
                windowEnd,
                sourceLimited: limited,
              ),
              dated: _decisionDate.hasMatch(line),
            );
            final current = changed ? _replacement : _initial;
            if (current == null || (!current.dated && candidate.dated)) {
              if (changed) {
                _replacement = candidate;
              } else {
                _initial = candidate;
              }
            }
          }
        }
        previousStart = start;
      } else {
        previousStart = end;
      }
      start = end;
    }
  }
}

part of 'memory_store.dart';

/// Generic English function words, not tuned to any benchmark.
const _stopwords = {
  'a',
  'about',
  'above',
  'after',
  'again',
  'all',
  'am',
  'an',
  'and',
  'any',
  'are',
  'as',
  'at',
  'be',
  'because',
  'been',
  'before',
  'being',
  'below',
  'between',
  'both',
  'but',
  'by',
  'can',
  'could',
  'did',
  'do',
  'does',
  'doing',
  'down',
  'during',
  'each',
  'few',
  'for',
  'from',
  'further',
  'had',
  'has',
  'have',
  'having',
  'he',
  'her',
  'here',
  'hers',
  'him',
  'his',
  'how',
  'i',
  'if',
  'in',
  'into',
  'is',
  'it',
  'its',
  'just',
  'me',
  'more',
  'most',
  'my',
  'no',
  'nor',
  'not',
  'now',
  'of',
  'off',
  'on',
  'once',
  'only',
  'or',
  'other',
  'our',
  'ours',
  'out',
  'over',
  'own',
  'same',
  'she',
  'should',
  'so',
  'some',
  'such',
  'than',
  'that',
  'the',
  'their',
  'them',
  'then',
  'there',
  'these',
  'they',
  'this',
  'those',
  'through',
  'to',
  'too',
  'under',
  'until',
  'up',
  'us',
  'very',
  'was',
  'we',
  'were',
  'what',
  'when',
  'where',
  'which',
  'while',
  'who',
  'whom',
  'why',
  'will',
  'with',
  'would',
  'you',
  'your',
  'yours',
  'tell',
  'say',
  'said',
  'mention',
  'mentioned',
  'discuss',
  'discussed',
  'talk',
  'talked',
  'anything',
  'something',
  'thing',
  'things',
};

/// FTS5 MATCH expression for [text]: an OR of its content words (BM25 then
/// rewards passages matching more and rarer terms), or the whole text as a
/// phrase when [exact]. Null when the text has no searchable word.
String? ftsQuery(String text, {bool exact = false}) {
  final tokens = words(text);
  if (tokens.isEmpty) return null;
  if (exact) return '"${tokens.join(' ')}"';
  final content = tokens.where((t) => !_stopwords.contains(t)).toSet();
  return (content.isEmpty ? tokens.toSet() : content)
      .map((t) => '"$t"')
      .join(' OR ');
}

typedef _ChunkKey = (String sourceId, int revision, int chunk);

extension ChunkSearch on MemoryStore {
  static List<SourceChunk> chunksFor(SourceInput input) => chunkSource(
    input.content,
    speakerLabel: input.speakerLabel,
    baseOffsetMs: input.startMs,
    baseEndMs: input.endMs,
  );

  /// Ranked passages from current, active sources. Filters apply before
  /// ranking; optional semantic scores are fused by reciprocal rank.
  Future<ChunkSearchResult> searchChunks(
    ChunkSearchRequest r,
  ) => _db.transaction(() async {
    final where = <String>["h.state = 'active'"];
    final args = <Object>[];
    void within(String column, Iterable<String> values) {
      where.add('$column IN (${List.filled(values.length, '?').join(',')})');
      args.addAll(values);
    }

    if (r.meetingIds != null) {
      if (r.meetingIds!.isEmpty) {
        return ChunkSearchResult(const [], semantic: false);
      }
      within('h.meeting_id', r.meetingIds!);
    }
    if (r.kinds != null) {
      if (r.kinds!.isEmpty) {
        return ChunkSearchResult(const [], semantic: false);
      }
      within('h.kind', r.kinds!.map((k) => k.name));
    }
    if (r.recordedFrom != null) {
      where.add('v.recorded_at >= ?');
      args.add(r.recordedFrom!.microsecondsSinceEpoch);
    }
    if (r.recordedBefore != null) {
      where.add('v.recorded_at < ?');
      args.add(r.recordedBefore!.microsecondsSinceEpoch);
    }
    if (r.speakers != null && r.speakers!.isNotEmpty) {
      where.add(
        '(${r.speakers!.map((_) => 'instr(lower(c.speakers), ?) > 0').join(' OR ')})',
      );
      // Both delimiters, so "Ann" does not match "Anna".
      args.addAll(r.speakers!.map((s) => '|${s.trim().toLowerCase()}|'));
    }
    if (r.offsetFromMs != null) {
      where.add('(c.offset_end_ms > ? OR c.open_end = 1)');
      args.add(r.offsetFromMs!);
    }
    if (r.offsetToMs != null) {
      where.add('c.offset_start_ms < ?');
      args.add(r.offsetToMs!);
    }
    final filter = where.join(' AND ');
    const joins =
        'JOIN source_versions v ON v.source_id = c.source_id AND v.revision = c.revision '
        'JOIN source_heads h ON h.id = c.source_id AND h.revision = c.revision';

    if (r.browsing) {
      final direction = r.order == SearchOrder.oldest ? 'ASC' : 'DESC';
      final rows = await _rows(
        'SELECT c.source_id, c.revision, c.chunk_index FROM source_chunks c $joins '
        'WHERE $filter ORDER BY v.recorded_at $direction, '
        'COALESCE(c.offset_start_ms, 0) $direction, c.chunk_index $direction LIMIT ?',
        [...args, r.limit],
      );
      return ChunkSearchResult([
        for (final row in rows)
          await _chunkPassage(_key(row), 0, const {'time'}),
      ], semantic: false);
    }

    final lexical = <_ChunkKey, double>{};
    final match = ftsQuery(r.query, exact: r.exact);
    // For newest/oldest, keep the newest/oldest matches rather than the most
    // relevant ones, so a later decision ranked low by BM25 is not dropped.
    final chronological = r.order != SearchOrder.relevance;
    final direction = r.order == SearchOrder.oldest ? 'ASC' : 'DESC';
    final lexicalOrder = chronological
        ? 'v.recorded_at $direction, COALESCE(c.offset_start_ms, 0) $direction, '
              'c.chunk_index $direction'
        : 's';
    if (match != null) {
      final rows = await _rows(
        'SELECT c.source_id, c.revision, c.chunk_index, bm25(chunk_fts, 1.0, 0.5) AS s '
        'FROM chunk_fts f JOIN source_chunks c ON c.source_id = f.source_id '
        'AND c.revision = f.revision AND c.chunk_index = f.chunk_index $joins '
        'WHERE chunk_fts MATCH ? AND $filter ORDER BY $lexicalOrder LIMIT ?',
        [match, ...args, r.candidateLimit],
      );
      for (final row in rows) {
        // bm25() is lower-is-better; negate it.
        lexical[_key(row)] = -row.read<double>('s');
      }
    }
    // Semantic candidates must also satisfy the filters.
    final semantic = <_ChunkKey, double>{};
    if (!r.exact && r.vectorScores != null && r.vectorScores!.isNotEmpty) {
      final rows = await _rows(
        'SELECT c.source_id, c.revision, c.chunk_index FROM source_chunks c $joins WHERE $filter',
        args,
      );
      for (final row in rows) {
        final key = _key(row);
        final score = r.vectorScores![(key.$1, key.$3)];
        if (score != null) semantic[key] = score;
      }
    }
    final fused = <_ChunkKey, double>{};
    final matchedBy = <_ChunkKey, Set<String>>{};
    void fuse(Map<_ChunkKey, double> branch, String name) {
      final ranked = branch.keys.toList()
        ..sort((a, b) => branch[b]!.compareTo(branch[a]!));
      for (final (i, key) in ranked.take(r.candidateLimit).indexed) {
        fused[key] = (fused[key] ?? 0) + 1 / (60 + i + 1);
        (matchedBy[key] ??= {}).add(name);
      }
    }

    fuse(lexical, 'lexical');
    // Semantic scores exist for every chunk; in time order only the closest
    // ones count as matches.
    fuse(
      chronological
          ? Map.fromEntries(
              (semantic.entries.toList()
                    ..sort((a, b) => b.value.compareTo(a.value)))
                  .take(math.max(r.limit * 3, 15)),
            )
          : semantic,
      'semantic',
    );
    final ranked = fused.keys.toList()
      ..sort((a, b) => fused[b]!.compareTo(fused[a]!));
    // Time order sorts every match before truncating.
    final pool = chronological ? ranked : ranked.take(r.limit);
    final passages = [
      for (final key in pool)
        await _chunkPassage(key, fused[key]!, matchedBy[key]!),
    ];
    passages.sort(
      (a, b) => switch (r.order) {
        SearchOrder.relevance =>
          b.score != a.score
              ? b.score.compareTo(a.score)
              : b.spokenAt.compareTo(a.spokenAt),
        SearchOrder.newest => b.spokenAt.compareTo(a.spokenAt),
        SearchOrder.oldest => a.spokenAt.compareTo(b.spokenAt),
      },
    );
    return ChunkSearchResult(
      passages.take(r.limit).toList(),
      semantic: semantic.isNotEmpty,
    );
  });

  static _ChunkKey _key(QueryRow row) => (
    row.read<String>('source_id'),
    row.read<int>('revision'),
    row.read<int>('chunk_index'),
  );

  Future<Meeting?> _meeting(String id) async {
    final rows = await _rows(
      'SELECT payload FROM meeting_records WHERE id = ?',
      [id],
    );
    return rows.isEmpty
        ? null
        : Meeting.fromJson(_decode(rows.single.read<String>('payload')));
  }

  Future<ChunkPassage> _chunkPassage(
    _ChunkKey key,
    double score,
    Set<String> by,
  ) async {
    final (sourceId, revision, index) = key;
    final chunk = (await _rows(
      'SELECT * FROM source_chunks WHERE source_id=? AND revision=? AND chunk_index=?',
      [sourceId, revision, index],
    )).single;
    final count = (await _rows(
      'SELECT count(*) AS n FROM source_chunks WHERE source_id=? AND revision=?',
      [sourceId, revision],
    )).single.read<int>('n');
    final input = SourceInput.fromJson(
      _decode(
        (await _rows(
          'SELECT payload FROM source_versions WHERE source_id=? AND revision=?',
          [sourceId, revision],
        )).single.read<String>('payload'),
      ),
    );
    final start = chunk.readNullable<int>('offset_start_ms');
    return ChunkPassage(
      ref: SourceRef(
        sourceId: sourceId,
        revision: revision,
        startUtf16: chunk.read<int>('start_char'),
        endUtf16: chunk.read<int>('end_char'),
      ),
      chunkIndex: index,
      chunkCount: count,
      text: chunk.read<String>('body'),
      speakers: decodeSpeakers(chunk.read<String>('speakers')),
      kind: input.kind,
      // recordedAt is when the recording started; chunk offsets (which
      // already include the source's own startMs) count from there.
      spokenAt: start == null
          ? input.recordedAt
          : input.recordedAt.add(Duration(milliseconds: start)),
      score: score,
      matchedBy: by,
      meetingId: input.meetingId,
      meetingTitle: input.meetingId == null
          ? null
          : (await _meeting(input.meetingId!))?.title,
      offsetStartMs: start,
      offsetEndMs: chunk.readNullable<int>('offset_end_ms'),
    );
  }

  /// Meetings with active content, most recent first.
  Future<List<MeetingSummary>> meetingSummaries({
    DateTime? startedFrom,
    DateTime? startedBefore,
    int limit = 50,
  }) => _db.transaction(() async {
    final meetings =
        (await _rows(
              "SELECT payload FROM meeting_records WHERE payload<>'null'",
            ))
            .map((r) => Meeting.fromJson(_decode(r.read<String>('payload'))))
            .where(
              (m) =>
                  (startedFrom == null || !m.startedAt.isBefore(startedFrom)) &&
                  (startedBefore == null ||
                      m.startedAt.isBefore(startedBefore)),
            )
            .toList()
          ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    final result = <MeetingSummary>[];
    for (final meeting in meetings) {
      final chunks = await _rows(
        "SELECT c.speakers, c.offset_end_ms, c.source_id FROM source_chunks c "
        "JOIN source_heads h ON h.id = c.source_id AND h.revision = c.revision "
        "WHERE h.state = 'active' AND h.meeting_id = ?",
        [meeting.id],
      );
      if (chunks.isEmpty) continue;
      final speakers = <String>[];
      int? duration;
      for (final c in chunks) {
        for (final s in decodeSpeakers(c.read<String>('speakers'))) {
          if (!speakers.any((x) => x.toLowerCase() == s.toLowerCase())) {
            speakers.add(s);
          }
        }
        final end = c.readNullable<int>('offset_end_ms');
        if (end != null && (duration == null || end > duration)) {
          duration = end;
        }
      }
      result.add(
        MeetingSummary(
          meeting: meeting,
          sourceCount: chunks
              .map((c) => c.read<String>('source_id'))
              .toSet()
              .length,
          speakers: speakers,
          durationMs: duration,
        ),
      );
      if (result.length >= limit) break;
    }
    return result;
  });

  /// A contiguous excerpt of an active source: around a chunk, within a time
  /// range of the meeting, or from the start. Bounded by [maxChars].
  Future<SourceWindow?> readSourceWindow(
    String id, {
    int? revision,
    int? aroundChunk,
    int radius = 1,
    int? offsetFromMs,
    int? offsetToMs,
    int maxChars = 6000,
  }) => _db.transaction(() async {
    final snapshot = await readSource(id, revision: revision);
    if (snapshot == null) return null;
    final rev = snapshot.input.revision;
    final chunks = await _rows(
      'SELECT * FROM source_chunks WHERE source_id=? AND revision=? ORDER BY chunk_index',
      [id, rev],
    );
    if (chunks.isEmpty) return null;
    var from = 0, to = chunks.length - 1;
    if (aroundChunk != null) {
      from = math.max(0, aroundChunk - radius);
      to = math.min(chunks.length - 1, aroundChunk + radius);
    } else if (offsetFromMs != null || offsetToMs != null) {
      final inRange = [
        for (final (i, c) in chunks.indexed)
          if ((offsetToMs == null ||
                  (c.readNullable<int>('offset_start_ms') ?? 0) < offsetToMs) &&
              (offsetFromMs == null ||
                  c.read<int>('open_end') == 1 ||
                  (c.readNullable<int>('offset_end_ms') ??
                          c.readNullable<int>('offset_start_ms') ??
                          0) >
                      offsetFromMs))
            i,
      ];
      if (inRange.isEmpty) return null;
      from = inRange.first;
      to = inRange.last;
    }
    if (from > to) return null;
    final start = chunks[from].read<int>('start_char');
    var end = chunks[to].read<int>('end_char');
    var truncated = false;
    if (end - start > maxChars) {
      end = start + maxChars;
      // Never end between the two halves of a surrogate pair.
      final unit = snapshot.input.content.codeUnitAt(end - 1);
      if (unit >= 0xd800 && unit <= 0xdbff) end--;
      truncated = true;
      to = chunks.lastIndexWhere((c) => c.read<int>('start_char') < end);
    }
    return SourceWindow(
      ref: SourceRef(
        sourceId: id,
        revision: rev,
        startUtf16: start,
        endUtf16: end,
      ),
      input: snapshot.input,
      fromChunk: from,
      toChunk: to,
      chunkCount: chunks.length,
      text: snapshot.input.content.substring(start, end),
      truncated: truncated,
      offsetStartMs: chunks[from].readNullable<int>('offset_start_ms'),
      offsetEndMs: chunks[to].readNullable<int>('offset_end_ms'),
    );
  });

  /// Current state of cited references, for release decisions.
  Future<ReleaseReport> checkCitations(
    List<SourceRef> refs,
  ) => _db.transaction(() async {
    final current = <SourceRef>[],
        superseded = <SourceRef>[],
        withdrawn = <SourceRef>[];
    for (final ref in refs) {
      final heads = await _rows(
        'SELECT revision,state FROM source_heads WHERE id = ?',
        [ref.sourceId],
      );
      final versions = await _rows(
        'SELECT ${ref.endUtf16 == null ? '1' : 'content'} FROM source_versions WHERE source_id=? AND revision=?',
        [ref.sourceId, ref.revision],
      );
      if (versions.isNotEmpty && ref.endUtf16 != null) {
        final end = ref.endUtf16!;
        final content = versions.single.read<String>('content');
        if (end > content.length ||
            !_scalarBoundary(content, ref.startUtf16!) ||
            !_scalarBoundary(content, end)) {
          _fail('invalid_request', 'Citation span is outside the original');
        }
      }
      if (heads.isEmpty ||
          heads.single.read<String>('state') != 'active' ||
          versions.isEmpty) {
        withdrawn.add(ref);
      } else if (!ref.historical &&
          heads.single.read<int>('revision') != ref.revision) {
        superseded.add(ref);
      } else {
        current.add(ref);
      }
    }
    return ReleaseReport(
      current: current,
      superseded: superseded,
      withdrawn: withdrawn,
    );
  });
}

extension SemanticChunkScores on MemoryStore {
  /// Cosine scores of the active embedding index against [query], projected
  /// onto search chunks by span overlap (each chunk keeps its best score).
  /// Every chunk of a current, active source is scored, so a filtered search
  /// (meeting, date, speaker) still finds its in-scope candidates; the search
  /// applies its filters before ranking. Null when no compatible index is
  /// active.
  Future<Map<(String, int), double>?> semanticChunkScores(
    ProfileVector query,
  ) => _db.transaction(() async {
    final active = await _rows(
      'SELECT generation_id FROM embedding_active WHERE id=1',
    );
    if (active.isEmpty) return null;
    final generation = await _generation(
      active.single.read<String>('generation_id'),
    );
    if (generation.read<String>('profile_id') != query.profileId) return null;
    _validateVector(generation, query);
    final q = query.values;
    var qNorm = 0.0;
    for (final x in q) {
      qNorm += x * x;
    }
    qNorm = math.sqrt(qNorm);
    final rows = await _rows(
      "SELECT e.source_id, e.start_utf16, e.end_utf16, e.vector, h.revision "
      "FROM embedding_chunks e "
      "JOIN embedding_manifests m ON m.generation_id = e.generation_id AND m.source_id = e.source_id "
      "JOIN source_heads h ON h.id = e.source_id AND h.revision = m.source_revision "
      "WHERE e.generation_id = ? AND e.vector IS NOT NULL AND h.state = 'active'",
      [active.single.read<String>('generation_id')],
    );
    final spans = <(String, int, int, int, double)>[];
    for (final row in rows) {
      final values = (jsonDecode(row.read<String>('vector')) as List)
          .cast<num>();
      var dot = 0.0, norm = 0.0;
      for (var i = 0; i < values.length && i < q.length; i++) {
        dot += values[i] * q[i];
        norm += values[i] * values[i];
      }
      if (norm == 0 || qNorm == 0) continue;
      spans.add((
        row.read<String>('source_id'),
        row.read<int>('revision'),
        row.read<int>('start_utf16'),
        row.read<int>('end_utf16'),
        dot / (math.sqrt(norm) * qNorm),
      ));
    }
    // One pass over the chunk table instead of a query per span.
    final bySource = <(String, int), List<(int, int, int)>>{};
    for (final row in await _rows(
      'SELECT c.source_id, c.revision, c.chunk_index, c.start_char, c.end_char '
      'FROM source_chunks c JOIN source_heads h ON h.id = c.source_id '
      "AND h.revision = c.revision WHERE h.state = 'active'",
    )) {
      (bySource[(row.read<String>('source_id'), row.read<int>('revision'))] ??=
              [])
          .add((
            row.read<int>('chunk_index'),
            row.read<int>('start_char'),
            row.read<int>('end_char'),
          ));
    }
    final scores = <(String, int), double>{};
    for (final (sourceId, revision, start, end, score) in spans) {
      for (final (index, chunkStart, chunkEnd)
          in bySource[(sourceId, revision)] ?? const <(int, int, int)>[]) {
        if (chunkStart >= end || chunkEnd <= start) continue;
        final key = (sourceId, index);
        if ((scores[key] ?? double.negativeInfinity) < score) {
          scores[key] = score;
        }
      }
    }
    return scores;
  });
}

extension CitationFence on MemoryStore {
  /// Checks every dependency and classifies the final citations in the same
  /// write transaction as the host's publication or evidence-derived write.
  Future<T> publishWithCitations<T>(
    List<SourceRef> citations,
    Future<T> Function(ReleaseReport report) publish, {
    required List<SourceRef> delivered,
    required int expectedPolicy,
  }) => _write(() async {
    if (await policyVersion != expectedPolicy) {
      _fail('policy_denied', 'Processing policy changed');
    }
    final dependencies = await checkCitations(delivered);
    final report = await checkCitations(citations);
    if (dependencies.withdrawn.isNotEmpty || report.withdrawn.isNotEmpty) {
      _fail('evidence_withdrawn', 'A delivered source was removed');
    }
    // An uncited correction cannot be explained by a historical citation.
    if (dependencies.superseded.any(
      (d) => !citations.any(
        (c) => c.sourceId == d.sourceId && c.revision == d.revision,
      ),
    )) {
      _fail('context_conflict', 'An uncited source was corrected');
    }
    return publish(report);
  });
}

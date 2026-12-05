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
  final tokens = words(foldArabicForSearch(text));
  if (tokens.isEmpty) return null;
  if (exact) return '"${tokens.join(' ')}"';
  final content = tokens.where((t) => !_stopwords.contains(t)).toSet();
  return (content.isEmpty ? tokens.toSet() : content)
      .map((t) => '"$t"')
      .join(' OR ');
}

typedef _ChunkKey = (String sourceId, int revision, int chunk);

extension ChunkSearch on MemoryStore {
  static List<SourceChunk> chunksFor(SourceInput input) {
    final timings = input.wordTimings;
    final chunks = chunkSource(
      input.content,
      speakerLabel: input.speakerLabel ?? (timings.isEmpty ? null : ''),
      baseOffsetMs: input.startMs,
      baseEndMs: input.endMs,
    );
    if (timings.isEmpty) return chunks;
    var first = 0;
    return chunks.map((chunk) {
      while (first < timings.length &&
          timings[first].endChar <= chunk.startChar) {
        first++;
      }
      var after = first;
      int? endMs;
      while (after < timings.length &&
          timings[after].startChar < chunk.endChar) {
        endMs = math.max(endMs ?? 0, timings[after++].endMs);
      }
      if (endMs == null) return chunk;
      return SourceChunk(
        index: chunk.index,
        startChar: chunk.startChar,
        endChar: chunk.endChar,
        text: chunk.text,
        speakers: chunk.speakers,
        offsetStartMs: timings[first].startMs,
        offsetEndMs: endMs,
      );
    }).toList();
  }

  /// Ranked passages from current, active sources. Filters apply before
  /// ranking; optional semantic scores are fused by reciprocal rank.
  Future<ChunkSearchResult> searchChunks(
    ChunkSearchRequest r,
  ) => _read(() async {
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
      final requested = r.speakers!.map(SpeakerNames.key).toSet();
      final criteria = [
        // Both delimiters, so "Ann" does not match "Anna".
        for (final _ in requested) 'instr(lower(c.speakers), ?) > 0',
        'EXISTS (SELECT 1 FROM json_each(c.speaker_names) n '
            'WHERE n.value IN (${List.filled(requested.length, '?').join(',')}))',
      ];
      where.add('(${criteria.join(' OR ')})');
      args.addAll(requested.map((s) => '|$s|'));
      args.addAll(requested);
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
        'SELECT c.source_id, c.revision, c.chunk_index FROM retrieval_chunks c $joins '
        'WHERE $filter ORDER BY v.recorded_at $direction, '
        'COALESCE(c.offset_start_ms, 0) $direction, c.chunk_index $direction LIMIT ?',
        [...args, r.limit],
      );
      return ChunkSearchResult([
        for (final row in rows)
          await _chunkPassage(_key(row), 0, const {'time'}),
      ], semantic: false);
    }

    // For newest/oldest, keep the newest/oldest matches rather than the most
    // relevant ones, so a later decision ranked low by BM25 is not dropped.
    final chronological = r.order != SearchOrder.relevance;
    final direction = r.order == SearchOrder.oldest ? 'ASC' : 'DESC';
    final lexicalOrder = chronological
        ? 'v.recorded_at $direction, COALESCE(c.offset_start_ms, 0) $direction, '
              'c.chunk_index $direction'
        : 's';
    // Chunks that satisfy the filters, for semantic candidates; read once.
    Set<_ChunkKey>? inScope;
    // When each candidate was said (microseconds), for tie-breaks.
    final spoken = <_ChunkKey, int>{};
    int when(QueryRow row) =>
        row.read<int>('recorded_at') +
        (row.readNullable<int>('offset_start_ms') ?? 0) * 1000;
    // One order everywhere scores are ranked: higher score, then said more
    // recently, then by id. Ties never fall to sort order, so adding a
    // wording cannot reorder what the query alone ranks.
    int Function(_ChunkKey, _ChunkKey) byScore(Map<_ChunkKey, double> s) =>
        (a, b) {
          final score = s[b]!.compareTo(s[a]!);
          if (score != 0) return score;
          final recent = (spoken[b] ?? 0).compareTo(spoken[a] ?? 0);
          if (recent != 0) return recent;
          final source = a.$1.compareTo(b.$1);
          if (source != 0) return source;
          return a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$3.compareTo(b.$3);
        };
    // Each wording (the query, then any translations) fuses its own BM25 and
    // semantic candidates by reciprocal rank, as a single query always has.
    final matchedBy = <_ChunkKey, Set<String>>{};
    final perVariant = <Map<_ChunkKey, double>>[];
    var anySemantic = false;
    for (final variant in r.variants) {
      final lexical = <_ChunkKey, double>{};
      final match = r.includeLexical
          ? ftsQuery(variant.query, exact: r.exact)
          : null;
      if (match != null) {
        final rows = await _rows(
          'SELECT c.source_id, c.revision, c.chunk_index, v.recorded_at, '
          'c.offset_start_ms, bm25(retrieval_fts, 1.0, 0.5) AS s '
          'FROM retrieval_fts f JOIN retrieval_chunks c ON c.source_id = f.source_id '
          'AND c.revision = f.revision AND c.chunk_index = f.chunk_index $joins '
          'WHERE retrieval_fts MATCH ? AND $filter ORDER BY $lexicalOrder LIMIT ?',
          [match, ...args, r.candidateLimit],
        );
        for (final row in rows) {
          // bm25() is lower-is-better; negate it.
          lexical[_key(row)] = -row.read<double>('s');
          spoken[_key(row)] = when(row);
        }
      }
      // Semantic candidates must also satisfy the filters.
      final semantic = <_ChunkKey, double>{};
      final scores = variant.vectorScores;
      if (!r.exact && scores != null && scores.isNotEmpty) {
        if (inScope == null) {
          inScope = {};
          for (final row in await _rows(
            'SELECT c.source_id, c.revision, c.chunk_index, v.recorded_at, '
            'c.offset_start_ms FROM retrieval_chunks c $joins WHERE $filter',
            args,
          )) {
            inScope.add(_key(row));
            spoken[_key(row)] = when(row);
          }
        }
        for (final key in inScope) {
          if (scores[key] case final score?) semantic[key] = score;
        }
      }
      anySemantic |= semantic.isNotEmpty;
      final own = <_ChunkKey, double>{};
      void fuse(Map<_ChunkKey, double> branch, String name) {
        final ranked = branch.keys.toList()..sort(byScore(branch));
        for (final (i, key) in ranked.take(r.candidateLimit).indexed) {
          final score = 1 / (60 + i + 1);
          own[key] = (own[key] ?? 0) + score;
          (matchedBy[key] ??= {}).add(name);
        }
      }

      fuse(lexical, 'lexical');
      // Semantic scores exist for every chunk; in time order only the closest
      // ones count as matches.
      fuse(
        chronological
            ? {
                for (final key
                    in (semantic.keys.toList()..sort(byScore(semantic))).take(
                      math.max(r.limit * 3, 15),
                    ))
                  key: semantic[key]!,
              }
            : semantic,
        'semantic',
      );
      // A wording that found nothing takes no part in either pass.
      if (own.isNotEmpty) perVariant.add(own);
    }
    // Several wordings fuse by reciprocal rank again, each ranked list with
    // weight one, so a translation counts as much as the query and adding
    // translations never scales the query's own contribution down. With one
    // wording that found anything, its own ranking and scores stand as they
    // would without translation.
    final fused = perVariant.length == 1
        ? perVariant.single
        : <_ChunkKey, double>{};
    if (perVariant.length > 1) {
      for (final own in perVariant) {
        final ranked = own.keys.toList()..sort(byScore(own));
        for (final (i, key) in ranked.indexed) {
          fused[key] = (fused[key] ?? 0) + 1 / (60 + i + 1);
        }
      }
    }
    final ranked = fused.keys.toList()..sort(byScore(fused));
    // Time order sorts every match before truncating.
    final pool = chronological ? ranked : ranked.take(r.limit);
    final passages = [
      for (final key in pool)
        await _chunkPassage(key, fused[key]!, matchedBy[key]!),
    ];
    passages.sort(
      (a, b) => switch (r.order) {
        // The same order as byScore.
        SearchOrder.relevance => byScore(fused)(_keyOf(a), _keyOf(b)),
        SearchOrder.newest => b.spokenAt.compareTo(a.spokenAt),
        SearchOrder.oldest => a.spokenAt.compareTo(b.spokenAt),
      },
    );
    return ChunkSearchResult(
      passages.take(r.limit).toList(),
      semantic: anySemantic,
    );
  });

  /// Known languages of the passages of current, active sources, most
  /// passages first (see [SourceInput.passageLanguages]). A passage
  /// recorded with several configured languages counts for each; passages
  /// of unknown language are not counted.
  Future<List<({String language, int passages})>> archiveLanguages() => _read(
    () async {
      final counts = <String, int>{};
      for (final row in await _rows(
        'SELECT c.languages, count(*) AS n FROM retrieval_chunks c '
        'JOIN source_heads h ON h.id = c.source_id AND h.revision = c.revision '
        "WHERE h.state = 'active' AND c.languages IS NOT NULL "
        'GROUP BY c.languages',
      )) {
        // Each language once per passage, by its primary subtag.
        for (final language in MemoryDatabase.decodeLanguages(
          row.read<String>('languages'),
        )) {
          counts[language] = (counts[language] ?? 0) + row.read<int>('n');
        }
      }
      return [
        for (final e
            in counts.entries.toList()..sort(
              (a, b) => b.value != a.value
                  ? b.value.compareTo(a.value)
                  : a.key.compareTo(b.key),
            ))
          (language: e.key, passages: e.value),
      ];
    },
  );

  static _ChunkKey _keyOf(ChunkPassage p) =>
      (p.ref.sourceId, p.ref.revision, p.chunkIndex);

  static _ChunkKey _key(QueryRow row) => (
    row.read<String>('source_id'),
    row.read<int>('revision'),
    row.read<int>('chunk_index'),
  );

  Future<ChunkPassage> _chunkPassage(
    _ChunkKey key,
    double score,
    Set<String> by,
  ) async {
    final (sourceId, revision, index) = key;
    // Only supplement indexed speaker metadata when a rename is present.
    final chunk = (await _rows(
      'SELECT c.*, h.kind, h.meeting_id, v.recorded_at, '
      'CASE WHEN c.speaker_names IS NOT NULL THEN $_inlineSpeakerSql END AS inline_labels, '
      '(SELECT count(*) FROM retrieval_chunks n '
      ' WHERE n.source_id = c.source_id AND n.revision = c.revision) AS n, '
      "(SELECT json_extract(m.payload, '\$.title') FROM meeting_records m "
      " WHERE m.id = h.meeting_id AND m.payload <> 'null') AS meeting_title "
      'FROM retrieval_chunks c '
      'JOIN source_heads h ON h.id = c.source_id '
      'JOIN source_versions v '
      'ON v.source_id = c.source_id AND v.revision = c.revision '
      'WHERE c.source_id=? AND c.revision=? AND c.chunk_index=?',
      [sourceId, revision, index],
    )).single;
    final recordedAt = DateTime.fromMicrosecondsSinceEpoch(
      chunk.read<int>('recorded_at'),
      isUtc: true,
    );
    final start = chunk.readNullable<int>('offset_start_ms');
    final kind = SourceKind.values.byName(chunk.read<String>('kind'));
    final meetingId = chunk.readNullable<String>('meeting_id');
    final text = chunk.read<String>('body');
    final (track, _) = transcriptTrack(sourceId, meetingId);
    final names = chunk.readNullable<String>('speaker_names') == null
        ? const SpeakerLabels.empty()
        : (await speakerNames(meetingId)).forTrack(track);
    final parseLabels =
        track == importedTranscriptTrack &&
        chunk.readNullable<int>('inline_labels') == 1;
    final speakers = _displayChunkSpeakers(
      chunk.read<String>('speakers'),
      names,
      inlineText: parseLabels ? text : null,
    );
    return ChunkPassage(
      ref: SourceRef(
        sourceId: sourceId,
        revision: revision,
        startUtf16: chunk.read<int>('start_char'),
        endUtf16: chunk.read<int>('end_char'),
      ),
      chunkIndex: index,
      chunkCount: chunk.read<int>('n'),
      text: text,
      displayText: parseLabels ? names.transcript(text) : text,
      speakers: speakers,
      kind: kind,
      // recordedAt is when the recording started; chunk offsets (which
      // already include the source's own startMs) count from there.
      spokenAt: start == null
          ? recordedAt
          : recordedAt.add(Duration(milliseconds: start)),
      score: score,
      matchedBy: by,
      meetingId: meetingId,
      meetingTitle: chunk.readNullable<String>('meeting_title'),
      offsetStartMs: start,
      offsetEndMs: chunk.readNullable<int>('offset_end_ms'),
    );
  }

  List<String> _displayChunkSpeakers(
    String encoded,
    SpeakerLabels names, {
    String? inlineText,
  }) {
    final labels = decodeSpeakers(encoded);
    if (inlineText != null) {
      final seen = labels.map(SpeakerNames.key).toSet();
      labels.addAll(
        names
            .renamedLabelsIn(inlineText)
            .where((label) => seen.add(SpeakerNames.key(label))),
      );
    }
    return labels.map(names.label).toList();
  }

  /// Meetings with active content, most recent first.
  Future<List<MeetingSummary>> meetingSummaries({
    String? meetingId,
    DateTime? startedFrom,
    DateTime? startedBefore,
    int limit = 50,
  }) => _read(() async {
    final meetings =
        (await _rows(
              "SELECT payload FROM meeting_records WHERE payload<>'null'"
              "${meetingId == null ? '' : ' AND id = ?'}",
              [?meetingId],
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
        'SELECT c.speakers,c.offset_end_ms,c.source_id,c.speaker_names, '
        'CASE WHEN c.speaker_names IS NOT NULL AND $_inlineSpeakerSql '
        'THEN c.body END AS inline_text '
        'FROM retrieval_chunks c '
        'JOIN source_heads h ON h.id=c.source_id AND h.revision=c.revision '
        'JOIN source_versions v ON v.source_id=c.source_id AND v.revision=c.revision '
        "WHERE h.state='active' AND h.meeting_id=?",
        [meeting.id],
      );
      if (chunks.isEmpty) continue;
      final names = await speakerNames(meeting.id);
      final speakers = <String>[];
      final seen = <String>{};
      int? duration;
      for (final c in chunks) {
        final (track, _) = transcriptTrack(
          c.read<String>('source_id'),
          meeting.id,
        );
        final scoped = c.readNullable<String>('speaker_names') == null
            ? const SpeakerLabels.empty()
            : names.forTrack(track);
        for (final speaker in _displayChunkSpeakers(
          c.read<String>('speakers'),
          scoped,
          inlineText: track == importedTranscriptTrack
              ? c.readNullable<String>('inline_text')
              : null,
        )) {
          if (seen.add(speaker.toLowerCase())) speakers.add(speaker);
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
  }) => _read(() async {
    final snapshot = await readSource(id, revision: revision);
    if (snapshot == null) return null;
    final rev = snapshot.input.revision;
    final chunks = await _rows(
      'SELECT * FROM retrieval_chunks WHERE source_id=? AND revision=? ORDER BY chunk_index',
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
    List<SourceRef> refs, {
    Set<String> allowRetentionTombstones = const {},
  }) => _read(() async {
    final current = <SourceRef>[],
        superseded = <SourceRef>[],
        withdrawn = <SourceRef>[],
        unavailable = <SourceRef>[],
        retained = <SourceRef>[];
    for (final ref in refs) {
      // The same check that reads and reopens source text.
      final stored = await _storedRevision(
        ref.sourceId,
        revision: ref.revision,
      );
      final content =
          stored?.$2?.content ??
          (await _rows(
            'SELECT content FROM source_versions WHERE source_id=? AND revision=?',
            [ref.sourceId, ref.revision],
          )).singleOrNull?.read<String>('content');
      if (content != null && ref.endUtf16 != null) {
        final end = ref.endUtf16!;
        if (end > content.length ||
            !isScalarBoundary(content, ref.startUtf16!) ||
            !isScalarBoundary(content, end)) {
          _fail('invalid_request', 'Citation span is outside the original');
        }
      }
      if (stored == null) {
        if (allowRetentionTombstones.isNotEmpty &&
            allowRetentionTombstones.contains(
              await sourceMeetingId(ref.sourceId),
            ) &&
            await sourceDeletedByRetention(ref.sourceId)) {
          retained.add(ref);
        } else {
          withdrawn.add(ref);
        }
      } else if (stored.$2 == null) {
        // Stored, but it does not read back as itself: it can never be
        // shown, so it is withheld rather than released.
        unavailable.add(ref);
      } else if (!ref.historical &&
          stored.$1.read<int>('head_revision') != ref.revision) {
        superseded.add(ref);
      } else {
        current.add(ref);
      }
    }
    return ReleaseReport(
      current: current,
      superseded: superseded,
      withdrawn: withdrawn,
      unavailable: unavailable,
      retained: retained,
    );
  });
}

extension SemanticChunkScores on MemoryStore {
  /// Cosine scores of the active embedding index against [query], joined
  /// directly to search chunks by `(source_id, revision, chunk_index)` and
  /// required to lie within that chunk's span. A chunk embedded as several
  /// sub-spans scores as its best sub-span.
  /// Every embedded chunk of a current, active source is scored, so a filtered
  /// search (meeting, date, speaker) still finds its in-scope candidates; the
  /// search applies its filters before ranking. Null when no compatible index
  /// is active.
  Future<Map<(String, int, int), double>?> semanticChunkScores(
    ProfileVector query,
  ) => _read(() async {
    final active = await _rows(
      'SELECT generation_id FROM embedding_active WHERE id=1',
    );
    if (active.isEmpty) return null;
    final generationId = active.single.read<String>('generation_id');
    final generation = await _generation(generationId);
    if (generation.read<String>('profile_id') != query.profileId) return null;
    _validateVector(generation, query);
    final q = query.values;
    var qNorm = 0.0;
    for (final x in q) {
      qNorm += x * x;
    }
    qNorm = math.sqrt(qNorm);
    if (qNorm == 0) return const {};
    final rows = await _rows(
      "SELECT c.source_id, c.revision, c.chunk_index, e.vector "
      "FROM embedding_spans e "
      "JOIN embedding_plans m "
      "ON m.generation_id = e.generation_id AND m.source_id = e.source_id "
      "JOIN source_heads h "
      "ON h.id = e.source_id AND h.revision = m.source_revision "
      "JOIN retrieval_chunks c "
      "ON c.source_id = h.id AND c.revision = h.revision "
      "AND c.chunk_index = e.ordinal "
      "AND e.start_utf16 >= c.start_char AND e.end_utf16 <= c.end_char "
      "WHERE e.generation_id = ? AND e.vector IS NOT NULL AND h.state = 'active'",
      [generationId],
    );
    final scores = <(String, int, int), double>{};
    for (final row in rows) {
      final values = (jsonDecode(row.read<String>('vector')) as List)
          .cast<num>();
      var dot = 0.0, norm = 0.0;
      for (var i = 0; i < values.length && i < q.length; i++) {
        dot += values[i] * q[i];
        norm += values[i] * values[i];
      }
      if (norm == 0) continue;
      final score = dot / (math.sqrt(norm) * qNorm);
      final key = (
        row.read<String>('source_id'),
        row.read<int>('revision'),
        row.read<int>('chunk_index'),
      );
      final best = scores[key];
      if (best == null || score > best) scores[key] = score;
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
    Set<String> allowRetentionTombstones = const {},
  }) => _write(() async {
    if (await policyVersion != expectedPolicy) {
      _fail('policy_denied', 'Processing policy changed');
    }
    final dependencies = await checkCitations(
      delivered,
      allowRetentionTombstones: allowRetentionTombstones,
    );
    final report = await checkCitations(
      citations,
      allowRetentionTombstones: allowRetentionTombstones,
    );
    if (dependencies.retained.any(
      (ref) => !report.retained.any(
        (citation) =>
            citation.sourceId == ref.sourceId &&
            citation.revision == ref.revision,
      ),
    )) {
      _fail('evidence_withdrawn', 'Uncited evidence was deleted by retention');
    }
    if (dependencies.withdrawn.isNotEmpty || report.withdrawn.isNotEmpty) {
      _fail('evidence_withdrawn', 'A delivered source was removed');
    }
    if (dependencies.unavailable.isNotEmpty || report.unavailable.isNotEmpty) {
      _fail('evidence_unavailable', 'A cited source revision cannot be read');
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

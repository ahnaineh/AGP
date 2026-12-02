part of 'memory_store.dart';

// Every use aliases the manifest as m. Count equality guards against incomplete
// manifests as well as missing vectors; only atomic full plans can be published.
const _completeChunkManifest = '''
  (SELECT count(*) FROM embedding_spans all_chunks
   WHERE all_chunks.generation_id=m.generation_id
     AND all_chunks.source_id=m.source_id) = m.chunk_count
  AND NOT EXISTS (SELECT 1 FROM embedding_spans missing
   WHERE missing.generation_id=m.generation_id
     AND missing.source_id=m.source_id AND missing.vector IS NULL)
''';

/// Versioned identity for chunked embeddings built directly over the unified
/// retrieval chunks (`chunkingVersion`). Token counts cover the host's entire
/// prepared document, including instructions/special tokens.
class ChunkingProfile {
  ChunkingProfile({
    required this.tokenizer,
    required this.inputFormat,
    required this.maxTokens,
  }) {
    if (tokenizer.trim().isEmpty ||
        inputFormat.trim().isEmpty ||
        maxTokens < 1) {
      throw ArgumentError('Invalid chunk profile');
    }
  }
  factory ChunkingProfile.fromJson(Map<String, dynamic> json) {
    if (json['algorithm'] != chunkingVersion || json.length != 4) {
      throw FormatException('Unsupported chunk profile');
    }
    return ChunkingProfile(
      tokenizer: json['tokenizer'] as String,
      inputFormat: json['input_format'] as String,
      maxTokens: json['max_tokens'] as int,
    );
  }
  final String tokenizer, inputFormat;
  final int maxTokens;
  Map<String, Object> toJson() => {
    'algorithm': chunkingVersion,
    'tokenizer': tokenizer,
    'input_format': inputFormat,
    'max_tokens': maxTokens,
  };
}

/// Identity of the exact prepared input, rather than just the source substring.
/// Hosts must report truncation even if their runtime returns a valid vector.
class PreparedEmbeddingInput {
  PreparedEmbeddingInput({
    required this.text,
    required this.tokenCount,
    required this.tokenizer,
    required this.inputFormat,
    this.truncated = false,
  });
  final String text, tokenizer, inputFormat;
  final int tokenCount;
  final bool truncated;
  String get hash => EmbeddingIndexStore.inputHash(
    jsonEncode([text, tokenCount, tokenizer, inputFormat]),
  );
  void validate(ChunkingProfile profile) {
    if (truncated) {
      throw MemoryException(
        code: 'input_truncated',
        message: 'Truncated input rejected',
      );
    }
    if (tokenCount < 1 ||
        tokenizer != profile.tokenizer ||
        inputFormat != profile.inputFormat) {
      throw MemoryException(
        code: 'profile_mismatch',
        message: 'Prepared input identity differs',
      );
    }
  }
}

/// One encoded span of the source revision's canonical `retrieval_chunks` row
/// `ordinal` (its `chunk_index`), as half-open UTF-16 source offsets. A chunk
/// the encoder takes whole has one part spanning exactly the chunk; a chunk
/// over the encoder's token limit is encoded as several ordered, disjoint
/// sub-spans inside it (`part` 0, 1, ...). The manifest hash includes these
/// fields and the generation's profile.
class EmbeddingChunk {
  const EmbeddingChunk({
    required this.ordinal,
    this.part = 0,
    required this.start,
    required this.end,
    required this.textHash,
    required this.preparedHash,
    required this.tokenCount,
  });
  final int ordinal, part, start, end, tokenCount;
  final String textHash, preparedHash;

  static EmbeddingChunk _fromRow(QueryRow row) => EmbeddingChunk(
    ordinal: row.read<int>('ordinal'),
    part: row.read<int>('part'),
    start: row.read<int>('start_utf16'),
    end: row.read<int>('end_utf16'),
    textHash: row.read<String>('text_hash'),
    preparedHash: row.read<String>('prepared_hash'),
    tokenCount: row.read<int>('token_count'),
  );

  Map<String, Object> toJson() => {
    'ordinal': ordinal,
    'part': part,
    'start_utf16': start,
    'end_utf16': end,
    'text_hash': textHash,
    'prepared_hash': preparedHash,
    'token_count': tokenCount,
  };
}

extension ChunkEmbeddingIndexStore on MemoryStore {
  /// Retrieval chunks persisted for one revision of an active source (current
  /// revision when [revision] is omitted), in `chunk_index` order. Excluded,
  /// deleted, or withdrawn revisions return an empty list.
  Future<List<SourceChunk>> sourceChunks(
    String sourceId, {
    int? revision,
  }) async {
    final rows = revision == null
        ? await _rows(
            "SELECT c.* FROM retrieval_chunks c "
            "JOIN source_heads h ON h.id = c.source_id AND h.revision = c.revision "
            "JOIN source_versions v ON v.source_id = c.source_id AND v.revision = c.revision "
            "WHERE c.source_id = ? AND h.state = 'active' "
            "ORDER BY c.chunk_index",
            [sourceId],
          )
        : await _rows(
            "SELECT c.* FROM retrieval_chunks c "
            "JOIN source_heads h ON h.id = c.source_id "
            "JOIN source_versions v ON v.source_id = c.source_id AND v.revision = c.revision "
            "WHERE c.source_id = ? AND c.revision = ? AND h.state = 'active' "
            "ORDER BY c.chunk_index",
            [sourceId, revision],
          );
    return [
      for (final row in rows)
        SourceChunk(
          index: row.read<int>('chunk_index'),
          startChar: row.read<int>('start_char'),
          endChar: row.read<int>('end_char'),
          text: row.read<String>('body'),
          speakers: decodeSpeakers(row.read<String>('speakers')),
          offsetStartMs: row.readNullable<int>('offset_start_ms'),
          offsetEndMs: row.readNullable<int>('offset_end_ms'),
          openEnd: row.read<int>('open_end') == 1,
        ),
    ];
  }

  /// All planned embedding spans for [sourceId] in [generationId], in chunk
  /// id (`ordinal`) then `part` order.
  Future<List<EmbeddingChunk>> embeddingChunks(
    String generationId,
    String sourceId,
  ) async => [
    for (final row in await _rows(
      'SELECT * FROM embedding_spans WHERE generation_id=? AND source_id=? ORDER BY ordinal,part',
      [generationId, sourceId],
    ))
      EmbeddingChunk._fromRow(row),
  ];

  /// Candidate snapshots must be revalidated after every asynchronous host call.
  Future<void> validateEmbeddingSource(
    String id,
    SourceSnapshot source,
    int policy,
  ) => _read(() async {
    // Immutable source revisions plus monotonically increasing head generation
    // fence corrections and lifecycle changes without decoding the original.
    final rows = await _rows(
      "SELECT h.revision,h.generation,h.state,g.state AS index_state,p.policy_version FROM source_heads h CROSS JOIN embedding_generations g CROSS JOIN store_meta p WHERE h.id=? AND g.id=? AND p.id=1",
      [source.input.sourceId, id],
    );
    if (rows.isEmpty) {
      _fail('source_unavailable', 'Source/generation unavailable');
    }
    final row = rows.single;
    if (row.read<int>('policy_version') != policy) {
      _fail('policy_denied', 'Embedding processing policy changed');
    }
    if (!{'staging', 'active'}.contains(row.read<String>('index_state'))) {
      _fail('index_unavailable', 'Generation is not writable');
    }
    if (row.read<String>('state') != 'active' ||
        row.read<int>('revision') != source.input.revision ||
        row.read<int>('generation') != source.generation) {
      _fail('source_unavailable', 'Chunk input is no longer eligible');
    }
    if (_verifiedEmbeddingInputs[source] == null) {
      // The same byte-exact check as every read (a leading byte order mark
      // survives only in the verified payload's text).
      final original = (await _storedRevision(
        source.input.sourceId,
        revision: source.input.revision,
      ))?.$2?.content;
      if (original == null || original != source.input.content) {
        _fail('source_unavailable', 'Chunk input differs from original');
      }
      _verifiedEmbeddingInputs[source] = EmbeddingIndexStore.inputHash(
        original,
      );
    }
  });

  /// Plans are inserted atomically and remain immutable until source invalidation.
  Future<bool> hasEmbeddingManifest(
    String id,
    SourceSnapshot source,
  ) async => (await _rows(
    'SELECT 1 FROM embedding_plans WHERE generation_id=? AND source_id=? AND source_revision=?',
    [id, source.input.sourceId, source.input.revision],
  )).isNotEmpty;

  Future<void> planEmbeddingSource(
    String id,
    SourceSnapshot source,
    List<EmbeddingChunk> chunks, {
    required int expectedPolicy,
  }) => _write(() async {
    await validateEmbeddingSource(id, source, expectedPolicy);
    final profile = await embeddingProfileForGeneration(id);
    final config = profile.chunking;
    if (config == null) _fail('profile_mismatch', 'Not a chunk profile');
    final text = source.input.content;
    final expected = await sourceChunks(
      source.input.sourceId,
      revision: source.input.revision,
    );
    // Every retrieval chunk in order, each as one exact span or as ordered,
    // disjoint sub-spans that start and end with it.
    var next = 0;
    for (final sourceChunk in expected) {
      final parts = <EmbeddingChunk>[];
      while (next < chunks.length &&
          chunks[next].ordinal == sourceChunk.index) {
        parts.add(chunks[next++]);
      }
      if (parts.isEmpty ||
          parts.first.start != sourceChunk.startChar ||
          parts.last.end != sourceChunk.endChar) {
        _fail(
          'invalid_chunk_plan',
          'Plan must match the source revision retrieval chunks',
        );
      }
      for (var p = 0; p < parts.length; p++) {
        final current = parts[p];
        if (current.part != p ||
            current.start < sourceChunk.startChar ||
            current.end > sourceChunk.endChar ||
            current.end > text.length ||
            current.end <= current.start) {
          _fail(
            'invalid_chunk_plan',
            'Sub-spans must be ordered, non-empty and within their chunk',
          );
        }
        if (p > 0) {
          final prevEnd = parts[p - 1].end;
          if (current.start < prevEnd) {
            _fail(
              'invalid_chunk_plan',
              'Sub-spans must be ordered and disjoint',
            );
          }
          for (var i = prevEnd; i < current.start; i++) {
            if (!isEmbeddingSplitSpace(text.codeUnitAt(i))) {
              _fail(
                'invalid_chunk_plan',
                'Sub-span gaps may contain only splitter whitespace',
              );
            }
          }
        }
      }
    }
    if (expected.isEmpty || next != chunks.length) {
      _fail(
        'invalid_chunk_plan',
        'Plan must match the source revision retrieval chunks',
      );
    }
    for (final chunk in chunks) {
      if (chunk.end > text.length ||
          chunk.end <= chunk.start ||
          !isScalarBoundary(text, chunk.start) ||
          !isScalarBoundary(text, chunk.end) ||
          chunk.tokenCount < 1 ||
          chunk.tokenCount > config.maxTokens ||
          !_isSha256Hex(chunk.preparedHash) ||
          chunk.textHash !=
              EmbeddingIndexStore.inputHash(
                text.substring(chunk.start, chunk.end),
              )) {
        _fail(
          'invalid_chunk_plan',
          'Invalid span, input identity or token bound',
        );
      }
    }
    final hash = EmbeddingIndexStore.inputHash(
      jsonEncode([
        profile.id,
        source.input.revision,
        EmbeddingIndexStore.inputHash(text),
        chunks.map((c) => c.toJson()).toList(),
      ]),
    );
    final old = await _rows(
      'SELECT manifest_hash FROM embedding_plans WHERE generation_id=? AND source_id=?',
      [id, source.input.sourceId],
    );
    if (old.isNotEmpty) {
      if (old.single.read<String>('manifest_hash') != hash) {
        _fail(
          'version_conflict',
          'Chunk plan is immutable; use a new profile for changed preparation',
        );
      }
      return;
    }
    await _sql('INSERT INTO embedding_plans VALUES (?,?,?,?,?,?)', [
      id,
      source.input.sourceId,
      source.input.revision,
      EmbeddingIndexStore.inputHash(text),
      hash,
      chunks.length,
    ]);
    for (final chunk in chunks) {
      await _sql(
        'INSERT INTO embedding_spans (generation_id,source_id,ordinal,part,start_utf16,end_utf16,text_hash,prepared_hash,token_count) VALUES (?,?,?,?,?,?,?,?,?)',
        [
          id,
          source.input.sourceId,
          chunk.ordinal,
          chunk.part,
          chunk.start,
          chunk.end,
          chunk.textHash,
          chunk.preparedHash,
          chunk.tokenCount,
        ],
      );
    }
  });

  Future<List<EmbeddingChunk>> pendingEmbeddingChunks(
    String id,
    String sourceId, {
    int? limit,
  }) async => [
    for (final row in await _rows(
      'SELECT * FROM embedding_spans WHERE generation_id=? AND source_id=? AND vector IS NULL ORDER BY ordinal,part LIMIT ?',
      [id, sourceId, limit ?? -1],
    ))
      EmbeddingChunk._fromRow(row),
  ];

  /// Ack the exact prepared input consumed by the encoder. Truncation can never
  /// be used to mark a chunk complete. Duplicate vectors are immutable.
  Future<void> putEmbeddingChunk(
    String id,
    SourceSnapshot source,
    EmbeddingChunk chunk,
    ProfileVector vector, {
    required String preparedHash,
    required int tokenCount,
    required bool truncated,
    required int expectedPolicy,
  }) => _write(() async {
    await validateEmbeddingSource(id, source, expectedPolicy);
    if (truncated) _fail('input_truncated', 'Truncated encoding rejected');
    final generation = await _generation(id);
    _validateVector(generation, vector);
    final rows = await _rows(
      'SELECT c.* FROM embedding_spans c JOIN embedding_plans m ON m.generation_id=c.generation_id AND m.source_id=c.source_id WHERE c.generation_id=? AND c.source_id=? AND c.ordinal=? AND c.part=? AND m.source_revision=? AND m.content_hash=?',
      [
        id,
        source.input.sourceId,
        chunk.ordinal,
        chunk.part,
        source.input.revision,
        _verifiedEmbeddingInputs[source]!,
      ],
    );
    if (rows.isEmpty) _fail('source_unavailable', 'Chunk manifest unavailable');
    final row = rows.single;
    if (preparedHash != row.read<String>('prepared_hash') ||
        tokenCount != row.read<int>('token_count') ||
        chunk.start != row.read<int>('start_utf16') ||
        chunk.end != row.read<int>('end_utf16') ||
        chunk.textHash != row.read<String>('text_hash') ||
        chunk.preparedHash != preparedHash ||
        chunk.tokenCount != tokenCount) {
      _fail('profile_mismatch', 'Encoder input differs from planned input');
    }
    final encoded = jsonEncode(vector.values);
    final previous = row.readNullable<String>('vector');
    if (previous != null) {
      if (previous != encoded) {
        _fail('version_conflict', 'Completed chunk is immutable');
      }
      return;
    }
    await _sql(
      'UPDATE embedding_spans SET vector=? WHERE generation_id=? AND source_id=? AND ordinal=? AND part=?',
      [encoded, id, source.input.sourceId, chunk.ordinal, chunk.part],
    );
    if (generation.read<String>('state') == 'active') await _advance();
  });

  Future<IndexCoverage> _chunkCoverage(String id, QueryRow generation) async {
    final counts = (await _rows(
      "SELECT count(*) AS eligible, count(m.source_id) AS planned, coalesce(sum(CASE WHEN m.source_id IS NOT NULL AND $_completeChunkManifest THEN 1 ELSE 0 END),0) AS indexed FROM source_heads s LEFT JOIN embedding_plans m ON m.source_id=s.id AND m.source_revision=s.revision AND m.generation_id=? WHERE s.state='active' AND $_embeddableHead",
      [id],
    )).single;
    final chunks = (await _rows(
      "SELECT count(*) AS planned,count(c.vector) AS indexed FROM embedding_spans c JOIN embedding_plans m ON m.generation_id=c.generation_id AND m.source_id=c.source_id JOIN source_heads s ON s.id=m.source_id AND s.revision=m.source_revision WHERE c.generation_id=? AND s.state='active'",
      [id],
    )).single;
    return IndexCoverage(
      generationId: id,
      profileId: generation.read<String>('profile_id'),
      frontier: generation.read<int>('frontier'),
      observedSequence: await sequence,
      eligible: counts.read<int>('eligible'),
      indexed: counts.read<int>('indexed'),
      state: generation.read<String>('state'),
      chunkAware: true,
      plannedSources: counts.read<int>('planned'),
      plannedChunks: chunks.read<int>('planned'),
      indexedChunks: chunks.read<int>('indexed'),
      skipped: await _skippedHeads(),
    );
  }
}

bool _isSha256Hex(String value) =>
    value.length == 64 &&
    value.codeUnits.every(
      (c) => (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66),
    );

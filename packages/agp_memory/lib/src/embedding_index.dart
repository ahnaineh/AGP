part of 'memory_store.dart';

/// Immutable encoding identity, independent of the chat provider. The canonical
/// payload hash identifies the vector space, including query/document modes.
class EmbeddingProfile {
  EmbeddingProfile({
    required this.modelArtifact,
    required this.modelRevision,
    required this.runtime,
    required this.quantization,
    required this.dimensions,
    required this.normalization,
    required this.preprocessing,
    required this.queryInstruction,
    required this.documentInstruction,
    this.chunking,
  }) {
    if ([
          modelArtifact,
          modelRevision,
          runtime,
          quantization,
          preprocessing,
        ].any((s) => s.trim().isEmpty) ||
        dimensions < 1 ||
        dimensions > 65536 ||
        !{'none', 'unit'}.contains(normalization)) {
      throw ArgumentError('Invalid embedding profile');
    }
  }
  factory EmbeddingProfile.fromJson(Map<String, dynamic> json) {
    if (!{1, 2}.contains(json['version']) ||
        json['metric'] != 'cosine' ||
        (json['version'] == 1 && json['chunking'] != 'whole-source-v1') ||
        (json['version'] == 2 && json['chunking'] is! Map<String, dynamic>)) {
      throw FormatException('Unsupported encoding profile');
    }
    final profile = EmbeddingProfile(
      modelArtifact: json['model_artifact'] as String,
      modelRevision: json['model_revision'] as String,
      runtime: json['runtime'] as String,
      quantization: json['quantization'] as String,
      dimensions: json['dimensions'] as int,
      normalization: json['normalization'] as String,
      preprocessing: json['preprocessing'] as String,
      queryInstruction: json['query_instruction'] as String,
      documentInstruction: json['document_instruction'] as String,
      chunking: json['version'] == 2
          ? ChunkingProfile.fromJson(json['chunking'] as Map<String, dynamic>)
          : null,
    );
    if (json.keys
        .toSet()
        .difference(profile.toJson().keys.toSet())
        .isNotEmpty) {
      throw FormatException('Unknown encoding profile settings');
    }
    return profile;
  }
  final ChunkingProfile? chunking;
  final String modelArtifact, modelRevision, runtime, quantization;
  final int dimensions;
  final String normalization,
      preprocessing,
      queryInstruction,
      documentInstruction;
  Map<String, Object> toJson() => {
    'version': chunking == null ? 1 : 2,
    'model_artifact': modelArtifact,
    'model_revision': modelRevision,
    'runtime': runtime,
    'quantization': quantization,
    'dimensions': dimensions,
    'normalization': normalization,
    'metric': 'cosine',
    'preprocessing': preprocessing,
    'query_instruction': queryInstruction,
    'document_instruction': documentInstruction,
    'chunking': chunking?.toJson() ?? 'whole-source-v1',
  };
  String get id => sha256.convert(utf8.encode(jsonEncode(toJson()))).toString();
}

/// Host-produced vector with explicit encoder identity. The store calls no model.
class ProfileVector {
  ProfileVector({required this.profileId, required List<double> values})
    : values = List.unmodifiable(values);
  final String profileId;
  final List<double> values;
}

class IndexCoverage {
  const IndexCoverage({
    required this.generationId,
    required this.profileId,
    required this.frontier,
    required this.observedSequence,
    required this.eligible,
    required this.indexed,
    required this.state,
    this.plannedSources = 0,
    this.plannedChunks = 0,
    this.indexedChunks = 0,
    this.chunkAware = false,
  });
  final String generationId, profileId, state;
  final int frontier, observedSequence, eligible, indexed;
  final int plannedSources, plannedChunks, indexedChunks;
  final bool chunkAware;
  int get unplannedSources => chunkAware ? eligible - plannedSources : 0;
  int get partialSources => chunkAware ? plannedSources - indexed : 0;
  bool get complete => indexed == eligible;
  Map<String, Object> toJson() => {
    'generation_id': generationId,
    'profile_id': profileId,
    'state': state,
    'build_frontier': frontier,
    'observed_sequence': observedSequence,
    'eligible': eligible,
    'indexed': indexed,
    'complete': complete,
    'coverage_basis': chunkAware ? 'complete_chunk_manifests' : 'legacy_rows',
    if (chunkAware) ...{
      'planned_sources': plannedSources,
      'unplanned_sources': unplannedSources,
      'partial_sources': partialSources,
      'planned_chunks': plannedChunks,
      'indexed_chunks': indexedChunks,
    },
  };
}

enum RetrievalMode { lexical, vector, hybrid }

class RetrievalHit {
  const RetrievalHit(
    this.source,
    this.score, {
    this.matchingChunks = const [],
    this.passageStart,
  });

  /// Preferred original window for bounded evidence discovery, when requested.
  final int? passageStart;

  /// At most three best chunks. Source/provenance remain full-source.
  final List<MatchingChunk> matchingChunks;
  final SourceSnapshot source;
  final double score;
}

class RetrievalResult {
  RetrievalResult({
    required List<RetrievalHit> hits,
    required this.coverage,
    required this.mode,
  }) : hits = List.unmodifiable(hits);
  final List<RetrievalHit> hits;

  /// Null means no semantic index is active. Lexical lookup still works.
  final IndexCoverage? coverage;
  final RetrievalMode mode;
}

extension EmbeddingIndexStore on MemoryStore {
  static String inputHash(String content) =>
      sha256.convert(utf8.encode(content)).toString();

  Future<void> createEmbeddingGeneration(String id, EmbeddingProfile profile) =>
      _write(() async {
        if (id.trim().isEmpty) throw ArgumentError('Generation ID required');
        final existing = await _rows(
          'SELECT * FROM embedding_generations WHERE id=?',
          [id],
        );
        if (existing.isNotEmpty) {
          if (existing.single.read<String>('profile_id') != profile.id) {
            _fail('profile_mismatch', 'Generation identity is immutable');
          }
          return; // Idempotent restart never erases a completed batch.
        }
        await _sql('INSERT OR IGNORE INTO embedding_profiles VALUES (?,?)', [
          profile.id,
          jsonEncode(profile.toJson()),
        ]);
        await _sql('INSERT INTO embedding_generations VALUES (?,?,?,?)', [
          id,
          profile.id,
          await sequence,
          'staging',
        ]);
      });

  Future<IndexCoverage?> activeEmbeddingCoverage() => _db.transaction(() async {
    final active = await _rows(
      'SELECT generation_id FROM embedding_active WHERE id=1',
    );
    return active.isEmpty
        ? null
        : embeddingCoverage(active.single.read<String>('generation_id'));
  });

  Future<EmbeddingProfile> embeddingProfileForGeneration(String id) async =>
      EmbeddingProfile.fromJson(
        _decode((await _generation(id)).read<String>('payload')),
      );

  Future<QueryRow> _generation(String id) async {
    final rows = await _rows(
      'SELECT g.*,p.payload FROM embedding_generations g JOIN embedding_profiles p ON p.id=g.profile_id WHERE g.id=?',
      [id],
    );
    if (rows.isEmpty) _fail('index_unavailable', 'Unknown generation');
    return rows.single;
  }

  /// Missing current originals, including corrections and arrivals since the
  /// frontier. Reconciliation against authoritative heads makes restart safe.
  Future<List<SourceSnapshot>> pendingEmbeddings(
    String generationId, {
    int limit = 32,
    int? maxSourceBytes,
  }) => _db.transaction(() async {
    final generation = await _generation(generationId);
    if (!{'staging', 'active'}.contains(generation.read<String>('state'))) {
      _fail('index_unavailable', 'Generation is not writable');
    }
    if (limit < 1 || limit > 100) throw ArgumentError('Invalid batch size');
    if ((await embeddingProfileForGeneration(generationId)).chunking != null) {
      final rows = await _rows(
        "SELECT s.id,length(CAST(v.content AS BLOB)) AS input_bytes FROM source_heads s JOIN source_versions v ON v.source_id=s.id AND v.revision=s.revision WHERE s.state='active' AND NOT EXISTS (SELECT 1 FROM embedding_manifests m WHERE m.generation_id=? AND m.source_id=s.id AND m.source_revision=s.revision AND $_completeChunkManifest) ORDER BY s.id LIMIT ?",
        [generationId, limit],
      );
      if (maxSourceBytes != null &&
          rows.any((r) => r.read<int>('input_bytes') > maxSourceBytes)) {
        _fail(
          'input_admission_exceeded',
          'Source exceeds maxSourceBytes; split the source or explicitly raise admission',
        );
      }
      return [
        for (final row in rows) (await readSource(row.read<String>('id')))!,
      ];
    }
    final rows = await _rows(
      "SELECT s.id FROM source_heads s LEFT JOIN embedding_vectors e ON e.generation_id=? AND e.source_id=s.id AND e.source_revision=s.revision WHERE s.state='active' AND e.source_id IS NULL ORDER BY s.id LIMIT ?",
      [generationId, limit],
    );
    return [
      for (final row in rows) (await readSource(row.read<String>('id')))!,
    ];
  });

  void _validateVector(QueryRow generation, ProfileVector vector) {
    if (generation.read<String>('profile_id') != vector.profileId) {
      _fail('profile_mismatch', 'Query/document encoder differs from index');
    }
    final profile = jsonDecode(generation.read<String>('payload')) as Map;
    final norm = vector.values.fold<double>(0, (sum, v) => sum + v * v);
    if (vector.values.length != profile['dimensions'] ||
        vector.values.any((v) => !v.isFinite) ||
        !norm.isFinite ||
        norm <= 0 ||
        (profile['normalization'] == 'unit' && (norm - 1).abs() > 0.00001)) {
      _fail('invalid_vector', 'Invalid dimensions, values or normalization');
    }
  }

  /// Inference runs outside the transaction. Revision and hash fence its input;
  /// an identical completed item is an idempotent retry, never an overwrite.
  Future<void> putEmbedding(
    String generationId, {
    required String sourceId,
    required int revision,
    required String inputHash,
    required ProfileVector vector,
    int? expectedPolicy,
  }) => _write(() async {
    if (expectedPolicy != null && expectedPolicy != await policyVersion) {
      _fail('policy_denied', 'Embedding processing policy changed');
    }
    final generation = await _generation(generationId);
    if (!{'staging', 'active'}.contains(generation.read<String>('state'))) {
      _fail('index_unavailable', 'Generation is not writable');
    }
    if ((await embeddingProfileForGeneration(generationId)).chunking != null) {
      _fail('profile_mismatch', 'Chunk profiles require a complete manifest');
    }
    _validateVector(generation, vector);
    final source = await readSource(sourceId);
    if (source == null ||
        source.input.revision != revision ||
        EmbeddingIndexStore.inputHash(source.input.content) != inputHash) {
      _fail('source_unavailable', 'Embedding input is no longer eligible');
    }
    final encoded = jsonEncode(vector.values);
    final existing = await _rows(
      'SELECT vector FROM embedding_vectors WHERE generation_id=? AND source_id=?',
      [generationId, sourceId],
    );
    if (existing.isNotEmpty) {
      if (existing.single.read<String>('vector') != encoded) {
        _fail('version_conflict', 'Completed embedding is immutable');
      }
      return;
    }
    await _sql('INSERT INTO embedding_vectors VALUES (?,?,?,?,?)', [
      generationId,
      sourceId,
      revision,
      inputHash,
      encoded,
    ]);
    if (generation.read<String>('state') == 'active') await _advance();
  });

  Future<IndexCoverage> embeddingCoverage(
    String generationId,
  ) => _db.transaction(() async {
    final generation = await _generation(generationId);
    if ((await embeddingProfileForGeneration(generationId)).chunking != null) {
      return _chunkCoverage(generationId, generation);
    }
    final counts = (await _rows(
      "SELECT count(*) AS eligible,count(e.source_id) AS indexed FROM source_heads s LEFT JOIN embedding_vectors e ON e.source_id=s.id AND e.source_revision=s.revision AND e.generation_id=? WHERE s.state='active'",
      [generationId],
    )).single;
    return IndexCoverage(
      generationId: generationId,
      profileId: generation.read<String>('profile_id'),
      state: generation.read<String>('state'),
      frontier: generation.read<int>('frontier'),
      observedSequence: await sequence,
      eligible: counts.read<int>('eligible'),
      indexed: counts.read<int>('indexed'),
    );
  });

  /// Complete current coverage and publication share a write lock. Retired
  /// generations cannot be rolled back into service without a fresh rebuild.
  Future<void> activateEmbeddingGeneration(String id) => _write(() async {
    final coverage = await embeddingCoverage(id);
    if (coverage.state == 'active') return;
    if (coverage.state != 'staging') _fail('index_unavailable', 'Not staging');
    if (!coverage.complete) {
      _fail('index_incomplete', 'Catch up missing originals');
    }
    await _sql(
      "UPDATE embedding_generations SET state='retired' WHERE state='active'",
    );
    await _sql("UPDATE embedding_generations SET state='active' WHERE id=?", [
      id,
    ]);
    await _sql('INSERT OR REPLACE INTO embedding_active VALUES (1,?)', [id]);
    await _advance();
  });

  Future<void> cancelEmbeddingGeneration(String id) => _write(() async {
    final generation = await _generation(id);
    if (generation.read<String>('state') == 'active') {
      _fail('index_unavailable', 'Cannot cancel serving generation');
    }
    await _sql(
      "UPDATE embedding_generations SET state='cancelled' WHERE id=?",
      [id],
    );
    await _sql('DELETE FROM embedding_vectors WHERE generation_id=?', [id]);
    await _sql('DELETE FROM embedding_manifests WHERE generation_id=?', [id]);
  });

  /// Exact reference: token overlap, cosine and reciprocal-rank fusion. Filters
  /// precede ranking. This does not interpret temporal questions or agreements.
  Future<RetrievalResult> retrieve(
    String query, {
    RetrievalMode mode = RetrievalMode.hybrid,
    ProfileVector? queryVector,
    Set<String>? meetingIds,
    DateTime? recordedFrom,
    DateTime? recordedBefore,
    int limit = 20,
    int candidateLimit = 100,
    double lexicalWeight = 1,
    double vectorWeight = 1,
    int rankConstant = 60,
    bool boundedPassages = false,
  }) => _db.transaction(() async {
    if (query.trim().isEmpty ||
        limit < 1 ||
        limit > 100 ||
        candidateLimit < limit ||
        candidateLimit > 1000 ||
        rankConstant < 1 ||
        !lexicalWeight.isFinite ||
        !vectorWeight.isFinite ||
        lexicalWeight <= 0 ||
        vectorWeight <= 0 ||
        (recordedFrom != null &&
            recordedBefore != null &&
            !recordedFrom.isBefore(recordedBefore))) {
      throw ArgumentError('Invalid retrieval configuration');
    }
    final active = await _rows(
      'SELECT generation_id FROM embedding_active WHERE id=1',
    );
    final generationId = active.isEmpty
        ? null
        : active.single.read<String>('generation_id');
    final coverage = generationId == null
        ? null
        : await embeddingCoverage(generationId);
    QueryRow? generation;
    if (mode != RetrievalMode.lexical && generationId != null) {
      generation = await _generation(generationId);
      if (queryVector == null) {
        _fail(
          'query_vector_required',
          'Active index requires compatible query encoding',
        );
      }
      _validateVector(generation, queryVector);
    } else if (mode == RetrievalMode.vector ||
        (queryVector != null && generationId == null)) {
      _fail('index_unavailable', 'No active semantic index');
    }
    final rows = await _rows(
      "SELECT s.id FROM source_heads s JOIN source_versions v ON v.source_id=s.id AND v.revision=s.revision WHERE s.state='active' ORDER BY s.id",
    );
    final sources = <String, SourceSnapshot>{};
    for (final row in rows) {
      final source = (await readSource(row.read<String>('id')))!;
      if ((meetingIds == null || meetingIds.contains(source.input.meetingId)) &&
          (recordedFrom == null ||
              !source.input.recordedAt.isBefore(recordedFrom)) &&
          (recordedBefore == null ||
              source.input.recordedAt.isBefore(recordedBefore))) {
        sources[source.input.sourceId] = source;
      }
    }
    final terms = _retrievalTerms(query);
    final lexical = <String, double>{};
    if (mode != RetrievalMode.vector) {
      for (final entry in sources.entries) {
        final score = terms
            .intersection(_retrievalTerms(entry.value.input.content))
            .length
            .toDouble();
        if (score > 0) lexical[entry.key] = score;
      }
    }
    final semantic = <String, double>{};
    final selectOpenings = boundedPassages && mode == RetrievalMode.hybrid;
    final chunkLimit = selectOpenings ? 12 : 3;
    final matches = <String, List<MatchingChunk>>{};
    if (generation != null) {
      final chunkAware =
          (await embeddingProfileForGeneration(generationId!)).chunking != null;
      final vectors = await _rows(
        chunkAware
            ? _completeChunkVectors
            : "SELECT e.source_id,e.vector FROM embedding_vectors e JOIN source_heads s ON s.id=e.source_id AND s.revision=e.source_revision WHERE e.generation_id=? AND s.state='active'",
        [generationId],
      );
      for (final row in vectors) {
        final id = row.read<String>('source_id');
        if (!sources.containsKey(id)) continue;
        final values = (jsonDecode(row.read<String>('vector')) as List)
            .cast<num>()
            .map((v) => v.toDouble())
            .toList();
        double dot = 0, a = 0, b = 0;
        for (var i = 0; i < values.length; i++) {
          dot += values[i] * queryVector!.values[i];
          a += values[i] * values[i];
          b += queryVector.values[i] * queryVector.values[i];
        }
        final cosine = dot / (math.sqrt(a) * math.sqrt(b));
        semantic[id] = math.max(
          semantic[id] ?? double.negativeInfinity,
          cosine,
        );
        if (chunkAware) {
          final list = matches.putIfAbsent(id, () => []);
          list.add(
            MatchingChunk(
              ordinal: row.read<int>('ordinal'),
              start: row.read<int>('start_utf16'),
              end: row.read<int>('end_utf16'),
              score: cosine,
            ),
          );
          list.sort((a, b) {
            final score = b.score.compareTo(a.score);
            return score == 0 ? a.ordinal.compareTo(b.ordinal) : score;
          });
          if (list.length > chunkLimit) list.removeLast();
        }
      }
    }
    List<String> rank(Map<String, double> scores) =>
        scores.keys.toList()..sort((a, b) {
          final order = scores[b]!.compareTo(scores[a]!);
          return order == 0 ? a.compareTo(b) : order;
        });
    final scores = <String, double>{};
    void fuse(Map<String, double> branch, double weight) {
      final ranked = rank(branch).take(candidateLimit).toList();
      for (var i = 0; i < ranked.length; i++) {
        final id = ranked[i];
        scores[id] = (scores[id] ?? 0) + weight / (rankConstant + i + 1);
      }
    }

    if (mode == RetrievalMode.hybrid) {
      fuse(lexical, lexicalWeight);
      fuse(semantic, vectorWeight);
    } else {
      scores.addAll(mode == RetrievalMode.lexical ? lexical : semantic);
    }
    final ranked = rank(scores).take(limit);
    final openings = <RetrievalHit, _PassageFeatures>{};
    final hits = [
      for (final id in ranked)
        RetrievalHit(
          sources[id]!,
          scores[id]!,
          matchingChunks: List.unmodifiable((matches[id] ?? const []).take(3)),
        ),
    ];
    if (selectOpenings && generation != null) {
      final terms = _passageTerms(query).toSet();
      final subjectTerms = _passageVocabulary(query);
      for (var i = 0; i < hits.length; i++) {
        final hit = hits[i];
        final chunks = matches[hit.source.input.sourceId];
        if (chunks == null) continue;
        final (text, limited) = _boundedPassagePrefix(hit.source.input.content);
        final start = _selectRankedPassage(text, chunks, terms, limited);
        if (start == null) continue;
        final selected = RetrievalHit(
          hit.source,
          hit.score,
          matchingChunks: hit.matchingChunks,
          passageStart: start,
        );
        hits[i] = selected;
        if (i < 5) {
          openings[selected] = _passageFeatures(
            text,
            start,
            terms,
            subjectTerms,
          );
        }
      }
    }
    return RetrievalResult(
      hits: _diversifyRankedPassages(hits, openings),
      coverage: coverage,
      mode: mode,
    );
  });
}

Set<String> _retrievalTerms(String text) =>
    RegExp(r'[\p{L}\p{N}]+(?:-[\p{L}\p{N}]+)*', unicode: true)
        .allMatches(text.toLowerCase())
        .map((m) => m[0]!)
        .where(
          (word) => !{
            'the',
            'a',
            'an',
            'of',
            'to',
            'and',
            'is',
            'was',
            'what',
            'when',
            'where',
            'how',
            'did',
            'we',
            'for',
            'in',
            'on',
            'it',
            'with',
            'our',
          }.contains(word),
        )
        .toSet();

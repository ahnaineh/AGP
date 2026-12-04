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
    this.skipped = 0,
  });
  final String generationId, profileId, state;
  final int frontier, observedSequence, eligible, indexed;

  /// Active sources whose current revision cannot be read (no retrieval
  /// chunks), so they are left out of [eligible] instead of blocking it.
  final int skipped;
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
    'skipped_sources': skipped,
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
        if (existing.isNotEmpty &&
            existing.single.read<String>('profile_id') != profile.id) {
          _fail('profile_mismatch', 'Generation identity is immutable');
        }
        final canonicalPayload = jsonEncode(profile.toJson());
        final storedProfile = await _rows(
          'SELECT payload FROM embedding_profiles WHERE id=?',
          [profile.id],
        );
        if (storedProfile.isEmpty) {
          await _sql('INSERT INTO embedding_profiles VALUES (?,?)', [
            profile.id,
            canonicalPayload,
          ]);
        } else {
          final storedPayload = storedProfile.single.read<String>('payload');
          if (_readProfile(storedPayload, profile.id) == null ||
              EmbeddingIndexStore.inputHash(storedPayload) != profile.id) {
            // Repair an unreadable or mismatched profile row using the
            // encoder's canonical payload whose SHA-256 matches the stored id.
            await _sql('UPDATE embedding_profiles SET payload=? WHERE id=?', [
              canonicalPayload,
              profile.id,
            ]);
          }
        }
        if (existing.isNotEmpty) {
          return; // Idempotent restart never erases a completed batch.
        }
        await _sql('INSERT INTO embedding_generations VALUES (?,?,?,?)', [
          id,
          profile.id,
          await sequence,
          'staging',
        ]);
      });

  Future<IndexCoverage?> activeEmbeddingCoverage() => _read(() async {
    final active = await _rows(
      'SELECT generation_id FROM embedding_active WHERE id=1',
    );
    return active.isEmpty
        ? null
        : embeddingCoverage(active.single.read<String>('generation_id'));
  });

  /// The generation's encoding profile. A profile this build cannot read
  /// (an outdated chunking algorithm or format) is reported as an
  /// unavailable index; such generations are cancelled when the store opens.
  Future<EmbeddingProfile> embeddingProfileForGeneration(String id) async =>
      _generationProfile(await _generation(id)) ??
      _fail('index_unavailable', 'Generation profile is outdated');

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
  /// A current revision that no longer reads back is withheld from every
  /// derived index as it is found (see [MemoryStore._withholdRevision]) and
  /// paged past, so it neither fills the batch nor counts in coverage.
  Future<List<SourceSnapshot>> pendingEmbeddings(
    String generationId, {
    int limit = 32,
    int? maxSourceBytes,
  }) => _write(() async {
    final generation = await _generation(generationId);
    if (!{'staging', 'active'}.contains(generation.read<String>('state'))) {
      _fail('index_unavailable', 'Generation is not writable');
    }
    if (limit < 1 || limit > 100) throw ArgumentError('Invalid batch size');
    final chunked =
        (await embeddingProfileForGeneration(generationId)).chunking != null;
    final missing = chunked
        ? 'NOT EXISTS (SELECT 1 FROM embedding_plans m WHERE '
              'm.generation_id=? AND m.source_id=s.id AND '
              'm.source_revision=s.revision AND $_completeChunkManifest)'
        : 'NOT EXISTS (SELECT 1 FROM embedding_vectors e WHERE '
              'e.generation_id=? AND e.source_id=s.id AND '
              'e.source_revision=s.revision)';
    final found = <SourceSnapshot>[];
    var withheld = false;
    var after = '';
    while (found.length < limit) {
      final want = limit - found.length;
      final rows = await _rows(
        'SELECT s.id, s.revision, length(CAST(v.content AS BLOB)) AS input_bytes '
        'FROM source_heads s JOIN source_versions v '
        'ON v.source_id=s.id AND v.revision=s.revision '
        "WHERE s.state='active' AND $_embeddableHead AND $missing AND s.id > ? "
        'ORDER BY s.id LIMIT ?',
        [generationId, after, want],
      );
      for (final row in rows) {
        final source = await readSource(row.read<String>('id'));
        if (source == null) {
          await _withholdRevision(
            row.read<String>('id'),
            row.read<int>('revision'),
          );
          withheld = true;
          continue;
        }
        if (maxSourceBytes != null &&
            row.read<int>('input_bytes') > maxSourceBytes) {
          _fail(
            'input_admission_exceeded',
            'Source exceeds maxSourceBytes; split the source or explicitly raise admission',
          );
        }
        found.add(source);
      }
      if (rows.length < want) break;
      after = rows.last.read<String>('id');
    }
    // Withholding changes what search can return.
    if (withheld) await _advance();
    return found;
  });

  void _validateVector(QueryRow generation, ProfileVector vector) {
    if (generation.read<String>('profile_id') != vector.profileId) {
      _fail('profile_mismatch', 'Query/document encoder differs from index');
    }
    final profile = _generationProfile(generation);
    if (profile == null) {
      _fail('index_unavailable', 'Generation profile is outdated');
    }
    final norm = vector.values.fold<double>(0, (sum, v) => sum + v * v);
    if (vector.values.length != profile.dimensions ||
        vector.values.any((v) => !v.isFinite) ||
        !norm.isFinite ||
        norm <= 0 ||
        (profile.normalization == 'unit' && (norm - 1).abs() > 0.00001)) {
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
  ) => _read(() async {
    final generation = await _generation(generationId);
    final profile = _generationProfile(generation);
    if (profile == null) {
      // Outdated profile: nothing it indexed is usable. Report it as such
      // rather than failing, so hosts move on to a fresh generation.
      return IndexCoverage(
        generationId: generationId,
        profileId: generation.read<String>('profile_id'),
        state: generation.read<String>('state'),
        frontier: generation.read<int>('frontier'),
        observedSequence: await sequence,
        eligible: (await _rows(
          "SELECT count(*) AS n FROM source_heads WHERE state='active'",
        )).single.read<int>('n'),
        indexed: 0,
      );
    }
    if (profile.chunking != null) {
      return _chunkCoverage(generationId, generation);
    }
    final counts = (await _rows(
      "SELECT count(*) AS eligible,count(e.source_id) AS indexed FROM source_heads s LEFT JOIN embedding_vectors e ON e.source_id=s.id AND e.source_revision=s.revision AND e.generation_id=? WHERE s.state='active' AND $_embeddableHead",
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
      skipped: await _skippedHeads(),
    );
  });

  /// Active sources whose current revision has no retrieval chunks because
  /// the stored revision cannot be read.
  Future<int> _skippedHeads() async => (await _rows(
    "SELECT count(*) AS n FROM source_heads s WHERE s.state='active' "
    'AND NOT $_embeddableHead',
  )).single.read<int>('n');

  /// Complete current coverage and publication share a write lock. Retired
  /// generations cannot be rolled back into service without a fresh rebuild,
  /// so activation deletes their vectors.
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
    // Retired generations never serve again, so their vectors only use disk.
    // Spans follow their plans (ON DELETE CASCADE).
    for (final table in ['embedding_vectors', 'embedding_plans']) {
      await _sql(
        'DELETE FROM $table WHERE generation_id IN '
        "(SELECT id FROM embedding_generations WHERE state='retired')",
      );
    }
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
    await _sql('DELETE FROM embedding_plans WHERE generation_id=?', [id]);
  });
}

/// Aliased as `s`, a current head whose revision can be read: the rebuild
/// skips unreadable revisions, so they have no retrieval chunks. Embedding
/// work leaves them out instead of stopping at them.
const _embeddableHead =
    '(EXISTS (SELECT 1 FROM retrieval_chunks rc '
    'WHERE rc.source_id=s.id AND rc.revision=s.revision))';

/// Null when [payload] is not a profile this build understands, or when it
/// does not hash to [id] (its identity was changed after vectors were made).
EmbeddingProfile? _readProfile(String payload, String id) {
  try {
    final profile = EmbeddingProfile.fromJson(_decode(payload));
    return profile.id == id ? profile : null;
  } on Object {
    return null;
  }
}

EmbeddingProfile? _generationProfile(QueryRow generation) => _readProfile(
  generation.read<String>('payload'),
  generation.read<String>('profile_id'),
);

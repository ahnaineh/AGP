import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:agp_memory_embeddings/agp_memory_embeddings.dart';
import 'package:path/path.dart' as p;

import 'transcript_limits.dart';

/// Owns the desktop opt-in, worker and resumable build for one workspace.
final class DesktopEmbeddings {
  DesktopEmbeddings(Directory workspace, this._store, this._newId)
    : models = Directory(p.join(workspace.path, 'embedding-models')),
      _settings = File(p.join(workspace.path, 'embeddings.json'));

  static const modelName = 'Multilingual E5 small (quantized CPU)';
  final Directory models;
  final File _settings;
  final MemoryStore _store;
  final String Function() _newId;
  OnnxE5EmbeddingEncoder? _encoder;
  bool _optedIn = false;
  String? _buildId;
  IndexCoverage? _target;
  IndexCoverage? _active;
  String? _activeModel;
  String? _message;
  bool _building = false;
  bool _installed = false;

  bool get supported {
    try {
      LinuxX64E5Bundle.requireSupportedPlatform();
      return true;
    } on UnsupportedError {
      return false;
    }
  }

  String get installedPath => p.join(models.path, LinuxX64E5Bundle.manifest.id);
  bool get installed => _installed;
  bool get enabled => _encoder != null;
  bool get building => _building;
  bool get optedIn => _optedIn;
  String? get message => _message;
  String? get activeModel => _activeModel;
  IndexCoverage? get active => _active;
  IndexCoverage? get target => _target;
  bool get serving => enabled && _encoder!.profile.id == _active?.profileId;
  bool get canBuild => enabled && !(target?.complete ?? false);
  bool get canActivate =>
      enabled && target?.state == 'staging' && target!.complete;

  String get status {
    final coverage = _active;
    if (serving && coverage != null) {
      return 'E5 hybrid retrieval · ${coverage.indexed}/${coverage.eligible} sources indexed';
    }
    if (!supported) return 'E5 requires Linux x64';
    if (enabled) return 'E5 ready to index · lexical investigations';
    if (_optedIn) return 'E5 unavailable · lexical investigations';
    return 'Local embeddings off';
  }

  Future<void> restore() async {
    try {
      if (await _settings.exists()) {
        final data = jsonDecode(await _settings.readAsString());
        if (data is! Map<String, dynamic> || data['enabled'] is! bool) {
          throw const FormatException('Invalid embedding settings');
        }
        final buildId = data['buildId'] as String?;
        _optedIn = data['enabled'] as bool;
        _buildId = buildId;
      }
      await refreshCoverage();
      if (_optedIn && supported) await _enable();
    } on Object {
      _message =
          'Could not restore local embeddings. Verify the installed '
          'bundle or import a pinned offline cache.';
    }
  }

  Future<void> _save({required bool enabled, required String? buildId}) async {
    final temporary = File('${_settings.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({'enabled': enabled, 'buildId': buildId}),
      flush: true,
    );
    await temporary.rename(_settings.path);
    _optedIn = enabled;
    _buildId = buildId;
  }

  Future<void> refreshCoverage() async {
    if (supported) {
      _installed = await Directory(installedPath).exists();
    }
    final active = await _store.activeEmbeddingCoverage();
    _activeModel = active == null
        ? null
        : (await _store.embeddingProfileForGeneration(active.generationId))
              .modelArtifact;
    _active = active;
    final buildId = _buildId;
    final profileId = _encoder?.profile.id;
    IndexCoverage? staged;
    if (buildId != null) {
      try {
        final coverage = await _store.embeddingCoverage(buildId);
        if (coverage.state == 'staging' &&
            (profileId == null || coverage.profileId == profileId)) {
          staged = coverage;
        }
      } on MemoryException catch (error) {
        // A shutdown between recording the ID and creating its generation is
        // recoverable. The next build can create the generation with that ID.
        if (error.code != 'index_unavailable') rethrow;
      }
    }
    _target = staged ?? (serving ? active : null);
  }

  Future<void> enable({Directory? cache}) =>
      _operate(() => _enable(cache: cache));

  Future<void> _enable({Directory? cache}) async {
    LinuxX64E5Bundle.requireSupportedPlatform();
    if (_encoder == null) {
      try {
        if (cache != null) {
          await LinuxX64E5Bundle.installFromDirectory(models, cache);
        }
        final encoder = await OnnxE5EmbeddingEncoder.open(models);
        try {
          if (!_optedIn) await _save(enabled: true, buildId: _buildId);
        } catch (_) {
          await encoder.dispose();
          rethrow;
        }
        _encoder = encoder;
      } on Object {
        throw const DesktopEmbeddingFailure(
          'Could not open the pinned E5 bundle. Check the cache files, '
          'workspace permissions, disk space and CPU compatibility.',
        );
      }
    }
    await refreshCoverage();
  }

  Future<void> disable() => _operate(() async {
    await _save(enabled: false, buildId: _buildId);
    await close();
    await refreshCoverage();
  });

  Future<void> build({
    required bool Function() shouldPause,
    required void Function() onProgress,
  }) => _operate(() async {
    final encoder = _encoder;
    if (encoder == null) {
      throw const DesktopEmbeddingFailure('Enable the E5 bundle first.');
    }
    _building = true;
    onProgress();
    try {
      await refreshCoverage();
      var id = target?.generationId;
      if (id == null) {
        // Reuse a reserved ID if its generation was never created.
        id = _buildId;
        if (id != null) {
          try {
            await _store.embeddingCoverage(id);
            id = null;
          } on MemoryException catch (error) {
            if (error.code != 'index_unavailable') rethrow;
          }
        }
        id ??= 'desktop-e5-${_newId()}';
        await _save(enabled: true, buildId: id);
        await _store.createEmbeddingGeneration(id, encoder.profile);
      }
      while (!shouldPause()) {
        final before = await _store.embeddingCoverage(id);
        if (before.complete) break;
        final after = await buildEmbeddingBatch(
          _store,
          id,
          encoder,
          limit: 1,
          chunkLimit: 8,
          tokenLimit: 4096,
          maxSourceBytes: maxTranscriptBytes,
          planningPreparationLimit: maxTranscriptBytes * 2,
          planningChunkLimit: maxTranscriptBytes,
        );
        await refreshCoverage();
        onProgress();
        if (after.complete) break;
        if (before.indexedChunks == after.indexedChunks &&
            before.plannedSources == after.plannedSources &&
            before.indexed == after.indexed) {
          throw const DesktopEmbeddingFailure(
            'Indexing could not make progress. Resume to retry pending sources.',
          );
        }
      }
      if (shouldPause() && !(target?.complete ?? false)) {
        _message = 'Indexing paused. Resume to continue from the saved chunks.';
      }
    } finally {
      _building = false;
    }
  });

  Future<void> activate() => _operate(() async {
    final candidate = _target;
    if (!canActivate || candidate == null) {
      throw const DesktopEmbeddingFailure('Finish building the index first.');
    }
    // The store rechecks coverage against the current revisions atomically.
    await _store.activateEmbeddingGeneration(candidate.generationId);
    await refreshCoverage();
  });

  /// Snapshot the active index at investigation admission. Opt-in alone never
  /// exposes the semantic tool, and a foreign model generation stays lexical.
  Future<HybridRetrievalCapability?> capability() async {
    final encoder = _encoder;
    if (encoder == null) return null;
    final active = await _store.activeEmbeddingCoverage();
    if (active == null || active.profileId != encoder.profile.id) return null;
    return HybridRetrievalCapability(
      encoder: encoder,
      generationId: active.generationId,
      locality: ModelLocality.sameMachine,
      maxQueryCharacters: 240,
    );
  }

  Future<void> _operate(Future<void> Function() action) async {
    _message = null;
    try {
      await action();
    } on DesktopEmbeddingFailure catch (error) {
      _message = error.message;
    } on MemoryException catch (error) {
      _message = switch (error.code) {
        'index_incomplete' =>
          'Source coverage changed. Build the index again before activation.',
        'input_admission_exceeded' =>
          'A source exceeds the desktop indexing limit of $transcriptSizeLabel. Existing coverage is preserved.',
        'policy_denied' || 'context_conflict' =>
          'Archive content or policy changed. Resume to check current sources.',
        _ =>
          'The index operation failed (${error.code}). Saved progress is available on retry.',
      };
    } on Object {
      _message =
          'Could not complete the local embedding operation. Check the '
          'pinned model files, workspace permissions and available disk space.';
    } finally {
      try {
        await refreshCoverage();
      } on Object {
        _message ??= 'Could not read index coverage from the local workspace.';
      }
    }
  }

  Future<void> close() async {
    final encoder = _encoder;
    _encoder = null;
    await encoder?.dispose();
  }
}

final class DesktopEmbeddingFailure implements Exception {
  const DesktopEmbeddingFailure(this.message);
  final String message;
}

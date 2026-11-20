import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:agp_memory_embeddings/agp_memory_embeddings.dart';
import 'package:path/path.dart' as p;

import 'transcript_limits.dart';

typedef DesktopEmbeddingWorker = ({
  ChunkEmbeddingEncoder encoder,
  Future<void> Function() close,
});

/// Maintains one workspace's local index after explicit opt-in. The same
/// profile catches up in place. A different profile builds in staging.
final class DesktopEmbeddings {
  DesktopEmbeddings(
    Directory workspace,
    this._store,
    this._newId,
    this._canMaintain,
    this._onChanged, {
    Future<DesktopEmbeddingWorker> Function(Directory)? openWorker,
  }) : models = Directory(p.join(workspace.path, 'embedding-models')),
       _settings = File(p.join(workspace.path, 'embeddings.json')),
       _openWorker = openWorker ?? _openNative;

  static const modelName = 'Multilingual E5 small (quantized CPU)';
  final Directory models;
  final File _settings;
  final MemoryStore _store;
  final String Function() _newId;
  final bool Function() _canMaintain;
  final void Function() _onChanged;
  final Future<DesktopEmbeddingWorker> Function(Directory) _openWorker;
  DesktopEmbeddingWorker? _worker;
  Directory? _externalModels;
  bool _optedIn = false;
  String? _buildId;
  IndexCoverage? _target;
  IndexCoverage? _active;
  String? _activeModel;
  String? _message;
  bool _installed = false;
  bool _paused = false;
  bool _opening = false;
  bool _building = false;
  bool _closed = false;
  int? _checkedSequence;
  Timer? _sequenceProbe;
  Future<void>? _maintenance;
  bool _wakeRequested = false;
  Future<bool>? _batch;

  static Future<DesktopEmbeddingWorker> _openNative(Directory root) async {
    final encoder = await OnnxE5EmbeddingEncoder.open(root);
    return (encoder: encoder, close: encoder.dispose);
  }

  bool get supported {
    try {
      LinuxX64E5Bundle.requireSupportedPlatform();
      return true;
    } on UnsupportedError {
      return false;
    }
  }

  String get installedPath =>
      p.join((_externalModels ?? models).path, LinuxX64E5Bundle.manifest.id);
  bool get installed => _installed;
  bool get enabled => _worker != null;
  bool get building => _building;
  bool get opening => _opening;
  bool get paused => _paused;
  bool get optedIn => _optedIn;
  String? get message => _message;
  String? get activeModel => _activeModel;
  IndexCoverage? get active => _active;
  IndexCoverage? get target => _target;
  bool get serving =>
      _worker?.encoder.profile.id == _active?.profileId &&
      (_active?.indexed ?? 0) > 0;

  String get status {
    if (!supported) return 'E5 requires Linux x64';
    if (_opening) return 'Verifying local E5';
    if (_message != null) {
      return serving
          ? 'Index needs attention · existing coverage available'
          : 'Local index needs attention · lexical retrieval';
    }
    if (!_optedIn) return 'Local embeddings off';
    if (_paused) return 'Local indexing paused';
    final coverage = _target;
    if (_building ||
        coverage?.state == 'staging' ||
        (coverage != null && !coverage.complete)) {
      final progress = coverage == null
          ? 'Preparing local index'
          : '${_building ? 'Indexing' : 'Index update pending'} · '
                '${coverage.indexed}/${coverage.eligible} sources';
      return serving ? progress : '$progress · lexical retrieval available';
    }
    if (!enabled) return 'Starting local embeddings · lexical retrieval';
    if (coverage == null) return 'Preparing local index';
    if (coverage.eligible == 0) return 'Local index ready · awaiting sources';
    return 'E5 hybrid retrieval · ${coverage.indexed}/${coverage.eligible} sources indexed';
  }

  Future<void> restore() async {
    try {
      if (await _settings.exists()) {
        final data = jsonDecode(await _settings.readAsString());
        if (data is! Map<String, dynamic> || data['enabled'] is! bool) {
          throw const FormatException('Invalid embedding settings');
        }
        final root = data['modelRoot'] as String?;
        _buildId = data['buildId'] as String?;
        _externalModels = root == null ? null : Directory(root);
        _optedIn = data['enabled'] as bool;
      }
      await _refreshCoverage();
      _watchArchive();
      wake();
    } on Object {
      _message =
          'Could not restore local embedding settings or index coverage.';
    }
  }

  Future<void> _save({
    required bool enabled,
    required String? buildId,
    required Directory? externalModels,
  }) async {
    final temporary = File('${_settings.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({
        'enabled': enabled,
        'buildId': buildId,
        if (externalModels != null) 'modelRoot': externalModels.path,
      }),
      flush: true,
    );
    await temporary.rename(_settings.path);
    _optedIn = enabled;
    _buildId = buildId;
    _externalModels = externalModels;
  }

  Future<void> _refreshCoverage() async {
    _installed = supported && await Directory(installedPath).exists();
    final active = await _store.activeEmbeddingCoverage();
    final model = active == null
        ? null
        : (await _store.embeddingProfileForGeneration(active.generationId))
              .modelArtifact;
    final buildId = _buildId;
    final profileId = _worker?.encoder.profile.id;
    IndexCoverage? staged;
    if (buildId != null && buildId != active?.generationId) {
      try {
        final coverage = await _store.embeddingCoverage(buildId);
        if (coverage.state == 'staging' &&
            (profileId == null || coverage.profileId == profileId)) {
          staged = coverage;
        }
      } on MemoryException catch (error) {
        // The reservation is saved before its generation is created.
        if (error.code != 'index_unavailable') rethrow;
      }
    }
    _active = active;
    _activeModel = model;
    _target = active != null && active.profileId == profileId ? active : staged;
  }

  Future<void> enable({Directory? cache, Directory? installedModels}) async {
    await _maintenance;
    _message = null;
    if (enabled) return;
    _opening = true;
    _onChanged();
    try {
      LinuxX64E5Bundle.requireSupportedPlatform();
      var externalModels = _externalModels;
      if (installedModels != null) {
        final selected = p.normalize(installedModels.absolute.path);
        externalModels = Directory(
          p.basename(selected) == LinuxX64E5Bundle.manifest.id
              ? p.dirname(selected)
              : selected,
        );
      } else if (cache != null) {
        await LinuxX64E5Bundle.installFromDirectory(models, cache);
        externalModels = null;
      }
      // This entry point is only called in response to explicit opt-in.
      final worker = await _openWorker(externalModels ?? models);
      try {
        await _save(
          enabled: true,
          buildId: _buildId,
          externalModels: externalModels,
        );
      } catch (_) {
        await worker.close();
        rethrow;
      }
      _worker = worker;
      _paused = false;
      _checkedSequence = null;
      await _refreshCoverage();
      _watchArchive();
    } on Object {
      _message = _modelFailure;
    } finally {
      _opening = false;
      _onChanged();
      wake();
    }
  }

  Future<void> disable() async {
    await _maintenance;
    try {
      await _save(
        enabled: false,
        buildId: _buildId,
        externalModels: _externalModels,
      );
      _watchArchive();
      final worker = _worker;
      _worker = null;
      await worker?.close();
      await _refreshCoverage();
      _paused = false;
      _message = null;
    } on Object {
      _message = 'Could not finish turning off local embeddings.';
    } finally {
      _onChanged();
    }
  }

  void pause() {
    _paused = true;
    _onChanged();
  }

  void resume() {
    _paused = false;
    _checkedSequence = null;
    _message = null;
    _onChanged();
    wake();
  }

  void _watchArchive() {
    _sequenceProbe?.cancel();
    // Source saves signal immediately. Probe the durable sequence for changes
    // made through other archive paths, such as exclusion, deletion or policy.
    _sequenceProbe = _optedIn && supported
        ? Timer.periodic(const Duration(seconds: 2), (_) => wake())
        : null;
  }

  bool get _runnable =>
      !_closed && !_paused && _optedIn && supported && _canMaintain();

  void wake() {
    if (!_runnable) return;
    if (_maintenance != null) {
      _wakeRequested = true;
      return;
    }
    _maintenance = Future<void>(_maintain).whenComplete(() {
      _maintenance = null;
      if (_building) {
        _building = false;
        _onChanged();
      }
      if (_wakeRequested) {
        _wakeRequested = false;
        wake();
      }
    });
  }

  /// Foreground runs take their archive snapshot after outstanding index writes
  /// have drained. The builder yields after its current model call.
  Future<void> quiesce() async {
    try {
      await _batch;
    } on Object {
      // Maintenance owns interruption and error reporting.
    }
  }

  Future<void> waitForMaintenance() async {
    while (true) {
      final maintenance = _maintenance;
      if (maintenance == null) return;
      await maintenance;
    }
  }

  Future<void> _maintain() async {
    MemoryException? sourceRace;
    while (_runnable) {
      try {
        final sequence = await _store.sequence;
        if (!_runnable) return;
        if (sequence == _checkedSequence) {
          if (sourceRace != null) _reportIndexError(sourceRace);
          return;
        }
        sourceRace = null;
        _checkedSequence = sequence;
        if (_worker == null) {
          _opening = true;
          _onChanged();
          try {
            _worker = await _openWorker(_externalModels ?? models);
          } catch (_) {
            _message = _modelFailure;
            return;
          } finally {
            _opening = false;
            _onChanged();
          }
        }
        if (!_runnable) {
          _checkedSequence = null;
          return;
        }
        if (_message != null) {
          _message = null;
          _onChanged();
        }
        final batch = _batch = _maintainBatch(_worker!.encoder);
        try {
          if (!await batch) return;
        } finally {
          _batch = null;
        }
        _checkedSequence = null;
      } on _MaintenanceYield {
        _checkedSequence = null;
        return;
      } on MemoryException catch (error) {
        // Exact-revision/policy guards may reject a batch during an edit.
        // Only retry these races against a newer archive sequence.
        if (const {
          'source_unavailable',
          'policy_denied',
          'context_conflict',
          'index_incomplete',
        }.contains(error.code)) {
          sourceRace = error;
          await Future<void>.delayed(Duration.zero);
          continue;
        }
        _reportIndexError(error);
        return;
      } on DesktopEmbeddingFailure catch (error) {
        _message = error.message;
        return;
      } on Object {
        _message = 'Local indexing stopped. Check the model files, workspace permissions and available disk space.';
        return;
      } finally {
        if (_message != null) _onChanged();
      }
    }
  }

  void _reportIndexError(MemoryException error) {
    _message = switch (error.code) {
      'input_admission_exceeded' =>
        'A source exceeds the desktop indexing limit of $transcriptSizeLabel.',
      _ =>
        'Local indexing stopped (${error.code}). Saved progress is available on retry.',
    };
  }

  Future<bool> _maintainBatch(ChunkEmbeddingEncoder encoder) async {
    final previousActive = _active;
    final previousTarget = _target;
    await _refreshCoverage();
    if (previousActive?.observedSequence != _active?.observedSequence ||
        previousTarget?.generationId != _target?.generationId ||
        previousTarget?.indexedChunks != _target?.indexedChunks) {
      _onChanged();
    }
    _checkRunnable();
    final target = _target;
    if (target?.state == 'active' && target!.complete) return false;
    if (target == null) {
      _building = true;
      _onChanged();
      var id = _buildId;
      if (id != null) {
        try {
          await _store.embeddingCoverage(id);
          id = null;
        } on MemoryException catch (error) {
          if (error.code != 'index_unavailable') rethrow;
        }
      }
      id ??= 'desktop-e5-${_newId()}';
      await _save(enabled: true, buildId: id, externalModels: _externalModels);
      await _store.createEmbeddingGeneration(id, encoder.profile);
      return true;
    }
    _building = true;
    _onChanged();
    if (target.complete) {
      // Coverage and activation are verified together in the store transaction.
      await _store.activateEmbeddingGeneration(target.generationId);
      return true;
    }
    final after = await buildEmbeddingBatch(
      _store,
      target.generationId,
      _YieldingEncoder(encoder, _checkRunnable),
      limit: 1,
      chunkLimit: 8,
      tokenLimit: 4096,
      maxSourceBytes: maxTranscriptBytes,
      planningPreparationLimit: maxTranscriptBytes * 2,
      planningChunkLimit: maxTranscriptBytes,
    );
    if (!after.complete &&
        target.observedSequence == after.observedSequence &&
        target.indexedChunks == after.indexedChunks &&
        target.plannedSources == after.plannedSources &&
        target.indexed == after.indexed) {
      throw const DesktopEmbeddingFailure(
        'Local indexing could not make progress. Retry from saved progress.',
      );
    }
    return true;
  }

  void _checkRunnable() {
    if (!_runnable) throw const _MaintenanceYield();
  }

  /// A compatible, partially covered active index can serve current sources
  /// while the remainder stays discoverable through lexical retrieval.
  Future<HybridRetrievalCapability?> capability() async {
    final encoder = _worker?.encoder;
    if (encoder == null) return null;
    final active = await _store.activeEmbeddingCoverage();
    if (active == null ||
        active.indexed == 0 ||
        active.profileId != encoder.profile.id) {
      return null;
    }
    return HybridRetrievalCapability(
      encoder: encoder,
      generationId: active.generationId,
      locality: ModelLocality.sameMachine,
      maxQueryCharacters: 240,
    );
  }

  Future<void> close() async {
    _closed = true;
    _sequenceProbe?.cancel();
    await _maintenance;
    final worker = _worker;
    _worker = null;
    await worker?.close();
  }

  static const _modelFailure =
      'Could not open the pinned E5 bundle. Check the installed files, '
      'workspace permissions and CPU compatibility.';
}

final class DesktopEmbeddingFailure implements Exception {
  const DesktopEmbeddingFailure(this.message);
  final String message;
}

final class _MaintenanceYield implements Exception {
  const _MaintenanceYield();
}

/// Stop admission at the tokenizer/inference boundary, including during
/// planning of a large source. The store retains any writes already committed.
final class _YieldingEncoder implements ChunkEmbeddingEncoder {
  const _YieldingEncoder(this._encoder, this._check);
  final ChunkEmbeddingEncoder _encoder;
  final void Function() _check;

  @override
  EmbeddingProfile get profile => _encoder.profile;

  @override
  Future<PreparedEmbeddingInput> prepareDocument(String originalChunk) async {
    _check();
    final prepared = await _encoder.prepareDocument(originalChunk);
    _check();
    return prepared;
  }

  @override
  Future<ChunkEncoding> encodePreparedDocument(
    PreparedEmbeddingInput input,
  ) async {
    _check();
    final result = await _encoder.encodePreparedDocument(input);
    _check();
    return result;
  }

  @override
  Future<ProfileVector> encodeDocument(String text) async =>
      (await encodePreparedDocument(await prepareDocument(text))).vector;

  @override
  Future<ProfileVector> encodeQuery(String text) => _encoder.encodeQuery(text);
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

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

/// Opens [model] with the runtime installed under the given model root.
typedef DesktopEmbeddingOpener = Future<DesktopEmbeddingWorker> Function(
  Directory root,
  EmbeddingModelProfile model,
);

/// Maintains one workspace's local index when local embeddings are enabled. The same
/// profile catches up in place. A different profile builds in staging.
final class DesktopEmbeddings {
  DesktopEmbeddings(
    Directory workspace,
    this._store,
    this._newId,
    this._canMaintain,
    this._onChanged, {
    DesktopEmbeddingOpener? openWorker,
    Directory? bundledModels,
    EmbeddingModelStore? modelStore,
  }) : models = Directory(p.join(workspace.path, 'embedding-models')),
       modelStore =
           modelStore ??
           EmbeddingModelStore(
             Directory(p.join(workspace.path, 'embedding-models', 'downloads')),
           ),
       _settings = File(p.join(workspace.path, 'embeddings.json')),
       _bundledModels =
           bundledModels ??
           Directory(
             p.join(
               p.dirname(Platform.resolvedExecutable),
               'data',
               'embedding-models',
             ),
           ),
       _opener = openWorker;

  static const modelName = 'Multilingual E5 small (quantized CPU)';
  final Directory models;
  final Directory _bundledModels;
  final File _settings;
  final MemoryStore _store;
  final String Function() _newId;
  final bool Function() _canMaintain;
  final void Function() _onChanged;
  final DesktopEmbeddingOpener? _opener;

  /// Downloaded, non-bundled models. The bundled model lives beside the app.
  final EmbeddingModelStore modelStore;
  EmbeddingModelProfile _model = EmbeddingModels.e5Small;
  Set<String> _downloaded = const {};
  EmbeddingModelProfile? _downloading;
  ModelDownloadCancellation? _downloadCancel;
  (int, int)? _downloadProgress;
  String? _downloadError;
  bool _switching = false;
  Set<String> _partial = const {};
  Future<void>? _download;

  /// Select and delete run one at a time, and close waits for them.
  Future<void> _modelOps = Future<void>.value();
  DesktopEmbeddingWorker? _worker;
  Directory? _externalModels;
  Directory? _installedModels;
  bool _optedIn = false;
  String? _buildId;
  IndexCoverage? _target;
  IndexCoverage? _active;
  String? _activeModel;
  String? _message;
  bool _paused = false;
  bool _opening = false;
  bool _building = false;
  bool _closed = false;

  /// Set when close starts. New model operations are refused, but accepted
  /// ones still finish and save before [_closed] is set.
  bool _closing = false;
  int? _checkedSequence;
  Timer? _sequenceProbe;
  Future<void>? _maintenance;
  bool _wakeRequested = false;
  Future<bool>? _batch;
  Future<void>? _modelTest;
  Future<void>? _disabling;
  String? _modelTestResult;
  bool _modelTestFailed = false;

  Future<DesktopEmbeddingWorker> _open(Directory root) =>
      (_opener ?? _openNative)(root, _model);

  Future<DesktopEmbeddingWorker> _openNative(
    Directory root,
    EmbeddingModelProfile model,
  ) async {
    final encoder = await OnnxE5EmbeddingEncoder.open(
      root,
      model: model,
      modelDirectory: model.bundled ? null : modelStore.directoryFor(model),
    );
    return (encoder: encoder, close: encoder.dispose);
  }

  /// The selected embedding model. Saved with the index settings.
  EmbeddingModelProfile get model => _model;
  EmbeddingModelProfile? get downloading => _downloading;

  /// Bytes received and total for the running download.
  (int, int)? get downloadProgress => _downloadProgress;
  String? get downloadError => _downloadError;
  bool get switching => _switching;
  bool isDownloaded(EmbeddingModelProfile model) =>
      model.bundled || _downloaded.contains(model.id);

  /// An earlier download left files to resume or delete.
  bool hasPartial(EmbeddingModelProfile model) => _partial.contains(model.id);

  Future<void> refreshDownloads() async {
    final optional = EmbeddingModels.all.where((model) => !model.bundled);
    _downloaded = {
      for (final model in optional)
        if (await modelStore.isDownloaded(model)) model.id,
    };
    _partial = {
      for (final model in optional)
        if (await modelStore.hasPartial(model)) model.id,
    };
    _onChanged();
  }

  Future<void> _serialize(Future<void> Function() operation) {
    if (_closing) return Future<void>.value();
    final result = _modelOps.then((_) => operation());
    _modelOps = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Streams, verifies and installs [model]. A later call resumes it.
  Future<void> downloadModel(EmbeddingModelProfile model) {
    if (_closing || _downloading != null || isDownloaded(model)) {
      return Future<void>.value();
    }
    return _download = _runDownload(model).whenComplete(() {
      _download = null;
    });
  }

  Future<void> _runDownload(EmbeddingModelProfile model) async {
    final cancel = _downloadCancel = ModelDownloadCancellation();
    _downloading = model;
    _downloadProgress = (0, model.downloadBytes);
    _downloadError = null;
    _onChanged();
    try {
      await modelStore.download(
        model,
        cancellation: cancel,
        onProgress: (received, total) {
          final before = _downloadProgress;
          _downloadProgress = (received, total);
          // Repaint per percent, not per network chunk.
          if (before == null ||
              before.$1 * 100 ~/ total != received * 100 ~/ total) {
            _onChanged();
          }
        },
      );
    } on ModelDownloadCancelled {
      // Partial files stay staged so the next download resumes.
    } on ModelHashMismatch catch (error) {
      _downloadError = '${model.displayName}: $error Try the download again.';
    } catch (error) {
      _downloadError =
          'Could not download ${model.displayName}. Check the connection and '
          'free disk space, then try again. ${error.toString().split('\n').first}';
    } finally {
      _downloading = null;
      _downloadCancel = null;
      _downloadProgress = null;
      await refreshDownloads();
    }
  }

  void cancelDownload() => _downloadCancel?.cancel();

  /// Deletes a downloaded model and any partial download. The selected model
  /// stays installed.
  Future<void> deleteModel(EmbeddingModelProfile model) => _serialize(() async {
    if (model.bundled ||
        model.id == _model.id ||
        _downloading?.id == model.id) {
      return;
    }
    try {
      await modelStore.delete(model);
      _downloadError = null;
    } on FileSystemException catch (error) {
      _downloadError =
          'Could not delete ${model.displayName}. ${error.message}';
    }
    await refreshDownloads();
  });

  /// Switches the index to [model]. Vectors from different models are not
  /// comparable, so this builds a new index in staging. The previous index
  /// stays in place and keyword search keeps working until the new one is
  /// ready.
  Future<void> selectModel(EmbeddingModelProfile model) =>
      _serialize(() => _select(model));

  Future<void> _select(EmbeddingModelProfile model) async {
    if (model.id == _model.id) return;
    // Check the disk, not the cached list: a delete may have just run.
    if (!await modelStore.isDownloaded(model)) {
      await refreshDownloads();
      throw StateError('Download ${model.displayName} first.');
    }
    _switching = true;
    _onChanged();
    try {
      await _disabling;
      await _maintenance;
      await _modelTest;
      final worker = _worker;
      _worker = null;
      await worker?.close();
      if (_closed) return;
      // An unfinished build for the previous model would never be used.
      if (_buildId case final id? when id != _active?.generationId) {
        try {
          if ((await _store.embeddingCoverage(id)).state == 'staging') {
            await _store.cancelEmbeddingGeneration(id);
          }
        } on MemoryException catch (error) {
          if (error.code != 'index_unavailable') rethrow;
        }
      }
      _model = model;
      _message = null;
      _modelTestResult = null;
      _checkedSequence = null;
      await _save(
        enabled: _optedIn,
        buildId: _buildId,
        externalModels: _externalModels,
      );
      await _refreshCoverage();
    } on FileSystemException catch (error) {
      _message = 'Could not save the embedding model choice. ${error.message}';
    } finally {
      _switching = false;
      _onChanged();
      wake();
    }
  }

  bool get supported => DesktopX64E5Bundle.supported;

  String get installedPath => p.join(
    (_installedModels ?? _externalModels ?? models).path,
    DesktopX64E5Bundle.manifest.id,
  );
  String? get savedModelRoot => _externalModels?.path;
  bool get testing => _modelTest != null;
  String? get modelTestResult => _modelTestResult;
  bool get modelTestFailed => _modelTestFailed;
  bool get installed => _installedModels != null;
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
    if (!supported) return 'E5 requires Linux or Windows x64';
    if (_opening) return 'Verifying local E5';
    if (!_optedIn) {
      return _message == null
          ? 'Local embeddings off'
          : 'Local embeddings off · setup needs attention';
    }
    if (_message != null) {
      return serving
          ? 'Index needs attention · existing coverage available'
          : 'Local index needs attention · lexical retrieval';
    }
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
    return '${_model.bundled ? 'E5' : _model.displayName} hybrid retrieval · '
        '${coverage.indexed}/${coverage.eligible} sources indexed';
  }

  Future<void> restore() async {
    try {
      if (await _settings.exists()) {
        final data = jsonDecode(await _settings.readAsString());
        if (data is! Map<String, dynamic> || data['enabled'] is! bool) {
          throw const FormatException('Invalid embedding settings');
        }
        final root = data['modelRoot'] as String?;
        final buildId = data['buildId'] as String?;
        _externalModels = root == null ? null : Directory(root);
        _buildId = buildId;
        _optedIn = data['enabled'] as bool;
        _model = EmbeddingModels.byId(data['model'] as String?);
      }
    } on Object {
      _message = 'Could not read the saved local index state.';
    }
    try {
      if (supported && await _versionAt(_bundledModels).exists()) {
        // The former opt-out governed the removed manual feature. With a
        // packaged model, indexing is now a local archive maintenance task.
        // Prefer the verified bundle and persist the migration once.
        if (!_optedIn || _externalModels != null) {
          await _save(enabled: true, buildId: _buildId, externalModels: null);
          _message = null;
        }
      }
      await _refreshCoverage();
      await refreshDownloads();
    } on Object {
      _message = 'Could not read local index coverage. Reopen AGP and retry.';
    }
    _watchArchive();
    wake();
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
        'model': _model.id,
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
    if (supported) {
      final root = await _modelRoot(_externalModels);
      _installedModels = await _versionAt(root).exists() ? root : null;
    }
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

  static Directory _versionAt(Directory root) =>
      Directory(p.join(root.path, DesktopX64E5Bundle.manifest.id));

  Future<Directory> _modelRoot(Directory? externalModels) async {
    if (externalModels != null) return externalModels;
    if (await _versionAt(_bundledModels).exists()) return _bundledModels;
    return models;
  }

  Future<void> enable({Directory? cache, Directory? installedModels}) async {
    await _maintenance;
    _message = null;
    if (enabled) return;
    _opening = true;
    _onChanged();
    try {
      DesktopX64E5Bundle.requireSupportedPlatform();
      var externalModels = _externalModels;
      if (installedModels != null) {
        final selected = p.normalize(installedModels.absolute.path);
        externalModels = Directory(
          p.basename(selected) == DesktopX64E5Bundle.manifest.id
              ? p.dirname(selected)
              : selected,
        );
      } else if (cache != null) {
        await DesktopX64E5Bundle.installFromDirectory(models, cache);
        externalModels = null;
      }
      // This entry point is only called in response to explicit opt-in.
      final worker = await _open(await _modelRoot(externalModels));
      try {
        await _save(
          enabled: true,
          buildId: _buildId,
          externalModels: externalModels,
        );
      } on FileSystemException catch (error) {
        await worker.close();
        throw DesktopEmbeddingFailure(
          'Could not save the embedding preference. Check write access and '
          'free space in ${_settings.parent.path}. ${error.message}',
        );
      }
      _worker = worker;
      _paused = false;
      _checkedSequence = null;
      await _refreshCoverage();
      _watchArchive();
    } catch (error) {
      _message = _modelFailure(error, importing: cache != null);
    } finally {
      _opening = false;
      _onChanged();
      wake();
    }
  }

  Future<void> disable() {
    if (_closed) return Future<void>.value();
    return _disabling ??= _disable().whenComplete(() {
      _disabling = null;
    });
  }

  Future<void> _disable() async {
    await _maintenance;
    await _modelTest;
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
      _modelTestResult = null;
    } on Object {
      _message = 'Could not finish turning off local embeddings.';
    } finally {
      _onChanged();
    }
  }

  Future<void> testModel() async {
    final encoder = _worker?.encoder;
    if (_closed || _opening || testing || encoder == null) return;
    final test = _modelTest = _runModelTest(encoder);
    _onChanged();
    try {
      await test;
    } finally {
      _modelTest = null;
      _onChanged();
    }
  }

  Future<void> _runModelTest(ChunkEmbeddingEncoder encoder) async {
    _modelTestResult = null;
    _modelTestFailed = false;
    try {
      final vector = await encoder.encodeQuery('Local embedding test');
      final dimensions = encoder.profile.dimensions;
      if (vector.values.length != dimensions ||
          vector.values.any((value) => !value.isFinite) ||
          vector.values.every((value) => value == 0)) {
        throw const FormatException('Invalid test embedding');
      }
      _modelTestResult = 'Local model test passed · $dimensions dimensions';
    } catch (error) {
      _modelTestFailed = true;
      _modelTestResult = _modelFailure(error);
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
      !_closing &&
      !_paused &&
      !_switching &&
      _optedIn &&
      supported &&
      _canMaintain();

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
            _worker = await _open(await _modelRoot(_externalModels));
          } catch (error) {
            _message = _modelFailure(error);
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

  /// Semantic scoring for search, when the bundled model and a compatible
  /// index are ready. A partially built index still helps; keyword search
  /// covers everything regardless.
  Future<SemanticScores?> semanticScores() async {
    final encoder = _worker?.encoder;
    if (encoder == null) return null;
    final active = await _store.activeEmbeddingCoverage();
    if (active == null ||
        active.indexed == 0 ||
        active.profileId != encoder.profile.id) {
      return null;
    }
    return (String query) async {
      // A model switch closes this encoder. The answer that captured it then
      // continues with keyword results instead of failing.
      if (!identical(_worker?.encoder, encoder)) return null;
      // E5 queries are short; longer text adds nothing but latency.
      final text = query.length > 240 ? query.substring(0, 240) : query;
      final ProfileVector vector;
      try {
        vector = await encoder.encodeQuery(text);
      } on StateError {
        return null; // The queue closed while this search waited.
      }
      return _store.semanticChunkScores(vector);
    };
  }

  Future<void> close() async {
    _closing = true;
    _sequenceProbe?.cancel();
    _downloadCancel?.cancel();
    await _download;
    // An accepted model switch finishes and saves before shutdown continues.
    await _modelOps;
    _closed = true;
    await _disabling;
    await _maintenance;
    await _modelTest;
    final worker = _worker;
    _worker = null;
    await worker?.close();
  }

  static String _modelFailure(Object error, {bool importing = false}) {
    return switch (error) {
      DesktopEmbeddingFailure(:final message) => message,
      UnsupportedError() =>
        'The bundled E5 runtime requires Linux or Windows x64.',
      FileSystemException(:final message, :final path, :final osError) =>
        '$message${path == null ? '' : ': $path'}. '
            '${osError == null ? '' : '${osError.message}. '}'
            '${importing ? 'Check the offline cache files and workspace write access.' : 'Check that the drive is mounted and select the bundle folder or its parent.'}',
      FormatException(:final message) =>
        '$message. Select an intact copy of the pinned E5 bundle.',
      ArgumentError() || RemoteError() || StateError() =>
        'Could not run the native E5 model. Check that the model drive allows '
            'loading shared libraries and that the runtime supports this computer.\n'
            '${error.toString().split('\n').first}',
      _ =>
        'Could not set up local E5. Check the bundle path and try again.\n$error',
    };
  }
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

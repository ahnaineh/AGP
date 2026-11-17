import 'memory_store.dart';
import 'models.dart';

/// Host-owned context ledger. A run is deliberately conservative: any semantic
/// store mutation invalidates its snapshot, including unrelated new evidence.
/// Call [finish] immediately before releasing a result outside the host.
class MemoryRun {
  MemoryRun._(
    this._store,
    this.runId,
    this.maxCalls,
    this._sequence,
    this.policyVersion,
    this.readOnly,
  );

  final MemoryStore _store;
  final String runId;
  final int maxCalls;
  final int policyVersion;
  final bool readOnly;
  int _sequence;
  int _calls = 0;
  bool _busy = false;
  bool _cancelled = false;
  bool _terminal = false;
  final _sources = <String, SourceRead>{};
  final _pages = <String, int>{};
  final _pinned = <String, Set<int>>{};
  final _seenOriginals = <(String, int)>{};
  final _trace = <Map<String, Object?>>[];

  /// Metadata only; no content, query text, or exception messages are retained.
  List<Map<String, Object?>> get trace => List.unmodifiable(
    _trace.map((event) => Map<String, Object?>.unmodifiable(event)),
  );
  bool hasReadSource(SourceRef ref) =>
      _seenOriginals.contains((ref.sourceId, ref.revision));

  int get callsUsed => _calls;
  bool get isCancelled => _cancelled;

  static Future<MemoryRun> start(
    MemoryStore store, {
    required String runId,
    int maxCalls = 100,
    bool readOnly = false,
  }) async {
    if (runId.trim().isEmpty || maxCalls < 1) {
      throw ArgumentError('Nonempty run ID and positive budget required');
    }
    final initial = await store.observeRun(() async => null);
    return MemoryRun._(
      store,
      runId,
      maxCalls,
      initial.sequence,
      initial.policyVersion,
      readOnly,
    );
  }

  void cancel() {
    _cancelled = true;
  }

  Never _fail(String code) =>
      throw MemoryException(code: code, message: 'Memory run cannot proceed');

  void _check() {
    if (_cancelled) _fail('cancelled');
    if (_terminal) _fail('run_closed');
  }

  Future<T> _observe<T>(Future<T> Function() read) async =>
      (await _store.observeRun(
        read,
        expectedSequence: _sequence,
        expectedPolicy: policyVersion,
      )).value;

  Future<void> _guard() async {
    _check();
    await _observe(() async => null);
    _check();
  }

  Future<T> _call<T>(
    String kind,
    Future<T> Function() body, {
    bool committedResult = false,
  }) async {
    if (_busy) _fail('run_busy');
    _check();
    if (_calls >= maxCalls) {
      _terminal = true;
      _fail('budget_exhausted');
    }
    _busy = true;
    _calls++;
    try {
      await _guard();
      final result = await body();
      // A committed receipt is never hidden by cancellation or a later write.
      // Its atomic store commit is the release fence; finish still checks the
      // new snapshot before any subsequent externally visible result.
      if (!committedResult) await _guard();
      _trace.add({'operation': kind, 'status': 'ok', 'call': _calls});
      return result;
    } catch (error) {
      _terminal = true;
      _trace.add({
        'operation': kind,
        'status': 'error',
        'call': _calls,
        'code': error is MemoryException ? error.code : 'invalid_request',
      });
      rethrow;
    } finally {
      _busy = false;
    }
  }

  /// Nonterminal host fence before dispatching context to a model. Charged to
  /// this run's call budget without adding unrelated evidence to its ledger.
  Future<void> checkpoint() => _call('checkpoint', () async {});

  Future<SourceSnapshot?> readSource(String id, {int? revision}) => _call(
    'read_source',
    () => _observe(() async {
      final current = await _store.readSource(id);
      if (current == null) return null;
      _sources[id] = SourceRead(
        sourceId: id,
        revision: current.input.revision,
        generation: current.generation,
      );
      final result = revision == null
          ? current
          : await _store.readSource(id, revision: revision);
      if (result != null) {
        _seenOriginals.add((id, result.input.revision));
      }
      return result;
    }),
  );

  /// Fenced serving identity for explicit host query encoding. No inference.
  Future<IndexCoverage?> activeEmbeddingCoverage() => _call(
    'embedding_coverage',
    () => _observe(_store.activeEmbeddingCoverage),
  );

  Future<List<SourceSnapshot>> findSources(String text, {int limit = 20}) =>
      _call(
        'find_sources',
        () => _observe(() async {
          final results = await _store.findSources(text, limit: limit);
          for (final source in results) {
            _sources[source.input.sourceId] = SourceRead(
              sourceId: source.input.sourceId,
              revision: source.input.revision,
              generation: source.generation,
            );
            _seenOriginals.add((source.input.sourceId, source.input.revision));
          }
          return List<SourceSnapshot>.unmodifiable(results);
        }),
      );

  /// Shares the source ledger, budget and release fences with literal lookup.
  Future<RetrievalResult> retrieve(
    String query, {
    RetrievalMode mode = RetrievalMode.hybrid,
    ProfileVector? queryVector,
    Set<String>? meetingIds,
    DateTime? recordedFrom,
    DateTime? recordedBefore,
    int limit = 20,
  }) => _call(
    'retrieve',
    () => _observe(() async {
      final result = await _store.retrieve(
        query,
        mode: mode,
        queryVector: queryVector,
        meetingIds: meetingIds,
        recordedFrom: recordedFrom,
        recordedBefore: recordedBefore,
        limit: limit,
      );
      for (final hit in result.hits) {
        final source = hit.source;
        _sources[source.input.sourceId] = SourceRead(
          sourceId: source.input.sourceId,
          revision: source.input.revision,
          generation: source.generation,
        );
        _seenOriginals.add((source.input.sourceId, source.input.revision));
      }
      return result;
    }),
  );

  Future<List<PageSnapshot>> findPages(String text, {int limit = 20}) => _call(
    'find_pages',
    () => _observe(() async {
      final pages = await _store.findPages(text, limit: limit);
      for (final page in pages) {
        _pages[page.pageId] = page.revision;
        for (final read in await _store.pageReadSet(
          page.pageId,
          revision: page.revision,
        )) {
          _sources[read.sourceId] = read;
        }
      }
      return pages;
    }),
  );

  Future<PageSnapshot?> readPage(String id, {int? revision}) => _call(
    'read_page',
    () => _observe(() async {
      final current = await _store.readPage(id);
      // Only a current read observes a write target. A pinned historical
      // read cannot authorize overwriting a current page never supplied.
      if (revision == null) _pages[id] = current?.revision ?? 0;
      final result = revision == null
          ? current
          : await _store.readPage(id, revision: revision);
      if (result?.page != null) {
        if (revision != null) {
          (_pinned[id] ??= {}).add(result!.revision);
        }
        for (final read in await _store.pageReadSet(
          id,
          revision: result!.revision,
        )) {
          _sources[read.sourceId] = read;
        }
      }
      return result;
    }),
  );

  /// Proposals cannot supply their own optimistic versions or provenance.
  /// Citations require the exact primary revision to have been read, even if
  /// page context has already supplied its transitive dependency fence.
  Future<CommitReceipt> commit({
    required String operationId,
    required List<PageDraft> pages,
  }) => _call('commit', () async {
    if (readOnly) _fail('policy_denied');
    for (final page in pages) {
      if (!_pages.containsKey(page.id)) _fail('unobserved_page');
      for (final block in page.blocks) {
        for (final ref in block.evidence) {
          if (!_seenOriginals.contains((ref.sourceId, ref.revision))) {
            _fail('unobserved_evidence');
          }
        }
      }
    }
    final receipt = await _store.commit(
      ChangeSet(
        operationId: operationId,
        runId: runId,
        expectedPageRevisions: _pages,
        sourceReads: _sources.values.toList(),
        pinnedPageRevisions: {
          for (final entry in _pinned.entries) entry.key: entry.value.toList(),
        },
        pages: pages,
        policyVersion: policyVersion,
        expectedSequence: _sequence,
        observedSourceRefs: [
          for (final ref in _seenOriginals)
            SourceRef(sourceId: ref.$1, revision: ref.$2, historical: true),
        ],
      ),
    );
    _sequence = receipt.sequence;
    for (final entry in receipt.changedRevisions.entries) {
      _pages[entry.key] = entry.value;
    }
    return receipt;
  }, committedResult: true);

  Future<void> finish() => _call('finish', () async {
    await _guard();
  }).then((_) => _terminal = true);
}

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
    this._lease,
  );

  final MemoryStore _store;
  final String runId;
  final int? maxCalls;
  final int policyVersion;
  final bool readOnly;
  final JobLease? _lease;
  MeetingManifest? _manifest;
  bool _leaseCompleted = false;
  int _sequence;
  int _calls = 0;
  bool _busy = false;
  bool _cancelled = false;
  bool _terminal = false;
  final _sources = <String, SourceRead>{};
  final _pages = <String, int>{};
  final _prosePages = <String>{};
  final _pinned = <String, Set<int>>{};
  final _seenOriginals = <(String, int)>{};
  final _seenPassages = <(String, int), Set<(int, int)>>{};
  final _trace = <Map<String, Object?>>[];

  /// Metadata only; no content, query text, or exception messages are retained.
  List<Map<String, Object?>> get trace => List.unmodifiable(
    _trace.map((event) => Map<String, Object?>.unmodifiable(event)),
  );
  bool hasReadSource(SourceRef ref) =>
      _seenOriginals.contains((ref.sourceId, ref.revision));

  bool hasPassageEvidence(SourceRef ref) =>
      _seenPassages.containsKey((ref.sourceId, ref.revision));

  int get callsUsed => _calls;
  bool get isCancelled => _cancelled;

  static Future<MemoryRun> start(
    MemoryStore store, {
    required String runId,
    int? maxCalls = 100,
    bool readOnly = false,
    JobLease? lease,
  }) async {
    if (runId.trim().isEmpty || (maxCalls != null && maxCalls < 1)) {
      throw ArgumentError('Nonempty run ID and positive budget required');
    }
    final initial = await store.observeRun(() async => null, lease: lease);
    return MemoryRun._(
      store,
      runId,
      maxCalls,
      initial.sequence,
      initial.policyVersion,
      readOnly,
      lease,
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
        lease: _leaseCompleted ? null : _lease,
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
    if (maxCalls case final int cap when _calls >= cap) {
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

  Future<SourceSnapshot?> readSource(
    String id, {
    int? revision,
    bool recordEvidence = true,
  }) => _call(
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
      if (result != null && recordEvidence) {
        _seenOriginals.add((id, result.input.revision));
      }
      return result;
    }),
  );

  /// With [outsideMeeting], sample distinct other eligible meetings that
  /// name the query's complete subject phrase or an explicit
  /// [outsideMeetingAliases] phrase, newest recordings first.
  Future<PassageSearchResult> searchPassages(
    String query, {
    int limit = 3,
    String? meetingId,
    bool includeNotebook = true,
    String? decisionTopic,
    String? rankingIntent,
    SourcePassage? outside,
    SourcePassage? after,
    SourcePassage? outsideMeeting,
    List<String> outsideMeetingAliases = const [],
  }) =>
      _call('search_passages', () {
        if (!readOnly) _fail('policy_denied');
        if (outside != null) _requireObservedPassage(outside);
        if (after != null) _requireObservedPassage(after);
        if (outsideMeeting != null) {
          _requireObservedPassage(outsideMeeting);
          if (outsideMeeting.meetingId == null) _fail('invalid_request');
        }
        return _observe(
          () => _store.searchPassages(
            query,
            limit: limit,
            meetingId: meetingId,
            includeNotebook: outsideMeeting == null && includeNotebook,
            outsideMeetingId: outsideMeeting?.meetingId,
            outsideMeetingAliases: outsideMeetingAliases,
            decisionTopic: decisionTopic,
            rankingIntent: rankingIntent,
            outside: outside,
            after: after,
          ),
        );
      }).then((result) {
        for (final hit in result.hits) {
          _observePassage(hit);
        }
        return result;
      });

  Future<SourcePassage?> openRankedPassage(
    String id,
    int offset, {
    int? chunkEnd,
    String? query,
    String? literal,
  }) => _call('open_ranked_passage', () async {
    if (!readOnly) _fail('policy_denied');
    final lead = _sources[id];
    if (lead == null) _fail('unobserved_passage');
    final passage = await _observe(
      () => _store.openRankedPassage(
        lead,
        offset,
        chunkEnd: chunkEnd,
        query: query,
        literal: literal,
      ),
    );
    if (passage != null) _observePassage(passage);
    return passage;
  });

  /// Open a stored citation selected by the host from delivered notebook
  /// context. This is the first point at which it can become evidence.
  Future<SourcePassage?> openCitedPassage(
    SourceRef ref, {
    bool withContext = false,
  }) => _call('open_cited_passage', () async {
    if (!readOnly) _fail('policy_denied');
    final passage = await _observe(
      () => _store.readCitedPassage(ref, withContext: withContext),
    );
    if (passage != null) _observePassage(passage);
    return passage;
  });

  /// Reopen a bounded checkpoint outcome in one fenced operation, recording
  /// evidence only after all source generations have been verified.
  Future<List<SourcePassage>?> reopenInvestigationPassages(
    List<({SourceRef ref, int generation})> checked,
  ) => _call('reopen_investigation_passages', () async {
    if (!readOnly || checked.length > 20) _fail('invalid_request');
    final passages = await _observe(() async {
      final found = <SourcePassage>[];
      for (final entry in checked) {
        final passage = await _store.readCitedPassage(entry.ref);
        if (passage == null || passage.generation != entry.generation) {
          return null;
        }
        found.add(passage);
      }
      return found;
    });
    if (passages != null) {
      for (final passage in passages) {
        _observePassage(passage);
      }
    }
    return passages;
  });

  Future<({List<NotebookPageHit> hits, bool scanLimited})> searchNotebook(
    String query, {
    int limit = 5,
  }) => _call('search_notebook', () {
    if (!readOnly) _fail('policy_denied');
    return _observe(() => _store.searchNotebook(query, limit: limit));
  });

  Future<NotebookStartup> notebookStartup(
    String query, {
    String? openingQuery,
  }) => _call('notebook_startup', () {
    if (!readOnly) _fail('policy_denied');
    return _observe(
      () => _store.notebookStartup(
        query,
        orientation: false,
        openingQuery: openingQuery,
      ),
    );
  });

  Future<PageSnapshot?> readNotebookPage(String id, {int? revision}) =>
      _call('read_notebook_page', () {
        if (!readOnly) _fail('policy_denied');
        return _observe(() => _store.readNotebookPage(id, revision: revision));
      });

  Future<SourcePassage?> expandPassage(
    SourcePassage anchor, {
    PassageDirection direction = PassageDirection.around,
  }) =>
      _call('expand_passage', () {
        if (!readOnly) _fail('policy_denied');
        _requireObservedPassage(anchor);
        return _observe(
          () => _store.expandPassage(anchor, direction: direction),
        );
      }).then((passage) {
        if (passage != null) _observePassage(passage);
        return passage;
      });

  void _requireObservedPassage(SourcePassage anchor) {
    final key = (anchor.source.sourceId, anchor.source.revision);
    if (!(_seenPassages[key]?.contains((anchor.start, anchor.end)) ?? false)) {
      _fail('unobserved_passage');
    }
  }

  void _observePassage(SourcePassage passage) {
    final key = (passage.source.sourceId, passage.source.revision);
    (_seenPassages[key] ??= {}).add((passage.start, passage.end));
  }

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
    bool boundedPassages = false,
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
        boundedPassages: boundedPassages,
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
        _prosePages.add(page.pageId);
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
        if (revision == null) _prosePages.add(id);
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

  /// Fence the meeting account even when rebuilding from current originals.
  /// Only prior prose supplied to the executor contributes its dependencies.
  Future<PageDraft?> readSynthesisAccount({required bool usePriorPage}) =>
      _call(
        'read_synthesis_account',
        () => _observe(() async {
          final manifest = _manifest;
          if (manifest == null) _fail('invalid_request');
          final id = 'meeting-account:${manifest.meetingId}';
          final (revision, prior) = await _store.readSynthesisAccount(id);
          _pages[id] = revision;
          if (usePriorPage && prior != null) {
            _prosePages.add(id);
            for (final read in await _store.pageReadSet(
              id,
              revision: revision,
            )) {
              _sources[read.sourceId] = read;
            }
          }
          return prior;
        }),
      );

  /// Proposals cannot supply their own optimistic versions or provenance.
  /// Citations require the exact primary revision to have been read, even if
  /// page context has already supplied its transitive dependency fence.
  Future<CommitReceipt> commit({
    required String operationId,
    required List<PageDraft> pages,
    void Function()? checkPublication,
  }) => _call('commit', () async {
    if (readOnly) _fail('policy_denied');
    if (_leaseCompleted) _fail('run_closed');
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
        lease: _lease,
        observedSourceRefs: [
          for (final ref in _seenOriginals)
            SourceRef(sourceId: ref.$1, revision: ref.$2, historical: true),
        ],
      ),
      synthesisManifest: _manifest,
      synthesisAccountHeadOnly:
          _manifest != null &&
          !_prosePages.contains('meeting-account:${_manifest!.meetingId}'),
      beforePublish: _manifest == null
          ? null
          : () {
              _check();
              checkPublication?.call();
            },
    );
    _leaseCompleted = _lease != null;
    _sequence = receipt.sequence;
    for (final entry in receipt.changedRevisions.entries) {
      _pages[entry.key] = entry.value;
    }
    return receipt;
  }, committedResult: true);

  /// Exact bounded current meeting enumeration, never ranked retrieval.
  Future<MeetingManifest> readMeetingManifest({
    int maxSources = 100,
    int maxBytes = 64000,
  }) => _call(
    'meeting_manifest',
    () => _observe(() async {
      final lease = _lease;
      if (lease == null) _fail('lease_conflict');
      final manifest = await _store.meetingManifest(
        lease,
        maxSources: maxSources,
        maxBytes: maxBytes,
      );
      for (final source in manifest.sources) {
        _sources[source.input.sourceId] = SourceRead(
          sourceId: source.input.sourceId,
          revision: source.input.revision,
          generation: source.generation,
        );
        _seenOriginals.add((source.input.sourceId, source.input.revision));
      }
      _manifest = manifest;
      return manifest;
    }),
  );

  Future<void> finish() => _call('finish', () async {
    await _guard();
  }).then((_) => _terminal = true);
}

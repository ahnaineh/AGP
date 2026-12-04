import 'chunk_search_models.dart';
import 'memory_store.dart';
import 'models.dart';

/// Read-only evidence ledger for one answer.
///
/// It records which source revisions reached the model, so citations can be
/// checked against what was actually shown. Unrelated store activity (a live
/// transcript arriving, an index build, background notes) never invalidates
/// it; a policy change, cancellation, or withdrawal of a source it already
/// delivered stops it. A failed call is
/// reported to the caller and the run continues.
class AnswerRun {
  AnswerRun._(this.store, this.runId, this.policyVersion);

  static Future<AnswerRun> start(
    MemoryStore store, {
    required String runId,
  }) async {
    if (runId.trim().isEmpty) throw ArgumentError('Run ID required');
    return AnswerRun._(store, runId, await store.policyVersion);
  }

  final MemoryStore store;
  final String runId;
  final int policyVersion;
  bool _cancelled = false, _released = false;
  final _lateRetention = <String>{};

  Set<String> get lateRetentionMeetings => Set.unmodifiable(_lateRetention);

  void allowLateRetentionCitation(String meetingId) =>
      _lateRetention.add(meetingId);
  final _delivered = <(String, int), SourceRef>{};
  final _spans = <(String, int, int?, int?)>{};
  // Older revisions the model asked for by number. A later correction cannot
  // make them stale, so they are delivered as historical.
  final _requestedHistory = <(String, int)>{};

  List<SourceRef> get deliveredRevisions =>
      List.unmodifiable(_delivered.values);

  bool showedPassage(SourceRef ref) =>
      ref.startUtf16 != null &&
      _spans.contains((
        ref.sourceId,
        ref.revision,
        ref.startUtf16,
        ref.endUtf16,
      ));
  final _trace = <Map<String, Object?>>[];

  bool get isCancelled => _cancelled;

  /// Adds a host event to [trace]. [details] must be metadata only.
  void note(String operation, Map<String, Object?> details) =>
      _trace.add({'operation': operation, ...details});

  /// Metadata only; no content or query text.
  List<Map<String, Object?>> get trace => List.unmodifiable(_trace);

  /// Whether this exact source revision's text reached the model.
  bool delivered(SourceRef ref) =>
      _delivered.containsKey((ref.sourceId, ref.revision));

  void cancel() => _cancelled = true;

  /// Gate before sending context to a model. Text already shown to the model
  /// stays in its context, so a source deleted or excluded since then stops
  /// the run before that text is sent again, as does one whose stored
  /// revision no longer reads back. Corrections do not: the earlier
  /// revision remains readable as history.
  Future<void> checkpoint({bool requireCurrent = false}) =>
      _checkpoint(requireCurrent: requireCurrent);

  Future<void> _checkpoint({
    bool requireCurrent = false,
    bool releasing = false,
  }) async {
    if (_cancelled) _fail('cancelled');
    if (_released) _fail('run_closed');
    if (await store.policyVersion != policyVersion) {
      _cancelled = true;
      _fail('policy_denied');
    }
    if (_delivered.isNotEmpty) {
      final report = await store.checkCitations(
        deliveredRevisions,
        allowRetentionTombstones: releasing ? _lateRetention : const {},
      );

      if (requireCurrent && report.superseded.isNotEmpty) {
        _fail('context_conflict');
      }
      if (report.withdrawn.isNotEmpty) {
        _cancelled = true;
        _fail('evidence_withdrawn');
      }
      // Delivered text that no longer reads back as its stored revision
      // cannot be shown again either.
      if (report.unavailable.isNotEmpty) {
        _cancelled = true;
        _fail('evidence_unavailable');
      }
    }
  }

  Never _fail(String code) =>
      throw MemoryException(code: code, message: 'Answer run cannot proceed');

  Future<T> _call<T>(String kind, Future<T> Function() body) async {
    await checkpoint();
    try {
      final result = await body();
      _trace.add({'operation': kind, 'status': 'ok'});
      return result;
    } catch (error) {
      _trace.add({
        'operation': kind,
        'status': 'error',
        'code': error is MemoryException ? error.code : 'invalid_request',
      });
      rethrow;
    }
  }

  /// With [recordDelivered] false the caller records, via [recordShown],
  /// only the passages it actually passes on (for example after trimming
  /// a response to fit a budget).
  Future<ChunkSearchResult> search(
    ChunkSearchRequest request, {
    bool recordDelivered = true,
  }) => _call('search', () async {
    final result = await store.searchChunks(request);
    if (recordDelivered) recordShown(result.passages.map((p) => p.ref));
    return result;
  });

  /// Records source revisions whose text reached the model.
  void recordShown(Iterable<SourceRef> refs) {
    for (final ref in refs) {
      _delivered[(ref.sourceId, ref.revision)] = SourceRef(
        sourceId: ref.sourceId,
        revision: ref.revision,
        historical: _requestedHistory.contains((ref.sourceId, ref.revision)),
      );
      if (ref.startUtf16 != null) {
        _spans.add((ref.sourceId, ref.revision, ref.startUtf16, ref.endUtf16));
      }
    }
  }

  Future<List<MeetingSummary>> meetings({
    String? meetingId,
    DateTime? startedFrom,
    DateTime? startedBefore,
    int limit = 50,
  }) => _call(
    'meetings',
    () => store.meetingSummaries(
      meetingId: meetingId,
      startedFrom: startedFrom,
      startedBefore: startedBefore,
      limit: limit,
    ),
  );

  Future<SourceWindow?> readSource(
    String id, {
    int? revision,
    int? aroundChunk,
    int radius = 1,
    int? offsetFromMs,
    int? offsetToMs,
    int maxChars = 6000,
    bool recordDelivered = true,
  }) => _call('read_source', () async {
    final window = await store.readSourceWindow(
      id,
      revision: revision,
      aroundChunk: aroundChunk,
      radius: radius,
      offsetFromMs: offsetFromMs,
      offsetToMs: offsetToMs,
      maxChars: maxChars,
    );
    // Text already shown as current stays current: its correction still
    // conflicts.
    if (window != null &&
        revision != null &&
        !_delivered.containsKey((id, window.ref.revision))) {
      final head = await store.readSource(id);
      if (head != null && head.input.revision != window.ref.revision) {
        _requestedHistory.add((id, window.ref.revision));
      }
    }
    if (window != null && recordDelivered) recordShown([window.ref]);
    return window;
  });

  Future<void> _pageDependencies(
    String id,
    int revision,
    void Function(Iterable<SourceRef>) collect,
  ) async {
    collect(await store.pageDependencies(id, revision: revision));
  }

  Future<List<NotebookPageHit>> findNotes(
    String query, {
    int limit = 5,
    void Function(Iterable<SourceRef>)? collect,
  }) => _call('find_notes', () async {
    final hits = (await store.searchNotebook(
      query,
      limit: limit,
      supportedOnly: true,
    )).hits;
    for (final hit in hits) {
      await _pageDependencies(hit.pageId, hit.revision, collect ?? recordShown);
    }
    return hits;
  });

  Future<PageSnapshot?> readNotesPage(
    String id, {
    void Function(Iterable<SourceRef>)? collect,
  }) => _call('read_notes_page', () async {
    final page = await store.readNotebookPage(id);
    if (page?.page == null || page!.health != EvidenceHealth.supported) {
      return null;
    }
    await _pageDependencies(id, page.revision, collect ?? recordShown);
    return page;
  });

  /// Final gate before an answer leaves the host. Closes the run.
  Future<ReleaseReport> release(List<SourceRef> citations) async {
    await _checkpoint(releasing: true);
    _released = true;
    if (!citations.every(showedPassage)) _fail('unshown_citation');
    final report = await store.checkCitations(
      citations,
      allowRetentionTombstones: _lateRetention,
    );
    _trace.add({
      'operation': 'release',
      'citations': citations.length,
      'superseded': report.superseded.length,
      'withdrawn': report.withdrawn.length,
      'unavailable': report.unavailable.length,
    });
    return report;
  }
}

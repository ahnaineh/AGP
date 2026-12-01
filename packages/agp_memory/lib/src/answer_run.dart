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
  final _delivered = <(String, int)>{};
  final _trace = <Map<String, Object?>>[];

  bool get isCancelled => _cancelled;

  /// Metadata only; no content or query text.
  List<Map<String, Object?>> get trace => List.unmodifiable(_trace);

  /// Whether this exact source revision's text reached the model.
  bool delivered(SourceRef ref) =>
      _delivered.contains((ref.sourceId, ref.revision));

  void cancel() => _cancelled = true;

  /// Gate before sending context to a model. Text already shown to the model
  /// stays in its context, so a source deleted or excluded since then stops
  /// the run before that text is sent again. Corrections do not: the earlier
  /// revision remains readable as history.
  Future<void> checkpoint() async {
    if (_cancelled) _fail('cancelled');
    if (_released) _fail('run_closed');
    if (await store.policyVersion != policyVersion) {
      _cancelled = true;
      _fail('policy_denied');
    }
    if (_delivered.isNotEmpty) {
      final report = await store.checkCitations([
        for (final (id, revision) in _delivered)
          SourceRef(sourceId: id, revision: revision, historical: true),
      ]);
      if (report.withdrawn.isNotEmpty) {
        _cancelled = true;
        _fail('evidence_withdrawn');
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
      _delivered.add((ref.sourceId, ref.revision));
    }
  }

  Future<List<MeetingSummary>> meetings({
    DateTime? startedFrom,
    DateTime? startedBefore,
    int limit = 50,
  }) => _call(
    'meetings',
    () => store.meetingSummaries(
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
    if (window != null) _delivered.add((id, window.ref.revision));
    return window;
  });

  Future<List<NotebookPageHit>> findNotes(String query, {int limit = 5}) =>
      _call(
        'find_notes',
        () async => (await store.searchNotebook(query, limit: limit)).hits,
      );

  /// A summary carries content from its source transcripts, so those sources
  /// are recorded as delivered and rechecked like any other.
  Future<PageSnapshot?> readNotesPage(String id) =>
      _call('read_notes_page', () async {
        final page = await store.readNotebookPage(id);
        if (page?.page != null) {
          for (final read in await store.pageReadSet(
            id,
            revision: page!.revision,
          )) {
            _delivered.add((read.sourceId, read.revision));
          }
        }
        return page;
      });

  /// Final gate before an answer leaves the host. Closes the run.
  Future<ReleaseReport> release(List<SourceRef> citations) async {
    await checkpoint();
    _released = true;
    final report = await store.checkCitations(citations);
    _trace.add({
      'operation': 'release',
      'citations': citations.length,
      'superseded': report.superseded.length,
      'withdrawn': report.withdrawn.length,
    });
    return report;
  }
}

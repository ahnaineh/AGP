import 'models.dart';

/// relevance: best match first. newest/oldest: the best candidates re-ordered
/// by when they were said (for "latest"/"originally" questions).
enum SearchOrder { relevance, newest, oldest }

/// Another wording of a search query, such as a translation, with its own
/// optional semantic scores. Searched with the request's filters.
class QueryVariant {
  QueryVariant(this.query, {Map<(String, int, int), double>? vectorScores})
    : vectorScores = vectorScores == null
          ? null
          : Map.unmodifiable(vectorScores);
  final String query;
  final Map<(String, int, int), double>? vectorScores;
}

class ChunkSearchRequest {
  ChunkSearchRequest({
    this.query = '',
    this.exact = false,
    this.includeLexical = true,
    Set<String>? meetingIds,
    Set<String>? speakers,
    Set<SourceKind>? kinds,
    this.recordedFrom,
    this.recordedBefore,
    this.offsetFromMs,
    this.offsetToMs,
    this.order = SearchOrder.relevance,
    this.limit = 8,
    this.candidateLimit = 100,
    Map<(String, int, int), double>? vectorScores,
    List<QueryVariant> alternatives = const [],
  }) : alternatives = List.unmodifiable(alternatives),
       meetingIds = meetingIds == null ? null : Set.unmodifiable(meetingIds),
       speakers = speakers == null ? null : Set.unmodifiable(speakers),
       kinds = kinds == null ? null : Set.unmodifiable(kinds),
       vectorScores = vectorScores == null
           ? null
           : Map.unmodifiable(vectorScores) {
    if (limit < 1 || limit > 50 || candidateLimit < limit) {
      throw ArgumentError('limit must be 1..50 and <= candidateLimit');
    }
    if (query.trim().isEmpty && order == SearchOrder.relevance) {
      throw ArgumentError('A query is required unless browsing by time');
    }
  }
  final String query;

  /// Match the whole query as a phrase (names, identifiers, quotes).
  final bool exact;

  /// Whether to include keyword matches alongside any vector scores.
  final bool includeLexical;
  final Set<String>? meetingIds, speakers;
  final Set<SourceKind>? kinds;
  final DateTime? recordedFrom, recordedBefore;

  /// Position inside a meeting, in milliseconds from its start.
  final int? offsetFromMs, offsetToMs;
  final SearchOrder order;
  final int limit, candidateLimit;

  /// Optional semantic scores keyed by `(source id, revision, chunk index)`,
  /// from an embedding index. Fused with BM25 by reciprocal rank.
  final Map<(String, int, int), double>? vectorScores;

  /// Extra wordings of [query] (for example translations into the archive's
  /// languages). Each is searched like the query itself and fused with it.
  final List<QueryVariant> alternatives;

  /// The query and its alternatives, original first.
  List<QueryVariant> get variants => [
    QueryVariant(query, vectorScores: vectorScores),
    ...alternatives,
  ];
  bool get browsing => query.trim().isEmpty;
}

/// A ranked chunk of a current source revision. [ref] is an exact span
/// citation (UTF-16 offsets into the source content).
class ChunkPassage {
  ChunkPassage({
    required this.ref,
    required this.chunkIndex,
    required this.chunkCount,
    required this.text,
    required this.speakers,
    String? displayText,
    required this.kind,
    required this.spokenAt,
    required this.score,
    required this.matchedBy,
    this.meetingId,
    this.meetingTitle,
    this.offsetStartMs,
    this.offsetEndMs,
  }) : displayText = displayText ?? text;
  final SourceRef ref;
  final int chunkIndex, chunkCount;
  final String text, displayText;
  final List<String> speakers;
  final SourceKind kind;
  final DateTime spokenAt;
  final double score;
  final Set<String> matchedBy;
  final String? meetingId, meetingTitle;
  final int? offsetStartMs, offsetEndMs;
}

class ChunkSearchResult {
  ChunkSearchResult(List<ChunkPassage> passages, {required this.semantic})
    : passages = List.unmodifiable(passages);
  final List<ChunkPassage> passages;

  /// Whether semantic scores took part in ranking.
  final bool semantic;
}

class MeetingSummary {
  MeetingSummary({
    required this.meeting,
    required this.sourceCount,
    required List<String> speakers,
    this.durationMs,
  }) : speakers = List.unmodifiable(speakers);
  final Meeting meeting;
  final int sourceCount;
  final List<String> speakers;
  final int? durationMs;
}

/// A contiguous excerpt of one source revision.
class SourceWindow {
  SourceWindow({
    required this.ref,
    required this.input,
    required this.fromChunk,
    required this.toChunk,
    required this.chunkCount,
    required this.text,
    required this.truncated,
    this.offsetStartMs,
    this.offsetEndMs,
  });
  final SourceRef ref;
  final SourceInput input;
  final int fromChunk, toChunk, chunkCount;
  final String text;
  final bool truncated;
  final int? offsetStartMs, offsetEndMs;
}

/// Citations re-checked against current state just before release.
class ReleaseReport {
  ReleaseReport({
    required List<SourceRef> current,
    required List<SourceRef> superseded,
    required List<SourceRef> withdrawn,
    List<SourceRef> unavailable = const [],
    List<SourceRef> retained = const [],
  }) : current = List.unmodifiable(current),
       superseded = List.unmodifiable(superseded),
       withdrawn = List.unmodifiable(withdrawn),
       unavailable = List.unmodifiable(unavailable),
       retained = List.unmodifiable(retained);

  /// Active at the cited revision, or explicitly historical.
  final List<SourceRef> current;

  /// A correction exists; the citation is now historical.
  final List<SourceRef> superseded;

  /// Excluded or deleted: anything derived from these must not be released.
  final List<SourceRef> withdrawn;

  /// Stored, but this build cannot read the revision (for example one the
  /// derived-index rebuild skipped). Never shown, so never released.
  final List<SourceRef> unavailable;

  /// Citation markers only. No matching source body is available.
  final List<SourceRef> retained;
}

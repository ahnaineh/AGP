part of 'memory_store.dart';

typedef MeetingOverviewMeeting = ({
  String id,
  String title,
  DateTime startedAt,
  List<SourcePassage> passages,
  bool partial,
  int accountPassages,
});

/// One bounded page of meetings with active originals.
class MeetingOverviewSample {
  MeetingOverviewSample._(
    this.eligibleMeetings,
    List<MeetingOverviewMeeting> meetings,
  ) : meetings = List.unmodifiable(meetings);

  final int eligibleMeetings;
  final List<MeetingOverviewMeeting> meetings;
}

const _overviewSourceLimit = 2;
const _overviewPassageWidth = 260;

extension MeetingOverviewSearch on MemoryStore {
  /// Resolves a selection of exact titles. Every title must name one distinct
  /// meeting. Titles alone never authorize sampling the rest of the archive.
  Future<Set<String>?> resolveOverviewMeetingIds(
    List<String> titles,
  ) => _db.transaction(() async {
    final ids = <String>{};
    for (final title in titles) {
      final rows = await _rows(
        "SELECT id FROM meeting_records "
        "WHERE json_extract(payload, '\$.title') = ? COLLATE NOCASE LIMIT 2",
        [title],
      );
      if (rows.length != 1 || !ids.add(rows.single.read<String>('id'))) {
        return null;
      }
    }
    return ids;
  });

  /// The caller fences all pages to one archive sequence and policy version.
  /// Account prose stays local. Only reopened, same-meeting originals leave
  /// this method as evidence.
  Future<MeetingOverviewSample> archiveOverviewBatch(
    int offset, {
    Set<String>? meetingIds,
  }) => _db.transaction(() async {
    final filter = meetingIds == null
        ? ''
        : 'WHERE m.id IN (${List.filled(meetingIds.length, '?').join(',')})';
    final meetings = await _rows(
      """
WITH eligible AS (
  SELECT DISTINCT meeting_id FROM source_heads
  WHERE state = 'active' AND meeting_id IS NOT NULL
)
SELECT m.id, substr(json_extract(m.payload, '\$.title'), 1, 120) AS title,
       json_extract(m.payload, '\$.started_at') AS started_at,
       count(*) OVER () AS total
FROM eligible e JOIN meeting_records m ON m.id = e.meeting_id
$filter
ORDER BY julianday(json_extract(m.payload, '\$.started_at')) DESC, m.id
LIMIT ? OFFSET ?
""",
      [...?meetingIds, 3, offset],
    );
    final count = meetings.firstOrNull?.read<int>('total') ?? offset;
    final sampled = <MeetingOverviewMeeting>[];
    for (final meeting in meetings) {
      final id = meeting.read<String>('id');
      final sources = await _rows(
        "SELECT s.id FROM source_heads s "
        "JOIN source_versions v ON v.source_id = s.id AND v.revision = s.revision "
        "WHERE s.meeting_id = ? AND s.state = 'active' "
        "ORDER BY v.recorded_at DESC, s.id LIMIT ?",
        [id, _overviewSourceLimit + 1],
      );
      final passages = <SourcePassage>[];
      var partial = sources.length > _overviewSourceLimit;
      for (final (i, source) in sources.take(_overviewSourceLimit).indexed) {
        final row = (await _rows('$_sourcePassageRows AND s.id = ?', [
          _maxPassageSourceBytes,
          source.read<String>('id'),
        ])).single;
        final (original, limited) = _passageContent(row);
        final slots = sources.length == 1
            ? 3
            : i == 0
            ? 2
            : 1;
        var covered = 0;
        var previousEnd = 0;
        for (
          var slot = 0;
          slot < slots && previousEnd < original.length;
          slot++
        ) {
          final span = math.max(0, original.length - _overviewPassageWidth);
          final target = slots == 1 ? 0 : span * slot ~/ (slots - 1);
          final start = _passageBoundary(
            original,
            math.max(previousEnd, target),
            forward: true,
          );
          final end = _passageBoundary(
            original,
            math.min(original.length, start + _overviewPassageWidth),
          );
          if (start == end) break;
          previousEnd = end;
          covered += end - start;
          final passage = _makePassage(
            row,
            original,
            start,
            end,
            sourceLimited: limited,
          );
          if (passage.text.trim().isNotEmpty) passages.add(passage);
        }
        partial |= limited || covered < original.length;
      }
      final leads = await _overviewAccountPassages(id);
      final merged = <(String, int, int, int), SourcePassage>{
        for (final passage in [...leads, ...passages])
          (
            passage.source.sourceId,
            passage.source.revision,
            passage.start,
            passage.end,
          ): passage,
      };
      sampled.add((
        id: id,
        title: meeting.read<String>('title'),
        startedAt: DateTime.parse(meeting.read<String>('started_at')),
        passages: List.unmodifiable(merged.values),
        accountPassages: leads.length,
        partial: partial,
      ));
    }
    return MeetingOverviewSample._(count, sampled);
  });

  Future<List<SourcePassage>> _overviewAccountPassages(String meetingId) async {
    final account = await readNotebookPage('meeting-account:$meetingId');
    final page = account?.page;
    if (account?.health != EvidenceHealth.supported || page == null) {
      return [];
    }
    final passages = <(String, int, int, int), SourcePassage>{};
    var attempts = 0;
    final seen = <(String, String?)>{};
    for (final block in page.blocks) {
      if (block.inference) continue;
      for (final ref in block.evidence) {
        if (ref.historical ||
            !seen.add((
              _encode(ref.toJson()),
              ref.startUtf16 == null ? block.id : null,
            ))) {
          continue;
        }
        if (attempts++ == 12) return passages.values.toList();
        final passage = ref.startUtf16 == null
            ? await _locateOverviewLead(meetingId, ref, block)
            : await _readCitedPassage(ref);
        if (passage == null ||
            passage.meetingId != meetingId ||
            passage.text.trim().isEmpty) {
          continue;
        }
        passages[(ref.sourceId, ref.revision, passage.start, passage.end)] =
            passage;
        if (passages.length == 4) return passages.values.toList();
      }
    }
    return passages.values.toList();
  }

  /// Older account formats pin a revision without offsets. Use the block
  /// prose only to locate a small original window inside that exact revision.
  Future<SourcePassage?> _locateOverviewLead(
    String meetingId,
    SourceRef ref,
    MemoryBlock block,
  ) async {
    final terms = _passageTerms('${block.heading} ${block.body}');
    if (terms.isEmpty) return null;
    final rows = await _rows(
      '$_sourcePassageRows AND s.meeting_id = ? AND s.id = ? AND s.revision = ?',
      [_maxPassageSourceBytes, meetingId, ref.sourceId, ref.revision],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final (text, limited) = _passageContent(row);
    _RankedWindow? best;
    for (final hit in _rankPassages(row, text, limited, terms, {})) {
      if (best == null || hit.score > best.score) best = hit;
    }
    return best?.passage;
  }
}

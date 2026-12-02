part of 'memory_store.dart';

/// Verbatim text of an exact source span. Offsets are half-open UTF-16 code
/// unit offsets into the canonical source content.
class SourcePassage {
  const SourcePassage({
    required this.source,
    required this.generation,
    required this.meetingId,
    required this.recordedAt,
    required this.start,
    required this.end,
    required this.text,
    required this.contentLength,
  });

  final SourceRef source;
  final int generation, start, end, contentLength;
  final String? meetingId;
  final DateTime recordedAt;
  final String text;
  bool get hasMoreBefore => start > 0;
  bool get hasMoreAfter => end < contentLength;

  Map<String, Object?> toJson() => {
    'source': source.toJson(),
    'meeting_id': ?meetingId,
    'recorded_at': recordedAt.toIso8601String(),
    'start_utf16': start,
    'end_utf16': end,
    'text': text,
  };
}

const _contextWindow = 1200;

extension CitedPassage on MemoryStore {
  /// Opens the exact span a citation points to, on the current revision of
  /// an active source. With
  /// [withContext], returns a window of about 1,200 characters around it.
  /// Null when the source, revision or span is unavailable.
  Future<SourcePassage?> readCitedPassage(
    SourceRef ref, {
    bool withContext = false,
  }) async {
    final start = ref.startUtf16, end = ref.endUtf16;
    if (ref.historical || start == null || end == null) return null;
    // Only the current revision of an active source, checked in the same
    // statement that reads its text; a span cited before a correction is not
    // reopened as if it were current.
    final stored = await _storedRevision(ref.sourceId, revision: ref.revision);
    if (stored == null ||
        stored.$2 == null ||
        stored.$1.read<int>('head_revision') != ref.revision) {
      return null;
    }
    final row = stored.$1;
    final content = stored.$2!.content;
    if (end > content.length ||
        !isScalarBoundary(content, start) ||
        !isScalarBoundary(content, end)) {
      return null;
    }
    var from = start, to = end;
    if (withContext && end - start < _contextWindow) {
      final pad = (_contextWindow - (end - start)) ~/ 2;
      from = math.max(0, start - pad);
      to = math.min(content.length, end + pad);
      // Widen to whole lines where they are close.
      final lineStart = content.lastIndexOf('\n', from);
      if (lineStart >= 0 && from - lineStart < 200) from = lineStart + 1;
      final lineEnd = content.indexOf('\n', to);
      if (lineEnd >= 0 && lineEnd - to < 200) to = lineEnd;
      if (!isScalarBoundary(content, from)) from--;
      if (!isScalarBoundary(content, to)) to++;
    }
    return SourcePassage(
      source: SourceRef(
        sourceId: ref.sourceId,
        revision: ref.revision,
        startUtf16: from,
        endUtf16: to,
      ),
      generation: row.read<int>('generation'),
      meetingId: row.readNullable<String>('meeting_id'),
      recordedAt: DateTime.fromMicrosecondsSinceEpoch(
        row.read<int>('recorded_at'),
        isUtc: true,
      ),
      start: from,
      end: to,
      text: content.substring(from, to),
      contentLength: content.length,
    );
  }

  /// Up to three finalized speech segments of one recording track within
  /// 15 seconds of [offsetMs], nearest first, each trimmed to ~720 chars.
  Future<List<SourcePassage>> nearbyRecordingPassages({
    required String meetingId,
    required String track,
    required String epoch,
    required int offsetMs,
  }) async {
    final prefix = 'asr/$meetingId/$track/$epoch/';
    const start = r"json_extract(v.payload, '$.start_ms')";
    const end = r"json_extract(v.payload, '$.end_ms')";
    const finalized = r"json_extract(v.payload, '$.finalized')";
    final rows = await _rows(
      '''
      SELECT h.id, h.revision, h.generation, h.kind, h.meeting_id,
        v.payload, v.recorded_at, $_contentMatches
      FROM source_heads h JOIN source_versions v
        ON v.source_id = h.id AND v.revision = h.revision
      WHERE h.state = 'active' AND h.meeting_id = ? AND h.kind = 'transcript'
        AND substr(h.id, 1, length(?)) = ?
        AND $finalized = 1
        AND $start >= 0 AND $end > $start AND $start < ? AND $end > ?
      ORDER BY max($start - ?, ? - $end, 0), abs($start - ?), h.id LIMIT 3
      ''',
      [
        meetingId,
        prefix,
        prefix,
        offsetMs + 15000,
        offsetMs - 15000,
        offsetMs,
        offsetMs,
        offsetMs,
      ],
    );
    final passages = <SourcePassage>[];
    for (final row in rows) {
      final input = _verifiedInput(row.read<String>('id'), row);
      if (input == null) continue;
      final content = input.content;
      if (content.isEmpty) continue;
      var from = 0;
      if (input.wordTimings.isNotEmpty && content.length > 720) {
        // Long turns can contain a cue far beyond the source prefix. Center
        // the excerpt on the closest timed word and keep canonical offsets.
        final words = input.wordTimings;
        final cue = words.lastWhere(
          (word) => word.startMs <= offsetMs,
          orElse: () => words.first,
        );
        from = (cue.startChar - 360).clamp(0, content.length - 720);
        final space = content.indexOf(' ', from);
        if (from > 0 && space >= 0 && space < cue.startChar) from = space + 1;
        if (!isScalarBoundary(content, from)) from--;
      }
      var cut = math.min(from + 720, content.length);
      if (cut < content.length) {
        final space = content.lastIndexOf(' ', cut);
        if (space > from + 360) cut = space;
        if (!isScalarBoundary(content, cut)) cut--;
      }
      passages.add(
        SourcePassage(
          source: SourceRef(
            sourceId: row.read<String>('id'),
            revision: row.read<int>('revision'),
            startUtf16: from,
            endUtf16: cut,
          ),
          generation: row.read<int>('generation'),
          meetingId: row.readNullable<String>('meeting_id'),
          recordedAt: DateTime.fromMicrosecondsSinceEpoch(
            row.read<int>('recorded_at'),
            isUtc: true,
          ),
          start: from,
          end: cut,
          text: content.substring(from, cut),
          contentLength: content.length,
        ),
      );
    }
    return passages;
  }
}

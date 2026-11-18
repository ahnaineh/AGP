part of 'memory_store.dart';

typedef NotebookPageHit = ({
  String pageId,
  int revision,
  EvidenceHealth health,
  String title,
  List<String> matchingBlockIds,
});

const _notebookPageLimit = 128;
const _notebookPageBytes = 64 * 1024;
const _notebookPageColumns = '''
SELECT v.page_id, v.revision, v.health, v.commit_sequence,
       CASE WHEN length(CAST(v.payload AS BLOB)) <= ? THEN v.payload END AS payload
FROM page_versions v
JOIN page_heads h ON h.id = v.page_id
''';
const _availableNotebookPage = '''
v.payload IS NOT NULL AND NOT EXISTS (
  SELECT 1 FROM source_dependencies d JOIN source_heads s ON s.id = d.source_id
  WHERE d.page_id = v.page_id AND d.page_revision = v.revision
    AND s.state != 'active'
)
''';

extension NotebookSearch on MemoryStore {
  /// Ranked lexical discovery over bounded current notebook text. A match is
  /// only navigational context. No original evidence is read by this scan.
  Future<({List<NotebookPageHit> hits, bool scanLimited})> searchNotebook(
    String query, {
    int limit = 5,
  }) async {
    if (query.trim().isEmpty || query.length > 256 || limit < 1 || limit > 20) {
      _fail('invalid_request', 'Invalid notebook search query or limit');
    }
    final terms = _passageTerms(query);
    if (terms.isEmpty) return (hits: <NotebookPageHit>[], scanLimited: false);
    final rows = await _rows(
      '$_notebookPageColumns WHERE v.revision = h.revision '
      'AND $_availableNotebookPage ORDER BY v.page_id LIMIT ?',
      [_notebookPageBytes, _notebookPageLimit + 1],
    );
    var scanLimited = rows.length > _notebookPageLimit;
    final ranked = <({NotebookPageHit hit, int score})>[];
    Set<String> matches(String text) => {
      for (final word in _passageWord.allMatches(text.toLowerCase()))
        if (terms.contains(word[0])) word[0]!,
    };
    for (final row in rows.take(_notebookPageLimit)) {
      final payload = row.readNullable<String>('payload');
      if (payload == null) {
        scanLimited = true;
        continue;
      }
      final page = PageDraft.fromJson(_decode(payload));
      final title = matches(page.title);
      final blocks = <({String id, int score})>[];
      for (final block in page.blocks) {
        final heading = matches(block.heading);
        final prose = heading.union(matches(block.body));
        if (prose.isEmpty) continue;
        blocks.add((
          id: block.id,
          score: title.union(prose).length * 4 + prose.length + heading.length,
        ));
      }
      if (title.isEmpty && blocks.isEmpty) continue;
      blocks.sort((a, b) {
        final score = b.score.compareTo(a.score);
        return score == 0 ? a.id.compareTo(b.id) : score;
      });
      ranked.add((
        hit: (
          pageId: page.id,
          revision: row.read<int>('revision'),
          health: EvidenceHealth.values.byName(row.read<String>('health')),
          title: page.title,
          matchingBlockIds: [for (final block in blocks.take(3)) block.id],
        ),
        score: blocks.firstOrNull?.score ?? title.length * 4,
      ));
    }
    ranked.sort((a, b) {
      final score = b.score.compareTo(a.score);
      return score == 0 ? a.hit.pageId.compareTo(b.hit.pageId) : score;
    });
    return (
      hits: [for (final entry in ranked.take(limit)) entry.hit],
      scanLimited: scanLimited,
    );
  }

  /// Read one available notebook page within the same payload cap as discovery.
  /// Blocked pages are unavailable. Oversized pages return metadata only.
  Future<PageSnapshot?> readNotebookPage(String id, {int? revision}) async {
    final rows = await _rows(
      '$_notebookPageColumns WHERE v.page_id = ? AND '
      '${revision == null ? 'v.revision = h.revision' : 'v.revision = ?'} '
      'AND $_availableNotebookPage',
      [_notebookPageBytes, id, ?revision],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    final payload = row.readNullable<String>('payload');
    return PageSnapshot(
      page: payload == null ? null : PageDraft.fromJson(_decode(payload)),
      pageId: id,
      revision: row.read<int>('revision'),
      health: EvidenceHealth.values.byName(row.read<String>('health')),
      commitSequence: row.read<int>('commit_sequence'),
    );
  }
}

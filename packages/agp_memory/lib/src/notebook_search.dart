part of 'memory_store.dart';

typedef NotebookPageHit = ({
  String pageId,
  int revision,
  EvidenceHealth health,
  String title,
  List<String> matchingBlockIds,
});

const _notebookScanLimit = 500;

extension NotebookSearch on MemoryStore {
  /// Current readable notebook pages ranked by how many of the query's
  /// content words their title and blocks share. With [supportedOnly], pages
  /// whose evidence is not supported are skipped before [limit] applies.
  Future<({List<NotebookPageHit> hits, bool scanLimited})> searchNotebook(
    String query, {
    int limit = 5,
    bool supportedOnly = false,
  }) async {
    final wanted = words(query).where((w) => !_stopwords.contains(w)).toSet();
    if (wanted.isEmpty) return (hits: <NotebookPageHit>[], scanLimited: false);
    final ids = (await _rows('SELECT id FROM page_heads ORDER BY id LIMIT ?', [
      _notebookScanLimit + 1,
    ])).map((r) => r.read<String>('id')).toList();
    final scanLimited = ids.length > _notebookScanLimit;
    final scored = <(NotebookPageHit, int)>[];
    for (final id in ids.take(_notebookScanLimit)) {
      final snapshot = await readPage(id);
      final page = snapshot?.page;
      if (snapshot == null || page == null) continue;
      if (supportedOnly && snapshot.health != EvidenceHealth.supported) {
        continue;
      }
      int overlap(String text) =>
          words(text).toSet().intersection(wanted).length;
      var score = overlap(page.title) * 2;
      final matching = <String>[];
      for (final block in page.blocks) {
        final s = overlap('${block.heading} ${block.body}');
        if (s > 0) matching.add(block.id);
        score += s;
      }
      if (score == 0) continue;
      scored.add((
        (
          pageId: id,
          revision: snapshot.revision,
          health: snapshot.health,
          title: page.title,
          matchingBlockIds: matching,
        ),
        score,
      ));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return (
      hits: [for (final (hit, _) in scored.take(limit)) hit],
      scanLimited: scanLimited,
    );
  }

  Future<PageSnapshot?> readNotebookPage(String id, {int? revision}) =>
      readPage(id, revision: revision);
}

// SQL fragments shared with synthesis storage (alias v = page_versions).
const _availableNotebookPage = '''
v.payload IS NOT NULL AND NOT EXISTS (
  SELECT 1 FROM source_dependencies d JOIN source_heads s ON s.id = d.source_id
  WHERE d.page_id = v.page_id AND d.page_revision = v.revision
    AND s.state != 'active'
)
''';
const _currentNotebookDependencies = '''
NOT EXISTS (
  SELECT 1 FROM source_dependencies d JOIN source_heads s ON s.id=d.source_id
  WHERE d.page_id=v.page_id AND d.page_revision=v.revision
    AND d.source_revision<>s.revision
)
''';

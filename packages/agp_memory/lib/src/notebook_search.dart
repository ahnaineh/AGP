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
const _currentNotebookDependencies = '''
NOT EXISTS (
  SELECT 1 FROM source_dependencies d JOIN source_heads s ON s.id=d.source_id
  WHERE d.page_id=v.page_id AND d.page_revision=v.revision
    AND d.source_revision<>s.revision
)
''';

typedef NotebookOpening = ({String pageId, String blockId, SourceRef ref});

typedef NotebookStartup = ({
  NotebookOpening? opening,
  List<({PageSnapshot snapshot, List<String> blockIds})> pages,
  bool limited,
  Map<String, int> recentSynthesisGaps,
});

extension NotebookSearch on MemoryStore {
  /// Ranked lexical discovery over bounded current notebook text. A match is
  /// only navigational context. No original evidence is read by this scan.
  Future<({List<NotebookPageHit> hits, bool scanLimited})> searchNotebook(
    String query, {
    int limit = 5,
  }) => _searchNotebook(query, limit: limit);

  Future<({List<NotebookPageHit> hits, bool scanLimited})> _searchNotebook(
    String query, {
    required int limit,
    bool forPassages = false,
  }) async {
    if (query.trim().isEmpty || query.length > 256 || limit < 1 || limit > 20) {
      _fail('invalid_request', 'Invalid notebook search query or limit');
    }
    final terms = _passageTerms(query);
    if (terms.isEmpty) return (hits: <NotebookPageHit>[], scanLimited: false);
    final rows = await _rows(
      '$_notebookPageColumns WHERE v.revision = h.revision '
      'AND $_availableNotebookPage '
      "${forPassages ? "AND v.health = 'supported' AND $_currentNotebookDependencies " : ''}"
      'ORDER BY v.page_id LIMIT ?',
      [_notebookPageBytes, _notebookPageLimit + 1],
    );
    var scanLimited = rows.length > _notebookPageLimit;
    final ranked = <({NotebookPageHit hit, int score})>[];
    for (final row in rows.take(_notebookPageLimit)) {
      final payload = row.readNullable<String>('payload');
      if (payload == null) {
        scanLimited = true;
        continue;
      }
      final page = PageDraft.fromJson(_decode(payload));
      final title = _notebookTermMatches(page.title, terms);
      final blocks = <({String id, int score})>[];
      for (final block in page.blocks) {
        if (forPassages &&
            (block.inference ||
                !block.evidence.any(
                  (ref) => _searchableNotebookRef(page, ref),
                ))) {
          continue;
        }
        final heading = _notebookTermMatches(block.heading, terms);
        final prose = heading.union(_notebookTermMatches(block.body, terms));
        if (prose.isEmpty) continue;
        blocks.add((
          id: block.id,
          score: title.union(prose).length * 4 + prose.length + heading.length,
        ));
      }
      if (blocks.isEmpty && (forPassages || title.isEmpty)) continue;
      if (forPassages && blocks.length > 3) scanLimited = true;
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

  Future<String> investigationArchiveId() async =>
      (await _rows('SELECT identity FROM archive_identity WHERE id=1')).single
          .read<String>('identity');

  /// Monotonic across corrections and removals. New sources and notebook
  /// pages start at generation/revision one, so additions leave this unchanged.
  Future<int> investigationRevisionEpoch() async => (await _rows(
    'SELECT (SELECT coalesce(sum(generation - 1), 0) FROM source_heads) + '
    '(SELECT coalesce(sum(revision - 1), 0) FROM page_heads) AS epoch',
  )).single.read<int>('epoch');

  /// Startup discovery uses only bounded, supported current notebook revisions.
  /// This never reads transcript text or adds to a run's evidence ledger.
  Future<NotebookStartup> notebookStartup(
    String query, {
    required bool orientation,
    String? openingQuery,
  }) async {
    final terms = _passageTerms(query);
    final rows = await _rows(
      '$_notebookPageColumns WHERE v.revision=h.revision '
      "AND v.health='supported' AND $_availableNotebookPage "
      'AND $_currentNotebookDependencies '
      'ORDER BY v.commit_sequence DESC, v.page_id LIMIT ?',
      [_notebookPageBytes, _notebookPageLimit + 1],
    );
    final candidates =
        <({PageSnapshot snapshot, List<String> blockIds, int score})>[];
    var limited = rows.length > _notebookPageLimit;
    for (final row in rows.take(_notebookPageLimit)) {
      final payload = row.readNullable<String>('payload');
      if (payload == null) {
        limited = true;
        continue;
      }
      final page = PageDraft.fromJson(_decode(payload));
      final titleMatches = _notebookTermMatches(page.title, terms);
      final blocks = [
        for (final block in page.blocks)
          if (!block.inference &&
              block.evidence.isNotEmpty &&
              block.evidence.every((ref) => !ref.historical))
            (
              id: block.id,
              score: titleMatches
                  .union(_notebookTermMatches(block.heading, terms))
                  .union(_notebookTermMatches(block.body, terms))
                  .length,
            ),
      ]..sort((a, b) => b.score.compareTo(a.score));
      if (blocks.isEmpty) continue;
      candidates.add((
        snapshot: PageSnapshot(
          page: page,
          pageId: page.id,
          revision: row.read<int>('revision'),
          health: EvidenceHealth.supported,
          commitSequence: row.read<int>('commit_sequence'),
        ),
        blockIds: [
          for (final block in blocks)
            if (block.score > 0 || orientation) block.id,
        ],
        score: blocks.first.score,
      ));
    }
    final recent = candidates.firstOrNull;
    final ranked = candidates.where((page) => page.score > 0).toList()
      ..sort((a, b) {
        final score = b.score.compareTo(a.score);
        return score != 0
            ? score
            : b.snapshot.commitSequence.compareTo(a.snapshot.commitSequence);
      });
    final limit = orientation ? 2 : 4;
    final selected = ranked.take(limit).toList();
    if (orientation && recent != null && !selected.contains(recent)) {
      selected.add(recent);
    }
    // Use the user's wording to select an original to open. Delegation and
    // title matches can help discover a page, but neither is enough to open
    // a claim automatically. Keep explicit numeric lookups on the direct path.
    NotebookOpening? opening;
    if (!orientation && openingQuery != null) {
      final openingTerms = _passageTerms(openingQuery);
      if (!openingTerms.any(_containsNumber.hasMatch)) {
        var best = 1;
        for (final entry in selected) {
          for (final block in entry.snapshot.page!.blocks) {
            if (!entry.blockIds.take(3).contains(block.id)) continue;
            final score = _notebookTermMatches(
              block.heading,
              openingTerms,
            ).union(_notebookTermMatches(block.body, openingTerms)).length;
            if (score <= best) continue;
            final ref = block.evidence
                .take(4)
                .where(_eligibleNotebookRef)
                .firstOrNull;
            if (ref == null) continue;
            best = score;
            opening = (
              pageId: entry.snapshot.pageId,
              blockId: block.id,
              ref: ref,
            );
          }
        }
      }
    }
    // Bounded recent active meeting sources are a sample, not an archive-wide
    // census. Excluded and deleted jobs never contribute to these counts.
    final gaps = <String, int>{};
    if (!orientation) {
      final jobs = await _rows(
        'SELECT j.status, t.outcome FROM outbox_jobs j '
        'JOIN source_heads s ON s.id=j.target_id AND s.revision=j.target_revision '
        'LEFT JOIN synthesis_state t ON t.job_id=j.id '
        "WHERE j.kind='synthesize_source' AND s.state='active' "
        'ORDER BY j.commit_sequence DESC, j.id LIMIT 21',
      );
      limited |= jobs.length > 20;
      for (final row in jobs.take(20)) {
        final outcome = row.readNullable<String>('outcome');
        final status = row.read<String>('status');
        if (status == 'succeeded') continue;
        final gap = switch (outcome) {
          'blocked' => 'blocked',
          'in_progress' => 'in_progress',
          'deferred' => 'deferred',
          _ => status,
        };
        gaps.update(gap, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return (
      pages: [
        for (final entry in selected)
          (snapshot: entry.snapshot, blockIds: entry.blockIds),
      ],
      opening: opening,
      limited: limited || ranked.length > limit,
      recentSynthesisGaps: gaps,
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

Set<String> _notebookTermMatches(String text, List<String> terms) => {
  for (final word in _passageWord.allMatches(text.toLowerCase()))
    if (terms.contains(word[0])) word[0]!,
};

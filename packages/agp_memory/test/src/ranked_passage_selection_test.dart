import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

import 'embedding_index_test.dart' show fails;
import 'passage_search_test.dart' show source;

final _profile = EmbeddingProfile(
  modelArtifact: 'ranked-passage-test',
  modelRevision: '1',
  runtime: 'test',
  quantization: 'none',
  dimensions: 2,
  normalization: 'none',
  preprocessing: 'identity',
  queryInstruction: '',
  documentInstruction: '',
  chunking: ChunkingProfile(
    tokenizer: 'test',
    inputFormat: 'test',
    maxTokens: 512,
    maxUtf16Units: 1500,
  ),
);

Future<void> _index(
  MemoryStore store,
  String id,
  List<String> pieces,
  List<double> scores,
) async {
  await store.ingest(source(id, pieces.join()));
  final original = (await store.readSource(id))!;
  final chunks = <EmbeddingChunk>[];
  var start = 0;
  for (final (i, text) in pieces.indexed) {
    final hash = EmbeddingIndexStore.inputHash(text);
    chunks.add(
      EmbeddingChunk(
        ordinal: i,
        start: start,
        end: start + text.length,
        textHash: hash,
        preparedHash: hash,
        tokenCount: 1,
      ),
    );
    start += text.length;
  }
  await store.planEmbeddingSource('g', original, chunks, expectedPolicy: 1);
  for (final chunk in chunks) {
    await store.putEmbeddingChunk(
      'g',
      original,
      chunk,
      ProfileVector(profileId: _profile.id, values: [scores[chunk.ordinal], 1]),
      preparedHash: chunk.preparedHash,
      tokenCount: chunk.tokenCount,
      truncated: false,
      expectedPolicy: 1,
    );
  }
}

void main() {
  late MemoryStore store;
  ProfileVector query() =>
      ProfileVector(profileId: _profile.id, values: [1, 0]);

  setUp(() async {
    store = MemoryStore.inMemory();
    await store.createEmbeddingGeneration('g', _profile);
  });
  tearDown(() => store.close());

  test('a chunk below the top three can supply one fenced original', () async {
    final earlier = List.generate(
      4,
      (i) => 'Speaker $i: General warehouse notes. 🧰\r\n' * 25,
    );
    const anchor =
        'Ana: The warehouse gate stays closed because the rail buckled.\r\n';
    final pieces = [...earlier, anchor + 'Ana: File a report.\r\n' * 35];
    final text = pieces.join();
    await _index(store, 'warehouse', pieces, [5, 4, 3, 2, 1]);
    await store.activateEmbeddingGeneration('g');

    final run = await MemoryRun.start(store, runId: 'late', readOnly: true);
    final selected = (await run.retrieve(
      'Why did the warehouse gate stay closed?',
      queryVector: query(),
      boundedPassages: true,
      limit: 1,
    )).hits.single;
    expect(selected.matchingChunks.map((chunk) => chunk.ordinal), [0, 1, 2]);
    final opening = (await run.openRankedPassage(
      'warehouse',
      selected.passageStart!,
    ))!;
    expect(opening.text, contains(anchor));
    expect(opening.text, text.substring(opening.start, opening.end));
    expect(opening.end - opening.start, lessThanOrEqualTo(720));
    expect(run.hasPassageEvidence(opening.source), isTrue);

    final weak = (await run.retrieve(
      'turnstile',
      queryVector: query(),
      boundedPassages: true,
    )).hits.single;
    expect(weak.passageStart, 0);
    await store.ingest(source('warehouse', 'Revised notes.', revision: 2));
    await expectLater(
      run.openRankedPassage('warehouse', selected.passageStart!),
      fails('context_conflict'),
    );
  });

  test(
    'isolated query terms cannot displace the best semantic chunk',
    () async {
      const original = 'Ana: The east walkway reopened at noon.\n';
      const incidental =
          'Pat: Bring the path sign inside.\n'
          'Pat: Return the key at midday.\n';
      await _index(store, 'walkway', [original, incidental], [2, 1]);
      await store.activateEmbeddingGeneration('g');

      final hit = (await store.retrieve(
        'Did the path open by midday?',
        queryVector: query(),
        boundedPassages: true,
      )).hits.single;
      expect(hit.passageStart, 0);
    },
  );

  test('fifth contrary lead moves to third within a fixed shortlist', () async {
    const queryText = 'What did they say about the pool opening time?';
    const rows = [
      'Lia: The pool opening time will be noon.',
      'Jay: The pool opening time is noon in the draft.',
      'Max: The pool opening time is noon on the notice.',
      'Eva: The pool opening time is noon in the volunteer guide.',
      'Ada: We cannot keep the pool opening time today.',
      'Tim: The pool opening time was ten at our other site.',
    ];
    for (final (i, line) in rows.indexed) {
      await _index(store, 's$i', [line], [6 - i.toDouble()]);
    }
    await store.activateEmbeddingGeneration('g');
    final ordinary = await store.retrieve(
      queryText,
      queryVector: query(),
      limit: 6,
    );
    final selected = await store.retrieve(
      queryText,
      queryVector: query(),
      boundedPassages: true,
      limit: 6,
    );
    expect(ordinary.hits.map((hit) => hit.source.input.sourceId), [
      's0',
      's1',
      's2',
      's3',
      's4',
      's5',
    ]);
    expect(selected.hits.map((hit) => hit.source.input.sourceId), [
      's0',
      's1',
      's4',
      's2',
      's3',
      's5',
    ]);
  });

  test(
    'a contrary lead can corroborate a subject at the end of the query',
    () async {
      const queryText =
          'Please help us understand whether people still need permission before '
          'dropping off supplies next Saturday?';
      const rows = [
        'Lia: East Depot Saturday collection will be available for people.',
        'Jay: East Depot Saturday collection needs permission in the draft.',
        'Max: East Depot Saturday collection is shown on the notice.',
        'Eva: West Depot Saturday collection cannot accept deliveries.',
        'Ada: East Depot Saturday collection cannot accept deliveries.',
      ];
      for (final (i, line) in rows.indexed) {
        await _index(store, 's$i', [line], [5 - i.toDouble()]);
      }
      await store.activateEmbeddingGeneration('g');
      final selected = await store.retrieve(
        queryText,
        queryVector: query(),
        boundedPassages: true,
        limit: 5,
      );
      expect(selected.hits.map((hit) => hit.source.input.sourceId), [
        's0',
        's1',
        's4',
        's2',
        's3',
      ]);
    },
  );

  test(
    'literal lead keeps the exact late match and its surrounding text',
    () async {
      final text =
          '📦 Conteúdo\r\n' * 82 +
          'Remy: Keep 📝 LOT-615 next to the blue folder.\r\n' +
          'Remy: LOT-651 belongs to a different cart.\r\n';
      await store.ingest(source('stock', text));
      final run = await MemoryRun.start(store, runId: 'exact', readOnly: true);
      expect(await run.findSources('LOT-655'), isEmpty);
      expect(await run.findSources('lot-615'), hasLength(1));
      final opening = (await run.openRankedPassage(
        'stock',
        0,
        literal: 'lot-615',
      ))!;
      expect(opening.start, greaterThan(0));
      expect(opening.text, contains('LOT-615 next to the blue folder.'));
      expect(opening.text, text.substring(opening.start, opening.end));
      expect(opening.end - opening.start, lessThanOrEqualTo(720));
    },
  );
}

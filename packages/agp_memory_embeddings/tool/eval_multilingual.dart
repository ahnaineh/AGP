import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:agp_memory_embeddings/agp_memory_embeddings.dart';

/// Runs matched retrieval conditions on one frozen test split. Set
/// AGP_E5_TEST_INSTALL to the same local bundle root as the native tests.
Future<void> main(List<String> args) async {
  final paths = args.where((arg) => arg != '--english-baseline').toList();
  if (paths.length != 1) {
    stderr.writeln(
      'Usage: dart run tool/eval_multilingual.dart BENCHMARK [--english-baseline]',
    );
    exitCode = 64;
    return;
  }
  final benchmark = await Benchmark.load(Directory(paths.single));
  final defaultLanguage = args.contains('--english-baseline') ? 'en' : null;
  final reports = <Map<String, Object?>>[];
  final standard = await benchmark.materialize();
  final model = Platform.environment['AGP_E5_TEST_INSTALL'];
  IndexCoverage? coverage;
  String? profile;
  try {
    reports.add(
      await evaluateRetrieval(
        benchmark,
        standard,
        adapter: lexicalAdapter,
        adapterId: 'bm25',
        defaultLanguage: defaultLanguage,
      ),
    );
    final normalized = await benchmark.materialize(
      normalizeArabicKeywords: true,
    );
    try {
      reports.add(
        await evaluateRetrieval(
          benchmark,
          normalized,
          adapter: (q, run, k) async => (await run.search(
            ChunkSearchRequest(
              query: q.query,
              meetingIds: q.meetingIds,
              limit: k,
              keywordSearch: KeywordSearch.arabicNormalized,
            ),
          )).passages,
          adapterId: 'bm25-arabic',
          defaultLanguage: defaultLanguage,
        ),
      );
    } finally {
      await normalized.close();
    }

    if (model != null) {
      final encoder = await OnnxE5EmbeddingEncoder.open(Directory(model));
      try {
        profile = encoder.profile.id;
        coverage = await _index(benchmark, standard, encoder);
        final vectors = <String, Map<(String, int, int), double>>{};
        Future<Map<(String, int, int), double>> scores(String query) async {
          if (vectors[query] case final cached?) return cached;
          final result = await standard.semanticChunkScores(
            await encoder.encodeQuery(query),
          );
          if (result == null || result.isEmpty) {
            throw StateError('Active E5 index returned no scores');
          }
          return vectors[query] = result;
        }

        reports.add(
          await evaluateRetrieval(
            benchmark,
            standard,
            adapter: (q, run, k) async => (await run.search(
              ChunkSearchRequest(
                query: q.query,
                meetingIds: q.meetingIds,
                limit: k,
                keywordSearch: KeywordSearch.disabled,
                vectorScores: await scores(q.query),
              ),
            )).passages,
            adapterId: 'e5',
            defaultLanguage: defaultLanguage,
          ),
        );
        reports.add(
          await evaluateRetrieval(
            benchmark,
            standard,
            adapter: semanticAdapter(scores),
            adapterId: 'hybrid',
            defaultLanguage: defaultLanguage,
          ),
        );
      } finally {
        await encoder.dispose();
      }
    }
  } finally {
    await standard.close();
  }
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'benchmark': benchmark.id,
      'benchmark_hash': benchmark.hash,
      'embedding_profile': profile,
      'embedding_coverage': coverage?.toJson(),
      if (model == null)
        'skipped': {
          for (final condition in ['e5', 'hybrid'])
            condition: 'AGP_E5_TEST_INSTALL was not set',
        },
      'conditions': reports,
    }),
  );
}

Future<IndexCoverage> _index(
  Benchmark benchmark,
  MemoryStore store,
  OnnxE5EmbeddingEncoder encoder,
) async {
  const generation = 'offline-e5';
  IndexCoverage? previous;
  while (true) {
    // Use the production tokenizer, chunk plan, span writes and activation.
    final coverage = await buildEmbeddingBatch(store, generation, encoder);
    if (coverage.skipped != 0 ||
        coverage.eligible != benchmark.meetings.length) {
      throw StateError('Unexpected E5 source coverage: ${coverage.toJson()}');
    }
    if (coverage.complete) {
      await store.activateEmbeddingGeneration(generation);
      return coverage;
    }
    if (previous?.indexedChunks == coverage.indexedChunks &&
        previous?.plannedSources == coverage.plannedSources) {
      throw StateError('E5 indexing made no progress: ${coverage.toJson()}');
    }
    previous = coverage;
  }
}

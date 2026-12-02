import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:agp_memory_embeddings/agp_memory_embeddings.dart';
import 'package:args/args.dart';

import 'arabic_search.dart';
import 'dev_translations.dart';

/// Runs matched retrieval conditions on one frozen split. Set
/// AGP_E5_TEST_INSTALL to the same local bundle root as the native tests.
Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addFlag('english-baseline', negatable: false)
    ..addOption('split', allowed: ['dev', 'test'], defaultsTo: 'test')
    ..addOption(
      'dev-translations',
      help: 'Path to a cross-lingual dev translation JSON file',
    );
  final model = Platform.environment['AGP_E5_TEST_INSTALL'];
  late ArgResults options;
  try {
    options = parser.parse(args);
    if (options.rest.length != 1) {
      throw const FormatException('Expected one benchmark directory');
    }
    if (options.option('dev-translations') != null &&
        (model == null || model.isEmpty)) {
      throw const FormatException(
        '--dev-translations requires AGP_E5_TEST_INSTALL',
      );
    }
  } on FormatException catch (error) {
    stderr
      ..writeln(error.message)
      ..writeln(
        'Usage: dart run tool/eval_multilingual.dart BENCHMARK [options]',
      )
      ..writeln(parser.usage);
    exitCode = 64;
    return;
  }

  final benchmark = await Benchmark.load(Directory(options.rest.single));
  final splits = {options.option('split')!};
  final defaultLanguage = options.flag('english-baseline') ? 'en' : null;
  final translationPath = options.option('dev-translations');
  final translations = translationPath == null
      ? null
      : await loadDevTranslations(benchmark, File(translationPath));
  final reports = <Map<String, Object?>>[];
  final standard = await benchmark.materialize();
  Map<String, Object?>? diagnostic;
  IndexCoverage? coverage;
  String? profile;
  try {
    reports.add(
      await evaluateRetrieval(
        benchmark,
        standard,
        adapter: lexicalAdapter,
        adapterId: 'bm25',
        splits: splits,
        defaultLanguage: defaultLanguage,
      ),
    );
    final normalized = await materializeArabicBenchmark(benchmark);
    try {
      reports.add(
        await evaluateRetrieval(
          benchmark,
          normalized,
          adapter: normalizedArabicAdapter,
          adapterId: 'bm25-arabic',
          splits: splits,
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

        Future<List<ChunkPassage>> e5Search(
          BenchmarkQuestion q,
          AnswerRun run,
          String query,
          int k,
        ) async => (await run.search(
          ChunkSearchRequest(
            query: query,
            meetingIds: q.meetingIds,
            limit: k,
            includeLexical: false,
            vectorScores: await scores(query),
          ),
        )).passages;

        reports.add(
          await evaluateRetrieval(
            benchmark,
            standard,
            adapter: (q, run, k) => e5Search(q, run, q.query, k),
            adapterId: 'e5',
            splits: splits,
            defaultLanguage: defaultLanguage,
          ),
        );
        reports.add(
          await evaluateRetrieval(
            benchmark,
            standard,
            adapter: semanticAdapter(scores),
            adapterId: 'hybrid',
            splits: splits,
            defaultLanguage: defaultLanguage,
          ),
        );
        if (translations != null) {
          diagnostic = await evaluateDevTranslations(
            benchmark,
            standard,
            translations,
            e5Search,
          );
        }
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
      if (diagnostic != null)
        'diagnostics': {'dev_query_translation': diagnostic},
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

import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';

Iterable<BenchmarkQuestion> _devCrossLingual(Benchmark benchmark) =>
    benchmark.questions.where(
      (q) => q.split == 'dev' && q.retrievalSlices().contains('cross-lingual'),
    );

/// Accepts exactly the answerable cross-lingual dev questions. Any test ID,
/// missing row, or mismatched target language invalidates the whole file.
Future<Map<String, String>> loadDevTranslations(
  Benchmark benchmark,
  File file,
) async {
  final rows = jsonDecode(await file.readAsString());
  final eligible = _devCrossLingual(benchmark).toList();
  if (rows is! Map<String, dynamic> ||
      eligible.isEmpty ||
      rows.length != eligible.length) {
    throw const FormatException(
      'Expected a translation for every cross-lingual dev question',
    );
  }
  return {for (final q in eligible) q.id: _readTranslation(rows[q.id], q)};
}

String _readTranslation(Object? row, BenchmarkQuestion q) {
  if (row case {
    'language': final String language,
    'query': final String query,
  } when language == q.evidenceLanguages.single && query.trim().isNotEmpty) {
    return query;
  }
  throw FormatException(
    'Expected a translation for ${q.id} in ${q.evidenceLanguages.single}',
  );
}

/// Compares query wording within one index, cutoff, and gold evidence set.
Future<Map<String, Object?>> evaluateDevTranslations(
  Benchmark benchmark,
  MemoryStore store,
  Map<String, String> translations,
  Future<List<ChunkPassage>> Function(
    BenchmarkQuestion question,
    AnswerRun run,
    String query,
    int k,
  )
  search,
) async {
  const k = 10;
  final originals = <Map<String, Object?>>[];
  final translated = <Map<String, Object?>>[];
  for (final q in _devCrossLingual(benchmark)) {
    Future<int?> rank(String query, String condition) async {
      final run = await AnswerRun.start(store, runId: 'dev-$condition-${q.id}');
      final passages = await search(q, run, query, k);
      return firstSatisfiedRank(
        passages.map((p) => p.text).toList(),
        q.evidence,
      );
    }

    originals.add({'id': q.id, 'rank': await rank(q.query, 'original')});
    translated.add({
      'id': q.id,
      'rank': await rank(translations[q.id]!, 'translated'),
    });
  }
  return {
    'split': 'dev',
    'slice': 'cross-lingual',
    'adapter': 'e5',
    'k': k,
    'original': summarizeRanks(originals),
    'translated': summarizeRanks(translated),
  };
}

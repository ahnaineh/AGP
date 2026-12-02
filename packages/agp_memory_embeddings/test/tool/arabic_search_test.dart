import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

import '../../tool/arabic_search.dart';

void main() {
  test('normalizes both sides of BM25 and returns original text', () async {
    const source = 'سجل الإهتزاز محفوظ في خزانة السرو';
    final dir = await Directory.systemTemp.createTemp('arabic-search');
    addTearDown(() => dir.delete(recursive: true));
    await Directory('${dir.path}/meetings').create();
    await File('${dir.path}/meetings/ar.txt').writeAsString(
      'started_at: 2026-10-05T07:00:00Z\n---\n[00:00:07] ميرا: $source',
    );
    await File('${dir.path}/questions.json').writeAsString(
      jsonEncode({
        'questions': [
          {
            'id': 'q',
            'query': 'اهتزاز',
            'query_language': 'ar',
            'evidence_languages': ['ar'],
            'evidence': [
              [source],
            ],
          },
        ],
      }),
    );
    final benchmark = await Benchmark.load(dir);
    final q = benchmark.questions.single;
    expect(q.retrievalSlices().toSet(), {
      'query/ar',
      'evidence/ar',
      'same-language',
    });
    final standard = await benchmark.materialize();
    try {
      final run = await AnswerRun.start(standard, runId: 'standard');
      expect(await lexicalAdapter(q, run, 10), isEmpty);
    } finally {
      await standard.close();
    }

    final normalized = await materializeArabicBenchmark(benchmark);
    addTearDown(normalized.close);
    final normalizedRun = await AnswerRun.start(
      normalized,
      runId: 'normalized',
    );
    final passages = await normalizedArabicAdapter(q, normalizedRun, 10);
    expect(passages.single.text, contains(source));
    expect(passages.single.matchedBy, {'lexical'});
  });
}

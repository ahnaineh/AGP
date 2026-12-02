import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:agp_memory/src/cli.dart';
import 'package:test/test.dart';

Directory writeBenchmark(
  Map<String, String> meetings,
  List<Map<String, Object?>> questions,
) {
  final dir = Directory.systemTemp.createTempSync('agp-bench');
  Directory('${dir.path}/meetings').createSync();
  meetings.forEach(
    (name, text) =>
        File('${dir.path}/meetings/$name.txt').writeAsStringSync(text),
  );
  File(
    '${dir.path}/questions.json',
  ).writeAsStringSync(jsonEncode({'id': 'tiny', 'questions': questions}));
  return dir;
}

const meetingText = '''
title: Pricing
started_at: 2026-10-05T07:00:00Z
---
[00:00:05] Rania: Decision: delivery fee is two dollars flat.
[00:00:10] Karim: And the courier is RideFast.
''';

void main() {
  test(
    'parses meeting headers and validates gold phrases against the corpus',
    () async {
      final dir = writeBenchmark(
        {'m1': meetingText},
        [
          {
            'id': 'q1',
            'query': 'what is the fee',
            'evidence': [
              ['two dollars flat'],
            ],
          },
        ],
      );
      final b = await Benchmark.load(dir);
      expect(b.meetings.single.meeting.title, 'Pricing');
      expect(b.meetings.single.transcript, startsWith('[00:00:05]'));

      final bad = writeBenchmark(
        {'m1': meetingText},
        [
          {
            'id': 'q1',
            'query': 'x',
            'evidence': [
              ['three dollars'],
            ],
          },
        ],
      );
      await expectLater(Benchmark.load(bad), throwsFormatException);
    },
  );

  test('rank is the first depth at which a gold group is satisfied', () {
    final groups = [
      ['alpha', 'beta'],
      ['gamma'],
    ];
    expect(firstSatisfiedRank(['x', 'alpha', 'beta'], groups), 3);
    expect(firstSatisfiedRank(['Gamma!'], groups), 1);
    expect(firstSatisfiedRank(['alpha'], groups), isNull);
    expect(
      firstSatisfiedRank(
        ['a b', 'c d'],
        [
          ['b c'],
        ],
      ),
      isNull,
    );
    expect(
      firstSatisfiedRank(
        ['foxtrot'],
        [
          ['fox'],
        ],
      ),
      isNull,
    );
  });

  test('retrieval evaluation scores each question and summarizes', () async {
    final dir = writeBenchmark(
      {'m1': meetingText},
      [
        {
          'id': 'q1',
          'query': 'how much is delivery',
          'evidence': [
            ['two dollars flat'],
          ],
        },
        {
          'id': 'q2',
          'query': 'who is the courier',
          'split': 'dev',
          'evidence': [
            ['RideFast'],
          ],
        },
        {'id': 'q3', 'query': 'instagram budget', 'expect_abstain': true},
      ],
    );
    final b = await Benchmark.load(dir);
    final store = await b.materialize();
    final report = await evaluateRetrieval(
      b,
      store,
      adapter: lexicalAdapter,
      adapterId: 'bm25',
      splits: {'test', 'dev'},
    );
    final rows = report['questions'] as List;
    expect(rows.map((r) => (r as Map)['id']), ['q1', 'q2']);
    expect((report['summary'] as Map)['questions'], 2);
    await store.close();
  });

  test(
    'Arabic normalization is symmetric and preserves original text',
    () async {
      const source = 'سجل الإهتزاز محفوظ في خزانة السرو';
      final dir = writeBenchmark(
        {
          'ar':
              'started_at: 2026-10-05T07:00:00Z\n---\n'
              '[00:00:07] ميرا: $source',
        },
        [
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
      );
      addTearDown(() => dir.delete(recursive: true));
      final b = await Benchmark.load(dir);
      final standard = await b.materialize();
      addTearDown(standard.close);
      final normalized = await b.materialize(normalizeArabicKeywords: true);
      addTearDown(normalized.close);

      final q = b.questions.single;
      expect(q.retrievalSlices().toSet(), {
        'query/ar',
        'evidence/ar',
        'same-language',
      });
      expect(
        (await standard.searchChunks(
          ChunkSearchRequest(query: q.query),
        )).passages,
        isEmpty,
      );
      final result = await normalized.searchChunks(
        ChunkSearchRequest(
          query: q.query,
          keywordSearch: KeywordSearch.arabicNormalized,
        ),
      );
      expect(result.passages.single.text, contains(source));
      expect(result.passages.single.matchedBy, {'lexical'});
    },
  );

  test('the bundled benchmark is valid', () async {
    final b = await Benchmark.load(
      Directory('../../eval/benchmarks/qamar-pilot'),
    );
    expect(b.meetings, hasLength(4));
    expect(b.questions.where((q) => q.split == 'test'), hasLength(24));
  });

  test('CLI scores retrieval on a benchmark directory', () async {
    final out = _Sink(), err = _Sink();
    final code = await runCli(
      [
        'eval-retrieval',
        '--benchmark',
        '../../eval/benchmarks/qamar-pilot',
        '--split',
        'all',
      ],
      output: out,
      error: err,
    );
    expect(code, 0, reason: err.text);
    expect(out.text, contains('recall@5'));
  });

  test('the long benchmark is valid', () async {
    final b = await Benchmark.load(
      Directory('../../eval/benchmarks/qamar-pilot-long'),
    );
    expect(b.meetings.every((m) => m.transcript.length > 30000), isTrue);
  });
}

class _Sink implements IOSink {
  final _buffer = StringBuffer();
  String get text => _buffer.toString();
  @override
  void writeln([Object? object = '']) => _buffer.writeln(object);
  @override
  void write(Object? object) => _buffer.write(object);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

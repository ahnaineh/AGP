import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

import '../../tool/dev_translations.dart';

void main() {
  test(
    'requires all dev questions and rejects test IDs and wrong targets',
    () async {
      final root = Directory('../../eval/benchmarks/cedar');
      final benchmark = await Benchmark.load(root);
      final file = File(
        '${root.path}/review/dev_cross_lingual_translations.json',
      );
      final translations = await loadDevTranslations(benchmark, file);
      final expectedIds = benchmark.questions
          .where(
            (q) =>
                q.split == 'dev' &&
                q.retrievalSlices().contains('cross-lingual'),
          )
          .map((q) => q.id);
      expect(translations.keys, unorderedEquals(expectedIds));

      final scratch = await Directory.systemTemp.createTemp('dev-translations');
      addTearDown(() => scratch.delete(recursive: true));
      final modified = File('${scratch.path}/translations.json');
      final rows =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final first = expectedIds.first;
      final test = benchmark.questions.firstWhere((q) => q.split == 'test');
      final moved = rows.remove(first);
      rows[test.id] = moved;
      await modified.writeAsString(jsonEncode(rows));
      await expectLater(
        loadDevTranslations(benchmark, modified),
        throwsFormatException,
      );

      rows.remove(test.id);
      rows[first] = {'query': translations[first], 'language': 'xx'};
      await modified.writeAsString(jsonEncode(rows));
      await expectLater(
        loadDevTranslations(benchmark, modified),
        throwsFormatException,
      );
    },
  );
}

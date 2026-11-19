import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

typedef Json = Map<String, dynamic>;

void main() {
  test('compare one bounded search on the same unlabeled originals', () async {
    final rows = jsonDecode(
      File(Platform.environment['AGP_INPUT']!).readAsStringSync(),
    ) as List;
    final output = <Json>[];
    for (final row in rows.cast<Json>()) {
      final store = MemoryStore.inMemory();
      try {
        final date = DateTime.utc(
          2055,
        ); // Deliberately unrelated to event time.
        await store.ingest(
          SourceInput(
            eventId: 'import',
            sourceId: 'archive',
            revision: 1,
            kind: SourceKind.transcript,
            content: row['text'] as String,
            recordedAt: date,
            ingestedAt: date,
            finalized: true,
          ),
        );
        final arms = <String, Json>{};
        for (final name in ['lexical', 'decision']) {
          final run = await MemoryRun.start(
            store,
            runId: name,
            readOnly: true,
            maxCalls: 5,
          );
          final found = await run.searchPassages(
            row['query'] as String,
            limit: 3,
            decisionTopic: name == 'decision' ? row['topic'] as String : null,
          );
          final hits = <Json>[];
          for (final hit in found.hits) {
            final ref = SourceRef(
              sourceId: 'archive',
              revision: 1,
              startUtf16: hit.start,
              endUtf16: hit.end,
            );
            expect((await run.openCitedPassage(ref))?.text, hit.text);
            hits.add({...hit.toJson(), 'source': ref.toJson()});
          }
          await run.finish();
          final searchBytes = utf8
              .encode(
                jsonEncode({'hits': hits, 'scan_limited': found.scanLimited}),
              )
              .length;
          final handoffBytes = utf8
              .encode(jsonEncode(hits.take(2).toList()))
              .length;
          expect(hits.length, lessThanOrEqualTo(3));
          expect(searchBytes, lessThanOrEqualTo(5600));
          expect(handoffBytes, lessThanOrEqualTo(2600));
          arms[name] = {
            'hits': hits,
            'bytes': searchBytes,
            'handoff_bytes': handoffBytes,
            'decision_slots': found.decisionPassages.length,
            'scan_limited': found.scanLimited,
          };
        }
        output.add({'id': row['id'], 'arms': arms});
      } finally {
        await store.close();
      }
    }
    File(Platform.environment['AGP_RAW']!)
        .writeAsStringSync(jsonEncode(output));
  });
}

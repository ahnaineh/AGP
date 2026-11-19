import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

typedef Json = Map<String, Object?>;
Json object(Object? value) => Map<String, Object?>.from(value as Map);

Future<void> installNotebook(MemoryStore store, Json input) async {
  final source = input['case'] as String;
  final run = await MemoryRun.start(store, runId: 'prepare-$source');
  await run.readSource(source);
  await run.readPage('index-$source');
  await run.commit(
    operationId: 'record-$source',
    pages: [
      PageDraft(
        id: 'index-$source',
        title: 'Meeting notes',
        reason: 'One original lead per recorded meeting',
        blocks: [
          for (final note in (input['notes'] as List).map(object))
            MemoryBlock(
              id: note['id'] as String,
              heading: note['heading'] as String,
              body: note['text'] as String,
              evidence: [
                SourceRef(
                  sourceId: source,
                  revision: 1,
                  startUtf16: note['start'] as int,
                  endUtf16: note['end'] as int,
                ),
              ],
            ),
        ],
      ),
    ],
  );
  await run.finish();
}

Future<Json> retrieve(MemoryStore store, String query) async {
  final run = await MemoryRun.start(
    store,
    runId: 'diagnostic',
    readOnly: true,
    maxCalls: 8,
  );
  final result = await run.searchPassages(query, limit: 3);
  final hits = <Json>[];
  for (final (index, hit) in result.hits.indexed) {
    final ref = SourceRef(
      sourceId: hit.source.sourceId,
      revision: hit.source.revision,
      startUtf16: hit.start,
      endUtf16: hit.end,
    );
    expect((await run.openCitedPassage(ref))?.text, hit.text);
    hits.add({'rank': index + 1, ...hit.toJson(), 'source': ref.toJson()});
  }
  await run.finish();
  final packet = {'hits': hits, 'scan_limited': result.scanLimited};
  final bytes = utf8.encode(jsonEncode(packet)).length;
  expect(hits.length, lessThanOrEqualTo(3));
  expect(bytes, lessThanOrEqualTo(5600));
  return {
    ...packet,
    'packet_bytes': bytes,
    'search_calls': 1,
    'integrity_reads': hits.length,
    'model_calls': 0,
  };
}

void main() {
  test('frozen blind inputs through production passage discovery', () async {
    final env = Platform.environment;
    final input = File(env['AGP_DIAGNOSTIC_INPUT']!);
    final scratch = Directory.systemTemp.createTempSync(
      'agp-diagnostic-store-',
    );
    final output = <Json>[];
    try {
      for (final row in (jsonDecode(await input.readAsString()) as List).map(
        object,
      )) {
        final id = row['case'] as String;
        final storePath = row['store_path'] as String?;
        final store = storePath == null
            ? MemoryStore.inMemory()
            : MemoryStore.open(
                File(storePath).copySync('${scratch.path}/$id.sqlite'),
              );
        try {
          final sourceId = storePath == null ? id : 'harborpulse-full-original';
          if (storePath == null) {
            final archiveDate = DateTime.parse(row['archive_date'] as String);
            await store.ingest(
              SourceInput(
                eventId: 'import-$id',
                sourceId: id,
                revision: 1,
                kind: SourceKind.userMessage,
                content: row['text'] as String,
                recordedAt: archiveDate,
                ingestedAt: archiveDate,
                finalized: true,
              ),
            );
            await installNotebook(store, row);
          }
          final source = (await store.readSource(sourceId))!;
          expect(source.input.revision, 1);
          expect(
            sha256.convert(utf8.encode(source.input.content)).toString(),
            row['source_sha256'],
          );
          final queries = object(row['queries']);
          output.add({
            'case': id,
            'source_sha256': row['source_sha256'],
            'arms': {
              for (final entry in queries.entries)
                entry.key: {
                  'query': entry.value,
                  ...await retrieve(store, entry.value as String),
                },
            },
          });
        } finally {
          await store.close();
        }
      }
      final file = File(env['AGP_DIAGNOSTIC_RAW']!);
      await file.create(exclusive: true);
      await file.writeAsString(jsonEncode(output));
    } finally {
      await scratch.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}

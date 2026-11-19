import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

typedef Json = Map<String, Object?>;

const packetBytes = 5600;
const sourceId = 'harborpulse-full-original';
const snapshots = {
  'full': '3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc',
  'pre-retrospective':
      'bc0865d7eee6e4dd761d4ea7050213e7f98ed4a4f53d402637b19606def65caf',
};

Json object(Object? value) => Map<String, Object?>.from(value as Map);

Future<Json> retrieve(
  MemoryStore store,
  String query, {
  required bool mixed,
  required int limit,
  required bool expandLast,
}) async {
  final run = await MemoryRun.start(
    store,
    runId: 'compare-${mixed ? 'mixed' : 'lexical'}',
    readOnly: true,
    maxCalls: limit + 4,
  );
  final stopwatch = Stopwatch()..start();
  final result = await run.searchPassages(
    query,
    limit: limit,
    includeNotebook: mixed,
  );
  stopwatch.stop();

  SourceRef reference(SourcePassage hit) => SourceRef(
    sourceId: hit.source.sourceId,
    revision: hit.source.revision,
    startUtf16: hit.start,
    endUtf16: hit.end,
  );

  Json wire(SourcePassage hit, int index) => {
    'passage_id': 'p${index + 1}',
    ...hit.toJson(),
    'source': reference(hit).toJson(),
    if (hit == result.notebookPassage) 'discovery': 'notebook_citation',
  };

  final hits = [
    for (final (index, hit) in result.hits.indexed) wire(hit, index),
  ];
  final packet = {'hits': hits, 'scan_limited': result.scanLimited};
  final bytes = utf8.encode(jsonEncode(packet)).length;
  expect(bytes, lessThanOrEqualTo(packetBytes));
  expect(hits, hasLength(lessThanOrEqualTo(limit)));
  SourcePassage? expanded;
  if (expandLast && hits.isNotEmpty) {
    // Identical rank-based policy in both arms, with no scoring data.
    final last = result.hits.last;
    expanded = await run.expandPassage(last);
  }
  final expansionWire = expanded == null ? null : wire(expanded, hits.length);
  if (expansionWire != null) {
    expect(
      utf8.encode(jsonEncode(expansionWire)).length,
      lessThan(packetBytes),
    );
  }
  for (final hit in [...result.hits, ?expanded]) {
    final reopened = await run.openCitedPassage(reference(hit));
    expect(reopened?.text, hit.text);
  }
  await run.finish();
  return {
    'route': mixed ? 'mixed' : 'previous',
    'passage_limit': limit,
    'tool_calls': expanded == null ? 1 : 2,
    'model_calls': 0,
    'lookup_us': stopwatch.elapsedMicroseconds,
    'packet_bytes': bytes,
    ...packet,
    if (expansionWire != null) ...{
      'expand_last': expansionWire,
      'expansion_bytes': utf8.encode(jsonEncode(expansionWire)).length,
    },
  };
}

Future<Json> compare(
  MemoryStore store,
  String history,
  String checkpoint,
  String id,
  String query, {
  required int limit,
  bool expandLast = false,
  Json? gold,
}) async {
  final routes = <Json>[];
  for (final mixed in [false, true]) {
    routes.add(
      await retrieve(
        store,
        query,
        mixed: mixed,
        limit: limit,
        expandLast: expandLast,
      ),
    );
  }
  return {
    'history': history,
    'checkpoint': checkpoint,
    'case': id,
    'query': query,
    'routes': routes,
    'gold': ?gold,
  };
}

Future<void> installExtract(MemoryStore store, SourceInput input) async {
  final run = await MemoryRun.start(store, runId: 'extract-${input.eventId}');
  await run.readSource(input.sourceId);
  final id = 'account-${input.sourceId}';
  await run.readPage(id);
  final ref = SourceRef(
    sourceId: input.sourceId,
    revision: input.revision,
    startUtf16: 0,
    endUtf16: input.content.length,
  );
  await run.commit(
    operationId: 'extract-${input.eventId}',
    pages: [
      PageDraft(
        id: id,
        title: input.sourceId,
        reason: 'Question-independent extract of the imported source',
        blocks: [
          MemoryBlock(
            id: 'extract',
            heading: 'Source extract',
            body: input.content,
            evidence: [ref],
          ),
        ],
      ),
    ],
  );
  await run.finish();
}

Future<List<Json>> replayFixture(File fixture) async {
  final data = object(jsonDecode(await fixture.readAsString()));
  final sources = {
    for (final item in data['sources'] as List)
      object(item)['event_id'] as String: SourceInput.fromJson(object(item)),
  };
  final questions = (data['questions'] as List).map(object);
  final store = MemoryStore.inMemory();
  try {
    final cells = <Json>[];
    for (final item in data['steps'] as List) {
      final step = object(item);
      final id = step['source_id'] as String?;
      switch (step['action']) {
        case 'ingest':
          final input = sources[step['event_id']]!;
          await store.ingest(input);
          await installExtract(store, input);
        case 'exclude':
          await store.excludeSource(id!, operationId: 'exclude-$id');
        case 'delete':
          await store.deleteSource(id!, operationId: 'delete-$id');
        case 'checkpoint':
          for (final question in questions.where(
            (q) => q['checkpoint'] == step['id'],
          )) {
            cells.add(
              await compare(
                store,
                data['id'] as String,
                step['id'] as String,
                question['id'] as String,
                question['query'] as String,
                limit: 3,
                gold: object(question['gold']),
              ),
            );
          }
        default:
          throw StateError('Unexpected fixture action');
      }
    }
    return cells;
  } finally {
    await store.close();
  }
}

void main() {
  test('one-call mixed vs previous on frozen snapshots and development histories', () async {
    final env = Platform.environment;
    final runRoot = env['AGP_CHRONOLOGY_RUN']!;
    final output = File(env['AGP_CHRONOLOGY_TRACE']!);
    final scratch = await Directory.systemTemp.createTemp('agp-mixed-');
    try {
      final cells = <Json>[];
      final storeHashes = <String, String>{};
      for (final MapEntry(key: snapshot, value: digest) in snapshots.entries) {
        final original = File('$runRoot/live/$snapshot/memory.sqlite');
        storeHashes[snapshot] = sha256
            .convert(await original.readAsBytes())
            .toString();
        final copy = await original.copy('${scratch.path}/$snapshot.sqlite');
        final store = MemoryStore.open(copy);
        try {
          final source = (await store.readSource(sourceId))!;
          expect(source.input.revision, 1);
          expect(source.generation, 1);
          expect(
            sha256.convert(utf8.encode(source.input.content)).toString(),
            digest,
          );
          expect(
            (await store.readNotebookPage('meeting-account:$sourceId'))?.health,
            EvidenceHealth.supported,
          );

          // Queries and observed first-call limits from the saved wire.
          final isFull = snapshot == 'full';
          cells.add(
            await compare(
              store,
              'HarborPulse',
              snapshot,
              'occurrence-observed',
              'HarborPulse demonstration',
              limit: isFull ? 3 : 1,
              expandLast: true,
            ),
          );
          if (isFull) {
            cells.add(
              await compare(
                store,
                'HarborPulse',
                snapshot,
                'original-target-observed',
                'original target HarborPulse demonstration',
                limit: 5,
              ),
            );
          }
          // Same broad query and budget on both source frontiers.
          cells.add(
            await compare(
              store,
              'HarborPulse',
              snapshot,
              'occurrence-broad',
              'HarborPulse demonstration',
              limit: 5,
              expandLast: true,
            ),
          );
        } finally {
          await store.close();
        }
      }
      final fixtures = env['AGP_EVAL_FIXTURES']!;
      for (final name in ['clinic-correction', 'museum-identifiers-privacy']) {
        cells.addAll(await replayFixture(File('$fixtures/$name.json')));
      }
      await output.create(exclusive: true);
      await output.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert({'snapshot_store_sha256': storeHashes, 'transcript_sha256': snapshots, 'search_packet_max_bytes': packetBytes, 'cells': cells})}\n',
        flush: true,
      );
    } finally {
      await scratch.delete(recursive: true);
    }
  });
}

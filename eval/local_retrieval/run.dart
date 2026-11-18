// Run with the pinned agp_memory_embeddings package configuration.
import 'dart:convert';
import 'dart:io';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:agp_memory_embeddings/agp_memory_embeddings.dart';

const generationId = 'harborpulse-local-e5-v1';
const limit = 20;
const candidateLimit = 100;
const rankConstant = 60;
const weight = 1.0;

Future<void> main(List<String> args) async {
  if (args.length != 4) {
    stderr.writeln(
      'Usage: run <packet.json> <install-root> <run-dir> <revision>',
    );
    exitCode = 64;
    return;
  }
  final [packetPath, installPath, output, revision] = args;
  final packetText = await File(packetPath).readAsString();
  final packet = jsonDecode(packetText) as Map<String, Object?>;
  if (packet['schema'] != 'harborpulse-local-retrieval-packet-v1') {
    throw const FormatException('Unsupported packet schema');
  }
  final database = File('$output/memory.sqlite');
  final traceFile = File('$output/trace.json');
  final resourcesFile = File('$output/resources.json');
  for (final file in [database, traceFile, resourcesFile]) {
    await file.create(exclusive: true);
  }
  final sources = (packet['sources'] as List<Object?>)
      .cast<Map<String, Object?>>();
  final cases = (packet['cases'] as List<Object?>).cast<Map<String, Object?>>();
  final resources = <String, Object?>{
    'dart': Platform.version,
    'os': Platform.operatingSystemVersion,
    'processors': Platform.numberOfProcessors,
    'input_utf8_bytes': sources.fold<int>(
      0,
      (sum, source) => sum + utf8.encode(source['text'] as String).length,
    ),
  };
  final elapsed = Stopwatch()..start();
  final results = [
    for (final query in cases) <String, Object?>{'id': query['id']},
  ];
  var store = MemoryStore.open(database);
  OnnxE5EmbeddingEncoder? encoder;
  try {
    resources['start'] = checkpoint();
    final meetings = <String>{};
    for (final source in sources) {
      final id = source['id'] as String;
      final time = DateTime.parse(source['recorded_at'] as String);
      final meetingId = source['meeting_id'] as String;
      if (meetings.add(meetingId)) {
        await store.putMeeting(
          Meeting(
            id: meetingId,
            title: meetingId,
            startedAt: time,
            timezone: 'UTC',
          ),
        );
      }
      await store.ingest(
        SourceInput(
          eventId: 'import-$id',
          sourceId: id,
          meetingId: meetingId,
          revision: 1,
          kind: SourceKind.transcript,
          content: source['text'] as String,
          recordedAt: time,
          ingestedAt: time,
          finalized: true,
        ),
      );
    }
    resources['ingest'] = checkpoint(elapsed);
    final timings = {
      for (final mode in RetrievalMode.values) mode.name: <int>[],
      'query_encode': <int>[],
    };
    Future<void> retrieve(
      int index,
      RetrievalMode mode, [
      ProfileVector? vector,
    ]) async {
      final watch = Stopwatch()..start();
      final result = await store.retrieve(
        cases[index]['query'] as String,
        mode: mode,
        queryVector: vector,
        limit: limit,
        candidateLimit: candidateLimit,
        rankConstant: rankConstant,
        lexicalWeight: weight,
        vectorWeight: weight,
      );
      timings[mode.name]!.add(watch.elapsedMicroseconds);
      if (result.mode != mode ||
          (mode == RetrievalMode.lexical
              ? result.coverage != null
              : result.coverage?.complete != true)) {
        throw StateError('Unexpected retrieval mode/index coverage');
      }
      results[index][mode.name] = [
        for (final hit in result.hits)
          {
            'source_id': hit.source.input.sourceId,
            'source_revision': hit.source.input.revision,
            'score': hit.score,
            'matching_chunks': [
              for (final chunk in hit.matchingChunks) chunk.toJson(),
            ],
          },
      ];
    }

    elapsed.reset();
    for (var i = 0; i < cases.length; i++) {
      await retrieve(i, RetrievalMode.lexical);
    }
    resources['lexical_replay'] = checkpoint(elapsed);
    resources['database_before_index_bytes'] = await settledDatabaseBytes(
      store,
      database,
    );
    store = MemoryStore.open(database);

    elapsed.reset();
    encoder = await OnnxE5EmbeddingEncoder.open(Directory(installPath));
    resources['encoder_open'] = checkpoint(elapsed);
    final measured = MeasuredEncoder(encoder);
    final manifest = LinuxX64E5Bundle.manifest;
    resources['installed_bundle_bytes'] = manifest.artifacts.values.fold<int>(
      0,
      (sum, pin) => sum + pin.bytes,
    );
    final batches = <Map<String, Object?>>[];
    elapsed.reset();
    IndexCoverage coverage;
    do {
      final previous = batches.lastOrNull;
      // Plan one large original at a time; the preparation cap is per batch.
      coverage = await buildEmbeddingBatch(
        store,
        generationId,
        measured,
        limit: packet['unit'] == 'meeting' ? 1 : 32,
      );
      if (!coverage.complete &&
          previous?['indexed_chunks'] == coverage.indexedChunks &&
          previous?['planned_sources'] == coverage.plannedSources) {
        throw StateError('Index build stalled');
      }
      batches.add(coverage.toJson());
      stderr.writeln(
        'Indexed ${coverage.indexed}/${coverage.eligible} sources',
      );
    } while (!coverage.complete);
    if (coverage.eligible != sources.length ||
        coverage.plannedChunks != coverage.indexedChunks ||
        measured.documentCalls != coverage.indexedChunks) {
      throw StateError('Incomplete or unexpected index build');
    }
    await store.activateEmbeddingGeneration(generationId);
    resources['build_and_activate'] = {
      ...checkpoint(elapsed),
      'batches': batches,
      'prepare_calls': measured.prepareCalls,
      'prepare_wall_us': measured.prepareTime.elapsedMicroseconds,
      'document_calls': measured.documentCalls,
      'document_wall_us': measured.documentTime.elapsedMicroseconds,
      'document_tokens': measured.documentTokens,
      'min_document_tokens': measured.minTokens,
      'max_document_tokens': measured.maxTokens,
    };
    resources['database_after_index_bytes'] = await settledDatabaseBytes(
      store,
      database,
    );
    store = MemoryStore.open(database);

    final active = await store.activeEmbeddingCoverage();
    if (active?.complete != true ||
        active!.generationId != generationId ||
        active.profileId != encoder.profile.id) {
      throw StateError('Complete generation was not active after reopen');
    }
    elapsed.reset();
    for (var i = 0; i < cases.length; i++) {
      final watch = Stopwatch()..start();
      final query = await encoder.encodeQuery(cases[i]['query'] as String);
      timings['query_encode']!.add(watch.elapsedMicroseconds);
      await retrieve(i, RetrievalMode.vector, query);
      await retrieve(i, RetrievalMode.hybrid, query);
    }
    resources['vector_and_hybrid_replay'] = checkpoint(elapsed);
    resources['serial_call_wall_us'] = timings;
    await traceFile.writeAsString(
      '${jsonEncode({
        'schema': 'harborpulse-local-retrieval-trace-v1',
        'packet_sha256': EmbeddingIndexStore.inputHash(packetText),
        'revision': revision,
        'coverage': active.toJson(),
        'embedding_profile': encoder.profile.toJson(),
        'bundle_manifest_id': manifest.id,
        'ranking': {'limit': limit, 'candidate_limit': candidateLimit, 'rank_constant': rankConstant, 'lexical_weight': weight, 'vector_weight': weight},
        'cases': results,
      })}\n',
    );
  } finally {
    try {
      await encoder?.dispose();
    } finally {
      await store.close();
    }
  }
  resources['shutdown'] = checkpoint();
  await resourcesFile.writeAsString('${jsonEncode(resources)}\n');
}

Map<String, int> checkpoint([Stopwatch? elapsed]) => {
  if (elapsed != null) 'wall_us': elapsed.elapsedMicroseconds,
  'rss_bytes': ProcessInfo.currentRss,
  'peak_rss_bytes_so_far': ProcessInfo.maxRss,
};

Future<int> settledDatabaseBytes(MemoryStore store, File database) async {
  await store.close();
  var bytes = await database.length();
  for (final suffix in ['-wal', '-shm', '-journal']) {
    final sidecar = File('${database.path}$suffix');
    if (await sidecar.exists()) bytes += await sidecar.length();
  }
  return bytes;
}

class MeasuredEncoder implements ChunkEmbeddingEncoder {
  MeasuredEncoder(this.encoder);

  final OnnxE5EmbeddingEncoder encoder;
  final prepareTime = Stopwatch();
  final documentTime = Stopwatch();
  int prepareCalls = 0;
  int documentCalls = 0;
  int documentTokens = 0;
  int? minTokens;
  int maxTokens = 0;

  @override
  EmbeddingProfile get profile => encoder.profile;

  @override
  Future<PreparedEmbeddingInput> prepareDocument(String originalChunk) async {
    prepareCalls++;
    prepareTime.start();
    try {
      return await encoder.prepareDocument(originalChunk);
    } finally {
      prepareTime.stop();
    }
  }

  @override
  Future<ChunkEncoding> encodePreparedDocument(
    PreparedEmbeddingInput input,
  ) async {
    documentCalls++;
    documentTokens += input.tokenCount;
    if (minTokens == null || input.tokenCount < minTokens!) {
      minTokens = input.tokenCount;
    }
    if (input.tokenCount > maxTokens) maxTokens = input.tokenCount;
    documentTime.start();
    try {
      return await encoder.encodePreparedDocument(input);
    } finally {
      documentTime.stop();
    }
  }

  @override
  Future<ProfileVector> encodeDocument(String text) async =>
      (await encodePreparedDocument(await prepareDocument(text))).vector;

  @override
  Future<ProfileVector> encodeQuery(String text) => encoder.encodeQuery(text);
}

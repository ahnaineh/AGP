import 'dart:io';
import 'dart:math';

import 'package:agp_memory/agp_memory.dart';
import 'package:agp_memory_embeddings/agp_memory_embeddings.dart';
import 'package:test/test.dart';

void main() {
  final installed = Platform.environment['AGP_E5_TEST_INSTALL'];
  final skip = installed == null
      ? 'Set AGP_E5_TEST_INSTALL to a provisioned directory'
      : false;
  const timeout = Timeout(Duration(minutes: 2));
  test(
    'installed E5 indexes prepared chunks and searches under its own profile',
    () async {
      final encoder = await OnnxE5EmbeddingEncoder.open(Directory(installed!));
      addTearDown(encoder.dispose);
      final store = MemoryStore.inMemory();
      addTearDown(store.close);
      const original = ' Friday launch 😀 مرحبا e\u0301\n<pad>\u0000';
      final prepared = await encoder.prepareDocument(original);
      expect(prepared.text, 'passage: $original');
      final encoded = await encoder.encodePreparedDocument(prepared);
      expect(encoded.preparedHash, prepared.hash);
      expect(encoded.tokenCount, prepared.tokenCount);
      expect(encoded.truncated, false);
      expect(encoded.vector.profileId, encoder.profile.id);
      final values = encoded.vector.values;
      expect(values, hasLength(384));
      expect(
        sqrt(values.fold(0.0, (sum, value) => sum + value * value)),
        closeTo(1, 1e-12),
      );
      final wrongCount = PreparedEmbeddingInput(
        text: prepared.text,
        tokenCount: prepared.tokenCount + 1,
        tokenizer: prepared.tokenizer,
        inputFormat: prepared.inputFormat,
      );
      await expectLater(
        encoder.encodePreparedDocument(wrongCount),
        throwsFormatException,
      );
      final now = DateTime.utc(2026, 11, 18);
      await store.ingest(
        SourceInput(
          eventId: 'native-e5-event',
          sourceId: 'native-e5-source',
          revision: 1,
          kind: SourceKind.userMessage,
          content: original,
          recordedAt: now,
          ingestedAt: now,
          finalized: true,
        ),
      );
      final coverage = await buildEmbeddingBatch(store, 'native-e5', encoder);
      expect(coverage.chunkAware && coverage.complete, true);
      expect(coverage.indexedChunks, 1);
      final query = await encoder.encodeQuery('Friday launch');
      expect(query.profileId, encoder.profile.id);
      expect(query.values, isNot(values));
      await store.activateEmbeddingGeneration('native-e5');
      final result = await store.retrieve(
        'Friday launch',
        mode: RetrievalMode.vector,
        queryVector: query,
        limit: 1,
      );
      expect(result.hits.single.source.input.sourceId, 'native-e5-source');
      final chunk = result.hits.single.matchingChunks.single;
      expect((chunk.start, chunk.end), (0, original.length));
    },
    skip: skip,
    timeout: timeout,
  );

  test(
    'native bridge drains admitted work and reopens with the same profile',
    () async {
      final root = Directory(installed!);
      final encoder = await OnnxE5EmbeddingEncoder.open(root, maxPending: 1);
      addTearDown(encoder.dispose);
      const query = 'Friday launch';
      final admitted = encoder.encodeQuery(query);
      final rejected = expectLater(
        encoder.encodeQuery(query),
        throwsStateError,
      );
      final closing = encoder.dispose();
      expect(encoder.dispose(), same(closing));
      await expectLater(encoder.prepareDocument(query), throwsStateError);
      await rejected;
      final vector = await admitted;
      await closing;
      expect(vector.values, hasLength(384));

      final reopened = await OnnxE5EmbeddingEncoder.open(root);
      addTearDown(reopened.dispose);
      expect(reopened.profile.id, encoder.profile.id);
      final afterReopen = await reopened.encodeQuery(query);
      expect(afterReopen.profileId, vector.profileId);
      expect(afterReopen.values, orderedEquals(vector.values));
    },
    skip: skip,
    timeout: timeout,
  );
}

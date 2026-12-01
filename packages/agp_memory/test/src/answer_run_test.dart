import 'package:agp_memory/agp_memory.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:test/test.dart';

import 'memory_store_test.dart' as f;

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  late MemoryStore store;
  setUp(() => store = MemoryStore.inMemory());
  tearDown(() => store.close());

  test(
    'a summary read records its sources; withdrawing one stops the run',
    () async {
      final source = f.source();
      await store.ingest(source);
      await store.commit(f.change('a', [f.page('a')]));
      final run = await AnswerRun.start(store, runId: 'r');
      expect(await run.readNotesPage('a'), isNotNull);
      expect(
        run.delivered(
          SourceRef(sourceId: source.sourceId, revision: source.revision),
        ),
        isTrue,
      );
      await run.checkpoint();
      await store.deleteSource(source.sourceId, operationId: 'gone');
      await expectLater(run.checkpoint(), f.error('evidence_withdrawn'));
    },
  );
}

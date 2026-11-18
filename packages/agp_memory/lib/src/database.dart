import 'package:drift/drift.dart';

part 'database.g.dart';

@DriftDatabase(include: {'store.drift'})
class MemoryDatabase extends _$MemoryDatabase {
  MemoryDatabase(super.executor);

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement('INSERT INTO store_meta (id) VALUES (1)');
    },
    onUpgrade: (m, from, to) async {
      if (from >= 1 && from < 5 && to == 5) {
        if (from == 1) {
          await m.createTable(embeddingProfiles);
          await m.createTable(embeddingGenerations);
          await m.createTable(embeddingVectors);
          await m.createTable(embeddingActive);
          await m.createIndex(embeddingVectorsBySource);
        }
        if (from < 3) {
          await m.createTable(embeddingManifests);
          await m.createTable(embeddingChunks);
          await m.createIndex(embeddingManifestsBySource);
        }
        if (from < 4) await m.createTable(synthesisState);
        await m.createTable(synthesisProgress);
      } else {
        throw StateError('No migration exists from schema $from to $to');
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA busy_timeout = 5000');
    },
  );
}

import 'package:drift/drift.dart';

part 'database.g.dart';

@DriftDatabase(include: {'store.drift'})
class MemoryDatabase extends _$MemoryDatabase {
  MemoryDatabase(super.executor);

  @override
  int get schemaVersion => 7;

  Future<void> _initializeArchiveIdentity() => customStatement(
    'INSERT INTO archive_identity VALUES (1, lower(hex(randomblob(16))))',
  );

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await customStatement('INSERT INTO store_meta (id) VALUES (1)');
      await _initializeArchiveIdentity();
    },
    onUpgrade: (m, from, to) async {
      if (from >= 1 && from < 7 && to == 7) {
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
        if (from < 5) await m.createTable(synthesisProgress);
        if (from < 6) {
          await m.createTable(archiveIdentity);
          await _initializeArchiveIdentity();
        }
        await m.createTable(synthesisStageAdmissions);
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

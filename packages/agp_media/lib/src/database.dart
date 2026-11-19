import 'package:drift/drift.dart';

part 'database.g.dart';

@DriftDatabase(include: {'media.drift'})
class MediaDatabase extends _$MediaDatabase {
  MediaDatabase(super.executor);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (migrator, from, to) async {
      if (from == 1) await migrator.createTable(trackRuns);
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA synchronous = FULL');
      await customStatement('PRAGMA busy_timeout = 5000');
    },
  );
}

import 'package:drift/drift.dart';

part 'database.g.dart';

@DriftDatabase(include: {'media.drift'})
class MediaDatabase extends _$MediaDatabase {
  MediaDatabase(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (_) async {
      await customStatement('PRAGMA synchronous = FULL');
      await customStatement('PRAGMA busy_timeout = 5000');
    },
  );
}

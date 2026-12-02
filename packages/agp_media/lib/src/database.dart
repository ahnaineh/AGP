import 'package:drift/drift.dart';

part 'database.g.dart';

@DriftDatabase(include: {'media.drift'})
class MediaDatabase extends _$MediaDatabase {
  MediaDatabase(super.executor);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (_, from, to) async =>
        throw StateError('No media schema migration exists from $from to $to'),
    beforeOpen: (_) async {
      await customStatement('PRAGMA synchronous = FULL');
      await customStatement('PRAGMA busy_timeout = 5000');
    },
  );
}

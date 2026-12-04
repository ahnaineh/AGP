import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'memory_store_test.dart' as f;

void main() {
  test('close releases the archive file before it returns', () async {
    final dir = await Directory.systemTemp.createTemp('agp-archive-close-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/memory.sqlite');
    for (var round = 0; round < 20; round++) {
      final store = MemoryStore.open(file);
      await store.ingest(f.source(event: 'event-$round', revision: round + 1));
      await store.close();
      // A leaked handle still holds the exclusive SQLite lock. With no busy
      // timeout, a second connection fails at once instead of waiting.
      final probe = sqlite3.open(file.path);
      try {
        probe.execute('PRAGMA busy_timeout = 0');
        probe.execute('BEGIN EXCLUSIVE');
        probe.execute('COMMIT');
      } finally {
        probe.close();
      }
      // Windows refuses to rename a file that any handle still holds.
      final moved = await file.rename('${file.path}.moved');
      await moved.rename(file.path);
    }
  });

  test('a store closed before its first query releases the file', () async {
    final dir = await Directory.systemTemp.createTemp('agp-archive-close-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/memory.sqlite');
    final first = MemoryStore.open(file);
    await first.sequence;
    await first.close();
    final unused = MemoryStore.open(file);
    await unused.close();
    final moved = await file.rename('${file.path}.moved');
    await moved.rename(file.path);
  });
}

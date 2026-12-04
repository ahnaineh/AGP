import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/workspace_resources.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;

/// Renames [dir] away and back. Windows refuses while any file inside it is
/// open, so this fails if close left a handle behind.
Future<void> expectNothingOpenIn(Directory dir) async {
  expect(WorkspaceResources.heldIn(dir), isEmpty);
  final moved = await dir.rename('${dir.path}-moved');
  await moved.rename(dir.path);
}

void main() {
  test(
    'a closed workspace holds no files and reopens within two seconds',
    () async {
      final dir = await Directory.systemTemp.createTemp('agp-reopen-');
      var c = await DesktopController.open(dir);
      addTearDown(() async {
        await c.close();
        await dir.delete(recursive: true);
      });
      c.configure(offlineProvider());
      await c.seedSynthetic();
      final meeting = c.meetings.single.id;
      for (var round = 1; round <= 3; round++) {
        // Touch every store a restart test uses: chat, archive, notes,
        // personal memory and the usage ledger.
        c.setPersonalMemoryEnabled(true);
        c.personalMemory.save(statement: 'I travel by bus, round $round.');
        c.notes.addUser(meeting, 'note-$round', 'Reserve the projector.');
        var requests = 0;
        await c.ask(
          'Look up my arrangement',
          client: MockClient((_) async {
            if (++requests == 1) {
              return openAiResponse(
                call('agp_personal_search', {'query': 'travel'}, 'search'),
              );
            }
            return openAiResponse(
              message(
                jsonEncode({'answer': 'By bus.', 'citations': <String>[]}),
              ),
            );
          }),
        );
        expect(c.turns.last.status, RunStatus.succeeded);
        expect(WorkspaceResources.heldIn(dir), isNotEmpty);

        await c.close();
        await expectNothingOpenIn(dir);

        final reopening = Stopwatch()..start();
        c = await DesktopController.open(dir);
        expect(reopening.elapsed, lessThan(const Duration(seconds: 2)));
        c.configure(offlineProvider());
        expect(c.turns, hasLength(round));
        expect(c.notes.list(meeting), hasLength(round));
      }
    },
  );

  for (final store in [
    'memory.sqlite',
    'chat.sqlite',
    'meeting-notes.sqlite',
    'personal-memory.sqlite',
  ]) {
    test('a $store held by another connection fails open at once', () async {
      final dir = await Directory.systemTemp.createTemp('agp-reopen-held-');
      addTearDown(() => dir.delete(recursive: true));
      final first = await DesktopController.open(dir);
      await first.seedSynthetic();
      await first.close();
      // A handle that outlived its store keeps its lock. Opening must fail
      // quickly and release everything, not wait until a test times out.
      final held = sqlite3.open(p.join(dir.path, store));
      try {
        held.execute('PRAGMA locking_mode = EXCLUSIVE');
        held.execute('BEGIN EXCLUSIVE');
        held.execute('COMMIT');
        final opening = Stopwatch()..start();
        await expectLater(DesktopController.open(dir), throwsA(anything));
        expect(opening.elapsed, lessThan(const Duration(seconds: 3)));
        expect(WorkspaceResources.heldIn(dir), isEmpty);
      } finally {
        held.close();
      }
      final reopened = await DesktopController.open(dir);
      expect(reopened.meetings, hasLength(1));
      await reopened.close();
      await expectNothingOpenIn(dir);
    });
  }
}

import 'dart:io';

import 'package:agp/main.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('startup shows update instructions for a newer notebook', (
    tester,
  ) async {
    final support = Directory.systemTemp.createTempSync('agp-startup-');
    addTearDown(() => support.deleteSync(recursive: true));
    final workspace = Directory(p.join(support.path, 'workspace-v1'))
      ..createSync();
    final file = File(p.join(workspace.path, 'memory.sqlite'));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathProvider,
      (call) async {
        expect(call.method, 'getApplicationSupportDirectory');
        return support.path;
      },
    );

    await tester.runAsync(() async {
      final store = MemoryStore.open(file);
      try {
        await store.sequence;
      } finally {
        await store.close();
      }
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('PRAGMA user_version = ${archiveFormatVersion + 1}');
      } finally {
        raw.close();
      }
      await launchDesktop();
    });
    await tester.pumpAndSettle();

    expect(find.text('Workspace unavailable'), findsOneWidget);
    expect(
      find.text(
        'This notebook was created by a newer version of AGP. '
        'Update AGP to open it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('check disk space'), findsNothing);
    // The fix is a newer Duo, so the screen offers the update check.
    expect(find.text('Check for updates'), findsOneWidget);
  });
}

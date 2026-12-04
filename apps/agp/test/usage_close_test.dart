import 'dart:async';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp/workspace_store_paths.dart' show UnsafeWorkspacePath;
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// Holds every generation lookup open until the request is aborted.
class _HeldLookups extends http.BaseClient {
  int started = 0, aborted = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    started++;
    if (request case http.Abortable(:final abortTrigger?)) {
      await abortTrigger;
      aborted++;
      throw http.RequestAbortedException(request.url);
    }
    return Completer<http.StreamedResponse>().future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final credential = ProviderCredential(
    LiveProvider.openrouter,
    'fixture-close-router-key',
    usageScope: 'fixture-connection',
  );

  void pending(DesktopUsage ledger, http.Client client, int count) {
    for (var i = 0; i < count; i++) {
      ledger.begin(
        LiveProvider.openrouter,
        'openai/gpt-5-mini',
        UsageFeature.chat,
      )!(
        false,
        const ProviderUsage(cost: .01).withOpenRouterReceipt(
          credential,
          'gen-close-$i',
          lookup: true,
          successfulBody: false,
          transport: client,
        ),
      );
    }
  }

  /// A report reader in a snapshot plus another connection holding the write
  /// lock, as a second process or a stalled reader can on Windows.
  (Database, Database) holdLedger(String path) {
    final reader = sqlite3.open(path, mode: OpenMode.readOnly)
      ..execute('BEGIN')
      ..select('SELECT count(*) FROM provider_usage');
    final writer = sqlite3.open(path)..execute('BEGIN IMMEDIATE');
    return (reader, writer);
  }

  test('closing with pending receipts and open readers is immediate', () async {
    final dir = Directory.systemTemp.createTempSync('agp-usage-close-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final client = _HeldLookups();
    final ledger = DesktopUsage(dir);
    pending(ledger, client, 3);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(client.started, 1);
    final report = ledger.reportAsync(
      from: DateTime(2020),
      through: DateTime(2040),
    );
    final (reader, writer) = holdLedger(
      p.join(dir.path, DesktopUsage.fileName),
    );

    final clock = Stopwatch()..start();
    ledger.dispose();
    clock.stop();
    expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(client.aborted, 1);
    // A closed ledger never opens its file again.
    expect(
      () => ledger.report(from: DateTime(2020), through: DateTime(2040)),
      throwsStateError,
    );
    await expectLater(
      ledger.reportAsync(from: DateTime(2020), through: DateTime(2040)),
      throwsStateError,
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(client.started, 1);

    writer
      ..execute('ROLLBACK')
      ..close();
    reader
      ..execute('COMMIT')
      ..close();
    expect((await report).total.pendingCosts, 3);
    final reopened = DesktopUsage(dir);
    addTearDown(reopened.dispose);
    final total = reopened
        .report(from: DateTime(2020), through: DateTime(2040))
        .total;
    expect(total.pendingCosts, 0);
    expect(total.unknownCosts, 3);
  });

  test(
    'a workspace with pending receipts and a report reader reopens',
    () async {
      final dir = Directory.systemTemp.createTempSync('agp-usage-reopen-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final client = _HeldLookups();
      var app = await DesktopController.open(dir);
      pending(app.usage, client, 2);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final report = app.usage.reportAsync(
        from: DateTime(2020),
        through: DateTime(2040),
      );
      final (reader, writer) = holdLedger(
        p.join(dir.path, DesktopUsage.fileName),
      );

      final clock = Stopwatch()..start();
      await app.close();
      clock.stop();
      expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(client.aborted, 1);
      // A Usage page refresh after close must not reopen the file.
      final closed = app.usage;
      await expectLater(
        closed.reportAsync(from: DateTime(2020), through: DateTime(2040)),
        throwsStateError,
      );
      writer
        ..execute('ROLLBACK')
        ..close();
      reader
        ..execute('COMMIT')
        ..close();
      await report;

      app = await DesktopController.open(dir)
          .timeout(const Duration(seconds: 10));
      addTearDown(app.close);
      final total = app.usage
          .report(from: DateTime(2020), through: DateTime(2040))
          .total;
      expect(total.pendingCosts, 0);
      expect(total.unknownCosts, 2);
      expect(client.started, 1);
    },
  );

  test('a linked usage ledger blocks opening the workspace', () async {
    if (Platform.isWindows) return;
    final dir = Directory.systemTemp.createTempSync('agp-usage-link-');
    final outside = Directory.systemTemp.createTempSync('agp-usage-outside-');
    addTearDown(() {
      dir.deleteSync(recursive: true);
      outside.deleteSync(recursive: true);
    });
    final target = File(p.join(outside.path, 'elsewhere.sqlite'))
      ..writeAsStringSync('');
    Link(p.join(dir.path, DesktopUsage.fileName)).createSync(target.path);
    await expectLater(
      DesktopController.open(dir),
      throwsA(isA<UnsafeWorkspacePath>()),
    );
    expect(target.lengthSync(), 0);
  });
}

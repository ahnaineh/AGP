import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// Debug accounting for the files a workspace keeps open, and test-only
/// timing of the steps that open and close it.
///
/// On Windows, a handle that outlives `DesktopController.close` locks its
/// file: the next open of the same workspace waits on it, and deleting the
/// folder fails. Handle counts are kept only in debug builds, so tests can
/// assert that nothing in a workspace is still open after close.
abstract final class WorkspaceResources {
  /// When set (tests set it in `flutter_test_config.dart`), each open and
  /// close step, and each SQLite statement in the workspace stores, that
  /// takes at least [slow] is printed with its name. A test that times out
  /// then names the step or statement that held it up.
  static bool traceSlowSteps = false;
  static const slow = Duration(seconds: 1);

  static final _held = <String, int>{};

  static String _key(String path) => p.normalize(p.absolute(path));

  /// Records that [path] (a file or a named worker inside the workspace) was
  /// opened. Debug builds only.
  static void opened(String path) {
    assert(() {
      _held.update(_key(path), (n) => n + 1, ifAbsent: () => 1);
      return true;
    }());
  }

  /// Records that a handle to [path] was closed. Debug builds only.
  static void closed(String path) {
    assert(() {
      final key = _key(path);
      final n = (_held[key] ?? 0) - 1;
      if (n > 0) {
        _held[key] = n;
      } else {
        _held.remove(key);
      }
      return true;
    }());
  }

  /// The paths under [workspace] that are still open, with handle counts.
  /// Always empty in release builds.
  static Map<String, int> heldIn(Directory workspace) {
    final root = _key(workspace.path);
    return {
      for (final MapEntry(:key, :value) in _held.entries)
        if (p.isWithin(root, key)) p.relative(key, from: root): value,
    };
  }

  /// Runs one open or close step and reports it when it is slow.
  static Future<T> step<T>(String name, FutureOr<T> Function() run) async {
    if (!traceSlowSteps) return await run();
    final watch = Stopwatch()..start();
    try {
      return await run();
    } finally {
      _report('step $name', watch.elapsed);
    }
  }

  static void _report(String what, Duration took) {
    if (took < slow) return;
    debugPrint('[agp workspace] slow $what: ${took.inMilliseconds} ms');
  }

  /// Reports slow statements on [db], a connection to [store]. Safe to call
  /// on any isolate: it reads no state from the isolate that opened it.
  /// Does nothing when the SQLite library was built without tracing (some
  /// Linux system libraries); the bundled Windows library supports it.
  static void traceStatements(Database db, String store) {
    try {
      _traceStatements(db, store);
    } on UnsupportedError {
      // Tracing is a diagnostic; it never stops a store from opening.
    }
  }

  static void _traceStatements(Database db, String store) {
    final started = <int, String?>{};
    db.trace = SqliteTraceCallback((event) {
      switch (event) {
        case SqliteTraceStatement(:final statementAddress, :final sql):
          started[statementAddress] = sql;
        case SqliteTraceProfile(:final statementAddress, :final duration):
          final sql = started.remove(statementAddress);
          if (duration >= slow) {
            // Statement text only: parameters are not expanded, so no
            // workspace content is printed.
            final text = (sql ?? '<internal>').replaceAll(RegExp(r'\s+'), ' ');
            debugPrint(
              '[agp workspace] slow sqlite in $store: '
              '${duration.inMilliseconds} ms: '
              '${text.length > 120 ? '${text.substring(0, 120)}…' : text}',
            );
          }
        default:
          break;
      }
      return 0;
    }, row: false);
  }

  /// [traceStatements] for SQLite connections opened by the workspace, when
  /// tracing is on.
  static void watch(Database db, String store) {
    if (traceSlowSteps) traceStatements(db, store);
  }
}

/// Database setup for the archive's background isolate, which cannot read
/// [WorkspaceResources.traceSlowSteps]; pass it only when tracing is on.
void traceArchiveStatements(Database db) =>
    WorkspaceResources.traceStatements(db, 'memory.sqlite');

/// Database setup for the chat store; see [traceArchiveStatements].
void traceChatStatements(Database db) =>
    WorkspaceResources.traceStatements(db, 'chat.sqlite');

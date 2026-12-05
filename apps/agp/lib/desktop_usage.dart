import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'workspace_resources.dart';

part 'desktop_usage_pricing.dart';
part 'desktop_usage_receipts.dart';

class UsageTotals {
  int requests = 0, failures = 0, inProgress = 0;
  int pendingCosts = 0, unknownCosts = 0, estimatedCosts = 0;
  int _priced = 0;
  int typedCosts = 0;
  int tokenReports = 0, inputReports = 0, outputReports = 0;
  int tokens = 0, input = 0, cacheRead = 0, cacheWrite = 0, output = 0;
  double audioSeconds = 0, knownSpend = 0, unallocatedSpend = 0;

  /// Web search credits (Tavily), and how many searches reported them.
  double searchCredits = 0;
  int searchReports = 0;
  double? cacheSavings;
  final typeCosts = List<double>.filled(4, 0);

  int get uncachedInput => input - cacheRead - cacheWrite;
  bool get incompleteCost =>
      unknownCosts > 0 || pendingCosts > 0 || inProgress > 0;
  bool get approximateCost => incompleteCost || estimatedCosts > 0;
  double? get cost {
    return requests > 0 && _priced == 0 ? null : knownSpend;
  }

  void _add(Row row) {
    requests += row['requests'] as int;
    failures += row['failures'] as int;
    inProgress += row['in_progress'] as int;
    pendingCosts += row['pending_costs'] as int;
    _priced += row['priced'] as int;
    unknownCosts += row['unknown_costs'] as int;
    estimatedCosts += row['estimated_costs'] as int;
    typedCosts += row['typed_costs'] as int;
    tokenReports += row['token_reports'] as int;
    inputReports += row['input_reports'] as int;
    outputReports += row['output_reports'] as int;
    tokens += row['tokens'] as int;
    input += row['input'] as int;
    cacheRead += row['cache_read'] as int;
    cacheWrite += row['cache_write'] as int;
    output += row['output'] as int;
    audioSeconds += (row['audio_seconds'] as num).toDouble();
    searchCredits += (row['search_credits'] as num).toDouble();
    searchReports += row['search_reports'] as int;
    knownSpend += (row['cost'] as num).toDouble();
    unallocatedSpend += (row['unallocated'] as num).toDouble();
    if (row['cache_savings'] case final num savings) {
      cacheSavings = (cacheSavings ?? 0) + savings;
    }
    for (var i = 0; i < typeCosts.length; i++) {
      typeCosts[i] += (row['type_$i'] as num).toDouble();
    }
  }
}

class UsageReport {
  final total = UsageTotals();
  int? oldestMillis;
  final providers = <LiveProvider, UsageTotals>{};
  final models = <(LiveProvider, String), UsageTotals>{};
  final features = <UsageFeature, UsageTotals>{};
  final days = <String, UsageTotals>{};
  final providerDays = <(LiveProvider, String), UsageTotals>{};
}

/// A workspace-owned ledger with no request or response payload columns.
class DesktopUsage extends ChangeNotifier {
  DesktopUsage(
    Directory workspace, {
    DateTime Function()? now,
    Duration Function()? elapsed,
  }) : _path = p.join(workspace.path, fileName),
       _now = now ?? DateTime.now {
    final stopwatch = Stopwatch()..start();
    _elapsed = elapsed ?? (() => stopwatch.elapsed);
    _receiptEpoch = _now().subtract(_elapsed());
  }

  static const fileName = 'provider-usage.sqlite';
  final String _path;
  final DateTime Function() _now;
  Database? _database;
  bool _closed = false;
  bool writeFailed = false;
  bool _notificationPending = false;
  late final Duration Function() _elapsed;
  late final DateTime _receiptEpoch;
  final _receiptQueues = <String, _ReceiptQueue>{};
  final _lateConnections = <int, String?>{};
  // Deleted connections matter only while a request could still complete.
  final _deletedConnections = <String>{};
  final _inFlight = <int>{};
  Timer? _checkpointTimer;
  @visibleForTesting
  int get retainedDeletedConnections => _deletedConnections.length;
  int _generation = 0, _revision = 0;
  int get revision => _revision;
  int get resetRevision => _generation;
  final _limits =
      <
        LiveProvider,
        ({String model, DateTime at, ProviderRateLimits values})
      >{};
  ({String model, DateTime at, ProviderRateLimits values})? rateLimits(
    LiveProvider provider,
  ) => _limits[provider];

  void openExistingLedger() {
    if (_closed || !File(_path).existsSync()) return;
    try {
      _db;
    } on SqliteException {
      writeFailed = true;
      _changed();
    }
  }

  Database get _db {
    // A closed ledger must not reopen its file behind the workspace's back.
    if (_closed) throw StateError('The usage ledger is closed.');
    return _database ??= _open();
  }

  void _forgetDeletedConnections() {
    if (_inFlight.isEmpty && _lateConnections.isEmpty) {
      _deletedConnections.clear();
    }
  }

  Database _open() {
    final db = sqlite3.open(_path);
    WorkspaceResources.opened(_path);
    WorkspaceResources.watch(db, fileName);
    try {
      db.execute('''
        PRAGMA busy_timeout = 2000;
        PRAGMA journal_mode = WAL;
        PRAGMA secure_delete = ON;
        CREATE TABLE IF NOT EXISTS provider_usage (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          occurred_ms INTEGER NOT NULL,
          provider TEXT NOT NULL,
          model TEXT NOT NULL,
          feature TEXT NOT NULL,
          success INTEGER NOT NULL DEFAULT 0,
          state TEXT NOT NULL DEFAULT 'complete',
          generation_hash TEXT,
          cost_authority INTEGER NOT NULL DEFAULT 0,
          input_tokens INTEGER,
          cache_read_tokens INTEGER,
          cache_write_tokens INTEGER,
          output_tokens INTEGER,
          total_tokens INTEGER,
          audio_seconds REAL,
          reported_audio INTEGER,
          cost REAL,
          estimated INTEGER NOT NULL DEFAULT 0,
          cache_savings REAL,
          input_cost REAL,
          read_cost REAL,
          write_cost REAL,
          output_cost REAL
        );
        CREATE INDEX IF NOT EXISTS provider_usage_time
          ON provider_usage(occurred_ms);
      ''');
      // Added with web search; older ledgers gain the column in place.
      final columns = {
        for (final row in db.select('PRAGMA table_info(provider_usage)'))
          row['name'],
      };
      if (!columns.contains('search_credits')) {
        db.execute('ALTER TABLE provider_usage ADD COLUMN search_credits REAL');
      }
      db.execute("""
        CREATE UNIQUE INDEX IF NOT EXISTS provider_usage_generation_hash
          ON provider_usage(generation_hash) WHERE generation_hash IS NOT NULL;
        UPDATE provider_usage SET state = 'complete', cost = NULL, estimated = 0,
          cost_authority = 0, cache_savings = NULL, input_cost = NULL,
          read_cost = NULL, write_cost = NULL, output_cost = NULL
        WHERE state = 'reconciling';
        UPDATE provider_usage SET state = 'complete' WHERE state = 'active';
      """);
      return db;
    } catch (_) {
      db.close();
      WorkspaceResources.closed(_path);
      rethrow;
    }
  }

  void _changed() {
    _revision++;
    if (_notificationPending) return;
    _notificationPending = true;
    // Settings can attach or detach listeners while an async request ends.
    Future<void>.microtask(() {
      _notificationPending = false;
      if (!_closed) notifyListeners();
    });
  }

  CompleteProviderUsage? begin(
    LiveProvider provider,
    String model,
    UsageFeature feature, {
    double? audioUsdPerMinute,
  }) {
    if (_closed) return null;
    final generation = _generation;
    final occurredAt = _now();
    final dispatchedAt = _elapsed();
    late final int id;
    try {
      _db.execute(
        'INSERT INTO provider_usage (occurred_ms, provider, model, feature, state) '
        "VALUES (?, ?, ?, ?, 'active')",
        [occurredAt.millisecondsSinceEpoch, provider.name, model, feature.name],
      );
      id = _db.lastInsertRowId;
      _inFlight.add(id);
      _changed();
    } on SqliteException {
      writeFailed = true;
      _changed();
      return null;
    }
    void record(bool success, ProviderUsage usage, {double? audioSeconds}) {
      if (_closed || generation != _generation) return;
      if (usage.rateLimits case final limits?) {
        _limits[provider] = (model: model, at: _now(), values: limits);
      }
      final receipt = usage.generation;
      final deleted = _deletedConnections.contains(
        receipt?.connectionId ?? usage.pendingConnectionId,
      );
      final pending =
          !deleted && (usage.reconciliation != null || receipt?.lookup == true);
      final discard =
          deleted && (usage.reconciliation != null || receipt?.lookup == true);
      final hash = receipt == null ? null : _generationHash(receipt);
      final validCache =
          usage.inputTokens != null &&
          (usage.cacheReadTokens ?? 0) + (usage.cacheWriteTokens ?? 0) <=
              usage.inputTokens!;
      final sent = usage.audioSeconds ?? (success ? audioSeconds : null);
      final billable = success || usage.hasReportedUsage;
      final cost = _calculateCost(
        provider,
        model,
        usage,
        occurredAt: occurredAt,
        billable: billable,
        validCache: validCache,
        audioSeconds: sent,
        audioUsdPerMinute: audioUsdPerMinute,
      );
      try {
        if (receipt != null &&
            _recordDuplicate(
              id,
              success,
              usage,
              receipt,
              hash!,
              dispatchedAt,
              pending: pending,
              discard: discard,
            )) {
          _changed();
          return;
        }
        _db.execute(
          """
          UPDATE provider_usage SET success = ?, state = ?,
            generation_hash = ?, cost_authority = ?,
            input_tokens = ?, cache_read_tokens = ?,
            cache_write_tokens = ?, output_tokens = ?, total_tokens = ?,
            audio_seconds = ?, reported_audio = ?, cost = ?, estimated = ?,
            cache_savings = ?, input_cost = ?, read_cost = ?, write_cost = ?, output_cost = ?,
            search_credits = ?
          WHERE id = ?
        """,
          [
            success ? 1 : 0,
            pending ? 'reconciling' : 'complete',
            hash,
            discard ? 0 : receipt?.authority.index ?? 0,
            usage.inputTokens,
            validCache ? usage.cacheReadTokens : null,
            validCache ? usage.cacheWriteTokens : null,
            usage.outputTokens,
            usage.totalTokens,
            sent,
            usage.audioSeconds == null ? 0 : 1,
            if (discard ||
                (usage.cost == null &&
                    (pending || (usage.unconfirmedCharge && !billable)))) ...[
              null,
              0,
              null,
              null,
              null,
              null,
              null,
            ] else ...[
              cost.total,
              cost.estimated || usage.unconfirmedCharge ? 1 : 0,
              cost.savings,
              ...cost.types,
            ],
            usage.searchCredits,
            id,
          ],
        );
        if (receipt?.lookup == true && pending) {
          _enqueueReceipt(id, receipt!, dispatchedAt);
        }
        _changed();
      } on SqliteException {
        writeFailed = true;
        _changed();
        return;
      }
      if (usage.reconciliation case final followUp? when pending) {
        _lateConnections[id] =
            receipt?.connectionId ?? usage.pendingConnectionId;
        unawaited(() async {
          ProviderUsage? late;
          try {
            late = await followUp();
          } catch (_) {
            // A response that never arrived supplied no billing details.
          }
          if (_closed ||
              generation != _generation ||
              !_lateConnections.containsKey(id)) {
            return;
          }
          _lateConnections.remove(id);
          if (receipt == null || late?.generation != null) {
            record(
              success,
              late ?? const ProviderUsage(unconfirmedCharge: true),
              audioSeconds: audioSeconds,
            );
          }
          _forgetDeletedConnections();
        }());
      }
    }

    void complete(bool success, ProviderUsage usage, {double? audioSeconds}) {
      try {
        record(success, usage, audioSeconds: audioSeconds);
      } finally {
        _inFlight.remove(id);
        if (!_closed) _forgetDeletedConnections();
      }
    }

    return complete;
  }

  // Synchronous snapshots remain useful to the ledger's offline callers.
  UsageReport report({
    required DateTime from,
    required DateTime through,
    LiveProvider? provider,
  }) => _readUsage(_db, from: from, through: through, provider: provider);

  Future<UsageReport> reportAsync({
    required DateTime from,
    required DateTime through,
    LiveProvider? provider,
  }) {
    if (_closed) {
      return Future.error(StateError('The usage ledger is closed.'));
    }
    // Initialize or migrate the file once on the writer connection.
    _db;
    return _readUsageAsync(_path, from, through, provider);
  }

  /// Data reset entry point. In-flight completions cannot recreate deleted rows.
  void clear() {
    _db.execute('DELETE FROM provider_usage');
    _db.execute('PRAGMA wal_checkpoint(TRUNCATE);');
    _generation++;
    _clearReceiptQueues();
    _limits.clear();
    writeFailed = false;
    _changed();
  }

  /// Stops reconciliation and closes the file before returning. Close never
  /// waits: lookups are aborted, the checkpoint retry is abandoned, and a
  /// reader or another writer cannot stall the final update.
  void close() {
    if (_closed) return;
    _closed = true;
    _clearReceiptQueues();
    _inFlight.clear();
    _deletedConnections.clear();
    final db = _database;
    _database = null;
    if (db == null) return;
    try {
      db.execute('PRAGMA busy_timeout = 0');
      db.execute("""
        UPDATE provider_usage SET state = 'complete', cost = NULL, estimated = 0,
          cost_authority = 0, cache_savings = NULL, input_cost = NULL,
          read_cost = NULL, write_cost = NULL, output_cost = NULL
        WHERE state = 'reconciling'
      """);
    } on SqliteException {
      // Startup clears pending rows if closing could not write the ledger.
    } finally {
      db.close();
      WorkspaceResources.closed(_path);
    }
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }
}

Future<UsageReport> _readUsageAsync(
  String path,
  DateTime from,
  DateTime through,
  LiveProvider? provider,
) => Isolate.run(() {
  final reader = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    reader.execute('PRAGMA busy_timeout = 2000;');
    return _readUsage(reader, from: from, through: through, provider: provider);
  } finally {
    reader.close();
  }
});

UsageReport _readUsage(
  Database db, {
  required DateTime from,
  required DateTime through,
  LiveProvider? provider,
}) {
  final result = UsageReport();
  final rows = db.select(
    '''
      WITH metered AS (
        SELECT *,
          CASE WHEN success = 1 OR reported_audio = 1 THEN audio_seconds END AS billable_audio,
          success = 0 AND reported_audio IS NULL AND coalesce(audio_seconds, 0) > 0
            AND estimated = 1 AND input_cost IS NULL AS legacy_audio_estimate
        FROM provider_usage
        WHERE occurred_ms BETWEEN ? AND ? ${provider == null ? '' : 'AND provider = ?'}
      )
      SELECT date(occurred_ms / 1000.0, 'unixepoch', 'localtime') AS day,
        provider, model, feature, count(*) AS requests,
        min(occurred_ms) AS oldest_ms,
        sum(success = 0 AND state != 'active') AS failures,
        sum(state = 'active') AS in_progress,
        sum(state = 'reconciling') AS pending_costs,
        sum(cost IS NOT NULL AND state != 'duplicate') AS priced,
        sum(cost IS NULL AND state = 'complete') AS unknown_costs,
        sum(CASE WHEN legacy_audio_estimate THEN 0 ELSE estimated END) AS estimated_costs,
        count(input_cost) AS typed_costs,
        sum(total_tokens IS NOT NULL OR input_tokens IS NOT NULL OR output_tokens IS NOT NULL) AS token_reports,
        count(input_tokens) AS input_reports,
        count(output_tokens) AS output_reports,
        coalesce(sum(coalesce(total_tokens, coalesce(input_tokens, 0) + coalesce(output_tokens, 0))), 0) AS tokens,
        coalesce(sum(input_tokens), 0) AS input,
        coalesce(sum(cache_read_tokens), 0) AS cache_read,
        coalesce(sum(cache_write_tokens), 0) AS cache_write,
        coalesce(sum(output_tokens), 0) AS output,
        coalesce(sum(billable_audio), 0) AS audio_seconds,
        coalesce(sum(search_credits), 0) AS search_credits,
        count(search_credits) AS search_reports,
        coalesce(sum(CASE WHEN NOT legacy_audio_estimate THEN cost END), 0) AS cost,
        coalesce(sum(CASE WHEN input_cost IS NULL AND NOT legacy_audio_estimate THEN cost END), 0) AS unallocated,
        sum(cache_savings) AS cache_savings,
        coalesce(sum(input_cost), 0) AS type_0,
        coalesce(sum(read_cost), 0) AS type_1,
        coalesce(sum(write_cost), 0) AS type_2,
        coalesce(sum(output_cost), 0) AS type_3
      FROM metered
      GROUP BY day, provider, model, feature
      ORDER BY day, provider, model, feature
    ''',
    [
      from.millisecondsSinceEpoch,
      through.millisecondsSinceEpoch,
      if (provider != null) provider.name,
    ],
  );
  for (final row in rows) {
    final id = LiveProvider.values.byName(row['provider'] as String);
    final feature = UsageFeature.values.byName(row['feature'] as String);
    final model = row['model'] as String;
    final day = row['day'] as String;
    final oldest = row['oldest_ms'] as int;
    if (result.oldestMillis == null || oldest < result.oldestMillis!) {
      result.oldestMillis = oldest;
    }
    result.total._add(row);
    result.providers.putIfAbsent(id, UsageTotals.new)._add(row);
    result.models.putIfAbsent((id, model), UsageTotals.new)._add(row);
    result.features.putIfAbsent(feature, UsageTotals.new)._add(row);
    result.days.putIfAbsent(day, UsageTotals.new)._add(row);
    result.providerDays.putIfAbsent((id, day), UsageTotals.new)._add(row);
  }
  return result;
}

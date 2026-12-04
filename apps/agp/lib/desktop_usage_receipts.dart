part of 'desktop_usage.dart';

const _receiptLifetime = Duration(hours: 24);
const _receiptBackoff = [250, 1000, 3000, 10000, 30000, 120000, 300000];

String _generationHash(String id) => sha256.convert(utf8.encode(id)).toString();

extension DesktopUsageReceipts on DesktopUsage {
  /// Reopen persistent receipts without bypassing a previously recorded delay.
  Future<void> resumePendingOpenRouter(
    Future<ProviderCredential?> Function(String id) authorize, {
    http.Client? transport,
    String? Function(String)? connectionIdFor,
  }) {
    _authorizeReceipt = authorize;
    _restartTransport = transport;
    if (connectionIdFor != null && !_closed) {
      try {
        for (final row in _db.select("""
          SELECT id, generation_scope FROM provider_usage
          WHERE state = 'reconciling' AND generation_scope IS NOT NULL
        """)) {
          final scope = row['generation_scope'] as String;
          final id = connectionIdFor(scope);
          if (id == null) {
            _endReceipt(row['id'] as int);
          } else if (id != scope) {
            _db.execute(
              'UPDATE provider_usage SET generation_scope = ? WHERE id = ?',
              [id, row['id']],
            );
          }
        }
      } on SqliteException {
        writeFailed = true;
        _changed();
      }
    }
    return _runReceipts();
  }

  void connectionDeleted(String id) {
    if (_closed) return;
    try {
      for (final row in _db.select(
        "SELECT id FROM provider_usage WHERE state = 'reconciling' AND generation_scope = ?",
        [id],
      )) {
        _endReceipt(row['id'] as int);
      }
      _scheduleReceipts();
    } on SqliteException {
      writeFailed = true;
      _changed();
    }
  }

  bool _recordDuplicate(
    int id,
    bool success,
    ProviderUsage usage,
    OpenRouterUsageReceipt receipt,
  ) {
    final rows = _db.select(
      'SELECT id, state, generation_scope, cost_authority, occurred_ms FROM provider_usage WHERE generation_hash = ? AND id != ?',
      [_generationHash(receipt.id), id],
    );
    if (rows.isEmpty) return false;
    final canonical = rows.single;
    final original = canonical['id'] as int;
    final rank = receipt.authority.index;
    final previousRank = canonical['cost_authority'] as int;
    _db.execute(
      "UPDATE provider_usage SET success = ?, state = 'duplicate', cost = 0 WHERE id = ?",
      [success ? 1 : 0, id],
    );
    final sameConnection =
        receipt.connectionId == canonical['generation_scope'];
    final canRetry =
        receipt.lookup &&
        sameConnection &&
        previousRank < OpenRouterCostAuthority.generationEndpoint.index &&
        (canonical['occurred_ms'] as int) >
            _now().millisecondsSinceEpoch - _receiptLifetime.inMilliseconds;
    final canStoreInline =
        receipt.authority != OpenRouterCostAuthority.errorBody ||
        canonical['state'] == 'reconciling' ||
        canRetry;
    if (usage.cost != null && rank >= previousRank && canStoreInline) {
      final confirmed =
          !receipt.lookup &&
          receipt.authority == OpenRouterCostAuthority.successfulBody;
      _db.execute(
        """
        UPDATE provider_usage SET cost = ?, cost_authority = ?, estimated = 0,
          input_tokens = coalesce(?, input_tokens), output_tokens = coalesce(?, output_tokens),
          total_tokens = coalesce(?, total_tokens), audio_seconds = coalesce(?, audio_seconds),
          reported_audio = CASE WHEN ? IS NULL THEN reported_audio ELSE 1 END,
          state = CASE WHEN ? THEN 'complete' ELSE state END,
          generation_id = CASE WHEN ? THEN NULL ELSE generation_id END,
          next_attempt_at = CASE WHEN ? THEN NULL ELSE next_attempt_at END
        WHERE id = ?
      """,
        [
          usage.cost,
          rank,
          usage.inputTokens,
          usage.outputTokens,
          usage.totalTokens,
          usage.audioSeconds,
          usage.audioSeconds,
          confirmed ? 1 : 0,
          confirmed ? 1 : 0,
          confirmed ? 1 : 0,
          original,
        ],
      );
      if (confirmed) {
        _receiptTransports.remove(original);
        if (canonical['state'] == 'reconciling') _checkpointReceiptDeletion();
      }
    }
    if (canRetry) {
      // A fresh response may make a previously missing generation available.
      // An existing cooldown remains in force on duplicate dispatches.
      _db.execute(
        """
        UPDATE provider_usage SET state = 'reconciling', generation_id = ?,
          next_attempt_at = ?, lookup_attempts = 0
        WHERE id = ? AND state = 'complete'
          AND occurred_ms > ?
      """,
        [
          receipt.id,
          _now().millisecondsSinceEpoch,
          original,
          _now().millisecondsSinceEpoch - _receiptLifetime.inMilliseconds,
        ],
      );
      if (_db.updatedRows > 0 || canonical['state'] == 'reconciling') {
        _receiptTransports.putIfAbsent(original, () => receipt);
      }
    }
    return true;
  }

  void _scheduleReceipts() {
    _receiptTimer?.cancel();
    if (_closed || _receiptWork != null) return;
    try {
      final due =
          _db
                  .select(
                    """
      SELECT min(min(occurred_ms + ?, CASE
        WHEN generation_id IS NULL OR (generation_scope IS NOT NULL AND ? = 0)
        THEN occurred_ms + ? ELSE coalesce(next_attempt_at, 0) END)) AS due
      FROM provider_usage WHERE state = 'reconciling'
    """,
                    [
                      _receiptLifetime.inMilliseconds,
                      _authorizeReceipt == null ? 0 : 1,
                      _receiptLifetime.inMilliseconds,
                    ],
                  )
                  .single['due']
              as int?;
      if (due != null) {
        final delay = Duration(
          milliseconds: max(0, due - _now().millisecondsSinceEpoch),
        );
        _receiptTimer = Timer(delay, () => unawaited(_runReceipts()));
      }
    } on SqliteException {
      writeFailed = true;
      _changed();
    }
  }

  Future<void> _runReceipts() {
    if (_closed) return Future.value();
    if (_receiptWork case final current?) return current;
    final generation = _generation;
    return _receiptWork =
        Future<void>.microtask(() async {
          if (_closed || generation != _generation) return;
          try {
            final now = _now().millisecondsSinceEpoch;
            final rows = _db.select(
              """
          SELECT id, occurred_ms, generation_id, generation_scope, lookup_attempts
          FROM provider_usage WHERE state = 'reconciling' AND (
            occurred_ms <= ? OR (generation_id IS NOT NULL AND coalesce(next_attempt_at, 0) <= ?
              AND (generation_scope IS NULL OR ? = 1))
          ) ORDER BY id
        """,
              [
                now - _receiptLifetime.inMilliseconds,
                now,
                _authorizeReceipt == null ? 0 : 1,
              ],
            );
            for (final row in rows) {
              if (_closed || generation != _generation) return;
              await _lookupReceipt(row, generation);
            }
          } on SqliteException {
            writeFailed = true;
            _changed();
          }
        }).whenComplete(() {
          _receiptWork = null;
          _scheduleReceipts();
        });
  }

  Future<void> _lookupReceipt(Row row, int generation) async {
    final id = row['id'] as int;
    final receiptId = row['generation_id'] as String?;
    final scope = row['generation_scope'] as String?;
    final expires =
        (row['occurred_ms'] as int) + _receiptLifetime.inMilliseconds;
    bool active() =>
        !_closed &&
        generation == _generation &&
        _db.select(
          "SELECT id FROM provider_usage WHERE id = ? AND state = 'reconciling'",
          [id],
        ).isNotEmpty;

    if (!active()) return;
    if (_now().millisecondsSinceEpoch >= expires) {
      _endReceipt(id);
      return;
    }
    if (receiptId == null) return;

    final runtime = _receiptTransports[id];
    OpenRouterGenerationResult? result;
    try {
      final credential = scope == null
          ? runtime?.sessionCredential
          : await _authorizeReceipt!(scope);
      if (!active()) return;
      if (_now().millisecondsSinceEpoch >= expires) {
        _endReceipt(id);
        return;
      }
      if (credential == null && scope != null) {
        _endReceipt(id);
        return;
      }
      if (credential != null) {
        if (scope != null &&
            credential.usageScope != null &&
            credential.usageScope != scope) {
          // A previous schema stored the keyring slot. Replace it with the connection ID.
          _db.execute(
            'UPDATE provider_usage SET generation_scope = ? WHERE id = ?',
            [credential.usageScope, id],
          );
        }
        result = await credential.lookupOpenRouterGeneration(
          receiptId,
          transport: runtime?.transport ?? _restartTransport,
          now: _now(),
        );
      }
    } catch (_) {
      // Locked and unavailable credentials are retried.
    }
    if (_closed || generation != _generation) return;
    if (_now().millisecondsSinceEpoch >= expires) {
      if (active()) _endReceipt(id);
      return;
    }
    if (result?.usage case final usage?) {
      _db.execute(
        """
        UPDATE provider_usage SET state = 'complete', cost = ?, cost_authority = ?,
          generation_id = NULL, next_attempt_at = NULL, estimated = 0,
          input_tokens = coalesce(?, input_tokens), output_tokens = coalesce(?, output_tokens),
          total_tokens = CASE WHEN ? IS NOT NULL AND ? IS NOT NULL THEN ? + ? ELSE total_tokens END,
          cache_savings = coalesce(?, cache_savings)
        WHERE id = ? AND (state = 'reconciling' OR cost_authority >= ?)
      """,
        [
          usage.cost,
          OpenRouterCostAuthority.generationEndpoint.index,
          usage.inputTokens,
          usage.outputTokens,
          usage.inputTokens,
          usage.outputTokens,
          usage.inputTokens,
          usage.outputTokens,
          usage.cacheSavings,
          id,
          OpenRouterCostAuthority.successfulBody.index,
        ],
      );
      _receiptTransports.remove(id);
      _checkpointReceiptDeletion();
      _changed();
    } else if (active()) {
      if (result?.missing == true) {
        _endReceipt(id);
        return;
      }
      final attempt = row['lookup_attempts'] as int;
      final backoff = _receiptBackoff[min(attempt, _receiptBackoff.length - 1)];
      final delay = max(backoff, result?.retryAfter?.inMilliseconds ?? 0);
      _db.execute(
        'UPDATE provider_usage SET next_attempt_at = ?, lookup_attempts = ? WHERE id = ?',
        [_now().millisecondsSinceEpoch + delay, attempt + 1, id],
      );
      _changed();
    }
  }

  void _endReceipt(int id) {
    _db.execute(
      """
      UPDATE provider_usage SET state = 'complete', generation_id = NULL, next_attempt_at = NULL,
        cost = CASE WHEN cost_authority < ? THEN NULL ELSE cost END,
        cost_authority = CASE WHEN cost_authority < ? THEN 0 ELSE cost_authority END
      WHERE id = ?
    """,
      [
        OpenRouterCostAuthority.successfulBody.index,
        OpenRouterCostAuthority.successfulBody.index,
        id,
      ],
    );
    _receiptTransports.remove(id);
    _checkpointReceiptDeletion();
    _changed();
  }

  void _checkpointReceiptDeletion() {
    // Clear older WAL frames when possible without waiting on a report reader.
    _db.execute('PRAGMA busy_timeout = 0');
    try {
      _db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    } finally {
      _db.execute('PRAGMA busy_timeout = 2000');
    }
  }
}

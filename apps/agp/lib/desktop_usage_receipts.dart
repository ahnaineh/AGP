part of 'desktop_usage.dart';

const _visibilityWindow = Duration(seconds: 60);
const _receiptBackoff = [250, 1000, 3000, 10000, 30000, 120000, 300000];

String _generationHash(OpenRouterUsageReceipt receipt) => sha256
    .convert(
      utf8.encode('${receipt.credential.usageFingerprint}:${receipt.id}'),
    )
    .toString();

class _PendingReceipt {
  _PendingReceipt(this.receipt, this.dispatchedAt, this.nextAttempt);
  final OpenRouterUsageReceipt receipt;
  final Duration dispatchedAt;
  final abort = Completer<void>();
  Duration nextAttempt;
  int attempts = 0;
}

class _ReceiptQueue {
  final pending = <int, _PendingReceipt>{};
  Duration cooldown = Duration.zero;
  Timer? timer;
  bool busy = false;
}

extension DesktopUsageReceipts on DesktopUsage {
  void connectionDeleted(String id) {
    if (_closed) return;
    _deletedConnections.add(id);
    final abandoned = <int>{};
    for (final entry in _receiptQueues.entries.toList()) {
      entry.value.pending.removeWhere((row, job) {
        if (job.receipt.connectionId != id) return false;
        job.abort.complete();
        abandoned.add(row);
        return true;
      });
      _armQueue(entry.key, entry.value);
    }
    _lateConnections.removeWhere((row, connection) {
      if (connection != id) return false;
      abandoned.add(row);
      return true;
    });
    try {
      for (final row in abandoned) {
        _endReceipt(row);
      }
      if (abandoned.isNotEmpty) _checkpointReceiptDeletion();
    } on SqliteException {
      writeFailed = true;
      _changed();
    }
  }

  void _clearReceiptQueues() {
    for (final queue in _receiptQueues.values) {
      queue.timer?.cancel();
      for (final job in queue.pending.values) {
        job.abort.complete();
      }
      queue.pending.clear();
    }
    _receiptQueues.clear();
    _lateConnections.clear();
    _checkpointTimer?.cancel();
  }

  bool _recordDuplicate(
    int id,
    bool success,
    ProviderUsage usage,
    OpenRouterUsageReceipt receipt,
    String hash,
    Duration dispatchedAt, {
    required bool pending,
    required bool discard,
  }) {
    final rows = _db.select(
      'SELECT id, state, cost_authority FROM provider_usage WHERE generation_hash = ?',
      [hash],
    );
    if (rows.isEmpty) return false;
    final canonical = rows.single;
    final original = canonical['id'] as int;
    final previous = canonical['cost_authority'] as int;
    final rank = receipt.authority.index;
    if (original != id) {
      _db.execute(
        "UPDATE provider_usage SET success = ?, state = 'duplicate', cost = 0 WHERE id = ?",
        [success ? 1 : 0, id],
      );
    }
    final confirmed =
        !receipt.lookup &&
        receipt.authority == OpenRouterCostAuthority.successfulBody;
    final alreadyPending = canonical['state'] == 'reconciling';
    if (!discard &&
        usage.cost != null &&
        rank >= previous &&
        (receipt.authority != OpenRouterCostAuthority.errorBody ||
            pending ||
            alreadyPending)) {
      _db.execute(
        """
        UPDATE provider_usage SET cost = ?, cost_authority = ?, estimated = ?,
          input_tokens = coalesce(?, input_tokens), output_tokens = coalesce(?, output_tokens),
          total_tokens = coalesce(?, total_tokens), audio_seconds = coalesce(?, audio_seconds),
          reported_audio = CASE WHEN ? IS NULL THEN reported_audio ELSE 1 END,
          state = CASE WHEN ? THEN 'complete' ELSE state END
        WHERE id = ?
      """,
        [
          usage.cost,
          rank,
          usage.unconfirmedCharge ? 1 : 0,
          usage.inputTokens,
          usage.outputTokens,
          usage.totalTokens,
          usage.audioSeconds,
          usage.audioSeconds,
          confirmed ? 1 : 0,
          original,
        ],
      );
    }
    if (receipt.lookup &&
        pending &&
        previous < OpenRouterCostAuthority.generationEndpoint.index) {
      _db.execute(
        "UPDATE provider_usage SET state = 'reconciling' WHERE id = ?",
        [original],
      );
      _enqueueReceipt(original, receipt, dispatchedAt);
    }
    return true;
  }

  void _enqueueReceipt(
    int id,
    OpenRouterUsageReceipt receipt,
    Duration dispatchedAt,
  ) {
    final fingerprint = receipt.credential.usageFingerprint;
    final queue = _receiptQueues.putIfAbsent(fingerprint, _ReceiptQueue.new);
    queue.pending.putIfAbsent(
      id,
      () => _PendingReceipt(receipt, dispatchedAt, _elapsed()),
    );
    _armQueue(fingerprint, queue);
  }

  void _armQueue(String fingerprint, _ReceiptQueue queue) {
    queue.timer?.cancel();
    if (_closed || queue.busy) return;
    final now = _elapsed();
    if (queue.pending.isEmpty && queue.cooldown <= now) {
      _receiptQueues.remove(fingerprint);
      return;
    }
    final next = queue.pending.values
        .map((job) => job.nextAttempt)
        .fold<Duration?>(
          null,
          (first, next) => first == null || next < first ? next : first,
        );
    final due = next == null || queue.cooldown > next ? queue.cooldown : next;
    queue.timer = Timer(
      due > now ? due - now : Duration.zero,
      () => unawaited(_lookupReceipt(fingerprint, queue)),
    );
  }

  Future<void> _lookupReceipt(String fingerprint, _ReceiptQueue queue) async {
    if (_closed || !identical(_receiptQueues[fingerprint], queue)) return;
    final now = _elapsed();
    final entry = queue.pending.entries
        .where((e) => e.value.nextAttempt <= now)
        .firstOrNull;
    if (entry == null || queue.cooldown > now) {
      _armQueue(fingerprint, queue);
      return;
    }
    final id = entry.key;
    final job = entry.value;
    queue.busy = true;
    try {
      if (_db.select(
        "SELECT id FROM provider_usage WHERE id = ? AND state = 'reconciling'",
        [id],
      ).isEmpty) {
        queue.pending.remove(id);
        return;
      }
      final result = await job.receipt.credential.lookupOpenRouterGeneration(
        job.receipt.id,
        transport: job.receipt.transport,
        // Resolve absolute HTTP dates without consulting a changed wall clock.
        now: _receiptEpoch.add(_elapsed()),
        abortTrigger: job.abort.future,
      );
      if (_closed || !identical(_receiptQueues[fingerprint], queue)) return;
      final completedAt = _elapsed();
      if (result.retryAfter case final delay?) {
        final until = completedAt + delay;
        if (until > queue.cooldown) queue.cooldown = until;
      }
      if (!identical(queue.pending[id], job)) return;
      if (result.usage case final usage?) {
        queue.pending.remove(id);
        _settleReceipt(id, usage);
      } else if (result.authorizationRejected ||
          (result.missing &&
              completedAt - job.dispatchedAt >= _visibilityWindow)) {
        queue.pending.remove(id);
        _endReceipt(id);
        _checkpointReceiptDeletion();
      } else {
        final delay = Duration(
          milliseconds:
              _receiptBackoff[min(job.attempts++, _receiptBackoff.length - 1)],
        );
        final next = completedAt + delay;
        final visible = job.dispatchedAt + _visibilityWindow;
        job.nextAttempt = result.missing && next > visible ? visible : next;
      }
    } on SqliteException {
      queue.pending.remove(id);
      writeFailed = true;
      _changed();
    } finally {
      queue.busy = false;
      if (identical(_receiptQueues[fingerprint], queue)) {
        _armQueue(fingerprint, queue);
      }
    }
  }

  void _settleReceipt(int id, ProviderUsage usage) {
    _db.execute(
      """
      UPDATE provider_usage SET state = 'complete', cost = ?, cost_authority = ?, estimated = 0,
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
    _checkpointReceiptDeletion();
    _changed();
  }

  void _endReceipt(int id) {
    _db.execute(
      """
      UPDATE provider_usage SET state = 'complete', cost = NULL, estimated = 0,
        cost_authority = 0, cache_savings = NULL, input_cost = NULL, read_cost = NULL,
        write_cost = NULL, output_cost = NULL
      WHERE id = ? AND state = 'reconciling'
    """,
      [id],
    );
    _changed();
  }

  void _checkpointReceiptDeletion() {
    _checkpointTimer?.cancel();
    if (_closed) return;
    _db.execute('PRAGMA busy_timeout = 0');
    try {
      final status = _db.select('PRAGMA wal_checkpoint(TRUNCATE)').single;
      if (status['busy'] != 0) {
        _checkpointTimer = Timer(
          const Duration(milliseconds: 250),
          _checkpointReceiptDeletion,
        );
      }
    } finally {
      _db.execute('PRAGMA busy_timeout = 2000');
    }
  }
}

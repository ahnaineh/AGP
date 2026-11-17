part of 'memory_store.dart';

/// Exact current eligible revisions examined by one short meeting pass.
class MeetingManifest {
  MeetingManifest._(
    this.meetingId,
    List<SourceSnapshot> sources,
    this.sequence,
    this.policyVersion,
  ) : sources = List.unmodifiable(sources);
  final String meetingId;
  final int sequence;
  final int policyVersion;
  final List<SourceSnapshot> sources;
  Map<String, dynamic> toJson() => {
    'meeting_id': meetingId,
    'sequence': sequence,
    'policy_version': policyVersion,
    'sources': [
      for (final s in sources)
        SourceRead(
          sourceId: s.input.sourceId,
          revision: s.input.revision,
          generation: s.generation,
        ).toJson(),
    ],
  };
}

/// Durable queue and publication information for a meeting's synthesis job.
class MeetingSynthesisJob {
  MeetingSynthesisJob._(QueryRow row)
    : id = row.read<String>('id'),
      sourceId = row.read<String>('target_id'),
      sourceRevision = row.read<int>('target_revision'),
      attempts = row.read<int>('attempts'),
      status = row.read<String>('status') == 'cancelled'
          ? 'cancelled'
          : row.readNullable<String>('outcome') ?? row.read<String>('status'),
      reason = row.readNullable<String>('reason'),
      receipt = row.readNullable<String>('receipt') == null
          ? null
          : CommitReceipt.fromJson(_decode(row.read<String>('receipt'))),
      coverage = List.unmodifiable(
        row.readNullable<String>('manifest') == null
            ? <SourceRead>[]
            : (_decode(row.read<String>('manifest'))['sources'] as List).map(
                (entry) => SourceRead.fromJson(entry as Map<String, dynamic>),
              ),
      );

  final String id, sourceId, status;
  final int sourceRevision, attempts;
  final String? reason;
  final CommitReceipt? receipt;
  final List<SourceRead> coverage;
}

extension SynthesisStorage on MemoryStore {
  Future<MeetingManifest> meetingManifest(
    JobLease lease, {
    int maxSources = 100,
    int maxBytes = 64000,
  }) => _db.transaction(() async {
    await _checkLease(lease);
    if (lease.kind != 'synthesize_source' || maxSources < 1 || maxBytes < 1) {
      _fail('invalid_request', 'A bounded synthesis source lease is required');
    }
    final heads = await _rows(
      'SELECT revision,state,meeting_id FROM source_heads WHERE id=?',
      [lease.targetId],
    );
    if (heads.isEmpty ||
        heads.single.read<String>('state') != 'active' ||
        heads.single.read<int>('revision') != lease.targetRevision) {
      _fail('context_conflict', 'Synthesis trigger changed');
    }
    final meeting = heads.single.readNullable<String>('meeting_id');
    if (meeting == null) {
      _fail('unsupported_scope', 'Only meeting accounts are implemented');
    }
    // Limit before materializing payloads. Unfinished heads cannot disappear
    // from a purported complete meeting pass.
    final rows = await _rows(
      'SELECT s.id,length(CAST(v.payload AS BLOB)) AS bytes FROM source_heads s '
      'JOIN source_versions v ON v.source_id=s.id AND v.revision=s.revision '
      "WHERE s.meeting_id=? AND s.state='active' ORDER BY v.recorded_at,s.id LIMIT ?",
      [meeting, maxSources + 1],
    );
    if (rows.length > maxSources ||
        rows.fold<int>(0, (n, r) => n + r.read<int>('bytes')) > maxBytes) {
      _fail(
        'oversized_scope',
        'Meeting requires partition/reconciliation support',
      );
    }
    final sources = <SourceSnapshot>[];
    for (final row in rows) {
      final source = (await readSource(row.read<String>('id')))!;
      if (!source.input.finalized) {
        _fail('unfinished_scope', 'Meeting contains unfinished evidence');
      }
      sources.add(source);
    }
    return MeetingManifest._(
      meeting,
      sources,
      await sequence,
      await policyVersion,
    );
  });

  Future<void> _validateManifest(
    ChangeSet change,
    MeetingManifest manifest,
  ) async {
    final lease = change.lease;
    if (lease == null || lease.kind != 'synthesize_source') {
      _fail('lease_conflict', 'Coverage requires a synthesis lease');
    }
    final account = 'meeting-account:${manifest.meetingId}';
    if (change.pages.length > 1 ||
        change.pages.any((p) => p.id != account) ||
        !change.expectedPageRevisions.containsKey(account)) {
      _fail(
        'invalid_request',
        'Only the observed meeting account may be written',
      );
    }
    final page = await readPage(account);
    if (page != null && page.page == null) {
      _fail(
        'source_unavailable',
        'Unavailable accounts cannot be repaired by synthesis',
      );
    }
    if (change.pages.isEmpty &&
        (page == null || page.health != EvidenceHealth.supported)) {
      _fail(
        'invalid_request',
        'No-change requires an existing supported account',
      );
    }
    final current = await meetingManifest(
      lease,
      maxSources: manifest.sources.length,
      maxBytes: manifest.sources.fold<int>(
        0,
        (n, s) => n + utf8.encode(_encode(s.input.toJson())).length,
      ),
    );
    if (_encode(current.toJson()) != _encode(manifest.toJson()) ||
        manifest.sources.any(
          (s) => !change.sourceReads.any(
            (r) =>
                r.sourceId == s.input.sourceId &&
                r.revision == s.input.revision &&
                r.generation == s.generation,
          ),
        )) {
      _fail(
        'context_conflict',
        'Exact meeting coverage changed or was not read',
      );
    }
  }

  Future<int> jobAttempts(JobLease lease) => _db.transaction(() async {
    await _checkLease(lease);
    return (await _rows('SELECT attempts FROM outbox_jobs WHERE id=?', [
      lease.id,
    ])).single.read<int>('attempts');
  });

  Future<JobLease> renewJob(JobLease lease, Duration duration) =>
      _write(() async {
        if (duration.inMicroseconds <= 0) {
          _fail('invalid_request', 'Positive lease duration required');
        }
        await _checkLease(lease);
        final until = _clock().toUtc().add(duration);
        await _sql('UPDATE outbox_jobs SET lease_until=? WHERE id=?', [
          until.microsecondsSinceEpoch,
          lease.id,
        ]);
        return JobLease(
          id: lease.id,
          token: lease.token,
          kind: lease.kind,
          targetId: lease.targetId,
          targetRevision: lease.targetRevision,
          expiresAt: until,
        );
      });

  /// Exhaustion stays pending and visibly blocked, never successful coverage.
  Future<void> deferJob(
    JobLease lease, {
    required String reason,
    bool blocked = false,
    int maxAttempts = 3,
    Duration delay = const Duration(seconds: 30),
  }) => _write(() async {
    if (maxAttempts < 1 || delay.isNegative) {
      _fail('invalid_request', 'Invalid attempt or delay bound');
    }
    await _checkLease(lease);
    final attempts = (await _rows(
      'SELECT attempts FROM outbox_jobs WHERE id=?',
      [lease.id],
    )).single.read<int>('attempts');
    await _sql('INSERT OR REPLACE INTO synthesis_state VALUES (?,?,?,?,?)', [
      lease.id,
      blocked || attempts >= maxAttempts ? 'blocked' : 'deferred',
      reason,
      null,
      null,
    ]);
    await _sql(
      "UPDATE outbox_jobs SET status='pending',lease_until=? WHERE id=?",
      [_clock().toUtc().add(delay).microsecondsSinceEpoch, lease.id],
    );
  });

  Future<List<MeetingSynthesisJob>> recentMeetingSynthesis(
    String meetingId,
  ) async => List.unmodifiable(
    (await _rows(
      'SELECT j.id,j.target_id,j.target_revision,j.attempts,j.status,'
      's.outcome,s.reason,s.manifest,s.receipt FROM outbox_jobs j '
      'JOIN source_heads h ON h.id=j.target_id '
      'LEFT JOIN synthesis_state s ON s.job_id=j.id '
      "WHERE j.kind='synthesize_source' AND h.meeting_id=? "
      'ORDER BY j.commit_sequence DESC,j.id DESC LIMIT 20',
      [meetingId],
    )).map(MeetingSynthesisJob._),
  );

  Future<Map<String, dynamic>?> inspectSynthesis(String jobId) async {
    final rows = await _rows('SELECT * FROM synthesis_state WHERE job_id=?', [
      jobId,
    ]);
    if (rows.isEmpty) return null;
    final r = rows.single;
    return {
      'outcome': r.read<String>('outcome'),
      'reason': r.readNullable<String>('reason'),
      'manifest': r.readNullable<String>('manifest') == null
          ? null
          : _decode(r.read<String>('manifest')),
      'receipt': r.readNullable<String>('receipt') == null
          ? null
          : _decode(r.read<String>('receipt')),
    };
  }
}

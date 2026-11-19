part of 'memory_store.dart';

/// Exact current eligible revisions examined by one meeting pass.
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

/// The capture window offset is an absolute frame in its track epoch; the
/// segment ordinal orders the decoder output within that window. Source IDs
/// are durable citation/checkpoint keys and must not be renamed to sort them.
String _manifestOrderKey(SourceInput input) {
  final id = input.sourceId;
  if (input.kind != SourceKind.transcript || !id.startsWith('asr/')) return id;
  final parts = id.split('/');
  if (parts.length != 7) return id;
  final frame = int.tryParse(parts[5]);
  final ordinal = int.tryParse(parts[6]);
  if (frame == null || frame < 0 || ordinal == null || ordinal < 0) return id;
  // Group by session/track/epoch rather than aligning independent clocks.
  return "${parts.take(4).join('/')}/${frame.toString().padLeft(20, '0')}/"
      "${ordinal.toString().padLeft(20, '0')}";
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
      ),
      completedWindows = row.readNullable<int>('completed_windows'),
      totalWindows = row.readNullable<int>('total_windows');

  final String id, sourceId, status;
  final int sourceRevision, attempts;
  final String? reason;
  final CommitReceipt? receipt;
  final List<SourceRead> coverage;
  final int? completedWindows, totalWindows;
}

extension SynthesisStorage on MemoryStore {
  Future<void> _clearSynthesisProgress(String? meetingId) async {
    if (meetingId == null) return;
    await _sql(
      "DELETE FROM synthesis_state WHERE outcome<>'completed' AND job_id IN "
      '(SELECT job_id FROM synthesis_progress WHERE meeting_id=?)',
      [meetingId],
    );
    await _sql('DELETE FROM synthesis_progress WHERE meeting_id=?', [
      meetingId,
    ]);
  }

  Future<QueryRow?> _progressRow(String jobId) async => (await _rows(
    'SELECT * FROM synthesis_progress WHERE job_id=?',
    [jobId],
  )).singleOrNull;

  Future<T> _withSynthesisFence<T>(
    JobLease lease,
    MeetingManifest manifest,
    Future<T> Function() body,
  ) => _write(() async {
    await _checkLease(lease);
    if (await sequence != manifest.sequence ||
        await policyVersion != manifest.policyVersion) {
      _fail('context_conflict', 'Synthesis inputs changed');
    }
    return body();
  });

  Future<SynthesisCheckpoint> prepareSynthesisProgress(
    JobLease lease,
    MeetingManifest manifest,
    SynthesisWindowPlan plan,
    String executorId,
  ) => _withSynthesisFence(lease, manifest, () async {
    final windows = _encode(plan.coverageJson());
    final key = sha256
        .convert(
          utf8.encode(
            _encode({
              'plan': SynthesisWindowPlan.version,
              'executor': executorId,
              'manifest': manifest.toJson()..remove('sequence'),
              'windows': plan.coverageJson(),
            }),
          ),
        )
        .toString();
    await _sql(
      'INSERT OR IGNORE INTO synthesis_progress '
      "(job_id,meeting_id,plan_key,windows,results) VALUES (?,?,?,?,'[]')",
      [lease.id, manifest.meetingId, key, windows],
    );
    final row = await _progressRow(lease.id);
    if (row == null || row.read<String>('plan_key') != key) {
      _fail('executor_mismatch', 'Resume with the original synthesis executor');
    }
    return _decodeProgress(row);
  });

  SynthesisCheckpoint _decodeProgress(QueryRow row) => SynthesisCheckpoint(
    [
      for (final window in jsonDecode(row.read<String>('results')) as List)
        [
          for (final note in window as List)
            SynthesisTimelineNote.fromJson(note as Map<String, dynamic>),
        ],
    ],
    switch (row.readNullable<String>('proposal')) {
      final String value => PageDraft.fromJson(_decode(value)),
      null => null,
    },
  );

  Future<void> admitSynthesisStage(
    JobLease lease,
    MeetingManifest manifest, {
    required int maxAttempts,
  }) => _withSynthesisFence(lease, manifest, () async {
    final row = await _progressRow(lease.id);
    if (row == null || row.readNullable<String>('proposal') != null) {
      _fail('context_conflict', 'Synthesis stage is unavailable');
    }
    if (row.read<int>('stage_attempts') >= maxAttempts) {
      _fail('attempts_exhausted', 'Synthesis stage reached its attempt limit');
    }
    // Admission is charged before dispatch. A process crash may leave a
    // request's outcome unknown and that attempt remains charged.
    await _sql(
      'UPDATE synthesis_progress SET stage_attempts=stage_attempts+1 WHERE job_id=?',
      [lease.id],
    );
  });

  Future<void> saveSynthesisStage(
    JobLease lease,
    MeetingManifest manifest,
    SynthesisWindowPlan plan, {
    List<SynthesisTimelineNote>? notes,
    PageDraft? proposal,
    required void Function() checkCancellation,
  }) => _withSynthesisFence(lease, manifest, () async {
    final row = await _progressRow(lease.id);
    if (row == null ||
        row.read<int>('stage_attempts') == 0 ||
        row.readNullable<String>('proposal') != null) {
      _fail('context_conflict', 'No admitted synthesis stage to save');
    }
    final progress = _decodeProgress(row);
    final index = progress.results.length;
    if (index < plan.windows.length && notes != null && proposal == null) {
      plan.windows[index].validateNotes(notes);
      await _sql(
        'UPDATE synthesis_progress SET results=?,stage_attempts=0 WHERE job_id=?',
        [
          _encode([
            for (final result in [...progress.results, notes])
              [for (final note in result) note.toJson()],
          ]),
          lease.id,
        ],
      );
    } else if (index == plan.windows.length &&
        notes == null &&
        proposal != null) {
      _validateWindowCitations(plan, progress, proposal);
      await _sql(
        'UPDATE synthesis_progress SET proposal=?,stage_attempts=0 WHERE job_id=?',
        [_encode(proposal.toJson()), lease.id],
      );
    } else {
      _fail('context_conflict', 'Synthesis stage is out of order');
    }
    checkCancellation();
  });

  void _validateWindowCitations(
    SynthesisWindowPlan plan,
    SynthesisCheckpoint progress,
    PageDraft proposal,
  ) {
    final allowed = plan
        .reopen(progress.results)
        .map((e) => _encode(e.span.reference.toJson()))
        .toSet();
    if (proposal.blocks.isEmpty ||
        proposal.blocks.any(
          (block) =>
              block.inference ||
              block.evidence.isEmpty ||
              block.evidence.any(
                (ref) => !allowed.contains(_encode(ref.toJson())),
              ),
        )) {
      _fail(
        'invalid_proposal',
        'Account citations must match reopened exact spans',
      );
    }
  }

  Future<Map<String, dynamic>> _synthesisCoverage(
    ChangeSet change,
    MeetingManifest manifest,
  ) async {
    final row = await _progressRow(change.lease!.id);
    if (row == null) return manifest.toJson();
    final plan = SynthesisWindowPlan(manifest);
    final progress = _decodeProgress(row);
    final proposal = progress.proposal;
    final finalPage =
        change.pages.singleOrNull ??
        (await readPage('meeting-account:${manifest.meetingId}'))?.page;
    if (proposal == null ||
        finalPage == null ||
        progress.results.length != plan.windows.length ||
        row.read<String>('windows') != _encode(plan.coverageJson()) ||
        _encode(finalPage.toJson()..remove('reason')) !=
            _encode(proposal.toJson()..remove('reason'))) {
      _fail(
        'invalid_proposal',
        'Publication requires the complete reconciled checkpoint',
      );
    }
    _validateWindowCitations(plan, progress, finalPage);
    return {
      ...manifest.toJson(),
      'window_plan': SynthesisWindowPlan.version,
      'windows': plan.coverageJson(),
    };
  }

  Future<void> pauseSynthesisProgress(
    JobLease lease,
    MeetingManifest manifest,
  ) => _withSynthesisFence(lease, manifest, () async {
    await _sql('INSERT OR REPLACE INTO synthesis_state VALUES (?,?,?,?,?)', [
      lease.id,
      'in_progress',
      null,
      null,
      null,
    ]);
    await _sql(
      "UPDATE outbox_jobs SET status='pending',lease_until=NULL WHERE id=?",
      [lease.id],
    );
  });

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
      _fail('oversized_scope', 'Meeting exceeds the synthesis input limit');
    }
    final sources = <SourceSnapshot>[];
    for (final row in rows) {
      final source = (await readSource(row.read<String>('id')))!;
      if (!source.input.finalized) {
        _fail('unfinished_scope', 'Meeting contains unfinished evidence');
      }
      sources.add(source);
    }
    sources.sort((a, b) {
      final time = a.input.recordedAt.compareTo(b.input.recordedAt);
      if (time != 0) return time;
      final order = _manifestOrderKey(
        a.input,
      ).compareTo(_manifestOrderKey(b.input));
      return order != 0 ? order : a.input.sourceId.compareTo(b.input.sourceId);
    });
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
    bool windowed = false,
  }) => _write(() async {
    if (maxAttempts < 1 || delay.isNegative) {
      _fail('invalid_request', 'Invalid attempt or delay bound');
    }
    await _checkLease(lease);
    final attempts = windowed
        ? (await _progressRow(lease.id))?.read<int>('stage_attempts') ?? 0
        : (await _rows('SELECT attempts FROM outbox_jobs WHERE id=?', [
            lease.id,
          ])).single.read<int>('attempts');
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
      's.outcome,s.reason,s.manifest,s.receipt,'
      'json_array_length(p.results) AS completed_windows,'
      r"json_array_length(coalesce(p.windows,json_extract(s.manifest,'$.windows'))) AS total_windows "
      'FROM outbox_jobs j '
      'JOIN source_heads h ON h.id=j.target_id '
      'LEFT JOIN synthesis_state s ON s.job_id=j.id '
      'LEFT JOIN synthesis_progress p ON p.job_id=j.id '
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

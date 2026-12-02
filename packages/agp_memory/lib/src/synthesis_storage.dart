part of 'memory_store.dart';

// A worker owns meeting-account repairs only. Other notebook repairs remain
// available to their own consumers. A repair must still target the current head.
String _synthesisJobMeeting(String job, {bool currentRepairOnly = true}) =>
    '''
CASE $job.kind
  WHEN 'synthesize_source' THEN (
    SELECT h.meeting_id FROM source_heads h WHERE h.id=$job.target_id
  )
  WHEN 'repair_page' THEN (
    SELECT m.id FROM meeting_records m JOIN page_heads h ON h.id=$job.target_id
    WHERE m.payload<>'null'
      AND m.id=substr($job.target_id, length('meeting-account:')+1)
      AND $job.target_id='meeting-account:' || m.id
      ${currentRepairOnly ? 'AND h.revision=$job.target_revision' : ''}
  )
END
''';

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
        row.readNullable<String>('receipt') == null
            ? <SourceRead>[]
            : (_decode(row.read<String>('manifest'))['sources'] as List).map(
                (entry) => SourceRead.fromJson(entry as Map<String, dynamic>),
              ),
      ),
      completedWindows = row.readNullable<int>('completed_windows'),
      totalWindows = row.readNullable<int>('total_windows'),
      hasUncheckpointedAttempt =
          (row.readNullable<int>('stage_attempts') ?? 0) > 0,
      reconciliationSaved = row.read<int>('reconciliation_saved') != 0;

  final String id, sourceId, status;
  final int sourceRevision, attempts;
  final String? reason;
  final CommitReceipt? receipt;
  final List<SourceRead> coverage;
  final int? completedWindows, totalWindows;
  final bool hasUncheckpointedAttempt, reconciliationSaved;
}

extension SynthesisStorage on MemoryStore {
  /// Read the head revision and only materialize prose with current evidence.
  Future<(int, PageDraft?)> readSynthesisAccount(String id) async {
    final row = (await _rows(
      'SELECT v.revision, CASE WHEN v.health=\'supported\' AND '
      '$_availableNotebookPage AND $_currentNotebookDependencies '
      'THEN v.payload END AS prior FROM page_heads h '
      'JOIN page_versions v ON v.page_id=h.id AND v.revision=h.revision '
      'WHERE h.id=?',
      [id],
    )).singleOrNull;
    final prior = row?.readNullable<String>('prior');
    return (
      row?.read<int>('revision') ?? 0,
      prior == null ? null : PageDraft.fromJson(_decode(prior)),
    );
  }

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

  Future<bool> shouldUseSynthesisWindows(
    JobLease lease,
  ) => _db.transaction(() async {
    await _checkLease(lease);
    return await _progressRow(lease.id) != null ||
        (await _rows(
          "SELECT 1 FROM synthesis_state WHERE job_id=? AND reason='oversized_scope'",
          [lease.id],
        )).isNotEmpty;
  });

  Future<SynthesisCheckpoint> prepareSynthesisProgress(
    JobLease lease,
    MeetingManifest manifest,
    SynthesisWindowPlan plan,
    String executorId, {
    bool background = false,
  }) => _withSynthesisFence(lease, manifest, () async {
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
    if (background) {
      await _checkBackgroundSynthesisFrontier(
        manifest,
        includeShortAdmissions: false,
      );
      await _sql('INSERT OR REPLACE INTO synthesis_state VALUES (?,?,?,?,?)', [
        lease.id,
        'leased',
        null,
        _encode({'automatic': true}),
        null,
      ]);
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
    bool background = false,
  }) => _withSynthesisFence(lease, manifest, () async {
    final row = (await _rows(
      'SELECT stage_attempts,proposal IS NOT NULL AS reconciled,'
      'json_array_length(results) AS completed,json_array_length(windows) AS total '
      'FROM synthesis_progress WHERE job_id=?',
      [lease.id],
    )).singleOrNull;
    if (row == null || row.read<int>('reconciled') != 0) {
      _fail('context_conflict', 'Synthesis stage is unavailable');
    }
    final attempts = row.read<int>('stage_attempts');
    final completed = row.read<int>('completed');
    // Zero-based window indices are nonnegative. Reconciliation has its own key.
    final stage = completed == row.read<int>('total') ? -1 : completed;
    final frontier = _shortSynthesisFrontier(manifest.toJson());
    if (background &&
        (attempts > 0 ||
            (await _rows(
              'SELECT 1 FROM synthesis_stage_admissions WHERE frontier_key=? AND stage=?',
              [frontier, stage],
            )).isNotEmpty)) {
      _fail(
        'background_stage_already_attempted',
        'The stage requires an explicit manual retry',
      );
    }
    if (attempts >= maxAttempts) {
      _fail('attempts_exhausted', 'Synthesis stage reached its attempt limit');
    }
    // Admission is charged before dispatch. Keep its key even when the
    // checkpoint is invalidated so the same manifest cannot be sent again.
    await _sql(
      'INSERT OR IGNORE INTO synthesis_stage_admissions VALUES (?,?)',
      [frontier, stage],
    );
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
    if (maxSources < 1 || maxBytes < 1) {
      _fail('invalid_request', 'Positive synthesis bounds are required');
    }
    if (lease.kind == 'synthesize_source') {
      final heads = await _rows(
        "SELECT 1 FROM source_heads WHERE id=? AND revision=? AND state='active'",
        [lease.targetId, lease.targetRevision],
      );
      if (heads.isEmpty) _fail('context_conflict', 'Synthesis trigger changed');
    }
    final meeting = (await _rows(
      'SELECT ${_synthesisJobMeeting('j')} AS meeting_id FROM outbox_jobs j WHERE j.id=?',
      [lease.id],
    )).single.readNullable<String>('meeting_id');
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
      final source =
          await readSource(row.read<String>('id')) ??
          _fail('source_unavailable', 'A meeting source cannot be read');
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
    MeetingManifest manifest, {
    required bool accountHeadOnly,
    required bool retireAccount,
  }) async {
    final lease = change.lease;
    if (lease == null ||
        !const {'synthesize_source', 'repair_page'}.contains(lease.kind)) {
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
    if (manifest.sources.isEmpty && (!retireAccount || !accountHeadOnly)) {
      _fail('invalid_request', 'Empty coverage requires account retirement');
    }
    final (revision, prior) = await readSynthesisAccount(account);
    if (change.pages.isEmpty && !retireAccount && prior == null) {
      _fail(
        'invalid_request',
        'No-change requires an existing supported account',
      );
    }
    final rebuild =
        lease.kind == 'repair_page' ||
        (accountHeadOnly && revision > 0 && prior == null);
    if (rebuild &&
        !retireAccount &&
        (change.pages.singleOrNull?.blocks.isNotEmpty != true ||
            change.pages.single.blocks.any(
              (b) => b.inference || b.evidence.isEmpty,
            ))) {
      _fail(
        'invalid_proposal',
        'Account repair requires evidence-backed blocks',
      );
    }
    final bytes = manifest.sources.fold<int>(
      0,
      (n, s) => n + utf8.encode(_encode(s.input.toJson())).length,
    );
    final current = await meetingManifest(
      lease,
      maxSources: manifest.sources.isEmpty ? 1 : manifest.sources.length,
      maxBytes: bytes == 0 ? 1 : bytes,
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

  /// Wake an idle desktop drain when a lease left by another process can no
  /// longer block new work for its meeting. The worker still checks eligibility.
  Future<Duration?> timeUntilSynthesisLeaseExpiry() async {
    final now = _clock().toUtc().microsecondsSinceEpoch;
    final row = (await _rows(
      'SELECT min(lease_until) AS expiry FROM outbox_jobs j '
      "WHERE status='leased' AND lease_until>? AND "
      "(kind='synthesize_source' OR ${_synthesisJobMeeting('j')} IS NOT NULL)",
      [now],
    )).single;
    final expiry = row.readNullable<int>('expiry');
    return expiry == null ? null : Duration(microseconds: expiry - now);
  }

  // Sequence encompasses unrelated archive writes. Exact ordered source
  // identities, revisions, generations and policy identify a disclosure.
  String _shortSynthesisFrontier(Map<String, dynamic> coverage) => _hash([
    coverage['meeting_id'],
    coverage['policy_version'],
    coverage['sources'],
  ]);

  Future<void> _checkBackgroundSynthesisFrontier(
    MeetingManifest manifest, {
    required bool includeShortAdmissions,
  }) async {
    final frontier = _shortSynthesisFrontier(manifest.toJson());
    if (includeShortAdmissions &&
        (await _rows(
          'SELECT 1 FROM synthesis_stage_admissions WHERE frontier_key=? LIMIT 1',
          [frontier],
        )).isNotEmpty) {
      _fail(
        'background_already_attempted',
        'A window stage was already admitted for this evidence',
      );
    }
    final prior = await _rows(
      'SELECT s.outcome,s.manifest FROM synthesis_state s '
      'JOIN outbox_jobs j ON j.id=s.job_id '
      'WHERE ${_synthesisJobMeeting('j', currentRepairOnly: false)}=? '
      'AND s.manifest IS NOT NULL',
      [manifest.meetingId],
    );
    for (final row in prior) {
      final coverage = _decode(row.read<String>('manifest'));
      if ((includeShortAdmissions &&
              coverage['admitted_frontier'] == frontier) ||
          (row.read<String>('outcome') == 'completed' &&
              _shortSynthesisFrontier(coverage) == frontier)) {
        _fail(
          'background_already_attempted',
          'Synthesis was already admitted or completed',
        );
      }
    }
  }

  Future<void> admitShortSynthesis(
    JobLease lease,
    MeetingManifest manifest, {
    required bool background,
  }) => _withSynthesisFence(lease, manifest, () async {
    if (background) {
      await _checkBackgroundSynthesisFrontier(
        manifest,
        includeShortAdmissions: true,
      );
    }
    final frontier = _shortSynthesisFrontier(manifest.toJson());
    await _sql('INSERT OR REPLACE INTO synthesis_state VALUES (?,?,?,?,?)', [
      lease.id,
      'leased',
      null,
      _encode({'admitted_frontier': frontier, 'automatic': background}),
      null,
    ]);
  });

  Future<void> _retireCoveredSynthesisJobs(
    JobLease lease,
    MeetingManifest manifest,
  ) async {
    if (lease.kind != 'repair_page') {
      final auto = await _rows(
        "SELECT 1 FROM synthesis_state WHERE job_id=? AND "
        "json_extract(manifest,'\$.automatic')=1 AND outcome='leased'",
        [lease.id],
      );
      if (auto.isEmpty) return;
    }
    await _sql(
      "UPDATE outbox_jobs SET status='cancelled',lease_until=NULL "
      "WHERE kind='synthesize_source' AND id<>? "
      "AND (status='pending' OR (status='leased' AND lease_until<=?)) "
      "AND EXISTS (SELECT 1 FROM source_heads h WHERE h.id=outbox_jobs.target_id "
      "AND h.meeting_id=?)",
      [lease.id, _clock().toUtc().microsecondsSinceEpoch, manifest.meetingId],
    );
  }

  /// Exhaustion stays pending and visibly blocked, never successful coverage.
  Future<void> deferJob(
    JobLease lease, {
    required String reason,
    bool blocked = false,
    int maxAttempts = 3,
    Duration delay = const Duration(seconds: 30),
    bool windowed = false,
    String? backgroundWindowExecutor,
  }) => _write(() async {
    if (maxAttempts < 1 || delay.isNegative) {
      _fail('invalid_request', 'Invalid attempt or delay bound');
    }
    await _checkLease(lease);
    final progress = windowed ? await _progressRow(lease.id) : null;
    if (backgroundWindowExecutor != null &&
        reason == 'cancelled' &&
        progress == null) {
      // A pause before a window exists must preserve the short-path fallback.
      await _sql(
        "UPDATE outbox_jobs SET status='pending',lease_until=NULL WHERE id=?",
        [lease.id],
      );
      return;
    }
    final attempts = windowed
        ? progress?.read<int>('stage_attempts') ?? 0
        : (await _rows('SELECT attempts FROM outbox_jobs WHERE id=?', [
            lease.id,
          ])).single.read<int>('attempts');
    final admission = await _rows(
      "SELECT manifest FROM synthesis_state WHERE job_id=? "
      "AND json_extract(manifest,'\$.admitted_frontier') IS NOT NULL",
      [lease.id],
    );
    await _sql('INSERT OR REPLACE INTO synthesis_state VALUES (?,?,?,?,?)', [
      lease.id,
      blocked || attempts >= maxAttempts ? 'blocked' : 'deferred',
      reason,
      if (reason == 'executor_mismatch' && backgroundWindowExecutor != null)
        _encode({'window_executor_mismatch': backgroundWindowExecutor})
      else
        admission.singleOrNull?.read<String>('manifest'),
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
      's.outcome,s.reason,s.manifest,s.receipt,p.stage_attempts,'
      'p.proposal IS NOT NULL AS reconciliation_saved,'
      'json_array_length(p.results) AS completed_windows,'
      r"json_array_length(coalesce(p.windows,json_extract(s.manifest,'$.windows'))) AS total_windows "
      'FROM outbox_jobs j '
      'LEFT JOIN synthesis_state s ON s.job_id=j.id '
      'LEFT JOIN synthesis_progress p ON p.job_id=j.id '
      "WHERE ${_synthesisJobMeeting('j', currentRepairOnly: false)}=? "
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
      'manifest': r.readNullable<String>('receipt') == null
          ? null
          : _decode(r.read<String>('manifest')),
      'receipt': r.readNullable<String>('receipt') == null
          ? null
          : _decode(r.read<String>('receipt')),
    };
  }
}

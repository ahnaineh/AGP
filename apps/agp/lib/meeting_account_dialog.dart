import 'desktop_provider_profiles.dart';

import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';

Future<void> showMeetingAccount(
  BuildContext context,
  DesktopController controller,
  Meeting meeting,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      _MeetingAccountDialog(controller: controller, meeting: meeting),
);

class _MeetingAccountDialog extends StatefulWidget {
  const _MeetingAccountDialog({
    required this.controller,
    required this.meeting,
  });

  final DesktopController controller;
  final Meeting meeting;

  @override
  State<_MeetingAccountDialog> createState() => _MeetingAccountDialogState();
}

class _MeetingAccountDialogState extends State<_MeetingAccountDialog> {
  late var data = _read();

  @override
  void initState() {
    super.initState();
    _revision = widget.controller.backgroundSynthesisRevision;
    widget.controller.addListener(_controllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_controllerChanged);
    super.dispose();
  }

  late int _revision;
  void _controllerChanged() {
    setState(() {
      final revision = widget.controller.backgroundSynthesisRevision;
      if (revision != _revision) {
        _revision = revision;
        data = _read();
      }
    });
  }

  bool running = false;
  bool openingCitation = false;
  String? outcome;

  Future<(PageSnapshot?, List<MeetingSynthesisJob>)> _read() async {
    final store = widget.controller.memory;
    final meetingId = widget.meeting.id;
    return (
      await store.readPage(SynthesisWorker.accountId(meetingId)),
      await store.recentMeetingSynthesis(meetingId),
    );
  }

  Future<void> _synthesize({bool windowed = false}) async {
    setState(() {
      running = true;
      outcome = null;
    });
    String result;
    try {
      final attempt = await widget.controller.synthesizeMeeting(
        widget.meeting.id,
        windowed: windowed,
      );
      result = switch (attempt.status) {
        'committed' =>
          attempt.receipt!.changedRevisions.isEmpty
              ? 'Account unchanged. The review was recorded.'
              : 'Meeting account saved.',
        'idle' => 'This meeting has no available synthesis job.',
        'in_progress' => 'Window saved. Use Run next window step to continue.',
        'cancelled' => 'Synthesis cancelled.',
        _ => '${attempt.status}: ${_reason(attempt.reason)}',
      };
    } catch (_) {
      result = 'Synthesis could not finish. Check local storage and provider settings.';
    }
    if (!mounted) return;
    setState(() {
      running = false;
      outcome = result;
      data = _read();
    });
  }

  Future<void> _open(SourceRef ref) async {
    setState(() => openingCitation = true);
    try {
      await widget.controller.inspectCitation(ref);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        openingCitation = false;
        outcome = 'This source revision is unavailable.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final config = controller.providerForRole(ProviderRole.memory);
    final canSynthesize =
        !running &&
        !openingCitation &&
        !controller.providerBusy &&
        config != null;
    return PopScope(
      canPop: !running && !openingCitation,
      child: AlertDialog(
        title: Text('Meeting account · ${widget.meeting.title}'),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  config == null
                      ? 'Connect a provider to synthesize this meeting.'
                      : 'Synthesize once may send this meeting’s eligible sources '
                            'and existing account to ${config.routeLabel}. '
                            'Run next window step sends a window or selected original spans '
                            'and notes for reconciliation. Each action can incur charges and '
                            'makes at most one request.',
                ),
                if (running) const LinearProgressIndicator(),
                if (controller.backgroundSynthesisRunning)
                  const Text('Background synthesis is running.'),
                if (outcome case final message?) ...[
                  const SizedBox(height: 12),
                  Text(message),
                ],
                const Divider(),
                FutureBuilder(
                  future: data,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return const Text(
                        'Could not read the local meeting account.',
                      );
                    }
                    if (snapshot.data case (final page, final jobs)) {
                      return _details(page, jobs);
                    }
                    return const Text('Loading meeting account…');
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (running)
            TextButton(
              onPressed: widget.controller.cancel,
              child: const Text('Cancel synthesis'),
            ),
          TextButton(
            onPressed: running || openingCitation
                ? null
                : () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: canSynthesize ? () => _synthesize(windowed: true) : null,
            child: const Text('Run next window step'),
          ),
          FilledButton(
            onPressed: canSynthesize ? () => _synthesize() : null,
            child: const Text('Synthesize once'),
          ),
        ],
      ),
    );
  }

  Widget _details(
    PageSnapshot? snapshot,
    List<MeetingSynthesisJob> jobs,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (snapshot == null)
        const Text('No meeting account yet.')
      else if (snapshot.health != EvidenceHealth.supported) ...[
        Text(
          snapshot.health == EvidenceHealth.sourceRemoved
              ? 'The account was removed because its source was deleted.'
              : 'This account is stale because its transcript changed.',
        ),
        if (widget.controller.sources.isEmpty)
          const Text(
            'Add a finalized transcript before rebuilding this account.',
          )
        else
          Text(
            widget.controller.backgroundSynthesisEnabled &&
                    !widget.controller.backgroundSynthesisWaiting &&
                    !widget.controller.backgroundSynthesisPaused
                ? 'Background synthesis can rebuild it from the current transcript.'
                : 'Select Synthesize once to repair it from the current transcript.',
          ),
      ] else if (snapshot.page case final page?) ...[
        Text('Account revision ${snapshot.revision} · Evidence linked'),
        for (final block in page.blocks) ...[
          const SizedBox(height: 12),
          Text(block.heading, style: Theme.of(context).textTheme.titleSmall),
          SelectableText(block.body),
          Wrap(
            spacing: 8,
            children: [
              for (final ref in block.evidence)
                ActionChip(
                  label: Text(
                    '${ref.sourceId} / r${ref.revision}'
                    '${ref.startUtf16 == null ? '' : ' · offsets ${ref.startUtf16}–${ref.endUtf16}'}',
                  ),
                  onPressed: running || openingCitation
                      ? null
                      : () => _open(ref),
                ),
            ],
          ),
        ],
      ] else
        const Text(
          'This account is unavailable because its evidence is unavailable.',
        ),
      if (jobs.isNotEmpty) ...[
        const Divider(),
        Text(
          'Recent synthesis jobs',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final job in jobs)
          ExpansionTile(
            key: ValueKey(job.id),
            tilePadding: EdgeInsets.zero,
            title: Text('${job.sourceId} / r${job.sourceRevision}'),
            subtitle: Text(_jobSummary(job)),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            expandedAlignment: Alignment.centerLeft,
            children: [
              SelectableText('Job ${job.id} · ${job.attempts} claim(s)'),
              if (job.totalWindows case final total?) ...[
                Text(
                  '${job.completedWindows ?? total} of $total windows reviewed',
                ),
                if (job.receipt == null &&
                    job.status != 'cancelled' &&
                    job.reason != 'long_scope_limit')
                  Text(switch (job.completedWindows ?? 0) {
                    final done when done < total =>
                      '${total - done} windows and reconciliation remaining.',
                    _ when job.reconciliationSaved => 'Publication remaining.',
                    _ => 'Reconciliation and publication remaining.',
                  }),
              ],
              if (job.hasUncheckpointedAttempt &&
                  job.status != 'cancelled' &&
                  job.reason != 'long_scope_limit')
                const Text(
                  'This stage was admitted and has no saved result. It may have '
                  'incurred a charge. If interrupted, use Run next window step to retry.',
                ),
              if (job.receipt case final receipt?) ...[
                SelectableText(
                  'Receipt ${receipt.operationId} · sequence ${receipt.sequence}',
                ),
                SelectableText(
                  'Covered revisions\n${job.coverage.map((ref) => '${ref.sourceId} / r${ref.revision}').join('\n')}',
                ),
              ],
            ],
          ),
      ],
    ],
  );

  String _jobSummary(MeetingSynthesisJob job) => switch (job.status) {
    'completed' =>
      job.receipt!.changedRevisions.isEmpty
          ? 'Completed · account unchanged'
          : 'Completed · account revision ${job.receipt!.changedRevisions.values.single}',
    'blocked' => 'Blocked · ${_reason(job.reason)}',
    'deferred' => 'Deferred · ${_reason(job.reason)}',
    'in_progress' =>
      '${job.completedWindows} of ${job.totalWindows} windows reviewed',
    'cancelled' => 'Superseded or cancelled',
    'leased' => 'Claimed',
    'pending' => 'Pending',
    _ => job.status,
  };
}

String _reason(String? code) => switch (code) {
  'oversized_scope' =>
    'This meeting exceeds the full-meeting limit. Use Run next window step.',
  'long_scope_limit' =>
    'The complete evidence exceeds the window or reconciliation limit. '
        'A complete account could not be saved. The transcript remains available.',
  'executor_mismatch' =>
    'Reconnect the provider and model that started this window plan.',
  'context_conflict' ||
  'policy_denied' => 'The archive changed during synthesis.',
  'unfinished_scope' => 'This meeting contains unfinished evidence.',
  'unavailable_account' => 'The existing account requires repair.',
  'invalid_proposal' =>
    'The model did not return a valid evidence-linked account.',
  'attempts_exhausted' => 'The job reached its attempt limit.',
  'background_stage_already_attempted' =>
    'This stage requires an explicit manual retry.',
  'background_already_attempted' => 'This evidence already had a synthesis attempt. A manual retry may incur charges.',
  'executor_failed' =>
    'Synthesis could not finish. Check provider settings and the network.',
  'cancelled' => 'Synthesis cancelled.',
  'provider_timeout' || 'execution_timeout' =>
    'The request timed out. Provider charges may still apply.',
  null => 'No details available.',
  _ => 'Synthesis stopped ($code).',
};

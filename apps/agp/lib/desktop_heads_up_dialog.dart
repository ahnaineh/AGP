import 'package:flutter/material.dart';

import 'desktop_heads_up.dart';
import 'desktop_heads_up_calendar.dart';
import 'desktop_integration_review.dart';
import 'desktop_integrations.dart';

Future<void> showHeadsUp(
  BuildContext context,
  DesktopHeadsUp detector, {
  String? meetingId,
  CalendarDraftHandoff? onCalendarDraft,
  DesktopIntegrations? integrations,
}) => showDialog<void>(
  context: context,
  builder: (_) => _HeadsUpReview(
    detector: detector,
    meetingId: meetingId,
    onCalendarDraft: onCalendarDraft,
    integrations: integrations,
  ),
);

class _HeadsUpReview extends StatefulWidget {
  const _HeadsUpReview({
    required this.detector,
    this.meetingId,
    this.onCalendarDraft,
    this.integrations,
  });

  final DesktopHeadsUp detector;
  final String? meetingId;
  final CalendarDraftHandoff? onCalendarDraft;
  final DesktopIntegrations? integrations;

  @override
  State<_HeadsUpReview> createState() => _HeadsUpReviewState();
}

class _HeadsUpReviewState extends State<_HeadsUpReview> {
  String? _selected;
  bool _dismissed = false;
  final _calendarReceipts = <String, IntegrationReceipt>{};

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.detector,
    builder: (context, _) {
      final detector = widget.detector;
      final meetings = detector.meetings;
      final meeting = widget.meetingId ?? _selected ?? meetings.firstOrNull;
      final items = meeting == null ? <HeadsUpItem>[] : detector.items(meeting);
      final visible = items.where((item) => _dismissed || !item.dismissed);
      final zone = detector.deadlineTimezone;
      final drafts = {
        for (final item in visible)
          if (!item.dismissed)
            item.id: headsUpCalendarFields(
              item,
              deadlineTimezone: zone,
              turnWallTime: detector.turnWallTime,
            ),
      };
      return AlertDialog(
        title: const Text('Meeting heads-up'),
        content: SizedBox(
          width: 620,
          child: ListView(
            shrinkWrap: true,
            children: [
              if (widget.meetingId == null && meetings.isNotEmpty)
                DropdownButton<String>(
                  isExpanded: true,
                  value: meeting,
                  onChanged: (value) => setState(() => _selected = value),
                  items: [
                    for (final id in meetings)
                      DropdownMenuItem(
                        value: id,
                        child: Text(_recordingLabel(id)),
                      ),
                  ],
                ),
              if (widget.meetingId != null)
                if (detector.issue case final issue?) Text(issue),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Deadline time zone'),
                subtitle: Text(
                  zone.isEmpty
                      ? 'Set the time zone used in your meetings'
                      : zone,
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _editDeadlineTimezone(zone),
              ),
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('No follow-ups to review yet.'),
                ),
              for (final item in visible)
                ExpansionTile(
                  key: ValueKey(item.id),
                  initiallyExpanded:
                      drafts[item.id]?.hasWeekdayDeadline ?? false,
                  tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: const Icon(Icons.flag_outlined, size: 18),
                  title: Text(
                    headsUpTitle(item),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  subtitle: Text(
                    [
                      if (drafts[item.id] case final draft?
                          when draft.hasWeekdayDeadline &&
                              draft.start.isNotEmpty)
                        _deadlineLabel(context, draft)
                      else
                        _kind(item.history.last.kind),
                      if (item.editedTitle != null) 'Edited',
                      if (item.dismissed) 'Dismissed',
                    ].join(' · '),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Revision(
                      item.history.last,
                      showTitle: item.editedTitle != null,
                      showDeadlineContext:
                          drafts[item.id]?.hasWeekdayDeadline ?? false,
                    ),
                    if (item.history.length > 1)
                      ExpansionTile(
                        key: ValueKey('${item.id}-history'),
                        tilePadding: EdgeInsets.zero,
                        title: const Text('Earlier versions'),
                        expandedCrossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final revision in item.history.reversed.skip(1))
                            _Revision(revision, showTitle: true),
                        ],
                      ),
                    if (_calendarReceipts[item.id] case final receipt?)
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text('Calendar event confirmed'),
                          if (receipt.sourceUrl case final url?)
                            TextButton(
                              onPressed: () async {
                                try {
                                  await widget.integrations!.openUrl(url);
                                } catch (_) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Could not open the event.',
                                        ),
                                      ),
                                    );
                                  }
                                }
                              },
                              child: const Text('Open event'),
                            ),
                        ],
                      ),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (!item.dismissed)
                          TextButton(
                            onPressed: () => _edit(item),
                            child: const Text('Edit title'),
                          ),
                        TextButton(
                          onPressed: () => _change(
                            () => detector.dismiss(item, !item.dismissed),
                          ),
                          child: Text(item.dismissed ? 'Restore' : 'Dismiss'),
                        ),
                        if (!item.dismissed &&
                            const {
                              HeadsUpKind.agreed,
                              HeadsUpKind.corrected,
                              HeadsUpKind.action,
                            }.contains(item.history.last.kind))
                          TextButton.icon(
                            onPressed: () =>
                                _calendar(item, drafts[item.id]!, zone),
                            icon: const Icon(Icons.event_outlined),
                            label: Text(
                              drafts[item.id]?.hasWeekdayDeadline == true &&
                                      drafts[item.id]!.start.isNotEmpty
                                  ? 'Approve event'
                                  : 'Calendar draft',
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              if (items.any((item) => item.dismissed))
                CheckboxListTile(
                  value: _dismissed,
                  onChanged: (value) => setState(() => _dismissed = value!),
                  title: const Text('Show dismissed'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );

  Future<void> _edit(HeadsUpItem item) async {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => _EditTitle(headsUpTitle(item)),
    );
    if (title != null && mounted) {
      _change(() => widget.detector.edit(item, title));
    }
  }

  void _change(VoidCallback update) {
    try {
      update();
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the heads-up change.')),
      );
    }
  }

  Future<void> _editDeadlineTimezone(String initial) async {
    var value = initial;
    final form = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Deadline time zone'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: initial,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Asia/Beirut'),
            onChanged: (text) => value = text.trim(),
            validator: (_) => value.isEmpty || validDeadlineTimezone(value)
                ? null
                : 'Enter a valid time zone such as Asia/Beirut.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(dialog, value);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (mounted && result != null) {
      _change(() => widget.detector.setDeadlineTimezone(result));
    }
  }

  Future<void> _calendar(
    HeadsUpItem item,
    HeadsUpCalendarFields prefill,
    String zone,
  ) async {
    final handoff = widget.onCalendarDraft;
    final integrations = widget.integrations;
    void checkCurrent() {
      final current = widget.detector
          .items(item.meetingId)
          .where((candidate) => candidate.id == item.id)
          .firstOrNull;
      if (current == null ||
          current.dismissed ||
          (prefill.hasWeekdayDeadline &&
              prefill.start.isNotEmpty &&
              widget.detector.deadlineTimezone != zone) ||
          current.history.length != item.history.length ||
          current.editedTitle != item.editedTitle) {
        throw const IntegrationFailure(
          'The follow-up changed. Reopen the draft to see the latest evidence.',
        );
      }
    }

    final receipt = await showDialog<IntegrationReceipt>(
      context: context,
      builder: (draftContext) => _CalendarDraft(
        item: item,
        prefill: prefill,
        onHandoff: handoff == null && integrations == null
            ? null
            : (draft) async {
                checkCurrent();
                if (handoff != null) {
                  await handoff(draft);
                  return const IntegrationReceipt(
                    outcome: IntegrationOutcome.sent,
                  );
                }
                return reviewAndExecuteIntegrationAction(
                  draftContext,
                  integrations!,
                  operationId: 'heads-up/${draft.itemId}',
                  action: CalendarEventAction(
                    title: draft.title,
                    start: draft.start,
                    end: draft.end,
                    timezone: draft.timezone,
                    attendees: draft.attendees,
                  ),
                  checkCurrent: checkCurrent,
                );
              },
      ),
    );
    if (mounted &&
        receipt?.outcome == IntegrationOutcome.sent &&
        handoff == null) {
      setState(() => _calendarReceipts[item.id] = receipt!);
    }
  }
}

String _deadlineLabel(BuildContext context, HeadsUpCalendarFields draft) {
  final localizations = MaterialLocalizations.of(context);
  final date = DateTime.parse(draft.start.substring(0, 10));
  final time = TimeOfDay(
    hour: int.parse(draft.start.substring(11, 13)),
    minute: int.parse(draft.start.substring(14, 16)),
  );
  return '${localizations.formatFullDate(date)} · '
      '${localizations.formatTimeOfDay(time)} · ${draft.timezone}';
}

String _recordingLabel(String id) {
  final micros = int.tryParse(id.split('-').elementAtOrNull(1) ?? '');
  if (micros == null) return id;
  final local = DateTime.fromMicrosecondsSinceEpoch(micros).toLocal();
  return 'Recording · ${local.toString().substring(0, 16)}';
}

String _kind(HeadsUpKind kind) => switch (kind) {
  HeadsUpKind.proposal => 'Proposal',
  HeadsUpKind.agreed => 'Agreement',
  HeadsUpKind.corrected => 'Correction',
  HeadsUpKind.conflict => 'Conflicting accounts',
  HeadsUpKind.action => 'Action',
};

class _Revision extends StatelessWidget {
  const _Revision(
    this.revision, {
    required this.showTitle,
    this.showDeadlineContext = false,
  });
  final HeadsUpRevision revision;
  final bool showTitle;
  final bool showDeadlineContext;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showTitle)
            Text(
              '${_kind(revision.kind)} · ${revision.title}',
              style: textTheme.titleSmall,
            ),
          for (final source in revision.evidence)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 0, 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${source.turn.speaker} · '
                    '${source.turn.track == 'playbackStream' ? 'App playback' : 'Microphone'} · '
                    '${_meetingOffset(source.turn.startMs)} · '
                    '${_seconds(source.turn.startMs)}–${_seconds(source.turn.endMs)} s · '
                    '${source.turn.epoch == 'initial' ? 'Start' : 'Resume ${int.tryParse(source.turn.epoch.split('-').last) ?? source.turn.epoch}'}'
                    ' · Connection ${source.turn.connection}',
                    style: textTheme.labelSmall,
                  ),
                  SelectableText('“${source.quote}”'),
                  if (showDeadlineContext && source.quote != source.turn.text)
                    SelectableText('Full turn: “${source.turn.text}”'),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _seconds(int ms) => (ms / 1000).toStringAsFixed(2);

String _meetingOffset(int ms) {
  final seconds = ms ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class _EditTitle extends StatelessWidget {
  const _EditTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    final form = GlobalKey<FormState>();
    var value = title;
    void save() {
      if (form.currentState!.validate()) Navigator.pop(context, value);
    }

    return AlertDialog(
      title: const Text('Edit follow-up title'),
      content: Form(
        key: form,
        child: TextFormField(
          autofocus: true,
          initialValue: title,
          decoration: const InputDecoration(labelText: 'Title'),
          maxLength: 140,
          onChanged: (text) => value = text,
          validator: (text) => text!.trim().isEmpty ? 'Enter a title.' : null,
          onFieldSubmitted: (_) => save(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: save, child: const Text('Save title')),
      ],
    );
  }
}

class _CalendarDraft extends StatefulWidget {
  const _CalendarDraft({
    required this.item,
    required this.prefill,
    this.onHandoff,
  });

  final HeadsUpItem item;
  final HeadsUpCalendarFields prefill;
  final Future<IntegrationReceipt?> Function(HeadsUpCalendarDraft)? onHandoff;

  @override
  State<_CalendarDraft> createState() => _CalendarDraftState();
}

class _CalendarDraftState extends State<_CalendarDraft> {
  final _form = GlobalKey<FormState>();
  late String _title = headsUpTitle(widget.item);
  late final _prefill = widget.prefill;
  late String _start = _prefill.start;
  late String _end = _prefill.end;
  late String _zone = _prefill.timezone;
  late String _attendees = _prefill.attendees.join(', ');
  String? _error;
  bool _busy = false;

  List<String> get _emails => _attendees
      .split(',')
      .map((email) => email.trim())
      .where((email) => email.isNotEmpty)
      .toSet()
      .toList();

  Future<void> _send() async {
    if (_busy || !_form.currentState!.validate()) return;
    if (!parseHeadsUpInstant(_end.trim())!
        .isAfter(parseHeadsUpInstant(_start.trim())!)) {
      setState(() => _error = 'End must be after start.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final activeDraft = ModalRoute.of(context)!;
    final navigator = Navigator.of(context);
    try {
      final receipt = await widget.onHandoff!((
        itemId: widget.item.id,
        title: _title.trim(),
        start: _start.trim(),
        end: _end.trim(),
        timezone: _zone.trim(),
        attendees: List.unmodifiable(_emails),
      ));
      if (!mounted) return;
      if (receipt?.outcome == IntegrationOutcome.sent && activeDraft.isActive) {
        navigator.removeRoute(activeDraft, receipt);
        return;
      }
      setState(() {
        _busy = false;
        if (receipt != null) {
          _error = 'Calendar did not confirm the result. Review the same details to check the event without sending it again.';
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error is IntegrationFailure ? error.message : 'Could not open calendar review. Check the item and calendar connection.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: const Text('Review calendar draft'),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _form,
          child: ListView(
            shrinkWrap: true,
            children: [
              TextFormField(
                initialValue: _title,
                enabled: !_busy,
                decoration: const InputDecoration(labelText: 'Title'),
                onChanged: (value) => _title = value,
                validator: (text) =>
                    text!.trim().isEmpty ? 'Enter a title.' : null,
                maxLength: 140,
              ),
              if (_prefill.hasWeekdayDeadline && _prefill.start.isEmpty)
                for (final source in widget.item.history.last.evidence) ...[
                  SelectableText('“${source.quote}”'),
                  if (source.quote != source.turn.text)
                    SelectableText('Full turn: “${source.turn.text}”'),
                ],
              _timeField('Start', _start, (value) => _start = value),
              if (_prefill.hasWeekdayDeadline && _prefill.start.isNotEmpty)
                const Text(
                  'Default duration: 15 minutes. You can edit the end time.',
                ),
              const SizedBox(height: 12),
              _timeField('End', _end, (value) => _end = value),
              const SizedBox(height: 12),
              TextFormField(
                enabled: !_busy,
                initialValue: _zone,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'Timezone',
                  hintText: 'Asia/Beirut',
                ),
                onChanged: (value) => _zone = value,
                validator: (value) => validHeadsUpTimezone(value!.trim())
                    ? null
                    : 'Enter a timezone such as Asia/Beirut.',
              ),
              TextFormField(
                enabled: !_busy,
                initialValue: _attendees,
                maxLength: 1000,
                decoration: const InputDecoration(
                  labelText: 'Attendee emails, separated by commas',
                  helperText:
                      'Verify each address. Add missing invitees by email.',
                ),
                onChanged: (value) => _attendees = value,
                validator: (_) => _emails.every(validHeadsUpEmail)
                    ? null
                    : 'Enter valid attendee emails.',
              ),
              if (_error != null) Text(_error!),
              if (widget.onHandoff == null)
                const Text('Calendar handoff is unavailable.'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || widget.onHandoff == null ? null : _send,
          child: Text(_busy ? 'Opening…' : 'Open in calendar review'),
        ),
      ],
    ),
  );

  Widget _timeField(
    String label,
    String initial,
    ValueChanged<String> change,
  ) => TextFormField(
    initialValue: initial,
    enabled: !_busy,
    decoration: InputDecoration(
      labelText: label,
      hintText: '2026-12-03T10:00+02:00',
    ),
    onChanged: change,
    validator: (text) => parseHeadsUpInstant(text!.trim()) != null
        ? null
        : 'Enter a date and time with a UTC offset.',
  );
}

import 'package:flutter/material.dart';

import 'desktop_heads_up.dart';
import 'desktop_heads_up_actions.dart';
import 'desktop_heads_up_calendar.dart';
import 'desktop_integration_review.dart';
import 'desktop_integrations.dart';
import 'iana_time_zones.dart';
import 'ui/theme/agp_theme_tokens.dart';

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
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      final detector = widget.detector;
      final meetings = detector.meetings;
      final meeting = widget.meetingId ?? _selected ?? meetings.firstOrNull;
      final items = meeting == null ? <HeadsUpItem>[] : detector.items(meeting);
      final visible = items.where((item) => _dismissed || !item.dismissed);
      final zone = detector.timeZone;
      final drafts = {
        for (final item in visible) item.id: headsUpCalendarFields(item),
      };
      return AlertDialog(
        title: const Text('Meeting heads-up'),
        content: SizedBox(
          width: 620,
          child: ListView(
            shrinkWrap: true,
            children: [
              if (widget.meetingId == null && meetings.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(bottom: tokens.spaceMd),
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Recording',
                      contentPadding: EdgeInsets.symmetric(horizontal: 12),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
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
                    ),
                  ),
                ),
              if (widget.meetingId != null)
                if (detector.issue case final issue?)
                  Padding(
                    padding: EdgeInsets.only(bottom: tokens.spaceMd),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.warningSoft,
                        borderRadius: BorderRadius.circular(tokens.radiusMd),
                        border: Border.all(
                          color: tokens.warning.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(tokens.spaceSm + 2),
                        child: Text(
                          issue,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.warning,
                          ),
                        ),
                      ),
                    ),
                  ),
              Padding(
                padding: EdgeInsets.only(bottom: tokens.spaceXs),
                child: Material(
                  color: tokens.surfaceSubtle,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(tokens.radiusMd),
                    side: BorderSide(color: tokens.borderSubtle),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: tokens.spaceMd,
                    ),
                    title: Text(
                      'Your time zone',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      zone.isEmpty
                          ? 'Set it so meeting dates can become calendar events'
                          : zone,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                    trailing: Icon(
                      Icons.edit_outlined,
                      size: 18,
                      color: tokens.textSecondary,
                    ),
                    onTap: () => _editTimeZone(zone),
                  ),
                ),
              ),
              if (visible.isEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(tokens.spaceMd),
                      child: Text(
                        'No follow-ups to review yet.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              for (final item in visible)
                Builder(
                  builder: (context) {
                    final kind = item.history.last.kind;
                    final draft = drafts[item.id]!;
                    final (Color kindBg, Color kindFg) = switch (kind) {
                      HeadsUpKind.agreed => (
                        tokens.successSoft,
                        tokens.success,
                      ),
                      HeadsUpKind.corrected => (tokens.infoSoft, tokens.info),
                      HeadsUpKind.conflict => (
                        tokens.warningSoft,
                        tokens.warning,
                      ),
                      HeadsUpKind.action => (tokens.accentSoft, tokens.accent),
                      HeadsUpKind.proposal => (
                        tokens.surfaceSubtle,
                        tokens.textSecondary,
                      ),
                    };
                    return Padding(
                      padding: EdgeInsets.only(bottom: tokens.spaceXs),
                      child: Material(
                        color: tokens.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(tokens.radiusMd),
                          side: BorderSide(color: tokens.borderSubtle),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ExpansionTile(
                          key: ValueKey(item.id),
                          initiallyExpanded: draft.event != null,
                          shape: const Border(),
                          collapsedShape: const Border(),
                          tilePadding: EdgeInsets.symmetric(
                            horizontal: tokens.spaceMd,
                          ),
                          leading: DecoratedBox(
                            decoration: BoxDecoration(
                              color: kindBg,
                              borderRadius: BorderRadius.circular(
                                tokens.radiusSm,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Icon(
                                Icons.flag_outlined,
                                size: 17,
                                color: kindFg,
                              ),
                            ),
                          ),
                          title: Text(
                            headsUpTitle(item),
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: item.dismissed
                                  ? tokens.textMuted
                                  : tokens.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            [
                              _kind(item.history.last, draft),
                              if (item.editedTitle != null) 'Edited',
                              if (item.dismissed) 'Dismissed',
                            ].join(' · '),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: kindFg,
                            ),
                          ),
                          childrenPadding: EdgeInsets.fromLTRB(
                            tokens.spaceMd,
                            0,
                            tokens.spaceMd,
                            tokens.spaceSm,
                          ),
                          expandedCrossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _Revision(
                              item.history.last,
                              showTitle: item.editedTitle != null,
                              showFullTurns: draft.event != null,
                            ),
                            if (item.history.length > 1)
                              ExpansionTile(
                                key: ValueKey('${item.id}-history'),
                                shape: const Border(),
                                collapsedShape: const Border(),
                                tilePadding: EdgeInsets.zero,
                                title: Text(
                                  'Earlier versions',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                                expandedCrossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  for (final revision
                                      in item.history.reversed.skip(1))
                                    _Revision(revision, showTitle: true),
                                ],
                              ),
                            if (_calendarReceipts[item.id] case final receipt?)
                              Padding(
                                padding: EdgeInsets.only(
                                  bottom: tokens.spaceSm,
                                ),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: tokens.successSoft,
                                    borderRadius: BorderRadius.circular(
                                      tokens.radiusMd,
                                    ),
                                    border: Border.all(
                                      color: tokens.success.withValues(
                                        alpha: 0.3,
                                      ),
                                    ),
                                  ),
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: tokens.spaceMd,
                                      vertical: tokens.spaceXs + 2,
                                    ),
                                    child: Wrap(
                                      spacing: tokens.spaceSm,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          'Calendar event confirmed',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(color: tokens.success),
                                        ),
                                        if (receipt.sourceUrl case final url?)
                                          TextButton(
                                            onPressed: () async {
                                              try {
                                                await widget.integrations!
                                                    .openUrl(url);
                                              } catch (_) {
                                                if (context.mounted) {
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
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
                                  ),
                                ),
                              ),
                            Wrap(
                              spacing: tokens.spaceSm,
                              runSpacing: tokens.spaceXs,
                              children: [
                                if (!item.dismissed)
                                  TextButton(
                                    onPressed: () => _edit(item),
                                    child: const Text('Edit title'),
                                  ),
                                TextButton(
                                  onPressed: () => _change(
                                    () =>
                                        detector.dismiss(item, !item.dismissed),
                                  ),
                                  child: Text(
                                    item.dismissed ? 'Restore' : 'Dismiss',
                                  ),
                                ),
                                if (!item.dismissed &&
                                    const {
                                      HeadsUpKind.agreed,
                                      HeadsUpKind.corrected,
                                      HeadsUpKind.action,
                                    }.contains(kind))
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      backgroundColor: tokens.accentSoft,
                                      foregroundColor: tokens.accent,
                                    ),
                                    onPressed: () => _calendar(item, draft),
                                    icon: const Icon(
                                      Icons.event_outlined,
                                      size: 17,
                                    ),
                                    label: Text(
                                      draft.start.isNotEmpty &&
                                              draft.event != null
                                          ? 'Approve event'
                                          : 'Calendar draft',
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              if (items.any((item) => item.dismissed))
                CheckboxListTile(
                  value: _dismissed,
                  onChanged: (value) => setState(() => _dismissed = value!),
                  title: Text(
                    'Show dismissed',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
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

  Future<void> _editTimeZone(String initial) async {
    var value = initial;
    final form = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Your time zone'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: initial,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Asia/Beirut'),
            onChanged: (text) => value = text.trim(),
            validator: (_) => value.isEmpty || validIanaTimeZone(value)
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
      _change(() => widget.detector.setTimeZone(result));
    }
  }

  Future<void> _calendar(
    HeadsUpItem item,
    HeadsUpCalendarFields prefill,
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

String _recordingLabel(String id) {
  final micros = int.tryParse(id.split('-').elementAtOrNull(1) ?? '');
  if (micros == null) return id;
  final local = DateTime.fromMicrosecondsSinceEpoch(micros).toLocal();
  return 'Recording · ${local.toString().substring(0, 16)}';
}

/// With a [draft], a structured action shows what the draft will contain.
String _kind(HeadsUpRevision revision, [HeadsUpCalendarFields? draft]) {
  if (revision.action case final action?) {
    if (headsUpAction(action.name) case final type?) {
      return [
        type.label,
        if (action.args case final args?
            when draft == null || (draft.event?.date.isNotEmpty ?? false))
          type.describe(args)
        else
          'Date and time need review',
      ].join(' · ');
    }
  }
  return switch (revision.kind) {
    HeadsUpKind.proposal => 'Proposal',
    HeadsUpKind.agreed => 'Agreement',
    HeadsUpKind.corrected => 'Correction',
    HeadsUpKind.conflict => 'Conflicting accounts',
    HeadsUpKind.action => 'Action',
  };
}

class _Revision extends StatelessWidget {
  const _Revision(
    this.revision, {
    required this.showTitle,
    this.showFullTurns = false,
  });
  final HeadsUpRevision revision;
  final bool showTitle;
  final bool showFullTurns;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spaceXs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showTitle)
            Text(
              '${_kind(revision)} · ${revision.title}',
              style: textTheme.titleSmall?.copyWith(color: tokens.textPrimary),
            ),
          for (final source in revision.evidence)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surfaceSubtle,
                  border: Border(
                    left: BorderSide(color: tokens.accent, width: 2.5),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 8, 4),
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
                        style: textTheme.labelSmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                      SelectableText(
                        '“${source.quote}”',
                        style: textTheme.bodyMedium?.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                      if (showFullTurns && source.quote != source.turn.text)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: SelectableText(
                            'Full turn: “${source.turn.text}”',
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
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
  late final _prefill = widget.prefill;
  late String _title = switch (_prefill.event?.title) {
    final title? when title.isNotEmpty && widget.item.editedTitle == null =>
      title,
    _ => headsUpTitle(widget.item),
  };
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
        timezone: canonicalTimeZone(_zone.trim())!,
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
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return PopScope(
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
                if (_prefill.event case final event?
                    when _prefill.start.isEmpty) ...[
                  Padding(
                    padding: EdgeInsets.only(bottom: tokens.spaceSm),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.surfaceSubtle,
                        borderRadius: BorderRadius.circular(tokens.radiusMd),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(tokens.spaceSm + 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              event.date.isEmpty
                                  ? 'Enter the date and time from the quotes.'
                                  : 'Date: ${event.date}. Enter the time.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            for (final source
                                in widget.item.history.last.evidence) ...[
                              const SizedBox(height: 4),
                              SelectableText(
                                '“${source.quote}”',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.textPrimary,
                                ),
                              ),
                              if (source.quote != source.turn.text)
                                SelectableText(
                                  'Full turn: “${source.turn.text}”',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                _timeField('Start', _start, (value) => _start = value),
                if (_prefill.event != null && _prefill.start.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: tokens.spaceXs),
                    child: Text(
                      'Check the times against the quotes before you continue.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                SizedBox(height: tokens.spaceMd),
                _timeField('End', _end, (value) => _end = value),
                SizedBox(height: tokens.spaceMd),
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
                if (_error != null)
                  Padding(
                    padding: EdgeInsets.only(top: tokens.spaceSm),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.dangerSoft,
                        borderRadius: BorderRadius.circular(tokens.radiusMd),
                        border: Border.all(
                          color: tokens.danger.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(tokens.spaceSm + 2),
                        child: Text(
                          _error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.danger,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.onHandoff == null)
                  Padding(
                    padding: EdgeInsets.only(top: tokens.spaceSm),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.warningSoft,
                        borderRadius: BorderRadius.circular(tokens.radiusMd),
                        border: Border.all(
                          color: tokens.warning.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(tokens.spaceSm + 2),
                        child: Text(
                          'Calendar handoff is unavailable.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.warning,
                          ),
                        ),
                      ),
                    ),
                  ),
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
  }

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

import 'desktop_agent_actions.dart';
import 'ui/heads_up/heads_up_follow_up.dart';

import 'package:flutter/material.dart';

import 'desktop_heads_up.dart';
import 'desktop_heads_up_calendar.dart';
import 'desktop_integration_review.dart';
import 'desktop_integrations.dart';
import 'iana_time_zones.dart';
import 'ui/duo/duo_mark.dart';
import 'ui/heads_up/heads_up_card.dart';
import 'ui/heads_up/heads_up_style.dart';
import 'ui/theme/agp_theme_tokens.dart';

/// Opens the Heads Up review. [focusItemId] scrolls to and highlights one
/// item (e.g. opened from a pop-up); [calendarItemId] also opens that item's
/// calendar draft.
Future<void> showHeadsUp(
  BuildContext context,
  DesktopHeadsUp detector, {
  String? meetingId,
  CalendarDraftHandoff? onCalendarDraft,
  DesktopIntegrations? integrations,
  String? focusItemId,
  String? calendarItemId,
  DesktopAgentActions? agentActions,
  ValueChanged<String>? onOpenMeeting,
}) => showDialog<void>(
  context: context,
  builder: (_) => _HeadsUpReview(
    detector: detector,
    meetingId: meetingId,
    onCalendarDraft: onCalendarDraft,
    integrations: integrations,
    focusItemId: focusItemId ?? calendarItemId,
    calendarItemId: calendarItemId,
    agentActions: agentActions,
    onOpenMeeting: onOpenMeeting,
  ),
);

class _HeadsUpReview extends StatefulWidget {
  const _HeadsUpReview({
    required this.detector,
    this.meetingId,
    this.onCalendarDraft,
    this.integrations,
    this.focusItemId,
    this.calendarItemId,
    this.agentActions,
    this.onOpenMeeting,
  });

  final DesktopAgentActions? agentActions;
  final ValueChanged<String>? onOpenMeeting;
  final DesktopHeadsUp detector;
  final String? meetingId;
  final CalendarDraftHandoff? onCalendarDraft;
  final DesktopIntegrations? integrations;
  final String? focusItemId;
  final String? calendarItemId;

  @override
  State<_HeadsUpReview> createState() => _HeadsUpReviewState();
}

class _HeadsUpReviewState extends State<_HeadsUpReview> {
  String? _selected;
  bool _dismissed = false;
  HeadsUpGrouping _grouping = HeadsUpGrouping.kind;
  final _calendarReceipts = <String, IntegrationReceipt>{};
  final _scroll = ScrollController();
  final _focusKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.focusItemId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final meeting = widget.meetingId;
      final item = meeting == null
          ? null
          : widget.detector
                .items(meeting)
                .where((item) => item.id == widget.focusItemId)
                .firstOrNull;
      if (item == null) return;
      if (item.dismissed && !_dismissed) setState(() => _dismissed = true);
      _change(() => widget.detector.markSeen([item]));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final target = _focusKey.currentContext;
        if (target != null) {
          Scrollable.ensureVisible(
            target,
            alignment: 0.1,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 250),
          );
        }
        if (widget.calendarItemId == item.id && headsUpCanCalendar(item)) {
          _calendar(item, headsUpCalendarFields(item));
        }
      });
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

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
      final listed = visible.toList();
      final newCount = listed
          .where(
            (item) =>
                !item.dismissed && detector.seen(item) != HeadsUpSeen.seen,
          )
          .length;
      HeadsUpStatus statusOf(HeadsUpItem item) =>
          headsUpStatus(item, detector.seen(item));
      return AlertDialog(
        titlePadding: EdgeInsets.fromLTRB(
          tokens.spaceLg + 8,
          tokens.spaceLg + 4,
          tokens.spaceLg + 8,
          0,
        ),
        title: Row(
          children: [
            const DuoMark(size: 34, pose: DuoPose.headsUp, animate: false),
            SizedBox(width: tokens.spaceSm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Meeting heads-up'),
                  Text(
                    _summary(listed),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 640,
          // Built eagerly (one meeting's items) so Open can scroll to any
          // item, including ones below the first screen.
          child: SingleChildScrollView(
            controller: _scroll,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                          onChanged: (value) =>
                              setState(() => _selected = value),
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
                  padding: EdgeInsets.only(bottom: tokens.spaceSm),
                  child: Row(
                    children: [
                      Expanded(
                        child: HeadsUpToolbar(
                          grouping: _grouping,
                          onGrouping: (value) =>
                              setState(() => _grouping = value),
                          newCount: newCount,
                          onMarkAllSeen: () => _change(
                            () => detector.markSeen(
                              listed.where((item) => !item.dismissed),
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: zone.isEmpty
                            ? 'Set your time zone so meeting dates can become '
                                  'calendar events'
                            : 'Your time zone: $zone',
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            foregroundColor: zone.isEmpty
                                ? tokens.warning
                                : tokens.textSecondary,
                          ),
                          onPressed: () => _editTimeZone(zone),
                          icon: const Icon(Icons.public, size: 15),
                          label: Text(
                            zone.isEmpty ? 'Your time zone' : zone,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (listed.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
                    child: HeadsUpEmptyState(live: widget.meetingId != null),
                  ),
                ...headsUpListChildren(
                  context: context,
                  items: listed,
                  grouping: _grouping,
                  resting: detector.isResting,
                  card: (item) {
                    final draft = drafts[item.id]!;
                    final focused = item.id == widget.focusItemId;
                    final followUp = headsUpFollowUpActions(
                      context,
                      detector: detector,
                      item: item,
                      integrations: widget.integrations,
                      agentActions: widget.agentActions,
                    );
                    return HeadsUpItemCard(
                      speakerNames: detector.evidenceSpeakerNames,
                      state: followUp.state,
                      onToggleDone: followUp.onToggleDone,
                      onSnooze: followUp.onSnooze,
                      onRemind: followUp.onRemind,
                      onSlackDraft: followUp.onSlackDraft,
                      onOpenMeeting: (id, _) {
                        if (widget.onOpenMeeting case final open?) {
                          Navigator.of(context).pop();
                          open(id);
                        } else if (widget.meetingId == null) {
                          setState(() => _selected = id);
                        }
                      },
                      key: focused ? _focusKey : ValueKey(item.id),
                      item: item,
                      status: statusOf(item),
                      draft: draft,
                      focused: focused,
                      initiallyExpanded: draft.event != null,
                      calendarReceipt: _calendarReceipts[item.id],
                      onSeen: () => _change(() => detector.markSeen([item])),
                      onEditTitle: () => _edit(item),
                      onToggleDismiss: () => _change(
                        () => detector.dismiss(item, !item.dismissed),
                      ),
                      onCalendarDraft: () {
                        _change(() => detector.markSeen([item]));
                        _calendar(item, draft);
                      },
                      onOpenReceiptUrl: (url) async {
                        try {
                          await widget.integrations!.openUrl(url);
                        } catch (_) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Could not open the event.'),
                              ),
                            );
                          }
                        }
                      },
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

  static String _summary(List<HeadsUpItem> items) {
    final open = items.where((item) => !item.dismissed).toList();
    if (open.isEmpty) return 'Nothing to review';
    final counts = <HeadsUpKind, int>{};
    for (final item in open) {
      counts.update(item.history.last.kind, (n) => n + 1, ifAbsent: () => 1);
    }
    return [
      for (final kind in headsUpKindOrder)
        if (counts[kind] case final n?)
          '$n ${n == 1 ? headsUpKindName(kind).toLowerCase() : headsUpKindPlural(kind).toLowerCase()}',
    ].join(' · ');
  }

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

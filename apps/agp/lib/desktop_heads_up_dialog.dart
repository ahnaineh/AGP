import 'package:flutter/material.dart';

import 'desktop_heads_up.dart';

Future<void> showHeadsUp(
  BuildContext context,
  DesktopHeadsUp detector, {
  String? meetingId,
  CalendarDraftHandoff? onCalendarDraft,
}) => showDialog<void>(
  context: context,
  builder: (_) => _HeadsUpReview(
    detector: detector,
    meetingId: meetingId,
    onCalendarDraft: onCalendarDraft,
  ),
);

class _HeadsUpReview extends StatefulWidget {
  const _HeadsUpReview({
    required this.detector,
    this.meetingId,
    this.onCalendarDraft,
  });

  final DesktopHeadsUp detector;
  final String? meetingId;
  final CalendarDraftHandoff? onCalendarDraft;

  @override
  State<_HeadsUpReview> createState() => _HeadsUpReviewState();
}

class _HeadsUpReviewState extends State<_HeadsUpReview> {
  String? _selected;
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.detector,
    builder: (context, _) {
      final detector = widget.detector;
      final meetings = detector.meetings;
      final meeting = widget.meetingId ?? _selected ?? meetings.firstOrNull;
      final items = meeting == null ? <HeadsUpItem>[] : detector.items(meeting);
      final visible = items.where((item) => _dismissed || !item.dismissed);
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
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('No follow-ups to review yet.'),
                ),
              for (final item in visible)
                Card(
                  key: ValueKey(item.id),
                  child: ExpansionTile(
                    key: ValueKey(item.id),
                    title: Text(headsUpTitle(item)),
                    subtitle: Text(
                      [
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
                      ),
                      if (item.history.length > 1)
                        ExpansionTile(
                          key: ValueKey('${item.id}-history'),
                          tilePadding: EdgeInsets.zero,
                          title: const Text('Earlier versions'),
                          expandedCrossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final revision in item.history.reversed.skip(
                              1,
                            ))
                              _Revision(revision, showTitle: true),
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
                              onPressed: () => _calendar(item),
                              icon: const Icon(Icons.event_outlined),
                              label: const Text('Calendar draft'),
                            ),
                        ],
                      ),
                    ],
                  ),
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

  Future<void> _calendar(HeadsUpItem item) => showDialog<void>(
    context: context,
    builder: (_) => _CalendarDraft(
      item: item,
      onHandoff: widget.onCalendarDraft == null
          ? null
          : (draft) async {
              final current = widget.detector
                  .items(item.meetingId)
                  .firstWhere((candidate) => candidate.id == item.id);
              if (current.dismissed ||
                  current.history.length != item.history.length ||
                  current.editedTitle != item.editedTitle) {
                throw StateError(
                  'The item changed. Reopen the draft to review it.',
                );
              }
              await widget.onCalendarDraft!(draft);
            },
    ),
  );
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
  const _Revision(this.revision, {required this.showTitle});
  final HeadsUpRevision revision;
  final bool showTitle;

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
                    '${_seconds(source.turn.startMs)}–${_seconds(source.turn.endMs)} s · '
                    '${source.turn.epoch == 'initial' ? 'Start' : 'Resume ${int.tryParse(source.turn.epoch.split('-').last) ?? source.turn.epoch}'}'
                    ' · Connection ${source.turn.connection}',
                    style: textTheme.labelSmall,
                  ),
                  SelectableText('“${source.quote}”'),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _seconds(int ms) => (ms / 1000).toStringAsFixed(2);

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
  const _CalendarDraft({required this.item, this.onHandoff});

  final HeadsUpItem item;
  final CalendarDraftHandoff? onHandoff;

  @override
  State<_CalendarDraft> createState() => _CalendarDraftState();
}

class _CalendarDraftState extends State<_CalendarDraft> {
  final _form = GlobalKey<FormState>();
  late String _title = headsUpTitle(widget.item);
  String _start = '', _end = '', _zone = '', _attendees = '';
  String? _error;
  bool _busy = false;

  static final _iso = RegExp(
    r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2})?(Z|[+-](0[0-9]|1[0-4]):[0-5][0-9])$',
  );
  static final _timezone = RegExp(r'^(UTC|[A-Za-z_]+(/[A-Za-z0-9_+\-]+)+)$');
  static final _email = RegExp(r'^[^\s@,]+@[^\s@,]+\.[^\s@,]+$');

  static DateTime? _instant(String value) {
    if (!_iso.hasMatch(value)) return null;
    // Dart normalizes out-of-range dates. Validate the local clock before
    // parsing the offset so a typo cannot silently change the date.
    final wall = value.substring(0, 16);
    final clock = DateTime.tryParse('${wall}Z');
    if (clock == null || !clock.toIso8601String().startsWith(wall)) return null;
    final seconds = value.length > 17 && value[16] == ':'
        ? int.parse(value.substring(17, 19))
        : 0;
    return seconds < 60 ? DateTime.tryParse(value) : null;
  }

  List<String> get _emails => _attendees
      .split(',')
      .map((email) => email.trim())
      .where((email) => email.isNotEmpty)
      .toSet()
      .toList();

  Future<void> _send() async {
    if (_busy || !_form.currentState!.validate()) return;
    if (!_instant(_end.trim())!.isAfter(_instant(_start.trim())!)) {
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
      await widget.onHandoff!((
        itemId: widget.item.id,
        title: _title.trim(),
        start: _start.trim(),
        end: _end.trim(),
        timezone: _zone.trim(),
        attendees: List.unmodifiable(_emails),
      ));
      if (mounted && activeDraft.isActive) navigator.removeRoute(activeDraft);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not hand off the draft. Check the item and calendar connection.';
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
              _timeField('Start', (value) => _start = value),
              _timeField('End', (value) => _end = value),
              TextFormField(
                enabled: !_busy,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'Timezone',
                  hintText: 'Asia/Beirut',
                ),
                onChanged: (value) => _zone = value,
                validator: (value) => _timezone.hasMatch(value!.trim())
                    ? null
                    : 'Enter a timezone such as Asia/Beirut.',
              ),
              TextFormField(
                enabled: !_busy,
                maxLength: 1000,
                decoration: const InputDecoration(
                  labelText: 'Attendee emails, separated by commas',
                ),
                onChanged: (value) => _attendees = value,
                validator: (_) => _emails.every(_email.hasMatch)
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

  Widget _timeField(String label, ValueChanged<String> change) => TextFormField(
    enabled: !_busy,
    decoration: InputDecoration(
      labelText: label,
      hintText: '2026-12-03T10:00+02:00',
    ),
    onChanged: change,
    validator: (text) => _instant(text!.trim()) != null
        ? null
        : 'Enter a date and time with a UTC offset.',
  );
}

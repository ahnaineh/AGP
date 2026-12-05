part of 'desktop_heads_up.dart';

/// What the user has done with an item: marked it done, snoozed it, or asked
/// to be reminded.
typedef HeadsUpItemState = ({
  bool done,
  DateTime? snoozedUntil,
  DateTime? remindAt,
});

/// Why an item came back: a deadline stage, a reminder, a snooze ending or
/// an upcoming meeting.
enum HeadsUpResurface {
  dueSoon('Due tomorrow'),
  overdue('Overdue'),
  reminder('Reminder'),
  snoozeEnded('Back from snooze'),
  beforeMeeting('Before your meeting');

  const HeadsUpResurface(this.label);
  final String label;
}

/// An item that came back while the app was open. [seq] only grows, so a
/// listener can tell new ones from ones it already showed.
typedef HeadsUpReminder = ({
  int seq,
  HeadsUpItem item,
  HeadsUpResurface reason,
});

/// Which reminders run. All are on by default.
typedef HeadsUpReminderOptions = ({
  bool deadlines,
  bool beforeMeetings,
  bool notifications,
});

/// When a deadline's two nudges fire: the morning before the due day, and
/// when it is overdue (the due time, or the end of a date-only due day).
({DateTime before, DateTime overdue})? headsUpDeadlineTimes(
  Map<String, Object?> facts,
) {
  final due = facts['due'];
  if (due is! String) return null;
  final wall = _dueWallTime(due);
  if (wall == null) return null;
  final location = timeZoneLocation(facts['time_zone'] as String? ?? '');
  DateTime local(int y, int m, int d, [int h = 0, int min = 0]) =>
      location == null
      ? DateTime(y, m, d, h, min)
      : tz.TZDateTime(location, y, m, d, h, min);
  final overdue = due.length == 10
      ? local(wall.year, wall.month, wall.day + 1)
      : local(wall.year, wall.month, wall.day, wall.hour, wall.minute);
  final before = local(wall.year, wall.month, wall.day - 1, 9);
  return (before: before, overdue: overdue);
}

extension HeadsUpReminders on DesktopHeadsUp {
  /// Stores [item] as is, for tests that need a follow-up item in place.
  @visibleForTesting
  HeadsUpItem debugInsert(HeadsUpItem item) {
    _write(item);
    _changed();
    return item;
  }

  HeadsUpItemState itemState(HeadsUpItem item) {
    try {
      final row = _db.select(
        'SELECT done, snoozed_until, remind_at FROM item_state WHERE id = ?',
        [item.id],
      ).firstOrNull;
      DateTime? time(Object? value) => value is int
          ? DateTime.fromMicrosecondsSinceEpoch(value, isUtc: true)
          : null;
      return (
        done: row?['done'] == 1,
        snoozedUntil: time(row?['snoozed_until']),
        remindAt: time(row?['remind_at']),
      );
    } on SqliteException {
      return (done: false, snoozedUntil: null, remindAt: null);
    }
  }

  /// Whether [item] is hidden for now: done, or snoozed until later.
  bool isResting(HeadsUpItem item) {
    final state = itemState(item);
    return state.done || (state.snoozedUntil?.isAfter(now().toUtc()) ?? false);
  }

  void markDone(HeadsUpItem item, bool done) =>
      _setState(item, 'done', [done ? 1 : 0], metric: done ? 'done' : 'undone');

  /// Hides [item] until [until], then brings it back. Null wakes it now.
  void snooze(HeadsUpItem item, DateTime? until) => _setState(
    item,
    'snoozed_until',
    [until?.microsecondsSinceEpoch],
    metric: until == null ? 'unsnoozed' : 'snoozed',
  );

  /// Shows a reminder for [item] at [at]. Null cancels it.
  void remindAt(HeadsUpItem item, DateTime? at) => _setState(
    item,
    'remind_at',
    [at?.microsecondsSinceEpoch],
    metric: at == null ? 'reminder_cancelled' : 'reminder_set',
  );

  void _setState(
    HeadsUpItem item,
    String column,
    List<Object?> value, {
    required String metric,
  }) {
    _transaction(() {
      _db.execute(
        'INSERT INTO item_state (id, meeting) VALUES (?, ?) '
        'ON CONFLICT(id) DO NOTHING',
        [item.id, item.meetingId],
      );
      _db.execute('UPDATE item_state SET $column = ? WHERE id = ?', [
        ...value,
        item.id,
      ]);
      _metric(item.meetingId, metric, null, 0, 0);
    });
    _changed();
  }

  HeadsUpReminderOptions get reminderOptions {
    try {
      final row = _db
          .select('SELECT * FROM reminder_options WHERE id = 1')
          .firstOrNull;
      return (
        deadlines: row?['deadlines'] != 0,
        beforeMeetings: row?['prep'] != 0,
        notifications: row?['notify'] != 0,
      );
    } on SqliteException {
      return (deadlines: true, beforeMeetings: true, notifications: true);
    }
  }

  void setReminderOptions({
    bool? deadlines,
    bool? beforeMeetings,
    bool? notifications,
  }) {
    final current = reminderOptions;
    _db.execute('INSERT OR REPLACE INTO reminder_options VALUES (1, ?, ?, ?)', [
      (deadlines ?? current.deadlines) ? 1 : 0,
      (beforeMeetings ?? current.beforeMeetings) ? 1 : 0,
      (notifications ?? current.notifications) ? 1 : 0,
    ]);
    _changed();
  }

  /// Items that came back while the app was open, oldest first.
  List<HeadsUpReminder> get reminders => List.unmodifiable(_resurfaced);

  /// The reminders nobody has shown yet, oldest first. Each is returned
  /// once, so a pop-up mounted after a reminder fired still shows it, and a
  /// remounted one does not repeat it.
  List<HeadsUpReminder> takeReminders() {
    final fresh = [
      for (final reminder in _resurfaced)
        if (reminder.seq > _reminderDelivered) reminder,
    ];
    if (fresh.isNotEmpty) _reminderDelivered = fresh.last.seq;
    return fresh;
  }

  /// Checks reminders every [every] while the app is open, with or without
  /// a recording. Safe to call more than once.
  ///
  /// The first pass runs after the current event, never inside the caller's
  /// build or initState. Reminders it finds wait in [takeReminders] until a
  /// pop-up shows them.
  void startReminders({Duration every = const Duration(minutes: 1)}) {
    if (_closed || _reminderTimer != null) return;
    _reminderTimer = Timer.periodic(every, (_) => unawaited(checkReminders()));
    Timer.run(() => unawaited(checkReminders()));
  }

  void _stopReminders() {
    _reminderTimer?.cancel();
    _reminderTimer = null;
  }

  /// One scheduler pass. Each item fires at most once per stage: the
  /// `nudges` table remembers what already fired, across restarts.
  Future<void> checkReminders() async {
    if (_closed || _checkingReminders) return;
    _checkingReminders = true;
    final fired = <(HeadsUpItem, HeadsUpResurface)>[];
    try {
      final at = now().toUtc();
      final micros = at.microsecondsSinceEpoch;
      final options = reminderOptions;
      _transaction(() {
        for (final row in _db.select(
          'SELECT id, remind_at, snoozed_until FROM item_state '
          'WHERE done = 0 AND (remind_at <= ? OR snoozed_until <= ?)',
          [micros, micros],
        )) {
          final id = row['id'] as String;
          final item = _item(id);
          if ((row['snoozed_until'] as int? ?? micros + 1) <= micros) {
            _db.execute(
              'UPDATE item_state SET snoozed_until = NULL WHERE id = ?',
              [id],
            );
            if (item != null && !item.dismissed) {
              fired.add((item, HeadsUpResurface.snoozeEnded));
            }
          }
          if ((row['remind_at'] as int? ?? micros + 1) <= micros) {
            _db.execute('UPDATE item_state SET remind_at = NULL WHERE id = ?', [
              id,
            ]);
            if (item != null) fired.add((item, HeadsUpResurface.reminder));
          }
        }
        if (!options.deadlines) return;
        for (final row in _db.select(
          "SELECT payload FROM items WHERE id LIKE 'heads-up-deadline-%'",
        )) {
          final item = DesktopHeadsUp._read(row['payload'] as String);
          if (item.dismissed || isResting(item)) continue;
          // Marking the action itself done stops its deadline too.
          if (headsUpFacts(item)?['item'] case final String source) {
            final action = _item(source);
            if (action != null && itemState(action).done) continue;
          }
          final times = headsUpDeadlineTimes(headsUpFacts(item) ?? const {});
          if (times == null) continue;
          final stage = !at.isBefore(times.overdue)
              ? HeadsUpResurface.overdue
              : !at.isBefore(times.before)
              ? HeadsUpResurface.dueSoon
              : null;
          if (stage == null) continue;
          if (_markNudged(item, stage, micros)) fired.add((item, stage));
          // An item first seen overdue skips the "due tomorrow" nudge.
          if (stage == HeadsUpResurface.overdue) {
            _markNudged(item, HeadsUpResurface.dueSoon, micros);
          }
        }
      });
      if (options.beforeMeetings) {
        if (await _checkBeforeMeetings(at) case final prep?) {
          fired.add((prep, HeadsUpResurface.beforeMeeting));
        }
      }
    } catch (_) {
      // Reminders are best effort; the next pass tries again.
    } finally {
      _checkingReminders = false;
    }
    if (_closed) return;
    // A remove-and-fire in one pass shows one card, not two.
    final seen = <String>{};
    for (final (item, reason) in fired.reversed) {
      if (seen.add(item.id)) _resurface(item, reason);
    }
    if (fired.isNotEmpty) _changed();
  }

  bool _markNudged(HeadsUpItem item, HeadsUpResurface stage, int micros) {
    _db.execute('INSERT OR IGNORE INTO nudges VALUES (?, ?, ?, ?)', [
      item.id,
      stage.name,
      item.meetingId,
      micros,
    ]);
    return _db.updatedRows == 1;
  }

  /// The stages that already fired for [item].
  Set<HeadsUpResurface> nudged(HeadsUpItem item) => {
    for (final row in _db.select('SELECT stage FROM nudges WHERE id = ?', [
      item.id,
    ]))
      ?HeadsUpResurface.values
          .where((value) => value.name == row['stage'])
          .firstOrNull,
  };

  void _resurface(HeadsUpItem item, HeadsUpResurface reason) {
    _resurfaced.add((seq: ++_reminderSeq, item: item, reason: reason));
    if (_resurfaced.length > 20) _resurfaced.removeAt(0);
    final notify = this.notify;
    if (notify == null || !reminderOptions.notifications) return;
    final facts = headsUpFacts(item) ?? const {};
    final body = [
      headsUpTitle(item),
      if (facts['yours'] == true) 'Yours',
    ].join(' · ');
    unawaited(
      notify(reason.label, body).catchError((Object _) {
        // The in-app pop-up still shows.
      }),
    );
  }

  /// About ten minutes before a calendar event, gathers open actions and
  /// questions from earlier meetings with the same people or topic.
  Future<HeadsUpItem?> _checkBeforeMeetings(DateTime at) async {
    final calendar = this.calendar;
    if (calendar == null || !calendar.connected) return null;
    final List<HeadsUpCalendarEvent> events;
    try {
      events = await calendar.events(at, at.add(const Duration(minutes: 15)));
    } catch (_) {
      return null;
    }
    if (_closed) return null;
    for (final event in events) {
      final lead = event.start.difference(at);
      if (lead.isNegative || lead > const Duration(minutes: 11)) continue;
      final key = 'prep:${event.id}:${event.start.toUtc().toIso8601String()}';
      if (_checked(key)) continue;
      final open = _openItemsFor(event);
      HeadsUpItem? prep;
      _transaction(() {
        _markChecked(key, open.firstOrNull?.meetingId ?? '');
        if (open.isEmpty) return;
        prep = _insertFollowUp(
          meeting: open.first.meetingId,
          kind: HeadsUpKind.prep,
          title:
              '${open.length} open ${open.length == 1 ? 'item' : 'items'} '
              'for “${event.title}”',
          evidence: [
            for (final item in open.take(4)) item.history.last.evidence.first,
          ],
          fact: 'prep',
          args: {
            'event_id': event.id,
            'event_title': event.title,
            'event_start': event.start.toUtc().toIso8601String(),
            'event_link': event.link?.toString(),
            'items': [for (final item in open) item.id],
            'titles': [for (final item in open) headsUpTitle(item)],
          },
          key: ['prep', event.id, event.start.toUtc().toIso8601String()],
        );
      });
      if (prep != null) return prep;
    }
    return null;
  }

  /// Open actions, deadlines and questions that share people or topic
  /// words with [event], newest meeting first. At most six.
  List<HeadsUpItem> _openItemsFor(HeadsUpCalendarEvent event) {
    final topic = _gist(event.title);
    final people = <String>{
      for (final attendee in event.attendees)
        for (final part in attendee.split(RegExp(r'[@._\-\s]+')).take(2))
          if (part.length > 2) part.toLowerCase(),
    }..removeAll(_stopWords);
    final open = <HeadsUpItem>[];
    for (final meeting in meetings) {
      for (final item in items(meeting)) {
        if (!const {
              HeadsUpKind.action,
              HeadsUpKind.deadline,
              HeadsUpKind.question,
            }.contains(item.history.last.kind) ||
            item.dismissed ||
            itemState(item).done) {
          continue;
        }
        final facts = headsUpFacts(item) ?? const {};
        final text = _gist('${_itemText(item)} ${facts['owner'] ?? ''}');
        if (text.intersection(topic).isNotEmpty ||
            text.intersection(people).isNotEmpty) {
          // An action and its deadline are one thing to prepare.
          if (open.any((other) => headsUpFacts(other)?['item'] == item.id)) {
            continue;
          }
          open.removeWhere((other) => facts['item'] == other.id);
          open.add(item);
        }
        if (open.length >= 6) return open;
      }
    }
    return open;
  }
}

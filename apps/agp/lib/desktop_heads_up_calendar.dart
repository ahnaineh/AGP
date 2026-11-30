import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'desktop_heads_up.dart';

typedef HeadsUpCalendarFields = ({
  String start,
  String end,
  String timezone,
  List<String> attendees,
  String? spokenDeadline,
});

const _clockPattern = r'\d{2}:\d{2}(?::\d{2})?';
const _offsetPattern = r'(?:Z|[+-](?:(?:0\d|1[0-3]):[0-5]\d|14:00))';
const _zonePattern = r'(?:UTC|[A-Za-z_]+(?:/[A-Za-z0-9_+\-]+)+)';
final _timestamp = RegExp(
  r'^\d{4}-\d{2}-\d{2}T' + _clockPattern + _offsetPattern + r'$',
);
final _explicitRange = RegExp(
  r'\b(?:from|start(?:s|ing)?(?: at)?)\s+(\d{4}-\d{2}-\d{2}T' +
      _clockPattern +
      _offsetPattern +
      r')\s+(?:to|until|end(?:s|ing)?(?: at)?)\s+(\d{4}-\d{2}-\d{2}T' +
      _clockPattern +
      _offsetPattern +
      r')(?:\s+(?:in\s+)?(' +
      _zonePattern +
      r'))?(?=\s|[.,;!?]|$)',
);
const _months = [
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
];
const _spokenClock = r'(?:\d{1,2}:\d{2}(?:\s*[ap]m)?|\d{1,2}\s*[ap]m)';
final _utcRange = RegExp(
  r'\b(\d{4}-\d{2}-\d{2}|(?:' +
      _months.join('|') +
      r')\s+\d{1,2}(?:st|nd|rd|th)?,?\s+\d{4}),?\s+from\s+(' +
      _spokenClock +
      r')\s+(?:to|until)\s+(' +
      _spokenClock +
      r')\s+UTC\b(?![+-])',
  caseSensitive: false,
);
final _spokenTime = RegExp(r'^(\d{1,2})(?::(\d{2}))?\s*([ap]m)?$');
final _meridiem = RegExp(r'[ap]m$', caseSensitive: false);

const _weekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];
final _weekdayDeadline = RegExp(
  r'\b(?:by|on)\s+(' +
      _weekdays.join('|') +
      r')\s+at\s+(\d{1,2}(?::[0-5]\d)?\s*[ap]m)(?=\s*(?:[.!]|$))',
  caseSensitive: false,
);
final _uncertainDeadline = RegExp(
  r'\b(?:hypothetical|assuming|might|could|may|should|pencil|proposed|suggest|unless)\b',
  caseSensitive: false,
);
final _captureId = RegExp(r'^capture-(\d+)-[a-f0-9]+$');
final _loadTimezones = (() {
  tzdata.initializeTimeZones();
  return tz.timeZoneDatabase;
})();

bool validDeadlineTimezone(String name) =>
    _loadTimezones.locations.containsKey(name);

// A local clock can occur zero or two times across a clock change.
tz.TZDateTime? _uniqueLocalTime(tz.Location zone, DateTime wall) {
  final candidates = <tz.TZDateTime>{};
  for (final day in [-1, 0, 1]) {
    final offset = tz.TZDateTime.from(
      wall.add(Duration(days: day)),
      zone,
    ).timeZoneOffset;
    final local = tz.TZDateTime.from(wall.subtract(offset), zone);
    if (local.year == wall.year &&
        local.month == wall.month &&
        local.day == wall.day &&
        local.hour == wall.hour &&
        local.minute == wall.minute) {
      candidates.add(local);
    }
  }
  return candidates.length == 1 ? candidates.single : null;
}

String _offsetTimestamp(tz.TZDateTime time) {
  final minutes = time.timeZoneOffset.inMinutes;
  final hh = (minutes.abs() ~/ 60).toString().padLeft(2, '0');
  final mm = (minutes.abs() % 60).toString().padLeft(2, '0');
  final sign = minutes < 0 ? '-' : '+';
  return '${time.toIso8601String().substring(0, 16)}$sign$hh:$mm';
}

String _isoDate(String date) {
  final words = date.toLowerCase().split(RegExp(r'[,\s]+'));
  if (words.length == 1) return date;
  final month = (_months.indexOf(words[0]) + 1).toString().padLeft(2, '0');
  final day = words[1].replaceAll(RegExp('[a-z]+'), '').padLeft(2, '0');
  return '${words[2]}-$month-$day';
}

String? _isoClock(String time) {
  final match = _spokenTime.firstMatch(time.toLowerCase());
  if (match == null) return null;
  var hour = int.parse(match[1]!);
  if (match[3] case final period?) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (period == 'pm' ? 12 : 0);
  }
  return "${hour.toString().padLeft(2, '0')}:${match[2] ?? '00'}";
}

final _email = RegExp(
  r"[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+",
);
final _invitation = RegExp(
  r'\b(?:invite|inviting|invitations?(?: to)?|attendees?(?: are)?)[:\s]+([^;!?\n]+)',
  caseSensitive: false,
);
final _unsafe = RegExp(
  r"\?|\b(?:do not|don.t|not|never|instead|rather|maybe|possibly|or|if|tentative|cancel(?:led)?|remove|without)\b",
  caseSensitive: false,
);

bool validHeadsUpTimezone(String value) =>
    RegExp('^$_zonePattern\$').hasMatch(value);

bool validHeadsUpEmail(String value) {
  final match = _email.matchAsPrefix(value);
  return match != null && match.end == value.length;
}

DateTime? parseHeadsUpInstant(String value) {
  if (!_timestamp.hasMatch(value)) return null;
  // Dart normalizes dates and clocks outside their ranges.
  final wall = value.substring(0, 16);
  final clock = DateTime.tryParse('${wall}Z');
  if (clock == null || !clock.toIso8601String().startsWith(wall)) return null;
  if (value[16] == ':' && int.parse(value.substring(17, 19)) >= 60) {
    return null;
  }
  return DateTime.tryParse(value);
}

/// Prefill only literal, unambiguous details from cited speech. Correction
/// evidence may repeat an old quote for context, so prefer its new evidence.
HeadsUpCalendarFields headsUpCalendarFields(
  HeadsUpItem item, {
  String deadlineTimezone = '',
}) {
  final revision = item.history.last;
  final previous = item.history
      .take(item.history.length - 1)
      .expand((revision) => revision.evidence)
      .map((source) => source.turn)
      .toSet();
  final schedules = <({String start, String end, String timezone})>{};
  final inviteLists = <String, List<String>>{};
  final deadlines =
      <({String start, String end, String timezone, String phrase})>{};
  final recordedMicros = int.tryParse(
    _captureId.firstMatch(item.meetingId)?[1] ?? '',
  );
  final zone = recordedMicros != null && validDeadlineTimezone(deadlineTimezone)
      ? tz.getLocation(deadlineTimezone)
      : null;
  var unresolvedDeadline = false;
  for (final source in revision.evidence) {
    if (revision.kind == HeadsUpKind.corrected &&
        previous.contains(source.turn)) {
      continue;
    }
    final quote = source.quote;
    // Use the enclosing evidence turn to catch negation or alternatives that
    // the model may have trimmed from its quote.
    if (_unsafe.hasMatch(source.turn.text)) continue;
    if (revision.kind != HeadsUpKind.proposal &&
        revision.kind != HeadsUpKind.conflict &&
        !_uncertainDeadline.hasMatch(source.turn.text)) {
      for (final match in _weekdayDeadline.allMatches(quote)) {
        final clock = _isoClock(match[2]!);
        if (zone == null || clock == null) {
          unresolvedDeadline = true;
          continue;
        }
        final spokenAt = tz.TZDateTime.from(
          DateTime.fromMicrosecondsSinceEpoch(
            recordedMicros!,
            isUtc: true,
          ).add(Duration(milliseconds: source.turn.startMs)),
          zone,
        );
        final weekday = _weekdays.indexOf(match[1]!.toLowerCase()) + 1;
        final days = (weekday - spokenAt.weekday) % 7;
        final date = DateTime.utc(
          spokenAt.year,
          spokenAt.month,
          spokenAt.day + days,
          int.parse(clock.substring(0, 2)),
          int.parse(clock.substring(3)),
        );
        final start = days == 0 ? null : _uniqueLocalTime(zone, date);
        final end = _uniqueLocalTime(
          zone,
          date.add(const Duration(minutes: 15)),
        );
        if (start == null ||
            end == null ||
            end.difference(start) != const Duration(minutes: 15)) {
          unresolvedDeadline = true;
          continue;
        }
        deadlines.add((
          start: _offsetTimestamp(start),
          end: _offsetTimestamp(end),
          timezone: deadlineTimezone,
          phrase: '${match[1]} at ${match[2]}',
        ));
      }
    }
    for (final match in _explicitRange.allMatches(quote)) {
      final start = match[1]!;
      final end = match[2]!;
      final timezone =
          match[3] ?? (start.endsWith('Z') && end.endsWith('Z') ? 'UTC' : '');
      schedules.add((start: start, end: end, timezone: timezone));
    }
    for (final match in _utcRange.allMatches(quote)) {
      if (_meridiem.hasMatch(match[2]!) != _meridiem.hasMatch(match[3]!)) {
        continue;
      }
      final date = _isoDate(match[1]!);
      final start = _isoClock(match[2]!);
      final end = _isoClock(match[3]!);
      if (start != null && end != null) {
        schedules.add((
          start: '${date}T${start}Z',
          end: '${date}T${end}Z',
          timezone: 'UTC',
        ));
      }
    }
    for (final match in _invitation.allMatches(source.turn.text)) {
      if (!quote.contains(match[0]!.trim())) continue;
      final clause = match[1]!.trim().replaceFirst(RegExp(r'\.$'), '');
      final addresses =
          clause
              .split(
                RegExp(r'\s*,\s*(?:and\s+)?|\s+and\s+', caseSensitive: false),
              )
              .toSet()
              .toList()
            ..sort();
      if (addresses.every(validHeadsUpEmail)) {
        inviteLists[addresses.join(',')] = addresses;
      } else {
        // Even a single unresolved name makes the invitation list uncertain.
        inviteLists[''] = const [];
      }
    }
  }
  final schedule = schedules.length == 1 ? schedules.single : null;
  final start = parseHeadsUpInstant(schedule?.start ?? '');
  final end = parseHeadsUpInstant(schedule?.end ?? '');
  final validRange = start != null && end != null && end.isAfter(start);
  final deadline =
      schedules.isEmpty && !unresolvedDeadline && deadlines.length == 1
      ? deadlines.single
      : null;
  return (
    start: validRange ? schedule!.start : deadline?.start ?? '',
    end: validRange ? schedule!.end : deadline?.end ?? '',
    timezone: validRange ? schedule!.timezone : deadline?.timezone ?? '',
    attendees: inviteLists.length == 1 ? inviteLists.values.single : const [],
    spokenDeadline: deadline?.phrase,
  );
}

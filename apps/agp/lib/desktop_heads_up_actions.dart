import 'dart:convert';
import 'dart:io';

// Saved meetings can outlive the date window of the 10-year dataset.
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'desktop_heads_up.dart';

/// What the host knows when it checks a structured action: the meeting's
/// local date (YYYY-MM-DD) and the user's IANA time zone ('' when unknown).
typedef HeadsUpActionContext = ({String meetingDate, String timeZone});

/// One structured action the Heads Up model may choose; adding an action is
/// one entry in [headsUpActions]. `storedAs` gives the review behaviour the
/// item inherits. `validate` returns normalized args, or null to keep the item
/// with blank structured fields. `describe` is the UI line for valid args.
typedef HeadsUpActionType = ({
  String name,
  HeadsUpKind storedAs,
  String whenToUse,
  String arguments,
  Map<String, Object?> schema,
  Map<String, Object?>? Function(Object? args, HeadsUpActionContext) validate,
  String label,
  String Function(Map<String, Object?> args) describe,
});

const calendarEventAction = 'calendar_event';

final headsUpActions = <HeadsUpActionType>[
  (
    name: calendarEventAction,
    storedAs: HeadsUpKind.action,
    whenToUse:
        'a commitment, deadline or meeting with a stated date or time. '
        'Resolve relative days, spoken zones and later corrections yourself.',
    arguments:
        '{"title":"event title","start":"YYYY-MM-DDTHH:MM local wall time, '
        'or YYYY-MM-DD if no time","time_zone":"IANA name if a zone was '
        'spoken, else null","duration_minutes":null}',
    schema: {
      'type': 'object',
      'additionalProperties': false,
      'required': ['title', 'start', 'time_zone', 'duration_minutes'],
      'properties': {
        'title': {'type': 'string'},
        'start': {'type': 'string'},
        'time_zone': {
          'type': ['string', 'null'],
        },
        'duration_minutes': {
          'type': ['integer', 'null'],
        },
      },
    },
    validate: _validateCalendarEvent,
    label: 'Calendar event',
    describe: (args) {
      final start = args['start'] as String;
      return [
        start.replaceFirst('T', ' '),
        if (start.length > 10) '${args['duration_minutes']} min',
        args['time_zone'] as String,
      ].join(' · ');
    },
  ),
];

HeadsUpActionType? headsUpAction(String? name) =>
    headsUpActions.where((action) => action.name == name).firstOrNull;

final _timeZones = (() {
  tzdata.initializeTimeZones();
  return tz.timeZoneDatabase;
})();

bool validIanaTimeZone(String name) =>
    name == 'UTC' || _timeZones.locations.containsKey(name);

tz.Location _location(String name) =>
    name == 'UTC' ? tz.UTC : tz.getLocation(name);

/// Best-effort IANA name of the system zone, or '' when it is not exposed.
String systemTimeZone() {
  var name = Platform.environment['TZ']?.replaceFirst(':', '') ?? '';
  try {
    // Linux and macOS link /etc/localtime into the zoneinfo tree.
    if (!validIanaTimeZone(name)) {
      name = Link('/etc/localtime').targetSync().split('zoneinfo/').last;
    }
  } on FileSystemException {
    return '';
  }
  return validIanaTimeZone(name) ? name : '';
}

/// YYYY-MM-DD of [instant] in [zone] (the system zone if [zone] is invalid).
String localDate(DateTime instant, String zone) =>
    (validIanaTimeZone(zone)
            ? tz.TZDateTime.from(instant, _location(zone))
            : instant.toLocal())
        .toIso8601String()
        .substring(0, 10);

const _weekdays = 'Monday Tuesday Wednesday Thursday Friday Saturday Sunday';

/// The catalogue as prompt text, plus the facts needed to resolve dates.
String renderHeadsUpActions(HeadsUpActionContext context) {
  final day = DateTime.parse(context.meetingDate);
  return [
    'Structured actions: when one fits, emit its name as "kind" instead of '
        '"action" and fill "args" exactly; every other kind uses "args":null. '
        'To revise one, emit it again with the item id and new args.',
    for (final action in headsUpActions)
      '- ${action.name}: ${action.whenToUse} args: ${action.arguments}',
    'The meeting is on ${_weekdays.split(' ')[day.weekday - 1]} '
        '${context.meetingDate}. The user\'s time zone is '
        '${context.timeZone.isEmpty ? 'unknown' : context.timeZone}.',
  ].join('\n');
}

Map<String, Object?>? _validateCalendarEvent(
  Object? raw,
  HeadsUpActionContext context,
) {
  if (raw is! Map) return null;
  if (raw case {'title': final String title, 'start': final String start}
      when title.trim().isNotEmpty && title.length <= 140) {
    final zone = switch (raw['time_zone']) {
      null => context.timeZone,
      final String spoken => spoken,
      _ => '',
    };
    final minutes = switch (raw['duration_minutes']) {
      null => 15,
      final int value => value,
      _ => 0,
    };
    final wall = _wallTime(start);
    final first = DateTime.parse(context.meetingDate);
    final last = DateTime.utc(first.year + 1, first.month, first.day);
    final day = wall == null
        ? null
        : DateTime.utc(wall.year, wall.month, wall.day);
    if (day != null &&
        !day.isBefore(first) &&
        !day.isAfter(last) &&
        validIanaTimeZone(zone) &&
        minutes >= 1 &&
        minutes <= 24 * 60) {
      return {
        'title': title.trim(),
        'start': start,
        'time_zone': zone,
        'duration_minutes': minutes,
      };
    }
  }
  return null;
}

/// Parses `YYYY-MM-DD` or `YYYY-MM-DDTHH:MM` exactly, as a UTC wall clock.
DateTime? _wallTime(String value) {
  if (value.length != 10 && value.length != 16) return null;
  final parsed = DateTime.tryParse(
    value.length == 10 ? '${value}T00:00Z' : '${value}Z',
  );
  // DateTime normalizes out-of-range fields; a round trip rejects them.
  return parsed?.toIso8601String().startsWith(value) == true ? parsed : null;
}

/// Calendar times for valid `calendar_event` args: offset timestamps, or
/// blank start/end when only a date was given or the wall clock does not
/// occur exactly once in that zone.
({String start, String end, String timezone, String date}) calendarEventTimes(
  Map<String, Object?> args,
) {
  final start = args['start'] as String;
  final zoneName = args['time_zone'] as String;
  final blank = (start: '', end: '', timezone: zoneName, date: start);
  if (start.length == 10) return blank;
  final zone = _location(zoneName);
  final wall = _wallTime(start)!;
  final duration = Duration(minutes: args['duration_minutes'] as int);
  final from = _uniqueLocalTime(zone, wall);
  final to = _uniqueLocalTime(zone, wall.add(duration));
  if (from == null || to == null || to.difference(from) != duration) {
    return blank;
  }
  return (
    start: _offsetTimestamp(from),
    end: _offsetTimestamp(to),
    timezone: zoneName,
    date: start.substring(0, 10),
  );
}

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

/// Stable comparison key for stored action arguments.
String actionKey(HeadsUpAction? action) =>
    jsonEncode(action == null ? null : [action.name, action.args]);

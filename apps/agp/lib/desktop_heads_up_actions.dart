import 'dart:convert';

import 'package:timezone/timezone.dart' as tz;

import 'desktop_heads_up.dart';
import 'iana_time_zones.dart';

/// The local date (YYYY-MM-DD) of the turn stating the date or time,
/// and the user's IANA time zone ('' when unknown).
typedef HeadsUpActionContext = ({String meetingDate, String timeZone});

/// One structured action the Heads Up model may choose; adding an action is
/// one entry in [headsUpActions]. `storedAs` gives the review behaviour the
/// item inherits. `validate` returns normalized args, or null to keep the item
/// with blank structured fields. `describe` is the UI line for args whose
/// times resolve.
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
      final times = calendarEventTimes(args);
      return [
        if (times.start.isNotEmpty) ...[
          start.replaceFirst('T', ' '),
          '${args['duration_minutes']} min',
        ] else ...[
          times.date,
          if (start.length > 10) 'Time needs review',
        ],
        if (times.timezone.isNotEmpty) times.timezone,
      ].join(' · ');
    },
  ),
];

HeadsUpActionType? headsUpAction(String? name) =>
    headsUpActions.where((action) => action.name == name).firstOrNull;

/// YYYY-MM-DD and weekday of [instant] in [zone] (the system zone if
/// [zone] is invalid), e.g. "2026-11-30 Monday".
String localDay(DateTime instant, String zone) {
  final location = timeZoneLocation(zone);
  final local = location == null
      ? instant.toLocal()
      : tz.TZDateTime.from(instant, location);
  return '${local.toIso8601String().substring(0, 10)} '
      '${_weekdays[local.weekday - 1]}';
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// The catalogue as prompt text, plus the facts needed to resolve dates.
String renderHeadsUpActions(String timeZone) {
  return [
    'Structured actions: when one fits, emit its name as "kind" instead of '
        '"action" and fill "args" exactly; every other kind uses "args":null. '
        'To revise one, emit it again with the item id and new args.',
    for (final action in headsUpActions)
      '- ${action.name}: ${action.whenToUse} args: ${action.arguments}',
    'Each turn has its local date and weekday in "day". The user\'s time '
        'zone is ${timeZone.isEmpty ? 'unknown' : timeZone}.',
    'For a structured action, cite the turn that states the date or time '
        'first. Resolve relative dates using that turn\'s "day".',
    'Keep separate events separate even when they share a title.',
  ].join('\n');
}

Map<String, Object?>? _validateCalendarEvent(
  Object? raw,
  HeadsUpActionContext context,
) {
  // Every key is required, so a misspelt zone cannot fall back silently.
  if (raw is! Map<Object?, Object?> || raw.length != 4) return null;
  if (raw
      case {
        'title': final String title,
        'start': final String start,
        'time_zone': final String? spoken,
        'duration_minutes': final int? duration,
      }
      when title.trim().isNotEmpty && title.length <= 140) {
    final zone = canonicalTimeZone(spoken ?? context.timeZone);
    final minutes = duration ?? 15;
    final wall = _wallTime(start);
    // Compare plain calendar dates, independent of the host's zone.
    final first = _wallTime(context.meetingDate);
    if (first == null) return null;
    final last = DateTime.utc(first.year + 1, first.month, first.day);
    final day = wall == null
        ? null
        : DateTime.utc(wall.year, wall.month, wall.day);
    if (day != null &&
        !day.isBefore(first) &&
        !day.isAfter(last) &&
        zone != null &&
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
/// blank start/end when only a date was given or the start does not occur
/// exactly once in that zone. The duration is elapsed time.
({String start, String end, String timezone, String date}) calendarEventTimes(
  Map<String, Object?> args,
) {
  final start = args['start'] as String;
  final zoneName = canonicalTimeZone(args['time_zone'] as String);
  final date = start.substring(0, 10);
  final blank = (start: '', end: '', timezone: zoneName ?? '', date: date);
  if (start.length == 10 || zoneName == null) return blank;
  final zone = timeZoneLocation(zoneName)!;
  final from = _uniqueLocalTime(zone, _wallTime(start)!);
  if (from == null) return blank;
  final to = from.add(Duration(minutes: args['duration_minutes'] as int));
  return (
    start: _offsetTimestamp(from),
    end: _offsetTimestamp(to),
    timezone: zoneName,
    date: date,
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

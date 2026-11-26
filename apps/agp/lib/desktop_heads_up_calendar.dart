import 'desktop_heads_up.dart';

typedef HeadsUpCalendarFields = ({
  String start,
  String end,
  String timezone,
  List<String> attendees,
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
HeadsUpCalendarFields headsUpCalendarFields(HeadsUpItem item) {
  final revision = item.history.last;
  final previous = item.history
      .take(item.history.length - 1)
      .expand((revision) => revision.evidence)
      .map((source) => source.turn)
      .toSet();
  final schedules = <({String start, String end, String timezone})>{};
  final inviteLists = <String, List<String>>{};
  for (final source in revision.evidence) {
    if (revision.kind == HeadsUpKind.corrected &&
        previous.contains(source.turn)) {
      continue;
    }
    final quote = source.quote;
    // Use the enclosing evidence turn to catch negation or alternatives that
    // the model may have trimmed from its quote.
    if (_unsafe.hasMatch(source.turn.text)) continue;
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
  return (
    start: validRange ? schedule!.start : '',
    end: validRange ? schedule!.end : '',
    timezone: validRange ? schedule!.timezone : '',
    attendees: inviteLists.length == 1 ? inviteLists.values.single : const [],
  );
}

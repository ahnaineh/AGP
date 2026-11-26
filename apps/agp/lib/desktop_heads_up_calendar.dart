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
final _utcRange = RegExp(
  r'\b(\d{4}-\d{2}-\d{2}),?\s+from\s+(' +
      _clockPattern +
      r')\s+(?:to|until)\s+(' +
      _clockPattern +
      r')\s+UTC\b',
  caseSensitive: false,
);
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
      schedules.add((
        start: '${match[1]}T${match[2]}Z',
        end: '${match[1]}T${match[3]}Z',
        timezone: 'UTC',
      ));
    }
    for (final match in _invitation.allMatches(quote)) {
      final clause = match[1]!.trim().replaceFirst(RegExp(r'\.$'), '');
      final addresses = clause
          .split(RegExp(r'\s*,\s*(?:and\s+)?|\s+and\s+', caseSensitive: false))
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

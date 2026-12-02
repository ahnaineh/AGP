// Saved meetings can outlive the date window of the 10-year dataset.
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

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;
bool _isAsciiLowercase(int code) => code >= 0x61 && code <= 0x7a;
bool _isAsciiUppercase(int code) => code >= 0x41 && code <= 0x5a;
bool _isAsciiLetter(int code) =>
    _isAsciiUppercase(code) || _isAsciiLowercase(code);
bool _isAsciiAlphanumeric(int code) =>
    _isAsciiLetter(code) || _isAsciiDigit(code);
bool _isZoneLetter(int code) => _isAsciiLetter(code) || code == 0x5f;

// ECMAScript whitespace includes the byte-order mark but excludes NEL.
bool _isWhitespace(int code) =>
    (code >= 0x09 && code <= 0x0d) ||
    (code >= 0x2000 && code <= 0x200a) ||
    const {
      0x20,
      0xa0,
      0x1680,
      0x2028,
      0x2029,
      0x202f,
      0x205f,
      0x3000,
      0xfeff,
    }.contains(code);

bool _isWordAt(String text, int index) {
  if (index < 0 || index >= text.length) return false;
  final code = text.codeUnitAt(index);
  return _isAsciiAlphanumeric(code) || code == 0x5f;
}

// The case-insensitive phrases use ASCII matching with UTF-16 positions.
String _foldAsciiCase(String value) => String.fromCharCodes(
  value.codeUnits.map((code) => _isAsciiUppercase(code) ? code + 0x20 : code),
);

int _skipWhitespace(String text, int start) {
  var end = start;
  while (end < text.length && _isWhitespace(text.codeUnitAt(end))) {
    end++;
  }
  return end;
}

int? _afterWhitespace(String text, int start) {
  final end = _skipWhitespace(text, start);
  return end == start ? null : end;
}

bool _digitsAt(String value, int start, int count) {
  final end = start + count;
  if (end > value.length) return false;
  for (var i = start; i < end; i++) {
    if (!_isAsciiDigit(value.codeUnitAt(i))) return false;
  }
  return true;
}

bool _hasIsoDateAt(String text, int start) =>
    _digitsAt(text, start, 4) &&
    _digitsAt(text, start + 5, 2) &&
    _digitsAt(text, start + 8, 2) &&
    text[start + 4] == '-' &&
    text[start + 7] == '-';

int? _timestampEnd(String text, int start) {
  if (!_hasIsoDateAt(text, start) ||
      !_digitsAt(text, start + 11, 2) ||
      !_digitsAt(text, start + 14, 2) ||
      text[start + 10] != 'T' ||
      text[start + 13] != ':') {
    return null;
  }
  var offset = start + 16;
  if (text.startsWith(':', offset)) {
    if (!_digitsAt(text, offset + 1, 2)) return null;
    offset += 3;
  }
  if (text.startsWith('Z', offset)) return offset + 1;
  if (!(text.startsWith('+', offset) || text.startsWith('-', offset)) ||
      !_digitsAt(text, offset + 1, 2) ||
      !_digitsAt(text, offset + 4, 2) ||
      text[offset + 3] != ':') {
    return null;
  }
  final hour = int.parse(text.substring(offset + 1, offset + 3));
  final minute = int.parse(text.substring(offset + 4, offset + 6));
  return (hour <= 13 && minute <= 59) || (hour == 14 && minute == 0)
      ? offset + 6
      : null;
}

int? _zoneEnd(String text, int start) {
  var i = start;
  while (i < text.length && _isZoneLetter(text.codeUnitAt(i))) {
    i++;
  }
  if (i == start) return null;
  int? end = text.startsWith('UTC', start) ? start + 3 : null;
  while (text.startsWith('/', i)) {
    final segment = ++i;
    while (i < text.length) {
      final code = text.codeUnitAt(i);
      if (!_isZoneLetter(code) &&
          !_isAsciiDigit(code) &&
          code != 0x2b &&
          code != 0x2d) {
        break;
      }
      i++;
    }
    if (i == segment) break;
    end = i;
  }
  return end;
}

bool validHeadsUpTimezone(String value) => _zoneEnd(value, 0) == value.length;

bool validHeadsUpEmail(String value) {
  final at = value.indexOf('@');
  if (at <= 0 || at == value.length - 1) return false;
  const localPunctuation = ".!#\$%&'*+/=?^_\x60{|}~-";
  for (var i = 0; i < at; i++) {
    if (!_isAsciiAlphanumeric(value.codeUnitAt(i)) &&
        !localPunctuation.contains(value[i])) {
      return false;
    }
  }
  var dots = 0;
  var segment = at + 1;
  for (var i = segment; i < value.length; i++) {
    final code = value.codeUnitAt(i);
    if (code == 0x2e) {
      if (i == segment) return false;
      dots++;
      segment = i + 1;
    } else if (!_isAsciiAlphanumeric(code) && code != 0x2d) {
      return false;
    }
  }
  return dots > 0 && segment < value.length;
}

DateTime? parseHeadsUpInstant(String value) {
  if (_timestampEnd(value, 0) != value.length) return null;
  // Dart normalizes dates and clocks outside their ranges.
  final wall = value.substring(0, 16);
  final clock = DateTime.tryParse('${wall}Z');
  if (clock == null || !clock.toIso8601String().startsWith(wall)) return null;
  if (value[16] == ':' && int.parse(value.substring(17, 19)) >= 60) {
    return null;
  }
  return DateTime.tryParse(value);
}

typedef _Schedule = ({String start, String end, String timezone});

int? _afterPhrase(
  String text,
  int start,
  List<String> phrases, {
  bool allowAt = false,
}) {
  for (final phrase in phrases) {
    if (!text.startsWith(phrase, start)) continue;
    final end = start + phrase.length;
    if (allowAt && text.startsWith(' at', end)) {
      final next = _afterWhitespace(text, end + 3);
      if (next != null) return next;
    }
    final next = _afterWhitespace(text, end);
    if (next != null) return next;
  }
  return null;
}

bool _isRangeBoundary(String text, int end) =>
    end == text.length ||
    _isWhitespace(text.codeUnitAt(end)) ||
    '.,;!?'.contains(text[end]);

Iterable<_Schedule> _explicitSchedules(String text) sync* {
  for (var i = 0; i < text.length; i++) {
    if (_isWordAt(text, i - 1)) continue;
    final from =
        _afterPhrase(text, i, const ['from']) ??
        _afterPhrase(text, i, const [
          'start',
          'starts',
          'starting',
        ], allowAt: true);
    if (from == null) continue;
    final startEnd = _timestampEnd(text, from);
    if (startEnd == null) continue;
    final connector = _afterWhitespace(text, startEnd);
    if (connector == null) continue;
    final to =
        _afterPhrase(text, connector, const ['to', 'until']) ??
        _afterPhrase(text, connector, const [
          'end',
          'ends',
          'ending',
        ], allowAt: true);
    if (to == null) continue;
    final endEnd = _timestampEnd(text, to);
    if (endEnd == null || !_isRangeBoundary(text, endEnd)) continue;

    final start = text.substring(from, startEnd);
    final end = text.substring(to, endEnd);
    var timezone = start.endsWith('Z') && end.endsWith('Z') ? 'UTC' : '';
    var matchEnd = endEnd;
    final afterSpace = _afterWhitespace(text, endEnd);
    if (afterSpace != null) {
      final afterIn = _afterPhrase(text, afterSpace, const ['in']);
      final zoneStart = afterIn ?? afterSpace;
      final zoneEnd = _zoneEnd(text, zoneStart);
      if (zoneEnd != null && _isRangeBoundary(text, zoneEnd)) {
        timezone = text.substring(zoneStart, zoneEnd);
        matchEnd = zoneEnd;
      }
    }
    yield (start: start, end: end, timezone: timezone);
    i = matchEnd - 1;
  }
}

({String date, int end})? _spokenDateAt(String text, int start) {
  if (_hasIsoDateAt(text, start)) {
    return (date: text.substring(start, start + 10), end: start + 10);
  }
  for (var month = 0; month < _months.length; month++) {
    final name = _months[month];
    if (!text.startsWith(name, start)) continue;
    final dayStart = _afterWhitespace(text, start + name.length);
    if (dayStart == null || !_digitsAt(text, dayStart, 1)) return null;
    final dayEnd = dayStart + (_digitsAt(text, dayStart, 2) ? 2 : 1);
    var yearLead = dayEnd;
    if (const [
      'st',
      'nd',
      'rd',
      'th',
    ].any((suffix) => text.startsWith(suffix, dayEnd))) {
      yearLead += 2;
    }
    if (text.startsWith(',', yearLead)) yearLead++;
    final yearStart = _afterWhitespace(text, yearLead);
    if (yearStart == null || !_digitsAt(text, yearStart, 4)) return null;
    final yearEnd = yearStart + 4;
    final year = text.substring(yearStart, yearEnd);
    final monthDigits = (month + 1).toString().padLeft(2, '0');
    final day = text.substring(dayStart, dayEnd).padLeft(2, '0');
    return (date: '$year-$monthDigits-$day', end: yearEnd);
  }
  return null;
}

({String? clock, bool hasMeridiem, int end})? _spokenClockAt(
  String text,
  int start,
) {
  if (!_digitsAt(text, start, 1)) return null;
  final hourEnd = start + (_digitsAt(text, start, 2) ? 2 : 1);
  var hour = int.parse(text.substring(start, hourEnd));
  var end = hourEnd;
  String? minute;
  if (text.startsWith(':', end)) {
    if (!_digitsAt(text, end + 1, 2)) return null;
    minute = text.substring(end + 1, end + 3);
    end += 3;
  }

  final period = _skipWhitespace(text, end);
  final isPm = text.startsWith('pm', period);
  final hasMeridiem = isPm || text.startsWith('am', period);
  if (hasMeridiem) {
    end = period + 2;
    if (hour < 1 || hour > 12) {
      return (clock: null, hasMeridiem: true, end: end);
    }
    hour = hour % 12 + (isPm ? 12 : 0);
  } else if (minute == null) {
    return null;
  }
  return (
    clock: "${hour.toString().padLeft(2, '0')}:${minute ?? '00'}",
    hasMeridiem: hasMeridiem,
    end: end,
  );
}

Iterable<_Schedule> _spokenSchedules(String text) sync* {
  final folded = _foldAsciiCase(text);
  for (var i = 0; i < folded.length; i++) {
    if (_isWordAt(folded, i - 1)) continue;
    final day = _spokenDateAt(folded, i);
    if (day == null) continue;
    final dateEnd = folded.startsWith(',', day.end) ? day.end + 1 : day.end;
    final from = _afterWhitespace(folded, dateEnd);
    if (from == null) continue;
    final startAt = _afterPhrase(folded, from, const ['from']);
    if (startAt == null) continue;
    final start = _spokenClockAt(folded, startAt);
    if (start == null) continue;
    final to = _afterWhitespace(folded, start.end);
    if (to == null) continue;
    final endAt = _afterPhrase(folded, to, const ['to', 'until']);
    if (endAt == null) continue;
    final end = _spokenClockAt(folded, endAt);
    if (end == null) continue;
    final utc = _afterWhitespace(folded, end.end);
    if (utc == null || !folded.startsWith('utc', utc)) continue;
    final afterUtc = utc + 3;
    if (_isWordAt(folded, afterUtc) ||
        folded.startsWith('+', afterUtc) ||
        folded.startsWith('-', afterUtc)) {
      continue;
    }
    i = afterUtc - 1;
    if (start.hasMeridiem == end.hasMeridiem &&
        start.clock != null &&
        end.clock != null) {
      yield (
        start: '${day.date}T${start.clock}Z',
        end: '${day.date}T${end.clock}Z',
        timezone: 'UTC',
      );
    }
  }
}

const _unsafeWords = [
  'do not',
  'not',
  'never',
  'instead',
  'rather',
  'maybe',
  'possibly',
  'or',
  'if',
  'tentative',
  'cancel',
  'cancelled',
  'remove',
  'without',
];

bool _hasUnsafeWording(String text, String folded) {
  if (text.contains('?')) return true;
  for (var i = 0; i < folded.length; i++) {
    if (_isWordAt(folded, i - 1)) continue;
    for (final word in _unsafeWords) {
      if (folded.startsWith(word, i) && !_isWordAt(folded, i + word.length)) {
        return true;
      }
    }
    // The character between "don" and "t" may be any non-line-terminator.
    if (i + 5 <= folded.length &&
        folded.startsWith('don', i) &&
        folded.startsWith('t', i + 4) &&
        !const {
          0x0a,
          0x0d,
          0x2028,
          0x2029,
        }.contains(folded.codeUnitAt(i + 3)) &&
        !_isWordAt(folded, i + 5)) {
      return true;
    }
  }
  return false;
}

const _invitePhrases = [
  'invite',
  'inviting',
  'invitations to',
  'invitation to',
  'invitations',
  'invitation',
  'attendees are',
  'attendee are',
  'attendees',
  'attendee',
];

typedef _Invitation = ({int start, int clause, int end});

bool _isClauseTerminator(int code) =>
    code == 0x3b || code == 0x21 || code == 0x3f || code == 0x0a;

_Invitation? _invitationAt(String text, String folded, int start) {
  for (final phrase in _invitePhrases) {
    if (!folded.startsWith(phrase, start)) continue;
    final separator = start + phrase.length;
    var clause = separator;
    while (clause < text.length &&
        (text[clause] == ':' || _isWhitespace(text.codeUnitAt(clause)))) {
      clause++;
    }
    if (clause == separator) continue;
    var end = clause;
    while (end < text.length && !_isClauseTerminator(text.codeUnitAt(end))) {
      end++;
    }
    if (end > clause) return (start: start, clause: clause, end: end);
    // A delimiter can serve as the clause when it has no following text.
    while (clause > separator + 1) {
      clause--;
      if (text[clause] != '\n') {
        return (start: start, clause: clause, end: clause + 1);
      }
    }
  }
  return null;
}

Iterable<_Invitation> _invitations(String text, String folded) sync* {
  for (var i = 0; i < text.length; i++) {
    if (_isWordAt(text, i - 1)) continue;
    final invitation = _invitationAt(text, folded, i);
    if (invitation == null) continue;
    yield invitation;
    i = invitation.end - 1;
  }
}

Iterable<String> _splitAddresses(String clause) sync* {
  final folded = _foldAsciiCase(clause);
  var start = 0;
  var i = 0;
  while (i < clause.length) {
    final afterSpace = _skipWhitespace(clause, i);
    int? end;
    if (clause.startsWith(',', afterSpace)) {
      final afterComma = _skipWhitespace(clause, afterSpace + 1);
      end = _afterPhrase(folded, afterComma, const ['and']) ?? afterComma;
    } else if (afterSpace > i) {
      end = _afterPhrase(folded, afterSpace, const ['and']);
    }
    if (end == null) {
      i = afterSpace > i ? afterSpace : i + 1;
      continue;
    }
    yield clause.substring(start, i);
    start = end;
    i = end;
  }
  yield clause.substring(start);
}

const _weekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];
final _weekdayAt = RegExp(
  r'\b(' + _weekdays.join('|') + r')\s+at\b',
  caseSensitive: false,
);
final _deadlineLeadIn = RegExp(r'\b(?:by|on)\s+$', caseSensitive: false);
final _deadlineClock = RegExp(
  r'^\s+(noon|midnight|\d{1,2}(?::[0-5]\d)?\s*[ap]m)\b',
);
final _correction = RegExp(
  r'\b(?:correction\b[,:]?\s*(?:make\s+that\s+)?|actually[,:]?\s+(?:make\s+that\s+)?|make\s+that\s+)',
  caseSensitive: false,
);
final _uncertainDeadline = RegExp(
  r'\b(?:hypothetical|assuming|might|could|may|should|pencil|proposed|suggest|unless)\b',
  caseSensitive: false,
);
final _captureId = RegExp(r'^capture-(\d+)-[a-f0-9]+$');
final _zoneClauseEnd = RegExp(r'[.!?;,\r\n]');
final _zoneLeadIn = RegExp(r'^in\s+');
final _zoneWhitespace = RegExp(r'\s+');
const _spokenZones = {
  'utc': 'UTC',
  'gmt': 'Etc/GMT',
  'pacific time': 'America/Los_Angeles',
  'mountain time': 'America/Denver',
  'central time': 'America/Chicago',
  'eastern time': 'America/New_York',
};
final _loadTimezones = (() {
  tzdata.initializeTimeZones();
  return tz.timeZoneDatabase;
})();

bool validDeadlineTimezone(String name) =>
    name == 'UTC' ||
    (validHeadsUpTimezone(name) && _loadTimezones.locations.containsKey(name));

typedef _SpokenDeadline = ({
  int weekday,
  int hour,
  int minute,
  String zone,
  String phrase,
});

_SpokenDeadline? _deadlineInClause(
  String text, {
  required bool corrected,
  required String fallbackZone,
}) {
  final matches = _weekdayAt.allMatches(text).toList();
  if (matches.length != 1) return null;
  final match = matches.single;
  final leadIn = text.substring(0, match.start);
  if (!_deadlineLeadIn.hasMatch(leadIn) && !(corrected && leadIn.isEmpty)) {
    return null;
  }
  final clock = _deadlineClock.matchAsPrefix(
    _foldAsciiCase(text.substring(match.end)),
  );
  if (clock == null) return null;
  final clockText = clock[1]!;
  final parsed = switch (clockText) {
    'noon' => (hour: 12, minute: 0),
    'midnight' => (hour: 0, minute: 0),
    _ => _deadlineHourAndMinute(clockText),
  };
  if (parsed == null) return null;
  var tail = text.substring(match.end + clock.end).trimLeft();
  if (tail.startsWith(',')) tail = tail.substring(1).trimLeft();
  final end = tail.indexOf(_zoneClauseEnd);
  final qualifier = (end < 0 ? tail : tail.substring(0, end)).trim();
  final foldedQualifier = _foldAsciiCase(qualifier);
  final zoneName = qualifier
      .substring(_zoneLeadIn.matchAsPrefix(foldedQualifier)?.end ?? 0)
      .replaceAll(_zoneWhitespace, ' ');
  final zone = qualifier.isEmpty
      ? fallbackZone
      : _spokenZones[_foldAsciiCase(zoneName)] ?? zoneName;
  if (!validDeadlineTimezone(zone)) return null;
  return (
    weekday: _weekdays.indexOf(_foldAsciiCase(match[1]!)) + 1,
    hour: parsed.hour,
    minute: parsed.minute,
    zone: zone,
    phrase: text.substring(match.start, match.end + clock.end),
  );
}

({int hour, int minute})? _deadlineHourAndMinute(String text) {
  final clock = _spokenClockAt(text, 0)?.clock;
  if (clock == null) return null;
  return (
    hour: int.parse(clock.substring(0, 2)),
    minute: int.parse(clock.substring(3)),
  );
}

_SpokenDeadline? _deadlineInTurn(String turn, String fallbackZone) {
  var start = 0;
  var zone = fallbackZone;
  for (final cue in _correction.allMatches(turn)) {
    final earlier = turn.substring(start, cue.start).trim();
    if (start != 0 || _weekdayAt.hasMatch(earlier)) {
      zone =
          _deadlineInClause(
            earlier,
            corrected: start != 0,
            fallbackZone: zone,
          )?.zone ??
          '';
    }
    start = cue.end;
  }
  return _deadlineInClause(
    turn.substring(start).trim(),
    corrected: start != 0,
    fallbackZone: zone,
  );
}

DateTime? _initialTurnWallTime(FinalizedSpeechTurn turn) {
  if (turn.epoch != 'initial') return null;
  final micros = int.tryParse(_captureId.firstMatch(turn.meetingId)?[1] ?? '');
  return micros == null
      ? null
      : DateTime.fromMicrosecondsSinceEpoch(
          micros,
          isUtc: true,
        ).add(Duration(milliseconds: turn.startMs));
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

_Schedule? _scheduleForDeadline(_SpokenDeadline deadline, DateTime spokenAt) {
  final zone = deadline.zone == 'UTC' ? tz.UTC : tz.getLocation(deadline.zone);
  final local = tz.TZDateTime.from(spokenAt, zone);
  final days = (deadline.weekday - local.weekday) % 7;
  if (days == 0) return null;
  final wall = DateTime.utc(
    local.year,
    local.month,
    local.day + days,
    deadline.hour,
    deadline.minute,
  );
  const duration = Duration(minutes: 15);
  final start = _uniqueLocalTime(zone, wall);
  final end = _uniqueLocalTime(zone, wall.add(duration));
  return start == null || end == null || end.difference(start) != duration
      ? null
      : (
          start: _offsetTimestamp(start),
          end: _offsetTimestamp(end),
          timezone: deadline.zone,
        );
}

/// Prefill only literal, unambiguous details from cited speech. Correction
/// evidence may repeat an old quote for context, so prefer its new evidence.
HeadsUpCalendarFields headsUpCalendarFields(
  HeadsUpItem item, {
  String deadlineTimezone = '',
  DateTime? Function(FinalizedSpeechTurn)? turnWallTime,
}) {
  final revision = item.history.last;
  final previous = item.history
      .take(item.history.length - 1)
      .expand((revision) => revision.evidence)
      .map((source) => source.turn)
      .toSet();
  final schedules = <_Schedule>{};
  final deadlines = <_Schedule, String>{};
  final inviteLists = <String, List<String>>{};
  var unresolvedDeadline = false;
  for (final source in revision.evidence) {
    if (revision.kind == HeadsUpKind.corrected &&
        previous.contains(source.turn)) {
      continue;
    }
    final quote = source.quote;
    // Use the enclosing evidence turn to catch negation or alternatives that
    // the model may have trimmed from its quote.
    final turn = source.turn.text;
    final folded = _foldAsciiCase(turn);
    final unsafe = _hasUnsafeWording(turn, folded);
    if (revision.kind != HeadsUpKind.proposal &&
        revision.kind != HeadsUpKind.conflict &&
        _weekdayAt.hasMatch(quote)) {
      final deadline = unsafe || _uncertainDeadline.hasMatch(turn)
          ? null
          : _deadlineInTurn(turn, deadlineTimezone);
      final spokenAt =
          turnWallTime?.call(source.turn) ?? _initialTurnWallTime(source.turn);
      final schedule = deadline == null || spokenAt == null
          ? null
          : _scheduleForDeadline(deadline, spokenAt);
      if (schedule == null) {
        unresolvedDeadline = true;
      } else {
        deadlines[schedule] = deadline!.phrase;
      }
    }
    if (unsafe) continue;
    schedules.addAll(_explicitSchedules(quote));
    schedules.addAll(_spokenSchedules(quote));
    for (final invitation in _invitations(turn, folded)) {
      if (!quote.contains(
        turn.substring(invitation.start, invitation.end).trim(),
      )) {
        continue;
      }
      var clause = turn.substring(invitation.clause, invitation.end).trim();
      if (clause.endsWith('.')) clause = clause.substring(0, clause.length - 1);
      final addresses = _splitAddresses(clause).toSet().toList()..sort();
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
      ? deadlines.entries.single
      : null;
  return (
    start: validRange ? schedule!.start : deadline?.key.start ?? '',
    end: validRange ? schedule!.end : deadline?.key.end ?? '',
    timezone: validRange ? schedule!.timezone : deadline?.key.timezone ?? '',
    attendees: inviteLists.length == 1 ? inviteLists.values.single : const [],
    spokenDeadline: deadline?.value,
  );
}

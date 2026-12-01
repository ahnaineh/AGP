enum IntegrationProvider {
  calendar('Google Calendar'),
  slack('Slack');

  const IntegrationProvider(this.label);
  final String label;
}

enum IntegrationOperation {
  calendarRead(IntegrationProvider.calendar, 'Read events'),
  calendarCreate(IntegrationProvider.calendar, 'Create events'),
  slackRead(IntegrationProvider.slack, 'Read channel messages'),
  slackPost(IntegrationProvider.slack, 'Post channel messages');

  const IntegrationOperation(this.provider, this.label);
  final IntegrationProvider provider;
  final String label;

  bool get writes => this == calendarCreate || this == slackPost;

  bool accepts(String target) => switch (provider) {
    IntegrationProvider.calendar => target == 'primary',
    IntegrationProvider.slack =>
      target.length >= 9 &&
          target.length <= 32 &&
          (target[0] == 'C' || target[0] == 'G') &&
          target.codeUnits
              .skip(1)
              .every((code) => _isAsciiDigit(code) || _isAsciiUppercase(code)),
  };
}

class IntegrationFailure implements Exception {
  const IntegrationFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef IntegrationDestination = ({
  IntegrationOperation operation,
  String target,
});

class IntegrationSource {
  const IntegrationSource({
    required this.id,
    required this.text,
    required this.url,
    this.time,
  });
  final String id;
  final String text;
  final Uri url;
  final String? time;
}

sealed class IntegrationAction {
  IntegrationOperation get operation;
  String get target;
  String get title;
  Map<String, Object?> toJson();
}

final class CalendarEventAction extends IntegrationAction {
  CalendarEventAction({
    required this.title,
    required this.start,
    required this.end,
    required this.timezone,
    List<String> attendees = const [],
  }) : attendees = List.unmodifiable(attendees) {
    final startAt = _parseTime(start);
    final endAt = _parseTime(end);
    if (!validText(title, 512) ||
        startAt == null ||
        endAt == null ||
        !endAt.isAfter(startAt) ||
        !_isCalendarTimezone(timezone) ||
        this.attendees.length > 50 ||
        this.attendees.toSet().length != this.attendees.length ||
        this.attendees.any((email) => !_isCalendarAttendee(email))) {
      throw const IntegrationFailure(
        'Enter a title, valid start and end times with offsets, an IANA timezone and valid attendee addresses.',
      );
    }
  }

  static DateTime? _parseTime(String value) {
    if (value.length < 17 ||
        value[4] != '-' ||
        value[7] != '-' ||
        value[10] != 'T' ||
        value[13] != ':' ||
        !_digitsAt(value, 0, 4) ||
        !_digitsAt(value, 5, 2) ||
        !_digitsAt(value, 8, 2) ||
        !_digitsAt(value, 11, 2) ||
        !_digitsAt(value, 14, 2)) {
      return null;
    }
    final year = int.parse(value.substring(0, 4));
    final month = int.parse(value.substring(5, 7));
    final day = int.parse(value.substring(8, 10));
    final hour = int.parse(value.substring(11, 13));
    final minute = int.parse(value.substring(14, 16));
    var offsetStart = 16;
    var second = 0;
    if (value[offsetStart] == ':') {
      if (!_digitsAt(value, 17, 2)) return null;
      second = int.parse(value.substring(17, 19));
      offsetStart = 19;
      if (offsetStart < value.length && value[offsetStart] == '.') {
        final start = ++offsetStart;
        while (offsetStart < value.length &&
            _isAsciiDigit(value.codeUnitAt(offsetStart))) {
          offsetStart++;
        }
        if (offsetStart == start || offsetStart - start > 6) return null;
      }
    }
    final offset = value.substring(offsetStart);
    if (offset != 'Z' && !_isCalendarOffset(offset)) return null;
    final wallTime = DateTime.utc(year, month, day, hour, minute, second);
    if (year == 0 ||
        wallTime.year != year ||
        wallTime.month != month ||
        wallTime.day != day ||
        wallTime.hour != hour ||
        wallTime.minute != minute ||
        wallTime.second != second) {
      return null;
    }
    return DateTime.tryParse(value);
  }

  static String _rfc3339(String time) => time[16] != ':'
      ? '${time.substring(0, 16)}:00${time.substring(16)}'
      : time;

  @override
  IntegrationOperation get operation => IntegrationOperation.calendarCreate;
  @override
  String get target => 'primary';
  @override
  final String title;
  final String start;
  final String end;
  final String timezone;
  final List<String> attendees;

  @override
  Map<String, Object?> toJson() => {
    'summary': title,
    'start': {'dateTime': _rfc3339(start), 'timeZone': timezone},
    'end': {'dateTime': _rfc3339(end), 'timeZone': timezone},
    if (attendees.isNotEmpty)
      'attendees': [
        for (final email in attendees) {'email': email},
      ],
  };
}

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isAsciiUppercase(int code) => code >= 0x41 && code <= 0x5a;

bool _isZoneLetter(int code) =>
    _isAsciiUppercase(code) || (code >= 0x61 && code <= 0x7a) || code == 0x5f;

bool _digitsAt(String value, int start, int count) {
  final end = start + count;
  if (end > value.length) return false;
  for (var i = start; i < end; i++) {
    if (!_isAsciiDigit(value.codeUnitAt(i))) return false;
  }
  return true;
}

bool _isCalendarOffset(String value) =>
    value.length == 6 &&
    (value[0] == '+' || value[0] == '-') &&
    value[3] == ':' &&
    _digitsAt(value, 1, 2) &&
    _digitsAt(value, 4, 2) &&
    int.parse(value.substring(1, 3)) <= 23 &&
    int.parse(value.substring(4)) <= 59;

bool _isCalendarTimezone(String value) {
  if (value == 'UTC') return true;
  final parts = value.split('/');
  return parts.length >= 2 &&
      parts.first.isNotEmpty &&
      parts.first.codeUnits.every(_isZoneLetter) &&
      parts
          .skip(1)
          .every(
            (part) =>
                part.isNotEmpty &&
                part.codeUnits.every(
                  (code) =>
                      _isZoneLetter(code) ||
                      _isAsciiDigit(code) ||
                      code == 0x2b ||
                      code == 0x2d,
                ),
          );
}

bool _isCalendarAttendee(String email) {
  if (email.length > 254) return false;
  final at = email.indexOf('@');
  if (at <= 0 || email.length - at < 4 || email.indexOf('@', at + 1) != -1) {
    return false;
  }
  final dot = email.indexOf('.', at + 2);
  return dot >= 0 &&
      dot < email.length - 1 &&
      !email.codeUnits.any(
        (code) => code == 0x3c || code == 0x3e || _isWhitespace(code),
      );
}

// ECMAScript whitespace, which includes the byte-order mark but not NEL.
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

final class SlackMessageAction extends IntegrationAction {
  SlackMessageAction({required this.target, required this.text}) {
    if (!operation.accepts(target) || !validText(text, 4000)) {
      throw const IntegrationFailure(
        'Enter a Slack channel ID and a message of 1–4,000 characters.',
      );
    }
  }

  @override
  IntegrationOperation get operation => IntegrationOperation.slackPost;
  @override
  final String target;
  final String text;
  @override
  String get title => 'Post message';
  @override
  Map<String, Object?> toJson() => {
    'channel': target,
    'text': text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;'),
    'mrkdwn': false,
    'parse': 'none',
    'link_names': false,
    'unfurl_links': false,
    'unfurl_media': false,
  };
}

bool validText(String value, int max) =>
    value.trim().isNotEmpty &&
    value.length <= max &&
    !value.codeUnits.any(
      (code) => code <= 0x08 || (code >= 0x0b && code <= 0x1f) || code == 0x7f,
    );

enum IntegrationOutcome { sent, uncertain }

class IntegrationReceipt {
  const IntegrationReceipt({
    required this.outcome,
    this.remoteId,
    this.sourceUrl,
  });
  final IntegrationOutcome outcome;
  final String? remoteId;
  final Uri? sourceUrl;
}

Map<String, Object?> jsonObject(Object? value) {
  if (value is Map<String, Object?>) return value;
  throw const IntegrationFailure(
    'The integration returned an invalid response.',
  );
}

String requiredString(Map<String, Object?> map, String key) {
  if (map[key] case final String value when value.isNotEmpty) return value;
  throw const IntegrationFailure(
    'The integration returned an incomplete response.',
  );
}

Uri? providerLink(IntegrationProvider provider, Object? value) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort) {
    return null;
  }
  return switch (provider) {
    IntegrationProvider.calendar =>
      (uri.host == 'calendar.google.com' || uri.host == 'www.google.com') &&
              uri.path == '/calendar/event' &&
              (uri.queryParameters['eid']?.isNotEmpty ?? false)
          ? uri
          : null,
    IntegrationProvider.slack =>
      uri.host.endsWith('.slack.com') && uri.path.startsWith('/archives/')
          ? uri
          : null,
  };
}

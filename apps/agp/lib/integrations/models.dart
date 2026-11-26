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
    IntegrationProvider.slack => RegExp(
      r'^[CG][A-Z0-9]{8,31}$',
    ).hasMatch(target),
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
        !RegExp(r'^(?:UTC|[A-Za-z_]+(?:/[A-Za-z0-9_+\-]+)+)$')
            .hasMatch(timezone) ||
        this.attendees.length > 50 ||
        this.attendees.toSet().length != this.attendees.length ||
        this.attendees.any(
          (email) =>
              email.length > 254 ||
              !RegExp(r'^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$').hasMatch(email),
        )) {
      throw const IntegrationFailure(
        'Enter a title, valid start and end times with offsets, an IANA timezone and valid attendee addresses.',
      );
    }
  }

  static final _timestamp = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.\d{1,6})?)?(Z|[+-]\d{2}:\d{2})$',
  );

  static DateTime? _parseTime(String value) {
    final match = _timestamp.firstMatch(value);
    if (match == null) return null;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final hour = int.parse(match[4]!);
    final minute = int.parse(match[5]!);
    final second = int.parse(match[6] ?? '0');
    final wallTime = DateTime.utc(year, month, day, hour, minute, second);
    final offset = match[7]!;
    if (year == 0 ||
        wallTime.year != year ||
        wallTime.month != month ||
        wallTime.day != day ||
        wallTime.hour != hour ||
        wallTime.minute != minute ||
        wallTime.second != second ||
        (offset != 'Z' &&
            (int.parse(offset.substring(1, 3)) > 23 ||
                int.parse(offset.substring(4)) > 59))) {
      return null;
    }
    return DateTime.tryParse(value);
  }

  static String _rfc3339(String time) => _timestamp.firstMatch(time)![6] == null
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
    !value.contains(RegExp(r'[\x00-\x08\x0B-\x1F\x7F]'));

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

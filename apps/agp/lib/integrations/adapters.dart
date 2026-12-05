import 'models.dart';
import 'transport.dart';

typedef RemoteAction = ({String id, Uri? url});

class ProviderAdapters {
  ProviderAdapters(this.transport);
  final IntegrationTransport transport;

  Future<List<IntegrationSource>> readCalendar(
    String token,
    DateTime from,
    DateTime until,
    int limit,
  ) async {
    final response = await transport.jsonRequest(
      'GET',
      _calendar('/events', {
        'timeMin': from.toUtc().toIso8601String(),
        'timeMax': until.toUtc().toIso8601String(),
        'singleEvents': 'true',
        'orderBy': 'startTime',
        'maxResults': '$limit',
        'fields': 'items(id,htmlLink,summary,start,end,attendees(email))',
      }),
      token: token,
    );
    return [
      for (final event in _items(response, 'items').take(limit))
        if (providerLink(IntegrationProvider.calendar, event['htmlLink'])
            case final link?)
          IntegrationSource(
            id: requiredString(event, 'id'),
            text: event['summary'] is String
                ? event['summary'] as String
                : 'Untitled event',
            url: link,
            time: switch (event['start']) {
              {'dateTime': final String time} ||
              {'date': final String time} => time,
              _ => null,
            },
            end: switch (event['end']) {
              {'dateTime': final String time} ||
              {'date': final String time} => time,
              _ => null,
            },
            attendees: [
              if (event['attendees'] case final List<Object?> people)
                for (final person in people.take(50))
                  if (person case {'email': final String email}) email,
            ],
          ),
    ];
  }

  Future<List<IntegrationSource>> readSlack(
    String token,
    String channel,
    int limit,
    void Function() recheck,
  ) async {
    final response = await transport.jsonRequest(
      'GET',
      _slack('conversations.history', {'channel': channel, 'limit': '$limit'}),
      token: token,
      slack: true,
    );
    final sources = <IntegrationSource>[];
    for (final msg in _items(response, 'messages').take(limit)) {
      final ts = msg['ts'];
      final text = msg['text'];
      if (ts is! String ||
          !_isSlackTimestamp(ts) ||
          text is! String ||
          text.trim().isEmpty) {
        continue;
      }
      recheck();
      final url = await slackLink(token, channel, ts);
      if (url != null) {
        sources.add(
          IntegrationSource(id: '$channel/$ts', text: text, url: url, time: ts),
        );
      }
    }
    return sources;
  }

  Future<RemoteAction> send(
    String token,
    IntegrationAction action,
    String eventId,
  ) async {
    switch (action) {
      case CalendarEventAction():
        final result = await transport.jsonRequest(
          'POST',
          _calendar('/events', {
            'sendUpdates': action.attendees.isEmpty ? 'none' : 'all',
          }),
          token: token,
          json: {
            ...action.toJson(),
            'id': eventId,
            'extendedProperties': {
              'private': {'agpOperation': eventId},
            },
          },
        );
        if (result['id'] != eventId) {
          throw const IntegrationFailure(
            'Calendar returned an unexpected event identity.',
          );
        }
        return _calendarReceipt(result);
      case SlackMessageAction():
        final result = await transport.jsonRequest(
          'POST',
          _slack('chat.postMessage'),
          token: token,
          json: action.toJson(),
          slack: true,
        );
        final ts = requiredString(result, 'ts');
        if (result['channel'] != action.target || !_isSlackTimestamp(ts)) {
          throw const IntegrationFailure(
            'Slack returned an unexpected message identity.',
          );
        }
        return (id: ts, url: null);
    }
  }

  Future<RemoteAction?> recoverCalendar(String token, String eventId) async {
    final result = await transport.jsonRequest(
      'GET',
      _calendar('/events/$eventId'),
      token: token,
      acceptStatus: (status) => status == 404 || status == 410,
    );
    final marker = switch (result['extendedProperties']) {
      {'private': {'agpOperation': final String value}} => value,
      _ => null,
    };
    if (result['id'] != eventId ||
        result['status'] == 'cancelled' ||
        marker != eventId) {
      return null;
    }
    return _calendarReceipt(result);
  }

  Future<Uri?> slackLink(String token, String channel, String ts) async {
    final result = await transport.jsonRequest(
      'GET',
      _slack('chat.getPermalink', {'message_ts': ts, 'channel': channel}),
      token: token,
      slack: true,
    );
    final url = providerLink(IntegrationProvider.slack, result['permalink']);
    return url != null &&
            url.path == '/archives/$channel/p${ts.replaceAll('.', '')}'
        ? url
        : null;
  }

  static RemoteAction _calendarReceipt(Map<String, Object?> result) => (
    id: requiredString(result, 'id'),
    url: providerLink(IntegrationProvider.calendar, result['htmlLink']),
  );

  static Iterable<Map<String, Object?>> _items(
    Map<String, Object?> response,
    String key,
  ) => switch (response[key]) {
    final List<Object?> items => items.map(jsonObject),
    _ => const [],
  };

  static Uri _calendar(String path, [Map<String, String>? query]) => Uri.https(
    'www.googleapis.com',
    '/calendar/v3/calendars/primary$path',
    query,
  );
  static Uri _slack(String name, [Map<String, String>? query]) =>
      Uri.https('slack.com', '/api/$name', query);
}

bool _isSlackTimestamp(String value) {
  final dot = value.length - 7;
  if (dot < 1 || dot > 16 || value[dot] != '.') return false;
  for (var i = 0; i < value.length; i++) {
    if (i == dot) continue;
    final code = value.codeUnitAt(i);
    if (code < 0x30 || code > 0x39) return false;
  }
  return true;
}

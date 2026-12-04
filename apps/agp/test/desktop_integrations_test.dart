import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/ui/settings/settings_overlay.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_heads_up_calendar.dart';
import 'package:agp/desktop_heads_up_dialog.dart';
import 'package:agp/desktop_integration_review.dart';
import 'package:agp/desktop_integrations.dart';
import 'package:agp/integrations/oauth.dart' show ProviderSession;
import 'package:agp/desktop_provider_profiles.dart' show KeyringProblem;
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_provider_profiles_test.dart' show ControlledKeyring;
import 'support/heads_up_fixture.dart';

const _channel = 'C0123456789';
const _timestamp = '1785492000.123456';
const _slackLink =
    'https://synthetic.slack.com/archives/$_channel/p1785492000123456';
const _calendarScope = 'https://www.googleapis.com/auth/calendar.events.owned';
const _calRead = (
  operation: IntegrationOperation.calendarRead,
  target: 'primary',
);
const _calWrite = (
  operation: IntegrationOperation.calendarCreate,
  target: 'primary',
);
const _slackRead = (
  operation: IntegrationOperation.slackRead,
  target: _channel,
);
const _slackWrite = (
  operation: IntegrationOperation.slackPost,
  target: _channel,
);
const _extensionId = 'meeting-followups';
const _pin =
    'https://github.com/synthetic/agp-example/tree/0123456789abcdef0123456789abcdef01234567';
const _manifest = '''
{
  "version": 1,
  "id": "meeting-followups",
  "name": "Meeting follow-ups",
  "permissions": [
    {"operation": "slackRead", "target": "C0123456789"},
    {"operation": "calendarCreate", "target": "primary"}
  ]
}
''';

class _RealLoopback extends HttpOverrides {}

class _Fixture {
  late final http.Client client = MockClient(_handle);
  final requests = <http.Request>[];
  final opened = <Uri>[];
  final savedEvents = <String, Map<String, Object?>>{};
  final codes = <String, Uri>{};
  final slackReadStarted = Completer<void>();
  Completer<void>? holdSlackRead;
  final slackPostStarted = Completer<void>();
  Completer<void>? holdSlackPost;
  bool dropCalendarResponse = false;
  bool dropSlackResponse = false;
  bool failSlackLink = false;
  bool failSlackRevocation = false;
  bool expireCalendar = false;
  bool slackExpires = true;
  bool slackRotates = false;
  bool rejectSlackRefresh = false;
  bool failSlackIdentify = false;
  bool failCalendarIdentify = false;
  bool rotateCalendarRefresh = false;
  bool rejectRefresh = false;
  int refreshes = 0;
  Map<String, Object?> expectedCalendarWrite = const {
    'attendees': [
      {'email': 'sam@example.test'},
    ],
    'start': {
      'dateTime': '2026-12-02T14:00:00+02:00',
      'timeZone': 'Asia/Beirut',
    },
    'end': {'dateTime': '2026-12-02T14:30:00+02:00', 'timeZone': 'Asia/Beirut'},
  };
  int calendarWrites = 0;
  int slackWrites = 0;

  DesktopIntegrations host(Directory directory, {ControlledKeyring? keyring}) =>
      DesktopIntegrations(
        directory,
        client: client,
        openUrl: _open,
        oauthClient: (_) => (clientId: 'synthetic-app', write: true),
        keyring: keyring,
      );

  Future<void> _open(Uri uri) async {
    opened.add(uri);
    final query = uri.queryParameters;
    if (!query.containsKey('state')) return;
    final callback = Uri.parse(query['redirect_uri']!);
    final code = uri.host == 'slack.com'
        ? 'synthetic-slack-code'
        : 'synthetic-calendar-code';
    codes[code] = uri;
    expectSync(query['code_challenge_method'], 'S256');
    expectSync(query['code_challenge'], hasLength(43));
    expectSync(callback.host, anyOf('127.0.0.1', 'localhost'));
    await HttpOverrides.runWithHttpOverrides(() async {
      final browser = HttpClient()..findProxy = (_) => 'DIRECT';
      try {
        final local = callback.replace(host: '127.0.0.1');
        final invalid = await browser.getUrl(
          local.replace(
            queryParameters: {'code': 'ignored', 'state': 'wrong-state'},
          ),
        );
        final invalidResponse = await invalid.close();
        expectSync(invalidResponse.statusCode, 400);
        await invalidResponse.drain<void>();
        final valid = await browser.getUrl(
          local.replace(
            queryParameters: {'code': code, 'state': query['state']!},
          ),
        );
        final response = await valid.close();
        expectSync(response.statusCode, 200);
        await response.drain<void>();
      } finally {
        browser.close(force: true);
      }
    }, _RealLoopback());
  }

  Future<http.Response> _handle(http.Request request) async {
    requests.add(request);
    expectSync(request.followRedirects, isFalse);
    final target = '${request.url.host}${request.url.path}';
    switch (target) {
      case 'oauth2.googleapis.com/token':
      case 'slack.com/api/oauth.v2.access':
        final form = request.bodyFields;
        final google = target.startsWith('oauth2.');
        final secret = ProviderSession.googleDesktopClientSecret;
        expectSync(
          form['client_secret'],
          google && secret.isNotEmpty ? secret : isNull,
        );
        if (form['grant_type'] == 'authorization_code') {
          final authorization = codes[form['code']]!.queryParameters;
          final challenge = base64Url
              .encode(
                sha256.convert(ascii.encode(form['code_verifier']!)).bytes,
              )
              .replaceAll('=', '');
          expectSync(challenge, authorization['code_challenge']);
          expectSync(form['redirect_uri'], authorization['redirect_uri']);
          expectSync(form['client_id'], 'synthetic-app');
        } else if (!google) {
          expectSync(form['refresh_token'], 'synthetic-slack-refresh');
          refreshes++;
          if (rejectSlackRefresh) {
            return http.Response(jsonEncode({'error': 'invalid_grant'}), 400);
          }
        } else {
          expectSync(
            form['refresh_token'],
            startsWith('synthetic-calendar-refresh'),
          );
          refreshes++;
          if (rejectRefresh) {
            return http.Response(jsonEncode({'error': 'invalid_grant'}), 400);
          }
        }
        if (!google) {
          return _json({
            'ok': true,
            'authed_user': {
              'access_token': 'synthetic-slack-token',
              'token_type': 'user',
              'scope': 'channels:history,groups:history,chat:write',
              'expires_in': ?(slackExpires ? 3600 : null),
              'refresh_token': ?(slackRotates
                  ? 'synthetic-slack-refresh'
                  : null),
            },
          });
        }
        return _json({
          'access_token': 'synthetic-calendar-token',
          'refresh_token':
              rotateCalendarRefresh && form['grant_type'] == 'refresh_token'
              ? 'synthetic-calendar-refresh-2'
              : 'synthetic-calendar-refresh',
          'scope': 'openid email $_calendarScope',
          'expires_in':
              expireCalendar && form['grant_type'] == 'authorization_code'
              ? 0
              : 3600,
        });
      case 'openidconnect.googleapis.com/v1/userinfo':
        if (failCalendarIdentify) {
          return http.Response(jsonEncode({'error': 'unavailable'}), 503);
        }
        return _json({
          'sub': 'synthetic-user-123',
          'email': 'alex@example.test',
        });
      case 'slack.com/api/auth.test':
        expectSync(
          request.headers['authorization'],
          'Bearer synthetic-slack-token',
        );
        if (failSlackIdentify) {
          return _json({'ok': false, 'error': 'invalid_auth'});
        }
        return _json({
          'ok': true,
          'team_id': 'T0123456789',
          'user_id': 'U0123456789',
          'team': 'Synthetic Studio',
          'user': 'alex',
        });
      case 'slack.com/api/auth.revoke':
        return _json({
          'ok': !failSlackRevocation,
          'revoked': !failSlackRevocation,
        });
      case 'oauth2.googleapis.com/revoke':
        expectSync(
          request.bodyFields['token'],
          startsWith('synthetic-calendar-refresh'),
        );
        return http.Response('', 200);
      case 'www.googleapis.com/calendar/v3/calendars/primary/events':
        expectSync(
          request.headers['authorization'],
          'Bearer synthetic-calendar-token',
        );
        if (request.method == 'GET') {
          expectSync(request.url.queryParameters['singleEvents'], 'true');
          return _json({
            'items': [
              {
                'id': 'example123',
                'summary': 'Synthetic planning session',
                'htmlLink':
                    'https://calendar.google.com/calendar/event?eid=synthetic',
                'start': {'dateTime': '2026-12-02T12:00:00Z'},
              },
              {
                'id': 'unsafe-link',
                'htmlLink': 'https://example.test/calendar/event?eid=synthetic',
              },
            ],
          });
        }
        calendarWrites++;
        expectSync(
          request.url.queryParameters['sendUpdates'],
          expectedCalendarWrite.containsKey('attendees') ? 'all' : 'none',
        );
        final body = jsonDecode(request.body) as Map<String, Object?>;
        for (final field in ['attendees', 'start', 'end']) {
          expectSync(body[field], expectedCalendarWrite[field]);
        }
        final id = body['id']! as String;
        expectSync(id, startsWith('agp'));
        savedEvents[id] = {
          ...body,
          'htmlLink': 'https://calendar.google.com/calendar/event?eid=$id',
        };
        if (dropCalendarResponse) {
          throw http.ClientException('synthetic lost response');
        }
        return _json(savedEvents[id]!);
      case 'slack.com/api/conversations.history':
        expectSync(request.url.queryParameters['channel'], _channel);
        if (!slackReadStarted.isCompleted) slackReadStarted.complete();
        if (holdSlackRead case final hold?) await hold.future;
        return _json({
          'ok': true,
          'messages': [
            {'ts': _timestamp, 'text': 'Synthetic release notes'},
          ],
        });
      case 'slack.com/api/chat.getPermalink':
        expectSync(request.url.queryParameters, {
          'channel': _channel,
          'message_ts': _timestamp,
        });
        return _json({'ok': !failSlackLink, 'permalink': _slackLink});
      case 'slack.com/api/chat.postMessage':
        slackWrites++;
        final body = jsonDecode(request.body) as Map<String, Object?>;
        expectSync(body['channel'], _channel);
        expectSync(body['mrkdwn'], false);
        expectSync(body['text'], 'Synthetic update &lt;!channel&gt;');
        if (!slackPostStarted.isCompleted) slackPostStarted.complete();
        if (holdSlackPost case final hold?) await hold.future;
        if (dropSlackResponse) {
          throw http.ClientException('synthetic lost response');
        }
        return _json({'ok': true, 'channel': _channel, 'ts': _timestamp});
      case 'raw.githubusercontent.com/synthetic/agp-example/0123456789abcdef0123456789abcdef01234567/agp-extension.json':
        expectSync(request.headers['authorization'], isNull);
        return http.Response(_manifest, 200);
      default:
        if (request.url.path.startsWith(
          '/calendar/v3/calendars/primary/events/',
        )) {
          expectSync(request.method, 'GET');
          final id = request.url.pathSegments.last;
          final result = savedEvents[id];
          return result == null ? http.Response('', 404) : _json(result);
        }
        fail('Unexpected provider request to $target');
    }
  }
}

http.Response _json(Map<String, Object?> json) => http.Response(
  jsonEncode(json),
  200,
  headers: {'content-type': 'application/json'},
);

Future<void> _connect(
  DesktopIntegrations host,
  IntegrationProvider provider, {
  bool read = true,
  bool write = true,
}) => host.connect(provider: provider, read: read, write: write);

CalendarEventAction _event([String title = 'Partner launch follow-up']) =>
    CalendarEventAction(
      title: title,
      start: '2026-12-02T14:00:00+02:00',
      end: '2026-12-02T14:30:00+02:00',
      timezone: 'Asia/Beirut',
      attendees: ['sam@example.test'],
    );

SlackMessageAction _message() =>
    SlackMessageAction(target: _channel, text: 'Synthetic update <!channel>');
Future<List<IntegrationSource>> _readCalendar(DesktopIntegrations host) =>
    host.readCalendar(
      from: DateTime.utc(2026, 12),
      until: DateTime.utc(2026, 12, 14),
    );

void main() {
  late Directory directory;
  late _Fixture fixture;
  late DesktopIntegrations host;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-integrations-');
    fixture = _Fixture();
    host = fixture.host(directory);
  });
  tearDown(() async {
    host.dispose();
    fixture.client.close();
    await directory.delete(recursive: true);
  });

  test(
    'Calendar drafts reject invalid dates and normalize minute-only input',
    () {
      CalendarEventAction action(String start) => CalendarEventAction(
        title: 'Synthetic event',
        start: start,
        end: '2026-12-02T15:00+02:00',
        timezone: 'Asia/Beirut',
      );
      expect(
        () => action('2026-11-31T14:00+02:00'),
        throwsA(isA<IntegrationFailure>()),
      );
      expect(
        () => action('2026-12-02T14:00'),
        throwsA(isA<IntegrationFailure>()),
      );
      expect(action('2026-12-02T14:00+02:00').toJson()['start'], {
        'dateTime': '2026-12-02T14:00:00+02:00',
        'timeZone': 'Asia/Beirut',
      });
    },
  );

  test('Calendar sends the Desktop client secret only to Google', () async {
    final previous = ProviderSession.googleDesktopClientSecret;
    ProviderSession.googleDesktopClientSecret = 'synthetic-desktop-secret';
    addTearDown(() => ProviderSession.googleDesktopClientSecret = previous);
    fixture.expireCalendar = true;
    await _connect(host, IntegrationProvider.calendar);
    host.grant(_calRead);
    await _readCalendar(host);
    final tokens = fixture.requests.where((r) => r.url.path == '/token');
    expect(tokens, hasLength(2));
    for (final request in tokens) {
      expect(request.bodyFields['client_secret'], 'synthetic-desktop-secret');
    }
  });

  test('Calendar event payloads use the shared IANA zone rules', () {
    CalendarEventAction action(String timezone) => CalendarEventAction(
      title: 'Synthetic event',
      start: '2026-12-02T14:00Z',
      end: '2026-12-02T15:00Z',
      timezone: timezone,
    );
    for (final (input, expected) in [
      ('Asia/Calcutta', 'Asia/Kolkata'),
      ('US/Eastern', 'America/New_York'),
      ('EST5EDT', 'EST5EDT'),
    ]) {
      expect(action(input).toJson()['start'], {
        'dateTime': '2026-12-02T14:00:00Z',
        'timeZone': expected,
      });
    }
    expect(() => action('Asia/Nowhere'), throwsA(isA<IntegrationFailure>()));
  });

  test('Calendar OAuth, refresh, exact read, reviewed concurrent write and durable receipt', () async {
    fixture.expireCalendar = true;
    await _connect(host, IntegrationProvider.calendar);
    await expectLater(_readCalendar(host), throwsA(isA<IntegrationFailure>()));
    host.grant(_calRead);
    host.grant(_calWrite);
    final sources = await _readCalendar(host);
    expect(
      sources.single.url.toString(),
      'https://calendar.google.com/calendar/event?eid=synthetic',
    );
    expect(
      fixture.requests.where((request) => request.url.path == '/token'),
      hasLength(2),
    );
    final draft = host.draft(
      operationId: 'heads-up/item-001',
      action: _event(),
    );
    expect(fixture.calendarWrites, 0);
    final approval = host.approve(draft);
    final receipts = await Future.wait([
      host.execute(approval),
      host.execute(approval),
    ]);
    expect(fixture.calendarWrites, 1);
    expect(receipts.first.outcome, IntegrationOutcome.sent);
    expect(receipts.first.sourceUrl, receipts.last.sourceUrl);
    expect(
      receipts.first.sourceUrl?.queryParameters['eid'],
      receipts.first.remoteId,
    );

    final reopened = fixture.host(directory);
    addTearDown(reopened.dispose);
    expect(reopened.connectedAccount(IntegrationProvider.calendar), isNull);
    await _connect(reopened, IntegrationProvider.calendar);
    reopened.grant(_calWrite);
    final repeat = reopened.draft(
      operationId: draft.operationId,
      action: _event(),
    );
    expect(
      (await reopened.execute(reopened.approve(repeat))).sourceUrl,
      receipts.first.sourceUrl,
    );
    final changed = reopened.draft(
      operationId: draft.operationId,
      action: _event('Changed payload'),
    );
    await expectLater(
      reopened.execute(reopened.approve(changed)),
      throwsA(isA<IntegrationFailure>()),
    );
    expect(fixture.calendarWrites, 1);
    final journal = await File('${directory.path}/integrations-v1.sqlite3')
        .readAsBytes();
    expect(latin1.decode(journal), isNot(contains('synthetic-calendar-token')));
    expect(latin1.decode(journal), isNot(contains('sam@example.test')));
  });

  test(
    'Calendar reconciles a lost create response by exact marked ID',
    () async {
      fixture.dropCalendarResponse = true;
      await _connect(host, IntegrationProvider.calendar, read: false);
      expect(host.permissions(IntegrationProvider.calendar), {
        IntegrationOperation.calendarCreate,
      });
      host.grant(_calWrite);
      final approval = host.approve(
        host.draft(operationId: 'heads-up/lost', action: _event()),
      );
      expect(
        (await host.execute(approval)).outcome,
        IntegrationOutcome.uncertain,
      );
      final receipt = await host.execute(approval);
      expect(receipt.outcome, IntegrationOutcome.sent);
      expect(receipt.sourceUrl?.queryParameters['eid'], receipt.remoteId);
      expect(fixture.calendarWrites, 1);
      expect(await host.disconnect(IntegrationProvider.calendar), isTrue);
      await expectLater(
        host.execute(approval),
        throwsA(isA<IntegrationFailure>()),
      );
    },
  );

  test(
    'Slack exact read, link retry, unknown delivery, and local revocation',
    () async {
      await _connect(host, IntegrationProvider.slack);
      expect(
        fixture.opened.single.queryParameters['user_scope'],
        'channels:history,groups:history,chat:write',
      );
      host.grant(_slackRead);
      host.grant(_slackWrite);
      await expectLater(
        host.readSlack(channel: 'C0987654321'),
        throwsA(isA<IntegrationFailure>()),
      );
      final reads = await host.readSlack(channel: _channel);
      expect(reads.single.id, '$_channel/$_timestamp');
      expect(reads.single.url.toString(), _slackLink);

      fixture.failSlackLink = true;
      final approved = host.approve(
        host.draft(operationId: 'chat/first', action: _message()),
      );
      final sent = await host.execute(approved);
      expect(sent.outcome, IntegrationOutcome.sent);
      expect(sent.remoteId, _timestamp);
      expect(sent.sourceUrl, isNull);
      fixture.failSlackLink = false;
      expect((await host.execute(approved)).sourceUrl.toString(), _slackLink);

      fixture.dropSlackResponse = true;
      final ambiguous = host.approve(
        host.draft(operationId: 'chat/second', action: _message()),
      );
      expect(
        (await host.execute(ambiguous)).outcome,
        IntegrationOutcome.uncertain,
      );
      expect(
        (await host.execute(ambiguous)).outcome,
        IntegrationOutcome.uncertain,
      );
      expect(fixture.slackWrites, 2);

      host.revoke(_slackWrite);
      host.grant(_slackWrite);
      await expectLater(
        host.execute(approved),
        throwsA(isA<IntegrationFailure>()),
      );
      fixture.failSlackRevocation = true;
      expect(await host.disconnect(IntegrationProvider.slack), isFalse);
      expect(host.grants(), isEmpty);
      await expectLater(
        host.readSlack(channel: _channel),
        throwsA(isA<IntegrationFailure>()),
      );
    },
  );

  test(
    'Revocation during a Slack read suppresses evidence and follow-up requests',
    () async {
      await _connect(host, IntegrationProvider.slack);
      host.grant(_slackRead);
      fixture.holdSlackRead = Completer<void>();
      final result = host.readSlack(channel: _channel);
      final checked = expectLater(result, throwsA(isA<IntegrationFailure>()));
      await fixture.slackReadStarted.future;
      host.revoke(_slackRead);
      fixture.holdSlackRead!.complete();
      await checked;
      expect(
        fixture.requests.where(
          (request) => request.url.path.endsWith('chat.getPermalink'),
        ),
        isEmpty,
      );
    },
  );

  test('ZIP and pinned GitHub import require separate exact grants and persist only the manifest', () async {
    final zip = File('${directory.path}/followups.zip')
      ..writeAsBytesSync(
        ZipEncoder().encode(
          Archive()..add(ArchiveFile.string('agp-extension.json', _manifest)),
        ),
      );
    final local = await host.inspectZip(zip);
    final remote = await host.inspectGitHub(Uri.parse(_pin));
    expect(local.digest, remote.digest);
    expect(remote.origin, _pin);
    expect(remote.requests, [_slackRead, _calWrite]);
    await expectLater(
      host.inspectGitHub(
        Uri.parse('https://github.com/synthetic/agp-example/tree/main'),
      ),
      throwsA(isA<IntegrationFailure>()),
    );
    final extraZip = File('${directory.path}/extra.zip')
      ..writeAsBytesSync(
        ZipEncoder().encode(
          Archive()
            ..add(ArchiveFile.string('agp-extension.json', _manifest))
            ..add(ArchiveFile.string('../other', 'synthetic')),
        ),
      );
    await expectLater(
      host.inspectZip(extraZip),
      throwsA(isA<IntegrationFailure>()),
    );
    host.install(remote);
    await _connect(host, IntegrationProvider.slack);
    expect(
      () => host.grant(_slackRead, extensionId: _extensionId),
      throwsA(isA<IntegrationFailure>()),
    );
    host.grant(_slackRead);
    host.grant(_slackWrite);
    await expectLater(
      host.readSlack(channel: _channel, extensionId: _extensionId),
      throwsA(isA<IntegrationFailure>()),
    );
    expect(
      () => host.grant(_slackWrite, extensionId: _extensionId),
      throwsA(isA<IntegrationFailure>()),
    );
    host.grant(_slackRead, extensionId: _extensionId);
    final adapter = host.adapter(extensionId: _extensionId);
    expect(
      (await adapter.readSlack(channel: _channel)).single.url.toString(),
      _slackLink,
    );

    final reopened = fixture.host(directory);
    addTearDown(reopened.dispose);
    expect(reopened.installedExtensions.single.digest, remote.digest);
    expect(reopened.grants(extensionId: _extensionId), isEmpty);
    host.removeExtension(_extensionId);
    expect(host.installedExtensions, isEmpty);
    await expectLater(
      host.readSlack(channel: _channel, extensionId: _extensionId),
      throwsA(isA<IntegrationFailure>()),
    );
    expect(
      (await host.readSlack(channel: _channel)).single.url.toString(),
      _slackLink,
    );
  });

  test('Revoking an in-flight Slack write preserves outcome and withholds the link', () async {
    await _connect(host, IntegrationProvider.slack);
    host.grant(_slackWrite);
    fixture.holdSlackPost = Completer<void>();
    final approval = host.approve(
      host.draft(operationId: 'chat/in-flight', action: _message()),
    );
    final pending = host.execute(approval);
    await fixture.slackPostStarted.future;
    host.revoke(_slackWrite);
    fixture.holdSlackPost!.complete();
    final receipt = await pending;
    expect(receipt.outcome, IntegrationOutcome.sent);
    expect(receipt.remoteId, isNull);
    expect(
      fixture.requests.where(
        (request) => request.url.path.endsWith('chat.getPermalink'),
      ),
      isEmpty,
    );
    await expectLater(
      host.execute(approval),
      throwsA(isA<IntegrationFailure>()),
    );
    expect(fixture.slackWrites, 1);
  });

  testWidgets(
    'Heads-up opens Calendar approval through AgpApp and recovers after restart',
    (tester) async {
      tester.view.physicalSize = const Size(1150, 1020);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _loadScreenshotFonts(tester);
      const script = [
        (
          text: 'I could book the venue December 1, 2026 from 12:00 to 13:00 UTC.',
          speaker: 1,
        ),
        (
          text: 'Yes, the schedule is agreed. Please book the venue.',
          speaker: 2,
        ),
        (
          text:
              'Correction, book the venue from 2026-12-02T14:00+02:00 to '
              '2026-12-02T14:30+02:00 in Asia/Beirut. Please invite sam@example.test.',
          speaker: 1,
        ),
        (text: 'I will send the agenda to everyone.', speaker: 2),
      ];
      const meeting = 'capture-1780000000000000-agp-integration';
      late DesktopController controller;
      late DesktopHeadsUp detector;
      late VoidCallback disposeDetector;
      final model = MockClient(
        (request) async => replyToHeadsUp(
          request,
          script: script,
          titles: const {
            0: 'Book the venue on December 1',
            1: 'Book the venue on December 1',
            2: 'Move the venue booking to December 2',
          },
        ),
      );
      addTearDown(model.close);
      final screenshot = GlobalKey();
      Future<void> open({bool replay = false}) async {
        await tester.runAsync(() async {
          final uiHost = fixture.host(directory);
          controller = await DesktopController.open(
            directory,
            integrations: uiHost,
          );
          addTearDown(controller.close);
          await _connect(uiHost, IntegrationProvider.calendar);
          uiHost.grant(_calWrite);
          controller.configure(
            SessionProvider(LiveProvider.openai, 'gpt-6.1-terra', 'SYNTHETIC'),
          );
          detector = DesktopHeadsUp(
            directory,
            connection: () => controller.headsUpProvider,
            client: model,
          );
          final currentDetector = detector;
          var disposed = false;
          addTearDown(() {
            if (!disposed) currentDetector.dispose();
          });
          disposeDetector = () {
            disposed = true;
            currentDetector.dispose();
          };
          if (!replay) return;
          detector.setEnabled(true);
          for (final (index, source) in script.indexed) {
            detector.acceptFinalizedTurns([
              (
                meetingId: meeting,
                track: 'microphone',
                epoch: 'initial',
                connection: 1,
                speaker: 'Speaker ${source.speaker}',
                startMs: index * 1000,
                endMs: index * 1000 + 900,
                text: source.text,
              ),
            ]);
            await detector.drain();
            if (index == 1) {
              expect(
                headsUpCalendarFields(detector.items(meeting).single).start,
                '2026-12-01T12:00Z',
              );
            }
          }
        });
        await tester.pumpWidget(
          RepaintBoundary(
            key: screenshot,
            child: AgpApp(controller: controller, headsUp: detector),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> close() async {
        await tester.pumpWidget(const SizedBox.shrink());
        disposeDetector();
        await tester.runAsync(controller.close);
      }

      Future<void> tap(String label) async {
        final button = find.text(label).last;
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await open(replay: true);
      await tap('Settings');
      for (final (section, content) in [
        ('AI models', 'Add connection'),
        (
          'Recording & transcription',
          'Transcription requires a recording workspace.',
        ),
        ('Privacy & data', 'Personal memory'),
        ('Integrations', 'Connected apps'),
        ('Advanced', 'Workspace details'),
        ('AI models', 'Add a compatible model in Connections.'),
      ]) {
        await tap(section);
        expect(find.text(content), findsWidgets);
      }
      // Settings is a modal over the whole window; close it to navigate.
      await tester.tap(find.byKey(SettingsOverlayHost.closeButtonKey));
      await tester.pumpAndSettle();
      await tap('Meetings');
      await tap('Meeting heads-up');
      await tap('Send the agenda');
      await tap('Dismiss');
      await tap('Move the venue booking to December 2');
      expect(find.textContaining('Speaker 1 · Microphone'), findsOneWidget);
      expect(find.textContaining('Correction, book the venue'), findsOneWidget);
      await tap('Earlier versions');
      expect(
        find.text('Decision · Book the venue on December 1'),
        findsOneWidget,
      );
      expect(
        find.text('Proposal · Book the venue on December 1'),
        findsOneWidget,
      );
      await tap('Edit title');
      await tester.enterText(
        find.byType(TextFormField),
        'Partner launch follow-up',
      );
      await tap('Save title');
      await tap('Calendar draft');
      for (final value in [
        '2026-12-02T14:00+02:00',
        '2026-12-02T14:30+02:00',
        'Asia/Beirut',
        'sam@example.test',
      ]) {
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is EditableText && widget.controller.text == value,
          ),
          findsOneWidget,
        );
      }
      await _screenshot(tester, screenshot, '01-sourced-calendar-draft');
      await tap('Open in calendar review');
      expect(fixture.calendarWrites, 0);
      await _screenshot(tester, screenshot, '02-calendar-authorization');
      await tap('Cancel');
      expect(fixture.calendarWrites, 0);
      expect(find.text('Review calendar draft'), findsOneWidget);
      await tap('Open in calendar review');

      fixture.dropCalendarResponse = true;
      await tap('Create and invite');
      expect(fixture.calendarWrites, 1);
      expect(find.textContaining('Calendar did not confirm'), findsOneWidget);
      expect(
        fixture.savedEvents.values.single['summary'],
        'Partner launch follow-up',
      );

      await tap('Open in calendar review');
      await tap('Check event status');
      expect(fixture.calendarWrites, 1);
      expect(find.text('Calendar event confirmed'), findsOneWidget);
      await tap('Open event');
      expect(fixture.opened.last.host, 'calendar.google.com');
      await _screenshot(tester, screenshot, '03-calendar-confirmed');
      final firstItem = detector
          .items(meeting)
          .singleWhere((item) => !item.dismissed);
      await close();

      await open();
      await tap('Meetings');
      await tap('Meeting heads-up');
      expect(find.text('Send the agenda'), findsNothing);
      await tap('Show dismissed');
      expect(find.text('Send the agenda'), findsOneWidget);
      final reopened = detector
          .items(meeting)
          .singleWhere((item) => !item.dismissed);
      expect(reopened.id, firstItem.id);
      await tap('Partner launch follow-up');
      await tap('Calendar draft');
      final titleField = find.byType(TextFormField).first;
      await tester.enterText(titleField, 'Changed request after restart');
      await tap('Open in calendar review');
      await tap('Check event status');
      expect(fixture.calendarWrites, 1);
      expect(
        find.textContaining('already belongs to a different'),
        findsOneWidget,
      );
      await tester.enterText(titleField, 'Partner launch follow-up');
      await tap('Open in calendar review');
      await tap('Check event status');
      expect(fixture.calendarWrites, 1);
      expect(find.text('Calendar event confirmed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close();
    },
  );

  testWidgets(
    'a structured deadline prefills the draft and writes only after confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await _loadScreenshotFonts(tester);
      const quote = 'Submit the project on Wednesday at 5 PM';
      const text = '$quote Pacific time. Correction, make that Friday at noon.';
      const title = 'Submit the project';
      final micros = DateTime.utc(2026, 11, 30, 18).microsecondsSinceEpoch;
      final meeting = 'capture-$micros-a';
      final session = SessionProvider(
        LiveProvider.openai,
        'gpt-6.1-terra',
        'synthetic',
      );
      final model = MockClient(
        (request) async => replyToHeadsUp(
          request,
          script: [...headsUpScript.take(3), (text: text, speaker: 2)],
          titles: const {3: title},
          quotes: const {3: quote},
          // The model resolves the zone and the correction itself.
          args: const {
            3: {
              'title': title,
              'start': '2026-12-04T12:00',
              'time_zone': 'America/Los_Angeles',
              'duration_minutes': null,
            },
          },
        ),
      );
      addTearDown(model.close);
      final detector = DesktopHeadsUp(
        directory,
        connection: () => session,
        client: model,
      );
      addTearDown(detector.dispose);
      await tester.runAsync(() async {
        await _connect(host, IntegrationProvider.calendar);
        host.grant(_calWrite);
        detector.setEnabled(true);
        detector.setTimeZone('Asia/Beirut');
        detector.acceptFinalizedTurns([
          (
            meetingId: meeting,
            track: 'microphone',
            epoch: 'initial',
            connection: 1,
            speaker: 'Speaker 2',
            startMs: 872000,
            endMs: 876000,
            text: text,
          ),
        ]);
        await detector.drain();
      });
      final screenshot = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: screenshot,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'DejaVu Sans'),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showHeadsUp(
                    context,
                    detector,
                    meetingId: meeting,
                    integrations: host,
                  ),
                  child: const Text('Meeting heads-up'),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        final button = find.text(label).last;
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await tap('Meeting heads-up');
      expect(find.textContaining('Full turn: “$text”'), findsOneWidget);
      expect(
        find.text(
          'Calendar event · 2026-12-04 12:00 · 15 min · America/Los_Angeles',
        ),
        findsOneWidget,
      );
      await tap('Approve event');
      final prefilled = {
        'Start': '2026-12-04T12:00-08:00',
        'End': '2026-12-04T12:15-08:00',
        'Timezone': 'America/Los_Angeles',
      };
      for (final entry in prefilled.entries) {
        final field = find.widgetWithText(TextFormField, entry.key);
        final editor = find.descendant(
          of: field,
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(editor).controller.text,
          entry.value,
        );
      }
      await _screenshot(tester, screenshot, '04-structured-deadline-draft');
      // The draft stays editable before anything is written.
      final end = find.widgetWithText(TextFormField, 'End');
      await tester.ensureVisible(end);
      await tester.enterText(end, '2026-12-04T12:30-08:00');
      fixture.expectedCalendarWrite = const {
        'start': {
          'dateTime': '2026-12-04T12:00:00-08:00',
          'timeZone': 'America/Los_Angeles',
        },
        'end': {
          'dateTime': '2026-12-04T12:30:00-08:00',
          'timeZone': 'America/Los_Angeles',
        },
      };
      await tap('Open in calendar review');
      expect(fixture.calendarWrites, 0);
      await tap('Cancel');
      expect(fixture.calendarWrites, 0);
      await tap('Open in calendar review');
      await tap('Create event');
      expect(fixture.calendarWrites, 1);
      expect(find.text('Calendar event confirmed'), findsOneWidget);
    },
  );

  testWidgets(
    'Workspace integration settings and shared explicit review render and work',
    (tester) async {
      tester.view.physicalSize = const Size(1150, 1020);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = (await tester.runAsync(() async {
        // The controller owns its supplied service. Keep test teardown's service separate.
        final uiHost = fixture.host(directory);
        await _connect(uiHost, IntegrationProvider.calendar);
        await _connect(uiHost, IntegrationProvider.slack);
        uiHost.grant(_slackRead);
        uiHost.install(await uiHost.inspectGitHub(Uri.parse(_pin)));
        return DesktopController.open(directory, integrations: uiHost);
      }))!;
      addTearDown(controller.close);
      await _loadScreenshotFonts(tester);
      final screenshot = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: screenshot,
          child: AgpApp(controller: controller),
        ),
      );
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Integrations'));
      await tester.pumpAndSettle();
      expect(find.text('alex@example.test'), findsOneWidget);
      expect(find.text('Meeting follow-ups'), findsOneWidget);
      expect(controller.integrations.allows(_calWrite), isFalse);
      final eventRow = find.ancestor(
        of: find.text('Create events'),
        matching: find.byType(ListTile),
      );
      await tester.tap(
        find.descendant(of: eventRow, matching: find.text('Allow')),
      );
      await tester.pumpAndSettle();
      expect(controller.integrations.allows(_calWrite), isTrue);
      await _screenshot(tester, screenshot, 'integration-settings');

      final context = tester.element(find.text('Connected apps'));
      final cancelled = reviewAndExecuteIntegrationAction(
        context,
        controller.integrations,
        operationId: 'heads-up/widget',
        action: _event(),
      );
      await tester.pumpAndSettle();
      expect(find.text('Review calendar event'), findsOneWidget);
      expect(find.textContaining('sam@example.test'), findsOneWidget);
      expect(fixture.calendarWrites, 0);
      await _screenshot(tester, screenshot, 'calendar-action-review');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await cancelled, isNull);
      expect(fixture.calendarWrites, 0);

      final sent = reviewAndExecuteIntegrationAction(
        context,
        controller.integrations,
        operationId: 'heads-up/widget',
        action: _event(),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create and invite'));
      await tester.pumpAndSettle();
      expect((await sent)?.outcome, IntegrationOutcome.sent);
      expect(fixture.calendarWrites, 1);

      controller.integrations.grant(_slackWrite);
      await tester.pumpAndSettle();
      final posted = reviewAndExecuteIntegrationAction(
        context,
        controller.integrations,
        operationId: 'chat/widget',
        action: _message(),
      );
      await tester.pumpAndSettle();
      expect(find.text('Review Slack message'), findsOneWidget);
      expect(find.text(_channel), findsOneWidget);
      expect(find.text('Synthetic update <!channel>'), findsOneWidget);
      expect(fixture.slackWrites, 0);
      await _screenshot(tester, screenshot, 'slack-action-review');
      await tester.tap(find.text('Post message'));
      await tester.pumpAndSettle();
      expect((await posted)?.sourceUrl.toString(), _slackLink);
      expect(fixture.slackWrites, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(controller.close);
    },
  );

  group('remembered integrations', () {
    late ControlledKeyring keyring;

    setUp(() {
      keyring = ControlledKeyring();
      host.dispose();
      host = fixture.host(directory, keyring: keyring);
    });

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    Future<void> restart() async {
      await settle();
      host.dispose();
      host = fixture.host(directory, keyring: keyring);
      await host.restore();
      await settle();
    }

    test(
      'a connection and its grant survive restart without a browser',
      () async {
        await _connect(host, IntegrationProvider.calendar);
        host.grant(_calRead);
        final browserOpens = fixture.opened.length;

        await restart();
        expect(fixture.opened, hasLength(browserOpens));
        expect(fixture.refreshes, 1);
        expect(
          host.connectedAccount(IntegrationProvider.calendar),
          'alex@example.test',
        );
        expect(host.allows(_calRead), isTrue);
        expect(host.allows(_calWrite), isFalse);
        expect(await _readCalendar(host), isNotEmpty);
        expect(keyring.items, hasLength(1));
        // Tokens live only in the keyring, never in the workspace store.
        host.dispose();
        for (final file in directory.listSync().whereType<File>()) {
          final bytes = latin1.decode(await file.readAsBytes());
          expect(
            bytes,
            isNot(contains('synthetic-calendar')),
            reason: file.path,
          );
        }
        host = fixture.host(directory, keyring: keyring);
      },
    );

    test('turning a grant off stays off after restart', () async {
      await _connect(host, IntegrationProvider.calendar);
      host.grant(_calRead);
      host.grant(_calWrite);
      host.revoke(_calRead);
      await restart();
      expect(host.allows(_calRead), isFalse);
      expect(host.allows(_calWrite), isTrue);
    });

    test('disconnect revokes and forgets the token and grants', () async {
      await _connect(host, IntegrationProvider.calendar);
      host.grant(_calRead);
      expect(await host.disconnect(IntegrationProvider.calendar), isTrue);
      await settle();
      expect(keyring.items, isEmpty);
      expect(
        fixture.requests.where((r) => r.url.path == '/revoke'),
        hasLength(1),
      );
      await restart();
      expect(host.connectedAccount(IntegrationProvider.calendar), isNull);
      expect(host.reconnectReason(IntegrationProvider.calendar), isNull);
      expect(host.allows(_calRead), isFalse);
      expect(fixture.refreshes, 0);
    });

    test('a refused refresh asks to reconnect and keeps grants for the same account', () async {
      await _connect(host, IntegrationProvider.calendar);
      host.grant(_calRead);
      fixture.rejectRefresh = true;
      await restart();
      expect(host.connectedAccount(IntegrationProvider.calendar), isNull);
      expect(host.reconnectReason(IntegrationProvider.calendar), isNotNull);
      expect(host.allows(_calRead), isFalse);

      fixture.rejectRefresh = false;
      await _connect(host, IntegrationProvider.calendar);
      expect(host.reconnectReason(IntegrationProvider.calendar), isNull);
      expect(host.allows(_calRead), isTrue);
    });

    test(
      'disconnecting a connection that needs reconnect still revokes it',
      () async {
        await _connect(host, IntegrationProvider.calendar);
        fixture.rejectRefresh = true;
        await restart();
        expect(host.reconnectReason(IntegrationProvider.calendar), isNotNull);
        expect(await host.disconnect(IntegrationProvider.calendar), isTrue);
        await settle();
        expect(keyring.items, isEmpty);
        expect(host.reconnectReason(IntegrationProvider.calendar), isNull);
        await restart();
        expect(host.reconnectReason(IntegrationProvider.calendar), isNull);
      },
    );

    test('a Slack token that never expires is remembered', () async {
      fixture.slackExpires = false;
      await _connect(host, IntegrationProvider.slack);
      host.grant(_slackRead);
      await restart();
      expect(host.connectedAccount(IntegrationProvider.slack), isNotNull);
      expect(host.allows(_slackRead), isTrue);
    });

    test('a token rotated by the startup refresh is kept', () async {
      await _connect(host, IntegrationProvider.calendar);
      fixture.rotateCalendarRefresh = true;
      await restart();
      expect(host.connectedAccount(IntegrationProvider.calendar), isNotNull);
      expect(
        keyring.items.values.single,
        contains('synthetic-calendar-refresh-2'),
      );
    });

    test(
      'a token rotated at startup is kept even if the account check fails',
      () async {
        await _connect(host, IntegrationProvider.calendar);
        fixture.rotateCalendarRefresh = true;
        fixture.failCalendarIdentify = true;
        await restart();
        expect(host.reconnectReason(IntegrationProvider.calendar), isNotNull);
        await settle();
        expect(
          keyring.items.values.single,
          contains('synthetic-calendar-refresh-2'),
        );
      },
    );

    test(
      'a Slack refresh token is exchanged and revoked on disconnect',
      () async {
        fixture.slackRotates = true;
        await _connect(host, IntegrationProvider.slack);
        fixture.failSlackIdentify = true;
        await restart();
        expect(host.reconnectReason(IntegrationProvider.slack), isNotNull);
        fixture.failSlackIdentify = false;
        final revocations = fixture.requests
            .where((r) => r.url.path == '/api/auth.revoke')
            .length;
        expect(await host.disconnect(IntegrationProvider.slack), isTrue);
        expect(
          fixture.requests.where((r) => r.url.path == '/api/auth.revoke'),
          hasLength(revocations + 1),
        );
      },
    );

    test(
      'a Slack refresh token that cannot be exchanged is not reported revoked',
      () async {
        fixture.slackRotates = true;
        await _connect(host, IntegrationProvider.slack);
        fixture.rejectSlackRefresh = true;
        await restart();
        expect(host.reconnectReason(IntegrationProvider.slack), isNotNull);
        expect(await host.disconnect(IntegrationProvider.slack), isFalse);
        expect(
          fixture.requests.where((r) => r.url.path == '/api/auth.revoke'),
          isEmpty,
        );
        await settle();
        expect(keyring.items, isEmpty);
      },
    );

    test(
      'a rotated token written during disconnect is still removed',
      () async {
        fixture.expireCalendar = true;
        fixture.rotateCalendarRefresh = true;
        await _connect(host, IntegrationProvider.calendar);
        host.grant(_calRead);
        keyring.writeGate = Completer<void>();
        // The expired token refreshes and rotates; its keyring write waits.
        await _readCalendar(host);
        await host.disconnect(IntegrationProvider.calendar);
        await settle();
        keyring.writeGate!.complete();
        await settle();
        await settle();
        expect(keyring.items, isEmpty);
      },
    );

    test('without a usable keyring the connection lasts until close', () async {
      keyring.writeProblem = KeyringProblem.unavailable;
      await _connect(host, IntegrationProvider.calendar);
      expect(
        host.rememberNotice(IntegrationProvider.calendar),
        contains('keyring'),
      );
      await restart();
      expect(host.connectedAccount(IntegrationProvider.calendar), isNull);
      expect(host.reconnectReason(IntegrationProvider.calendar), isNull);
    });
  });
}

Future<void> _screenshot(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String name,
) async {
  final output = Platform.environment['AGP_INTEGRATION_SCREENSHOTS'];
  if (output == null) return;
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    await File('$output/$name.png').writeAsBytes(bytes.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _loadScreenshotFonts(WidgetTester tester) async {
  final icons = Platform.environment['AGP_INTEGRATION_ICONS'];
  if (icons == null) return;
  await tester.runAsync(() async {
    const fontDir = '/usr/share/fonts/truetype/dejavu';
    for (final (family, paths) in [
      (
        'DejaVu Sans',
        ['$fontDir/DejaVuSans.ttf', '$fontDir/DejaVuSans-Bold.ttf'],
      ),
      ('DejaVu Serif', ['$fontDir/DejaVuSerif.ttf']),
      ('MaterialIcons', [icons]),
    ]) {
      final loader = FontLoader(family);
      for (final path in paths) {
        loader.addFont(File(path).readAsBytes().then(ByteData.sublistView));
      }
      await loader.load();
    }
  });
}

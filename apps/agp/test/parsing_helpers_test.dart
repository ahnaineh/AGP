import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_heads_up_calendar.dart';
import 'package:agp/desktop_integrations.dart' show DesktopIntegrations;
import 'package:agp/desktop_note_wording.dart';
import 'package:agp/integrations/adapters.dart';
import 'package:agp/integrations/extensions.dart';
import 'package:agp/integrations/models.dart';
import 'package:agp/integrations/oauth.dart';
import 'package:agp/integrations/transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _jsonResponse(Map<String, Object?> data) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), 200);

HeadsUpCalendarFields _extract(String text, {String? quote}) =>
    headsUpCalendarFields((
      id: 'item',
      meetingId: 'meeting',
      editedTitle: null,
      dismissed: false,
      history: [
        (
          kind: HeadsUpKind.agreed,
          title: 'Calendar entry',
          action: null,
          evidence: [
            (
              turn: (
                meetingId: 'meeting',
                track: 'microphone',
                epoch: 'initial',
                connection: 0,
                speaker: 'Speaker 1',
                startMs: 0,
                endMs: 500,
                text: text,
              ),
              quote: quote ?? text,
            ),
          ],
        ),
      ],
    ));

void main() {
  group('calendar evidence', () {
    test(
      'instant accepts bounded offsets and enforces exact date and clock',
      () {
        expect(
          parseHeadsUpInstant('2024-02-29T00:01:59+14:00'),
          DateTime.utc(2024, 2, 28, 10, 1, 59),
        );
        expect(
          parseHeadsUpInstant('2024-02-29T00:01-13:59'),
          DateTime.utc(2024, 2, 29, 14),
        );
        for (final value in [
          '2023-02-29T00:01Z',
          '2024-02-29T24:01Z',
          '2024-02-29T00:01:60Z',
          '2024-02-29T00:01:00.1Z',
          '2024-02-29T00:01+14:01',
          '2024-02-29T00:01+13:60',
          '2024-02-29T00:01z',
          '2024-02-29T00:01Z\n',
          '２０２４-02-29T00:01Z',
        ]) {
          expect(parseHeadsUpInstant(value), isNull, reason: value);
        }
      },
    );

    test('zones must exist in IANA and emails require ASCII components', () {
      for (final zone in [
        'UTC',
        'America/Indiana/Knox',
        'EST5EDT',
        'Etc/GMT+5',
      ]) {
        expect(validHeadsUpTimezone(zone), isTrue, reason: zone);
      }
      for (final zone in [
        'utc',
        'UTC/',
        'Etc//GMT',
        'A1/B',
        'A/B\n',
        'A/é',
        '_/9',
        'UTC/A',
      ]) {
        expect(validHeadsUpTimezone(zone), isFalse, reason: zone);
      }
      for (final email in ["a!#\u0060'o+tag@sub.example", '.@-.test']) {
        expect(validHeadsUpEmail(email), isTrue, reason: email);
      }
      for (final email in [
        'a@host',
        'a@a..b',
        'a@.b',
        'a@b.c.',
        'a@b.c\n',
        'é@b.c',
      ]) {
        expect(validHeadsUpEmail(email), isFalse, reason: email);
      }
    });

    test(
      'explicit range keeps source format and requires word and end boundaries',
      () {
        const start = '2026-12-01T10:00:10+02:00';
        const end = '2026-12-01T10:30+02:00';
        final fields = _extract(
          'starting at $start ends at $end in Etc/GMT+2.',
        );
        expect(fields.start, start);
        expect(fields.end, end);
        expect(fields.timezone, 'Etc/GMT+2');
        expect(
          _extract('from $start to $end in US/Eastern').timezone,
          'America/New_York',
        );
        expect(
          _extract('from $start to $end in Asia/Nowhere').timezone,
          isEmpty,
        );
        expect(_extract('from $start to $end UTC/').timezone, isEmpty);
        expect(_extract('FROM $start to $end').start, isEmpty);
        expect(_extract('_from $start to $end').start, isEmpty);
        expect(_extract('from $start to $end/').start, isEmpty);
        expect(
          _extract('from $start to $end; from $start to 2026-12-01T11:30+02:00')
              .start,
          isEmpty,
        );
      },
    );

    test('spoken ranges keep UTC boundaries and consistent meridiem', () {
      final fields = _extract(
        'DECEMBER\u00a01st, 2026, FROM 12 AM UNTIL 1:07 am UTC.',
      );
      expect(fields.start, '2026-12-01T00:00Z');
      expect(fields.end, '2026-12-01T01:07Z');
      expect(
        _extract('2026-12-01 from 2:00 to 3:00 UTC').start,
        '2026-12-01T02:00Z',
      );
      for (final text in [
        'DECEMBER\u00851st, 2026 from 2 pm to 3 pm UTC',
        '2026-12-01 from 2 PM to 15:00 UTC',
        '2026-12-01 from 00 PM to 3 PM UTC',
        '2026-12-01 from 2 to 3 UTC',
        '2026-12-01 from 2 pm to 3 pm UTC+2',
        '2026-12-01 from 2 pm to 3 pm UTC2',
      ]) {
        expect(_extract(text).start, isEmpty, reason: text);
      }
    });

    test(
      'invitation delimiters and negation follow the enclosing evidence',
      () {
        expect(
          _extract('INVITATIONS TO: b@b.test ,\uFEFFAND a@b.test and b@b.test.')
              .attendees,
          ['a@b.test', 'b@b.test'],
        );
        expect(_extract('Attendees are:\n a@b.test; next step.').attendees, [
          'a@b.test',
        ]);
        expect(_extract('Invite émile@b.test.').attendees, isEmpty);
        expect(_extract('Invite b@b.test,, a@b.test.').attendees, isEmpty);
        expect(
          _extract(
            "DOn’t; invite a@b.test.",
            quote: 'invite a@b.test.',
          ).attendees,
          isEmpty,
        );
        expect(_extract('don\nt; Invite a@b.test.').attendees, ['a@b.test']);
        expect(
          _extract(
            'Invite a@b.test and b@b.test.',
            quote: 'Invite a@b.test',
          ).attendees,
          isEmpty,
        );
      },
    );
  });

  group('integration data', () {
    test(
      'calendar serialization adds seconds and preserves fractions and offsets',
      () {
        final event = CalendarEventAction(
          title: 'Review',
          start: '2024-02-29T11:02+23:59',
          end: '2024-02-29T11:02:00.000001+23:59',
          timezone: 'Etc/GMT-9',
          attendees: ['é\u0085@b..'],
        );
        expect(event.toJson()['start'], {
          'dateTime': '2024-02-29T11:02:00+23:59',
          'timeZone': 'Etc/GMT-9',
        });
        expect(event.toJson()['end'], {
          'dateTime': '2024-02-29T11:02:00.000001+23:59',
          'timeZone': 'Etc/GMT-9',
        });

        CalendarEventAction action({
          String start = '2024-02-28T11:02Z',
          String zone = 'UTC',
          String email = 'a@b.c',
        }) => CalendarEventAction(
          title: 'Review',
          start: start,
          end: '2024-03-01T11:02Z',
          timezone: zone,
          attendees: [email],
        );
        for (final start in [
          '0000-02-28T11:02Z',
          '2023-02-29T11:02Z',
          '2024-02-28T11:02:60Z',
          '2024-02-28T11:02.1Z',
          '2024-02-28T11:02:00.1234567Z',
          '2024-02-28T11:02:00.Z',
          '2024-02-28T11:02+24:00',
          '2024-02-28T11:02+23:60',
          '2024-02-28T11:02Z\n',
        ]) {
          expect(
            () => action(start: start),
            throwsA(isA<IntegrationFailure>()),
            reason: start,
          );
        }
        for (final zone in ['utc', 'A1/B', 'A//B', 'UTC\n', 'A/B-9']) {
          expect(
            () => action(zone: zone),
            throwsA(isA<IntegrationFailure>()),
            reason: zone,
          );
        }
        for (final email in [
          'a@',
          'a@b',
          'a@.c',
          'a@b.',
          'a@@b.c',
          'a\uFEFF@b.c',
          'a<b@b.c',
        ]) {
          expect(
            () => action(email: email),
            throwsA(isA<IntegrationFailure>()),
            reason: email,
          );
        }
      },
    );

    test('Slack channels and timestamps use exact ASCII length limits', () async {
      const operation = IntegrationOperation.slackPost;
      const channel = 'C12345678';
      expect(operation.accepts(channel), isTrue);
      expect(operation.accepts('G${'X' * 31}'), isTrue);
      for (final value in [
        'C1234567',
        'G${'X' * 32}',
        'c12345678',
        'C1234567a',
        '$channel\n',
      ]) {
        expect(operation.accepts(value), isFalse, reason: value);
      }

      const valid = ['0.000000', '1234567890123456.123456'];
      const invalid = [
        '.123456',
        '12345678901234567.000000',
        '1.12345',
        '1.1234567',
        '+1.000000',
        '١.000000',
        '1.000000\n',
      ];
      var posted = '';
      final transport = IntegrationTransport(
        MockClient((request) async {
          final response = switch (request.url.path) {
            '/api/conversations.history' => {
              'messages': [
                for (final ts in [...valid, ...invalid])
                  {'ts': ts, 'text': 'A message'},
              ],
            },
            '/api/chat.getPermalink' => {
              'permalink':
                  'https://workspace.slack.com/archives/$channel/p${request.url.queryParameters['message_ts']!.replaceAll('.', '')}',
            },
            '/api/chat.postMessage' => {'ts': posted, 'channel': channel},
            _ => throw StateError('Unexpected Slack path'),
          };
          return _jsonResponse({'ok': true, ...response});
        }),
      );
      final adapters = ProviderAdapters(transport);
      expect(
        (await adapters.readSlack(
          'fixture',
          channel,
          20,
          () {},
        )).map((source) => source.time),
        valid,
      );
      final message = SlackMessageAction(target: channel, text: 'Hello');
      for (final value in valid) {
        posted = value;
        expect((await adapters.send('fixture', message, 'unused')).id, value);
      }
      for (final value in invalid) {
        posted = value;
        await expectLater(
          adapters.send('fixture', message, 'unused'),
          throwsA(isA<IntegrationFailure>()),
        );
      }
    });

    test('OAuth scope splitting recognizes only spaces and commas', () async {
      var scopes = ', channels:history ,,, chat:write  ,';
      final session = ProviderSession(
        transport: IntegrationTransport(
          MockClient(
            (_) async => _jsonResponse({
              'ok': true,
              'token_type': 'user',
              'access_token': 'fixture',
              'scope': scopes,
            }),
          ),
        ),
        provider: IntegrationProvider.slack,
        clientId: 'fixture',
      );
      await session.exchange({});
      expect(session.covers(IntegrationOperation.slackRead), isTrue);
      expect(session.covers(IntegrationOperation.slackPost), isTrue);
      scopes = 'channels:history\tchat:write,\u00a0groups:history';
      await session.exchange({});
      expect(session.covers(IntegrationOperation.slackRead), isFalse);
      expect(session.covers(IntegrationOperation.slackPost), isFalse);
    });

    test(
      'manifest IDs and GitHub pin components enforce exact bounds',
      () async {
        List<int> manifest(String id) => utf8.encode(
          jsonEncode({
            'version': 1,
            'id': id,
            'name': 'Test',
            'permissions': [
              {'operation': 'calendarRead', 'target': 'primary'},
            ],
          }),
        );
        for (final id in ['a-9', 'a${'9' * 63}']) {
          expect(IntegrationExtension.parse(manifest(id), 'fixture').id, id);
        }
        for (final id in ['a9', 'a${'9' * 64}', 'A-9', '-a9', 'a_9', 'a-9\n']) {
          expect(
            () => IntegrationExtension.parse(manifest(id), 'fixture'),
            throwsA(isA<IntegrationFailure>()),
            reason: id,
          );
        }

        final requests = <Uri>[];
        final importer = ExtensionImporter(
          IntegrationTransport(
            MockClient((request) async {
              requests.add(request.url);
              return http.Response.bytes(manifest('test-extension'), 200);
            }),
          ),
        );
        final sha = 'a1' * 20;
        final owner = 'z${'-' * 38}';
        final repo = '.${'_' * 99}';
        final imported = await importer.fromGitHub(
          Uri.https('github.com', '/$owner/$repo/tree/$sha'),
        );
        expect(imported.id, 'test-extension');
        expect(requests.single.pathSegments, [
          owner,
          repo,
          sha,
          extensionManifestName,
        ]);
        for (final path in [
          '/-$owner/$repo/tree/$sha',
          '/a$owner/$repo/tree/$sha',
          '/$owner/a$repo/tree/$sha',
          '/$owner/é/tree/$sha',
          '/$owner/$repo/tree/${sha.toUpperCase()}',
          '/$owner/$repo/tree/${sha.substring(1)}',
        ]) {
          await expectLater(
            importer.fromGitHub(Uri.https('github.com', path)),
            throwsA(isA<IntegrationFailure>()),
            reason: path,
          );
        }
        expect(requests, hasLength(1));
      },
    );

    test(
      'operation IDs reject invalid characters before looking up a grant',
      () async {
        final workspace = await Directory.systemTemp.createTemp('agp-parsing-');
        addTearDown(() => workspace.delete(recursive: true));
        final integrations = DesktopIntegrations(workspace);
        addTearDown(integrations.dispose);
        final action = SlackMessageAction(target: 'C12345678', text: 'Fixture');
        void expectDraftError(String id, Object message) => expect(
          () => integrations.draft(operationId: id, action: action),
          throwsA(
            isA<IntegrationFailure>().having(
              (e) => e.message,
              'message',
              message,
            ),
          ),
        );

        for (final id in ['', 'a' * 257, 'a\n', 'á', 'A?']) {
          expectDraftError(id, 'This action needs a stable operation ID.');
        }
        expectDraftError(
          '._:/-${'A' * 251}',
          isNot('This action needs a stable operation ID.'),
        );
      },
    );

    test(
      'integration text allows tab and LF and rejects other C0 controls',
      () {
        expect(validText('a\tb\nc', 5), isTrue);
        for (final control in ['\x00', '\x08', '\x0b', '\r', '\x1f', '\x7f']) {
          expect(validText('a${control}b', 5), isFalse);
        }
      },
    );
  });

  test(
    'note wording retains Unicode words, apostrophe suffixes and symbols',
    () {
      expect(
        preservesNoteWording(
          'L’été cafe\u0301 𝟠 𐐷💚.',
          "l'été cafe\u0301 𝟠 𐐷💚",
        ),
        isTrue,
      );
      expect(preservesNoteWording('cafe\u0301', 'cafe'), isFalse);
      expect(preservesNoteWording('企画Ⅳ', '企画 Ⅳ'), isFalse);
      expect(preservesNoteWording("rock'𝟠", "rock ' 𝟠"), isTrue);
      expect(preservesNoteWording("rock'𐐷", "rock ' 𐐷"), isFalse);
      expect(preservesNoteWording('a\uFEFFplan', 'a plan'), isTrue);
      expect(preservesNoteWording('a\u0085plan', 'a plan'), isFalse);
      expect(preservesNoteWording('plan 💚?', 'plan 💚.'), isFalse);
    },
  );
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_chatgpt.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_integrations.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/export.dart';

import 'desktop_integration_test.dart' show call, message, planningSource;
import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

String _base(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
String _integer(BigInt n) {
  final hex = n.toRadixString(16).padLeft((n.bitLength + 7) ~/ 8 * 2, '0');
  return _base([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

class _Issuer {
  final random = FortunaRandom()
    ..seed(KeyParameter(Uint8List.fromList(List.generate(32, (i) => i))));
  late final pair =
      (RSAKeyGenerator()..init(
            ParametersWithRandom(
              RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 24),
              random,
            ),
          ))
          .generateKeyPair();
  late final public = pair.publicKey;
  late Uri authorize;
  var refreshes = 0, revocations = 0, catalogs = 0, browserVisits = 0;
  var refreshLifetime = 3600;
  var revokeStatus = 200;
  String subject = 'fixture-sub';
  ({int status, Object error})? refreshFailure;
  final refreshAttempts = <String>[];
  String get refreshToken => 'fixture-refresh-$browserVisits-$refreshes';
  bool plan = true,
      wrongNonce = false,
      wrongSignature = false,
      truncated = false;
  final requests = <Map<String, dynamic>>[];
  final tokens = <String>[];
  late final http.Client client = MockClient(request);

  Future<void> browser(Uri url) async {
    authorize = url;
    browserVisits++;
    expect(url.origin, 'https://auth.openai.com');
    expect(url.queryParameters['code_challenge_method'], 'S256');
    final callback = Uri.parse(url.queryParameters['redirect_uri']!);
    expect(callback.host, '127.0.0.1');
    expect(callback.path, '/auth/callback');
    final bad = await http.get(
      callback.replace(queryParameters: {'state': 'wrong', 'code': 'wrong'}),
    );
    expect(bad.statusCode, 400);
    final reply = await http.get(
      callback.replace(
        queryParameters: {
          'state': url.queryParameters['state']!,
          'code': 'fixture-code',
          'client_id': 'oaiapp_duo_fixture',
        },
      ),
    );
    expect(reply.statusCode, 200);
  }

  String jwt() {
    final head = _base(
      utf8.encode(jsonEncode({'kid': 'fixture', 'alg': 'RS256'})),
    );
    final payload = _base(
      utf8.encode(
        jsonEncode({
          'iss': 'https://auth.openai.com',
          'sub': subject,
          'email': 'fixture@example.test',
          'aud': 'oaiapp_duo_fixture',
          'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          'nonce': wrongNonce
              ? 'another-attempt'
              : authorize.queryParameters['nonce'],
        }),
      ),
    );
    final signer = Signer('SHA-256/RSA')
      ..init(true, PrivateKeyParameter<RSAPrivateKey>(pair.privateKey));
    final signature = (signer.generateSignature(
      Uint8List.fromList(ascii.encode('$head.$payload')),
    ) as RSASignature).bytes;
    if (wrongSignature) signature[0] ^= 1;
    return '$head.$payload.${_base(signature)}';
  }

  Future<http.Response> request(http.Request req) async {
    http.Response json(Object v) => http.Response.bytes(
      utf8.encode(jsonEncode(v)),
      200,
      headers: {'content-type': 'application/json'},
    );
    switch (req.url.path) {
      case '/.well-known/jwks.json':
        return json({
          'keys': [
            {
              'kid': 'fixture',
              'kty': 'RSA',
              'n': _integer(public.modulus!),
              'e': _integer(public.exponent!),
            },
          ],
        });
      case '/api/accounts/oauth/token':
        final fields = req.bodyFields;
        expect(fields['client_id'], 'oaiapp_duo_fixture');
        expect(fields['resource'], 'https://api.openai.com/v1');
        final refresh = fields['grant_type'] == 'refresh_token';
        if (refresh) {
          refreshAttempts.add(fields['refresh_token']!);
          expect(fields['refresh_token'], refreshToken);
          if (refreshFailure case final failure?) {
            return http.Response(
              jsonEncode({'error': failure.error}),
              failure.status,
            );
          }
          refreshes++;
        } else {
          expect(
            _base(sha256.convert(ascii.encode(fields['code_verifier']!)).bytes),
            authorize.queryParameters['code_challenge'],
          );
          expect(
            fields['redirect_uri'],
            authorize.queryParameters['redirect_uri'],
          );
        }
        return json({
          'access_token': 'fixture-access-$refreshes',
          if (plan) 'refresh_token': refreshToken,
          'expires_in': refresh ? refreshLifetime : 1,
          'token_type': 'Bearer',
          if (!refresh)
            'scope': plan
                ? 'openid chatgpt.tokens.use.direct offline_access resource.invoke'
                : 'openid',
          if (!refresh) 'id_token': jwt(),
        });
      case '/v1/models':
        catalogs++;
        expect(
          req.headers['authorization'],
          'Bearer fixture-access-$refreshes',
        );
        return json({
          'models': [
            {
              'slug': 'fixture-model',
              'display_name': 'Fixture plan model',
              'visibility': 'list',
            },
            {'slug': 'hidden', 'visibility': 'hide'},
          ],
        });
      case '/api/accounts/oauth/revoke':
        expect(req.bodyFields['token'], refreshToken);
        revocations++;
        return http.Response('', revokeStatus);
      case '/v1/responses':
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        requests.add(body);
        tokens.add(req.headers['authorization']!);
        final first = requests.length == 1;
        final output = first
            ? {
                ...call('agp_read_source', {
                  'source_id': planningSource,
                }, 'duo-call'),
                'namespace': 'duo',
              }
            : message(
                jsonEncode({
                  'answer': 'Jon will book the telescope room by Tuesday.',
                  'citations': ['S1'],
                }),
              );
        final event = {
          'type': 'response.completed',
          'response': {
            'status': 'completed',
            'model': 'fixture-model',
            'output': [output],
            'usage': {
              'input_tokens': 40,
              'output_tokens': 11,
              'total_tokens': 51,
            },
          },
        };
        return http.Response(
          'data: ${jsonEncode(truncated ? {'type': 'response.output_text.delta', 'delta': 'partial'} : event)}\n\n',
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      default:
        throw StateError('Unexpected endpoint ${req.url.path}');
    }
  }
}

void main() {
  late Directory dir;
  late ControlledKeyring keys;
  late _Issuer issuer;
  late DesktopController c;
  Future<DesktopController> open() => DesktopController.open(
    dir,
    providerKeyring: keys,
    chatGptAccounts: ChatGptAccounts(dir, client: issuer.client),
    integrations: DesktopIntegrations(
      dir,
      client: issuer.client,
      openUrl: issuer.browser,
    ),
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('duo-plan-test-');
    keys = ControlledKeyring();
    issuer = _Issuer();
    c = await open();
  });
  tearDown(() async {
    await c.close();
    issuer.client.close();
    await dir.delete(recursive: true);
  });
  test('browser registration, catalog, scoped Send, rotation, restart and sign-out', () async {
    await c.connectChatGpt();
    final profile = c.providerProfiles.single;
    expect(
      issuer.authorize.queryParameters['client_id'],
      'dynamic_agent_client',
    );
    expect(profile.models.map((m) => m.id), ['fixture-model']);
    expect(c.planModelLabel(profile.id, 'fixture-model'), 'Fixture plan model');
    expect(c.providerForRole(ProviderRole.memory), isNull);
    await expectLater(
      c.assignProviderRole(ProviderRole.chat, (
        connectionId: profile.id,
        model: 'hidden',
        upstream: null,
      )),
      throwsA(isA<ProviderProfileException>()),
    );
    expect(issuer.refreshes, 1);
    await c.seedSynthetic();
    await c.ask(
      'Who will book the telescope room?',
      scopedMeetingId: 'synthetic-planning',
      useExplicitScope: true,
      client: issuer.client,
    );
    final turn = c.turns.single;
    expect(turn.reason, isEmpty);
    expect(turn.citationView.sources.single, isA<SourceRef>());
    expect(issuer.requests, hasLength(2));
    expect(issuer.tokens, everyElement('Bearer fixture-access-1'));
    final first = issuer.requests.first;
    expect(first['store'], false);
    expect(first['stream'], true);
    expect(first.containsKey('max_output_tokens'), false);
    expect((first['input'] as List).first['role'], 'developer');
    expect((first['tools'] as List).single['type'], 'namespace');
    final inputs = issuer.requests.last['input'] as List;
    expect(
      inputs.where((e) => e['type'] == 'function_call').single['namespace'],
      'duo',
    );
    expect(
      inputs
          .where((e) => e['type'] == 'function_call_output')
          .single['call_id'],
      'duo-call',
    );
    final ciphertext = await File(
      '${dir.path}/chatgpt-accounts/${profile.id}.session',
    ).readAsString();
    expect(ciphertext, isNot(contains('fixture-refresh')));
    expect(keys.items.values.single.length, 43);
    await c.close();
    c = await open();
    expect(c.configuration?.provider, LiveProvider.chatgpt);
    expect(c.turns.single.citationView.sources, hasLength(1));
    await c.disconnectConnection(profile.id);
    expect(issuer.revocations, 1);
    await c.close();
    c = await open();
    expect(c.configuration, isNull);
  });
  for (final failure in ['signature', 'nonce', 'scope']) {
    test(
      '$failure rejection cannot enable a plan or fetch its catalog',
      () async {
        issuer.wrongNonce = failure == 'nonce';
        issuer.wrongSignature = failure == 'signature';
        issuer.plan = failure != 'scope';
        await expectLater(
          c.connectChatGpt(),
          throwsA(isA<ProviderProfileException>()),
        );
        expect(c.configuration, isNull);
        expect(issuer.catalogs, 0);
      },
    );
  }
  test('interrupted SSE never releases partial text', () async {
    await c.connectChatGpt();
    await c.seedSynthetic();
    issuer.truncated = true;
    await c.ask('Read the meeting', client: issuer.client);
    expect(c.turns.single.answer, isNull);
    expect(c.turns.single.reason, 'provider_status');
  });

  for (final status in [200, 403]) {
    test(
      'a loaded ChatGPT account signs out with a locked keyring and revocation HTTP $status',
      () async {
        await c.connectChatGpt();
        final id = c.providerProfiles.single.id;
        final reads = keys.reads;
        keys.readProblem = KeyringProblem.locked;
        issuer.revokeStatus = status;
        if (status == 200) {
          await c.disconnectConnection(id);
        } else {
          await expectLater(
            c.disconnectConnection(id),
            throwsA(
              isA<ProviderProfileException>().having(
                (e) => e.message,
                'message',
                contains('Signed out locally'),
              ),
            ),
          );
        }
        expect(keys.reads, reads);
        expect(issuer.revocations, 1);
        expect(c.configuration, isNull);
        expect(c.connectionAuthorized(id), isFalse);
        expect(c.providerProfiles.single.autoConnect, isFalse);
        await c.close();
        keys.readProblem = null;
        c = await open();
        expect(c.configuration, isNull);
        await c.connectChatGpt(profileId: id);
        expect(issuer.browserVisits, 2);
        expect(
          issuer.authorize.queryParameters['client_id'],
          'oaiapp_duo_fixture',
        );
      },
    );
  }

  test('sign-out discards an unreadable saved grant when remote revocation cannot be confirmed', () async {
    await c.connectChatGpt();
    final id = c.providerProfiles.single.id;
    await c.close();
    keys.readProblem = KeyringProblem.locked;
    c = await open();
    expect(c.providerProfiles.single.autoConnect, isTrue);
    await expectLater(
      c.disconnectConnection(id),
      throwsA(
        isA<ProviderProfileException>().having(
          (e) => e.message,
          'message',
          contains('Signed out locally'),
        ),
      ),
    );
    expect(issuer.revocations, 0);
    expect(c.providerProfiles.single.autoConnect, isFalse);
    expect(
      await File('${dir.path}/chatgpt-accounts/$id.session').exists(),
      isFalse,
    );
    await c.close();
    keys.readProblem = null;
    c = await open();
    expect(c.configuration, isNull);
    await c.connectChatGpt(profileId: id);
    expect(issuer.browserVisits, 2);
  });

  test('browser sign-in recovers a rejected refresh on the original account after restart', () async {
    issuer.refreshLifetime = 1;
    await c.connectChatGpt();
    final id = c.providerProfiles.single.id;
    final route = c.providerRoute(ProviderRole.chat);
    final rejected = issuer.refreshToken;
    issuer.refreshFailure = (status: 400, error: 'invalid_grant');
    await c.ask('Hello', client: issuer.client);
    expect(c.turns.single.reason, 'chatgpt_authorization');
    expect(
      c.turns.single.failureDescription,
      'Reconnect ChatGPT and allow Duo to use your plan.',
    );
    expect(issuer.requests, isEmpty);
    expect(c.connectionAuthorized(id), isFalse);
    expect(c.configuration, isNull);
    expect(c.providerRoute(ProviderRole.chat), route);
    expect(issuer.browserVisits, 1);

    await c.close();
    c = await open();
    expect(c.connectionAuthorized(id), isFalse);
    expect(c.configuration, isNull);
    issuer.refreshFailure = null;
    issuer.subject = 'another-account';
    await expectLater(
      c.connectChatGpt(profileId: id),
      throwsA(isA<ProviderProfileException>()),
    );
    expect(c.connectionAuthorized(id), isFalse);
    expect(issuer.catalogs, 1);
    issuer.subject = 'fixture-sub';
    issuer.refreshLifetime = 3600;
    await c.connectChatGpt(profileId: id);
    expect(issuer.authorize.queryParameters['client_id'], 'oaiapp_duo_fixture');
    expect(issuer.authorize.queryParameters['prompt'], 'consent');
    expect(issuer.browserVisits, 3);
    expect(
      issuer.refreshAttempts.where((token) => token == rejected),
      hasLength(1),
    );
    expect(c.providerProfiles.single.id, id);
    expect(c.connectionAuthorized(id), isTrue);
    expect(c.providerRoute(ProviderRole.chat), route);
    expect(c.configuration?.provider, LiveProvider.chatgpt);
    await c.seedSynthetic();
    await c.ask('Who will book the room?', client: issuer.client);
    expect(c.turns.last.citationView.sources.single, isA<SourceRef>());
    expect(issuer.tokens, [
      'Bearer fixture-access-2',
      'Bearer fixture-access-2',
    ]);
  });

  test('refreshing models handles a structured token rejection without restarting Duo', () async {
    issuer.refreshLifetime = 1;
    await c.connectChatGpt();
    final id = c.providerProfiles.single.id;
    issuer.refreshFailure = (
      status: 401,
      error: {'code': 'refresh_token_reused'},
    );
    await expectLater(
      c.connectChatGpt(profileId: id),
      throwsA(
        isA<AgentFailure>().having(
          (e) => e.code,
          'code',
          'chatgpt_authorization',
        ),
      ),
    );
    expect(c.connectionAuthorized(id), isFalse);
    issuer.refreshFailure = null;
    await c.connectChatGpt(profileId: id);
    expect(issuer.browserVisits, 2);
    expect(c.connectionAuthorized(id), isTrue);
  });

  test(
    'a temporary refresh failure can recover without another browser sign-in',
    () async {
      issuer.refreshLifetime = 1;
      await c.connectChatGpt();
      final id = c.providerProfiles.single.id;
      final saved = issuer.refreshToken;
      issuer.refreshFailure = (status: 503, error: 'temporarily_unavailable');
      await c.ask('Hello', client: issuer.client);
      expect(c.turns.single.reason, 'provider_http');
      expect(c.connectionAuthorized(id), isTrue);
      expect(issuer.requests, isEmpty);
      await c.close();
      c = await open();
      issuer.refreshFailure = null;
      await c.connectChatGpt(profileId: id);
      expect(
        issuer.refreshAttempts.where((token) => token == saved),
        hasLength(2),
      );
      expect(issuer.browserVisits, 1);
      expect(issuer.catalogs, 2);
      expect(c.connectionAuthorized(id), isTrue);
    },
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:agp_agent/agp_agent.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:pointycastle/export.dart';

import 'desktop_provider_profiles.dart' show ProviderProfileException;
import 'integrations/models.dart' show IntegrationFailure;
import 'integrations/transport.dart';
import 'workspace_store_paths.dart';

const _issuer = 'https://auth.openai.com';
const _resource = 'https://api.openai.com/v1';
final chatGptUsageSettings = Uri.https('chatgpt.com', '/settings/usage');
const _planScope = 'chatgpt.tokens.use.direct';

// Only a token endpoint rejection with one of these codes invalidates a
// saved refresh token. Infrastructure failures leave the grant available.
bool _rejectedRefresh(int status, Uint8List body) {
  if (status != 400 && status != 401 && status != 403) return false;
  try {
    final code = switch (jsonDecode(utf8.decode(body))) {
      {'error': final String code} => code,
      {'error': {'code': final String code}} => code,
      {'code': final String code} => code,
      _ => null,
    };
    return const {
      'invalid_grant',
      'invalid_refresh_token',
      'token_expired',
      'refresh_token_expired',
      'refresh_token_invalidated',
      'refresh_token_reused',
    }.contains(code);
  } on FormatException {
    return false;
  }
}

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
Uint8List _decode(String value) => base64Url.decode(base64Url.normalize(value));
Uint8List _random(int size) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(size, (_) => random.nextInt(256)));
}

String newPlanVaultKey() => _b64(_random(32));

/// One installation of Duo in this workspace. The system keyring holds a
/// random AES key per account; a Windows credential cannot hold a full OAuth
/// response. The authenticated envelope is replaced atomically after rotation.
class ChatGptAccounts {
  ChatGptAccounts(this.workspace, {this.client});
  final Directory workspace;
  final http.Client? client;
  void Function(String id)? onAuthorizationLost;
  final _accounts = <String, ChatGptAccount>{};
  Completer<void>? _cancel;
  void cancelSignIn() {
    if (_cancel?.isCompleted == false) _cancel!.complete();
  }

  Directory get directory =>
      Directory(p.join(workspace.path, 'chatgpt-accounts'));

  Future<ChatGptAccount> account(
    String id,
    FutureOr<String> Function() unlock, {
    bool durable = true,
  }) async {
    if (_accounts[id] case final existing?) return existing;
    requireUnlinkedWorkspaceStores(workspace, ['chatgpt-accounts']);
    await directory.create(recursive: true);
    final account = ChatGptAccount._(this, id, await unlock(), durable);
    await account._load();
    return _accounts[id] = account;
  }

  String modelLabel(String id, String model) =>
      _accounts[id]?.modelLabel(model) ?? model;
  Future<bool> takeWelcome() async {
    final file = File(p.join(directory.path, 'welcome'));
    requireUnlinkedWorkspaceStores(directory, ['welcome']);
    if (await file.exists()) return false;
    await _replace(file, '1');
    return true;
  }

  Future<void> remove(String id) async {
    _accounts.remove(id);
    requireUnlinkedWorkspaceStores(workspace, ['chatgpt-accounts']);
    requireUnlinkedWorkspaceStores(directory, ['$id.session']);
    final file = File(p.join(directory.path, '$id.session'));
    if (await file.exists()) await file.delete();
  }

  Future<String> _hostId() async {
    requireUnlinkedWorkspaceStores(directory, ['host-id']);
    final file = File(p.join(directory.path, 'host-id'));
    if (await file.exists()) {
      final id = (await file.readAsString()).trim();
      if (!RegExp(
        r'^urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(id)) {
        throw const ProviderProfileException(
          'The saved ChatGPT host ID is invalid.',
        );
      }
      return id;
    }
    final bytes = _random(16);
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final id =
        'urn:uuid:${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    await _replace(file, id);
    return id;
  }

  Future<({int status, Uint8List body})> _request(
    String method,
    Uri uri, {
    Map<String, String>? form,
    String? token,
  }) async {
    final transport = client ?? http.Client();
    try {
      return await IntegrationTransport(transport)
          .request(method, uri, form: form, token: token);
    } finally {
      if (client == null) transport.close();
    }
  }

  Future<Map<String, dynamic>> _json(
    String method,
    Uri uri, {
    Map<String, String>? form,
    String? token,
  }) async {
    final result = await _request(method, uri, form: form, token: token);
    if (result.status < 200 || result.status >= 300) {
      if (form?['grant_type'] == 'refresh_token') {
        if (_rejectedRefresh(result.status, result.body)) {
          throw const AgentFailure('chatgpt_authorization');
        }
        throw AgentFailure(
          result.status == 429 ? 'chatgpt_limit' : 'provider_http',
        );
      }
      throw ProviderProfileException(switch (result.status) {
        400 || 401 || 403 => 'ChatGPT declined the account or plan permission. Reconnect in your browser.',
        429 =>
          'ChatGPT reached a usage limit. Check your ChatGPT usage settings.',
        _ => 'OpenAI returned HTTP ${result.status}. Try connecting again.',
      });
    }
    return jsonDecode(utf8.decode(result.body)) as Map<String, dynamic>;
  }

  Future<({String sub, String? email})> _verify(
    Map<String, dynamic> token,
    String clientId,
    String nonce,
  ) async {
    const invalid = ProviderProfileException(
      'The ChatGPT identity could not be verified.',
    );
    try {
      final parts = (token['id_token'] as String).split('.');
      if (parts.length != 3) throw invalid;
      final header = jsonDecode(utf8.decode(_decode(parts[0]))) as Map;
      if (header['alg'] != 'RS256' || header['kid'] is! String) throw invalid;
      final jwks = await _json(
        'GET',
        Uri.parse('$_issuer/.well-known/jwks.json'),
      );
      final key = (jwks['keys'] as List)
          .whereType<Map<String, dynamic>>()
          .singleWhere(
            (k) =>
                k['kid'] == header['kid'] &&
                k['kty'] == 'RSA' &&
                (k['alg'] == null || k['alg'] == 'RS256') &&
                (k['use'] == null || k['use'] == 'sig'),
          );
      BigInt integer(String field) =>
          _decode(key[field] as String)
              .fold(BigInt.zero, (n, b) => (n << 8) | BigInt.from(b));
      final signer = Signer('SHA-256/RSA')
        ..init(
          false,
          PublicKeyParameter<RSAPublicKey>(
            RSAPublicKey(integer('n'), integer('e')),
          ),
        );
      if (!signer.verifySignature(
        Uint8List.fromList(ascii.encode('${parts[0]}.${parts[1]}')),
        RSASignature(_decode(parts[2])),
      )) {
        throw invalid;
      }
      final claims = jsonDecode(utf8.decode(_decode(parts[1]))) as Map;
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final audience = claims['aud'];
      if (claims['iss'] != _issuer ||
          claims['nonce'] != nonce ||
          !(audience == clientId ||
              (audience is List &&
                  audience.contains(clientId) &&
                  (audience.length == 1 || claims['azp'] == clientId))) ||
          (claims['azp'] != null && claims['azp'] != clientId) ||
          claims['exp'] is! int ||
          (claims['exp'] as int) <= now ||
          (claims['nbf'] as int? ?? 0) > now + 60 ||
          claims['sub'] is! String ||
          (claims['sub'] as String).isEmpty) {
        throw invalid;
      }
      return (sub: claims['sub'] as String, email: claims['email'] as String?);
    } catch (_) {
      throw invalid;
    }
  }

  Future<({String code, String clientId})> _callback(
    HttpServer server,
    String state,
    String? registered,
    Uri url,
    OpenIntegrationUrl open,
  ) async {
    final reply = Completer<({String code, String clientId})>();
    final cancel = _cancel = Completer<void>();
    final listener = server.listen((request) async {
      final q = request.uri.queryParametersAll;
      String? one(String k) => q[k]?.length == 1 ? q[k]!.single : null;
      final valid =
          !reply.isCompleted &&
          request.method == 'GET' &&
          request.uri.path == '/auth/callback' &&
          one('state') == state;
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.headers.set('Referrer-Policy', 'no-referrer');
      request.response.statusCode = valid ? 200 : 400;
      request.response.write(
        valid
            ? 'Return to Duo to finish connecting.'
            : 'Invalid sign-in callback.',
      );
      await request.response.close();
      if (!valid || reply.isCompleted) return;
      final issued = one('client_id') ?? registered;
      if (q.containsKey('error') ||
          one('code') == null ||
          (registered != null && registered != issued) ||
          issued == null ||
          !RegExp(r'^[A-Za-z0-9_-]{1,256}$').hasMatch(issued) ||
          issued == 'dynamic_agent_client' ||
          (q.containsKey('client_id') && one('client_id') == null)) {
        reply.completeError(
          const ProviderProfileException(
            'ChatGPT sign-in was declined or did not complete.',
          ),
        );
      } else {
        reply.complete((code: one('code')!, clientId: issued));
      }
    });
    try {
      final result = Future.any([
        reply.future,
        cancel.future.then<({String code, String clientId})>(
          (_) => throw const ProviderProfileException(
            'ChatGPT sign-in cancelled.',
          ),
        ),
      ]);
      // Attach the error handler before opening the browser: a callback may
      // arrive while the native launcher is still reporting success.
      final values =
          await Future.wait<Object?>([
            result,
            open(url),
          ], eagerError: true).timeout(
            const Duration(minutes: 15),
            onTimeout: () => throw const ProviderProfileException(
              'ChatGPT sign-in timed out. Try again.',
            ),
          );
      return values.first as ({String code, String clientId});
    } finally {
      _cancel = null;
      await listener.cancel();
    }
  }
}

Future<void> _replace(File file, String value) async {
  final tmp = File('${file.path}.${_b64(_random(12))}.tmp');
  try {
    await tmp.writeAsString(value, flush: true);
    await tmp.rename(file.path);
  } finally {
    if (await tmp.exists()) await tmp.delete();
  }
}

class ChatGptAccount {
  ChatGptAccount._(this.owner, this.id, this._key, this.durable);
  final ChatGptAccounts owner;
  final String id, _key;
  final bool durable;
  Map<String, dynamic> _record = {};
  Future<String>? _refreshing;
  File get _file => File(p.join(owner.directory.path, '$id.session'));
  String? get email => _record['email'] as String?;
  bool get registered => _record['client_id'] is String;
  Map<String, dynamic> get _identity => {
    if (registered) 'client_id': _record['client_id'],
    if (_record['sub'] != null) 'sub': _record['sub'],
    if (email != null) 'email': email,
  };
  bool get enabled =>
      _record['scope'] is String &&
      (_record['scope'] as String).split(' ').contains(_planScope) &&
      _record['refresh_token'] is String;

  Uint8List _crypt(bool encrypt, Uint8List nonce, Uint8List input) {
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        encrypt,
        AEADParameters(
          KeyParameter(_decode(_key)),
          128,
          nonce,
          Uint8List.fromList(utf8.encode(id)),
        ),
      );
    return cipher.process(input);
  }

  Future<void> _load() async {
    if (!durable || !await _file.exists()) return;
    try {
      requireUnlinkedWorkspaceStores(owner.directory, ['$id.session']);
      if (await _file.length() > 192 * 1024) throw const FormatException();
      final blob = _decode(await _file.readAsString());
      _record = jsonDecode(
        utf8.decode(_crypt(false, blob.sublist(0, 12), blob.sublist(12))),
      ) as Map<String, dynamic>;
    } catch (_) {
      throw const ProviderProfileException(
        'This saved ChatGPT session could not be unlocked. Remove the connection and sign in again.',
      );
    }
  }

  Future<void> _save(Map<String, dynamic> record) async {
    if (durable) {
      final nonce = _random(12);
      final cipher = _crypt(
        true,
        nonce,
        Uint8List.fromList(utf8.encode(jsonEncode(record))),
      );
      await _replace(_file, _b64([...nonce, ...cipher]));
    }
    _record = record;
  }

  Future<Map<String, dynamic>> _exchange(Map<String, String> form) =>
      owner._json(
        'POST',
        Uri.parse('$_issuer/api/accounts/oauth/token'),
        form: {...form, 'resource': _resource},
      );

  Map<String, dynamic> _tokens(
    Map<String, dynamic> grant,
    Map<String, dynamic> previous,
  ) {
    final access = grant['access_token'],
        refresh = grant['refresh_token'],
        ttl = grant['expires_in'];
    if (grant['token_type']?.toString().toLowerCase() != 'bearer' ||
        access is! String ||
        access.isEmpty ||
        refresh is! String ||
        refresh.isEmpty ||
        ttl is! int ||
        ttl <= 0) {
      throw const ProviderProfileException(
        'OpenAI did not return a renewable ChatGPT session.',
      );
    }
    return {
      ...previous,
      'access_token': access,
      'refresh_token': refresh,
      'scope': grant['scope'] ?? previous['scope'] ?? '',
      'expires': DateTime.now().millisecondsSinceEpoch + ttl * 1000,
      if (grant['id_token'] is String) 'id_token': grant['id_token'],
    };
  }

  Future<void> signIn(
    OpenIntegrationUrl open, {
    void Function()? onCallback,
  }) async {
    final host = await owner._hostId();
    final state = _b64(_random(32)),
        nonce = _b64(_random(32)),
        verifier = _b64(_random(48));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirect = 'http://127.0.0.1:${server.port}/auth/callback';
    final prior = _record['client_id'] as String?;
    try {
      final url = Uri.https('auth.openai.com', '/api/accounts/authorize', {
        'client_id': prior ?? 'dynamic_agent_client',
        if (prior == null) 'agent_name_hint': 'Duo',
        'ext_agent_host_id': host,
        'response_type': 'code',
        'redirect_uri': redirect,
        'scope':
            'openid profile email offline_access resource.invoke $_planScope',
        'resource': _resource,
        'state': state,
        'nonce': nonce,
        'code_challenge_method': 'S256',
        'code_challenge': _b64(sha256.convert(ascii.encode(verifier)).bytes),
        if (prior != null && _record['id_token'] is String)
          'id_token_hint': _record['id_token'] as String,
        if (prior != null && email != null) 'login_hint': email!,
        if (prior != null && !enabled) 'prompt': 'consent',
      });
      final result = await owner._callback(server, state, prior, url, open);
      onCallback?.call();
      if (prior == null) await _save({'client_id': result.clientId});
      final grant = await _exchange({
        'grant_type': 'authorization_code',
        'client_id': result.clientId,
        'code': result.code,
        'code_verifier': verifier,
        'redirect_uri': redirect,
      });
      final subject = await owner._verify(grant, result.clientId, nonce);
      if (_record['sub'] != null && _record['sub'] != subject.sub) {
        throw const ProviderProfileException(
          'Choose the original ChatGPT account or add another connection.',
        );
      }
      final identity = {
        'client_id': result.clientId,
        'sub': subject.sub,
        'email': subject.email,
      };
      final scope = grant['scope'];
      if (scope is! String || !scope.split(' ').contains(_planScope)) {
        await _save({
          ...identity,
          'scope': scope is String ? scope : '',
          if (grant['id_token'] is String) 'id_token': grant['id_token'],
          if (grant['refresh_token'] is String)
            'refresh_token': grant['refresh_token'],
        });
        throw const ProviderProfileException(
          'Sign-in succeeded. Enable ChatGPT plan usage to use this connection.',
        );
      }
      await _save(_tokens(grant, identity));
    } finally {
      await server.close(force: true);
    }
  }

  Future<String> access() async {
    if (!enabled) throw const AgentFailure('chatgpt_authorization');
    if ((_record['expires'] as int) >
        DateTime.now().millisecondsSinceEpoch + 30000) {
      return _record['access_token'] as String;
    }
    return _refreshing ??= _renew().whenComplete(() => _refreshing = null);
  }

  Future<String> _renew() async {
    late final Map<String, dynamic> grant;
    try {
      grant = await _exchange({
        'grant_type': 'refresh_token',
        'client_id': _record['client_id'] as String,
        'refresh_token': _record['refresh_token'] as String,
      });
    } on AgentFailure catch (error) {
      if (error.code == 'chatgpt_authorization') {
        _record = {
          ..._identity,
          if (_record['id_token'] case final String hint) 'id_token': hint,
        };
        try {
          await _save(_record);
        } finally {
          owner.onAuthorizationLost?.call(id);
        }
      }
      rethrow;
    } on IntegrationFailure {
      throw const AgentFailure('provider_protocol_or_transport');
    }
    await _save(_tokens(grant, _record));
    if (!enabled) {
      owner.onAuthorizationLost?.call(id);
      throw const AgentFailure('chatgpt_authorization');
    }
    return _record['access_token'] as String;
  }

  ProviderCredential credential() {
    if (!enabled) {
      throw const ProviderProfileException(
        'Sign in to ChatGPT and allow Duo to use your plan.',
      );
    }
    return ProviderCredential.chatGpt(
      '${_record['client_id']}/${_record['sub']}',
      access,
    );
  }

  Future<List<String>> models() async {
    final json = await owner._json(
      'GET',
      Uri.parse('$_resource/models'),
      token: await access(),
    );
    final labels = <String, String>{};
    for (final row
        in (json['models'] as List).whereType<Map<String, dynamic>>()) {
      final slug = row['slug'], label = row['display_name'];
      if (row['visibility'] == 'list' &&
          slug is String &&
          validProviderModel(LiveProvider.chatgpt, slug)) {
        labels[slug] =
            label is String && label.trim().isNotEmpty && label.length <= 120
            ? label
            : slug;
      }
    }
    if (labels.isEmpty) {
      throw const ProviderProfileException(
        'No eligible models were returned for this ChatGPT account.',
      );
    }
    await _save({..._record, 'modelNames': labels});
    return labels.keys.toList();
  }

  String modelLabel(String model) =>
      (_record['modelNames'] as Map<String, dynamic>?)?[model] as String? ??
      model;
  Future<bool> signOut() async {
    if (_refreshing case final pending?) {
      try {
        await pending;
      } catch (_) {}
    }
    var confirmed = true;
    if (_record['refresh_token'] case final String refresh) {
      confirmed = false;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final reply = await owner._request(
            'POST',
            Uri.parse('$_issuer/api/accounts/oauth/revoke'),
            form: {
              'token': refresh,
              'token_type_hint': 'refresh_token',
              'client_id': _record['client_id'] as String,
            },
          );
          confirmed = reply.status == 200;
          if (confirmed || reply.status < 500) break;
        } catch (_) {
          /* Retry a transient transport failure once before local sign-out. */
        }
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
      }
    }
    _record = _identity;
    await _save(_record);
    return confirmed;
  }
}

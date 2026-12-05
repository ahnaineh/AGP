import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:agp_agent/agp_agent.dart';
import 'package:args/args.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart';

const _issuer = 'https://auth.openai.com';
const chatGptResource = 'https://api.openai.com/v1';
const _planScope = 'chatgpt.tokens.use.direct';
const _dynamicClient = 'dynamic_agent_client';
const _callbackPath = '/auth/callback';

String _randomString(int size) {
  final random = Random.secure();
  return _base64(List.generate(size, (_) => random.nextInt(256)));
}

String _base64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _newHostId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
  return 'urn:uuid:${hex.substring(0, 8)}-${hex.substring(8, 12)}'
      '-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

bool _hasPlanScope(Object? scope) =>
    scope is String && scope.split(' ').contains(_planScope);

String defaultChatGptSessionPath(Map<String, String> env) {
  final xdg = env['XDG_CONFIG_HOME'];
  final home = env['HOME'];
  if (xdg != null && xdg.startsWith('/')) {
    return '$xdg/duo-eval/chatgpt-session.json';
  }
  if (home == null || !home.startsWith('/')) {
    throw const FormatException('Set HOME or use an explicit session path.');
  }
  return '$home/.config/duo-eval/chatgpt-session.json';
}

class ChatGptSession {
  ChatGptSession(String path, {this.client, this.onTokens}) : file = File(path);

  final File file;
  final http.Client? client;
  final void Function(String access, String refresh)? onTokens;
  Future<String>? _refreshing;

  // Check both the lexical path and its resolved ancestors. A linked
  // worktree has a .git file, while a regular checkout has a directory.
  Future<File> _checkedFile() async {
    if (Platform.isWindows) {
      throw const FormatException(
        'The session store requires POSIX file permissions.',
      );
    }
    final target = File.fromUri(file.absolute.uri.normalizePath());
    if (target.uri.pathSegments.last == '.git') {
      throw const FormatException(
        'Keep the ChatGPT session outside the Git repo.',
      );
    }
    void checkAncestors(Directory dir) {
      while (true) {
        if (FileSystemEntity.typeSync('${dir.path}/.git', followLinks: false) !=
                FileSystemEntityType.notFound ||
            (File('${dir.path}/HEAD').existsSync() &&
                Directory('${dir.path}/objects').existsSync() &&
                Directory('${dir.path}/refs').existsSync())) {
          throw const FormatException(
            'Keep the ChatGPT session outside the Git repo.',
          );
        }
        final parent = dir.parent;
        if (parent.path == dir.path) return;
        dir = parent;
      }
    }

    checkAncestors(target.parent);
    var dir = target.parent;
    final missing = <String>[];
    while (!await dir.exists()) {
      if (await FileSystemEntity.type(dir.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const FormatException('Invalid ChatGPT session directory.');
      }
      missing.add(dir.uri.pathSegments.where((s) => s.isNotEmpty).last);
      dir = dir.parent;
    }
    final resolved = Directory(await dir.resolveSymbolicLinks());
    checkAncestors(resolved);
    final name = target.uri.pathSegments.last;
    final safe = File([resolved.path, ...missing.reversed, name].join('/'));
    final type = await FileSystemEntity.type(safe.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const FormatException(
        'The ChatGPT session must be a regular file.',
      );
    }
    return safe;
  }

  Future<Map<String, Object?>> _read(File target) async {
    final stat = await target.stat();
    if (stat.type == FileSystemEntityType.notFound) {
      throw const FormatException('Run chatgpt_login.dart to sign in first.');
    }
    if (stat.mode & 0x1ff != 0x180 || stat.size > 192 * 1024) {
      throw const FormatException(
        'The ChatGPT session requires mode 0600 and valid JSON.',
      );
    }
    try {
      final value = jsonDecode(await target.readAsString());
      if (value case {
        'client_id': String(isNotEmpty: true),
        'sub': String(isNotEmpty: true),
        'access_token': final String access,
        'refresh_token': final String refresh,
        'expires': int(),
        'scope': final String scope,
        'host_id': String(isNotEmpty: true),
      } when access.isNotEmpty && refresh.isNotEmpty && _hasPlanScope(scope)) {
        onTokens?.call(access, refresh);
        return value.cast<String, Object?>();
      }
    } on FormatException {
      // A JSON parsing diagnostic could contain part of a credential.
    }
    throw const FormatException('Invalid ChatGPT session. Sign in again.');
  }

  Future<void> validate() async {
    await _read(await _checkedFile());
  }

  Future<T> _withLock<T>(File target, Future<T> Function() action) async {
    // Also serialize callers in this isolate, where POSIX locks are shared.
    final previous = _writers[target.path];
    final done = Completer<void>();
    _writers[target.path] = done.future;
    try {
      if (previous != null) await previous;
      return await _locked(target, action);
    } finally {
      done.complete();
      if (_writers[target.path] == done.future) _writers.remove(target.path);
    }
  }

  static final _writers = <String, Future<void>>{};

  Future<T> _locked<T>(File target, Future<T> Function() action) async {
    await target.parent.create(recursive: true);
    final lock = File('${target.path}.lock');
    final type = await FileSystemEntity.type(lock.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const FormatException('Invalid ChatGPT session lock file.');
    }
    final handle = await lock.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.blockingExclusive);
      return await action();
    } finally {
      await handle.close();
    }
  }

  Future<void> _save(File target, Map<String, Object?> record) async {
    final dir = await target.parent.createTemp('.duo-eval-');
    try {
      final tmp = File('${dir.path}/session');
      await tmp.create(exclusive: true);
      final chmod = await Process.run('chmod', ['600', tmp.path]);
      if (chmod.exitCode != 0 || (await tmp.stat()).mode & 0x1ff != 0x180) {
        throw const FormatException(
          'Could not set session permissions to 0600.',
        );
      }
      await tmp.writeAsString(jsonEncode(record), flush: true);
      await tmp.rename(target.path);
    } finally {
      await dir.delete(recursive: true);
    }
  }

  Future<Map<String, Object?>> _request(
    String method,
    Uri uri, {
    Map<String, String>? form,
    String? token,
  }) async {
    final transport = client ?? http.Client();
    try {
      final request = http.Request(method, uri)..followRedirects = false;
      if (token != null) request.headers['authorization'] = 'Bearer $token';
      if (form != null) request.bodyFields = form;
      final response = await transport
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode == 429) throw const AgentFailure('chatgpt_limit');
      if (response.statusCode == 401 ||
          response.statusCode == 403 ||
          (form?['grant_type'] == 'refresh_token' &&
              isChatGptRefreshRejection(
                response.statusCode,
                response.bodyBytes,
              ))) {
        throw const AgentFailure('chatgpt_authorization');
      }
      if (response.statusCode != 200) {
        throw FormatException(
          'ChatGPT session request failed (HTTP ${response.statusCode}).',
        );
      }
      return (jsonDecode(utf8.decode(response.bodyBytes)) as Map)
          .cast<String, Object?>();
    } on AgentFailure {
      rethrow;
    } on FormatException catch (error) {
      if (error.message.startsWith('ChatGPT session request failed')) rethrow;
      throw const FormatException('Invalid ChatGPT session response.');
    } on Object {
      throw const FormatException(
        'Could not complete the ChatGPT session request.',
      );
    } finally {
      if (client == null) transport.close();
    }
  }

  Future<Map<String, Object?>> _exchange(Map<String, String> form) => _request(
    'POST',
    Uri.parse('$_issuer/api/accounts/oauth/token'),
    form: {...form, 'resource': chatGptResource},
  );

  Map<String, Object?> _tokens(
    Map<String, Object?> grant,
    Map<String, Object?> previous,
  ) {
    final scope = grant['scope'] ?? previous['scope'];
    if (!_hasPlanScope(scope)) {
      throw const FormatException('Enable ChatGPT plan usage when signing in.');
    }
    if (grant
        case {
          'access_token': final String access,
          'refresh_token': final String refresh,
          'expires_in': final int ttl,
          'token_type': final String type,
        }
        when access.isNotEmpty &&
            refresh.isNotEmpty &&
            ttl > 0 &&
            type.toLowerCase() == 'bearer') {
      return {
        ...previous,
        'access_token': access,
        'refresh_token': refresh,
        'expires': DateTime.now().millisecondsSinceEpoch + ttl * 1000,
        'scope': scope,
      };
    }
    throw const FormatException(
      'OpenAI did not return a renewable ChatGPT session.',
    );
  }

  Future<void> signIn(void Function(Uri) printUrl) async {
    final target = await _checkedFile();
    final previous = await target.exists() ? await _read(target) : null;
    final registered = previous?['client_id'] as String?;
    final host = previous?['host_id'] as String? ?? _newHostId();
    final state = _randomString(32);
    final nonce = _randomString(32);
    final verifier = _randomString(48);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirect = 'http://127.0.0.1:${server.port}$_callbackPath';
    final callback = Completer<({String clientId, String code})>();
    var callbackClaimed = false;
    try {
      server.listen((request) async {
        final params = request.uri.queryParametersAll;
        String? one(String name) =>
            params[name]?.length == 1 ? params[name]!.single : null;
        final valid =
            request.method == 'GET' &&
            request.uri.path == _callbackPath &&
            one('state') == state &&
            !callbackClaimed;
        final clientId = one('client_id') ?? registered;
        final code = one('code');
        final accepted =
            valid &&
            !params.containsKey('error') &&
            (!params.containsKey('client_id') || one('client_id') != null) &&
            code != null &&
            code.isNotEmpty &&
            clientId != null &&
            clientId != _dynamicClient &&
            (registered == null || registered == clientId) &&
            RegExp(r'^[a-zA-Z0-9_-]{1,256}$').hasMatch(clientId);
        if (valid) callbackClaimed = true;
        request.response.headers
          ..set('cache-control', 'no-store')
          ..set('referrer-policy', 'no-referrer');
        request.response
          ..statusCode = accepted ? 200 : 400
          ..write(
            accepted
                ? 'Return to your terminal to finish signing in.'
                : 'Invalid sign-in callback.',
          );
        try {
          await request.response.close();
        } finally {
          if (accepted) {
            callback.complete((clientId: clientId, code: code));
          } else if (valid) {
            callback.completeError(
              const FormatException('ChatGPT sign-in did not complete.'),
            );
          }
        }
      });
      printUrl(
        Uri.https('auth.openai.com', '/api/accounts/authorize', {
          'client_id': registered ?? _dynamicClient,
          if (registered == null) 'agent_name_hint': 'Duo eval',
          'ext_agent_host_id': host,
          'response_type': 'code',
          'redirect_uri': redirect,
          'scope':
              'openid profile email offline_access resource.invoke $_planScope',
          'resource': chatGptResource,
          'state': state,
          'nonce': nonce,
          'code_challenge_method': 'S256',
          'code_challenge': _base64(
            sha256.convert(ascii.encode(verifier)).bytes,
          ),
        }),
      );
      final result = await callback.future.timeout(
        const Duration(minutes: 15),
        onTimeout: () =>
            throw const FormatException('ChatGPT sign-in timed out.'),
      );
      await _withLock(target, () async {
        // A different sign-in may have installed another account during OAuth.
        final current = await target.exists() ? await _read(target) : null;
        final grant = await _exchange({
          'grant_type': 'authorization_code',
          'client_id': result.clientId,
          'code': result.code,
          'code_verifier': verifier,
          'redirect_uri': redirect,
        });
        final record = _tokens(grant, {
          'client_id': result.clientId,
          'host_id': host,
        });
        final sub = await _subject(grant['id_token'], nonce, result.clientId);
        if (current != null &&
            (current['sub'] != sub ||
                current['client_id'] != result.clientId)) {
          throw const FormatException(
            'Use a different session path for another account.',
          );
        }
        await _save(target, {...record, 'sub': sub});
      });
    } finally {
      await server.close(force: true);
    }
  }

  Future<String> _subject(Object? token, String nonce, String clientId) async {
    const invalid = FormatException(
      'The ChatGPT identity could not be verified.',
    );
    Uint8List decode(String value) =>
        base64Url.decode(base64Url.normalize(value));
    try {
      final parts = (token as String).split('.');
      if (parts.length != 3) throw invalid;
      final header = jsonDecode(utf8.decode(decode(parts[0]))) as Map;
      if (header['alg'] != 'RS256' || header['kid'] is! String) throw invalid;
      final jwks = await _request(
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
      BigInt integer(String field) => decode(
        key[field] as String,
      ).fold(BigInt.zero, (n, b) => (n << 8) | BigInt.from(b));
      final signer = Signer('SHA-256/RSA')
        ..init(
          false,
          PublicKeyParameter<RSAPublicKey>(
            RSAPublicKey(integer('n'), integer('e')),
          ),
        );
      if (!signer.verifySignature(
        Uint8List.fromList(ascii.encode('${parts[0]}.${parts[1]}')),
        RSASignature(decode(parts[2])),
      )) {
        throw invalid;
      }
      final claims = jsonDecode(utf8.decode(decode(parts[1]))) as Map;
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
      return claims['sub'] as String;
    } catch (_) {
      throw invalid;
    }
  }

  Future<String> access() =>
      _refreshing ??= _access().whenComplete(() => _refreshing = null);

  Future<String> _access() async {
    final target = await _checkedFile();
    final saved = await _read(target);
    bool expiresSoon(Map<String, Object?> record) =>
        (record['expires'] as int) <=
        DateTime.now().millisecondsSinceEpoch + 30000;
    if (!expiresSoon(saved)) return saved['access_token'] as String;
    return _withLock(target, () async {
      // Another evaluator may have rotated the token while we waited.
      final current = await _read(target);
      if (!expiresSoon(current)) return current['access_token'] as String;
      final grant = await _exchange({
        'grant_type': 'refresh_token',
        'client_id': current['client_id'] as String,
        'refresh_token': current['refresh_token'] as String,
      });
      final rotated = _tokens(grant, current);
      onTokens?.call(
        rotated['access_token'] as String,
        rotated['refresh_token'] as String,
      );
      await _save(target, rotated);
      return rotated['access_token'] as String;
    });
  }

  Future<List<String>> models() async {
    final json = await _request(
      'GET',
      Uri.parse('$chatGptResource/models'),
      token: await access(),
    );
    final models = json['models'];
    if (models is! List) {
      throw const FormatException('Invalid ChatGPT model list.');
    }
    return [
      for (final row in models)
        if (row case {
          'slug': final String slug,
          'visibility': 'list',
        } when validProviderModel(LiveProvider.chatgpt, slug))
          slug,
    ];
  }
}

Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('session', help: 'Credential file outside the Git repo')
    ..addFlag('list-models', negatable: false)
    ..addFlag('help', abbr: 'h', negatable: false);
  try {
    final options = parser.parse(args);
    if (options.flag('help')) {
      stdout.writeln(parser.usage);
      return;
    }
    if (options.rest.isNotEmpty) {
      throw const FormatException('Unexpected login arguments.');
    }
    final session = ChatGptSession(
      options.option('session') ??
          defaultChatGptSessionPath(Platform.environment),
    );
    if (options.flag('list-models')) {
      for (final model in await session.models()) {
        stdout.writeln(model);
      }
    } else {
      await session.signIn(stdout.writeln);
      stdout.writeln('ChatGPT session saved.');
    }
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 1;
  } on AgentFailure catch (error) {
    stderr.writeln(
      error.code == 'chatgpt_limit'
          ? 'ChatGPT usage limit reached'
          : 'ChatGPT sign-in failed.',
    );
    exitCode = 1;
  } on Object {
    stderr.writeln('Could not access the ChatGPT session.');
    exitCode = 1;
  }
}

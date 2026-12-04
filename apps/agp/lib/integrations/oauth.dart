import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'models.dart';
import 'transport.dart';

String randomIntegrationId() {
  final random = Random.secure();
  return base64Url
      .encode(List.generate(32, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}

class IntegrationOAuth {
  IntegrationOAuth(this.transport);
  final IntegrationTransport transport;

  static const slackRedirect = 'http://localhost:42813/agp/oauth';
  static const _calendarRead =
      'https://www.googleapis.com/auth/calendar.events.owned.readonly';
  static const _calendarWrite =
      'https://www.googleapis.com/auth/calendar.events.owned';

  Future<ProviderSession> authorize({
    required IntegrationProvider provider,
    required String clientId,
    required bool read,
    required bool write,
    required OpenIntegrationUrl open,
  }) async {
    final calendar = provider == IntegrationProvider.calendar;
    if (!validText(clientId, 300) || (!read && !write)) {
      throw const IntegrationFailure(
        'The desktop app registration is invalid.',
      );
    }
    final state = randomIntegrationId();
    final verifier = randomIntegrationId();
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final HttpServer server;
    try {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        calendar ? 0 : 42813,
      );
    } on SocketException {
      throw const IntegrationFailure(
        'The local OAuth callback port is unavailable.',
      );
    }
    final redirect = calendar
        ? 'http://127.0.0.1:${server.port}/agp/oauth'
        : slackRedirect;
    final callback = Completer<String?>();
    final listener = server.listen((request) {
      final query = request.uri.queryParametersAll;
      final states = query['state'];
      final codes = query['code'];
      final matches =
          request.method == 'GET' &&
          request.uri.path == '/agp/oauth' &&
          states != null &&
          states.length == 1 &&
          states.single == state;
      request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      request.response.headers.set('Referrer-Policy', 'no-referrer');
      if (!matches || callback.isCompleted) {
        request.response.statusCode = HttpStatus.badRequest;
        unawaited(request.response.close());
        return;
      }
      final code = query.containsKey('error') || codes?.length != 1
          ? null
          : codes!.single;
      request.response.write('Return to Duo to finish connecting.');
      unawaited(request.response.close());
      callback.complete(code);
    });
    try {
      await open(
        Uri.https(
          calendar ? 'accounts.google.com' : 'slack.com',
          calendar ? '/o/oauth2/v2/auth' : '/oauth/v2/authorize',
          {
            'client_id': clientId,
            'redirect_uri': redirect,
            'state': state,
            'code_challenge': challenge,
            'code_challenge_method': 'S256',
            'response_type': 'code',
            if (calendar) ...{
              'scope': 'openid email ${write ? _calendarWrite : _calendarRead}',
              'access_type': 'offline',
              'prompt': 'consent',
            } else ...{
              'scope': '',
              'user_scope': [
                if (read) ...['channels:history', 'groups:history'],
                if (write) 'chat:write',
              ].join(','),
            },
          },
        ),
      ).timeout(const Duration(seconds: 20));
      final code = await callback.future.timeout(const Duration(minutes: 2));
      if (code == null || code.isEmpty) {
        throw const IntegrationFailure(
          'Authorization was declined in the browser.',
        );
      }
      final session = ProviderSession(
        transport: transport,
        provider: provider,
        clientId: clientId,
      );
      await session.exchange({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirect,
        'code_verifier': verifier,
      }, initial: true);
      await session.identify();
      session.permissions = Set.unmodifiable({
        for (final operation in IntegrationOperation.values)
          if (operation.provider == provider &&
              (operation.writes ? write : read) &&
              session.covers(operation))
            operation,
      });
      if (session.permissions.isEmpty) {
        throw const IntegrationFailure(
          'The provider did not grant the selected permissions.',
        );
      }
      return session;
    } on TimeoutException {
      throw const IntegrationFailure(
        'Authorization timed out. Start again from Settings.',
      );
    } finally {
      await listener.cancel();
      await server.close(force: true);
    }
  }

  static bool covers(IntegrationOperation op, Set<String> scopes) =>
      switch (op) {
        IntegrationOperation.calendarRead =>
          scopes.contains(_calendarRead) || scopes.contains(_calendarWrite),
        IntegrationOperation.calendarCreate => scopes.contains(_calendarWrite),
        IntegrationOperation.slackRead =>
          scopes.contains('channels:history') ||
              scopes.contains('groups:history'),
        IntegrationOperation.slackPost => scopes.contains('chat:write'),
      };
}

class ProviderSession {
  /// Google requires the secret of a Desktop app client at the token
  /// endpoint, even with PKCE. Google treats it as non-confidential for
  /// installed apps. It is supplied at build time and never written to disk.
  static String googleDesktopClientSecret = const String.fromEnvironment(
    'AGP_GOOGLE_DESKTOP_CLIENT_SECRET',
  ).trim();

  ProviderSession({
    required this.transport,
    required this.provider,
    required this.clientId,
  });

  /// Rebuilds a remembered session and refreshes it silently. Throws an
  /// [IntegrationFailure] when the provider no longer accepts it, so the user
  /// can reconnect.
  static Future<ProviderSession> restore({
    required IntegrationTransport transport,
    required IntegrationProvider provider,
    required String principal,
    required String secret,
    Future<void> Function(String secret)? onRotated,
  }) async {
    final session = ProviderSession.fromSecret(
      transport: transport,
      provider: provider,
      secret: secret,
    );
    final stored = session.permissions;
    final refresh = session._refresh;
    if (refresh != null) {
      await session.exchange({
        'grant_type': 'refresh_token',
        'refresh_token': refresh,
      });
      // Save a rotated token before anything else can fail: the provider
      // may already have invalidated the old one.
      final rotated = session.toSecret();
      if (rotated != null && rotated != secret) await onRotated?.call(rotated);
    }
    await session.identify();
    if (session.principal != principal) {
      throw const IntegrationFailure(
        'The remembered account changed. Reconnect from Settings.',
      );
    }
    session.permissions = Set.unmodifiable(stored.where(session.covers));
    if (session.permissions.isEmpty) {
      throw const IntegrationFailure(
        'The provider no longer grants these permissions. Reconnect from Settings.',
      );
    }
    return session;
  }

  /// Reads a remembered session without contacting the provider. Use
  /// [restore] to make it usable, or call [revoke] to end it.
  factory ProviderSession.fromSecret({
    required IntegrationTransport transport,
    required IntegrationProvider provider,
    required String secret,
  }) {
    final data = jsonDecode(secret);
    if (data case {
      'version': 1,
      'clientId': final String clientId,
      'scopes': final List<dynamic> scopes,
      'permissions': final List<dynamic> permissions,
    }) {
      final session = ProviderSession(
        transport: transport,
        provider: provider,
        clientId: clientId,
      );
      session._scopes = scopes.cast<String>().toSet();
      session.permissions = Set.unmodifiable({
        for (final name in permissions)
          for (final op in IntegrationOperation.values)
            if (op.name == name && op.provider == provider) op,
      });
      if (data['refresh'] case final String refresh when refresh.isNotEmpty) {
        session._refresh = refresh;
      } else if (data['access'] case final String access
          when access.isNotEmpty) {
        // Slack user tokens without rotation never expire. The access token
        // is then the only credential to remember.
        session._access = access;
        if (!session._calendar) session._slackAccessTokens.add(access);
      } else {
        throw const FormatException();
      }
      return session;
    }
    throw const FormatException();
  }

  /// The long-lived credential to keep in the system keyring: the refresh
  /// token, or for a Slack token that never expires, the access token.
  /// Null when nothing can be remembered.
  String? toSecret() {
    final refresh = _refresh;
    final access = refresh == null && _expiry == null ? _access : null;
    if ((refresh == null || refresh.isEmpty) &&
        (access == null || access.isEmpty)) {
      return null;
    }
    return jsonEncode({
      'version': 1,
      'clientId': clientId,
      'refresh': ?refresh,
      'access': ?access,
      'scopes': _scopes.toList(),
      'permissions': [for (final op in permissions) op.name],
    });
  }

  /// Called after a refresh rotates the long-lived credential.
  void Function()? onCredentialChanged;

  final IntegrationTransport transport;
  final IntegrationProvider provider;
  final String clientId;
  late String principal;
  late String label;
  late Set<IntegrationOperation> permissions;
  final Set<String> _slackAccessTokens = {};
  Set<String> _scopes = {};
  String _access = '';
  String? _refresh;
  DateTime? _expiry;
  Future<void>? _refreshing;
  bool _revoked = false;

  bool get _calendar => provider == IntegrationProvider.calendar;
  bool covers(IntegrationOperation op) => IntegrationOAuth.covers(op, _scopes);

  Future<void> exchange(
    Map<String, String> form, {
    bool initial = false,
  }) async {
    var result = await transport.jsonRequest(
      'POST',
      _calendar
          ? Uri.https('oauth2.googleapis.com', '/token')
          : Uri.https('slack.com', '/api/oauth.v2.access'),
      form: {
        ...form,
        'client_id': clientId,
        if (_calendar && googleDesktopClientSecret.isNotEmpty)
          'client_secret': googleDesktopClientSecret,
      },
      slack: !_calendar,
    );
    if (!_calendar) {
      if (initial && result['is_enterprise_install'] == true) {
        throw const IntegrationFailure('Connect Slack to a single workspace.');
      }
      if (result['authed_user'] case final Map<String, Object?> user) {
        result = user;
      }
      if (result['token_type'] != 'user') {
        throw const IntegrationFailure('Slack did not grant a user token.');
      }
    }
    final token = requiredString(result, 'access_token');
    if (!_calendar) _slackAccessTokens.add(token);
    _access = token;
    final previousRefresh = _refresh;
    if (result['refresh_token'] case final String value when value.isNotEmpty) {
      _refresh = value;
    }
    if (result['scope'] case final String scopes) {
      _scopes = _splitScopes(scopes);
    }
    _expiry = switch (result['expires_in']) {
      final int seconds when seconds >= 0 => DateTime.now().add(
        Duration(seconds: seconds),
      ),
      _ => null,
    };
    if (!initial && _refresh != previousRefresh) onCredentialChanged?.call();
  }

  Future<void> identify() async {
    if (_calendar) {
      final result = await transport.jsonRequest(
        'GET',
        Uri.https('openidconnect.googleapis.com', '/v1/userinfo'),
        token: _access,
      );
      principal = requiredString(result, 'sub');
      label = requiredString(result, 'email');
    } else {
      final result = await transport.jsonRequest(
        'POST',
        Uri.https('slack.com', '/api/auth.test'),
        token: _access,
        slack: true,
      );
      principal =
          '${requiredString(result, 'team_id')}/${requiredString(result, 'user_id')}';
      label =
          "${requiredString(result, 'user')} at ${requiredString(result, 'team')} ($principal)";
    }
  }

  Future<String> token(IntegrationOperation operation) async {
    if (_revoked || !permissions.contains(operation)) {
      throw const IntegrationFailure('The integration permission is inactive.');
    }
    final expiry = _expiry;
    if (expiry != null &&
        expiry.isBefore(DateTime.now().add(const Duration(minutes: 1)))) {
      final refresh = _refresh;
      if (refresh == null) {
        throw const IntegrationFailure(
          'Authorization expired. Reconnect from Settings.',
        );
      }
      await (_refreshing ??= exchange({
        'grant_type': 'refresh_token',
        'refresh_token': refresh,
      }).whenComplete(() => _refreshing = null));
    }
    if (_revoked || !covers(operation)) {
      throw const IntegrationFailure(
        'The provider permission is no longer available.',
      );
    }
    return _access;
  }

  Future<bool> revoke() async {
    _revoked = true;
    try {
      await _refreshing;
    } on IntegrationFailure {
      // Attempt revocation with the last credentials available.
    }
    if (!_calendar && _slackAccessTokens.isEmpty && _refresh != null) {
      // A remembered rotating Slack session holds only its refresh token.
      // Exchange it for an access token, which Slack can revoke.
      try {
        await exchange({
          'grant_type': 'refresh_token',
          'refresh_token': _refresh!,
        });
      } on IntegrationFailure {
        // Without an access token nothing can be revoked remotely.
      }
    }
    final access = _access;
    final refresh = _refresh;
    final slackTokens = _slackAccessTokens.toList().reversed;
    _access = '';
    _refresh = null;
    _slackAccessTokens.clear();
    if (_calendar) {
      final response = await transport.request(
        'POST',
        Uri.https('oauth2.googleapis.com', '/revoke'),
        form: {'token': refresh ?? access},
      );
      return response.status == 200;
    }
    // Never report a revocation that was not requested.
    if (slackTokens.isEmpty) return false;
    var accepted = true;
    // Slack limits rotations to two active access tokens at a time.
    for (final token in slackTokens.take(2)) {
      try {
        final result = await transport.jsonRequest(
          'POST',
          Uri.https('slack.com', '/api/auth.revoke'),
          token: token,
          slack: true,
        );
        accepted &= result['revoked'] == true;
      } on IntegrationFailure {
        accepted = false;
      }
    }
    return accepted;
  }
}

Set<String> _splitScopes(String scopes) {
  final result = <String>{};
  var start = 0;
  var i = 0;
  while (i < scopes.length) {
    if (!_isScopeSeparator(scopes.codeUnitAt(i))) {
      i++;
      continue;
    }
    result.add(scopes.substring(start, i));
    do {
      i++;
    } while (i < scopes.length && _isScopeSeparator(scopes.codeUnitAt(i)));
    start = i;
  }
  result.add(scopes.substring(start));
  return result;
}

bool _isScopeSeparator(int code) => code == 0x2c || code == 0x20;

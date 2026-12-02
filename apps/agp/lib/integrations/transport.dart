import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'models.dart';

typedef OpenIntegrationUrl = Future<void> Function(Uri uri);

(String, List<String>) integrationBrowserCommand(Uri uri, String platform) {
  if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    throw const IntegrationFailure('The browser link is invalid.');
  }
  return switch (platform) {
    'linux' => ('xdg-open', [uri.toString()]),
    'windows' => (
      'rundll32.exe',
      ['url.dll,FileProtocolHandler', uri.toString()],
    ),
    _ => throw const IntegrationFailure('Open the link in your browser.'),
  };
}

Future<void> openIntegrationUrl(Uri uri) async {
  final (executable, arguments) = integrationBrowserCommand(
    uri,
    Platform.operatingSystem,
  );
  try {
    final process = await Process.start(executable, arguments);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    final immediateExit = await Future.any<int?>([
      process.exitCode,
      Future<int?>.delayed(const Duration(milliseconds: 300)),
    ]);
    if (immediateExit == null || immediateExit == 0) return;
  } on ProcessException {
    // The desktop browser launcher may be unavailable.
  }
  throw const IntegrationFailure('The desktop could not open your browser.');
}

class IntegrationTransport {
  IntegrationTransport(this.client);
  final http.Client client;

  Future<({int status, Uint8List body})> request(
    String method,
    Uri uri, {
    Map<String, String>? form,
    Map<String, Object?>? json,
    String? token,
    int maxBytes = 2 * 1024 * 1024,
  }) async {
    final request = http.Request(method, uri)..followRedirects = false;
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    if (form != null) request.bodyFields = form;
    if (json != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(json);
    }
    final timer = Stopwatch()..start();
    const timeout = Duration(seconds: 20);
    try {
      final response = await client.send(request).timeout(timeout);
      final bytes = await readBounded(
        response.stream,
        maxBytes,
      ).timeout(timeout - timer.elapsed);
      return (status: response.statusCode, body: bytes);
    } on Exception {
      throw const IntegrationFailure(
        'The service response could not be received.',
      );
    }
  }

  Future<Map<String, Object?>> jsonRequest(
    String method,
    Uri uri, {
    Map<String, String>? form,
    Map<String, Object?>? json,
    String? token,
    bool slack = false,
    bool Function(int)? acceptStatus,
  }) async {
    final response = await request(
      method,
      uri,
      form: form,
      json: json,
      token: token,
    );
    if (acceptStatus?.call(response.status) ?? false) {
      return <String, Object?>{};
    }
    if (response.status < 200 || response.status >= 300) {
      throw IntegrationFailure('The service returned HTTP ${response.status}.');
    }
    final Map<String, Object?> result;
    try {
      result = jsonObject(jsonDecode(utf8.decode(response.body)));
    } on FormatException {
      throw const IntegrationFailure('The service returned invalid JSON.');
    }
    if (slack && result['ok'] != true) {
      // Expose a fixed set of actionable reasons, never arbitrary remote text.
      throw switch (result['error']) {
        'invalid_auth' ||
        'token_revoked' ||
        'token_expired' => const IntegrationFailure(
          'Slack authorization expired or was revoked. Reconnect Slack.',
        ),
        'missing_scope' => const IntegrationFailure(
          'Slack did not grant this permission. Check the Slack app and reconnect.',
        ),
        'not_in_channel' || 'channel_not_found' => const IntegrationFailure(
          'Slack could not access this channel. Check access for the connected account.',
        ),
        _ => const IntegrationFailure('Slack rejected the request.'),
      };
    }
    return result;
  }
}

Future<Uint8List> readBounded(Stream<List<int>> stream, int limit) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    if (bytes.length + chunk.length > limit) {
      throw const IntegrationFailure(
        'The integration response exceeds its size limit.',
      );
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

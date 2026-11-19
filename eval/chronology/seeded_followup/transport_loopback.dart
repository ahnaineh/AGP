import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;

const model = 'gpt-4.1-mini-2025-04-14';
typedef GuardFactory = http.Client Function(Directory, String, int);

const fixtureSecret = 'loopback-only-sentinel';
const frame = 'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n';
final responseBody = jsonEncode({
  'model': model,
  'service_tier': 'default',
  'status': 'completed',
  'usage': {'input_tokens': 12, 'output_tokens': 4},
  'output': [
    {
      'type': 'message',
      'role': 'assistant',
      'status': 'completed',
      'content': [
        {'type': 'output_text', 'text': 'fixture'},
      ],
    },
  ],
});

enum Case {
  connect,
  handshake,
  headers,
  peerBeforeHeaders,
  body,
  shortBody,
  invalidJson,
  untrusted,
  ok,
}

void require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

// Rewrite the origin in the fixture only. The registration and guard still
// see only their pinned HTTPS endpoint. The delegated SDK client handles TLS,
// hostname checking, HTTP framing and cancellation. No external route exists.
class LoopbackClient implements HttpClient {
  LoopbackClient(
    this.inner,
    this.target,
    this.scenario,
    this.mark,
    this.pendingConnect,
    this.context,
    this.certificatePem,
  );

  final HttpClient inner;
  final Uri target;
  final Case scenario;
  final void Function(String) mark;
  final Completer<Socket> pendingConnect;
  final SecurityContext context;
  final String certificatePem;

  @override
  set connectionTimeout(Duration? value) => inner.connectionTimeout = value;

  @override
  set findProxy(String Function(Uri)? value) {
    inner.findProxy = value;
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    require(
      url == Uri.parse('https://api.openai.com/v1/responses'),
      'fixture origin',
    );
    if (scenario == Case.connect) {
      // Simulate a pending connection task. A listening loopback socket cannot
      // deterministically withhold a TCP SYN-ACK from Dart user space.
      inner.connectionFactory = (_, _, _) async {
        mark('connect_task_pending');
        return ConnectionTask.fromSocket(pendingConnect.future, () {
          mark('connect_task_cancelled');
          if (!pendingConnect.isCompleted) {
            pendingConnect.completeError(
              const SocketException('fixture cancelled'),
            );
          }
        });
      };
    } else if (scenario == Case.peerBeforeHeaders) {
      // Tap the socket used by this same POST. Default trust and the fixture's
      // expected IP SAN are still checked before this future can complete.
      inner.connectionFactory = (_, _, _) async {
        final task = await SecureSocket.startConnect(
          target.host,
          target.port,
          context: context,
        );
        final observed = task.socket.then((socket) {
          if (socket.peerCertificate?.pem.trim() == certificatePem) {
            mark('socket_verified_fixture_certificate');
          }
          return socket;
        });
        return ConnectionTask.fromSocket(observed, task.cancel);
      };
    }
    final request = await inner.openUrl(method, target);
    mark('client_open_url_returned');
    // This runs on the client side only when the SDK has a usable connection.
    // Access the certificate on the response from this very request.
    unawaited(
      request.done.then<void>((response) {
        mark('client_headers');
        if (response.certificate != null) mark('client_peer_certificate');
      }, onError: (Object _) {}),
    );
    return request;
  }

  @override
  void close({bool force = false}) {
    mark('client_close_called');
    inner.close(force: force);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> exercise(
  String fixtures,
  Case scenario,
  GuardFactory? createGuard, {
  bool guardTimeout = false,
}) async {
  final work = Directory.systemTemp.createTempSync('agp-loopback-');
  final journalPath = '${work.path}/desktop.jsonl';
  final journal = RequestJournal.create(journalPath);
  final ai = Genkit(isDevEnv: false, promptDir: null);
  final guarded = createGuard != null;
  final guard = createGuard?.call(work, fixtureSecret, 27819960);
  final pendingConnect = Completer<Socket>();
  final clock = Stopwatch()..start();
  final events = <String, int>{};
  final fixtureReady = Completer<void>();
  final clientClosed = Completer<void>();
  void mark(String event) {
    events.putIfAbsent(event, () => clock.elapsedMicroseconds);
    if (event == 'client_close_called' && !clientClosed.isCompleted) {
      clientClosed.complete();
    }
  }

  void ready() {
    if (!fixtureReady.isCompleted) fixtureReady.complete();
  }

  final peers = <Socket>[];
  final serverContext = SecurityContext()
    ..useCertificateChain('$fixtures/cert.pem')
    ..usePrivateKey('$fixtures/key.pem');
  final clientContext = SecurityContext();
  if (scenario != Case.untrusted) {
    clientContext.setTrustedCertificates('$fixtures/cert.pem');
  }
  final certificatePem = File('$fixtures/cert.pem').readAsStringSync().trim();
  final tcpOnly = scenario == Case.handshake || scenario == Case.connect;
  Future<(Stream<Socket>, int, Future<void> Function())> bind() async {
    if (tcpOnly) {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      return (
        socket,
        socket.port,
        () async {
          await socket.close();
        },
      );
    }
    final socket = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      serverContext,
    );
    return (
      socket.cast<Socket>(),
      socket.port,
      () async {
        await socket.close();
      },
    );
  }

  final (server, port, closeServer) = await bind();
  final listener = server.listen((socket) {
    peers.add(socket);
    mark(tcpOnly ? 'server_accept_tcp' : 'server_accept_tls');
    final request = StringBuffer();
    var sent = false;
    socket.listen(
      (chunk) async {
        if (scenario == Case.handshake) {
          mark('server_received_tls_bytes');
          ready();
          return;
        }
        if (sent) return;
        request.write(ascii.decode(chunk));
        final wire = request.toString();
        final boundary = wire.indexOf('\r\n\r\n');
        if (boundary < 0) return;
        final length = int.parse(
          RegExp(
            r'content-length: (\d+)',
            caseSensitive: false,
          ).firstMatch(wire.substring(0, boundary))!.group(1)!,
        );
        if (wire.length - boundary - 4 < length) return;
        sent = true;
        mark('server_full_request');
        if (scenario == Case.headers || scenario == Case.peerBeforeHeaders) {
          ready();
          return;
        }
        final body = scenario == Case.invalidJson
            ? 'invalid-json'
            : responseBody;
        // shortBody sends a *complete JSON object* with usage, then terminates a
        // deliberately longer HTTP frame. It must still count as unknown usage.
        final trailing = (scenario == Case.body || scenario == Case.shortBody)
            ? 10
            : 0;
        socket.write(
          '$frame'
          'Content-Length: ${body.length + trailing}\r\nConnection: close\r\n\r\n$body',
        );
        await socket.flush();
        mark('server_flushed_response');
        if (scenario == Case.body) {
          ready();
        } else {
          await socket.close();
        }
      },
      onDone: () {
        mark('server_peer_closed');
        socket.destroy();
      },
      onError: (Object _) {
        mark('server_peer_error');
        socket.destroy();
      },
    );
  }, onError: (Object _) => mark('server_tls_error'));
  final cancellation = CancellationController();
  final previous = HttpOverrides.current;
  final registration = LiveModelRegistration(
    ai: ai,
    provider: LiveProvider.openai,
    journal: journal,
    modelName: model,
    credential: ProviderCredential(LiveProvider.openai, fixtureSecret),
    client: guard,
    limits: const ProviderLimits(timeout: Duration(seconds: 25)),
  );
  final stalls = [
    Case.connect,
    Case.handshake,
    Case.headers,
    Case.peerBeforeHeaders,
    Case.body,
  ].contains(scenario);
  Future<void>? cancelWhenReady;
  if (stalls && !guardTimeout) {
    cancelWhenReady = fixtureReady.future.then((_) async {
      // Give headers and the first chunk time to reach the client. Fixture
      // assertions below check the actual client milestones before interpreting.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      mark('cancel');
      cancellation.cancel();
    });
  }
  try {
    final result = await HttpOverrides.runZoned(
      () async {
        try {
          await registration.generate(
            ModelRequest(messages: []),
            cancel: cancellation.token,
          );
          return 'received';
        } on AgentFailure catch (error) {
          return error.code;
        }
      },
      createHttpClient: (_) {
        final inner = (previous ?? _DefaultOverrides()).createHttpClient(
          clientContext,
        )..findProxy = (_) => 'DIRECT';
        return LoopbackClient(
          inner,
          Uri.https('127.0.0.1:$port', '/v1/responses'),
          scenario,
          (event) {
            mark(event);
            if (event == 'connect_task_pending') ready();
          },
          pendingConnect,
          clientContext,
          certificatePem,
        );
      },
    );
    mark('registration_returned');
    await cancelWhenReady;
    // Detect whether the guarded wrapper unwound, with a bound on observation.
    await clientClosed.future.timeout(
      const Duration(milliseconds: 300),
      onTimeout: () {},
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final beforeRelease = Map.of(events);
    // Release the real handshake stall and anything the old guard still owns,
    // independent of what cancellation did. Inspect its terminal events later.
    for (final peer in peers) {
      peer.destroy();
    }
    if (scenario == Case.connect && !pendingConnect.isCompleted) {
      pendingConnect.completeError(const SocketException('fixture released'));
    }
    if (guarded) await clientClosed.future.timeout(const Duration(seconds: 2));
    final rows = File(journalPath)
        .readAsLinesSync()
        .map((row) => jsonDecode(row) as Map<String, dynamic>)
        .toList();
    final outerRows = guarded
        ? File('${work.path}/admission.jsonl')
              .readAsLinesSync()
              .map((row) => jsonDecode(row) as Map<String, dynamic>)
              .toList()
        : <Map<String, dynamic>>[];
    final ok = scenario == Case.ok;
    require(
      result ==
          (ok
              ? 'received'
              : stalls && !guardTimeout
              ? 'cancelled'
              : 'provider_protocol_or_transport'),
      'registration result',
    );
    require(
      rows.where((row) => row['event'] == 'admission').length == 1,
      'one admission',
    );
    require(
      rows.where((row) => row['event'] == 'usage_observed').length ==
          (ok ? 1 : 0),
      'observed usage only for complete valid fixture',
    );
    require(
      rows.last['charge'] == (ok ? 'reservation_retained' : 'reserved_unknown'),
      'reservation retained',
    );
    final diagnostics = rows.last['transport'] as Map<String, dynamic>;
    final expectedPhase = switch ((guarded, scenario)) {
      (_, Case.ok) || (false, Case.invalidJson) => 'response_body_complete',
      (false, Case.body || Case.shortBody) => 'reading_response_body',
      _ => 'awaiting_client_response',
    };
    final expectedError = switch ((guarded, scenario)) {
      (false, Case.untrusted) => 'tls_handshake',
      (false, Case.shortBody) => 'http_client',
      (false, Case.invalidJson) => 'response_protocol',
      (true, _) when guardTimeout || (!ok && !stalls) => 'client_error',
      _ => null,
    };
    require(diagnostics['phase'] == expectedPhase, 'observed response phase');
    require(diagnostics['error_kind'] == expectedError, 'sanitized error kind');
    if (!guarded && (scenario == Case.body || scenario == Case.shortBody)) {
      require(
        diagnostics['http_status'] == 200 &&
            diagnostics['body_bytes_received'] == responseBody.length &&
            !diagnostics.containsKey('body_complete_us'),
        'incomplete frame with body bytes observed',
      );
    }
    if (guarded) {
      require(
        outerRows.where((row) => row['event'] == 'admission').length == 1 &&
            outerRows.last['event'] ==
                (ok ? 'received' : 'response_unverified'),
        'guard accounting',
      );
    }
    if (scenario == Case.headers || scenario == Case.peerBeforeHeaders) {
      require(
        beforeRelease.containsKey('client_open_url_returned') &&
            !beforeRelease.containsKey('client_headers'),
        'headers stall',
      );
    }
    if (scenario == Case.peerBeforeHeaders) {
      require(
        beforeRelease.containsKey('socket_verified_fixture_certificate'),
        'verified certificate on the same socket before HTTP headers',
      );
    }
    if ([
      Case.body,
      Case.shortBody,
      Case.invalidJson,
      Case.ok,
    ].contains(scenario)) {
      require(
        beforeRelease.containsKey('client_peer_certificate'),
        'peer certificate available on the same request at headers',
      );
    }
    if ([Case.connect, Case.handshake, Case.untrusted].contains(scenario)) {
      require(
        !beforeRelease.containsKey('client_open_url_returned'),
        'no usable TLS request',
      );
    }
    stdout.writeln(
      jsonEncode({
        'transport': guarded ? 'historical_guard' : 'desktop_default',
        'case': scenario.name,
        if (guardTimeout) 'guard_connect_timeout': true,
        'events_before_fixture_released_us': beforeRelease,
        'desktop_outcome': rows.last,
        if (guarded) 'guard_outcome': outerRows.last,
      }),
    );
  } finally {
    for (final peer in peers) {
      peer.destroy();
    }
    await listener.cancel();
    await closeServer();
    guard?.close();
    journal.close();
    await ai.shutdown();
    work.deleteSync(recursive: true);
  }
}

class _DefaultOverrides extends HttpOverrides {}

Future<void> runLoopback(String fixtures, GuardFactory createGuard) async {
  for (final guard in [null, createGuard]) {
    for (final scenario in Case.values) {
      await exercise(
        fixtures,
        scenario,
        guard,
      ).timeout(const Duration(seconds: 20));
    }
  }
  // The guard owns pending connects and only unwinds once its actual timeout
  // fires. Keep its 15-second timeout intact while reproducing that difference.
  await exercise(
    fixtures,
    Case.connect,
    createGuard,
    guardTimeout: true,
  ).timeout(const Duration(seconds: 20));
  await exercise(
    fixtures,
    Case.handshake,
    createGuard,
    guardTimeout: true,
  ).timeout(const Duration(seconds: 20));
}

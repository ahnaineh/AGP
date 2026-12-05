import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mcp_dart/mcp_dart.dart' as mcp;
import 'package:path/path.dart' as p;

import 'desktop_provider_profiles.dart'
    show
        ProviderKeyring,
        ProviderKeyringException,
        isProviderKeySlot,
        newProviderKeySlot;

/// What the MCP tools read. [DesktopMeetingTools] answers from the open
/// workspace; tests may pass their own.
abstract interface class McpMeetingData {
  Future<Map<String, Object?>> listMeetings({
    DateTime? from,
    DateTime? before,
    String? query,
    int limit,
  });
  Future<Map<String, Object?>> search(
    String query, {
    int limit,
    String? meetingId,
  });
  Future<Map<String, Object?>> transcript(
    String meetingId, {
    int? fromMs,
    int? toMs,
    String? cursor,
    int maxChars,
  });
  Future<Map<String, Object?>> summary(String meetingId);
  Future<Map<String, Object?>> headsUp(String meetingId);
  Future<Map<String, Object?>> ask(String question, {String? meetingId});
}

/// A tool failure the caller can act on, sent back as an MCP tool error.
class McpToolFailure implements Exception {
  const McpToolFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

enum McpServerStatus { off, starting, running, error }

/// One request in the access log: which tool, when, and which app asked.
@immutable
class McpAccess {
  const McpAccess({
    required this.tool,
    required this.at,
    required this.client,
    this.ok = true,
  });

  /// The tool name, or `rejected` for a request without a valid token.
  final String tool;
  final DateTime at;
  final String client;
  final bool ok;

  Map<String, Object?> toJson() => {
    'tool': tool,
    'at': at.toUtc().toIso8601String(),
    'client': client,
    'ok': ok,
  };

  static McpAccess? fromJson(Object? json) => switch (json) {
    {
      'tool': final String tool,
      'at': final String at,
      'client': final String client,
    } =>
      McpAccess(
        tool: tool,
        at: DateTime.tryParse(at) ?? DateTime.fromMillisecondsSinceEpoch(0),
        client: client,
        ok: json['ok'] != false,
      ),
    _ => null,
  };
}

/// Apps whose `mcpServers` config Settings offers to copy.
enum McpClientApp {
  claudeDesktop('Claude Desktop'),
  claudeCode('Claude Code'),
  cursor('Cursor');

  const McpClientApp(this.label);
  final String label;
}

/// Duo as a local MCP server, so other apps (Claude Desktop, Claude Code,
/// Cursor, any MCP client) can read the user's meetings.
///
/// Off by default. When on, it listens with Streamable HTTP on 127.0.0.1
/// only, and every request must carry `Authorization: Bearer <token>`. The
/// token is random, made when the server is first turned on, and kept in the
/// system keyring. Every tool is read-only. The last [logSize] requests are
/// kept so the user can see what read their data.
class DesktopMcpServer extends ChangeNotifier {
  DesktopMcpServer(
    Directory workspace, {
    required this.data,
    this.keyring,
    this.host = '127.0.0.1',
  }) : _file = File(p.join(workspace.path, fileName));

  static const fileName = 'mcp-server.json';
  static const defaultPort = 47821;
  static const logSize = 20;
  static const path = '/mcp';

  final File _file;
  final McpMeetingData data;
  final ProviderKeyring? keyring;

  /// The address the server binds. Always a loopback address.
  final String host;

  bool _enabled = false;
  int _port = defaultPort;
  String? _slot;
  String? _token;
  final _log = <McpAccess>[];
  final _agents = <String, String>{};
  mcp.StreamableMcpServer? _server;
  Future<void> _change = Future.value();
  bool _closed = false;

  McpServerStatus status = McpServerStatus.off;

  /// Why the server is not running, when it failed to start.
  String? error;

  /// Why the token could not be remembered, when the keyring failed.
  String? notice;

  bool get enabled => _enabled;

  /// The port the user chose; 0 lets the system pick one (tests).
  int get port => _port;

  /// The port the server listens on while running.
  int? get boundPort => _server?.boundPort;

  Uri get url => Uri.parse('http://$host:${boundPort ?? _port}$path');

  /// Newest first.
  List<McpAccess> get log => List.unmodifiable(_log.reversed);

  /// Reads the saved setting and starts the server when it was left on.
  Future<void> load() async {
    try {
      if (await _file.exists()) {
        final saved = jsonDecode(await _file.readAsString()) as Map;
        _enabled = saved['enabled'] == true;
        _port = switch (saved['port']) {
          final int port when port >= 0 && port <= 65535 => port,
          _ => defaultPort,
        };
        _slot = switch (saved['slot']) {
          final String slot when isProviderKeySlot(slot) => slot,
          _ => null,
        };
        for (final row in saved['log'] as List? ?? const []) {
          if (McpAccess.fromJson(row) case final entry?) _log.add(entry);
        }
      }
    } on Object {
      notice = 'The saved MCP server setting could not be read.';
    }
    if (_enabled) await _serialized(_start);
    notifyListeners();
  }

  /// Turns the server on or off. Turning it on the first time makes a token.
  Future<void> setEnabled(bool value) => _serialized(() async {
    if (_closed) return;
    _enabled = value;
    await _persist();
    if (value) {
      await _start();
    } else {
      await _stop();
    }
  });

  /// Changes the port, restarting the server when it is on.
  Future<void> setPort(int value) => _serialized(() async {
    if (_closed || value < 1 || value > 65535) return;
    _port = value;
    await _persist();
    if (_enabled) {
      await _stop();
      await _start();
    }
  });

  /// The bearer token, made on first use.
  Future<String> token() async {
    if (_token case final token?) return token;
    if (_slot case final slot? when keyring != null) {
      try {
        return _token = await keyring!.read(slot);
      } on ProviderKeyringException {
        // A missing or locked item gets a fresh token below.
      }
    }
    return _newToken();
  }

  /// Replaces the token. Apps using the old one stop working.
  Future<void> regenerateToken() => _serialized(() async {
    if (_closed) return;
    await _newToken();
    notifyListeners();
  });

  Future<String> _newToken() async {
    final random = Random.secure();
    final token = base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    _token = token;
    final keyring = this.keyring;
    if (keyring != null) {
      final old = _slot;
      // The native keyrings accept only provider-style slots.
      final slot = _slot = newProviderKeySlot();
      try {
        await keyring.write(slot, token);
        notice = null;
      } on ProviderKeyringException {
        _slot = null;
        notice =
            'The system keyring is unavailable, so this token works only '
            'until Duo closes.';
      }
      await _persist();
      if (old != null) {
        try {
          await keyring.remove(old);
        } on ProviderKeyringException {
          // A leftover item no longer matches any saved setting.
        }
      }
    }
    return token;
  }

  /// A ready-to-paste `mcpServers` entry for [app], token included.
  Future<String> configSnippet(McpClientApp app) async {
    final token = await this.token();
    final entry = <String, Object?>{
      if (app == McpClientApp.claudeCode) 'type': 'http',
      'url': '$url',
      'headers': {'Authorization': 'Bearer $token'},
    };
    return const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {'duo': entry},
    });
  }

  Future<void> _serialized(Future<void> Function() body) {
    final next = _change.catchError((Object _) {}).then((_) => body());
    _change = next.catchError((Object _) {});
    return next.whenComplete(() {
      if (!_closed) notifyListeners();
    });
  }

  Future<void> _start() async {
    if (_server != null || _closed) return;
    status = McpServerStatus.starting;
    error = null;
    notifyListeners();
    // Made before listening, so no request finds the server without one.
    await token();
    final server = mcp.StreamableMcpServer(
      serverFactory: _session,
      host: host,
      port: _port,
      path: path,
      // Checks the current token, so Regenerate locks out the old one at
      // once, open sessions included.
      authenticator: (request) => _authorized(request as HttpRequest),
    );
    try {
      await server.start();
      _server = server;
      status = McpServerStatus.running;
    } on Object catch (e) {
      await server.stop().catchError((Object _) {});
      status = McpServerStatus.error;
      error = switch (e) {
        SocketException(:final osError?)
            when osError.errorCode == 98 ||
                osError.errorCode == 48 ||
                osError.errorCode == 10048 =>
          'Port $_port is in use by another app. Choose another port.',
        SocketException(:final message) => 'Could not listen: $message',
        _ => 'Could not start: $e',
      };
    }
  }

  Future<void> _stop() async {
    final server = _server;
    _server = null;
    status = McpServerStatus.off;
    error = null;
    await server?.stop().catchError((Object _) {});
  }

  bool _authorized(HttpRequest request) {
    final token = _token;
    final remote = request.connectionInfo?.remoteAddress;
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    final ok =
        remote != null &&
        remote.isLoopback &&
        token != null &&
        header != null &&
        header.startsWith('Bearer ') &&
        _sameSecret(header.substring(7).trim(), token);
    if (ok) {
      // Names the app in the log when its MCP handshake did not.
      final agent = request.headers.value(HttpHeaders.userAgentHeader)?.trim();
      if (agent != null && agent.isNotEmpty) {
        final session = request.headers.value('mcp-session-id') ?? '';
        if (_agents.length > 64) _agents.clear();
        _agents[session] = agent.length > 60 ? agent.substring(0, 60) : agent;
      }
    } else {
      _record(
        McpAccess(
          tool: 'rejected',
          at: DateTime.now(),
          client: remote == null || remote.isLoopback
              ? 'No valid token'
              : 'Not this computer (${remote.address})',
          ok: false,
        ),
      );
    }
    return ok;
  }

  static bool _sameSecret(String a, String b) {
    final x = utf8.encode(a), y = utf8.encode(b);
    var diff = x.length ^ y.length;
    for (var i = 0; i < y.length; i++) {
      diff |= (i < x.length ? x[i] : 0) ^ y[i];
    }
    return diff == 0;
  }

  void _record(McpAccess access) {
    if (_closed) return;
    _log.add(access);
    while (_log.length > logSize) {
      _log.removeAt(0);
    }
    unawaited(_persist().catchError((Object _) {}));
    notifyListeners();
  }

  Future<void> _saving = Future.value();

  Future<void> _persist() =>
      _saving = _saving.catchError((Object _) {}).then((_) => _write());

  Future<void> _write() async {
    if (_closed) return;
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({
        'version': 1,
        'enabled': _enabled,
        'port': _port,
        'slot': ?_slot,
        'log': [for (final entry in _log) entry.toJson()],
      }),
    );
    await tmp.rename(_file.path);
  }

  mcp.McpServer _session(String sessionId) {
    final server = mcp.McpServer(
      const mcp.Implementation(name: 'Duo', version: '0.1.0'),
      options: const mcp.McpServerOptions(
        instructions:
            'Duo is the user\'s meeting companion. These tools read their '
            'recorded meetings: list them, search what was said, read '
            'transcripts, summaries and Heads Up items, or ask Duo a '
            'question. Everything is read-only.',
      ),
    );
    String client(String? session) {
      final name = server.server.getClientVersion()?.name.trim();
      if (name != null && name.isNotEmpty) return name;
      return _agents[session] ?? _agents[''] ?? 'Unknown app';
    }

    void tool(
      String name, {
      required String title,
      required String description,
      required mcp.JsonObject input,
      required Future<Map<String, Object?>> Function(Map<String, dynamic>) run,
    }) {
      server.registerTool(
        name,
        title: title,
        description: description,
        inputSchema: input,
        annotations: mcp.ToolAnnotations(
          title: title,
          readOnlyHint: true,
          openWorldHint: false,
        ),
        callback: (args, extra) async {
          try {
            final result = await run(args);
            _record(
              McpAccess(
                tool: name,
                at: DateTime.now(),
                client: client(extra.sessionId),
              ),
            );
            return mcp.CallToolResult.fromStructuredContent(result);
          } on Object catch (e) {
            _record(
              McpAccess(
                tool: name,
                at: DateTime.now(),
                client: client(extra.sessionId),
                ok: false,
              ),
            );
            final message = switch (e) {
              McpToolFailure(:final message) => message,
              ArgumentError(:final message) => '$message',
              _ => 'Duo could not finish this request.',
            };
            return mcp.CallToolResult(
              content: [mcp.TextContent(text: message)],
              isError: true,
            );
          }
        },
      );
    }

    final meetingId = mcp.JsonSchema.string(
      description: 'A meeting id from list_meetings or search_meetings.',
    );
    tool(
      'list_meetings',
      title: 'List meetings',
      description:
          'The user\'s meetings, newest first: id, title, date, duration and '
          'speakers. Filter by a date range or words in the title or '
          'speaker names.',
      input: mcp.JsonSchema.object(
        properties: {
          'from': mcp.JsonSchema.string(
            description: 'Only meetings on or after this ISO 8601 date.',
          ),
          'before': mcp.JsonSchema.string(
            description: 'Only meetings before this ISO 8601 date.',
          ),
          'query': mcp.JsonSchema.string(
            description: 'Words to find in the title or speaker names.',
          ),
          'limit': mcp.JsonSchema.integer(
            description: 'At most this many meetings (1–200, default 50).',
          ),
        },
      ),
      run: (a) => data.listMeetings(
        from: _date(a['from'], 'from'),
        before: _date(a['before'], 'before'),
        query: _text(a['query']),
        limit: _int(a['limit'], 'limit', 50, 1, 200),
      ),
    );
    tool(
      'search_meetings',
      title: 'Search meetings',
      description:
          'Passages from meeting transcripts that match a query, best match '
          'first. Uses the same keyword and semantic search as Duo\'s '
          'assistant. Each passage has its meeting id, speaker, timestamp '
          'and text.',
      input: mcp.JsonSchema.object(
        properties: {
          'query': mcp.JsonSchema.string(description: 'What to look for.'),
          'limit': mcp.JsonSchema.integer(
            description: 'At most this many passages (1–50, default 10).',
          ),
          'meeting_id': mcp.JsonSchema.string(
            description: 'Search only this meeting.',
          ),
        },
        required: ['query'],
      ),
      run: (a) => data.search(
        _required(a, 'query'),
        limit: _int(a['limit'], 'limit', 10, 1, 50),
        meetingId: _text(a['meeting_id']),
      ),
    );
    tool(
      'get_transcript',
      title: 'Get transcript',
      description:
          'A meeting\'s transcript in order, a page at a time. Pass the '
          'returned next_cursor to read the next page. Optionally only a '
          'time range, in seconds from the start of the meeting.',
      input: mcp.JsonSchema.object(
        properties: {
          'meeting_id': meetingId,
          'from_seconds': mcp.JsonSchema.number(
            description: 'Start of the time range.',
          ),
          'to_seconds': mcp.JsonSchema.number(
            description: 'End of the time range.',
          ),
          'cursor': mcp.JsonSchema.string(
            description: 'next_cursor from the previous page.',
          ),
          'max_chars': mcp.JsonSchema.integer(
            description: 'Page size in characters (200–50000, default 20000).',
          ),
        },
        required: ['meeting_id'],
      ),
      run: (a) => data.transcript(
        _required(a, 'meeting_id'),
        fromMs: _seconds(a['from_seconds'], 'from_seconds'),
        toMs: _seconds(a['to_seconds'], 'to_seconds'),
        cursor: _text(a['cursor']),
        maxChars: _int(a['max_chars'], 'max_chars', 20000, 200, 50000),
      ),
    );
    tool(
      'get_summary',
      title: 'Get meeting summary',
      description:
          'The meeting account Duo wrote for a meeting, as Markdown, when '
          'one is available and still matches the transcript.',
      input: mcp.JsonSchema.object(
        properties: {'meeting_id': meetingId},
        required: ['meeting_id'],
      ),
      run: (a) => data.summary(_required(a, 'meeting_id')),
    );
    tool(
      'get_heads_up',
      title: 'Get Heads Up items',
      description:
          'Decisions, proposals, corrections, conflicts and actions Duo '
          'noticed during a meeting, with the quotes behind them.',
      input: mcp.JsonSchema.object(
        properties: {'meeting_id': meetingId},
        required: ['meeting_id'],
      ),
      run: (a) => data.headsUp(_required(a, 'meeting_id')),
    );
    tool(
      'ask',
      title: 'Ask Duo',
      description:
          'Ask Duo\'s assistant a question about the user\'s meetings. It '
          'searches and reads them, then answers with numbered citations. '
          'Uses the user\'s chosen AI model, costs like a chat message, and '
          'shows up in Duo\'s chat. Can take a minute.',
      input: mcp.JsonSchema.object(
        properties: {
          'question': mcp.JsonSchema.string(
            description: 'The question, up to 4,000 characters.',
          ),
          'meeting_id': mcp.JsonSchema.string(
            description: 'Focus the answer on this meeting.',
          ),
        },
        required: ['question'],
      ),
      run: (a) =>
          data.ask(_required(a, 'question'), meetingId: _text(a['meeting_id'])),
    );
    return server;
  }

  static String? _text(Object? value) => switch (value) {
    final String s when s.trim().isNotEmpty => s.trim(),
    _ => null,
  };

  static String _required(Map<String, dynamic> a, String key) =>
      _text(a[key]) ?? (throw McpToolFailure('$key is required.'));

  static int _int(Object? value, String key, int fallback, int min, int max) {
    if (value == null) return fallback;
    if (value is num && value == value.roundToDouble()) {
      final n = value.toInt();
      if (n >= min && n <= max) return n;
    }
    throw McpToolFailure('$key must be a whole number from $min to $max.');
  }

  static int? _seconds(Object? value, String key) {
    if (value == null) return null;
    if (value is num && value >= 0 && value.isFinite) {
      return (value * 1000).round();
    }
    throw McpToolFailure('$key must be a number of seconds, 0 or more.');
  }

  static DateTime? _date(Object? value, String key) {
    final text = _text(value);
    if (text == null) return null;
    return DateTime.tryParse(text) ??
        (throw McpToolFailure('$key must be an ISO 8601 date.'));
  }

  /// Stops the server. Called when Duo closes.
  Future<void> close() async {
    if (_closed) return;
    await _serialized(_stop);
    await _saving.catchError((Object _) {});
    _closed = true;
    dispose();
  }
}

/// Keyring slots holding the MCP server token, for a data reset.
Set<String> mcpServerSecretSlots(Directory workspace) {
  try {
    final file = File(p.join(workspace.path, DesktopMcpServer.fileName));
    if (!file.existsSync()) return const {};
    final decoded = jsonDecode(file.readAsStringSync()) as Map;
    return {
      if (decoded['slot'] case final String slot when isProviderKeySlot(slot))
        slot,
    };
  } on Object {
    return const {};
  }
}

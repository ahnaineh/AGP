import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:mcp_dart/mcp_dart.dart' as mcp;
import 'package:path/path.dart' as p;

import 'desktop_provider_profiles.dart'
    show ProviderKeyring, ProviderKeyringException;

/// One MCP server, as the user added it: the standard `mcpServers` entry
/// shape (Claude Desktop, Cursor). Secret values (env and headers) are not
/// kept here; they live in the system keyring.
@immutable
class McpServerConfig {
  const McpServerConfig({
    required this.name,
    this.command,
    this.args = const [],
    this.url,
    this.envKeys = const [],
    this.headerKeys = const [],
    this.enabled = true,
    this.slot,
  });

  final String name;
  final String? command;
  final List<String> args;
  final Uri? url;
  final List<String> envKeys, headerKeys;
  final bool enabled;

  /// Keyring slot holding the env and header values.
  final String? slot;

  bool get isStdio => command != null;

  /// What the Settings row shows: the command line or the URL.
  String get summary => isStdio ? [command!, ...args].join(' ') : '$url';

  McpServerConfig copyWith({bool? enabled, String? slot}) => McpServerConfig(
    name: name,
    command: command,
    args: args,
    url: url,
    envKeys: envKeys,
    headerKeys: headerKeys,
    enabled: enabled ?? this.enabled,
    slot: slot ?? this.slot,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'command': ?command,
    if (args.isNotEmpty) 'args': args,
    if (url != null) 'url': '$url',
    if (envKeys.isNotEmpty) 'env_keys': envKeys,
    if (headerKeys.isNotEmpty) 'header_keys': headerKeys,
    'enabled': enabled,
    'slot': ?slot,
  };

  static McpServerConfig fromJson(Map<String, Object?> json) => McpServerConfig(
    name: json['name']! as String,
    command: json['command'] as String?,
    args: [...(json['args'] as List? ?? const []).cast<String>()],
    url: switch (json['url']) {
      final String u => Uri.parse(u),
      _ => null,
    },
    envKeys: [...(json['env_keys'] as List? ?? const []).cast<String>()],
    headerKeys: [...(json['header_keys'] as List? ?? const []).cast<String>()],
    enabled: json['enabled'] != false,
    slot: json['slot'] as String?,
  );
}

/// A server parsed from pasted config, with its secret values.
typedef McpServerDraft = ({
  McpServerConfig config,
  Map<String, String> env,
  Map<String, String> headers,
});

class McpConfigException implements Exception {
  const McpConfigException(this.message);
  final String message;
  @override
  String toString() => message;
}

final _namePattern = RegExp(r'^[A-Za-z0-9_-]{1,32}$');

/// Parses the standard config: `{"mcpServers": {"name": {...}}}`, where an
/// entry has `command`, `args` and `env` (stdio) or `url` and `headers`
/// (streamable HTTP). A bare `{"name": {...}}` map is accepted too.
List<McpServerDraft> parseMcpServers(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    throw const McpConfigException('That is not valid JSON.');
  }
  final servers = switch (decoded) {
    {'mcpServers': final Map<String, Object?> s} => s,
    final Map<String, Object?> s when s.values.every((v) => v is Map) => s,
    _ => throw const McpConfigException(
      'Paste a config like {"mcpServers": {"name": {"command": "…"}}}.',
    ),
  };
  if (servers.isEmpty) {
    throw const McpConfigException('The config lists no servers.');
  }
  Map<String, String> strings(Object? value, String what, String name) =>
      switch (value) {
        null => const {},
        final Map<String, Object?> m => {
          for (final e in m.entries) e.key: '${e.value}',
        },
        _ => throw McpConfigException('$what of "$name" must be an object.'),
      };
  return [
    for (final MapEntry(key: name, :value) in servers.entries)
      () {
        if (!_namePattern.hasMatch(name)) {
          throw McpConfigException(
            'Server name "$name" must be 1–32 letters, digits, - or _.',
          );
        }
        final entry = switch (value) {
          final Map<String, Object?> m => m,
          _ => throw McpConfigException(
            'Server "$name" must be an object with a "command" or a "url".',
          ),
        };
        final command = entry['command'];
        final url = entry['url'] ?? entry['serverUrl'];
        if (command is String && command.trim().isNotEmpty) {
          final args = entry['args'] ?? const <Object?>[];
          if (args is! List) {
            throw McpConfigException('args of "$name" must be a list.');
          }
          final env = strings(entry['env'], 'env', name);
          return (
            config: McpServerConfig(
              name: name,
              command: command.trim(),
              args: [for (final a in args) '$a'],
              envKeys: env.keys.toList(),
            ),
            env: env,
            headers: const <String, String>{},
          );
        }
        final uri = url is String ? Uri.tryParse(url.trim()) : null;
        if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
          final headers = strings(entry['headers'], 'headers', name);
          return (
            config: McpServerConfig(
              name: name,
              url: uri,
              headerKeys: headers.keys.toList(),
            ),
            env: const <String, String>{},
            headers: headers,
          );
        }
        throw McpConfigException(
          'Server "$name" needs a "command" (stdio) or an http(s) "url".',
        );
      }(),
  ];
}

/// Keyring slots holding MCP server secrets, for a data reset.
Set<String> mcpSecretSlots(Directory workspace) {
  try {
    final file = File(p.join(workspace.path, DesktopMcp.fileName));
    if (!file.existsSync()) return const {};
    final decoded = jsonDecode(file.readAsStringSync()) as Map;
    return {
      for (final row in decoded['servers'] as List)
        if ((row as Map)['slot'] case final String slot) slot,
    };
  } on Object {
    return const {};
  }
}

/// One tool a server offers.
@immutable
class McpToolInfo {
  const McpToolInfo({
    required this.name,
    this.description = '',
    this.inputSchema = const {'type': 'object'},
    this.readOnly = false,
  });
  final String name, description;
  final Map<String, Object?> inputSchema;

  /// The server marked it `annotations.readOnlyHint`: no approval needed.
  final bool readOnly;
}

/// A live connection to one server. [close] stops a stdio server's process.
abstract interface class McpConnection {
  Future<List<McpToolInfo>> listTools();

  /// The tool's JSON or text output. Throws [HostToolException] when the tool
  /// reports an error.
  Future<Object?> callTool(String name, Map<String, dynamic> arguments);
  Future<void> close();
}

typedef McpConnector = Future<McpConnection> Function(
  McpServerConfig config,
  Map<String, String> env,
  Map<String, String> headers,
);

enum McpStatus { off, connecting, connected, error }

class McpServerState {
  McpServerState(this.config);
  McpServerConfig config;
  McpStatus status = McpStatus.off;
  String? error;
  List<McpToolInfo> tools = const [];
  McpConnection? _connection;
  Future<void>? _starting;
}

/// The MCP servers the user added in Settings → Integrations.
///
/// The list and each server's on/off switch are kept in `mcp-servers.json`;
/// env and header values go to the system keyring. A server starts only
/// after the user added it, and [close] stops every server process.
class DesktopMcp extends ChangeNotifier {
  DesktopMcp(
    Directory workspace, {
    this.keyring,
    McpConnector? connector,
    this.startTimeout = const Duration(seconds: 30),
    this.callTimeout = const Duration(seconds: 60),
  }) : _file = File(p.join(workspace.path, fileName)),
       _connector = connector ?? connectMcpServer;

  static const fileName = 'mcp-servers.json';
  final File _file;
  final ProviderKeyring? keyring;
  final McpConnector _connector;

  /// How long a server may take to connect, and then to list its tools.
  final Duration startTimeout;

  /// How long a tool call may run before Duo stops waiting for it.
  final Duration callTimeout;
  final _servers = <String, McpServerState>{};

  /// Secrets kept for this run when the keyring could not store them.
  final _sessionSecrets = <String, Map<String, Map<String, String>>>{};
  bool _closed = false;

  /// Why secrets could not be remembered, when the keyring failed.
  String? notice;

  List<McpServerState> get servers => _servers.values.toList();

  /// Reads the saved servers and starts the enabled ones in the background.
  Future<void> load() async {
    try {
      if (await _file.exists()) {
        final decoded = jsonDecode(await _file.readAsString());
        for (final row in (decoded as Map)['servers'] as List) {
          final config = McpServerConfig.fromJson(
            Map<String, Object?>.from(row as Map),
          );
          _servers[config.name] = McpServerState(config);
        }
      }
    } on Object {
      notice = 'The saved MCP server list could not be read.';
    }
    for (final s in _servers.values) {
      if (s.config.enabled) unawaited(_start(s));
    }
    notifyListeners();
  }

  /// Adds (or replaces) the servers in a pasted `mcpServers` config and
  /// starts them. Returns the names added.
  Future<List<String>> addFromJson(String text) async {
    final drafts = parseMcpServers(text);
    final names = <String>[];
    for (final draft in drafts) {
      final name = draft.config.name;
      if (_servers[name] case final old?) {
        await _stop(old);
        // The replacement's secrets (or none) win over the old ones.
        _sessionSecrets.remove(name);
        if (old.config.slot case final slot?) {
          try {
            await keyring?.remove(slot);
          } on ProviderKeyringException {
            // A leftover keyring item holds no usable reference.
          }
        }
      }
      var config = draft.config;
      if (draft.env.isNotEmpty || draft.headers.isNotEmpty) {
        config = config.copyWith(
          slot: await _saveSecrets(name, draft.env, draft.headers),
        );
      }
      _servers[name] = McpServerState(config);
      names.add(name);
    }
    await _persist();
    notifyListeners();
    for (final name in names) {
      unawaited(_start(_servers[name]!));
    }
    return names;
  }

  Future<void> setEnabled(String name, bool enabled) async {
    final state = _servers[name];
    if (state == null || _closed) return;
    state.config = state.config.copyWith(enabled: enabled);
    await _persist();
    if (enabled) {
      unawaited(_start(state));
    } else {
      await _stop(state);
    }
    notifyListeners();
  }

  Future<void> reconnect(String name) async {
    final state = _servers[name];
    if (state == null || !state.config.enabled) return;
    await _stop(state);
    await _start(state);
  }

  Future<void> remove(String name) async {
    final state = _servers.remove(name);
    if (state == null) return;
    await _stop(state);
    await _persist();
    if (state.config.slot case final slot?) {
      try {
        await keyring?.remove(slot);
      } on ProviderKeyringException {
        // A leftover keyring item holds no usable reference.
      }
    }
    _sessionSecrets.remove(name);
    notifyListeners();
  }

  Future<String?> _saveSecrets(
    String name,
    Map<String, String> env,
    Map<String, String> headers,
  ) async {
    final secret = {'env': env, 'headers': headers};
    final keyring = this.keyring;
    if (keyring != null) {
      final slot = _newSlot();
      try {
        await keyring.write(slot, jsonEncode(secret));
        return slot;
      } on ProviderKeyringException {
        notice =
            'The system keyring is unavailable, so the secrets of "$name" '
            'work only until Duo closes.';
      }
    }
    _sessionSecrets[name] = secret;
    return null;
  }

  Future<({Map<String, String> env, Map<String, String> headers})> _secrets(
    McpServerConfig config,
  ) async {
    Map<String, String> read(Map<String, Object?>? m) => {
      for (final e in (m ?? const {}).entries) e.key: '${e.value}',
    };
    if (_sessionSecrets[config.name] case final s?) {
      return (env: s['env']!, headers: s['headers']!);
    }
    if (config.slot case final slot?) {
      final raw = await keyring!.read(slot);
      final decoded = Map<String, Object?>.from(jsonDecode(raw) as Map);
      return (
        env: read(decoded['env'] as Map<String, Object?>?),
        headers: read(decoded['headers'] as Map<String, Object?>?),
      );
    }
    if (config.envKeys.isNotEmpty || config.headerKeys.isNotEmpty) {
      throw const McpConfigException(
        'Its secrets were not remembered. Paste its config again.',
      );
    }
    return (env: const <String, String>{}, headers: const <String, String>{});
  }

  static String _newSlot() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> _saving = Future.value();

  // Saves run one at a time, and each one snapshots the servers when it
  // starts, so two quick toggles can't interleave on the temp file or let an
  // older snapshot land last.
  Future<void> _persist() =>
      _saving = _saving.catchError((Object _) {}).then((_) => _write());

  Future<void> _write() async {
    if (_closed) return;
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({
        'version': 1,
        'servers': [for (final s in _servers.values) s.config.toJson()],
      }),
    );
    await tmp.rename(_file.path);
  }

  Future<void> _start(McpServerState state) =>
      state._starting ??= _connect(state).whenComplete(() {
        state._starting = null;
      });

  Future<void> _connect(McpServerState state) async {
    if (_closed) return;
    state
      ..status = McpStatus.connecting
      ..error = null;
    notifyListeners();
    McpConnection? connection;
    try {
      final secrets = await _secrets(state.config);
      final pending = _connector(state.config, secrets.env, secrets.headers);
      try {
        connection = await pending.timeout(startTimeout);
      } on TimeoutException {
        // A connection that arrives after the timeout is closed at once, so
        // a slow stdio server never outlives its workspace.
        unawaited(
          pending.then(
            (late) => late.close().catchError((Object _) {}),
            onError: (Object _) {},
          ),
        );
        rethrow;
      }
      final tools = await connection.listTools().timeout(startTimeout);
      if (_closed ||
          !identical(_servers[state.config.name], state) ||
          !state.config.enabled) {
        await connection.close();
        return;
      }
      state
        .._connection = connection
        ..tools = tools
        ..status = McpStatus.connected;
    } on Object catch (error) {
      await connection?.close().catchError((Object _) {});
      state
        ..status = McpStatus.error
        ..tools = const []
        ..error = switch (error) {
          TimeoutException() =>
            'The server did not answer within '
                '${startTimeout.inSeconds} seconds.',
          ProcessException(:final message) =>
            'Could not start the command: $message',
          _ => '$error',
        };
    }
    if (!_closed) notifyListeners();
  }

  Future<void> _stop(McpServerState state) async {
    await state._starting?.catchError((Object _) {});
    final connection = state._connection;
    state
      .._connection = null
      ..tools = const []
      ..status = McpStatus.off;
    await connection?.close().catchError((Object _) {});
  }

  /// Agent tools for the connected, enabled servers, named
  /// `mcp__<server>__<tool>`. Tools not marked read-only go through the
  /// agent-action approval.
  List<HostTool> agentTools() {
    final tools = [
      for (final s in _servers.values)
        if (s.config.enabled && s.status == McpStatus.connected)
          for (final tool in s.tools) (s, tool),
    ];
    final names = agentToolNames([
      for (final (s, tool) in tools) (s.config.name, tool.name),
    ]);
    return [
      for (final (i, (s, tool)) in tools.indexed)
        if (names[i] case final name?) _hostTool(s, tool, name),
    ];
  }

  /// One distinct agent-facing name per (server, tool), at most 64
  /// characters: `mcp__<server>__<tool>` with other characters as `_`. When
  /// that is too long, or two pairs would share it (`a.b` and `a_b`, or
  /// server `a` tool `b__c` and server `a__b` tool `c`), it ends in a hash of
  /// the exact pair instead. Null marks a repeated pair, offered once.
  static List<String?> agentToolNames(List<(String, String)> pairs) {
    String plain(String server, String tool) =>
        'mcp__${server}__$tool'.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final counts = <String, int>{};
    for (final (server, tool) in pairs.toSet()) {
      counts.update(plain(server, tool), (n) => n + 1, ifAbsent: () => 1);
    }
    final used = <String>{};
    return [
      for (final (server, tool) in pairs)
        () {
          var name = plain(server, tool);
          if (name.length > 64 || counts[name]! > 1) {
            final hash = sha256
                .convert(utf8.encode('$server\u0000$tool'))
                .toString()
                .substring(0, 10);
            name = '${name.length > 53 ? name.substring(0, 53) : name}_$hash';
          }
          return used.add(name) ? name : null;
        }(),
    ];
  }

  HostTool _hostTool(McpServerState state, McpToolInfo tool, String name) {
    final server = state.config.name;
    return HostTool(
      name: name,
      description: [
        'Plugin tool "${tool.name}" from the MCP server "$server".',
        if (tool.description.trim().isNotEmpty)
          tool.description.trim().length > 600
              ? '${tool.description.trim().substring(0, 600)}…'
              : tool.description.trim(),
      ].join(' '),
      inputSchema: tool.inputSchema,
      mutatesHostState: !tool.readOnly,
      describeAction: tool.readOnly
          ? null
          : (input) => AgentAction(
              tool: name,
              title: 'Run "${tool.name}" on $server',
              details: [
                ('Plugin', server),
                ('Tool', tool.name),
                if (input.isNotEmpty)
                  ('Input', const JsonEncoder.withIndent('  ').convert(input)),
              ],
            ),
      call: (input) async {
        final connection = state._connection;
        if (connection == null || _closed) {
          throw HostToolException(
            'mcp_unavailable',
            'The MCP server "$server" is not connected.',
          );
        }
        final Object? result;
        try {
          result = await connection
              .callTool(tool.name, input)
              .timeout(callTimeout);
        } on TimeoutException {
          final waited =
              '"${tool.name}" did not finish within '
              '${callTimeout.inSeconds} seconds';
          if (tool.readOnly) {
            throw HostToolException('mcp_timeout', '$waited.');
          }
          // The server may still finish the write, so it is not a failure:
          // retrying could do it twice.
          return UncertainActionResult({
            'status': 'uncertain',
            'message':
                '$waited. It may still have happened. Ask the user to check '
                'before trying again.',
          }, '$waited. Check before trying again.');
        }
        return {
          'result': result is String && result.length > 6000
              ? '${result.substring(0, 6000)}…'
              : result,
        };
      },
    );
  }

  /// Stops every server; stdio server processes are ended.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await Future.wait([
      for (final s in _servers.values)
        () async {
          await s._starting?.catchError((Object _) {});
          await s._connection?.close().catchError((Object _) {});
          s._connection = null;
        }(),
    ]);
    dispose();
  }
}

/// Connects with `package:mcp_dart`: stdio servers run as child processes,
/// `url` servers use streamable HTTP.
Future<McpConnection> connectMcpServer(
  McpServerConfig config,
  Map<String, String> env,
  Map<String, String> headers,
) async {
  final mcp.Transport transport;
  if (config.command case final command?) {
    var executable = command;
    var args = config.args;
    // npx, uvx and friends are .cmd scripts on Windows.
    if (Platform.isWindows && !command.toLowerCase().endsWith('.exe')) {
      args = ['/c', command, ...args];
      executable = 'cmd.exe';
    }
    final stdio = mcp.StdioClientTransport(
      mcp.StdioServerParameters(
        command: executable,
        args: args,
        environment: env.isEmpty ? null : env,
        stderrMode: ProcessStartMode.normal,
        restartOnUnexpectedExit: false,
      ),
    );
    transport = stdio;
  } else {
    transport = mcp.StreamableHttpClientTransport(
      config.url!,
      opts: mcp.StreamableHttpClientTransportOptions(
        requestInit: {'headers': headers},
      ),
    );
  }
  final client = mcp.McpClient(
    const mcp.Implementation(name: 'Duo', version: '0.1.0'),
  );
  try {
    await client.connect(transport);
  } on Object catch (error) {
    await transport.close().catchError((Object _) {});
    if (error is ProcessException) rethrow;
    throw McpConfigException('Could not connect: $error');
  }
  return _McpDartConnection(client, transport);
}

class _McpDartConnection implements McpConnection {
  _McpDartConnection(this._client, this._transport);
  final mcp.McpClient _client;
  final mcp.Transport _transport;

  @override
  Future<List<McpToolInfo>> listTools() async {
    final tools = <McpToolInfo>[];
    String? cursor;
    do {
      final page = await _client.listTools(
        params: cursor == null ? null : mcp.ListToolsRequest(cursor: cursor),
      );
      for (final t in page.tools) {
        tools.add(
          McpToolInfo(
            name: t.name,
            description: t.description ?? t.title ?? '',
            inputSchema: Map<String, Object?>.from(t.inputSchema.toJson()),
            readOnly: t.annotations?.readOnlyHint ?? false,
          ),
        );
      }
      cursor = page.nextCursor;
    } while (cursor != null && tools.length < 200);
    return tools;
  }

  @override
  Future<Object?> callTool(String name, Map<String, dynamic> arguments) async {
    final result = await _client.callTool(
      mcp.CallToolRequest(name: name, arguments: arguments),
    );
    final blocks = [
      for (final c in result.content)
        c is mcp.TextContent ? c.text : '[${c.runtimeType}]',
    ];
    if (result.isError) {
      final text = blocks.join('\n');
      throw HostToolException(
        'mcp_tool_error',
        text.isEmpty ? 'The tool failed.' : text,
      );
    }
    if (result.hasStructuredContent) {
      final structured = result.structuredContentJson?.toJson();
      // MCP servers can mirror structured data as JSON text for older
      // clients. Keep that data once so large pages retain room for turns.
      final text = blocks
          .where((block) => !_mirrorsStructuredContent(block, structured))
          .join('\n');
      return text.isEmpty
          ? structured
          : {'text': text, 'structuredContent': structured};
    }
    // Older servers return JSON in a text block. Keep its fields addressable
    // so transcript extracts can be shortened independently of page cursors.
    final text = blocks.join('\n');
    final start = text.trimLeft();
    if (start.startsWith('{') || start.startsWith('[')) {
      try {
        return jsonDecode(text);
      } on FormatException {
        // Ordinary text can start with a bracket as well.
      }
    }
    return text;
  }

  @override
  Future<void> close() async {
    await _client.close().catchError((Object _) {});
    await _transport.close().catchError((Object _) {});
  }
}

bool _mirrorsStructuredContent(String text, Object? structured) {
  final candidate = text.trim();
  if (!candidate.startsWith('{')) return false;
  try {
    return _sameJson(jsonDecode(candidate), structured);
  } on FormatException {
    return false;
  }
}

bool _sameJson(Object? left, Object? right) {
  if (left is Map && right is Map) {
    return left.length == right.length &&
        left.keys.every(
          (key) => right.containsKey(key) && _sameJson(left[key], right[key]),
        );
  }
  if (left is List && right is List) {
    return left.length == right.length &&
        left.indexed.every((entry) => _sameJson(entry.$2, right[entry.$1]));
  }
  return left == right;
}

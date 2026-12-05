part of 'live_provider.dart';

/// Where an OpenAI-compatible server runs, judged from its address alone.
/// Host names other than `localhost` count as [internet]: Duo never trusts
/// a name to resolve to a private address.
enum CompatibleServerKind { thisComputer, privateNetwork, internet }

CompatibleServerKind compatibleServerKind(Uri url) {
  final host = url.host.toLowerCase();
  if (host == 'localhost') return CompatibleServerKind.thisComputer;
  final address = InternetAddress.tryParse(host);
  if (address == null) return CompatibleServerKind.internet;
  var bytes = address.rawAddress;
  // An IPv4 address written as IPv6 (::ffff:a.b.c.d).
  if (bytes.length == 16 &&
      bytes.take(10).every((byte) => byte == 0) &&
      bytes[10] == 0xff &&
      bytes[11] == 0xff) {
    bytes = bytes.sublist(12);
  }
  if (bytes.length == 4) {
    final [a, b, _, _] = bytes;
    if (a == 127) return CompatibleServerKind.thisComputer;
    if (a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254)) {
      return CompatibleServerKind.privateNetwork;
    }
    return CompatibleServerKind.internet;
  }
  if (address.isLoopback) return CompatibleServerKind.thisComputer;
  // fc00::/7 unique local and fe80::/10 link-local addresses.
  if ((bytes[0] & 0xfe) == 0xfc ||
      (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80)) {
    return CompatibleServerKind.privateNetwork;
  }
  return CompatibleServerKind.internet;
}

/// Checks a server address typed by the user and returns its API base, such
/// as `http://127.0.0.1:1234/v1`. Plain http is allowed only for this
/// computer or a private network address; anything else must use https.
///
/// Throws [AgentFailure] `compatible_url_invalid` or
/// `compatible_url_https_required`.
Uri parseCompatibleServerUrl(String input) {
  var text = input.trim();
  if (text.isNotEmpty && !text.contains('://')) text = 'http://$text';
  final url = Uri.tryParse(text);
  if (url == null ||
      text.length > 512 ||
      text.codeUnits.any((c) => c <= 0x20 || c == 0x7F) ||
      (url.scheme != 'http' && url.scheme != 'https') ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      url.hasQuery ||
      url.hasFragment) {
    throw const AgentFailure('compatible_url_invalid');
  }
  if (url.scheme == 'http' &&
      compatibleServerKind(url) == CompatibleServerKind.internet) {
    throw const AgentFailure('compatible_url_https_required');
  }
  var path = url.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  // Accept a pasted endpoint and keep its API base.
  for (final endpoint in const ['/chat/completions', '/models']) {
    if (path.endsWith(endpoint)) {
      path = path.substring(0, path.length - endpoint.length);
    }
  }
  return url.replace(path: path);
}

/// Model IDs come from the server: LM Studio and vLLM use repository names,
/// llama.cpp may report a file path. Any printable ASCII without spaces.
bool _validCompatibleModel(String model) =>
    model.isNotEmpty &&
    model.length <= 256 &&
    model.codeUnits.every((c) => c > 0x20 && c < 0x7F);

String _compatibleEndpoint(ProviderCredential credential) =>
    credential._compatibleUrl('chat/completions').toString();

extension _CompatibleCredential on ProviderCredential {
  Uri _compatibleUrl(String endpoint) {
    final base = _compatibleBase;
    if (provider != LiveProvider.openaiCompatible || base == null) {
      throw const AgentFailure('provider_configuration');
    }
    return base.replace(path: '${base.path}/$endpoint');
  }

  CompatibleServerKind? get _serverKind => switch (_compatibleBase) {
    final base? => compatibleServerKind(base),
    null => null,
  };

  bool get _onThisComputer => _serverKind == CompatibleServerKind.thisComputer;

  /// A server on this computer or a private network: no per-request bill,
  /// and no system proxy between Duo and the server.
  bool get _selfHosted =>
      _serverKind == CompatibleServerKind.thisComputer ||
      _serverKind == CompatibleServerKind.privateNetwork;

  bool get _directRoute => _selfHosted;

  /// The key goes only to this credential's own server.
  void _authorizeCompatible(http.BaseRequest request) {
    final base = _compatibleBase;
    if (provider != LiveProvider.openaiCompatible ||
        base == null ||
        request.url.origin != base.origin ||
        !request.url.path.startsWith('${base.path}/')) {
      throw const AgentFailure('provider_configuration');
    }
    if (_value.isNotEmpty) request.headers['authorization'] = 'Bearer $_value';
    request.followRedirects = false;
  }

  Future<(int, List<int>)> _sendCompatible(
    http.BaseRequest request,
    http.Client? transport,
    Duration timeout,
  ) async {
    final client =
        transport ??
        (_directRoute
            ? IOClient(HttpClient()..findProxy = (_) => 'DIRECT')
            : http.Client());
    try {
      return await () async {
        final response = await client.send(request);
        final bytes = <int>[];
        await for (final chunk in response.stream) {
          bytes.addAll(chunk);
          if (bytes.length > 2 * 1024 * 1024) {
            throw const AgentFailure('provider_protocol');
          }
        }
        return (response.statusCode, bytes);
      }().timeout(timeout);
    } finally {
      if (transport == null) client.close();
    }
  }
}

/// Lists the models an OpenAI-compatible server offers (`GET /models`).
Future<List<String>> listCompatibleModels(
  ProviderCredential credential, {
  http.Client? client,
}) async {
  final request = http.Request('GET', credential._compatibleUrl('models'));
  credential._authorizeCompatible(request);
  final (status, bytes) = await credential._sendCompatible(
    request,
    client,
    const Duration(seconds: 10),
  );
  if (status == 401 || status == 403) {
    throw const AgentFailure('provider_auth');
  }
  if (status != 200) throw const AgentFailure('provider_http');
  final data = jsonDecode(utf8.decode(bytes));
  final rows = switch (data) {
    {'data': final List<dynamic> rows} => rows,
    {'models': final List<dynamic> rows} => rows,
    final List<dynamic> rows => rows,
    _ => throw const AgentFailure('provider_protocol'),
  };
  return {
    for (final row in rows)
      if (row case {'id': final String id} when _validCompatibleModel(id)) id,
  }.toList()..sort();
}

/// What one tool-calling check found.
enum CompatibleToolCheck {
  /// The model called the test tool, so it can run Duo's chat agent.
  supported,

  /// The model or server answered without calling tools.
  textOnly,

  /// The server does not know this model, or the address lacks its API path.
  modelMissing,
  unauthorized,
  unreachable,
  failed,
}

/// Asks [model] to call one test tool. Duo's chat agent searches meetings
/// through tools, so a model that cannot call them is kept for text work.
Future<CompatibleToolCheck> checkCompatibleToolCalling(
  ProviderCredential credential,
  String model, {
  http.Client? client,
  BeginProviderUsage? beginUsage,
  Duration timeout = const Duration(seconds: 90),
}) async {
  if (!_validCompatibleModel(model)) {
    throw const AgentFailure('provider_configuration');
  }
  final request =
      http.Request('POST', credential._compatibleUrl('chat/completions'))
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode({
          'model': model,
          'max_tokens': 512,
          'temperature': 0,
          'stream': false,
          'messages': [
            {
              'role': 'system',
              'content':
                  'You are testing tool use. Answer only by calling the duo_ready tool.',
            },
            {'role': 'user', 'content': 'Call duo_ready with ok set to true.'},
          ],
          'tools': [
            {
              'type': 'function',
              'function': {
                'name': 'duo_ready',
                'description': 'Reports that the assistant can call tools.',
                'parameters': {
                  'type': 'object',
                  'properties': {
                    'ok': {'type': 'boolean'},
                  },
                  'required': ['ok'],
                },
              },
            },
          ],
        });
  credential._authorizeCompatible(request);
  final complete = beginUsage?.call(
    LiveProvider.openaiCompatible,
    model,
    UsageFeature.chat,
  );
  var usage = const ProviderUsage();
  var received = false;
  try {
    final (status, bytes) = await credential._sendCompatible(
      request,
      client,
      timeout,
    );
    final text = utf8.decode(bytes, allowMalformed: true);
    Object? data;
    try {
      data = jsonDecode(text);
    } on FormatException {
      data = null;
    }
    if (data is Map<String, dynamic>) {
      usage = ProviderUsage.fromResponse(LiveProvider.openaiCompatible, data);
    }
    if (status == 401 || status == 403) return CompatibleToolCheck.unauthorized;
    if (status == 404) return CompatibleToolCheck.modelMissing;
    if (status != 200) {
      final lower = text.toLowerCase();
      return const [400, 422, 500, 501].contains(status) &&
              const ['tool', 'function', 'jinja'].any(lower.contains)
          ? CompatibleToolCheck.textOnly
          : CompatibleToolCheck.failed;
    }
    received = true;
    final calls = switch (data) {
      {
        'choices': [
          {'message': {'tool_calls': final List<dynamic> calls}},
          ...,
        ],
      } =>
        calls,
      _ => const <dynamic>[],
    };
    return calls.isNotEmpty
        ? CompatibleToolCheck.supported
        : CompatibleToolCheck.textOnly;
  } on AgentFailure {
    return CompatibleToolCheck.failed;
  } on TimeoutException {
    return CompatibleToolCheck.unreachable;
  } on SocketException {
    return CompatibleToolCheck.unreachable;
  } on http.ClientException {
    return CompatibleToolCheck.unreachable;
  } finally {
    if (credential._selfHosted) usage = usage._selfHosted();
    complete?.call(received, usage);
  }
}

class _StreamedCall {
  String? id, name;
  final arguments = StringBuffer();
  Map<dynamic, dynamic>? argumentObject;
}

/// Joins a chat completions event stream into one completion. Servers that
/// ignore `stream: true` answer with plain JSON, which passes through.
Object? _compatibleJson(http.Response response) {
  final text = utf8.decode(response.bodyBytes);
  final type = response.headers['content-type'] ?? '';
  if (!type.contains('text/event-stream') &&
      !text.trimLeft().startsWith('data:')) {
    return jsonDecode(text);
  }
  String? id, model, finish, role;
  Object? usage, error;
  final content = StringBuffer();
  var hasContent = false, done = false, chunks = 0;
  final calls = <_StreamedCall>[];
  final data = <String>[];

  void dispatch() {
    if (data.isEmpty) return;
    final payload = data.join('\n');
    data.clear();
    if (payload.trim() == '[DONE]') {
      done = true;
      return;
    }
    final chunk = jsonDecode(payload);
    if (chunk is! Map) throw const FormatException();
    chunks++;
    if (chunk['error'] != null) {
      error ??= chunk['error'];
      return;
    }
    if (chunk['id'] case final String value) id ??= value;
    if (chunk['model'] case final String value) model ??= value;
    if (chunk['usage'] case final Map<dynamic, dynamic> value) usage = value;
    for (final choice in chunk['choices'] as List? ?? const []) {
      if (choice is! Map || (choice['index'] ?? 0) != 0) continue;
      if (choice['finish_reason'] case final String reason) finish = reason;
      final delta = choice['delta'] ?? choice['message'];
      if (delta is! Map) continue;
      if (delta['role'] case final String value) role ??= value;
      if (delta['content'] case final String value) {
        content.write(value);
        hasContent = true;
      }
      for (final call in delta['tool_calls'] as List? ?? const []) {
        if (call is! Map) throw const FormatException();
        final index = switch (call['index']) {
          final int index when index >= 0 && index < 64 => index,
          _ when call['id'] is String || calls.isEmpty => calls.length,
          _ => calls.length - 1,
        };
        while (calls.length <= index) {
          calls.add(_StreamedCall());
        }
        final slot = calls[index];
        if (call['id'] case final String value when value.isNotEmpty) {
          slot.id ??= value;
        }
        final function = call['function'];
        if (function is! Map) continue;
        if (function['name'] case final String value when value.isNotEmpty) {
          slot.name ??= value;
        }
        switch (function['arguments']) {
          case final String value:
            slot.arguments.write(value);
          case final Map<dynamic, dynamic> value:
            slot.argumentObject = value;
        }
      }
    }
  }

  for (final line in const LineSplitter().convert(text)) {
    if (line.isEmpty) {
      dispatch();
    } else if (line.startsWith('data:')) {
      final value = line.substring(5);
      data.add(value.startsWith(' ') ? value.substring(1) : value);
    }
    // Comments (`:`) and other event fields carry nothing Duo needs.
  }
  dispatch();
  if (error != null) return {'error': error};
  // A stream cut off before it finished is not an answer.
  if (chunks == 0 || (finish == null && !done)) {
    throw const FormatException();
  }
  return {
    'id': ?id,
    'model': ?model,
    'choices': [
      {
        'index': 0,
        'finish_reason': finish,
        'message': {
          'role': role ?? 'assistant',
          'content': hasContent ? content.toString() : null,
          if (calls.isNotEmpty)
            'tool_calls': [
              for (final call in calls)
                {
                  'id': ?call.id,
                  'type': 'function',
                  'function': {
                    'name': call.name,
                    'arguments':
                        call.argumentObject ?? call.arguments.toString(),
                  },
                },
            ],
        },
      },
    ],
    'usage': ?usage,
  };
}

final _leadingThought = RegExp(r'^\s*<think>[\s\S]*?</think>\s*');

extension on LiveModelRegistration {
  Map<String, Object?> _compatibleBody(ModelRequest request) => {
    ..._chatBody(request),
    'stream': true,
    'stream_options': {'include_usage': true},
  };

  /// Local servers differ in small ways: some omit the role, the call ID or
  /// the finish reason, or send arguments as an object. The served model
  /// name may also differ from the requested one.
  ModelResponse _compatibleResponse(Map<String, dynamic> data) {
    if (data['error'] != null) throw const AgentFailure('provider_status');
    final choice = switch (data['choices']) {
      [final Map<dynamic, dynamic> first, ...] => first,
      _ => throw const AgentFailure('provider_status'),
    };
    final message = choice['message'];
    if (message is! Map ||
        (message['role'] != null && message['role'] != 'assistant') ||
        message['refusal'] is String) {
      throw const AgentFailure('provider_status');
    }
    final finish = switch (choice['finish_reason']) {
      null ||
      'stop' ||
      'tool_calls' ||
      'function_call' ||
      'eos' => FinishReason.stop,
      'length' => FinishReason.length,
      _ => throw const AgentFailure('provider_status'),
    };
    final text = switch (message['content']) {
      null => '',
      final String value => value,
      final List<dynamic> parts => [
        for (final part in parts)
          if (part case {'type': 'text', 'text': final String value}) value,
      ].join(),
      _ => throw const AgentFailure('provider_unsupported_part'),
    }.replaceFirst(_leadingThought, '');
    final calls = <Map<String, Object?>>[];
    final parts = <Part>[if (text.isNotEmpty) TextPart(text: text)];
    for (final call in message['tool_calls'] as List? ?? const []) {
      if (call is! Map || (call['type'] ?? 'function') != 'function') {
        throw const AgentFailure('provider_unsupported_part');
      }
      final function = call['function'];
      final name = function is Map ? function['name'] : null;
      if (name is! String || name.isEmpty) {
        throw const AgentFailure('provider_unsupported_part');
      }
      final raw = (function as Map)['arguments'];
      // Arguments that are not a JSON object stay the original string: the
      // tool loop answers invalid_arguments and the model can try again.
      final Object input = switch (raw) {
        null => const <String, dynamic>{},
        final String value when value.trim().isEmpty =>
          const <String, dynamic>{},
        final String value => switch (_toolArguments(value)) {
          final Map<dynamic, dynamic> object => Map<String, dynamic>.from(
            object,
          ),
          _ => value,
        },
        final Map<dynamic, dynamic> value => Map<String, dynamic>.from(value),
        _ => throw const AgentFailure('provider_unsupported_part'),
      };
      final id = switch (call['id']) {
        final String value when value.isNotEmpty => value,
        _ => 'call_${rCounter++}',
      };
      calls.add({
        'id': id,
        'type': 'function',
        'function': {
          'name': name,
          'arguments': input is String ? input : jsonEncode(input),
        },
      });
      parts.add(_toolCall(id, name, input, encoded: true));
    }
    return ModelResponse(
      finishReason: finish,
      message: Message(
        role: Role.model,
        content: parts,
        metadata: _metadata([
          {
            'role': 'assistant',
            'content': calls.isNotEmpty && text.isEmpty ? null : text,
            if (calls.isNotEmpty) 'tool_calls': calls,
          },
        ]),
      ),
      usage: _compatibleUsage(data),
    );
  }

  /// Usage is optional, and partial usage is kept.
  GenerationUsage? _compatibleUsage(Map<String, dynamic> data) {
    final raw = data['usage'];
    if (raw is! Map) return null;
    int? count(Object? value) => value is int && value >= 0 ? value : null;
    final input = count(raw['prompt_tokens']);
    final output = count(raw['completion_tokens']);
    final total = count(raw['total_tokens']);
    if (input == null && output == null && total == null) return null;
    return GenerationUsage(
      inputTokens: input,
      outputTokens: output,
      totalTokens: total,
    );
  }
}

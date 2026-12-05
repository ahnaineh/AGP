part of 'live_provider.dart';

final _schemaParameter = RegExp(
  r'\b(?:response_format|text\.format|json_schema|structured outputs?)\b',
);
final _unsupportedParameter = RegExp(
  r"\b(?:unsupported|not supported|does not support|doesn't support|"
  r'un(?:known|recognized) parameter)\b',
);
final _secretToken = RegExp(
  r'\b(?:sk-|rk-|AIza|gh[pousr]_|github_pat_|xox[baprs]-|AKIA|ASIA)'
  r'[A-Za-z0-9_-]{8,}|\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+',
);
final _labelledSecret = RegExp(
  r'''(\b(?:bearer|basic)\s+|\b(?:api[-_ ]?key|access[-_ ]?token|authorization)["']?\s*[:=]\s*["']?)[A-Za-z0-9_./+=-]{8,}''',
  caseSensitive: false,
);

extension on LiveModelRegistration {
  ({bool routeUnavailable, _SchemaRejection? rejection}) _classifyHttpError(
    int status,
    Object? error,
    String plainText,
  ) {
    // Self-hosted servers report an unsupported schema in more ways.
    final server = provider == LiveProvider.openaiCompatible;
    if (status != 400 &&
        status != 404 &&
        !(server && const {422, 500, 501}.contains(status))) {
      return (routeUnavailable: false, rejection: null);
    }
    final message = (switch (error) {
      {'message': final String message} => message,
      final String message => message,
      _ => plainText,
    }).toLowerCase();
    final routeUnavailable =
        provider == LiveProvider.openrouter &&
        message.contains('no endpoints found');
    // The router uses this message when require_parameters eliminates all
    // eligible endpoints, even when it does not identify the parameter.
    if (routeUnavailable &&
        message.contains('handle the requested parameters')) {
      return (routeUnavailable: true, rejection: _SchemaRejection.routing);
    }
    final explicit =
        error is Map &&
        const {
          'response_format',
          'text.format',
          'text.format.type',
        }.contains(error['param']) &&
        const {
          'unsupported_parameter',
          'unsupported_value',
          'unknown_parameter',
        }.contains(error['code']);
    final unsupportedSchema =
        (status == 400 || provider == LiveProvider.openrouter || server) &&
        !message.contains('invalid schema') &&
        (explicit ||
            (_schemaParameter.hasMatch(message) &&
                _unsupportedParameter.hasMatch(message)));
    return (
      routeUnavailable: routeUnavailable,
      rejection: unsupportedSchema ? _SchemaRejection.parameter : null,
    );
  }

  Future<String?> _bufferedRefusalMessage(Stream<List<int>> stream) async {
    final bytes = BytesBuilder(copy: false);
    final chunks = StreamIterator(stream);
    Future<void> read() async {
      try {
        while (await chunks.moveNext()) {
          final chunk = chunks.current;
          if (bytes.length + chunk.length > 8192) {
            bytes.clear();
            return;
          }
          bytes.add(chunk);
        }
      } catch (_) {
        bytes.clear();
      }
    }

    await Future.any([read(), Future<void>.delayed(Duration.zero)]);
    chunks.cancel().ignore();
    if (bytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      return decoded is Map ? _refusalMessage(decoded['error']) : null;
    } on FormatException {
      return null;
    }
  }

  String? _refusalMessage(Object? error) {
    if (error case {'message': final String message}) {
      final detail = _redactProviderText(
        message,
      ).replaceAll(RegExp(r'[\s\x00-\x1f\x7f-\x9f]+'), ' ').trim();
      if (detail.isNotEmpty && detail.length <= 240) return detail;
    }
    return null;
  }

  String _redactedErrorBody(http.Response response, String? planAccess) {
    final body = _redactProviderText(
      utf8.decode(response.bodyBytes, allowMalformed: true),
      planAccess,
    );
    return body.length <= 500
        ? body
        : '${String.fromCharCodes(body.runes.take(499))}…';
  }

  String _redactProviderText(String text, [String? planAccess]) {
    var body = text.replaceAllMapped(ProviderCredential._jsonEscape, (match) {
      return String.fromCharCode(int.parse(match[1]!, radix: 16));
    });
    const redacted = '[redacted]';
    for (final key in [_credential._value, ?planAccess]) {
      if (key.isEmpty) continue;
      final quoted = jsonEncode(key);
      body = body
          .replaceAll(quoted.substring(1, quoted.length - 1), redacted)
          .replaceAll(key, redacted);
    }
    return body
        .replaceAllMapped(_labelledSecret, (match) => '${match[1]}$redacted')
        .replaceAll(_secretToken, redacted);
  }

  Map<String, Object?> _toolDefinition(ToolDefinition tool) => {
    'name': tool.name,
    'description': tool.description,
    'parameters': tool.inputSchema,
  };

  Map<String, Object?> _chatBody(ModelRequest request) {
    final messages = <Map<String, Object?>>[];
    for (final message in request.messages) {
      final opaque = _opaque(message);
      if (opaque != null) {
        messages.add((opaque.single as Map).cast<String, Object?>());
        continue;
      }
      final text = <String>[];
      for (final part in message.content) {
        _plain(part);
        if (part.isText && message.role != Role.tool) {
          text.add(part.text!);
        } else if (part.isToolResponse && message.role == Role.tool) {
          messages.add({
            'role': 'tool',
            'tool_call_id': part.toolResponse!.ref,
            'content': jsonEncode(part.toolResponse!.output),
          });
        } else {
          throw const AgentFailure('provider_unsupported_part');
        }
      }
      if (text.isNotEmpty) {
        messages.add({
          'role': message.role == Role.model ? 'assistant' : message.role.value,
          'content': text.join('\n'),
        });
      }
    }
    return {
      'model': modelId,
      'max_tokens': limits.maxOutputTokens,
      'messages': messages,
      if (upstream case final pin?) 'provider': openRouterRouting(pin),
      if (request.tools case final tools? when tools.isNotEmpty)
        'tools': [
          for (final tool in tools)
            {'type': 'function', 'function': _toolDefinition(tool)},
        ],
      if (request.toolChoice case final choice?) 'tool_choice': choice.value,
      if (request.output?.schema case final schema?)
        'response_format': {
          'type': 'json_schema',
          'json_schema': {
            'name': 'agp_reply',
            'strict': true,
            'schema': schema,
          },
        },
    };
  }

  ModelResponse _chatResponse(Map<String, dynamic> data) {
    if (data['error'] != null || !_responseModelMatches(data['model'])) {
      throw const AgentFailure('provider_status');
    }
    final choice = (data['choices'] as List).single as Map;
    final finish = switch (choice['finish_reason']) {
      'stop' || 'tool_calls' => FinishReason.stop,
      'length' => FinishReason.length,
      _ => throw const AgentFailure('provider_status'),
    };
    final message = choice['message'] as Map;
    if (message['role'] != 'assistant' || message['refusal'] != null) {
      throw const AgentFailure('provider_status');
    }
    final calls = message['tool_calls'] as List? ?? const [];
    if ((choice['finish_reason'] == 'tool_calls') != calls.isNotEmpty) {
      throw const AgentFailure('provider_status');
    }
    final parts = <Part>[
      if (message['content'] case final String text when text.isNotEmpty)
        TextPart(text: text),
      for (final call in calls)
        if (call['type'] == 'function')
          _toolCall(
            call['id'],
            call['function']['name'],
            _toolArguments(call['function']['arguments'] as String),
            encoded: true,
          )
        else
          throw const AgentFailure('provider_unsupported_part'),
    ];
    return ModelResponse(
      finishReason: finish,
      message: Message(
        role: Role.model,
        content: parts,
        metadata: _metadata([
          {
            'role': 'assistant',
            'content': message['content'] as String?,
            if (calls.isNotEmpty) 'tool_calls': calls,
            if (message['reasoning_details'] case final List<dynamic> details)
              'reasoning_details': details,
          },
        ]),
      ),
      usage: _observedUsage(data),
    );
  }

  Map<String, Object?> _anthropicBody(ModelRequest request) {
    final system = <String>[];
    final messages = <Map<String, Object?>>[];
    for (final message in request.messages) {
      final content =
          _opaque(message) ??
          <dynamic>[
            for (final part in message.content)
              if (part.metadata?.isNotEmpty == true)
                throw const AgentFailure('provider_unsupported_part')
              else if (part.isText && message.role != Role.tool)
                {'type': 'text', 'text': part.text}
              else if (part.isToolResponse && message.role == Role.tool)
                {
                  'type': 'tool_result',
                  'tool_use_id': part.toolResponse!.ref,
                  'content': jsonEncode(part.toolResponse!.output),
                }
              else
                throw const AgentFailure('provider_unsupported_part'),
          ];
      if (message.role == Role.system) {
        system.addAll(content.map((item) => item['text'] as String));
      } else {
        messages.add({
          'role': message.role == Role.model ? 'assistant' : 'user',
          'content': content,
        });
      }
    }
    return {
      'model': modelId,
      'max_tokens': limits.maxOutputTokens,
      'messages': messages,
      if (system.isNotEmpty) 'system': system.join('\n'),
      if (request.tools case final tools? when tools.isNotEmpty)
        'tools': [
          for (final tool in tools)
            {
              'name': tool.name,
              'description': tool.description,
              'input_schema': tool.inputSchema,
            },
        ],
    };
  }

  ModelResponse _anthropicResponse(Map<String, dynamic> data) {
    if (data['type'] != 'message' ||
        data['role'] != 'assistant' ||
        !_responseModelMatches(data['model'])) {
      throw const AgentFailure('provider_status');
    }
    final finish = switch (data['stop_reason']) {
      'end_turn' || 'tool_use' => FinishReason.stop,
      'max_tokens' => FinishReason.length,
      _ => throw const AgentFailure('provider_status'),
    };
    final content = data['content'] as List;
    final parts = <Part>[
      for (final part in content)
        switch (part['type']) {
          'text' => TextPart(text: part['text'] as String),
          'tool_use' => _toolCall(part['id'], part['name'], part['input']),
          _ => throw const AgentFailure('provider_unsupported_part'),
        },
    ];
    if ((data['stop_reason'] == 'tool_use') !=
        parts.any((p) => p.isToolRequest)) {
      throw const AgentFailure('provider_status');
    }
    return ModelResponse(
      finishReason: finish,
      message: Message(
        role: Role.model,
        content: parts,
        metadata: _metadata(content),
      ),
      usage: _observedUsage(data),
    );
  }

  /// [encoded] protocols send arguments as a JSON string. One that is not a
  /// JSON object arrives here as that string, and the tool loop rejects it as
  /// invalid_arguments. Native arguments (Anthropic) must be an object.
  Part _toolCall(
    Object? id,
    Object? name,
    Object? arguments, {
    bool encoded = false,
  }) {
    if (id is! String ||
        id.isEmpty ||
        name is! String ||
        (arguments is! Map && !(encoded && arguments is String))) {
      throw const AgentFailure('provider_unsupported_part');
    }
    return ToolRequestPart(
      toolRequest: ToolRequest(name: name, ref: id, input: arguments),
    );
  }
}

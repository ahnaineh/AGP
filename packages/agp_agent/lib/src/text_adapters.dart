part of 'live_provider.dart';

extension on LiveModelRegistration {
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
            jsonDecode(call['function']['arguments'] as String),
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

  Part _toolCall(Object? id, Object? name, Object? arguments) {
    if (id is! String || id.isEmpty || name is! String || arguments is! Map) {
      throw const AgentFailure('provider_unsupported_part');
    }
    return ToolRequestPart(
      toolRequest: ToolRequest(name: name, ref: id, input: arguments),
    );
  }
}

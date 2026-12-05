part of 'live_provider.dart';

/// ChatGPT plan requests return SSE. A closed socket or a text delta is not
/// completion. Keep completed items for servers that omit them from the final
/// envelope. Bound both a single unterminated event and the whole turn.
Future<Map<String, dynamic>> readChatGptPlanResponse(
  Stream<List<int>> stream, {
  void Function(Object? usage)? onIncompleteUsage,
}) async {
  const maxBytes = 8 * 1024 * 1024;
  var received = 0;
  final data = <String>[];
  final items = <int, Map<String, dynamic>>{};

  Map<String, dynamic> withItems(Map<String, dynamic> result) {
    if ((result['output'] as List?)?.isNotEmpty != true && items.isNotEmpty) {
      result['output'] = [
        for (var i = 0; i < items.length; i++)
          items[i] ?? (throw const AgentFailure('provider_status')),
      ];
    }
    return result;
  }

  Map<String, dynamic>? event() {
    if (data.isEmpty) return null;
    final text = data.join('\n');
    data.clear();
    if (text == '[DONE]') return null;
    final value = jsonDecode(text) as Map<String, dynamic>;
    switch (value['type']) {
      case 'response.output_item.done':
        final index = value['output_index'] as int;
        if (index < 0 || items.containsKey(index)) {
          throw const AgentFailure('provider_status');
        }
        items[index] = value['item'] as Map<String, dynamic>;
      case 'response.completed':
        final result = value['response'] as Map<String, dynamic>;
        if (result['status'] != 'completed') {
          throw const AgentFailure('provider_status');
        }
        return withItems(result);
      case 'response.incomplete' when _cutOffByOutputLimit(value['response']):
        // The same reply the API key path gets. The tool loop asks the model
        // to send it again, shorter.
        final result = value['response'] as Map<String, dynamic>;
        onIncompleteUsage?.call(result['usage']);
        result['output'] ??= <Map<String, dynamic>>[];
        return withItems(result);
      case 'error' || 'response.failed' || 'response.incomplete':
        final response = value['response'];
        final error = response is Map ? response['error'] : value['error'];
        final code = error is Map ? error['code'] : value['code'];
        if (value['type'] == 'response.incomplete' && response is Map) {
          onIncompleteUsage?.call(response['usage']);
        }
        throw switch (code) {
          'rate_limit_exceeded' ||
          'usage_limit_reached' ||
          'subscription_sharing_usage_limit_exceeded' ||
          'subscription_sharing_usage_limit_reached' => const AgentFailure(
            'chatgpt_limit',
          ),
          'subscription_sharing_usage_unavailable' => const AgentFailure(
            'chatgpt_authorization',
          ),
          // Incomplete for another reason: the model is asked once more.
          _ when value['type'] == 'response.incomplete' =>
            const RecoverableReplyFailure(),
          _ => const AgentFailure('provider_status'),
        };
    }
    return null;
  }

  final bounded = stream.map((chunk) {
    received += chunk.length;
    if (received > maxBytes) {
      throw const AgentFailure('provider_response_budget');
    }
    return chunk;
  });
  await for (final line
      in bounded.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      final result = event();
      if (result != null) return result;
    } else if (line.startsWith('data:')) {
      final content = line.substring(5);
      data.add(content.startsWith(' ') ? content.substring(1) : content);
    }
  }
  return event() ?? (throw const AgentFailure('provider_status'));
}

/// A plan response cut off by the output limit, like the API's
/// `status: incomplete` with `max_output_tokens`.
bool _cutOffByOutputLimit(Object? response) => switch (response) {
  {
    'status': 'incomplete',
    'incomplete_details': {'reason': 'max_output_tokens'},
  } =>
    true,
  _ => false,
};

/// The Responses request envelope used for ChatGPT plan access.
Map<String, dynamic> chatGptResponsesBody(
  String model,
  Map<String, dynamic> fields,
  List<Map<String, dynamic>> functions,
) => {
  'model': model,
  'store': false,
  'stream': true,
  ...fields,
  'tools': functions.isEmpty
      ? functions
      : [
          {
            'type': 'namespace',
            'name': 'duo',
            'description': 'Meeting assistant tools',
            'tools': functions,
          },
        ],
};

/// Validates terminal Responses output and excludes preambles from the
/// consumer's answer while retaining all items for stateless continuation.
(FinishReason, List<Part>, List<Map<String, dynamic>>) parseResponsesOutput(
  Map<String, dynamic> d,
  bool Function(Object?) matchesModel,
) {
  final status = d['status'];
  final finish = status == 'completed'
      ? FinishReason.stop
      : status == 'incomplete' &&
            (d['incomplete_details'] as Map?)?['reason'] == 'max_output_tokens'
      ? FinishReason.length
      : throw const AgentFailure('provider_status');
  if (d['error'] != null || !matchesModel(d['model'])) {
    throw const AgentFailure('provider_status');
  }
  final items = (d['output'] as List).cast<Map<String, dynamic>>();
  final hasAnswer = _hasResponsesAnswer(items);
  final parts = <Part>[];
  for (final item in items) {
    switch (item['type']) {
      case 'reasoning':
        if (item['encrypted_content'] is! String ||
            (item['encrypted_content'] as String).isEmpty) {
          throw const AgentFailure('provider_missing_continuation');
        }
      case 'function_call':
        if (item['status'] != 'completed') {
          throw const AgentFailure('provider_status');
        }
        parts.add(
          ToolRequestPart(
            toolRequest: ToolRequest(
              name: item['name'] as String,
              ref: item['call_id'] as String,
              input: _toolArguments(item['arguments'] as String),
            ),
          ),
        );
      case 'message':
        if (item['role'] != 'assistant' ||
            (item['status'] != 'completed' &&
                !(finish == FinishReason.length &&
                    item['status'] == 'incomplete'))) {
          throw const AgentFailure('provider_status');
        }
        // Keep preambles in the provider continuation, outside the
        // structured answer or tool request that consumers parse.
        if (hasAnswer && item['phase'] == 'commentary') continue;
        for (final c in item['content'] as List) {
          if (c['type'] != 'output_text') {
            throw const AgentFailure('provider_unsupported_part');
          }
          parts.add(TextPart(text: c['text'] as String));
        }
      default:
        throw const AgentFailure('provider_unsupported_part');
    }
  }
  return (finish, parts, items);
}

const _chatGptContextKey = 'agp_chatgpt_continuation';

Map<String, dynamic> chatGptContinuationMetadata(
  String model,
  List<dynamic> items,
) => {
  _chatGptContextKey: {'model': model, 'items': items},
};

List<dynamic>? chatGptContinuationItems(Message message) =>
    (message.metadata?[_chatGptContextKey] as Map?)?['items'] as List<dynamic>?;

bool _hasResponsesAnswer(List<Map<String, dynamic>> items) => items.any(
  (item) =>
      item['type'] == 'function_call' ||
      (item['type'] == 'message' && item['phase'] == 'final_answer'),
);

/// Count the visible text and tool requests through the normal message
/// representation. Only opaque items missing from those parts add overhead.
Map<String, dynamic> messageForContextBudget(Message message) {
  final items = chatGptContinuationItems(message)?.cast<Map<String, dynamic>>();
  if (items == null) return message.toJson();
  final json = Map<String, dynamic>.of(message.toJson());
  final hasAnswer = _hasResponsesAnswer(items);
  final opaque = [
    for (final item in items)
      if (item['type'] == 'reasoning' ||
          (hasAnswer &&
              item['type'] == 'message' &&
              item['phase'] == 'commentary'))
        item,
  ];
  json.remove('metadata');
  if (opaque.isNotEmpty) json['metadata'] = opaque;
  return json;
}

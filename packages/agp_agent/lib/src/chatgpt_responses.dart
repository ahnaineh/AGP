part of 'live_provider.dart';

/// ChatGPT plan requests return SSE. A closed socket or a text delta is not
/// completion. Keep completed items for servers that omit them from the final
/// envelope. Bound both a single unterminated event and the whole turn.
Future<Map<String, dynamic>> _readPlanResponse(Stream<List<int>> stream) async {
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
        return withItems(value['response'] as Map<String, dynamic>);
      case 'error' || 'response.failed' || 'response.incomplete':
        final response = value['response'];
        final error = response is Map ? response['error'] : value['error'];
        final code = error is Map ? error['code'] : value['code'];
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

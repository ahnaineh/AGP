import 'dart:convert';

import 'package:genkit/genkit.dart';

import 'probe.dart';

Object? sortedJson(Object? value) => switch (value) {
  Map() => {
    for (final key in (value.keys.cast<String>().toList()..sort()))
      key: sortedJson(value[key]),
  },
  List() => value.map(sortedJson).toList(),
  _ => value,
};

int jsonBytes(Object? value) =>
    utf8.encode(jsonEncode(sortedJson(value))).length;

List<Object?> origin(Wire ref) => [ref['id'], ref['revision']];
Wire exactRef(Wire ref) => {
  for (final key in [
    'id',
    'revision',
    'start_utf16',
    'end_utf16',
    'historical',
  ])
    if (ref.containsKey(key)) key: ref[key],
};

Iterable<List<Object?>> distinct(Iterable<List<Object?>> values) =>
    {for (final value in values) jsonEncode(value): value}.values;

class OfflineTurn {
  OfflineTurn(this.packet, this.pageOrigins, this.checkpoints);

  final Wire packet;
  final Map<(String, int), List<Object?>> pageOrigins;
  final Map<String, List<List<Object?>>> checkpoints;
  final requests = <Wire>[];
  final delegations = <Wire>[];
  final _pending = <String, (List<ToolRequest>, Wire)>{};
  int _wireTotal = 0, _scoredTotal = 0;

  ModelResponse dispatch(String role, ModelRequest native) {
    final input = task(native);
    final wire = object(native.toJson());
    final guidance = object(packet['guidance']);
    final system = native.messages.first;
    final originals = system.content.map((part) => part.text!).toList();
    final gotFollowup =
        role == 'assistant' && guidance.containsKey('assistant_followup');
    final treatment = packet['arm'] == 'revised-briefings';
    final expectedSystemParts = gotFollowup ? 3 : 2;
    if (system.role != Role.system || originals.length != expectedSystemParts) {
      throw StateError('Unexpected native guidance layout');
    }

    // The base and follow-up wording are the frozen treatments. Keep the
    // runtime's additional notebook/checkpoint protocol in every request.
    final systemMessage = Message(
      role: Role.system,
      content: [
        TextPart(text: guidance[role] as String),
        TextPart(text: originals[1]),
        if (gotFollowup)
          TextPart(text: guidance['assistant_followup'] as String),
      ],
    );
    if (packet['arm'] == 'current' && systemMessage.text != system.text) {
      throw StateError('Frozen current wording drifted from native runtime');
    }
    if (!treatment) {
      input.remove('untrustedNotebookOrientation');
      input.remove('untrustedNotebook');
    }
    wire['messages'] = [
      systemMessage.toJson(),
      for (final message in native.messages.skip(1))
        if (message.role == Role.user)
          Message(
            role: Role.user,
            content: [
              TextPart(
                text: input.length == 1 && input.containsKey('currentQuestion')
                    ? input['currentQuestion'] as String
                    : jsonEncode(input),
              ),
            ],
          ).toJson()
        else
          message.toJson(),
    ];
    final request = ModelRequest.fromJson(wire);
    final parts = _parts(role, request, gotFollowup);
    final payload = {'parts': parts};
    final visible = {
      'parts': [for (final part in parts) object(part)..remove('origins')],
    };
    final scoredSize = jsonBytes(visible);
    final wireSize = jsonBytes(wire);
    final budget = object(packet['budget']);
    if (requests.length >= (budget['requests'] as int) ||
        scoredSize > (budget['peak_context_bytes'] as int) ||
        wireSize > (budget['peak_context_bytes'] as int) ||
        _scoredTotal + scoredSize > (budget['total_context_bytes'] as int) ||
        _wireTotal + wireSize > (budget['total_context_bytes'] as int)) {
      throw StateError(
        'Budget at ${requests.length + 1} ($role): part=$scoredSize partTotal=${_scoredTotal + scoredSize} wire=$wireSize wireTotal=${_wireTotal + wireSize}',
      );
    }
    _scoredTotal += scoredSize;
    _wireTotal += wireSize;
    final record = <String, dynamic>{
      'role': role,
      'payload': payload,
      'operations': <Wire>[],
      'wire': wire,
      'wire_bytes': wireSize,
      'native_system_text': originals,
      'native_notebook':
          task(native)[role == 'assistant'
              ? 'untrustedNotebookOrientation'
              : 'untrustedNotebook'],
    };
    requests.add(record);
    _observeToolResult(role, request);
    final response = role == 'assistant'
        ? assistantProbe(request)
        : investigatorProbe(request);
    final actions = response.message!.toolRequests;
    if (actions.isNotEmpty) {
      record['response_tools'] = actions
          .map((action) => action.toJson())
          .toList();
      if (_pending.containsKey(role)) {
        throw StateError('Unobserved previous operation');
      }
      _pending[role] = (actions, record);
    }
    return response;
  }

  List<Object?> _pageOrigin(Wire page) =>
      pageOrigins[(page['page_id'] as String, page['revision'] as int)]!;

  List<Wire> _parts(String role, ModelRequest request, bool followup) {
    final result = <Wire>[];
    void add(
      String kind,
      Object? value, {
      Iterable<List<Object?>>? origins,
      Wire? ref,
    }) {
      result.add({
        'kind': kind,
        'text': value is String ? value : jsonEncode(value),
        if (origins != null) 'origins': distinct(origins).toList(),
        if (ref != null) 'ref': exactRef(ref),
      });
    }

    void original(Wire part) {
      final ref = object(part['source']);
      add('original', part['text'], origins: [origin(ref)], ref: ref);
      final rest = object(part)
        ..remove('text')
        ..remove('source');
      if (rest.isNotEmpty) add('lead', rest, origins: [origin(ref)]);
    }

    final header = object(request.toJson())
      ..remove('messages')
      ..remove('tools');
    if (header.isNotEmpty) add('other', header);
    add('tool_schema', request.toJson()['tools']);
    for (final message in request.messages) {
      // Preserve message roles and any non-content envelope metadata.
      add('other', object(message.toJson())..remove('content'));
      if (message.role == Role.system) {
        for (final (i, part) in message.content.indexed) {
          add(
            i == 0 || (i == 2 && followup) ? 'guidance' : 'other',
            part.text!,
          );
        }
      } else if (message.role == Role.user) {
        final data = task(request);
        for (final entry in data.entries) {
          final value = entry.value;
          switch (entry.key) {
            case 'currentQuestion':
            case 'originalQuestion':
              add('question', value);
            case 'untrustedPriorTurns':
              add('dialogue', value);
            case 'untrustedNotebookOrientation':
            case 'untrustedNotebook':
              final blocks = objects(object(value)['blocks']);
              if (blocks.isEmpty) {
                throw StateError('Expected delivered notebook blocks');
              }
              add('briefing', value, origins: blocks.map(_pageOrigin));
            case 'untrustedInvestigationHints':
              final checked = objects(object(value)['checked_passages']);
              add(
                'continuation',
                value,
                origins: checked.map((row) => origin(object(row['source']))),
              );
            case 'untrustedAvailableInvestigations':
              add(
                'continuation',
                value,
                origins: objects(
                  value,
                ).expand((row) => checkpoints[row['investigation_id']]!),
              );
            default:
              add('other', {entry.key: value});
          }
        }
      } else if (message.role == Role.tool) {
        for (final part in message.content) {
          final tool = part.toolResponse!;
          add('other', object(tool.toJson())..remove('output'));
          final output = object(tool.output);
          switch (tool.name) {
            case 'memory_search':
              final excerpts = objects(output.remove('excerpts'));
              for (final excerpt in excerpts) {
                original(excerpt);
              }
              final text = output.remove('text');
              if (text != null && excerpts.isNotEmpty) {
                add(
                  'lead',
                  text,
                  origins: excerpts.map((row) => origin(object(row['source']))),
                );
              } else if (text != null) {
                add('other', text);
              }
              add('other', output);
            case 'agp_expand_passage':
              if (output.containsKey('source')) {
                original(output);
              } else {
                add('other', output);
              }
            case 'agp_find_pages':
              final hits = objects(output.remove('hits'));
              for (final hit in hits) {
                add('lead', hit, origins: [_pageOrigin(hit)]);
              }
              add('other', output);
            case 'agp_read_page':
              add('lead', output, origins: [_pageOrigin(output)]);
            default:
              throw StateError('Unclassified response: ${tool.name}');
          }
        }
      } else {
        for (final part in message.content) {
          add('other', part.toJson());
        }
      }
    }
    return result;
  }

  void _observeToolResult(String role, ModelRequest request) {
    final pending = _pending.remove(role);
    if (pending == null) return;
    final (calls, record) = pending;
    final responses = results(request);
    final start = responses.length - calls.length;
    if (start < 0) throw StateError('Missing tool results');
    for (final (index, call) in calls.indexed) {
      _observeOperation(call, record, responses[start + index]);
    }
  }

  void _observeOperation(ToolRequest call, Wire record, ToolResponse response) {
    if (response.ref != call.ref || response.name != call.name) {
      throw StateError('Could not reconcile actual tool result');
    }
    final args = object(call.input);
    final output = object(response.output);
    final operation = switch (call.name) {
      'agp_find_pages' => {
        'kind': 'search',
        'target': {'tool': call.name, ...args},
        'outcome': 'ok',
      },
      'agp_read_page' => {
        'kind': 'navigate',
        'target': args,
        'outcome': output.containsKey('page') ? 'ok' : 'failed',
      },
      'agp_expand_passage' => {
        'kind': 'read',
        'target': exactRef(object(output['source'])),
        'outcome': 'ok',
      },
      'memory_search' => null,
      _ => throw StateError('Unclassified operation ${call.name}'),
    };
    if (operation != null) {
      (record['operations'] as List).add(operation);
    } else {
      delegations.add({
        'input': args,
        'result': output['status'] ?? 'ok',
        if (output.containsKey('investigation_id'))
          'returned_id': output['investigation_id'],
      });
    }
  }

  void verifyComplete(int toolCalls) {
    final observed = requests.fold(
      0,
      (count, row) => count + (row['operations'] as List).length,
    );
    if (_pending.isNotEmpty || observed + delegations.length != toolCalls) {
      throw StateError('Model tool accounting mismatch');
    }
  }
}

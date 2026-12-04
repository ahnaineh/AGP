part of 'installed_agents.dart';

List<String> _arguments(
  LiveProvider provider,
  String model,
  String helper,
  Directory dir,
) {
  final selected = [
    if (model != 'default') ...['--model', model],
  ];
  switch (provider) {
    case LiveProvider.codex:
      return [
        'exec',
        '--ignore-user-config',
        '--ignore-rules',
        '--skip-git-repo-check',
        '--ephemeral',
        '--sandbox',
        'read-only',
        '--json',
        '-c',
        'forced_login_method="chatgpt"',
        '-c',
        'web_search="disabled"',
        '-c',
        'mcp_servers.duo.command=${jsonEncode(helper)}',
        '-c',
        'mcp_servers.duo.env_vars=["DUO_AGENT_PORT","DUO_AGENT_TOKEN"]',
        '-c',
        'mcp_servers.duo.required=true',
        '-c',
        'mcp_servers.duo.default_tools_approval_mode="approve"',
        '-c',
        'project_doc_max_bytes=0',
        for (final flag in [
          'apps',
          'plugins',
          'hooks',
          'shell_tool',
          'unified_exec',
          'computer_use',
          'code_mode',
          'memories',
          'multi_agent_v2',
          'image_generation',
        ]) ...['--disable', flag],
        ...selected,
        '-',
      ];
    case LiveProvider.claudeCode:
      return [
        '-p',
        '--input-format',
        'text',
        '--output-format',
        'stream-json',
        '--verbose',
        '--no-session-persistence',
        '--restricted',
        '--strict-mcp-config',
        '--mcp-config',
        jsonEncode({
          'mcpServers': {
            'duo': {
              'type': 'stdio',
              'command': helper,
              'args': <String>[],
              'env': {
                'DUO_AGENT_PORT': r'${DUO_AGENT_PORT}',
                'DUO_AGENT_TOKEN': r'${DUO_AGENT_TOKEN}',
              },
            },
          },
        }),
        '--tools',
        '',
        '--allowedTools',
        'mcp__duo__*',
        '--permission-mode',
        'dontAsk',
        '--disable-slash-commands',
        '--max-turns',
        '24',
        ...selected,
      ];
    case LiveProvider.antigravity:
      return [
        '--settings',
        jsonEncode({
          'agentMode': '',
          'toolPermission': 'request-review',
          'permissions': {
            'allow': ['mcp(duo/*)'],
            'deny': [
              'command(*)',
              'read_file(*)',
              'write_file(*)',
              'read_url(*)',
              'execute_url(*)',
            ],
          },
        }),
        ...selected,
        'acp',
        '--include-default-customizations=false',
        '--sandbox',
        '--disable-telemetry',
      ];
    case LiveProvider.pi:
      return [
        '--mode',
        'json',
        '--print',
        '--no-session',
        '--no-tools',
        '--no-extensions',
        '--no-skills',
        '--no-prompt-templates',
        '--no-themes',
        '--no-context-files',
        '-e',
        p.join(dir.path, 'duo.mjs'),
        '--provider',
        'openai-codex',
        ...selected,
      ];
    default:
      throw const AgentFailure('agent_missing');
  }
}

class _AgentEvents {
  _AgentEvents(this.provider);
  final LiveProvider provider;
  bool finished = false;
  bool _piStopped = false;
  String answer = '';
  String failure = 'agent_failed';
  ProviderUsage usage = const ProviderUsage();

  void diagnostic(String text) {
    if (RegExp(
      r'not logged in|authentication required|not authenticated|unauthenticated|login required|auth_required|invalid authentication|no api key|please (log|sign) in|invalid_grant',
      caseSensitive: false,
    ).hasMatch(text)) {
      failure = 'agent_auth';
    } else if (RegExp(
      r'usage limit|rate.limit|out of (credits|extra usage)|quota exceeded',
      caseSensitive: false,
    ).hasMatch(text)) {
      failure = 'agent_limit';
    }
  }

  void message(Map<String, dynamic> e) {
    final t = e['type'];
    if (provider == LiveProvider.codex) {
      if (e['item'] case final Map<String, dynamic> item
          when t == 'item.completed') {
        if (item['type'] == 'agent_message' && item['text'] is String) {
          answer = item['text'] as String;
        }
      }
      if (t == 'turn.completed') {
        finished = true;
        if (e['usage'] case final Map<String, dynamic> u) {
          usage = ProviderUsage(
            inputTokens: u['input_tokens'] as int?,
            cacheReadTokens: u['cached_input_tokens'] as int?,
            outputTokens: u['output_tokens'] as int?,
          );
        }
      } else if (t == 'turn.failed' || t == 'error') {
        diagnostic(jsonEncode(e));
        finished = false;
      }
    } else if (provider == LiveProvider.claudeCode && t == 'result') {
      finished = e['subtype'] == 'success' && e['is_error'] != true;
      if (finished) {
        answer = e['result'] as String? ?? '';
      } else {
        diagnostic(jsonEncode(e));
      }
      if (e['usage'] case final Map<String, dynamic> u) {
        final read = u['cache_read_input_tokens'] as int?,
            write = u['cache_creation_input_tokens'] as int?,
            input = u['input_tokens'] as int?;
        usage = ProviderUsage(
          inputTokens: input == null
              ? null
              : input + (read ?? 0) + (write ?? 0),
          cacheReadTokens: read,
          cacheWriteTokens: write,
          outputTokens: u['output_tokens'] as int?,
        );
      }
    } else if (provider == LiveProvider.pi) {
      if (t == 'agent_end') {
        finished = _piStopped;
        return;
      }
      if (e['message'] case final Map<String, dynamic> msg
          when t == 'message_end') {
        if (msg['role'] != 'assistant') return;
        final reason = msg['stopReason'];
        finished = false;
        _piStopped = reason == 'stop';
        if (msg['content'] case final List<dynamic> blocks when _piStopped) {
          answer = blocks
              .whereType<Map<String, dynamic>>()
              .where((b) => b['type'] == 'text')
              .map((b) => b['text'])
              .join();
        } else if (reason == 'error') {
          diagnostic(jsonEncode(msg['errorMessage']));
        }
        if (msg['usage'] case final Map<String, dynamic> u) {
          int sum(int? a, Object? b) => (a ?? 0) + (b is int ? b : 0);
          final read = sum(usage.cacheReadTokens, u['cacheRead']),
              write = sum(usage.cacheWriteTokens, u['cacheWrite']);
          usage = ProviderUsage(
            inputTokens: sum(
              sum(sum(usage.inputTokens, u['input']), u['cacheRead']),
              u['cacheWrite'],
            ),
            cacheReadTokens: read,
            cacheWriteTokens: write,
            outputTokens: sum(usage.outputTokens, u['output']),
          );
        }
      }
    }
  }
}

/// A fresh ACP session per Send. Requests for client-side files, terminals or
/// extra permissions never gain a capability from this client.
class _Acp {
  _Acp(
    this.child,
    this.cwd,
    this.helper,
    this.env,
    this.allowedTools,
    this.task,
    this.usage,
    this.complete,
    this.fail,
  );
  final Process child;
  final String cwd, helper, task;
  final Set<String> allowedTools;
  final Map<String, String> env;
  final void Function(ProviderUsage) usage;
  final void Function(String) complete;
  final void Function(Object) fail;
  String? session;
  final answer = StringBuffer();
  void send(Map<String, Object?> message) =>
      child.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...message}));
  void request(int id, String method, Map<String, Object?> params) =>
      send({'id': id, 'method': method, 'params': params});
  void start() => request(1, 'initialize', {
    'protocolVersion': 1,
    'clientCapabilities': {
      'fs': {'readTextFile': false, 'writeTextFile': false},
      'terminal': false,
    },
    'clientInfo': {'name': 'duo', 'version': '1.0'},
  });
  void message(Map<String, dynamic> e) {
    final id = e['id'], method = e['method'];
    if (method != null && id != null) {
      if (method == 'session/request_permission') {
        final params = e['params'];
        String? option;
        if (params
            case {
              'sessionId': final String requested,
              'toolCall': {'name': final String name},
              'options': final List<dynamic> options,
            }
            when requested == session &&
                allowedTools.any((t) => name == 'mcp_duo_$t')) {
          for (final choice in options) {
            if (choice case {
              'kind': 'allow_once',
              'optionId': final String optionId,
            }) {
              option = optionId;
              break;
            }
          }
        }
        send({
          'id': id,
          'result': {
            'outcome': option == null
                ? {'outcome': 'cancelled'}
                : {'outcome': 'selected', 'optionId': option},
          },
        });
      } else {
        send({
          'id': id,
          'error': {'code': -32601, 'message': 'Capability unavailable'},
        });
      }
      return;
    }
    final params = e['params'];
    if (params
        case {
          'sessionId': final String id,
          'update': final Map<String, dynamic> update,
        }
        when method == 'session/update' && id == session) {
      if (update['content'] case final Map<String, dynamic> content
          when update['sessionUpdate'] == 'agent_message_chunk') {
        if (content['type'] == 'text' && content['text'] is String) {
          answer.write(content['text']);
        }
      }
      return;
    }
    if (id == null) return;
    if (e['error'] case final Map<String, dynamic> error) {
      final detail = jsonEncode(error);
      final info = _AgentEvents(LiveProvider.antigravity)..diagnostic(detail);
      fail(AgentFailure(error['code'] == -32000 ? 'agent_auth' : info.failure));
      return;
    }
    final res = e['result'];
    if (res is! Map) throw const AgentFailure('model_protocol');
    if (id == 1 && res['protocolVersion'] == 1) {
      request(2, 'session/new', {
        'cwd': cwd,
        'mcpServers': [
          {
            'name': 'duo',
            'command': helper,
            'args': <String>[],
            'env': [
              for (final item in env.entries)
                {'name': item.key, 'value': item.value},
            ],
          },
        ],
      });
    } else if (id == 2 && res['sessionId'] is String) {
      session = res['sessionId'] as String;
      request(3, 'session/prompt', {
        'sessionId': session,
        'prompt': [
          {'type': 'text', 'text': task},
        ],
      });
    } else if (id == 3 &&
        res['stopReason'] == 'end_turn' &&
        answer.isNotEmpty) {
      if (res['usage'] case final Map<String, dynamic> u) {
        usage(
          ProviderUsage(
            inputTokens: u['inputTokens'] as int?,
            outputTokens: u['outputTokens'] as int?,
            cacheReadTokens: u['cachedReadTokens'] as int?,
            cacheWriteTokens: u['cachedWriteTokens'] as int?,
            totalTokens: u['totalTokens'] as int?,
          ),
        );
      }
      complete(answer.toString());
    } else {
      fail(const AgentFailure('agent_failed'));
    }
  }
}

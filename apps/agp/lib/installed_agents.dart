import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:genkit/genkit.dart' show CancellationToken;
import 'package:path/path.dart' as p;

part 'installed_agent_protocols.dart';

typedef AgentExecutable = ({String file, List<String> prefix});

class InstalledAgents {
  static const commands = {
    LiveProvider.codex: 'codex',
    LiveProvider.claudeCode: 'claude',
    LiveProvider.antigravity: 'agy',
    LiveProvider.pi: 'pi',
  };

  /// Desktop launchers often inherit a shorter PATH than login shells.
  static Future<AgentExecutable?> find(LiveProvider provider) async {
    final name = commands[provider];
    if (name == null) return null;
    final env = Platform.environment;
    final home = env['HOME'] ?? env['USERPROFILE'];
    final dirs = {
      ...?env['PATH']?.split(Platform.isWindows ? ';' : ':'),
      if (home != null) ...[
        p.join(home, '.local', 'bin'),
        p.join(home, '.npm-global', 'bin'),
      ],
      if (Platform.isWindows && env['APPDATA'] != null)
        p.join(env['APPDATA']!, 'npm'),
      if (!Platform.isWindows) ...['/usr/local/bin', '/opt/homebrew/bin'],
    }.where(p.isAbsolute).toList();
    for (final dir in dirs) {
      final file = File(p.join(dir, Platform.isWindows ? '$name.exe' : name));
      if (await file.exists() &&
          (Platform.isWindows || (await file.stat()).mode & 0x49 != 0)) {
        return (file: file.path, prefix: <String>[]);
      }
    }
    if (!Platform.isWindows) return null;
    // npm's .cmd shims pass arguments through cmd.exe. Launch their script
    // with Node directly so JSON configs and paths are single argv elements.
    final node = dirs
        .map((d) => File(p.join(d, 'node.exe')))
        .where((f) => f.existsSync())
        .firstOrNull;
    if (provider == LiveProvider.claudeCode) {
      for (final dir in dirs) {
        final native = File(
          p.join(
            dir,
            'node_modules',
            '@anthropic-ai',
            'claude-code',
            'bin',
            'claude.exe',
          ),
        );
        if (await native.exists()) {
          return (file: native.path, prefix: <String>[]);
        }
      }
    }
    if (node == null) return null;
    final scripts = switch (provider) {
      LiveProvider.codex => ['@openai/codex/bin/codex.js'],
      LiveProvider.claudeCode => ['@anthropic-ai/claude-code/cli.js'],
      LiveProvider.pi => [
        '@earendil-works/pi-coding-agent/dist/cli.js',
        '@mariozechner/pi-coding-agent/dist/cli.js',
      ],
      _ => <String>[],
    };
    for (final dir in dirs) {
      for (final script in scripts) {
        final file = File(
          p.join(dir, 'node_modules', p.joinAll(script.split('/'))),
        );
        if (await file.exists()) return (file: node.path, prefix: [file.path]);
      }
    }
    return null;
  }

  static Map<String, String> _environment() => {
    for (final e in Platform.environment.entries)
      if (const {
        'HOME',
        'USER',
        'LOGNAME',
        'PATH',
        'USERPROFILE',
        'SYSTEMROOT',
        'WINDIR',
        'COMSPEC',
        'APPDATA',
        'LOCALAPPDATA',
        'HOMEDRIVE',
        'HOMEPATH',
        'PROGRAMFILES',
        'PROGRAMFILES(X86)',
        'TEMP',
        'TMP',
        'TMPDIR',
        'LANG',
        'LC_ALL',
        'DBUS_SESSION_BUS_ADDRESS',
        'XDG_RUNTIME_DIR',
        'XDG_DATA_HOME',
        'XDG_CONFIG_HOME',
        'XDG_STATE_HOME',
        'XDG_CACHE_HOME',
        'HTTP_PROXY',
        'HTTPS_PROXY',
        'ALL_PROXY',
        'NO_PROXY',
        'SSL_CERT_FILE',
        'SSL_CERT_DIR',
        'NODE_EXTRA_CA_CERTS',
        'CODEX_HOME',
        'CLAUDE_CONFIG_DIR',
        'PI_CODING_AGENT_DIR',
      }.contains(e.key.toUpperCase()))
        e.key: e.value,
    'NO_COLOR': '1',
    'CI': '1',
    'DISABLE_AUTOUPDATER': '1',
  };

  static Future<(int, String, String)> _probe(
    AgentExecutable exe,
    List<String> args,
    Directory dir,
    Map<String, String> env, {
    CancellationToken? cancel,
  }) async {
    final child = await Process.start(
      exe.file,
      [...exe.prefix, ...args],
      workingDirectory: dir.path,
      environment: env,
      includeParentEnvironment: false,
    );
    final stop = cancel?.onCancel(child.kill);
    final limit = Timer(const Duration(seconds: 8), child.kill);
    try {
      final out = await Future.wait([
        for (final stream in [child.stdout, child.stderr])
          stream.transform(const Utf8Decoder(allowMalformed: true)).join(),
      ]);
      if (cancel?.isCancelled == true) throw const AgentFailure('cancelled');
      return (await child.exitCode, out[0], out[1]);
    } finally {
      limit.cancel();
      stop?.call();
      child.kill();
    }
  }

  static Future<bool?> _account(
    LiveProvider provider,
    AgentExecutable exe,
    Directory dir,
    Map<String, String> env, {
    CancellationToken? cancel,
  }) async {
    if (provider != LiveProvider.codex && provider != LiveProvider.claudeCode) {
      return null;
    }
    final (status, out, err) = await _probe(
      exe,
      provider == LiveProvider.codex
          ? ['login', 'status']
          : ['auth', 'status', '--json'],
      dir,
      env,
      cancel: cancel,
    );
    if (status != 0) return false;
    if (provider == LiveProvider.codex) {
      return '$out$err'.toLowerCase().contains('logged in using chatgpt');
    }
    try {
      return switch (jsonDecode(out)) {
        {'loggedIn': true, 'authMethod': 'claude.ai'} => true,
        _ => false,
      };
    } on FormatException {
      return false;
    }
  }

  static Future<({String? version, bool? signedIn})?> inspect(
    LiveProvider provider,
  ) async {
    final exe = await find(provider);
    if (exe == null) return null;
    final env = _environment();
    final dir = await Directory.systemTemp.createTemp('duo-agent-detect-');
    try {
      final (status, out, err) = await _probe(exe, ['--version'], dir, env);
      final version = status == 0
          ? RegExp(r'\d+\.\d+\.\d+').firstMatch('$out$err')?.group(0)
          : null;
      return (
        version: version,
        signedIn: await _account(provider, exe, dir, env),
      );
    } on ProcessException {
      return null;
    } finally {
      await dir.delete(recursive: true);
    }
  }

  static Future<String> run({
    required LiveProvider provider,
    required String model,
    required String instructions,
    required List<ChatTurn> conversation,
    required List<HostTool> tools,
    required CancellationToken cancel,
    required Future<void> Function() beforeDispatch,
    required BeginProviderUsage beginUsage,
    DateTime? deadline,
  }) async {
    final executable = await find(provider);
    if (executable == null) throw const AgentFailure('agent_missing');
    final dir = await Directory.systemTemp.createTemp('duo-agent-');
    _EvidenceBridge? bridge;
    Process? process;
    StreamSubscription<String>? subscription;
    StreamSubscription<List<int>>? diagnostics;
    void Function()? unlisten;
    Timer? timer;
    CompleteProviderUsage? receipt;
    final result = Completer<String>();
    // A failure may arrive while an async process or its input is starting.
    result.future.ignore();
    final events = _AgentEvents(provider);
    void fail(Object error) {
      if (!result.isCompleted) result.completeError(error);
    }

    var success = false;
    try {
      final serving = await _EvidenceBridge.start(
        tools,
        beforeDispatch,
        cancel,
      );
      bridge = serving;
      final helper = p.join(
        p.dirname(Platform.resolvedExecutable),
        Platform.isWindows ? 'duo-agent-bridge.exe' : 'duo-agent-bridge',
      );
      if (provider != LiveProvider.pi && !await File(helper).exists()) {
        throw const AgentFailure('agent_bridge_missing');
      }
      if (provider == LiveProvider.pi) {
        await File(
          p.join(dir.path, 'duo.mjs'),
        ).writeAsString(await rootBundle.loadString('assets/duo_agent_pi.mjs'));
      }
      final args = _arguments(provider, model, helper, dir);
      final task =
          '$instructions\n\nUse the Duo evidence tools provided for this task. Return the requested final JSON object as plain text. The conversation follows in order.\n${jsonEncode([
            for (final turn in conversation) {'role': turn.fromUser ? 'user' : 'assistant', 'text': turn.text},
          ])}';
      final env = {..._environment(), ...serving.environment};
      if (await _account(provider, executable, dir, env, cancel: cancel) ==
          false) {
        throw const AgentFailure('agent_auth');
      }
      await beforeDispatch();
      if (cancel.isCancelled) throw const AgentFailure('cancelled');
      final remaining =
          (deadline ?? DateTime.now().add(const Duration(minutes: 5)))
              .difference(DateTime.now());
      if (remaining.isNegative) throw const AgentFailure('deadline');
      timer = Timer(remaining, () => fail(const AgentFailure('deadline')));
      unlisten = cancel.onCancel(() => fail(const AgentFailure('cancelled')));
      final grouped = Platform.isLinux && File('/usr/bin/setsid').existsSync();
      final child = await Process.start(
        grouped ? '/usr/bin/setsid' : executable.file,
        [if (grouped) executable.file, ...executable.prefix, ...args],
        workingDirectory: dir.path,
        includeParentEnvironment: false,
        environment: env,
      );
      process = child;
      child.stdin.done.ignore();
      diagnostics = child.stderr.listen(
        (bytes) => events.diagnostic(utf8.decode(bytes, allowMalformed: true)),
      );
      final acp = provider == LiveProvider.antigravity
          ? _Acp(
              child,
              dir.path,
              helper,
              serving.environment,
              tools.map((tool) => tool.name).toSet(),
              task,
              (usage) => events.usage = usage,
              (s) {
                if (!result.isCompleted) result.complete(s);
              },
              fail,
            )
          : null;
      var streamed = 0;
      subscription = child.stdout
          .transform(
            StreamTransformer<List<int>, List<int>>.fromHandlers(
              handleData: (chunk, sink) {
                streamed += chunk.length;
                if (streamed > 12 * 1024 * 1024) {
                  fail(const AgentFailure('model_protocol'));
                } else {
                  sink.add(chunk);
                }
              },
            ),
          )
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (result.isCompleted || line.isEmpty) return;
              try {
                final message = jsonDecode(line);
                if (message is! Map<String, dynamic>) {
                  throw const FormatException();
                }
                if (acp != null) {
                  acp.message(message);
                } else {
                  events.message(message);
                }
              } catch (e) {
                fail(
                  e is AgentFailure ? e : const AgentFailure('model_protocol'),
                );
              }
            },
            onError: (Object e) => fail(const AgentFailure('model_protocol')),
            onDone: () async {
              final code = await child.exitCode;
              if (result.isCompleted) return;
              if (code == 0 &&
                  events.finished &&
                  events.answer.trim().isNotEmpty) {
                result.complete(events.answer);
              } else {
                fail(AgentFailure(events.failure));
              }
            },
          );
      await beforeDispatch();
      if (cancel.isCancelled) throw const AgentFailure('cancelled');
      if (result.isCompleted) return await result.future;
      receipt = beginUsage(provider, model, UsageFeature.chat);
      if (acp != null) {
        acp.start();
      } else {
        child.stdin.writeln(task);
        unawaited(child.stdin.close().catchError((Object _) {}));
      }
      final answer = await result.future;
      await beforeDispatch();
      success = true;
      return answer;
    } on ProcessException {
      throw const AgentFailure('agent_start');
    } finally {
      timer?.cancel();
      unlisten?.call();
      await bridge?.close();
      final child = process;
      if (child != null) {
        // MCP children belong to this one turn. Tear down the entire owned
        // group on Stop, on timeout and after a persistent ACP session ends.
        if (Platform.isLinux && File('/usr/bin/setsid').existsSync()) {
          Process.killPid(-child.pid, ProcessSignal.sigkill);
        } else if (Platform.isWindows) {
          final system =
              Platform.environment['SYSTEMROOT'] ??
              Platform.environment['SystemRoot'];
          if (system != null) {
            await Process.run(p.join(system, 'System32', 'taskkill.exe'), [
              '/pid',
              '${child.pid}',
              '/t',
              '/f',
            ]);
          }
        }
        child.kill(
          Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
        );
        await subscription?.cancel();
        await diagnostics?.cancel();
      }
      receipt?.call(success, events.usage);
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }
}

class _EvidenceBridge {
  _EvidenceBridge(this.server, this.token);
  final HttpServer server;
  final String token;
  bool open = true;
  Map<String, String> get environment => {
    'DUO_AGENT_PORT': '${server.port}',
    'DUO_AGENT_TOKEN': token,
  };

  static Future<_EvidenceBridge> start(
    List<HostTool> tools,
    Future<void> Function() check,
    CancellationToken cancel,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final rng = Random.secure();
    final bridge = _EvidenceBridge(
      server,
      base64Url.encode(List.generate(32, (_) => rng.nextInt(256))),
    );
    final byName = {for (final tool in tools) tool.name: tool};
    server.listen((req) async {
      final res = req.response;
      try {
        if (!bridge.open ||
            cancel.isCancelled ||
            req.headers.value('origin') != null ||
            req.headers.value('host') != '127.0.0.1:${server.port}' ||
            req.headers.value('authorization') != 'Bearer ${bridge.token}') {
          res.statusCode = 403;
          return;
        }
        await check();
        Object? value;
        if (req.method == 'GET' && req.uri.path == '/tools') {
          value = [
            for (final tool in tools)
              {
                'name': tool.name,
                'description': tool.description,
                'inputSchema': tool.inputSchema,
              },
          ];
        } else if (req.method == 'POST' && req.uri.path == '/call') {
          final bytes = <int>[];
          await for (final chunk in req) {
            if (bytes.length + chunk.length > 65536) {
              res.statusCode = 413;
              return;
            }
            bytes.addAll(chunk);
          }
          final call = jsonDecode(utf8.decode(bytes));
          if (call is! Map ||
              call['arguments'] is! Map<String, dynamic> ||
              !byName.containsKey(call['name'])) {
            res.statusCode = 400;
            return;
          }
          if (!bridge.open || cancel.isCancelled) {
            res.statusCode = 410;
            return;
          }
          value = await byName[call['name']]!.call(
            call['arguments'] as Map<String, dynamic>,
          );
          await check();
        } else {
          res.statusCode = 404;
          return;
        }
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(value));
      } catch (_) {
        res.statusCode = 409;
      } finally {
        await res.close().catchError((Object _) {});
      }
    });
    return bridge;
  }

  Future<void> close() async {
    open = false;
    await server.close(force: true);
  }
}

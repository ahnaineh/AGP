import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'pipewire_graph.dart';

final class PipeWireTools {
  PipeWireTools(String? remote, String? runtimeDirectory)
    : remote = remote ?? 'pipewire-0',
      _environment = {
        'PIPEWIRE_AUTOCONNECT': 'false',
        'PIPEWIRE_RUNTIME_DIR': ?runtimeDirectory,
      };

  final String remote;
  final Map<String, String> _environment;

  Future<Process> start(String tool, List<String> arguments) =>
      Process.start(tool, arguments, environment: _environment);

  // Keep the recorder PID stable across exec for graph ownership checks. The
  // shell also covers a host death before setpriv installed the death signal.
  Future<Process> startRecorder(List<String> arguments) => start('setpriv', [
    '--pdeathsig',
    'KILL',
    'sh',
    '-c',
    r'[ "$PPID" = "$1" ] || exit 1; shift; exec "$@"',
    'agp-recorder',
    '$pid',
    'pw-record',
    ...arguments,
  ]);

  Future<PipeWireGraph> graph() async {
    final output = await _run('pw-dump', ['-N', '-r', remote]);
    return PipeWireGraph(utf8.decode(output));
  }

  Future<void> link(Port source, Port input) async {
    await _run('pw-link', ['-r', remote, '-w', '${source.id}', '${input.id}']);
  }

  Future<List<int>> _run(String name, List<String> arguments) async {
    final process = await start(name, arguments);
    process.stderr.drain<void>().ignore();
    final output = <int>[];
    try {
      await Future.wait<void>([
        process.stdout.forEach((chunk) {
          if (output.length + chunk.length > 16 * 1024 * 1024) {
            throw const FormatException('PipeWire command output too large');
          }
          output.addAll(chunk);
        }),
        process.exitCode.then((code) {
          if (code != 0) throw ProcessException(name, const [], '', code);
        }),
      ], eagerError: true).timeout(const Duration(seconds: 4));
      return output;
    } catch (_) {
      if (process.kill(ProcessSignal.sigkill)) await process.exitCode;
      rethrow;
    }
  }
}

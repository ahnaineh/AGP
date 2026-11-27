import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_speech_profiles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final python = Platform.environment['AGP_TEST_PYTHON'];
  test(
    'Windows speech termination stops interpreter descendants',
    () async {
      final root = await Directory.systemTemp.createTemp('agp-process-tree-');
      final ready = File(p.join(root.path, 'ready'));
      final survived = File(p.join(root.path, 'survived'));
      const childCode =
          'import sys,time; from pathlib import Path; '
          'Path(sys.argv[1]).write_text("ready"); time.sleep(2); '
          'Path(sys.argv[2]).write_text("survived")';
      final parentCode =
          'import subprocess,sys; '
          'child=subprocess.Popen([sys._base_executable,"-u","-c",'
          '${jsonEncode(childCode)},sys.argv[1],sys.argv[2]]); '
          'print(child.pid,flush=True); child.wait()';
      final process = await Process.start(python!, [
        '-u',
        '-c',
        parentCode,
        ready.path,
        survived.path,
      ]);
      process.stderr.drain<void>().ignore();
      var terminated = false;
      try {
        expect(
          int.parse(
            await process.stdout
                .transform(utf8.decoder)
                .transform(const LineSplitter())
                .first
                .timeout(const Duration(seconds: 15)),
          ),
          greaterThan(0),
        );
        final watch = Stopwatch()..start();
        while (!await ready.exists()) {
          if (watch.elapsed > const Duration(seconds: 15)) {
            throw StateError('Child did not start');
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await stopLocalSpeechProcess(process);
        terminated = true;
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(
          await survived.exists(),
          isFalse,
          reason: 'The child kept running after its launcher was terminated',
        );
      } finally {
        process.kill(ProcessSignal.sigkill);
        await process.exitCode;
        if (!terminated) {
          // The fixture child has a bounded two-second lifetime. Let it finish
          // before deleting its directory if setup failed before termination.
          await Future<void>.delayed(const Duration(seconds: 3));
        }
        await root.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows || python == null
        ? 'Set AGP_TEST_PYTHON on Windows to exercise real process-tree cleanup.'
        : false,
  );
}

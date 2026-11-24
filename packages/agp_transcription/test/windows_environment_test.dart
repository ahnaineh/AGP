import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test(
    'Windows transport retains OS loading context and excludes private parent values',
    () async {
      final scratch = await Directory.systemTemp.createTemp(
        'agp-windows-environment-',
      );
      addTearDown(() => scratch.delete(recursive: true));
      final executable = p.join(scratch.path, 'environment probe.exe');
      final weights = await File(
        p.join(scratch.path, 'placeholder weights.bin'),
      ).writeAsString('not a model');
      final compilation = await Process.run(Platform.resolvedExecutable, [
        'compile',
        'exe',
        p.absolute('test/support/windows_environment_probe.dart'),
        '-o',
        executable,
      ]);
      expect(compilation.exitCode, 0, reason: compilation.stderr as String);
      final probe = await Process.run(
        executable,
        ['--driver', weights.path, scratch.path],
        environment: {
          'AGP_TRANSCRIPTION_TEST_SECRET': 'synthetic-marker-never-forward',
        },
      );
      expect(probe.exitCode, 0, reason: probe.stderr as String);
      final report = jsonDecode(probe.stdout as String) as Map<String, Object?>;
      expect(report['systemRootPresent'], isTrue);
      expect(report['privateMarkerPresent'], isFalse);
      expect(scratch.listSync().whereType<Directory>(), isEmpty);
    },
    skip: !Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

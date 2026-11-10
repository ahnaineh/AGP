import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';
import 'cli_test.dart' show invoke;

void main() {
  test('replay exports results and refuses artifact overwrite', () async {
    final dir = await Directory.systemTemp.createTemp('agp-replay-cli-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/report.json';
    final args = [
      'replay',
      '--fixture',
      '../../eval/fixtures/launch-history.json',
      '--output',
      path,
      '--engine-revision',
      'test',
    ];
    final result = await invoke(args);
    expect(result.code, 0, reason: result.error);
    final summary = jsonDecode(result.output) as Map;
    expect(summary['questions_completed'], 20);
    expect(summary['semantic_status'], 'ungraded');
    expect(summary['unsupported_steps'], 9);
    final bytes = await File(path).readAsBytes();
    final report = jsonDecode(utf8.decode(bytes)) as Map;
    expect(report['manifest']['engine_revision'], 'test');
    expect(report['manifest']['adapter_provider_calls'], 0);
    expect(report['failures'], isEmpty);
    expect((await invoke(args)).code, 70);
    expect(await File(path).readAsBytes(), bytes);
  });
  test('malformed replay input creates no output artifact', () async {
    final dir = await Directory.systemTemp.createTemp('agp-replay-bad-');
    addTearDown(() => dir.delete(recursive: true));
    final fixture = File('${dir.path}/bad.json');
    await fixture.writeAsString('{}');
    final result = await invoke([
      'replay',
      '--fixture',
      fixture.path,
      '--output',
      '${dir.path}/report.json',
    ]);
    expect(result.code, 65);
    expect(await File('${dir.path}/report.json').exists(), isFalse);
  });
}

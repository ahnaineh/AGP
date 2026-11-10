import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/src/cli.dart';
import 'package:test/test.dart';

Future<({int code, String output, String error})> invoke(
  List<String> args,
) async {
  final out = StreamController<List<int>>();
  final err = StreamController<List<int>>();
  final outText = utf8.decoder.bind(out.stream).join();
  final errText = utf8.decoder.bind(err.stream).join();
  final output = IOSink(out.sink);
  final error = IOSink(err.sink);
  final code = await runCli(args, output: output, error: error);
  await output.close();
  await error.close();
  return (code: code, output: await outText, error: await errText);
}

void main() {
  late Directory directory;
  late String database;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp_cli_');
    database = '${directory.path}/memory.sqlite';
  });
  tearDown(() async => directory.delete(recursive: true));

  test('invalid command and revision fail before database creation', () async {
    final unknown = await invoke(['jobs', '--database', database, '--unknown']);
    expect(unknown.code, 64);
    expect(unknown.output, isEmpty);
    expect(unknown.error, contains('agp_memory'));
    final revision = await invoke([
      'source',
      '--database',
      database,
      '--id',
      's',
      '--revision',
      '-1',
    ]);
    expect(revision.code, 64);
    expect(await File(database).exists(), isFalse);
  });

  test(
    'all fixture records are validated before opening the database',
    () async {
      final fixture = File('${directory.path}/bad.json');
      await fixture.writeAsString(
        jsonEncode({
          'fixture_version': '0.1',
          'meetings': <Object?>[],
          'sources': [
            {'event_id': 'broken'},
          ],
        }),
      );
      final result = await invoke([
        'import-sources',
        '--database',
        database,
        '--fixture',
        fixture.path,
      ]);
      expect(result.code, 65);
      expect(result.error, contains('Malformed input'));
      expect(result.output, isEmpty);
      expect(await File(database).exists(), isFalse);
      await fixture.writeAsString('{');
      expect(
        (await invoke([
          'commit',
          '--database',
          database,
          '--input',
          fixture.path,
        ])).code,
        65,
      );
      expect(await File(database).exists(), isFalse);
    },
  );

  test(
    'fixture import survives restart and ignores scorer-only content',
    () async {
      final fixture = File('${directory.path}/fixture.json');
      await fixture.writeAsString(
        jsonEncode({
          'fixture_version': '0.1',
          'meetings': <Object?>[],
          'sources': [
            {
              'contract_version': '0.1',
              'event_id': 'event1',
              'source_id': 'source1',
              'revision': 1,
              'kind': 'user_message',
              'content': 'Keep this decision.',
              'recorded_at': '2026-11-01T00:00:00Z',
              'ingested_at': '2026-11-01T00:00:01Z',
              'finalized': true,
            },
          ],
          'gold': {'do_not_execute': true},
        }),
      );
      final result = await invoke([
        'import-sources',
        '--database',
        database,
        '--fixture',
        fixture.path,
      ]);
      expect(result.code, 0, reason: result.error);
      expect(jsonDecode(result.output), containsPair('source_only', true));
      final read = await invoke([
        'source',
        '--database',
        database,
        '--id',
        'source1',
      ]);
      expect(read.code, 0, reason: read.error);
      expect(
        (jsonDecode(read.output) as Map)['input']['content'],
        'Keep this decision.',
      );
    },
  );
}

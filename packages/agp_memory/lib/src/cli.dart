import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

import '../agp_memory.dart';

const _usage = '''agp_memory <command> --database PATH [options]
  import-sources --fixture PATH  Import meetings and source events only.
  commit --input PATH            Commit an internal ChangeSet JSON object.
  source --id ID [--revision N]  Read a source snapshot.
  page --id ID [--revision N]    Read a page snapshot.
  jobs                          Inspect durable jobs.
  replay --fixture PATH --output PATH [--engine-revision SHA]
                                Run isolated literal retrieval evaluation. No database argument.
  --help                        Show this help as JSON.
Import replays array order and does not execute gold steps or benchmarks.''';

/// Executes without owning the caller's output streams or terminating the VM.
Future<int> runCli(
  List<String> arguments, {
  required IOSink output,
  required IOSink error,
}) async {
  final parser = ArgParser()..addFlag('help', abbr: 'h', negatable: false);
  for (final command in [
    'import-sources',
    'commit',
    'source',
    'page',
    'jobs',
  ]) {
    final child = ArgParser()
      ..addFlag('help', abbr: 'h', negatable: false)
      ..addOption('database', mandatory: true);
    if (command == 'import-sources') {
      child.addOption('fixture', mandatory: true);
    }
    if (command == 'commit') child.addOption('input', mandatory: true);
    if (command == 'source' || command == 'page') {
      child
        ..addOption('id', mandatory: true)
        ..addOption('revision');
    }
    parser.addCommand(command, child);
  }
  parser.addCommand(
    'replay',
    ArgParser()
      ..addFlag('help', abbr: 'h', negatable: false)
      ..addOption('fixture', mandatory: true)
      ..addOption('output', mandatory: true)
      ..addOption('engine-revision', defaultsTo: 'unknown'),
  );
  late ArgResults options;
  int? revision;
  try {
    final parsed = parser.parse(arguments);
    if (parsed.flag('help') || (parsed.command?.flag('help') ?? false)) {
      output.writeln(jsonEncode({'usage': _usage}));
      return 0;
    }
    if (parsed.command == null || parsed.rest.isNotEmpty) {
      throw FormatException('A supported command is required.');
    }
    options = parsed.command!;
    if (options.rest.isNotEmpty) throw FormatException('Unexpected arguments.');
    if (options.name != 'replay' &&
        options.option('database')!.trim().isEmpty) {
      throw FormatException('Database path must not be empty.');
    }
    if (options.name == 'source' || options.name == 'page') {
      if (options.option('id')!.trim().isEmpty) {
        throw FormatException('Id must not be empty.');
      }
      final raw = options.option('revision');
      revision = raw == null ? null : int.tryParse(raw);
      if (raw != null && (revision == null || revision < 1)) {
        throw FormatException('Revision must be a positive integer.');
      }
    }
  } on FormatException catch (e) {
    error
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }

  if (options.name == 'replay') {
    return _replay(options, output, error);
  }

  // Materialize and validate the complete request before a database is opened.
  List<Meeting> meetings = const [];
  List<SourceInput> sources = const [];
  ChangeSet? change;
  try {
    if (options.name == 'import-sources') {
      final fixture = await _readObject(options.option('fixture')!);
      if (fixture['fixture_version'] != '0.1') {
        throw FormatException('Unsupported fixture version.');
      }
      meetings = (fixture['meetings'] as List)
          .map((value) => Meeting.fromJson(_object(value)))
          .toList();
      sources = (fixture['sources'] as List)
          .map((value) => SourceInput.fromJson(_object(value)))
          .toList();
    } else if (options.name == 'commit') {
      change = ChangeSet.fromJson(await _readObject(options.option('input')!));
    }
  } on FileSystemException catch (e) {
    error.writeln('Unable to read input: ${e.message} (${e.path})');
    return 70;
  } catch (e) {
    error.writeln('Malformed input: $e');
    return 65;
  }

  MemoryStore? store;
  try {
    final database = File(options.option('database')!);
    if (!await database.parent.exists()) {
      throw FileSystemException(
        'Database parent directory does not exist',
        database.parent.path,
      );
    }
    store = MemoryStore.open(database);
    Object? result;
    switch (options.name) {
      case 'import-sources':
        for (final meeting in meetings) {
          await store.putMeeting(meeting);
        }
        for (final source in sources) {
          await store.ingest(source);
        }
        result = {
          'imported': sources.length,
          'sequence': await store.sequence,
          'source_only': true,
        };
      case 'commit':
        result = (await store.commit(change!)).toJson();
      case 'source':
        result = (await store.readSource(
          options.option('id')!,
          revision: revision,
        ))?.toJson();
      case 'page':
        result = (await store.readPage(
          options.option('id')!,
          revision: revision,
        ))?.toJson();
      case 'jobs':
        result = await store.inspectJobs();
    }
    await store.close();
    store = null;
    output.writeln(jsonEncode(result));
    return 0;
  } catch (e) {
    error.writeln('Memory operation failed: $e');
    return 70;
  } finally {
    if (store != null) {
      try {
        await store.close();
      } catch (e) {
        error.writeln('Unable to close database: $e');
      }
    }
  }
}

Map<String, dynamic> _object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw FormatException('Expected a JSON object.');
  }
  return value;
}

Future<Map<String, dynamic>> _readObject(String path) async =>
    _object(jsonDecode(await File(path).readAsString()));

Future<int> _replay(ArgResults options, IOSink output, IOSink error) async {
  late ReplayFixture fixture;
  final outputPath = options.option('output')!;
  if (outputPath.trim().isEmpty) {
    error.writeln('Output path must not be empty.');
    return 64;
  }
  try {
    fixture = ReplayFixture.parse(
      await File(options.option('fixture')!).readAsString(),
    );
  } on FileSystemException {
    error.writeln('Unable to read replay fixture.');
    return 70;
  } catch (_) {
    error.writeln('Malformed replay fixture.');
    return 65;
  }
  try {
    // Never overwrite the input fixture or a previous run artifact.
    final destination = File(outputPath);
    await destination.parent.create(recursive: true);
    await destination.create(exclusive: true);
    final result =
        await ReplayRunner(
          adapter: lexicalReplayAdapter,
          adapterId: 'literal-token-v1',
        ).run(
          fixture,
          config: {'max_calls': 100},
          engineRevision: options.option('engine-revision')!,
        );
    await result.export(destination);
    final report = result.toJson();
    final questions = report['questions'] as List;
    final steps = report['steps'] as List;
    final failures = report['failures'] as List;
    output.writeln(
      jsonEncode({
        'status': failures.isEmpty ? 'completed_with_limitations' : 'failed',
        'questions_completed': questions
            .where((q) => (q as Map)['status'] == 'completed')
            .length,
        'questions_failed': questions
            .where((q) => (q as Map)['status'] == 'failed')
            .length,
        'unsupported_steps': steps
            .where((s) => (s as Map)['status'] == 'unsupported')
            .length,
        'semantic_status': 'ungraded',
        'report': destination.path,
      }),
    );
    return failures.isEmpty ? 0 : 1;
  } catch (_) {
    error.writeln('Replay failed or output path already exists.');
    return 70;
  }
}

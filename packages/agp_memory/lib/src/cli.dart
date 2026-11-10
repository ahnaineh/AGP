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
    if (options.option('database')!.trim().isEmpty) {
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

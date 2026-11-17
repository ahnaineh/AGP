import 'dart:convert';
import 'dart:io';
import 'package:agp_memory/agp_memory.dart';
import 'package:args/args.dart';
import 'synthetic_encoder.dart';

Future<void> main(List<String> args) async {
  final options =
      (ArgParser()
            ..addOption('output', mandatory: true)
            ..addOption('engine-revision', defaultsTo: 'unknown'))
          .parse(args);
  final directory = Directory(options.option('output')!);
  // Keep experiments immutable and preserve previously published artifacts.
  if (await directory.exists()) {
    throw StateError('Output directory already exists');
  }
  await directory.create(recursive: true);
  final fixture = ReplayFixture.parse(
    await File('../../eval/fixtures/hybrid-retrieval.json').readAsString(),
  );
  final encoder = SyntheticEncoder();
  final summaries = <Map<String, Object?>>[];
  for (final mode in RetrievalMode.values) {
    final result = await ReplayRunner(
      adapterId: '${mode.name}-top1-synthetic-v1',
      encoder: mode == RetrievalMode.lexical ? null : encoder,
      adapter: retrievalReplayAdapter(mode: mode, encoder: encoder, limit: 1),
    ).run(fixture, engineRevision: options.option('engine-revision')!);
    await result.export(File('${directory.path}/${mode.name}.json'));
    final questions = (result.json['questions'] as List)
        .cast<Map<String, dynamic>>();
    final positives = questions
        .where((q) => (q['evidence_group_count'] as int? ?? 0) > 0)
        .toList();
    summaries.add({
      'mode': mode.name,
      'questions': questions.length,
      'labelled_positive_questions': positives.length,
      'sufficient_evidence_at_1': positives
          .where((q) => q['sufficient_evidence'] == true)
          .length,
      'citations': questions.fold<int>(
        0,
        (n, q) => n + (q['citation_count'] as int? ?? 0),
      ),
      'valid_citations': questions.fold<int>(
        0,
        (n, q) => n + (q['valid_citation_count'] as int? ?? 0),
      ),
      'failures': (result.json['failures'] as List).length,
      'elapsed_us': result.json['elapsed_us'],
    });
  }
  final summary = {
    'fixture_hash': fixture.hash,
    'engine_revision': options.option('engine-revision'),
    'embedding_profile_id': encoder.profile.id,
    'limit': 1,
    'provider_calls': 0,
    'model_downloads': 0,
    'semantic_grading': 'ungraded',
    'mechanics_only': true,
    'runtime': Platform.version,
    'os': Platform.operatingSystem,
    'processors': Platform.numberOfProcessors,
    'observed_rss_bytes': ProcessInfo.currentRss,
    'variants': summaries,
  };
  await File(
    '${directory.path}/summary.json',
  ).writeAsString(const JsonEncoder.withIndent('  ').convert(summary));
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(summary));
  if (summaries.any((s) => s['failures'] != 0)) exitCode = 1;
}

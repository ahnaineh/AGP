import 'dart:convert';
import 'dart:io';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:agp_local_embeddings/src/native/tokenizer.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Usage: dart run tool/native_probe.dart <app-model-dir>');
    exitCode = 64;
    return;
  }
  final root = Directory(args.single);
  final samples = <({String formatted, int count, List<double>? vector})>[];
  final rss = {'before_open': ProcessInfo.currentRss};
  final startup = Stopwatch()..start();
  final queue = await openNativeE5(root);
  final startupUs = startup.elapsedMicroseconds;
  rss['after_open'] = ProcessInfo.currentRss;
  late final Map<String, int> short, boundary;
  try {
    for (final mode in E5Mode.values) {
      for (final text in [
        '',
        'Can we launch on Friday?',
        'متى نطلق المنتج؟',
        'Friday الجمعة 尾 😀👩‍💻 e\u0301',
        'hello\u0000tail',
        ' \t\n  A \r\n\u00a0B ',
        'query: passage: <s> <pad> </s> <unk> <mask>',
        for (final repeats in [507, 508, 509, 510])
          List.filled(repeats, ' x').join(),
      ]) {
        final formatted = e5Text(text, mode);
        final count = await queue.countPrepared(formatted);
        List<double>? vector;
        if (count <= 512) {
          vector = await queue.encode(text, mode);
        } else {
          try {
            await queue.encode(text, mode);
            throw StateError('E5 worker admitted more than 512 tokens');
          } on RangeError {
            // The tokenizer still reports the full, untruncated count.
          }
        }
        samples.add((formatted: formatted, count: count, vector: vector));
      }
    }
    short = await _timings(queue, 'Can we launch on Friday?', 30, 11);
    boundary = await _timings(queue, List.filled(507, ' x').join(), 15, 512);
    rss['after_workload'] = ProcessInfo.currentRss;
  } finally {
    await queue.dispose();
  }
  rss['after_dispose'] = ProcessInfo.currentRss;
  final reopened = await openNativeE5(root);
  try {
    await reopened.encode('second session', E5Mode.query);
  } finally {
    await reopened.dispose();
  }
  rss['after_reopen_and_dispose'] = ProcessInfo.currentRss;
  rss['peak_through_reopen'] = ProcessInfo.maxRss;

  // Load a separate tokenizer only after measuring the production worker.
  final bundle = await DesktopX64E5Bundle.verifyInstalled(root);
  final tokenizer = NativeE5Tokenizer(
    bundle.paths[E5ArtifactRole.tokenizerLibrary]!,
    bundle.paths[E5ArtifactRole.tokenizer]!,
  );
  try {
    final rows = <Map<String, Object?>>[];
    for (final sample in samples) {
      final watch = Stopwatch()..start();
      final ids = tokenizer.tokenize(sample.formatted);
      final tokenizationUs = watch.elapsedMicroseconds;
      if (sample.count != ids.length) {
        throw StateError(
          'E5 worker token count differed from native tokenizer',
        );
      }
      rows.add({
        'formatted': sample.formatted,
        'ids': ids,
        'tokenization_us': tokenizationUs,
        'vector': sample.vector,
      });
    }
    stdout.writeln(
      jsonEncode({
        'install': bundle.directory,
        'model': bundle.paths[E5ArtifactRole.model]!,
        'startup_us': startupUs,
        'short_us': short,
        'boundary_us': boundary,
        'process_rss_bytes': rss,
        'samples': rows,
      }),
    );
  } finally {
    tokenizer.dispose();
  }
}

Future<Map<String, int>> _timings(
  E5EncodingQueue queue,
  String text,
  int repetitions,
  int expectedTokens,
) async {
  if (await queue.countPrepared(e5Text(text, E5Mode.query)) != expectedTokens) {
    throw StateError('Unexpected E5 benchmark token count');
  }
  await queue.encode(text, E5Mode.query);
  final times = <int>[];
  for (var i = 0; i < repetitions; i++) {
    final watch = Stopwatch()..start();
    await queue.encode(text, E5Mode.query);
    times.add(watch.elapsedMicroseconds);
  }
  times.sort();
  return {
    'n': repetitions,
    'tokens': expectedTokens,
    'p50': times[(repetitions * .50).ceil() - 1],
    'p95': times[(repetitions * .95).ceil() - 1],
  };
}

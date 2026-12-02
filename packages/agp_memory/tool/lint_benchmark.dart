// Offline checks for a benchmark before any system is run on it.
//
//   dart run tool/lint_benchmark.dart ../../eval/benchmarks/larkspur [--max-overlap 0.5]
//
// - Corpus and question counts by split and category.
// - Lexical overlap: the share of a question's content words that appear near
//   its gold evidence. High overlap means keyword search can match the
//   question's wording directly; paraphrase and needle questions above
//   --max-overlap are flagged.
// - Abstention: for each abstention question, the corpus windows sharing the
//   most content words with it, to check by hand that the answer is absent.
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';

const _stop = {
  'the',
  'and',
  'for',
  'are',
  'was',
  'were',
  'did',
  'does',
  'what',
  'which',
  'who',
  'whom',
  'when',
  'where',
  'why',
  'how',
  'that',
  'this',
  'with',
  'from',
  'our',
  'we',
  'you',
  'they',
  'their',
  'there',
  'have',
  'has',
  'had',
  'been',
  'any',
  'all',
  'about',
  'into',
  'over',
  'after',
  'before',
  'than',
  'then',
  'its',
  'it',
  'is',
  'be',
  'to',
  'of',
  'in',
  'on',
  'at',
  'by',
  'or',
  'an',
  'a',
  'as',
  'do',
  'so',
  'if',
  'not',
  'no',
  'yes',
  'can',
  'could',
  'would',
  'should',
  'will',
  'many',
  'much',
  'more',
  'most',
  'last',
  'first',
  'end',
  'up',
  'out',
  'ever',
  'still',
  'now',
  'currently',
  'current',
  'final',
  'finally',
  'time',
  'times',
  'say',
  'said',
  'tell',
  'me',
  'us',
  'get',
  'got',
};

const _frenchStop = {
  'avec',
  'aux',
  'cette',
  'dans',
  'des',
  'elle',
  'est',
  'les',
  'leur',
  'leurs',
  'nous',
  'ont',
  'par',
  'pas',
  'pour',
  'quand',
  'que',
  'quel',
  'quelle',
  'quels',
  'qui',
  'sans',
  'son',
  'sont',
  'une',
  'vous',
};

const _arabicStop = {
  'أنا',
  'إذا',
  'إلى',
  'على',
  'اللي',
  'الذي',
  'تبع',
  'حتى',
  'التي',
  'شو',
  'كيف',
  'ليش',
  'كان',
  'كانت',
  'مع',
  'عند',
  'ولا',
  'وين',
};

Set<String> _content(String text, String? language) {
  final stop = switch (language) {
    'ar' => _arabicStop,
    'fr' => _frenchStop,
    _ => _stop,
  };
  return {
    for (final word in words(text))
      if (word.length >= 3 && !stop.contains(word))
        if (language == null || language == 'en') _englishStem(word) else word,
  };
}

String _englishStem(String w) {
  for (final suffix in ['ing', 'ed', 'es', 's']) {
    if (w.length > suffix.length + 3 && w.endsWith(suffix)) {
      return w.substring(0, w.length - suffix.length);
    }
  }
  return w;
}

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: lint_benchmark.dart DIR [--max-overlap 0.5]');
    exit(64);
  }
  final i = args.indexOf('--max-overlap');
  final maxOverlap = i >= 0 ? double.parse(args[i + 1]) : 0.5;
  final b = await Benchmark.load(Directory(args.first));
  final corpus = {
    for (final m in b.meetings) m.meeting.id: normalizeForMatch(m.transcript),
  };

  final chars = b.meetings.fold<int>(0, (s, m) => s + m.transcript.length);
  stdout.writeln(
    '${b.id}: ${b.meetings.length} meetings, $chars characters, '
    '${b.questions.length} questions',
  );
  final counts = <String, Map<String, int>>{};
  for (final q in b.questions) {
    (counts[q.category] ??= {})[q.split] =
        (counts[q.category]![q.split] ?? 0) + 1;
  }
  for (final e
      in counts.entries.toList()..sort((a, b) => a.key.compareTo(b.key))) {
    stdout.writeln(
      '  ${e.key.padRight(24)} dev ${e.value['dev'] ?? 0}  test ${e.value['test'] ?? 0}',
    );
  }

  final tagged = b.questions.where((q) => q.queryLanguage != null).toList();
  if (tagged.isNotEmpty) {
    if (tagged.length != b.questions.length) {
      throw const FormatException('Language labels must cover all questions');
    }
    final slices = <String, Map<String, int>>{};
    for (final q in tagged) {
      for (final group in q.evidence) {
        for (final phrase in group) {
          if (!b.meetings.any((m) => m.transcript.contains(phrase))) {
            throw FormatException(
              'Question ${q.id}: evidence must be verbatim',
            );
          }
        }
      }
      for (final slice in q.retrievalSlices()) {
        final splits = slices.putIfAbsent(slice, () => {});
        splits.update(q.split, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    stdout.writeln('\nLanguage slices (answerable):');
    for (final slice in slices.keys.toList()..sort()) {
      final splits = slices[slice]!;
      stdout.writeln(
        '  ${slice.padRight(24)} dev ${splits['dev'] ?? 0}  test ${splits['test'] ?? 0}',
      );
    }
  }

  stdout.writeln('\nLexical overlap with gold evidence (±400 characters):');
  final byCategory = <String, List<double>>{};
  final flagged = <String>[];
  for (final q in b.questions) {
    if (q.expectAbstain) continue;
    final query = _content(q.query, q.queryLanguage);
    if (query.isEmpty) continue;
    var best = 0.0;
    for (final group in q.evidence) {
      final near = <String>{};
      for (final phrase in group) {
        final needle = normalizeForMatch(phrase);
        for (final text in corpus.values) {
          final at = text.indexOf(needle);
          if (at < 0) continue;
          final from = (at - 400).clamp(0, text.length);
          final to = (at + needle.length + 400).clamp(0, text.length);
          near.addAll(_content(text.substring(from, to), q.queryLanguage));
        }
      }
      final overlap = query.intersection(near).length / query.length;
      if (overlap > best) best = overlap;
    }
    (byCategory[q.category] ??= []).add(best);
    if ((q.category == 'paraphrase_fact' || q.category == 'needle') &&
        best > maxOverlap) {
      flagged.add(
        '  ${q.id} (${q.category}) ${(best * 100).round()}%  ${q.query}',
      );
    }
  }
  for (final e
      in byCategory.entries.toList()..sort((a, b) => a.key.compareTo(b.key))) {
    final mean = e.value.reduce((a, b) => a + b) / e.value.length;
    stdout.writeln('  ${e.key.padRight(24)} mean ${(mean * 100).round()}%');
  }
  stdout.writeln(
    flagged.isEmpty
        ? '  No paraphrase or needle question above ${(maxOverlap * 100).round()}%.'
        : 'Above ${(maxOverlap * 100).round()}%, rewrite:\n${flagged.join('\n')}',
  );

  stdout.writeln(
    '\nAbstention questions: closest corpus windows (check by hand)',
  );
  for (final q in b.questions.where((q) => q.expectAbstain)) {
    final query = _content(q.query, q.queryLanguage);
    stdout.writeln('  ${q.id} ${q.query}');
    final hits = <(int, String, String)>[];
    for (final MapEntry(key: id, value: text) in corpus.entries) {
      final ws = text.split(' ');
      for (var s = 0; s < ws.length; s += 30) {
        final window = ws.sublist(s, (s + 60).clamp(0, ws.length)).join(' ');
        final score = query
            .intersection(_content(window, q.queryLanguage))
            .length;
        if (score > 0) hits.add((score, id, window));
      }
    }
    hits.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (score, id, window) in hits.take(2)) {
      stdout.writeln('    $score/${query.length} $id: $window');
    }
  }
}

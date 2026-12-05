import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'desktop_speech_provider.dart' show SpeechWord;

/// A name, product, acronym or piece of jargon the user wants spelled one
/// way. [soundsLike] is how it tends to come out when misheard, such as
/// "lark spur" for "Larkspur".
typedef VocabularyTerm = ({String term, String? soundsLike});

/// The most terms the list keeps. Every engine below accepts at least this
/// many before its own token budget applies.
const maxVocabularyTerms = 200;

/// ElevenLabs allows 50 characters per key term; Speechmatics ignores
/// phrases over six words. Both limits suit names and short phrases.
const maxVocabularyTermLength = 50;
const maxVocabularyTermWords = 5;

/// Deepgram allows 500 key term tokens per request. Keep a margin because
/// the count here is an estimate.
const deepgramKeytermTokenBudget = 450;

/// Prompt-based engines (Whisper, OpenAI-style APIs) keep 224 prompt
/// tokens. Leave room for the engine's own context.
const promptVocabularyTokenBudget = 120;

class VocabularyFailure implements Exception {
  const VocabularyFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

final _unsupported = RegExp(r'[<>{}\[\]\\\x00-\x1f\x7f]');

/// Trims and collapses spaces, or explains why [raw] cannot be a term.
String cleanVocabularyText(String raw, {String what = 'A term'}) {
  final text = raw.trim().split(RegExp(r'\s+')).join(' ');
  if (text.isEmpty) throw VocabularyFailure('$what cannot be empty.');
  if (text.length > maxVocabularyTermLength) {
    throw VocabularyFailure(
      '$what can be at most $maxVocabularyTermLength characters.',
    );
  }
  if (text.split(' ').length > maxVocabularyTermWords) {
    throw VocabularyFailure(
      '$what can be at most $maxVocabularyTermWords words.',
    );
  }
  if (_unsupported.hasMatch(text)) {
    throw VocabularyFailure('$what cannot contain < > { } [ ] or \\.');
  }
  return text;
}

/// A rough, deliberately high token count for speech-provider limits.
/// Latin text is about four characters a token; other scripts, such as
/// Arabic, can be a token every one or two characters.
int estimateSpeechTokens(String text) {
  var tokens = 0;
  for (final word in text.split(RegExp(r'\s+'))) {
    if (word.isEmpty) continue;
    final ascii = word.runes.where((rune) => rune < 0x80).length;
    final other = word.runes.length - ascii;
    tokens += max(1, (ascii / 4).ceil() + other);
  }
  return tokens;
}

/// Deepgram Nova-3 `keyterm` values, in list order, within its token limit.
List<String> deepgramKeyterms(List<VocabularyTerm> terms) {
  final out = <String>[];
  var used = 0;
  for (final item in terms) {
    final cost = estimateSpeechTokens(item.term);
    if (used + cost > deepgramKeytermTokenBudget) break;
    used += cost;
    out.add(item.term);
  }
  return out;
}

/// Speechmatics `additional_vocab` entries. Aliases become `sounds_like`.
List<Map<String, Object>> speechmaticsVocabulary(List<VocabularyTerm> terms) =>
    [
      for (final item in terms.take(1000))
        {
          'content': item.term,
          if (item.soundsLike case final alias?) 'sounds_like': [alias],
        },
    ];

/// A short prompt for engines that take free text, within their budget.
String? vocabularyPrompt(List<VocabularyTerm> terms) {
  final picked = <String>[];
  for (final item in terms) {
    final candidate = 'Vocabulary: ${[...picked, item.term].join(', ')}.';
    if (estimateSpeechTokens(candidate) > promptVocabularyTokenBudget) break;
    picked.add(item.term);
  }
  return picked.isEmpty ? null : 'Vocabulary: ${picked.join(', ')}.';
}

/// Lowercase, without surrounding punctuation or Arabic diacritics.
String _matchKey(String word) => word
    .toLowerCase()
    .replaceAll(RegExp('[ً-ٰٟـ]'), '')
    .replaceAll(RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true), '');

final _leading = RegExp(r'^[^\p{L}\p{N}]*', unicode: true);
final _trailing = RegExp(r'[^\p{L}\p{N}]*$', unicode: true);

/// Whether a term's spelling is unusual enough to restore when an engine
/// gets only the letter case wrong: "iPhone", "EECE", "503P". Plain names
/// such as "Will" are left alone so ordinary words keep their case.
bool _distinctiveCase(String term) => term
    .split(' ')
    .any(
      (word) =>
          word.contains(RegExp(r'\p{N}', unicode: true)) ||
          (word.length > 1 &&
              word.substring(1).contains(RegExp(r'\p{Lu}', unicode: true))),
    );

/// Rewrites misheard aliases as their terms, and restores the case of
/// distinctive terms. Words from an alias are merged into one word that
/// keeps the first start and the last end. Only words from one speaker
/// are merged.
///
/// A multi-word alias never spans a speech boundary: a speaker change, a
/// pause over [maxAliasPause], a word that ends a sentence, or one of
/// [breaks] (seconds where the audio was cut, such as a capture gap).
List<SpeechWord> applyVocabulary(
  List<SpeechWord> words,
  List<VocabularyTerm> terms, {
  List<double> breaks = const [],
}) {
  if (terms.isEmpty || words.isEmpty) return words;
  final patterns = <(List<String>, String)>[];
  for (final item in terms) {
    if (item.soundsLike case final alias?) {
      patterns.add((alias.split(' ').map(_matchKey).toList(), item.term));
    }
    if (_distinctiveCase(item.term)) {
      patterns.add((item.term.split(' ').map(_matchKey).toList(), item.term));
    }
  }
  patterns.removeWhere((pattern) => pattern.$1.any((key) => key.isEmpty));
  if (patterns.isEmpty) return words;
  // Longest first, so "lark spur" wins over "lark".
  patterns.sort((a, b) => b.$1.length.compareTo(a.$1.length));
  final keys = [for (final word in words) _matchKey(word.text)];
  final out = <SpeechWord>[];
  var i = 0;
  outer:
  while (i < words.length) {
    for (final (pattern, term) in patterns) {
      final end = i + pattern.length;
      if (end > words.length) continue;
      var match = true;
      for (var k = 0; k < pattern.length && match; k++) {
        match =
            keys[i + k] == pattern[k] &&
            (k == 0 || _joined(words[i + k - 1], words[i + k], breaks));
      }
      if (!match) continue;
      final first = words[i], last = words[end - 1];
      final before = _leading.stringMatch(first.text) ?? '';
      final after = _trailing.stringMatch(last.text) ?? '';
      out.add((
        start: first.start,
        end: last.end,
        text: '$before$term$after',
        speaker: first.speaker,
        overlap: words.sublist(i, end).any((word) => word.overlap),
        language: first.language,
      ));
      i = end;
      continue outer;
    }
    out.add(words[i]);
    i++;
  }
  return out;
}

/// Longer silences usually separate phrases, not syllables of one name.
const maxAliasPause = 0.5;

final _sentenceEnd = RegExp(r'[.!?؟…。]["”’)\]]*$');

/// Whether [next] continues the same stretch of speech as [previous].
bool _joined(SpeechWord previous, SpeechWord next, List<double> breaks) =>
    previous.speaker == next.speaker &&
    next.start - previous.end <= maxAliasPause &&
    !_sentenceEnd.hasMatch(previous.text) &&
    !breaks.any((at) => at > previous.start && at <= next.start);

/// The user's custom transcription vocabulary, saved in the workspace.
class TranscriptionVocabulary extends ChangeNotifier {
  TranscriptionVocabulary(Directory workspace)
    : _file = File(p.join(workspace.path, fileName));

  static const fileName = 'transcription-vocabulary-v1.json';
  final File _file;
  List<VocabularyTerm> _terms = const [];
  String? loadError;

  List<VocabularyTerm> get terms => _terms;

  Future<void> load() async {
    try {
      if (!await _file.exists()) return;
      if (await _file.length() > 256 * 1024) throw const FormatException();
      final data = jsonDecode(await _file.readAsString());
      if (data case {'version': 1, 'terms': final List<Object?> rows}) {
        final terms = <VocabularyTerm>[];
        for (final row in rows) {
          if (row case {'term': final String term}) {
            final alias = row['soundsLike'];
            if (alias != null && alias is! String) {
              throw const FormatException();
            }
            terms.add(_checked(terms, term, alias as String?));
          } else {
            throw const FormatException();
          }
        }
        _terms = List.unmodifiable(terms);
        loadError = null;
        notifyListeners();
      } else {
        throw const FormatException();
      }
    } catch (_) {
      loadError =
          'The saved vocabulary is unreadable. Repair or move '
          '$fileName before changing it.';
      notifyListeners();
    }
  }

  VocabularyTerm _checked(
    List<VocabularyTerm> others,
    String rawTerm,
    String? rawAlias,
  ) {
    final term = cleanVocabularyText(rawTerm);
    final alias = rawAlias == null || rawAlias.trim().isEmpty
        ? null
        : cleanVocabularyText(rawAlias, what: 'Sounds like');
    final key = term.toLowerCase();
    if (others.any((item) => item.term.toLowerCase() == key)) {
      throw VocabularyFailure('"$term" is already in the list.');
    }
    if (others.length >= maxVocabularyTerms) {
      throw const VocabularyFailure(
        'The list is full. Remove a term to add another.',
      );
    }
    // An alias spelled like the term adds nothing.
    return (term: term, soundsLike: alias?.toLowerCase() == key ? null : alias);
  }

  Future<void> add(String term, {String? soundsLike}) =>
      _change((terms) => terms..add(_checked(terms, term, soundsLike)));

  /// Replaces the term spelled [original]. Terms are found by spelling, not
  /// position, so earlier queued changes cannot point this at another term.
  Future<void> replace(String original, String term, {String? soundsLike}) =>
      _change((terms) {
        final index = _indexOf(terms, original);
        final others = [...terms]..removeAt(index);
        terms[index] = _checked(others, term, soundsLike);
        return terms;
      });

  Future<void> remove(String term) => _change((terms) {
    final index = terms.indexWhere(
      (item) => item.term.toLowerCase() == term.toLowerCase(),
    );
    // Already gone, for example removed twice in a row.
    if (index >= 0) terms.removeAt(index);
    return terms;
  });

  int _indexOf(List<VocabularyTerm> terms, String term) {
    final index = terms.indexWhere(
      (item) => item.term.toLowerCase() == term.toLowerCase(),
    );
    if (index < 0) {
      throw VocabularyFailure('"$term" is no longer in the list.');
    }
    return index;
  }

  /// Adds every term that is valid and new; returns how many were added.
  Future<int> addAll(Iterable<String> candidates) async {
    var added = 0;
    await _change((terms) {
      for (final candidate in candidates) {
        try {
          terms.add(_checked(terms, candidate, null));
          added++;
        } on VocabularyFailure {
          // Duplicates and invalid suggestions are skipped.
        }
      }
      return terms;
    });
    return added;
  }

  Future<void> _queue = Future.value();

  /// Runs changes one at a time. Each edit starts from the list the previous
  /// change saved, so quick changes in a row never drop a term.
  Future<void> _change(
    List<VocabularyTerm> Function(List<VocabularyTerm>) edit,
  ) {
    final run = _queue.then((_) => _apply(edit));
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<void> _apply(
    List<VocabularyTerm> Function(List<VocabularyTerm>) edit,
  ) async {
    if (loadError case final error?) throw VocabularyFailure(error);
    final next = List<VocabularyTerm>.unmodifiable(edit([..._terms]));
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'version': 1,
        'terms': [
          for (final item in next)
            {'term': item.term, 'soundsLike': ?item.soundsLike},
        ],
      }),
      flush: true,
    );
    await temp.rename(_file.path);
    _terms = next;
    notifyListeners();
  }
}

const _commonCapitalized = {
  'a',
  'an',
  'and',
  'are',
  'as',
  'at',
  'be',
  'but',
  'by',
  'can',
  'do',
  'for',
  'from',
  'has',
  'have',
  'he',
  'her',
  'his',
  'i',
  'if',
  'in',
  'is',
  'it',
  'its',
  'me',
  'my',
  'no',
  'not',
  'of',
  'on',
  'or',
  'our',
  'she',
  'so',
  'that',
  'the',
  'their',
  'they',
  'this',
  'to',
  'we',
  'when',
  'with',
  'you',
  'your',
  'call',
  'meeting',
  'sync',
  'weekly',
  'daily',
  'review',
  'notes',
  'update',
  'standup',
  'chat',
  'catch',
  'up',
  'kickoff',
  'planning',
  'team',
  'prefers',
  'likes',
  'works',
  'uses',
  'wants',
  'always',
  'never',
  'usually',
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
  'today',
  'tomorrow',
  'yesterday',
  'untitled',
  'recording',
  'new',
  'user',
  'project',
  'please',
  'prefer',
  'use',
  'don’t',
  "don't",
  'also',
};

/// Names, acronyms and codes worth suggesting from [texts], most frequent
/// first, leaving out terms already in [existing].
///
/// A suggestion is a run of capitalized words ("Larkspur", "Aseel Haddad"),
/// an acronym ("EECE"), or a code with digits next to it ("EECE 503P").
/// Arabic has no capitals, so Arabic names are not suggested.
List<String> suggestVocabulary(
  Iterable<String> texts, {
  Iterable<String> existing = const [],
  int limit = 30,
}) {
  final skip = {for (final term in existing) term.toLowerCase()};
  final counts = <String, int>{};
  final order = <String, int>{};
  final word = RegExp(r"[\p{L}\p{N}][\p{L}\p{N}'’.-]*", unicode: true);
  bool notable(String token) {
    final bare = token.replaceAll(RegExp(r"['’.-]+$"), '');
    if (bare.length < 2 || _commonCapitalized.contains(bare.toLowerCase())) {
      return false;
    }
    final first = bare[0];
    return RegExp(r'\p{Lu}', unicode: true).hasMatch(first) ||
        (RegExp(r'\p{N}', unicode: true).hasMatch(bare) &&
            RegExp(r'\p{L}', unicode: true).hasMatch(bare));
  }

  for (final text in texts) {
    final run = <String>[];
    void flush() {
      if (run.isNotEmpty) {
        final phrase = run.take(maxVocabularyTermWords).join(' ');
        if (phrase.length <= maxVocabularyTermLength &&
            !skip.contains(phrase.toLowerCase())) {
          counts[phrase] = (counts[phrase] ?? 0) + 1;
          order.putIfAbsent(phrase, () => order.length);
        }
      }
      run.clear();
    }

    var previousEnd = 0;
    for (final match in word.allMatches(text)) {
      final gap = text.substring(previousEnd, match.start);
      // A run continues across single spaces only.
      if (gap.trim().isNotEmpty || gap.length > 1) flush();
      previousEnd = match.end;
      final token = match[0]!.replaceAll(RegExp(r"['’.-]+$"), '');
      if (notable(token)) {
        run.add(token);
      } else {
        flush();
      }
    }
    flush();
  }
  final ranked = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : order[a]!.compareTo(order[b]!);
    });
  return ranked.take(limit).toList();
}

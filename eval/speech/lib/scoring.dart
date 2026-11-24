import 'dart:math' as math;

import 'package:agp_transcription/agp_transcription.dart';

typedef ReferenceSegment = ({String text, int startMs, int endMs});

final _word = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);
final _arabicDecorations = RegExp(r'[\u0640\u064B-\u0652\u0670]');

List<String> words(String text) => _word
    .allMatches(text.toLowerCase().replaceAll(_arabicDecorations, ''))
    .map((match) => match.group(0)!)
    .toList();

/// Levenshtein distance using one row of workspace.
int editDistance(List<Object> reference, List<Object> hypothesis) {
  var previous = List<int>.generate(hypothesis.length + 1, (i) => i);
  for (var i = 0; i < reference.length; i++) {
    final next = <int>[i + 1];
    for (var j = 0; j < hypothesis.length; j++) {
      final substitution =
          previous[j] + (reference[i] == hypothesis[j] ? 0 : 1);
      final insertion = next[j] + 1;
      final deletion = previous[j + 1] + 1;
      next.add(math.min(substitution, math.min(insertion, deletion)));
    }
    previous = next;
  }
  return previous.last;
}

final class SpeechScore {
  const SpeechScore({
    required this.wordErrors,
    required this.referenceWords,
    required this.characterErrors,
    required this.referenceCharacters,
    required this.termsFound,
    required this.termsExpected,
    required this.timestampPairs,
    required this.timestampReferences,
    required this.absoluteTimestampErrorMs,
  });

  final int wordErrors;
  final int referenceWords;
  final int characterErrors;
  final int referenceCharacters;
  final int termsFound;
  final int termsExpected;
  final int timestampPairs;
  final int timestampReferences;
  final int absoluteTimestampErrorMs;

  Map<String, Object?> toJson() => {
    'wordErrors': wordErrors,
    'referenceWords': referenceWords,
    'wer': referenceWords == 0 ? null : wordErrors / referenceWords,
    'insertedWordsOnEmptyReference': referenceWords == 0 ? wordErrors : null,
    'characterErrors': characterErrors,
    'referenceCharacters': referenceCharacters,
    'cer': referenceCharacters == 0
        ? null
        : characterErrors / referenceCharacters,
    'termsFound': termsFound,
    'termsExpected': termsExpected,
    'timestampPairs': timestampPairs,
    'timestampReferences': timestampReferences,
    'meanAbsoluteBoundaryErrorMs': timestampPairs == 0
        ? null
        : absoluteTimestampErrorMs / (timestampPairs * 2),
  };
}

SpeechScore scoreSpeech(
  List<ReferenceSegment> reference,
  List<TranscriptSegment> hypothesis,
  List<String> terms,
) {
  final expectedSegments = reference
      .map((segment) => words(segment.text))
      .toList();
  final actualSegments = hypothesis
      .map((segment) => words(segment.text))
      .toList();
  final expected = expectedSegments.expand((segment) => segment).toList();
  final actual = actualSegments.expand((segment) => segment).toList();
  final expectedCharacters = expected.join().runes.toList();
  final actualCharacters = actual.join().runes.toList();

  var timestampPairs = 0;
  var boundaryError = 0;
  var nextHypothesis = 0;
  for (var i = 0; i < reference.length; i++) {
    final found = actualSegments.indexWhere(
      (candidate) => candidate.join(' ') == expectedSegments[i].join(' '),
      nextHypothesis,
    );
    if (found < 0) continue;
    final actual = hypothesis[found];
    timestampPairs++;
    boundaryError +=
        (reference[i].startMs - actual.startMs).abs() +
        (reference[i].endMs - actual.endMs).abs();
    nextHypothesis = found + 1;
  }

  final actualPhrase = ' ${actual.join(' ')} ';
  return SpeechScore(
    wordErrors: editDistance(expected, actual),
    referenceWords: expected.length,
    characterErrors: editDistance(expectedCharacters, actualCharacters),
    referenceCharacters: expectedCharacters.length,
    termsFound: terms.where((term) {
      final phrase = words(term);
      return phrase.isNotEmpty &&
          actualPhrase.contains(' ${phrase.join(' ')} ');
    }).length,
    termsExpected: terms.length,
    timestampPairs: timestampPairs,
    timestampReferences: reference.length,
    absoluteTimestampErrorMs: boundaryError,
  );
}

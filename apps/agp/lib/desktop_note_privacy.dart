final _sentenceBreak = RegExp(r'[\r\n]+|[.!?…؟。！？]+(?=\s|$|["”’»])');
final _word = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);
final _endsInSpace = RegExp(r'\s$');
final _separator = RegExp(r'[.,!?…؟。！？;:"”’»\s]+');

/// Removes complete transcript sentences, even inside a quote or alongside
/// new note text. Compare words while keeping the note's remaining formatting.
final class TranscriptQuoteScrubber {
  TranscriptQuoteScrubber(Iterable<String> transcripts) {
    for (final text in transcripts) {
      for (final sentence in text.split(_sentenceBreak)) {
        final words = _word
            .allMatches(sentence.toLowerCase())
            .map((match) => match.group(0)!)
            .toList();
        if (words.isNotEmpty) {
          (_sentences[words.first] ??= {}).add(words.join(' '));
        }
      }
    }
  }

  final _sentences = <String, Set<String>>{};

  String scrub(String text) {
    final tokens = _word.allMatches(text).toList();
    final words = [for (final token in tokens) token.group(0)!.toLowerCase()];
    var previous = 0;
    final output = StringBuffer();
    for (var start = 0; start < words.length; start++) {
      final sentences = _sentences[words[start]];
      if (sentences == null) continue;
      var end = start;
      for (final sentence in sentences) {
        final expected = sentence.split(' ');
        final last = start + expected.length - 1;
        if (last >= words.length || last < end) continue;
        if (expected.indexed.every(
          (entry) => words[start + entry.$1] == entry.$2,
        )) {
          end = last + 1;
        }
      }
      if (end == start) continue;
      var from = tokens[start].start;
      // Drop quote delimiters attached to an occurrence.
      while (from > previous && '"“‘«'.contains(text[from - 1])) {
        from--;
      }
      output.write(text.substring(previous, from));
      previous = tokens[end - 1].end;
      if (_separator.matchAsPrefix(text, previous) case final separator?) {
        previous = separator.end;
      }
      if (output.isNotEmpty &&
          previous < text.length &&
          from > 0 &&
          !_endsInSpace.hasMatch(text[from - 1])) {
        output.write(' ');
      }
      start = end - 1;
    }
    if (previous == 0) return text;
    output.write(text.substring(previous));
    final cleaned = output.toString().trim();
    return _word.hasMatch(cleaned) ? cleaned : '';
  }
}

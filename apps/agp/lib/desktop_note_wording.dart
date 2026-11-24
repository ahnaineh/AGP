/// A conservative lexical fence for model edits. The model supplies wording,
/// while the host rejects novel content, reordered words, removed qualifiers,
/// and punctuation changes that could turn a question into a commitment.
bool preservesNoteWording(String original, String proposed) {
  final before = _tokens(original);
  final after = _tokens(proposed);
  var next = 0;
  for (final word in after) {
    if (next < before.length && before[next] == word) {
      next++;
    } else if (!_grammarInsertions.contains(word) &&
        !(word == 'to' &&
            next > 0 &&
            _infinitiveHeads.contains(before[next - 1]))) {
      return false;
    }
  }
  return next == before.length;
}

List<String> _tokens(String text) {
  final words = _word
      .allMatches(text.replaceAll('’', "'"))
      .map((match) => match[0]!)
      .toList();
  if (words.lastOrNull == '.') words.removeLast();
  return [for (final word in words) ..._normalized(word)];
}

List<String> _normalized(String word) {
  final base = word.split("'").first;
  if (base.length > 1 &&
      base == base.toUpperCase() &&
      base != base.toLowerCase()) {
    return ['@case:$word'];
  }
  final lower = word.toLowerCase();
  return _equivalent[lower] ?? [lower];
}

final _word = RegExp(
  r"[\p{L}\p{M}\p{N}]+(?:'[\p{L}\p{M}]+)?|[^\s]",
  unicode: true,
);
// Insertions cover articles and the infinitive marker. Named entities,
// pronouns, numbers, negation, modality and question marks must align.
const _grammarInsertions = {'@article', 'the'};
const _infinitiveHeads = {'need', 'want', 'plan', 'try', 'able', '@have'};

const _equivalent = <String, List<String>>{
  'a': ['@article'],
  'an': ['@article'],
  'am': ['@be'],
  'is': ['@be'],
  'are': ['@be'],
  'was': ['@pastBe'],
  'were': ['@pastBe'],
  'has': ['@have'],
  'have': ['@have'],
  'does': ['@do'],
  'do': ['@do'],
  "don't": ['@do', 'not'],
  'dont': ['@do', 'not'],
  "doesn't": ['@do', 'not'],
  'doesnt': ['@do', 'not'],
  "can't": ['can', 'not'],
  'cannot': ['can', 'not'],
  "won't": ['will', 'not'],
  "didn't": ['did', 'not'],
  "isn't": ['@be', 'not'],
  "aren't": ['@be', 'not'],
  'needs': ['need'],
  'checks': ['check'],
  'sends': ['send'],
  'asks': ['ask'],
  'reviews': ['review'],
  'calls': ['call'],
  'wants': ['want'],
  'knows': ['know'],
  'says': ['say'],
  'mon': ['monday'],
  'tue': ['tuesday'],
  'wed': ['wednesday'],
  'thu': ['thursday'],
  'fri': ['friday'],
  'sat': ['saturday'],
  'sun': ['sunday'],
};

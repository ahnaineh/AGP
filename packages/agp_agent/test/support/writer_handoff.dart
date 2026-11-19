// Decode the model-facing packet only in scripted clients. Joining the parts
// must exactly reproduce the independently loaded original, including gaps.
Map<String, dynamic> readWriterHandoff(Map<String, dynamic> wire) {
  final excerpts = wire['excerpts'] as List?;
  if (excerpts == null || !excerpts.any((e) => e['parts'] != null)) return wire;
  if (wire.containsKey('statements')) throw StateError('Mixed offer formats');
  final statements = <Map<String, dynamic>>[];
  final originals = <Map<String, dynamic>>[];
  for (final (index, raw) in excerpts.indexed) {
    final excerpt = raw as Map<String, dynamic>;
    if (excerpt['parts'] case final List<Object?> parts) {
      final text = StringBuffer();
      for (final part in parts) {
        if (part case [final String id, final String quote]) {
          statements.add({'id': id, 'text': quote, 'excerpt_index': index});
          text.write(quote);
        } else {
          text.write(part as String);
        }
      }
      originals.add({'source': excerpt['source'], 'text': text.toString()});
    } else {
      originals.add(excerpt);
    }
  }
  return {...wire, 'excerpts': originals, 'statements': statements};
}

/// Meeting-scoped display names. Keys are trimmed, case-insensitive labels.
class SpeakerNames {
  SpeakerNames(Map<String, String> names)
    : _names = Map.unmodifiable({
        for (final entry in names.entries) key(entry.key): entry.value,
      });
  const SpeakerNames.empty() : _names = const {};

  final Map<String, String> _names;

  static String key(String label) => label.trim().toLowerCase();

  static String validate(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed.runes.length > 80 ||
        name.runes.any((r) => r < 32 || (r >= 127 && r <= 159))) {
      throw ArgumentError(
        'Enter a name from 1 to 80 characters without control characters.',
      );
    }
    return trimmed;
  }

  bool get isEmpty => _names.isEmpty;

  String? nameFor(String? original) =>
      original == null ? null : _names[key(original)];

  String label(String original, {bool includeOriginal = true}) {
    final name = nameFor(original);
    if (name == null) return original;
    return includeOriginal && name != original.trim()
        ? '$name (${original.trim()})'
        : name;
  }

  // Match only existing speaker prefixes. Quoted speech and ordinary mentions
  // elsewhere in the passage remain verbatim.
  static final _linePrefix = RegExp(
    r'^([ \t]*(?:(?:\[?[0-9]+:[0-9:.]+\]?)[ \t]+(?:[-–—][ \t]*)?)?)'
    r'([^\s:\d][^:\n]{0,39}?)(?=\s*(?:[\[(][0-9]+:[0-9:.]+[\])])?:(?:\s|$))',
    multiLine: true,
  );

  Iterable<String> renamedLabelsIn(String text) sync* {
    if (isEmpty) return;
    for (final match in _linePrefix.allMatches(text)) {
      final original = match[2]!;
      if (nameFor(original) != null) yield original;
    }
  }

  String transcript(String text, {bool includeOriginal = true}) {
    if (isEmpty) return text;
    return text.replaceAllMapped(_linePrefix, (match) {
      final original = match[2]!;
      return '${match[1]}${label(original, includeOriginal: includeOriginal)}';
    });
  }
}

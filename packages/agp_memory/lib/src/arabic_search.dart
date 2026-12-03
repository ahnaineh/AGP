// Only characters changed by the fold. Finding no match preserves the
// original text, including its case, punctuation, and whitespace.
final _arabicSearchCharacters = RegExp(
  r'[وي]\u0654|[آأإةـ\u064B-\u065Fىٱ\u0660-\u0669\u0670\u06F0-\u06F9]',
);

/// Folds Arabic spelling variants for keyword indexing and lookup.
String foldArabicForSearch(String text) =>
    text.replaceAllMapped(_arabicSearchCharacters, (match) {
      final character = match[0]!;
      final code = character.codeUnitAt(0);
      return switch (character) {
        'آ' || 'أ' || 'إ' || 'ٱ' => 'ا',
        'ى' => 'ي',
        'ة' => 'ه',
        // Keep seated hamza when it arrives as a combining mark.
        'و\u0654' => 'ؤ',
        'ي\u0654' => 'ئ',
        _ when code >= 0x0660 && code <= 0x0669 => (code - 0x0660).toString(),
        _ when code >= 0x06F0 && code <= 0x06F9 => (code - 0x06F0).toString(),
        _ => '', // Arabic combining marks and tatweel.
      };
    });

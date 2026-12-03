import 'package:bidi/bidi.dart' as bidi;

bool isRtlLetter(int rune) => switch (bidi.getCharacterType(rune)) {
  bidi.CharacterType.al || bidi.CharacterType.rtl => true,
  _ => false,
};

bool isRtlParagraph(String text) {
  for (final rune in text.runes) {
    if (isRtlLetter(rune)) return true;
    if (bidi.getCharacterType(rune) == bidi.CharacterType.ltr) return false;
  }
  return false;
}

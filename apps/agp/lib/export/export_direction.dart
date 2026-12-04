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

bool hasLtrContent(String text) => text.runes.any(
  (rune) =>
      bidi.getCharacterType(rune) == bidi.CharacterType.ltr ||
      (rune >= 0x30 && rune <= 0x39),
);

bool continuesRtlRun(int rune) =>
    bidi.getCharacterType(rune) == bidi.CharacterType.nonspacingMark ||
    rune == 0x200c ||
    rune == 0x200d;

/// Keep spaces at the run boundary in the surrounding paragraph direction.
String isolateLtrRun(
  String text, {
  String open = '\u2066',
  String close = '\u2069',
}) {
  if (!hasLtrContent(text)) return text;
  final start = text.length - text.trimLeft().length;
  final end = text.trimRight().length;
  return '${text.substring(0, start)}$open${text.substring(start, end)}$close${text.substring(end)}';
}

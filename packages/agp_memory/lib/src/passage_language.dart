/// Tag for Latin-script text whose language was not reported.
const unknownLatinLanguage = 'und-Latn';

/// The language tag stored for a passage: [declared] when the source
/// recorded one, otherwise its main script: Arabic script is `ar`, Latin
/// script is [unknownLatinLanguage]. Null for text with neither.
String? passageLanguage(String text, {String? declared}) {
  if (declared != null) return declared;
  var arabic = 0, latin = 0;
  for (final rune in text.runes) {
    if ((rune >= 0x0600 && rune <= 0x06FF) ||
        (rune >= 0x0750 && rune <= 0x077F) ||
        (rune >= 0x08A0 && rune <= 0x08FF) ||
        (rune >= 0xFB50 && rune <= 0xFDFF) ||
        (rune >= 0xFE70 && rune <= 0xFEFF)) {
      // Arabic letters; Arabic-Indic digits and punctuation count too.
      arabic++;
    } else if ((rune >= 0x41 && rune <= 0x5A) ||
        (rune >= 0x61 && rune <= 0x7A) ||
        (rune >= 0xC0 && rune <= 0x24F && rune != 0xD7 && rune != 0xF7)) {
      latin++;
    }
  }
  if (arabic == 0 && latin == 0) return null;
  return arabic >= latin ? 'ar' : unknownLatinLanguage;
}

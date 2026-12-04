// Text in these blocks is literal. Only renderers generate format syntax.
final class ExportDocument {
  ExportDocument(this.title, Iterable<ExportBlock> blocks)
    : blocks = List.unmodifiable(blocks);

  final String title;
  final List<ExportBlock> blocks;

  Iterable<ExportBlock> get content sync* {
    yield ExportHeading(1, title);
    yield* blocks;
  }
}

sealed class ExportBlock {
  const ExportBlock();
}

final class ExportHeading extends ExportBlock {
  const ExportHeading(this.level, this.text);

  final int level;
  final String text;
}

final class ExportParagraph extends ExportBlock {
  const ExportParagraph(this.text);

  final String text;
}

final class ExportCodeBlock extends ExportBlock {
  const ExportCodeBlock(this.text);

  final String text;
}

final class ExportList extends ExportBlock {
  const ExportList(this.items, {this.numbered = false});

  final List<String> items;
  final bool numbered;
}

final class ExportTable extends ExportBlock {
  const ExportTable(this.headers, this.rows);

  final List<String> headers;
  final List<List<String>> rows;
}

final class ExportQuote extends ExportBlock {
  const ExportQuote(this.text);

  final String text;
}

// A Sources entry, local to its answer. Retain the answer's original numbering.
final class ExportFootnote extends ExportBlock {
  const ExportFootnote(this.label, this.attribution, this.quote);

  final String label;
  final String attribution;
  final String? quote;
}

String exportText(String text) => String.fromCharCodes(
  text
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .runes
      .where(
        (rune) =>
            rune == 0x09 ||
            rune == 0x0a ||
            (rune >= 0x20 &&
                rune != 0xfffe &&
                rune != 0xffff &&
                (rune < 0xd800 || rune > 0xdfff)),
      ),
);

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bidi/bidi.dart' as bidi;

import 'export_direction.dart';
import 'export_document.dart';

// Keep this package limited to literal WordprocessingML. The only
// relationships point at parts in this ZIP, including the embedded font.
Uint8List renderDocx(ExportDocument document, ByteData fontBytes) {
  final zip = Archive();
  void part(String name, String xml) => zip.addFile(
    ArchiveFile.string(name, '<?xml version="1.0" encoding="UTF-8"?>$xml'),
  );

  part('[Content_Types].xml', '''
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="odttf" ContentType="application/vnd.openxmlformats-officedocument.obfuscatedFont"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/fontTable.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.fontTable+xml"/>
</Types>''');
  part('_rels/.rels', _relationships('officeDocument', 'word/document.xml'));
  part(
    'word/_rels/document.xml.rels',
    _relationships('fontTable', 'fontTable.xml'),
  );
  part(
    'word/_rels/fontTable.xml.rels',
    _relationships('font', 'fonts/DejaVuSans.odttf'),
  );
  part('word/fontTable.xml', '''
<w:fonts $_namespaces>
  <w:font w:name="$_fontName">
    <w:embedRegular r:id="rId1" w:fontKey="{$_fontKey}"/>
  </w:font>
</w:fonts>''');
  part('word/document.xml', '''
<w:document $_namespaces>
  <w:body>
    ${document.content.map(_block).join()}
    <w:sectPr><w:pgSz w:w="11906" w:h="16838"/>
      <w:pgMar w:top="1080" w:right="1080" w:bottom="1080" w:left="1080" w:header="540" w:footer="540" w:gutter="0"/>
    </w:sectPr>
  </w:body>
</w:document>''');
  zip.addFile(
    ArchiveFile.bytes('word/fonts/DejaVuSans.odttf', _obfuscate(fontBytes)),
  );
  return ZipEncoder().encodeBytes(zip);
}

const _relationshipBase =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _namespaces =
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
    'xmlns:r="$_relationshipBase"';
const _fontName = 'DejaVu Sans';
// OOXML 17.8.1 specifies a repeated 16-byte key in reverse byte order.
const _fontKey = 'C28A034B-FD04-4DF3-AEB4-240EC2D768B1';

String _relationships(String type, String target) =>
    '''
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="$_relationshipBase/$type" Target="$target"/>
</Relationships>''';

Uint8List _obfuscate(ByteData data) {
  final font = Uint8List.fromList(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
  final hex = _fontKey.replaceAll('-', '');
  final key = List.generate(
    16,
    (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16),
  );
  for (var i = 0; i < 32; i++) {
    font[i] ^= key[15 - (i % 16)];
  }
  return font;
}

String _block(ExportBlock block) => switch (block) {
  ExportHeading(:final level, :final text) => _paragraph(
    text.replaceAll('\n', ' '),
    heading: level,
  ),
  ExportParagraph(:final text) => _paragraphs(text),
  ExportList(:final items, :final numbered) => [
    for (final (i, item) in items.indexed)
      _paragraphs('${numbered ? '${i + 1}.' : '•'} $item'),
  ].join(),
  ExportTable(:final headers, :final rows) => _table(headers, rows),
  ExportQuote(:final text) => _paragraphs(text, quote: true),
  ExportFootnote(:final label, :final attribution, :final quote) =>
    _paragraph('$label $attribution') +
        (quote == null ? '' : _paragraphs(quote, quote: true)),
};

String _paragraphs(String text, {bool quote = false}) =>
    exportText(text)
        .split('\n')
        .map((line) => _paragraph(line, quote: quote))
        .join();

String _paragraph(
  String value, {
  int? heading,
  bool quote = false,
  bool tableHeader = false,
}) {
  final text = exportText(value);
  final rtl = isRtlParagraph(text);
  final size = switch (heading) {
    1 => 48,
    2 => 30,
    3 => 26,
    _ => 21,
  };
  final bold = heading != null || tableHeader;
  return '<w:p><w:pPr>'
      '${heading == null ? '' : '<w:keepNext/>'}'
      '${rtl ? '<w:bidi/>' : ''}'
      '<w:spacing w:before="${heading == null ? 0 : 125}" w:after="105"/>'
      // Word mirrors this alignment for paragraphs with w:bidi.
      '<w:jc w:val="left"/>'
      '${heading == null ? '' : '<w:outlineLvl w:val="${heading - 1}"/>'}'
      '</w:pPr>'
      '${_runs(text, size: size, bold: bold, quote: quote)}'
      '</w:p>';
}

String _runs(
  String text, {
  required int size,
  required bool bold,
  required bool quote,
}) {
  String run(String value, bool rtl) =>
      '<w:r><w:rPr>'
      '<w:rFonts w:ascii="$_fontName" w:hAnsi="$_fontName" w:cs="$_fontName"/>'
      '${bold ? '<w:b/><w:bCs/>' : ''}'
      '${quote ? '<w:color w:val="465465"/>' : ''}'
      '<w:sz w:val="$size"/><w:szCs w:val="$size"/>'
      '${rtl ? '<w:rtl/><w:lang w:bidi="ar"/>' : ''}'
      '</w:rPr>'
      '${value.split('\t').map((part) => '<w:t xml:space="preserve">'
          '${const HtmlEscape(HtmlEscapeMode.element).convert(part)}</w:t>').join('<w:tab/>')}'
      '</w:r>';

  final runs = StringBuffer();
  final pending = StringBuffer();
  var rtl = false;
  for (final rune in text.runes) {
    final type = bidi.getCharacterType(rune);
    final nextRtl =
        isRtlLetter(rune) ||
        rtl &&
            (type == bidi.CharacterType.nonspacingMark ||
                rune == 0x200c ||
                rune == 0x200d);
    if (rtl != nextRtl && pending.isNotEmpty) {
      runs.write(run(pending.toString(), rtl));
      pending.clear();
    }
    rtl = nextRtl;
    pending.writeCharCode(rune);
  }
  if (pending.isNotEmpty) runs.write(run(pending.toString(), rtl));
  return runs.toString();
}

String _table(List<String> headers, List<List<String>> rows) {
  final columns = headers.length;
  final width = 9746 ~/ columns;
  return '''
<w:tbl>
  <w:tblPr><w:tblW w:w="0" w:type="auto"/>
    <w:tblBorders>
      <w:bottom w:val="single" w:sz="4" w:color="D3DCE3"/>
      <w:insideH w:val="single" w:sz="4" w:color="D3DCE3"/>
    </w:tblBorders>
  </w:tblPr>
  <w:tblGrid>${'<w:gridCol w:w="$width"/>' * columns}</w:tblGrid>
  ${[headers, ...rows].indexed.map((entry) {
    final (index, row) = entry;
    final header = index == 0;
    return '<w:tr>${header ? '<w:trPr><w:tblHeader/></w:trPr>' : ''}'
        '${row.map((text) => '<w:tc>'
            '${exportText(text).split('\n').map((line) => _paragraph(line, tableHeader: header)).join()}'
            '</w:tc>').join()}</w:tr>';
  }).join()}
</w:tbl>''';
}

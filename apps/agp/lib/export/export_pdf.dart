import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:bidi/bidi.dart' as bidi;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'export_direction.dart';
import 'export_document.dart';
import 'export_pdf_fonts.dart';

Future<Uint8List> renderPdf(
  ExportDocument document,
  ByteData fontBytes, {
  Iterable<String>? fontPaths,
}) async {
  final primary = TtfParser(fontBytes);
  final missing = {
    for (final block in document.content)
      for (final value in _blockText(block))
        for (final rune in exportText(value).runes)
          if (rune != 0x09 &&
              rune != 0x0a &&
              !primary.charToGlyphIndexMap.containsKey(rune))
            rune,
  };
  final fallback = await pdfFallbackFonts(missing, fontPaths: fontPaths);
  final font = pw.Font.ttf(fontBytes);
  final pdf = pw.Document(
    title: exportText(document.title),
    creator: 'AGP',
    deflate: zlib.encode,
  );
  if (fallback.isNotEmpty) {
    pdf.document.catalog.params['/Version'] = const PdfName('/1.6');
  }
  const page = PdfPageFormat.a4;
  const margin = 48.0;
  final pageWidth = page.width - 2 * margin;
  pdf.addPage(
    pw.MultiPage(
      pageFormat: page,
      margin: const pw.EdgeInsets.all(margin),
      // The spanning widgets below always advance by at least one line or row.
      maxPages: 10000,
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          '${context.pageNumber}',
          style: pw.TextStyle(
            font: font,
            fontSize: 9,
            color: PdfColors.grey700,
          ),
        ),
      ),
      build: (context) {
        final primaryMetrics = font.getFont(context);
        final fallbackMetrics = fallback
            .map((font) => font.getFont(context))
            .toList();
        double measure(String value) {
          if (fallbackMetrics.isEmpty) {
            return primaryMetrics.stringMetrics(value).advanceWidth;
          }
          var width = 0.0;
          for (final rune in value.runes) {
            final metrics = primaryMetrics.isRuneSupported(rune)
                ? primaryMetrics
                : fallbackMetrics
                      .where((font) => font.isRuneSupported(rune))
                      .firstOrNull;
            width += metrics?.glyphMetrics(rune).advanceWidth ?? 0;
          }
          return width;
        }

        pw.Widget line(
          String value, {
          double size = 10.5,
          double? width,
          PdfColor color = PdfColors.blueGrey900,
          bool span = true,
        }) {
          final text = exportText(value);
          final rtl = isRtlParagraph(text);
          final visual = text.runes.any(isRtlLetter)
              ? _visualLines(
                  text,
                  rtl,
                  (value) => measure(value) * size,
                  width ?? pageWidth,
                )
              : text;
          final style = pw.TextStyle(
            font: font,
            fontSize: size,
            fontFallback: fallback,
            color: color,
            lineSpacing: 2.5,
          );
          final overflow = span
              ? pw.TextOverflow.span
              : pw.TextOverflow.visible;
          return rtl
              ? _RightAlignedText(
                  visual,
                  width: width ?? pageWidth,
                  style: style,
                  overflow: overflow,
                )
              : pw.Text(
                  visual,
                  textDirection: pw.TextDirection.ltr,
                  style: style,
                  overflow: overflow,
                );
        }

        return [
          for (final block in document.content) ...[
            ...switch (block) {
              ExportHeading(:final level, :final text) => [
                if (level < 3) pw.SizedBox(height: 5),
                line(text.replaceAll('\n', ' '), size: _headingSize(level)),
              ],
              ExportParagraph(:final text) || ExportCodeBlock(:final text) => [
                for (final paragraph in exportText(text).split('\n'))
                  if (paragraph.isEmpty)
                    pw.SizedBox(height: 6)
                  else
                    line(paragraph),
              ],
              ExportList(:final items, :final numbered) => [
                for (final (i, item) in items.indexed)
                  line('${numbered ? '${i + 1}.' : '•'} $item'),
              ],
              ExportTable(:final headers, :final rows) => [
                pw.Table(
                  defaultColumnWidth: const pw.FlexColumnWidth(),
                  border: pw.TableBorder.all(color: PdfColors.grey300),
                  children: [
                    for (final (i, row) in [headers, ...rows].indexed)
                      // Split tall rows before pagination. A table can span
                      // pages between rows, including these continuation rows.
                      ..._tableRows(
                        row,
                        i == 0,
                        (value) {
                          final text = exportText(value);
                          return _wrap(
                            text,
                            (line) => measure(line) * 9,
                            pageWidth / headers.length - 12,
                          );
                        },
                        (value) => line(
                          value,
                          size: 9,
                          width: pageWidth / headers.length - 12,
                          span: false,
                        ),
                      ),
                  ],
                ),
              ],
              ExportQuote(:final text) => [
                for (final paragraph in exportText(text).split('\n'))
                  line(paragraph, color: PdfColors.blueGrey700),
              ],
              ExportFootnote(:final label, :final attribution, :final quote) =>
                [
                  line('$label $attribution', size: 9.5),
                  if (quote != null)
                    for (final paragraph in exportText(quote).split('\n'))
                      line(paragraph, color: PdfColors.blueGrey700),
                ],
            },
            pw.SizedBox(height: block is ExportHeading ? 4 : 8),
          ],
        ];
      },
    ),
  );
  return pdf.save();
}

Iterable<String> _blockText(ExportBlock block) => switch (block) {
  ExportHeading(:final text) ||
  ExportParagraph(:final text) ||
  ExportCodeBlock(:final text) ||
  ExportQuote(:final text) => [text],
  ExportList(:final items) => ['•', ...items],
  ExportTable(:final headers, :final rows) => [
    ...headers,
    ...rows.expand((row) => row),
  ],
  ExportFootnote(:final label, :final attribution, :final quote) => [
    label,
    attribution,
    ?quote,
  ],
};

// Keep RichText as the page-spanning widget while giving it a right margin.
class _RightAlignedText extends pw.Text {
  _RightAlignedText(
    super.text, {
    required this.width,
    super.style,
    super.overflow,
  }) : super(
         textAlign: pw.TextAlign.right,
         textDirection: pw.TextDirection.ltr,
       );

  final double width;

  @override
  void layout(
    pw.Context context,
    pw.BoxConstraints constraints, {
    bool parentUsesSize = false,
  }) {
    super.layout(
      context,
      constraints.copyWith(minWidth: constraints.constrainWidth(width)),
      parentUsesSize: parentUsesSize,
    );
  }
}

double _headingSize(int level) => switch (level) {
  1 => 25,
  2 => 15,
  _ => 11.5,
};

List<pw.TableRow> _tableRows(
  List<String> cells,
  bool header,
  List<String> Function(String) wrap,
  pw.Widget Function(String) cell,
) {
  final lines = cells.map(wrap).toList();
  final length = lines
      .map((cell) => cell.length)
      .reduce((a, b) => a > b ? a : b);
  const linesPerRow = 12;
  return [
    for (var offset = 0; offset < length; offset += linesPerRow)
      pw.TableRow(
        repeat: header && length <= linesPerRow,
        decoration: header
            ? const pw.BoxDecoration(color: PdfColors.grey100)
            : null,
        children: [
          for (final value in lines)
            pw.Padding(
              padding: const pw.EdgeInsets.all(6),
              child: cell(value.skip(offset).take(linesPerRow).join('\n')),
            ),
        ],
      ),
  ];
}

// Wrap in logical order before Bidi reorders and shapes the glyphs. Keep the
// original paragraph direction across wrapped lines, even if a line starts in
// a different script. PDF text widgets receive already ordered visual text.
String _visualLines(
  String text,
  bool rtl,
  double Function(String) measure,
  double width,
) {
  final directionMark = rtl ? '\u200f' : '\u200e';
  String visual(String line) {
    // The PDF shaper predates Unicode isolates. Embed each LTR run in its
    // own even bidi level, then paint the resulting visual text left-to-right.
    final logical = StringBuffer(directionMark);
    final pending = StringBuffer();
    var rightToLeft = false;
    void flush() {
      final run = pending.toString();
      logical.write(
        rightToLeft ? run : isolateLtrRun(run, open: '\u202a', close: '\u202c'),
      );
      pending.clear();
    }

    for (final rune in line.runes) {
      final nextRtl = isRtlLetter(rune) || rightToLeft && continuesRtlRun(rune);
      if (nextRtl != rightToLeft) flush();
      rightToLeft = nextRtl;
      pending.writeCharCode(rune);
    }
    flush();
    return String.fromCharCodes(bidi.logicalToVisual(logical.toString()));
  }

  return _wrap(
    text,
    (value) => measure(visual(value)),
    width,
  ).map(visual).join('\n');
}

List<String> _wrap(String text, double Function(String) measure, double width) {
  final lines = <String>[];
  for (final paragraph in text.split('\n')) {
    var line = '';
    for (final word in paragraph.split(RegExp(r'\s+'))) {
      final candidate = line.isEmpty ? word : '$line $word';
      if (line.isNotEmpty && measure(candidate) > width) {
        lines.add(line);
        line = '';
      }
      if (line.isEmpty && measure(word) > width) {
        for (final rune in word.runes) {
          final letter = String.fromCharCode(rune);
          if (line.isNotEmpty && measure('$line$letter') > width) {
            lines.add(line);
            line = '';
          }
          line += letter;
        }
      } else {
        line = line.isEmpty ? word : candidate;
      }
    }
    lines.add(line);
  }
  return lines;
}

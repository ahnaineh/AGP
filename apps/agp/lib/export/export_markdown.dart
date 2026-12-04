import 'export_document.dart';

String renderMarkdown(ExportDocument document) =>
    '${document.content.map(_block).join('\n\n')}\n';

String _block(ExportBlock block) => switch (block) {
  ExportHeading(:final level, :final text) => '${'#' * level} ${_inline(text)}',
  ExportParagraph(:final text) => _literal(text),
  ExportCodeBlock(:final text) => _code(text),
  ExportList(:final items, :final numbered) => [
    for (final (i, item) in items.indexed)
      '${numbered ? '${i + 1}.' : '-'} ${_inline(item)}',
  ].join('\n'),
  ExportTable(:final headers, :final rows) => [
    _row(headers),
    _row(List.filled(headers.length, '---'), separator: true),
    ...rows.map(_row),
  ].join('\n'),
  ExportQuote(:final text) => _quote(text),
  ExportFootnote(:final label, :final attribution, :final quote) =>
    '**${_inline(label)}** ${_inline(attribution)}'
        '${quote == null ? '' : '\n\n${_quote(quote)}'}',
};

String _code(String text) {
  final content = exportText(text);
  var length = 3;
  for (final run in RegExp(r'`+').allMatches(content)) {
    final needed = run.end - run.start + 1;
    if (needed > length) length = needed;
  }
  // An unlabeled fence keeps diagrams and other code literal in viewers.
  final fence = '`' * length;
  final newline = content.endsWith('\n') || content.isEmpty ? '' : '\n';
  return '$fence\n$content$newline$fence';
}

String _row(List<String> cells, {bool separator = false}) =>
    '| ${(separator ? cells : cells.map(_inline)).join(' | ')} |';

String _quote(String text) =>
    _literal(text).split('\n').map((line) => '> $line').join('\n');

String _inline(String text) => _literal(text).replaceAll('\n', ' ');

final _markup = RegExp(r'[!"#$&\x27*+\-<=>\[\]\\^_`{|}~]');
final _orderedPrefix = RegExp(r'^(\d{1,9})([.)])(?=\s|$)');

String _literal(String text) => exportText(text)
    .split('\n')
    .map(
      (line) => line
          .trim()
          .replaceAllMapped(_markup, (match) => '\\${match[0]}')
          .replaceFirstMapped(
            _orderedPrefix,
            (match) => '${match[1]}\\${match[2]}',
          ),
    )
    .join('\n');

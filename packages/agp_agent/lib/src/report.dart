import 'dart:convert';

import 'package:agp_memory/agp_memory.dart';

import 'assistant.dart' show PersonalMemoryItem;
import 'core.dart';

typedef ReportJson = Map<String, Object?>;

const _text = {'type': 'string'};
const _textList = {'type': 'array', 'items': _text};

ReportJson _object(ReportJson properties, [List<String>? required]) => {
  'type': 'object',
  'properties': properties,
  'required': required ?? properties.keys.toList(),
  'additionalProperties': false,
};

ReportJson _block(String type, ReportJson fields) => _object({
  'type': {
    'type': 'string',
    'enum': [type],
  },
  ...fields,
});

const reportToolDescription =
    'Draft a downloadable report as structured plain text.';
const reportPromptGuidance =
    'Call create_report only when the user asks for a report, document, or '
    'downloadable file. Otherwise answer normally. Investigate before drafting. '
    'Use plain text with handles like [S1] after sourced claims. Give quotes '
    'verbatim with their source handle. The app renders the report. Reply '
    'briefly in the normal answer format after drafting.';

int get reportToolContextBytes => utf8
    .encode(
      jsonEncode({
        'type': 'function',
        'name': 'create_report',
        'description': reportToolDescription,
        'parameters': reportToolSchema,
        'guidance': reportPromptGuidance,
      }),
    )
    .length;

final reportToolSchema = _object(
  {
    'title': {'type': 'string', 'maxLength': 120},
    'summary': _text,
    'sections': {
      'type': 'array',
      'maxItems': 30,
      'items': _object({
        'heading': _text,
        'blocks': {
          'type': 'array',
          'maxItems': 200,
          'items': {
            'anyOf': [
              _block('paragraph', {'text': _text}),
              _block('quote', {'text': _text, 'source': _text}),
              _block('bullets', {'items': _textList}),
              _block('table', {
                'columns': _textList,
                'rows': {'type': 'array', 'items': _textList},
              }),
            ],
          },
        },
      }),
    },
  },
  ['title', 'sections'],
);

/// Validated plain-text input for create_report.
final class ReportDraft {
  ReportDraft._(this.title, this.summary, this.sections);

  factory ReportDraft.parse(Object? input, {bool checked = false}) {
    final data = _fields(input, {'title', 'summary', 'sections'});
    final title = _string(data['title'], 'title');
    if (!checked && title.runes.length > 120) {
      throw const FormatException(
        'Report title must be at most 120 characters.',
      );
    }
    final rawSections = _list(data['sections'], 'sections');
    if (rawSections.length > 30) {
      throw const FormatException('Report must have at most 30 sections.');
    }
    var blocks = 0;
    final sections = <ReportSection>[];
    for (final section in rawSections) {
      final fields = _fields(section, {'heading', 'blocks'});
      final body = _list(fields['blocks'], 'blocks');
      blocks += body.length;
      if (blocks > 200) {
        throw const FormatException('Report must have at most 200 blocks.');
      }
      sections.add(
        ReportSection(_string(fields['heading'], 'heading'), [
          for (final block in body) ReportBlock.parse(block),
        ]),
      );
    }
    return ReportDraft._(
      title,
      data.containsKey('summary') ? _string(data['summary'], 'summary') : null,
      sections,
    );
  }

  final String title;
  final String? summary;
  final List<ReportSection> sections;

  Iterable<String> get handles sync* {
    final texts = [
      title,
      ?summary,
      for (final section in sections) ...[
        section.heading,
        for (final block in section.blocks) ...block.texts,
      ],
    ];
    for (final text in texts) {
      yield* reportCitationPattern.allMatches(text).map((m) => m[1]!);
    }
    yield* sections
        .expand((section) => section.blocks)
        .whereType<ReportQuote>()
        .map((block) => block.source);
  }

  ReportDraft mapText(
    String Function(String) text,
    String Function(ReportQuote) quote,
  ) => ReportDraft._(text(title), summary == null ? null : text(summary!), [
    for (final section in sections)
      ReportSection(text(section.heading), [
        for (final block in section.blocks)
          switch (block) {
            ReportParagraph(:final value) => ReportParagraph(text(value)),
            ReportBullets(:final items) => ReportBullets(
              items.map(text).toList(),
            ),
            ReportTable(:final columns, :final rows) => ReportTable(
              columns.map(text).toList(),
              rows.map((row) => row.map(text).toList()).toList(),
            ),
            final ReportQuote entry => ReportQuote(entry.value, quote(entry)),
          },
      ]),
  ]);

  ReportJson toJson() => {
    'title': title,
    'summary': ?summary,
    'sections': [
      for (final section in sections)
        {
          'heading': section.heading,
          'blocks': section.blocks.map((block) => block.toJson()).toList(),
        },
    ],
  };
}

final reportCitationPattern = RegExp(r'\[([SNP][0-9]+)\]');

final class ReportSection {
  const ReportSection(this.heading, this.blocks);
  final String heading;
  final List<ReportBlock> blocks;
}

sealed class ReportBlock {
  const ReportBlock();

  factory ReportBlock.parse(Object? input) {
    final type = input is Map ? input['type'] : null;
    return switch (type) {
      'paragraph' => ReportParagraph(
        _string(_fields(input, {'type', 'text'})['text'], 'text'),
      ),
      'quote' => _parseQuote(_fields(input, {'type', 'text', 'source'})),
      'bullets' => ReportBullets(
        _strings(_fields(input, {'type', 'items'})['items'], 'items'),
      ),
      'table' => _parseTable(_fields(input, {'type', 'columns', 'rows'})),
      _ => throw const FormatException('Unsupported report block type.'),
    };
  }

  static ReportQuote _parseQuote(ReportJson fields) => ReportQuote(
    _string(fields['text'], 'text'),
    _string(fields['source'], 'source'),
  );

  static ReportTable _parseTable(ReportJson fields) {
    final columns = _strings(fields['columns'], 'columns');
    final rows = [
      for (final row in _list(fields['rows'], 'rows')) _strings(row, 'row'),
    ];
    if (columns.isEmpty || rows.any((row) => row.length != columns.length)) {
      throw const FormatException('Every table row must match the columns.');
    }
    return ReportTable(columns, rows);
  }

  Iterable<String> get texts;
  ReportJson toJson();
}

final class ReportParagraph extends ReportBlock {
  const ReportParagraph(this.value);
  final String value;
  @override
  List<String> get texts => [value];
  @override
  ReportJson toJson() => {'type': 'paragraph', 'text': value};
}

final class ReportQuote extends ReportBlock {
  const ReportQuote(this.value, this.source);
  final String value, source;
  @override
  List<String> get texts => const [];
  @override
  ReportJson toJson() => {'type': 'quote', 'text': value, 'source': source};
}

final class ReportBullets extends ReportBlock {
  const ReportBullets(this.items);
  final List<String> items;
  @override
  List<String> get texts => items;
  @override
  ReportJson toJson() => {'type': 'bullets', 'items': items};
}

final class ReportTable extends ReportBlock {
  const ReportTable(this.columns, this.rows);
  final List<String> columns;
  final List<List<String>> rows;
  @override
  Iterable<String> get texts => [...columns, ...rows.expand((row) => row)];
  @override
  ReportJson toJson() => {'type': 'table', 'columns': columns, 'rows': rows};
}

/// Report with citations resolved against the same evidence shown to the answer.
/// A quote's source is a numbered label or the literal unverified marker.
final class AssistantReport {
  const AssistantReport(this.draft, this.createdAt, this.evidence);

  final ReportDraft draft;
  final DateTime createdAt;
  final List<
    ({SourceRef? transcript, NoteCitation? note, PersonalMemoryItem? personal})
  >
  evidence;

  Iterable<SourceRef> get sources =>
      evidence.map((e) => e.transcript).whereType<SourceRef>();

  AssistantReport withCheckedSources(List<SourceRef> checked) =>
      AssistantReport(draft, createdAt, [
        for (final source in evidence)
          (
            transcript: source.transcript == null
                ? null
                : checked.firstWhere(
                    (ref) => sameReportPassage(ref, source.transcript!),
                  ),
            note: source.note,
            personal: source.personal,
          ),
      ]);
}

ReportJson _fields(Object? input, Set<String> allowed) {
  if (input is! Map || input.keys.any((key) => !allowed.contains(key))) {
    throw const FormatException('Unexpected report arguments.');
  }
  return Map<String, Object?>.from(input);
}

String _string(Object? value, String key) {
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$key must be nonempty text.');
  }
  return value;
}

List<Object?> _list(Object? value, String key) {
  if (value is! List) throw FormatException('$key must be an array.');
  return value;
}

List<String> _strings(Object? value, String key) => [
  for (final item in _list(value, key))
    if (item is String)
      item
    else
      throw FormatException('$key must contain text.'),
];

bool sameReportPassage(SourceRef a, SourceRef b) =>
    a.sourceId == b.sourceId &&
    a.revision == b.revision &&
    a.startUtf16 == b.startUtf16 &&
    a.endUtf16 == b.endUtf16;

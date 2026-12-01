import 'package:agp_memory/agp_memory.dart';

enum AnswerPresentationKind { timeline, table, chart }

/// An optional visual projection of an answer: 2–6 rows, each tied to an
/// exact source span and a quote that occurs verbatim in it.
final class AnswerPresentation {
  AnswerPresentation(
    this.kind,
    this.metric,
    Iterable<AnswerPresentationRow> rows,
  ) : rows = List.unmodifiable(rows);

  final AnswerPresentationKind kind;

  /// What a chart's values measure ("open tickets"); charts only.
  final String? metric;
  final List<AnswerPresentationRow> rows;

  Map<String, Object?> toJson() => {
    'version': 1,
    'kind': kind.name,
    'metric': ?metric,
    'rows': rows.map((row) => row.toJson()).toList(),
  };

  /// Reads a saved presentation; anything invalid yields null and leaves the
  /// text answer as the whole reply.
  static AnswerPresentation? restore(Object? wire) {
    if (wire is! Map || wire['version'] != 1) return null;
    final kind = AnswerPresentationKind.values
        .where((k) => k.name == wire['kind'])
        .firstOrNull;
    final rawRows = wire['rows'];
    if (kind == null ||
        rawRows is! List ||
        rawRows.length < 2 ||
        rawRows.length > 6) {
      return null;
    }
    final metric = wire['metric'];
    if ((kind == AnswerPresentationKind.chart) != (metric is String)) {
      return null;
    }
    final rows = <AnswerPresentationRow>[];
    for (final raw in rawRows) {
      if (raw is! Map ||
          raw['source'] is! Map ||
          raw['quote'] is! String ||
          (raw['value'] != null && raw['value'] is! String)) {
        return null;
      }
      try {
        rows.add(
          AnswerPresentationRow(
            SourceRef.fromJson(Map<String, dynamic>.from(raw['source'] as Map)),
            raw['quote'] as String,
            raw['meeting'] as String?,
            raw['value'] as String?,
          ),
        );
      } on Object {
        return null;
      }
    }
    if (kind != AnswerPresentationKind.table &&
            rows.any((r) => r.value == null || r.value!.trim().isEmpty) ||
        (kind == AnswerPresentationKind.chart &&
            rows.any((r) => !isChartNumber(r.value!)))) {
      return null;
    }
    return AnswerPresentation(kind, metric as String?, rows);
  }
}

final class AnswerPresentationRow {
  const AnswerPresentationRow(
    this.source,
    this.quote,
    this.meetingId,
    this.value,
  );

  final SourceRef source;
  final String quote;
  final String? meetingId;

  /// The date (timeline) or number (chart) this row shows.
  final String? value;

  Map<String, Object?> toJson() => {
    'source': source.toJson(),
    'quote': quote,
    'meeting': ?meetingId,
    'value': ?value,
  };
}

/// A chart value the UI can draw: a plain finite, non-negative number
/// such as "12" or "3.5" (no separators, units or words).
bool isChartNumber(String value) {
  final n = double.tryParse(value.trim());
  return n != null && n.isFinite && n >= 0;
}

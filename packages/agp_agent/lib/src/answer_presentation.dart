part of 'runtime.dart';

const _presentationInstructions =
    'Optionally add "presentation" to a claims reply only when a visual helps. '
    'Select 2–6 distinct IDs from the original statements cited in your claims. '
    'Table: {"kind":"table","rows":[{"id":"<statement ID>"}]}. '
    'Timeline: {"kind":"timeline","rows":[{"id":"<ID>","value":"14 May 2031"}]}. '
    'Copy each full date literally, including its year. The timeline shows dates mentioned. '
    'Chart: {"kind":"chart","metric":"open tickets","rows":[{"id":"<ID>","value":"12"}]}. '
    'Use the same metric words immediately after each literal number, for example '
    '"12 open tickets". Chart only comparable explicit counts, for example "We have 12 open tickets." '
    'Omit presentation if these requirements cannot be met. Always provide the full claims and gaps.';

final _numberedChartSpeaker = RegExp(r'^Speaker [1-9][0-9]*: ');
final _chartMeetingLead = RegExp(
  r'^At (?:this |the |our )?(?:[A-Za-z][A-Za-z-]* ){0,6}'
  r'(?:triage|meeting|review|standup),? ',
  caseSensitive: false,
);

typedef _PresentationEvidence = ({
  SourceRef source,
  String quote,
  String? meetingId,
  bool qualified,
});
typedef _OnPresentationEvidence = void Function(
  String id,
  _PresentationEvidence evidence,
);

enum AnswerPresentationKind { timeline, table, chart }

/// A bounded projection of the text answer's released original evidence.
final class AnswerPresentation {
  AnswerPresentation._(
    this.kind,
    this.metric,
    Iterable<AnswerPresentationRow> rows,
  ) : rows = List.unmodifiable(rows);

  final AnswerPresentationKind kind;
  final String? metric;
  final List<AnswerPresentationRow> rows;

  static AnswerPresentation? _release(
    Object? intent,
    Map<String, _PresentationEvidence> offered,
    List<EvidenceExcerpt> reopened,
  ) {
    if (intent is! Map<String, Object?> || offered.isEmpty) return null;
    final kind = _parseKind(intent['kind']);
    final rawRows = intent['rows'];
    final metric = _parseMetric(kind, intent['metric']);
    if (kind == null ||
        !_validSize(rawRows) ||
        (kind == AnswerPresentationKind.chart) != (metric != null) ||
        intent.length != (metric == null ? 2 : 3) ||
        (intent.containsKey('metric') && metric == null)) {
      return null;
    }

    final eligible = {
      for (final excerpt in reopened) _refKey(excerpt.source): excerpt,
    };
    final rows = <AnswerPresentationRow>[];
    final seen = <String>{};
    for (final raw in rawRows as List<Object?>) {
      if (raw is! Map<String, Object?> ||
          raw['id'] is! String ||
          raw.length != (kind == AnswerPresentationKind.table ? 1 : 2)) {
        return null;
      }
      final id = raw['id'] as String;
      final candidate = offered[id];
      if (candidate == null || !seen.add(id)) return null;
      final exact = eligible[_refKey(candidate.source)];
      if (exact == null ||
          !exact.text.contains(candidate.quote) ||
          (kind == AnswerPresentationKind.chart && candidate.qualified)) {
        return null;
      }
      final value = raw['value'];
      if (!_validValue(kind, candidate.quote, metric, value)) return null;
      rows.add(
        AnswerPresentationRow._(
          exact.source,
          candidate.quote,
          candidate.meetingId,
          value as String?,
        ),
      );
    }
    if (!_distinctRows(rows, kind)) return null;
    if (kind == AnswerPresentationKind.timeline) {
      rows.sort(
        (a, b) => _sortableDate(a.value!)!.compareTo(_sortableDate(b.value!)!),
      );
    }
    return AnswerPresentation._(kind, metric, rows);
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'kind': kind.name,
    'metric': ?metric,
    'rows': rows.map((row) => row.toJson()).toList(),
  };

  /// Unknown or invalid optional data leaves the original answer readable.
  static AnswerPresentation? restore(
    Object? wire,
    Iterable<SourceRef> evidence,
  ) {
    if (wire is! Map<String, Object?> || wire['version'] != 1) return null;
    final kind = _parseKind(wire['kind']);
    final metric = _parseMetric(kind, wire['metric']);
    final rawRows = wire['rows'];
    if (kind == null ||
        !_validSize(rawRows) ||
        (kind == AnswerPresentationKind.chart) != (metric != null) ||
        wire.length != (metric == null ? 3 : 4)) {
      return null;
    }

    final eligible = {for (final ref in evidence) _refKey(ref): ref};
    final rows = <AnswerPresentationRow>[];
    for (final raw in rawRows as List<Object?>) {
      if (raw is! Map<String, Object?> ||
          raw.keys.any(
            (key) => !{'source', 'quote', 'meeting', 'value'}.contains(key),
          )) {
        return null;
      }
      final source = raw['source'];
      final quote = raw['quote'];
      final meeting = raw['meeting'];
      final value = raw['value'];
      if (source is! Map<String, dynamic> ||
          quote is! String ||
          quote.trim().isEmpty ||
          quote.length > _maxStatementLength ||
          (meeting != null && (meeting is! String || meeting.length > 512)) ||
          !_validValue(kind, quote, metric, value)) {
        return null;
      }
      final SourceRef? ref;
      try {
        ref = eligible[_refKey(SourceRef.fromJson(source))];
      } on FormatException {
        return null;
      } on ArgumentError {
        return null;
      } on TypeError {
        return null;
      }
      if (ref == null || ref.startUtf16 == null) return null;
      rows.add(
        AnswerPresentationRow._(
          ref,
          quote,
          meeting as String?,
          value as String?,
        ),
      );
    }
    return _distinctRows(rows, kind)
        ? AnswerPresentation._(kind, metric, rows)
        : null;
  }

  static bool _distinctRows(
    List<AnswerPresentationRow> rows,
    AnswerPresentationKind kind,
  ) {
    final keys = <(String, String)>{};
    return rows.every((row) => keys.add((_refKey(row.source), row.quote))) &&
        (kind != AnswerPresentationKind.chart ||
            rows.map((row) => row.source.sourceId).toSet().length ==
                rows.length);
  }

  static bool _validSize(Object? value) =>
      value is List<Object?> && value.length >= 2 && value.length <= 6;

  static AnswerPresentationKind? _parseKind(Object? value) =>
      AnswerPresentationKind.values
          .where((kind) => kind.name == value)
          .firstOrNull;

  static String? _parseMetric(AnswerPresentationKind? kind, Object? value) =>
      kind == AnswerPresentationKind.chart &&
          value is String &&
          RegExp(r'^[a-zA-Z]+(?: [a-zA-Z]+){0,4}$').hasMatch(value) &&
          value.length <= 48
      ? value
      : null;

  static DateTime? _sortableDate(String value) {
    // Accept only a complete, explicit calendar date. Do not anchor a partial
    // or relative date to a meeting's recording metadata.
    final month = '(?:${_months.join('|')})';
    final literal = RegExp(
      r'^(?:\d{4}-\d{2}-\d{2}|'
      '$month [0-9]{1,2},? [0-9]{4}|[0-9]{1,2} $month [0-9]{4})'
      r'$',
      caseSensitive: false,
    );
    if (!literal.hasMatch(value)) return null;
    final normalized = value.replaceFirstMapped(
      RegExp(r'^([A-Za-z]+ [0-9]{1,2}) ([0-9]{4})$'),
      (match) => '${match[1]}, ${match[2]}',
    );
    final (date, _) = _parseTemporalDate(normalized, null);
    if (date?.year == null) return null;
    return DateTime.utc(date!.year!, date.month, date.day);
  }

  static bool _validValue(
    AnswerPresentationKind kind,
    String quote,
    String? metric,
    Object? value,
  ) {
    if (kind == AnswerPresentationKind.table) return value == null;
    if (value is! String || value.length > 32) return false;
    if (kind == AnswerPresentationKind.timeline) {
      final date = _sortableDate(value);
      return date != null &&
          RegExp('(?<![\\w-])${RegExp.escape(value)}(?![\\w-])')
              .hasMatch(quote);
    }
    if (!RegExp(r'^-?(?:0|[1-9][0-9]{0,8})(?:\.[0-9]{1,4})?$')
        .hasMatch(value)) {
      return false;
    }
    // Strip display context for validation while publishing the full source.
    final speaker =
        _speakerPrefix(quote) ?? _numberedChartSpeaker.matchAsPrefix(quote);
    final start = speaker?.end ?? 0;
    final meeting = _chartMeetingLead.matchAsPrefix(quote.substring(start));
    final clause = quote.substring(start + (meeting?.end ?? 0));
    return RegExp(
      '^(?:(?:We (?:have|had|counted|recorded|logged)|There (?:are|were)) )?'
      '${RegExp.escape(value)} ${RegExp.escape(metric!)}[.!]?'
      r'$',
      caseSensitive: false,
    ).hasMatch(clause);
  }
}

final class AnswerPresentationRow {
  const AnswerPresentationRow._(
    this.source,
    this.quote,
    this.meetingId,
    this.value,
  );

  final SourceRef source;
  final String quote;
  final String? meetingId;
  final String? value;

  Map<String, Object?> toJson() => {
    'source': source.toJson(),
    'quote': quote,
    'meeting': ?meetingId,
    'value': ?value,
  };
}

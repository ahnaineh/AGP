part of 'runtime.dart';

// A portable writer checkpoint contains host-issued offers and exact source
// coordinates. It carries neither a provider continuation nor transcript text.
final class _WriterHandoff {
  const _WriterHandoff(this.excerpts, this.offers, this.reviews, this.fields);

  final Map<String, EvidenceExcerpt> excerpts;
  final Map<String, _TemporalStatement> offers;
  final Map<String, _CurrentStatusReview> reviews;
  final List<_FieldCheck> fields;

  static Map<String, Object?>? capture({
    required Iterable<EvidenceExcerpt> excerpts,
    required Map<String, _TemporalStatement> offers,
    required Map<String, _CurrentStatusReview> reviews,
    required Map<String, dynamic>? record,
    List<_FieldCheck> fields = const [],
    required Iterable<String> decisionLimits,
  }) {
    final bindings = <String, Map<int, String>>{};
    for (final entry in offers.entries) {
      final line = entry.value;
      if (line.start case final start?) {
        (bindings[_refKey(line.source)] ??= {})[start] = entry.key;
      }
    }
    if (excerpts.isEmpty ||
        bindings.isEmpty ||
        excerpts.any((excerpt) => excerpt._generation == null)) {
      return null;
    }
    return {
      'excerpts': [
        for (final excerpt in excerpts)
          {
            'source': excerpt.source.toJson(),
            'generation': excerpt._generation,
            'digest': _digest(excerpt.text),
            'offers': {
              for (final item
                  in (bindings[_refKey(excerpt.source)] ??
                          const <int, String>{})
                      .entries)
                item.value: item.key,
            },
            'review': ?reviews[_refKey(excerpt.source)]?.name,
          },
      ],
      'record': ?record,
      if (fields.isNotEmpty) 'fields': fields.map(_fieldCheckWire).toList(),
      'limits': decisionLimits.toSet().toList(),
    };
  }

  static String _digest(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  static Future<_WriterHandoff?> reopen(
    MemoryStore store,
    Map<String, Object?> saved, {
    void Function()? reserveOperation,
  }) async {
    try {
      final excerpts = <String, EvidenceExcerpt>{};
      final offers = <String, _TemporalStatement>{};
      final reviews = <String, _CurrentStatusReview>{};
      for (final item in saved['excerpts'] as List<Object?>) {
        final entry = _object(item);
        final ref = SourceRef.fromJson(_object(entry['source']));
        if (ref.historical || ref.startUtf16 == null) return null;
        reserveOperation?.call();
        final passage = await store.readCitedPassage(ref);
        if (passage == null ||
            passage.generation != entry['generation'] ||
            _digest(passage.text) != entry['digest']) {
          return null;
        }
        final excerpt = EvidenceExcerpt._fromPassage(ref, passage);
        final key = _refKey(ref);
        if (excerpts.containsKey(key)) return null;
        excerpts[key] = excerpt;
        if (entry['review'] case final String review) {
          reviews[key] = _CurrentStatusReview.values.byName(review);
        }
        final statements = {
          for (final line in _writerStatements(excerpt)) line.start: line,
        };
        for (final binding in _object(entry['offers']).entries) {
          final line = statements[binding.value];
          if (line == null ||
              offers.containsKey(binding.key) ||
              !_writerOfferId.hasMatch(binding.key)) {
            return null;
          }
          offers[binding.key] = line;
        }
      }
      return offers.isEmpty
          ? null
          : _WriterHandoff(
              excerpts,
              offers,
              reviews,
              _fieldChecks(saved['fields']),
            );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  List<Map<String, Object?>> toWire() {
    final marks = excerpts.map(
      (key, excerpt) => MapEntry(key, _MarkedExcerpt(excerpt)),
    );
    for (final entry in offers.entries) {
      marks[_refKey(entry.value.source)]!.add(entry.key, entry.value);
    }
    return [
      for (final mark in marks.values)
        {
          ...mark.toJson(),
          'meeting_id': ?mark.excerpt._meetingId,
          'recorded_at': ?mark.excerpt._recordedAt?.toUtc().toIso8601String(),
        },
    ];
  }
}

final _writerOfferId = RegExp(r'^st_[A-Za-z0-9_-]{16}_[1-9][0-9]*$');

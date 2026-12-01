import 'dart:math' as math;

import 'package:agp_memory/agp_memory.dart';

/// Feature-hashing encoder over words and character n-grams.
///
/// Not a semantic model: it knows no synonyms. A deterministic, untuned
/// stand-in that exercises the vector path in tests without a model.
class HashingEncoder implements EmbeddingEncoder {
  HashingEncoder({this.dimensions = 256});
  final int dimensions;

  @override
  late final EmbeddingProfile profile = EmbeddingProfile(
    modelArtifact: 'feature-hashing',
    modelRevision: 'fnv1a-word+char3-5-v1',
    runtime: 'dart',
    quantization: 'none',
    dimensions: dimensions,
    normalization: 'unit',
    preprocessing: 'lowercase-words',
    queryInstruction: '',
    documentInstruction: '',
  );

  static int _fnv(String s) {
    var h = 0x811c9dc5;
    for (final unit in s.codeUnits) {
      h ^= unit;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  ProfileVector _encode(String text) {
    final v = List<double>.filled(dimensions, 0);
    void add(String feature, double weight) {
      final h = _fnv(feature);
      v[h % dimensions] += (h & 0x80000000) == 0 ? weight : -weight;
    }

    for (final w in words(text)) {
      add('w:$w', 1);
      final padded = '<$w>';
      for (var n = 3; n <= 5; n++) {
        for (var i = 0; i + n <= padded.length; i++) {
          add('c:${padded.substring(i, i + n)}', 0.3);
        }
      }
    }
    final norm = math.sqrt(v.fold<double>(0, (s, x) => s + x * x));
    if (norm == 0) v[0] = 1;
    return ProfileVector(
      profileId: profile.id,
      values: norm == 0 ? v : [for (final x in v) x / norm],
    );
  }

  @override
  Future<ProfileVector> encodeDocument(String text) async => _encode(text);

  @override
  Future<ProfileVector> encodeQuery(String text) async => _encode(text);
}

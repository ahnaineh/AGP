import 'package:agp_memory/agp_memory.dart';

/// Deliberately tiny deterministic concept dictionary for mechanics tests only.
/// It is not an embedding model, trained baseline or semantic-quality evidence.
class SyntheticEncoder implements EmbeddingEncoder {
  @override
  final profile = EmbeddingProfile(
    modelArtifact: 'synthetic-concept-dictionary',
    modelRevision: 'v1',
    runtime: 'dart-test-only',
    quantization: 'none',
    dimensions: 6,
    normalization: 'none',
    preprocessing: 'lowercase-dictionary-v1',
    queryInstruction: '',
    documentInstruction: '',
  );
  static const concepts = [
    ['launch', 'release', 'shipment', 'postpone'],
    ['kiosk', 'terminal', 'export', 'archive', 'folder'],
    ['payment', 'billing', 'tests', 'checks'],
    ['catering', 'food', 'lunch'],
    ['monday', 'tuesday', 'friday'],
  ];
  ProfileVector _encode(String text) {
    final lower = text.toLowerCase();
    return ProfileVector(
      profileId: profile.id,
      values: [
        for (final words in concepts) words.any(lower.contains) ? 1 : 0,
        0.1, // Nonzero fallback; intentionally weak on rare identifiers.
      ],
    );
  }

  @override
  Future<ProfileVector> encodeDocument(String text) async => _encode(text);
  @override
  Future<ProfileVector> encodeQuery(String text) async => _encode(text);
}

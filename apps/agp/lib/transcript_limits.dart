import 'dart:convert';
import 'dart:typed_data';

/// Count Unicode scalars. Combining marks count individually.
const maxTranscriptScalars = 12000;
const maxTranscriptBytes = maxTranscriptScalars * 4;

bool transcriptFits(String text) {
  var count = 0;
  for (final scalar in text.runes) {
    if (++count > maxTranscriptScalars ||
        (scalar >= 0xd800 && scalar <= 0xdfff)) {
      return false;
    }
  }
  return text.trim().isNotEmpty;
}

/// Bounds raw file bytes before decoding, then applies the pasted-text limit.
Future<String> readTranscript(Stream<List<int>> input) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in input) {
    if (chunk.length > maxTranscriptBytes - bytes.length) {
      throw const FormatException('Transcript file exceeds byte limit');
    }
    bytes.add(chunk);
  }
  final text = utf8.decode(bytes.takeBytes());
  if (!transcriptFits(text)) {
    throw const FormatException('Transcript text is empty or too long');
  }
  return text;
}

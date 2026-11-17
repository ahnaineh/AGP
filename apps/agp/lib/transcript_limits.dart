import 'dart:convert';
import 'dart:typed_data';

/// Local admission limit for one complete transcript revision.
const maxTranscriptBytes = 256 * 1024;
const transcriptSizeLabel = '${maxTranscriptBytes ~/ 1024} KiB';
const transcriptAdmissionMessage =
    'Enter non-blank transcript text up to $transcriptSizeLabel in valid UTF-8.';

bool transcriptFits(String text) {
  // UTF-8 never uses fewer bytes than the number of valid UTF-16 code units.
  if (text.length > maxTranscriptBytes) return false;
  var bytes = 0;
  for (final scalar in text.runes) {
    if (scalar >= 0xd800 && scalar <= 0xdfff) return false;
    bytes += switch (scalar) {
      <= 0x7f => 1,
      <= 0x7ff => 2,
      <= 0xffff => 3,
      _ => 4,
    };
    if (bytes > maxTranscriptBytes) return false;
  }
  return text.trim().isNotEmpty;
}

/// Bounds raw file bytes before decoding and preserves the complete text.
Future<String> readTranscript(Stream<List<int>> input) async {
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in input) {
    if (chunk.length > maxTranscriptBytes - bytes.length) {
      throw const FormatException(
        'Transcript file exceeds $transcriptSizeLabel.',
      );
    }
    bytes.add(chunk);
  }
  final data = bytes.takeBytes();
  final String decoded;
  try {
    decoded = utf8.decode(data);
  } on FormatException {
    throw const FormatException('Choose a valid UTF-8 transcript file.');
  }
  if (decoded.trim().isEmpty) {
    throw const FormatException('Transcript text is blank.');
  }
  // Dart's UTF-8 decoder removes an initial BOM. Restore it for round trips.
  final hasBom =
      data.length >= 3 && data[0] == 0xef && data[1] == 0xbb && data[2] == 0xbf;
  return hasBom ? '\ufeff$decoded' : decoded;
}

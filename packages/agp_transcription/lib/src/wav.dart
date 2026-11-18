import 'dart:convert';
import 'dart:typed_data';

import 'transcription.dart';

/// Validates a finite 16 kHz, mono PCM16 RIFF/WAVE window.
int wavDurationMs(Uint8List wav) {
  const invalidWave = TranscriptionException(
    TranscriptionFailure.invalidAudio,
    'Expected a complete mono 16 kHz PCM16 WAV.',
  );
  if (wav.length < 44) throw invalidWave;
  final bytes = ByteData.sublistView(wav);
  String tag(int offset) => latin1.decode(wav.sublist(offset, offset + 4));
  int uint16(int offset) => bytes.getUint16(offset, Endian.little);
  int uint32(int offset) => bytes.getUint32(offset, Endian.little);

  if (tag(0) != 'RIFF' || tag(8) != 'WAVE' || uint32(4) != wav.length - 8) {
    throw invalidWave;
  }

  var hasFormat = false;
  int? dataBytes;
  var offset = 12;
  while (offset + 8 <= wav.length) {
    final chunk = tag(offset);
    final size = uint32(offset + 4);
    final start = offset + 8;
    offset = start + size + (size.isOdd ? 1 : 0);
    if (offset > wav.length) throw invalidWave;

    if (chunk == 'fmt ') {
      if (hasFormat ||
          size < 16 ||
          uint16(start) != 1 ||
          uint16(start + 2) != 1 ||
          uint32(start + 4) != 16000 ||
          uint32(start + 8) != 32000 ||
          uint16(start + 12) != 2 ||
          uint16(start + 14) != 16) {
        throw invalidWave;
      }
      hasFormat = true;
    } else if (chunk == 'data') {
      if (!hasFormat || dataBytes != null || size == 0 || size.isOdd) {
        throw invalidWave;
      }
      dataBytes = size;
    }
  }

  if (offset != wav.length || dataBytes == null) throw invalidWave;
  return dataBytes ~/ 32;
}

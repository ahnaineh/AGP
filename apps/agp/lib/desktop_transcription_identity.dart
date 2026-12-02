import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

String transcriptionDigest(List<Object?> values) =>
    sha256.convert(utf8.encode(jsonEncode(values))).toString();

final class TranscriptionFileIdentity {
  TranscriptionFileIdentity._(this.file, this._stat, this.digest);

  final File file;
  final FileStat _stat;
  final String digest;

  static Future<TranscriptionFileIdentity> read(File file) async {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file || stat.size == 0) {
      throw const FormatException('Select existing, nonempty local files.');
    }
    final digest = await sha256.bind(file.openRead()).first;
    final identity = TranscriptionFileIdentity._(file, stat, digest.toString());
    await identity.check();
    return identity;
  }

  Future<void> check() async {
    final latest = await file.stat();
    if (latest.type != _stat.type ||
        latest.size != _stat.size ||
        latest.modified != _stat.modified ||
        latest.changed != _stat.changed) {
      throw const FormatException(
        'A selected file changed during transcription.',
      );
    }
  }
}

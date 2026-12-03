import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'artifacts.dart';
import 'profiles.dart';

final class ModelDownloadCancelled implements Exception {
  const ModelDownloadCancelled();
  @override
  String toString() => 'Model download cancelled';
}

/// A complete file whose SHA-256 differs from its pin. It is deleted.
final class ModelHashMismatch implements Exception {
  const ModelHashMismatch(this.file);
  final String file;
  @override
  String toString() =>
      'Downloaded $file does not match its pinned SHA-256. It was deleted.';
}

final class ModelDownloadCancellation {
  final _cancelled = Completer<void>();
  bool get isCancelled => _cancelled.isCompleted;
  void cancel() {
    if (!isCancelled) _cancelled.complete();
  }
}

/// Downloaded, non-bundled model profiles under [root]. Each profile is staged
/// in `<name>.partial`, where unfinished files keep a `.part` suffix so a later
/// call resumes them. Only a fully verified stage is renamed into place.
final class EmbeddingModelStore {
  EmbeddingModelStore(this.root, {this.source});

  final Directory root;

  /// Replaces the Hugging Face host. Tests use a local server.
  final Uri? source;

  Directory directoryFor(EmbeddingModelProfile profile) =>
      Directory(p.join(root.path, profile.installName));

  Directory _stageFor(EmbeddingModelProfile profile) =>
      Directory('${directoryFor(profile).path}.partial');

  /// Presence only. Opening a model verifies every hash again.
  Future<bool> isDownloaded(EmbeddingModelProfile profile) async =>
      profile.bundled || await directoryFor(profile).exists();

  Future<void> delete(EmbeddingModelProfile profile) async {
    if (profile.bundled) throw ArgumentError('The bundled model is built in');
    for (final directory in [directoryFor(profile), _stageFor(profile)]) {
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  }

  Future<Directory> download(
    EmbeddingModelProfile profile, {
    void Function(int received, int total)? onProgress,
    ModelDownloadCancellation? cancellation,
  }) async {
    if (profile.bundled) throw ArgumentError('The bundled model is built in');
    final target = directoryFor(profile);
    if (await target.exists()) {
      await profile.verifyInstalled(target);
      return target;
    }
    final stage = await _stageFor(profile).create(recursive: true);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30)
      ..autoUncompress = false;
    unawaited(
      cancellation?._cancelled.future.then((_) => client.close(force: true)),
    );
    final total = profile.downloadBytes;
    var done = 0;
    try {
      for (final role in modelFileRoles) {
        final pin = profile.files[role]!.$2;
        final file = File(p.join(stage.path, pin.path));
        // A staged file from an earlier attempt is re-verified, not trusted.
        if (await file.exists() && !await _matches(file, pin)) {
          await file.delete();
        }
        if (!await file.exists()) {
          await _fetch(
            client,
            profile.url(role, source: source),
            pin,
            File('${file.path}.part'),
            (bytes) => onProgress?.call(done + bytes, total),
            cancellation,
          );
          await File('${file.path}.part').rename(file.path);
        }
        done += pin.bytes;
        onProgress?.call(done, total);
      }
      await profile.verifyInstalled(stage);
      // Cancelling during verification must not install the model.
      if (cancellation?.isCancelled ?? false) {
        throw const ModelDownloadCancelled();
      }
      await stage.rename(target.path);
      return target;
    } catch (_) {
      if (cancellation?.isCancelled ?? false) {
        throw const ModelDownloadCancelled();
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  /// True when an earlier attempt left files to resume or discard.
  Future<bool> hasPartial(EmbeddingModelProfile profile) =>
      _stageFor(profile).exists();

  static Future<bool> _matches(File file, E5ArtifactPin pin) async =>
      await file.length() == pin.bytes &&
      (await sha256.bind(file.openRead()).first).toString() == pin.sha256Hex;

  /// Hugging Face redirects large files to its CDN. Only its own hosts, or
  /// the configured source host itself, may serve the bytes.
  static bool trustedRedirect(Uri origin, Uri next) {
    final host = next.host.toLowerCase();
    if (next.scheme == origin.scheme && host == origin.host.toLowerCase()) {
      return true;
    }
    return next.scheme == 'https' &&
        (host == 'huggingface.co' ||
            host.endsWith('.huggingface.co') ||
            host == 'hf.co' ||
            host.endsWith('.hf.co'));
  }

  /// Raw bytes only: compressed bodies would break lengths, hashes and
  /// resume offsets.
  static Future<HttpClientResponse> _get(
    HttpClient client,
    Uri url,
    int from,
  ) async {
    var current = url;
    for (var hop = 0; hop <= 5; hop++) {
      final request = await client.getUrl(current);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (from > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
      }
      final response = await request.close().timeout(
        const Duration(seconds: 60),
      );
      if (!response.isRedirect) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().catchError((_) {});
      final next = location == null ? null : current.resolve(location);
      if (next == null || !trustedRedirect(url, next)) {
        throw HttpException(
          'Refused a redirect to ${next?.host ?? 'nowhere'}',
          uri: next ?? current,
        );
      }
      current = next;
    }
    throw HttpException('Too many redirects', uri: url);
  }

  static Future<void> _fetch(
    HttpClient client,
    Uri url,
    E5ArtifactPin pin,
    File part,
    void Function(int bytes) onProgress,
    ModelDownloadCancellation? cancellation,
  ) async {
    var have = await part.exists() ? await part.length() : 0;
    if (have > pin.bytes) {
      await part.delete();
      have = 0;
    }
    if (have < pin.bytes) {
      final response = await _get(client, url, have);
      final resumed =
          have > 0 &&
          response.statusCode == HttpStatus.partialContent &&
          (response.headers.value(HttpHeaders.contentRangeHeader) ?? '')
              .startsWith('bytes $have-');
      if (!resumed && response.statusCode != HttpStatus.ok) {
        await response.drain<void>().catchError((_) {});
        // Keep the partial file for a transient error such as 503. Only an
        // unsatisfiable range means the partial file itself is wrong.
        if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
            await part.exists()) {
          await part.delete();
        }
        throw HttpException(
          'HTTP ${response.statusCode} while downloading ${pin.path}',
          uri: url,
        );
      }
      if (response.headers.value(HttpHeaders.contentEncodingHeader)
          case final encoding? when encoding != 'identity') {
        await response.drain<void>().catchError((_) {});
        throw HttpException(
          'Unexpected $encoding encoding for ${pin.path}',
          uri: url,
        );
      }
      if (!resumed) have = 0;
      final out = await part.open(
        mode: resumed ? FileMode.append : FileMode.write,
      );
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 60),
        )) {
          if (cancellation?.isCancelled ?? false) {
            throw const ModelDownloadCancelled();
          }
          have += chunk.length;
          if (have > pin.bytes) break;
          await out.writeFrom(chunk);
          onProgress(have);
        }
      } finally {
        await out.close();
      }
      if (have < pin.bytes) {
        throw HttpException('Download of ${pin.path} ended early', uri: url);
      }
    }
    if (have != pin.bytes || !await _matches(part, pin)) {
      await part.delete();
      throw ModelHashMismatch(pin.path);
    }
  }
}

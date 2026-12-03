import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'artifacts_test.dart' as fixtures;

const _revision = '0123456789abcdef0123456789abcdef01234567';

/// Serves tiny synthetic files from 127.0.0.1. No real model is involved.
final class _Server {
  _Server(this.files);

  final Map<String, List<int>> files;
  final ranges = <String?>[];
  final requests = <String>[];
  final encodings = <String?>[];
  bool honourRange = true;
  int? failNextWith;
  String? redirectModelTo;
  Completer<void>? holdModelAfterHalf;
  late final HttpServer _server;

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}/');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_serve);
  }

  Future<void> _serve(HttpRequest request) async {
    final name = p.posix.basename(request.uri.path);
    requests.add(request.uri.path);
    final range = request.headers.value(HttpHeaders.rangeHeader);
    ranges.add(range);
    final accepted = request.headers.value(HttpHeaders.acceptEncodingHeader);
    encodings.add(accepted);
    final response = request.response;
    var body = files[name];
    try {
      if (body == null ||
          !(request.uri.path.startsWith('/test/tiny/resolve/$_revision/') ||
              request.uri.path.startsWith('/mirror/'))) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (failNextWith case final status?) {
        failNextWith = null;
        response.statusCode = status;
        return;
      }
      if (redirectModelTo case final location?
          when name == 'model.onnx' &&
              !request.uri.path.startsWith('/mirror/')) {
        response.statusCode = HttpStatus.found;
        response.headers.set(HttpHeaders.locationHeader, location);
        return;
      }
      // Like Hugging Face, compress small JSON files unless told not to.
      if (name.endsWith('.json') && (accepted ?? '').contains('gzip')) {
        body = gzip.encode(body);
        response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
      }
      var start = 0;
      if (range != null && honourRange) {
        start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-${body.length - 1}/${body.length}',
        );
      }
      response.contentLength = body.length - start;
      response.headers.contentType = ContentType.binary;
      final hold = holdModelAfterHalf;
      if (name == 'model.onnx' && hold != null && start == 0) {
        holdModelAfterHalf = null;
        response.add(body.sublist(0, body.length ~/ 2));
        await response.flush();
        await hold.future;
        response.add(body.sublist(body.length ~/ 2));
      } else {
        response.add(body.sublist(start));
      }
    } finally {
      await response.close().catchError((_) {});
    }
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  late Directory root;
  late _Server server;
  late Map<String, List<int>> served;
  late EmbeddingModelProfile profile;
  late EmbeddingModelStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('agp-model-download-');
    // Inert bytes for the model; valid E5-shaped metadata for the rest.
    final model = Uint8List.fromList(
      List.generate(256 * 1024, (i) => (i * 31) % 251),
    );
    final original = <E5ArtifactRole, List<int>>{
      E5ArtifactRole.model: model,
      E5ArtifactRole.tokenizer: utf8.encode(jsonEncode(fixtures.tokenizer)),
      E5ArtifactRole.modelConfig: utf8.encode(jsonEncode(fixtures.config)),
      E5ArtifactRole.tokenizerConfig: utf8.encode(
        jsonEncode(fixtures.tokenizerConfig),
      ),
    };
    final names = {
      E5ArtifactRole.model: 'model.onnx',
      E5ArtifactRole.tokenizer: 'tokenizer.json',
      E5ArtifactRole.modelConfig: 'config.json',
      E5ArtifactRole.tokenizerConfig: 'tokenizer_config.json',
    };
    profile = EmbeddingModelProfile(
      id: 'tiny',
      displayName: 'Tiny',
      repo: 'test/tiny',
      revision: _revision,
      files: {
        for (final MapEntry(key: role, value: bytes) in original.entries)
          role: (
            'onnx/${names[role]}',
            E5ArtifactPin(
              path: names[role]!,
              sha256Hex: sha256.convert(bytes).toString(),
              bytes: bytes.length,
            ),
          ),
      },
      architecture: 'bert',
      dimensions: 384,
      maxTokens: 512,
      vocabSize: 250037,
      queryPrefix: 'query: ',
      passagePrefix: 'passage: ',
      pooling: EmbeddingPooling.mean,
      quantization: 'none',
    );
    served = {
      for (final MapEntry(key: role, value: bytes) in original.entries)
        names[role]!: bytes,
    };
    server = _Server(served);
    await server.start();
    store = EmbeddingModelStore(
      Directory(p.join(root.path, 'models')),
      source: server.uri,
    );
  });

  tearDown(() async {
    server.holdModelAfterHalf?.complete();
    await server.close();
    await root.delete(recursive: true);
  });

  test('downloads, verifies and publishes atomically with progress', () async {
    final progress = <int>[];
    expect(await store.isDownloaded(profile), isFalse);
    final installed = await store.download(
      profile,
      onProgress: (received, total) {
        expect(total, profile.downloadBytes);
        progress.add(received);
      },
    );
    expect(installed.path, store.directoryFor(profile).path);
    expect(await store.isDownloaded(profile), isTrue);
    expect(progress.last, profile.downloadBytes);
    expect(progress, orderedEquals([...progress]..sort()));
    expect(await profile.verifyInstalled(installed), hasLength(4));
    expect(await store.root.list().map((e) => p.basename(e.path)).toList(), [
      profile.installName,
    ]);
    await store.delete(profile);
    expect(await store.isDownloaded(profile), isFalse);
  });

  test('rejects a hash mismatch and never publishes the file', () async {
    final model = served['model.onnx']!;
    served['model.onnx'] = [...model]..[7] ^= 0xff;
    await expectLater(
      store.download(profile),
      throwsA(
        isA<ModelHashMismatch>().having((e) => e.file, 'file', 'model.onnx'),
      ),
    );
    expect(await store.isDownloaded(profile), isFalse);
    final staged = await store.root
        .list(recursive: true)
        .map((entry) => p.basename(entry.path))
        .toList();
    expect(staged, isNot(contains('model.onnx')));
    expect(staged, isNot(contains('model.onnx.part')));
    await expectLater(
      profile.verifyInstalled(store.directoryFor(profile)),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a cancelled download resumes from its partial file', () async {
    final hold = server.holdModelAfterHalf = Completer<void>();
    final cancellation = ModelDownloadCancellation();
    await expectLater(
      store.download(
        profile,
        cancellation: cancellation,
        onProgress: (received, _) {
          if (received > 0) cancellation.cancel();
        },
      ),
      throwsA(isA<ModelDownloadCancelled>()),
    );
    hold.complete();
    expect(await store.isDownloaded(profile), isFalse);
    final part = File(
      p.join('${store.directoryFor(profile).path}.partial', 'model.onnx.part'),
    );
    final kept = await part.length();
    expect(kept, inExclusiveRange(0, served['model.onnx']!.length));

    await store.download(profile);
    expect(server.ranges, contains('bytes=$kept-'));
    expect(
      await profile.verifyInstalled(store.directoryFor(profile)),
      hasLength(4),
    );
  });

  test('restarts cleanly when the server ignores the range', () async {
    server.honourRange = false;
    final staged = await Directory(
      '${store.directoryFor(profile).path}.partial',
    ).create(recursive: true);
    // A stale partial with wrong bytes must not survive a full response.
    await File(p.join(staged.path, 'model.onnx.part')).writeAsBytes([1, 2, 3]);
    await store.download(profile);
    expect(server.ranges.first, 'bytes=3-');
    expect(
      await profile.verifyInstalled(store.directoryFor(profile)),
      hasLength(4),
    );
  });

  test('asks for uncompressed bytes so gzip cannot break hashes', () async {
    await store.download(profile);
    expect(server.encodings, everyElement('identity'));
    expect(
      await profile.verifyInstalled(store.directoryFor(profile)),
      hasLength(4),
    );
  });

  test('a transient server error keeps the partial file', () async {
    final hold = server.holdModelAfterHalf = Completer<void>();
    final cancellation = ModelDownloadCancellation();
    await expectLater(
      store.download(
        profile,
        cancellation: cancellation,
        onProgress: (received, _) {
          if (received > 0) cancellation.cancel();
        },
      ),
      throwsA(isA<ModelDownloadCancelled>()),
    );
    hold.complete();
    final part = File(
      p.join('${store.directoryFor(profile).path}.partial', 'model.onnx.part'),
    );
    final kept = await part.length();
    server.failNextWith = HttpStatus.serviceUnavailable;
    await expectLater(store.download(profile), throwsA(isA<HttpException>()));
    expect(await part.length(), kept);
    expect(await store.hasPartial(profile), isTrue);
    await store.download(profile);
    expect(server.ranges.where((r) => r == 'bytes=$kept-'), hasLength(2));
    expect(await store.hasPartial(profile), isFalse);
  });

  test('a damaged staged file is fetched again', () async {
    final stage = await Directory(
      '${store.directoryFor(profile).path}.partial',
    ).create(recursive: true);
    final config = served['config.json']!;
    await File(
      p.join(stage.path, 'config.json'),
    ).writeAsBytes([...config]..[0] ^= 1);
    await store.download(profile);
    expect(
      await profile.verifyInstalled(store.directoryFor(profile)),
      hasLength(4),
    );
  });

  test('cancelling during final verification does not install', () async {
    final cancellation = ModelDownloadCancellation();
    await expectLater(
      store.download(
        profile,
        cancellation: cancellation,
        onProgress: (received, total) {
          // Every file is in; only verification and publishing remain.
          if (received == total) cancellation.cancel();
        },
      ),
      throwsA(isA<ModelDownloadCancelled>()),
    );
    expect(await store.isDownloaded(profile), isFalse);
    expect(await store.hasPartial(profile), isTrue);
    await store.delete(profile);
    expect(await store.hasPartial(profile), isFalse);
  });

  test('redirects stay on the source or Hugging Face hosts', () async {
    final model = 'mirror/model.onnx';
    server.redirectModelTo = server.uri.resolve(model).toString();
    await store.download(profile);
    expect(server.requests, contains('/$model'));
    await store.delete(profile);

    server.redirectModelTo = server.uri
        .replace(host: 'localhost')
        .resolve(model)
        .toString();
    await expectLater(store.download(profile), throwsA(isA<HttpException>()));
    expect(await store.isDownloaded(profile), isFalse);

    final hf = Uri.parse('https://huggingface.co/x');
    for (final host in [
      'cdn-lfs.huggingface.co',
      'us.aws.cdn.hf.co',
      'hf.co',
    ]) {
      expect(
        EmbeddingModelStore.trustedRedirect(hf, Uri.https(host, '/f')),
        isTrue,
        reason: host,
      );
    }
    for (final next in [
      Uri.https('hf.co.example.com', '/f'),
      Uri.https('example.com', '/f'),
      Uri.http('cdn.hf.co', '/f'),
    ]) {
      expect(
        EmbeddingModelStore.trustedRedirect(hf, next),
        isFalse,
        reason: '$next',
      );
    }
  });

  test('the bundled model needs no download', () async {
    expect(await store.isDownloaded(EmbeddingModels.e5Small), isTrue);
    expect(() => store.download(EmbeddingModels.e5Small), throwsArgumentError);
    expect(server.requests, isEmpty);
  });
}

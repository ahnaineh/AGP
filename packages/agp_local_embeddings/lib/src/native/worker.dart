import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../artifacts.dart';
import '../encoding.dart';
import '../profiles.dart';
import '../provision.dart';
import '../queue.dart';
import 'ort.dart';
import 'tokenizer.dart';

/// Opens the pinned CPU bundle in a persistent worker. This path never downloads
/// or invokes native build hooks. A downloaded [profile] keeps the bundle's
/// runtime and tokenizer libraries and swaps in its verified model files.
Future<E5EncodingQueue> openNativeE5(
  Directory appModelDirectory, {
  int maxPending = 32,
  EmbeddingModelProfile? profile,
  Directory? profileDirectory,
}) async {
  if (maxPending < 1) throw ArgumentError.value(maxPending, 'maxPending');
  final bundle = await DesktopX64E5Bundle.verifyInstalled(appModelDirectory);
  final model = profile ?? EmbeddingModels.e5Small;
  final paths = model.bundled
      ? bundle.paths
      : {
          ...bundle.paths,
          ...await model.verifyInstalled(
            profileDirectory ??
                (throw ArgumentError.notNull('profileDirectory')),
          ),
        };
  return E5EncodingQueue.open(
    _NativeTransport(paths, model.dimensions),
    maxPending: maxPending,
    profile: model,
  );
}

final class _NativeTransport implements E5Transport {
  _NativeTransport(this.paths, this.dimensions);

  final Map<E5ArtifactRole, String> paths;
  final int dimensions;
  final _events = ReceivePort();
  late final StreamIterator<Object?> _messages;
  SendPort? _commands;
  bool _spawned = false;
  bool _exited = false;

  @override
  Future<E5Signature> initialize() async {
    _messages = StreamIterator(_events.cast<Object?>());
    await Isolate.spawn(
      _serve,
      (paths, dimensions, _events.sendPort),
      onExit: _events.sendPort,
      onError: _events.sendPort,
      debugName: 'agp-e5-cpu',
    );
    _spawned = true;
    final (port, signature) = await _read() as (SendPort, E5Signature);
    _commands = port;
    return signature;
  }

  Future<Object?> _read() async {
    if (_exited) throw StateError('E5 worker exited');
    if (!await _messages.moveNext() || _messages.current == null) {
      _exited = true;
      throw StateError('E5 worker exited');
    }
    return switch (_messages.current) {
      (String message, String stack) => throw RemoteError(message, stack),
      [String message, String stack] => throw RemoteError(message, stack),
      final value => value,
    };
  }

  @override
  Future<List<int>> tokenizeUntruncated(String prefixedText) async {
    _commands!.send(prefixedText);
    return await _read() as List<int>;
  }

  @override
  Future<E5HiddenState> run(E5Input input) async {
    _commands!.send(input);
    return await _read() as E5HiddenState;
  }

  @override
  Future<void> dispose() async {
    try {
      if (_spawned && !_exited) {
        if (_commands case final commands?) {
          commands.send(null);
          await _read();
        }
        // Do not return before the isolate has released its native resources.
        if (!_exited) await _messages.moveNext();
      }
    } finally {
      _events.close();
      await _messages.cancel();
    }
  }
}

Future<void> _serve((Map<E5ArtifactRole, String>, int, SendPort) start) async {
  final (paths, dimensions, results) = start;
  final commands = ReceivePort();
  NativeE5Tokenizer? tokenizer;
  OrtSession? session;
  var draining = false;
  try {
    tokenizer = NativeE5Tokenizer(
      paths[E5ArtifactRole.tokenizerLibrary]!,
      paths[E5ArtifactRole.tokenizer]!,
    );
    session = OrtSession(
      paths[E5ArtifactRole.runtimeLibrary]!,
      paths[E5ArtifactRole.model]!,
      dimensions: dimensions,
    );
    results.send((commands.sendPort, session.signature));
    await for (final Object? command in commands) {
      if (command == null) {
        draining = true;
        break;
      }
      try {
        results.send(switch (command) {
          String text => tokenizer.tokenize(text),
          E5Input input => session.run(input),
          _ => throw ArgumentError('Unknown E5 worker command'),
        });
      } catch (error, stack) {
        results.send((error.toString(), stack.toString()));
      }
    }
  } finally {
    commands.close();
    try {
      session?.dispose();
    } finally {
      tokenizer?.dispose();
    }
  }
  if (draining) results.send(true);
}

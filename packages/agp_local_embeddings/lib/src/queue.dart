import 'dart:async';

import 'encoding.dart';
import 'profiles.dart';

/// Backend for the serialized E5 tokenizer and session.
/// A native implementation must own its session/tokenizer in one persistent
/// worker isolate, introspect the session, and return only Dart-owned values.
abstract interface class E5Transport {
  Future<E5Signature> initialize();

  /// Include special tokens; disable tokenizer truncation and padding. Preserve
  /// the full prefixed text, including embedded NUL and Unicode. No network.
  Future<List<int>> tokenizeUntruncated(String prefixedText);
  Future<E5HiddenState> run(E5Input input);

  /// Release session, options, tokenizer and native allocations. Must tolerate
  /// initialization failing partway through. Called once after work drains.
  Future<void> dispose();
}

final class E5Cancelled implements Exception {
  const E5Cancelled();
  @override
  String toString() =>
      'E5 encoding cancelled; native work may still be draining';
}

/// Cooperative discard flag. Cancellation never claims to interrupt native run.
final class E5Cancellation {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// Serial admission/lifetime core, intended to sit outside a persistent native
/// worker. This class itself does not create an isolate or native resources.
final class E5EncodingQueue {
  E5EncodingQueue._(this._transport, this.maxPending, this.profile);

  static Future<E5EncodingQueue> open(
    E5Transport transport, {
    int maxPending = 32,
    EmbeddingModelProfile? profile,
  }) async {
    if (maxPending < 1) throw ArgumentError.value(maxPending, 'maxPending');
    final model = profile ?? EmbeddingModels.e5Small;
    final queue = E5EncodingQueue._(transport, maxPending, model);
    try {
      (await transport.initialize()).validate(model.dimensions);
      return queue;
    } catch (_) {
      // Keep the initialization error if cleanup also fails.
      try {
        await transport.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  final E5Transport _transport;
  final int maxPending;
  final EmbeddingModelProfile profile;
  Future<void> _tail = Future<void>.value();
  Future<void>? _disposal;
  bool _closing = false;
  int _pending = 0;

  int get pending => _pending;

  Future<List<double>> encode(
    String text,
    E5Mode mode, {
    E5Cancellation? cancellation,
  }) => _encodePrepared(profile.format(text, mode), cancellation: cancellation);

  /// Counts the entire formatted input, including special tokens. Over-capacity
  /// counts are returned so chunk planning can shorten its candidate.
  Future<int> countPrepared(String formattedText) => _enqueue(
    null,
    (checkCancellation) async =>
        (await _transport.tokenizeUntruncated(formattedText)).length,
  );

  /// Retokenizes the identical formatted input and checks the count before
  /// inference. This path applies no additional formatting.
  Future<List<double>> encodePrepared(
    String formattedText, {
    required int expectedTokenCount,
    E5Cancellation? cancellation,
  }) => _encodePrepared(
    formattedText,
    expectedTokenCount: expectedTokenCount,
    cancellation: cancellation,
  );

  Future<List<double>> _encodePrepared(
    String formattedText, {
    int? expectedTokenCount,
    E5Cancellation? cancellation,
  }) => _enqueue(cancellation, (checkCancellation) async {
    final tokens = await _transport.tokenizeUntruncated(formattedText);
    checkCancellation();
    if (expectedTokenCount != null && tokens.length != expectedTokenCount) {
      throw FormatException('Prepared E5 token count changed');
    }
    final input = E5Input.fromTokens(tokens, profile);
    final hidden = await _transport.run(input);
    checkCancellation();
    return e5Pool(hidden, input.attentionMask, profile);
  });

  Future<T> _enqueue<T>(
    E5Cancellation? cancellation,
    Future<T> Function(void Function()) work,
  ) {
    if (_closing) return Future.error(StateError('E5 queue is closing'));
    if (cancellation?.isCancelled ?? false) {
      return Future.error(const E5Cancelled());
    }
    if (_pending >= maxPending) {
      return Future.error(StateError('E5 queue is full'));
    }
    _pending++;
    final result = Completer<T>();
    void checkCancellation() {
      if (cancellation?.isCancelled ?? false) throw const E5Cancelled();
    }

    _tail = _tail.then((_) async {
      try {
        checkCancellation();
        result.complete(await work(checkCancellation));
      } catch (error, stack) {
        result.completeError(error, stack);
      } finally {
        _pending--;
      }
    });
    return result.future;
  }

  /// Rejects new work, drains admitted requests, then disposes exactly once.
  /// Cancel individual queued requests with their flags before calling this
  /// if their output is unwanted. Running native work is always awaited.
  Future<void> dispose() {
    _closing = true;
    return _disposal ??= _tail.then((_) => _transport.dispose());
  }
}

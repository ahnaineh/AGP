import 'dart:async';

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:test/test.dart';

final class ScriptedTransport implements E5Transport {
  final texts = <String>[];
  final started = StreamController<void>.broadcast(sync: true);
  Completer<void>? runGate;
  Completer<void>? tokenGate;
  bool badSignature = false;
  bool failRun = false;
  bool failInit = false;
  bool failDispose = false;
  int initCount = 0, runCount = 0, disposalCount = 0;
  List<int> tokens = [0, 42, 2];

  @override
  Future<E5Signature> initialize() async {
    initCount++;
    if (failInit) throw StateError('partial initialization');
    return E5Signature(
      inputs: {
        'input_ids': E5TensorSpec('int64', [1, null]),
        'attention_mask': E5TensorSpec('int64', [1, null]),
      },
      outputs: {
        'last_hidden_state': E5TensorSpec('float32', [
          1,
          null,
          badSignature ? 768 : 384,
        ]),
      },
    );
  }

  @override
  Future<List<int>> tokenizeUntruncated(String prefixedText) async {
    texts.add(prefixedText);
    await tokenGate?.future;
    return tokens;
  }

  @override
  Future<E5HiddenState> run(E5Input input) async {
    runCount++;
    started.add(null);
    await runGate?.future;
    if (failRun) {
      failRun = false;
      throw StateError('run failed');
    }
    return E5HiddenState(
      shape: [1, input.ids.length, 384],
      values: [
        for (var token = 0; token < input.ids.length; token++) ...[
          1.0,
          ...List<double>.filled(383, 0),
        ],
      ],
    );
  }

  @override
  Future<void> dispose() async {
    disposalCount++;
    await started.close();
    if (failDispose) throw StateError('dispose failed');
  }
}

void main() {
  test(
    'prepared text is used verbatim and count mismatch stops dispatch',
    () async {
      final transport = ScriptedTransport();
      final queue = await E5EncodingQueue.open(transport);
      addTearDown(queue.dispose);
      const text = 'passage: query: a\u0000😀';
      expect(await queue.countPrepared(text), 3);
      await expectLater(
        queue.encodePrepared(text, expectedTokenCount: 2),
        throwsFormatException,
      );
      expect(transport.runCount, 0);
      expect(
        (await queue.encodePrepared(text, expectedTokenCount: 3)).first,
        1,
      );
      transport.tokens = [0, ...List.filled(511, 42), 2];
      expect(await queue.countPrepared(text), 513);
      await expectLater(
        queue.encodePrepared(text, expectedTokenCount: 513),
        throwsRangeError,
      );
      expect(transport.runCount, 1);
      expect(transport.texts, List.filled(5, text));
    },
  );

  test(
    'one initialization, serial admission, exact mode prefixes, bounded queue',
    () async {
      final transport = ScriptedTransport()..runGate = Completer<void>();
      final queue = await E5EncodingQueue.open(transport, maxPending: 2);
      final running = transport.started.stream.first;
      final first = queue.encode('a', E5Mode.query);
      await running;
      final second = queue.encode('b', E5Mode.passage);
      await expectLater(queue.encode('c', E5Mode.query), throwsStateError);
      expect(transport.texts, ['query: a']);
      expect(queue.pending, 2);
      transport.runGate!.complete();
      expect((await first).first, 1);
      await second;
      expect(transport.texts, ['query: a', 'passage: b']);
      expect(transport.initCount, 1);
      expect(queue.pending, 0);
      await queue.dispose();
      await queue.dispose();
      expect(transport.disposalCount, 1);
      await expectLater(queue.encode('', E5Mode.query), throwsStateError);
    },
  );

  test(
    'queued cancellation skips tokenization; running cancellation drains/discards',
    () async {
      final transport = ScriptedTransport()..runGate = Completer<void>();
      final queue = await E5EncodingQueue.open(transport);
      final firstCancel = E5Cancellation();
      final queuedCancel = E5Cancellation();
      final started = transport.started.stream.first;
      final first = queue.encode('a', E5Mode.query, cancellation: firstCancel);
      final firstCheck = expectLater(first, throwsA(isA<E5Cancelled>()));
      await started;
      final second = queue.encode(
        'b',
        E5Mode.passage,
        cancellation: queuedCancel,
      );
      final secondCheck = expectLater(second, throwsA(isA<E5Cancelled>()));
      queuedCancel.cancel();
      firstCancel.cancel();
      var disposed = false;
      final disposal = queue.dispose().then((_) => disposed = true);
      await Future<void>.delayed(Duration.zero);
      expect(disposed, false);
      expect(transport.disposalCount, 0);
      expect(transport.runCount, 1);
      transport.runGate!.complete();
      await Future.wait([firstCheck, secondCheck, disposal]);
      expect(transport.texts, ['query: a']);
      expect(transport.disposalCount, 1);
    },
  );

  test('cancel after tokenization avoids native run', () async {
    final transport = ScriptedTransport()..tokenGate = Completer<void>();
    final queue = await E5EncodingQueue.open(transport);
    final cancel = E5Cancellation();
    final result = queue.encode('a', E5Mode.query, cancellation: cancel);
    final checked = expectLater(result, throwsA(isA<E5Cancelled>()));
    await Future<void>.delayed(Duration.zero);
    cancel.cancel();
    transport.tokenGate!.complete();
    await checked;
    expect(transport.runCount, 0);
    await expectLater(
      queue.encode('b', E5Mode.query, cancellation: cancel),
      throwsA(isA<E5Cancelled>()),
    );
    await queue.dispose();
  });

  test(
    'overlength and run failure do not poison queue or run truncated inputs',
    () async {
      final transport = ScriptedTransport()
        ..tokens = [0, ...List.filled(511, 42), 2];
      final queue = await E5EncodingQueue.open(transport);
      await expectLater(queue.encode('long', E5Mode.query), throwsRangeError);
      expect(transport.runCount, 0);
      transport.tokens = [0, 42, 2];
      transport.failRun = true;
      await expectLater(
        queue.encode('failure', E5Mode.query),
        throwsStateError,
      );
      expect((await queue.encode('ok', E5Mode.query)).first, 1);
      await queue.dispose();
    },
  );

  test(
    'partial initialization and bad signature dispose; preserve original error',
    () async {
      for (final failInit in [true, false]) {
        final transport = ScriptedTransport()
          ..failInit = failInit
          ..badSignature = !failInit
          ..failDispose = true;
        await expectLater(
          E5EncodingQueue.open(transport),
          failInit ? throwsStateError : throwsFormatException,
        );
        expect(transport.disposalCount, 1);
        expect(transport.runCount, 0);
      }
    },
  );

  test('disposal failure is observable and never disposes twice', () async {
    final transport = ScriptedTransport()..failDispose = true;
    final queue = await E5EncodingQueue.open(transport);
    final first = queue.dispose();
    expect(identical(first, queue.dispose()), true);
    await expectLater(first, throwsStateError);
    expect(transport.disposalCount, 1);
  });
}

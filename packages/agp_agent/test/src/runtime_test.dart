import 'dart:async';
import 'dart:convert';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import '../../example/scripted_demo.dart' as f;

void main() {
  late MemoryStore store;
  late Genkit ai;
  late RequestBudget budget;
  var id = 0;
  Future<MemoryRun> run({bool readonly = true}) =>
      MemoryRun.start(store, runId: 'run-${id++}', readOnly: readonly);
  Future<AgentOutcome> search(
    MemoryAgent<dynamic> agent, {
    MemoryRun? memoryRun,
    CancellationToken? cancel,
    int context = 32000,
    DateTime? deadline,
    Set<ModelLocality> allowed = const {ModelLocality.synthetic},
  }) async => agent.search(
    run: memoryRun ?? await run(),
    query: 'launch',
    budget: budget,
    allowedLocalities: allowed,
    cancel: cancel,
    deadline: deadline,
    maxContextCharacters: context,
  );
  setUp(() async {
    store = MemoryStore.inMemory();
    ai = Genkit(isDevEnv: false, promptDir: null);
    budget = RequestBudget(maxModelCalls: 12, maxToolCalls: 30);
    await store.ingest(f.syntheticSource());
  });
  tearDown(() async {
    await store.close();
    await ai.shutdown();
  });

  test(
    'registered Genkit model searches, reads and releases exact evidence',
    () async {
      final result = await search(f.scriptedAgent(ai));
      expect(result.succeeded, isTrue);
      expect(result.modelCalls, 3);
      expect(result.toolCalls, 2);
      expect(result.internalOperations, 6);
      expect(result.toMetadata()['tool_calls'], 2);
      expect(result.toMetadata()['internal_operations'], 6);
      expect(result.answer!.evidence.single.sourceId, 'source-1');
      expect(result.usage.first.reported!['inputTokens'], 10);
      expect(result.usage.last.reported, isNull);
      final metadata = jsonEncode(result.toMetadata());
      expect(metadata, isNot(contains('Friday')));
      expect(metadata, isNot(contains('The launch')));
    },
  );
  test('update commits a real page with host operation ID', () async {
    final result = await f
        .scriptedAgent(ai)
        .update(
          run: await run(readonly: false),
          query: 'Update launch',
          operationId: 'host-commit',
          budget: budget,
          allowedLocalities: {ModelLocality.synthetic},
        );
    expect(result.failure, isNull);
    expect(result.receipts.single.operationId, 'host-commit');
    expect(
      (await store.readPage('launch'))!.page!.blocks.single.body,
      'The launch is Friday.',
    );
  });
  test('request budget is shared across invocations', () async {
    budget = RequestBudget(maxModelCalls: 3, maxToolCalls: 30);
    final agent = f.scriptedAgent(ai);
    expect((await search(agent)).succeeded, isTrue);
    final second = await search(agent);
    expect(second.failure, 'model_budget');
    expect(second.modelCalls, 0);
  });
  test('tool budget exhausted before dispatch cannot become success', () async {
    budget = RequestBudget(maxModelCalls: 3, maxToolCalls: 1);
    final result = await search(f.scriptedAgent(ai));
    expect(result.failure, 'tool_budget');
    expect(result.answer, isNull);
    expect(result.toolCalls, 0);
    expect(result.internalOperations, 1);
  });
  test('unknown tool fails closed', () async {
    final result = await search(
      f.scriptedAgent(ai, fn: (_) => f.toolCall('erase', {}, 0)),
    );
    expect(result.failure, 'unknown_tool');
    expect(result.toolCalls, 0);
  });
  test('malformed tool input and forbidden metadata fail closed', () async {
    final result = await search(
      f.scriptedAgent(
        ai,
        fn: (_) => f.toolCall('agp_read_source', {
          'id': 'source-1',
          'revision': '1',
          'operationId': 'model-owned',
        }, 0),
      ),
    );
    expect(result.failure, 'malformed_input_or_output');
  });
  test('malformed final result fails closed', () async {
    final result = await search(
      f.scriptedAgent(
        ai,
        fn: (_) => ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(
            role: Role.model,
            content: [TextPart(text: '{bad')],
          ),
        ),
      ),
    );
    expect(result.failure, 'malformed_input_or_output');
    expect(result.answer, isNull);
  });
  test(
    'fabricated citations are rejected without tool-delivered evidence',
    () async {
      final result = await search(f.scriptedAgent(ai, fn: (_) => f.answer()));
      expect(result.failure, 'unread_evidence');
    },
  );
  test('readonly attempt never reaches commit', () async {
    final result = await search(
      f.scriptedAgent(
        ai,
        fn: (_) => f.toolCall('agp_propose_pages', f.proposal(), 0),
      ),
    );
    expect(result.failure, 'readonly_policy');
    expect(await store.readPage('launch'), isNull);
  });
  test('search requires a readonly host run', () async {
    final result = await search(
      f.scriptedAgent(ai),
      memoryRun: await run(readonly: false),
    );
    expect(result.failure, 'readonly_policy');
    expect(result.modelCalls, 0);
  });
  test('provider locality and missing tools deny before generation', () async {
    final remote = await search(
      f.scriptedAgent(ai, locality: ModelLocality.remote),
    );
    expect(remote.failure, 'provider_policy');
    expect(remote.modelCalls, 0);
    final unsupported = await search(f.scriptedAgent(ai, tools: false));
    expect(unsupported.failure, 'provider_policy');
    expect(unsupported.modelCalls, 0);
  });
  test('cancellation during model execution releases no raw answer', () async {
    final started = Completer<void>();
    final reply = Completer<ModelResponse>();
    final controller = CancellationController();
    final model = ai.defineModel(
      name: 'waiting',
      fn: (_, _) {
        started.complete();
        return reply.future;
      },
    );
    final agent = MemoryAgent(
      ai: ai,
      model: model,
      capabilities: const ModelCapabilities(
        modelName: 'waiting',
        locality: ModelLocality.synthetic,
        toolCalling: true,
        maxContextCharacters: 32000,
      ),
    );
    final future = search(agent, cancel: controller.token);
    await started.future;
    controller.cancel();
    final result = await future.timeout(const Duration(seconds: 2));
    reply.completeError(StateError('late provider failure'));
    await Future<void>.delayed(Duration.zero);
    expect(result.usage.single.reported, isNull);
    expect(result.answer, isNull);
    expect(result.failure, 'cancelled');
  });
  test('stale run detected before any model call', () async {
    final memoryRun = await run();
    await store.ingest(
      SourceInput.fromJson(
        f.syntheticSource().toJson()
          ..['event_id'] = 'event-2'
          ..['source_id'] = 'other',
      ),
    );
    final result = await search(f.scriptedAgent(ai), memoryRun: memoryRun);
    expect(result.failure, isNotNull);
    expect(result.modelCalls, 0);
  });
  test('source exclusion in final model turn blocks answer release', () async {
    final agent = f.scriptedAgent(
      ai,
      fn: (req) {
        return f.script(req);
      },
    );
    // Exclusion occurs while final generation is in flight.
    final model = ai.defineModel(
      name: 'excluding',
      fn: (req, _) async {
        final response = f.script(req);
        if (req.messages.where((m) => m.role == Role.tool).length == 2) {
          await store.excludeSource('source-1', operationId: 'exclude');
        }
        return response;
      },
    );
    final excluding = MemoryAgent(
      ai: agent.ai,
      model: model,
      capabilities: const ModelCapabilities(
        modelName: 'excluding',
        locality: ModelLocality.synthetic,
        toolCalling: true,
        maxContextCharacters: 32000,
      ),
    );
    final result = await search(excluding);
    expect(result.failure, isNotNull);
    expect(result.answer, isNull);
  });
  test('receipt survives cancellation following successful commit', () async {
    final controller = CancellationController();
    final agent = f.scriptedAgent(
      ai,
      fn: (req) {
        if (req.messages.where((m) => m.role == Role.tool).length == 4) {
          controller.cancel();
        }
        return f.script(req);
      },
    );
    final result = await agent.update(
      run: await run(readonly: false),
      query: 'Update launch',
      operationId: 'preserved',
      budget: budget,
      allowedLocalities: {ModelLocality.synthetic},
      cancel: controller.token,
    );
    expect(result.failure, 'cancelled');
    expect(result.answer, isNull);
    expect(result.receipts.single.operationId, 'preserved');
    expect((await store.readPage('launch'))!.revision, 1);
  });
  test('context and deadline limits fail before model calls', () async {
    final agent = f.scriptedAgent(ai);
    expect((await search(agent, context: 5)).failure, 'context_budget');
    final result = await search(
      agent,
      deadline: DateTime.now().subtract(const Duration(seconds: 1)),
    );
    expect(result.failure, isNotNull);
    expect(result.modelCalls, 0);
  });
  test('oversized evidence stops before the next model call', () async {
    await store.ingest(
      SourceInput(
        eventId: 'large-event',
        sourceId: 'large-source',
        revision: 1,
        kind: SourceKind.transcript,
        content: 'Fixture evidence ' * 2000,
        recordedAt: DateTime.utc(2026, 11, 10),
        ingestedAt: DateTime.utc(2026, 11, 10),
        finalized: true,
      ),
    );
    final result = await search(
      f.scriptedAgent(
        ai,
        fn: (_) => f.toolCall('agp_read_source', {'id': 'large-source'}, 0),
      ),
    );
    expect(result.failure, 'tool_result_context_budget');
    expect(result.answer, isNull);
    expect(result.peakContextCharacters, greaterThan(32000));
    expect(result.modelCalls, 1);
    expect(result.toolCalls, 1);
    expect(result.internalOperations, 1);
  });
  test('parallel operations have isolated history and host runs', () async {
    final agent = f.scriptedAgent(ai);
    final results = await Future.wait([search(agent), search(agent)]);
    expect(results.every((r) => r.succeeded && r.modelCalls == 3), isTrue);
    expect(budget.modelCalls, 6);
  });
  test('policy mutation during final generation suppresses release', () async {
    final model = ai.defineModel(
      name: 'policy-changing',
      fn: (req, _) async {
        final response = f.script(req);
        if (req.messages.where((m) => m.role == Role.tool).length == 2) {
          await store.setPolicyVersion(1, 2);
        }
        return response;
      },
    );
    final agent = MemoryAgent(
      ai: ai,
      model: model,
      capabilities: const ModelCapabilities(
        modelName: 'policy-changing',
        locality: ModelLocality.synthetic,
        toolCalling: true,
        maxContextCharacters: 32000,
      ),
    );
    final result = await search(agent);
    expect(result.answer, isNull);
    expect(result.failure, 'policy_denied');
  });
  test('receipt survives malformed output after durable commit', () async {
    final agent = f.scriptedAgent(
      ai,
      fn: (req) {
        if (req.messages.where((m) => m.role == Role.tool).length == 4) {
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [TextPart(text: 'invalid JSON')],
            ),
          );
        }
        return f.script(req);
      },
    );
    final result = await agent.update(
      run: await run(readonly: false),
      query: 'Update launch',
      operationId: 'durable-before-error',
      budget: budget,
      allowedLocalities: {ModelLocality.synthetic},
    );
    expect(result.failure, 'malformed_input_or_output');
    expect(result.receipts.single.operationId, 'durable-before-error');
    expect((await store.readPage('launch'))!.revision, 1);
  });
  test(
    'model cannot inject host commit metadata through a writable proposal',
    () async {
      final proposal = f.proposal()..['operation_id'] = 'forged';
      final agent = f.scriptedAgent(
        ai,
        fn: (_) => f.toolCall('agp_propose_pages', proposal, 0),
      );
      final result = await agent.update(
        run: await run(readonly: false),
        query: 'Update launch',
        operationId: 'trusted',
        budget: budget,
        allowedLocalities: {ModelLocality.synthetic},
      );
      expect(result.failure, 'malformed_input_or_output');
      expect(result.receipts, isEmpty);
      expect(await store.readPage('launch'), isNull);
    },
  );
  test('unknown finish protocol cannot release even valid JSON', () async {
    final result = await search(
      f.scriptedAgent(
        ai,
        fn: (_) => ModelResponse(
          finishReason: FinishReason.length,
          message: f.answer().message,
        ),
      ),
    );
    expect(result.failure, 'model_protocol');
    expect(result.answer, isNull);
  });
  test('repeated tool correlation ID is rejected', () async {
    final result = await search(
      f.scriptedAgent(
        ai,
        fn: (_) => f.toolCall('agp_read_source', {'id': 'source-1'}, 0),
      ),
    );
    expect(result.failure, 'tool_protocol');
    expect(result.modelCalls, 2);
  });
  test('model may not cite a different revision of a read source', () async {
    final result = await search(
      f.scriptedAgent(
        ai,
        fn: (req) {
          if (req.messages.where((m) => m.role == Role.tool).length == 2) {
            return f.answer(
              refs: [
                {'id': 'source-1', 'revision': 2},
              ],
            );
          }
          return f.script(req);
        },
      ),
    );
    expect(result.failure, 'unread_evidence');
    expect(result.answer, isNull);
  });
  test('deadline expiring during generation gates late model text', () async {
    final started = Completer<void>();
    final reply = Completer<ModelResponse>();
    final controller = CancellationController();
    final model = ai.defineModel(
      name: 'deadline',
      fn: (_, context) async {
        started.complete();
        await context.cancel!.whenCancelled;
        return reply.future;
      },
    );
    final agent = MemoryAgent(
      ai: ai,
      model: model,
      capabilities: const ModelCapabilities(
        modelName: 'deadline',
        locality: ModelLocality.synthetic,
        toolCalling: true,
        maxContextCharacters: 32000,
      ),
    );
    final future = search(
      agent,
      cancel: controller.token,
      deadline: DateTime.now().add(const Duration(seconds: 1)),
    );
    await started.future;
    final result = await future.timeout(const Duration(seconds: 3));
    reply.complete(f.answer());
    expect(result.failure, 'deadline');
    expect(result.answer, isNull);
  });

  for (final historical in [false, true]) {
    test(
      'older citations require explicit historical flag: $historical',
      () async {
        await store.ingest(
          SourceInput.fromJson(
            f.syntheticSource().toJson()
              ..['event_id'] = 'correction'
              ..['reason'] = 'Correct the deadline'
              ..['revision'] = 2
              ..['content'] = 'The launch is Monday.',
          ),
        );
        final agent = f.scriptedAgent(
          ai,
          fn: (req) {
            if (req.messages.where((m) => m.role == Role.tool).isEmpty) {
              return f.toolCall('agp_read_source', {
                'id': 'source-1',
                'revision': 1,
              }, 0);
            }
            return f.answer(
              refs: [
                {
                  'id': 'source-1',
                  'revision': 1,
                  if (historical) 'historical': true,
                },
              ],
            );
          },
        );
        final result = await search(agent);
        expect(
          result.failure,
          historical ? isNull : 'historical_evidence_required',
        );
        expect(
          result.answer?.evidence.single.historical,
          historical ? isTrue : isNull,
        );
      },
    );
  }
  for (final readOriginal in [false, true]) {
    test(
      'notebook discovery requires original evidence read: $readOriginal',
      () async {
        final writer = f.scriptedAgent(ai);
        final written = await writer.update(
          run: await run(readonly: false),
          query: 'Update launch',
          operationId: 'notebook-seed',
          budget: budget,
          allowedLocalities: {ModelLocality.synthetic},
        );
        expect(written.succeeded, isTrue);
        budget = RequestBudget(maxModelCalls: 6, maxToolCalls: 20);
        final reader = f.scriptedAgent(
          ai,
          fn: (req) {
            final outputs = req.messages
                .where((m) => m.role == Role.tool)
                .toList();
            if (outputs.isEmpty) {
              return f.toolCall('agp_find_pages', {'query': 'Launch'}, 0);
            }
            final pages =
                outputs.first.content.single.toolResponse!.output as List;
            expect(pages, hasLength(1));
            expect((pages.single as Map)['page_id'], 'launch');
            if (readOriginal && outputs.length == 1) {
              return f.toolCall('agp_read_source', {
                'id': 'source-1',
                'revision': 1,
              }, 1);
            }
            return f.answer();
          },
        );
        final result = await search(reader);
        expect(result.failure, readOriginal ? isNull : 'unread_evidence');
      },
    );
  }

  ModelResponse batch(List<ModelResponse> calls) => ModelResponse(
    finishReason: FinishReason.stop,
    message: Message(
      role: Role.model,
      content: calls.expand((r) => r.message!.content).toList(),
    ),
  );
  for (final previousEvidence in [false, true]) {
    test(
      'same-turn reads cannot authorize proposal: $previousEvidence',
      () async {
        final agent = f.scriptedAgent(
          ai,
          fn: (req) {
            final first = req.messages
                .where((m) => m.role == Role.tool)
                .isEmpty;
            if (previousEvidence && first) {
              return f.toolCall('agp_read_source', {'id': 'source-1'}, 0);
            }
            return batch([
              if (!previousEvidence)
                f.toolCall('agp_read_source', {'id': 'source-1'}, 0),
              f.toolCall('agp_read_page', {'id': 'launch'}, 1),
              f.toolCall('agp_propose_pages', f.proposal(), 2),
            ]);
          },
        );
        final result = await agent.update(
          run: await run(readonly: false),
          query: 'Update launch',
          operationId: 'blind-proposal',
          budget: budget,
          allowedLocalities: {ModelLocality.synthetic},
        );
        expect(
          result.failure,
          previousEvidence ? 'unread_page' : 'unread_evidence',
        );
        expect(result.receipts, isEmpty);
        expect(await store.readPage('launch'), isNull);
      },
    );
  }
  for (final invalid in [
    'unknown_tool',
    'tool_protocol',
    'malformed_input_or_output',
  ]) {
    test('entire tool batch validated before commit: $invalid', () async {
      final agent = f.scriptedAgent(
        ai,
        fn: (req) {
          final turn = req.messages.where((m) => m.role == Role.tool).length;
          if (turn != 3) return f.script(req);
          return batch([
            f.toolCall('agp_propose_pages', f.proposal(), 3),
            switch (invalid) {
              'unknown_tool' => f.toolCall('erase', {}, 4),
              'tool_protocol' => f.toolCall('agp_read_source', {
                'id': 'source-1',
              }, 3),
              _ => f.toolCall('agp_read_source', {
                'id': 'source-1',
                'revision': 'invalid',
              }, 4),
            },
          ]);
        },
      );
      final result = await agent.update(
        run: await run(readonly: false),
        query: 'Update launch',
        operationId: 'invalid-batch',
        budget: budget,
        allowedLocalities: {ModelLocality.synthetic},
      );
      expect(result.failure, invalid);
      expect(result.receipts, isEmpty);
      expect(await store.readPage('launch'), isNull);
    });
  }
  test('valid batched reads authorize proposal on the next turn', () async {
    final agent = f.scriptedAgent(
      ai,
      fn: (req) {
        final outputs = req.messages.where((m) => m.role == Role.tool).toList();
        if (outputs.isEmpty) {
          return batch([
            f.toolCall('agp_read_source', {'id': 'source-1'}, 0),
            f.toolCall('agp_read_page', {'id': 'launch'}, 1),
          ]);
        }
        if (outputs.length == 1) {
          expect(outputs.single.content, hasLength(2));
          return f.toolCall('agp_propose_pages', f.proposal(), 2);
        }
        return f.answer();
      },
    );
    final result = await agent.update(
      run: await run(readonly: false),
      query: 'Update launch',
      operationId: 'valid-batch',
      budget: budget,
      allowedLocalities: {ModelLocality.synthetic},
    );
    expect(result.failure, isNull);
    expect(result.receipts.single.operationId, 'valid-batch');
    expect((await store.readPage('launch'))!.revision, 1);
  });
}

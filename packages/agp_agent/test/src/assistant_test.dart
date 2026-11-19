import 'dart:async';
import 'dart:convert';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';
import '../../example/scripted_demo.dart' as f;
import '../../example/delegation_demo.dart' as d;

void main() {
  late Genkit ai;
  late MemoryStore store;
  late RequestBudget budget;
  late MemoryAgent<dynamic> memory;
  var identity = 0;
  setUp(() async {
    ai = Genkit(isDevEnv: false, promptDir: null);
    store = MemoryStore.inMemory();
    await store.ingest(f.syntheticSource());
    memory = f.scriptedAgent(ai);
    budget = RequestBudget(maxModelCalls: 30, maxToolCalls: 150);
  });
  tearDown(() async {
    await store.close();
    await ai.shutdown();
  });
  Future<AssistantOutcome> run(
    AssistantAgent<dynamic, dynamic> agent, {
    bool update = false,
    CancellationToken? cancel,
    DateTime? deadline,
    int context = 32000,
    int childCap = 8000,
    Set<ModelLocality> allowed = const {ModelLocality.synthetic},
  }) => agent.run(
    query: 'launch',
    store: store,
    allowUpdates: update,
    identities: (_) => DelegationIds(
      runId: 'child-${identity++}',
      operationId: 'operation-$identity',
    ),
    budget: budget,
    allowedLocalities: allowed,
    cancel: cancel,
    deadline: deadline,
    maxContextCharacters: context,
    maxChildResultCharacters: childCap,
  );
  AssistantAgent<dynamic, dynamic> mainAgent(
    FutureOr<ModelResponse> Function(ModelRequest) script,
  ) => d.assistant(ai, memory, script: (req) async => script(req));
  int turn(ModelRequest req) =>
      req.messages.where((m) => m.role == Role.tool).length;
  ModelResponse call(int n, {bool update = false}) => f.toolCall(
    update ? 'memory_update' : 'memory_search',
    {'query': update ? 'Update launch' : 'launch'},
    n,
  );
  ModelResponse batch(List<ModelResponse> responses) => ModelResponse(
    finishReason: FinishReason.stop,
    message: Message(
      role: Role.model,
      content: responses.expand((r) => r.message!.content).toList(),
    ),
  );

  test(
    'concurrent invocations share limits but retain their own counts',
    () async {
      final bothStarted = Completer<void>();
      var started = 0;
      final agent = mainAgent((_) async {
        if (++started == 2) bothStarted.complete();
        await bothStarted.future;
        return f.answer(refs: []);
      });
      final results = await Future.wait([run(agent), run(agent)]);
      expect(budget.modelCalls, 2);
      expect(results.every((r) => r.succeeded), isTrue);
      expect(results.map((r) => r.modelCalls), [1, 1]);
      expect(results.map((r) => r.toolCalls), [0, 0]);
      expect(budget.toolCalls, 0);
      expect(results.map((r) => r.internalOperations), [4, 4]);
      expect(budget.internalOperations, 8);
      expect(results.map((r) => r.usage.single.turn), [1, 1]);
    },
  );

  test(
    'repeated real children combine bounded results without child trace',
    () async {
      final agent = mainAgent((req) {
        if (turn(req) < 2) return call(turn(req));
        final results = req.messages.where((m) => m.role == Role.tool).toList();
        expect(results, hasLength(2));
        for (final result in results) {
          final wire = jsonEncode(result.toJson());
          expect(wire, contains('The launch is Friday.'));
          expect(wire, isNot(contains('agp_read_source')));
          expect(wire, isNot(contains('recorded_at')));
        }
        return f.answer();
      });
      final result = await run(agent);
      expect(result.failure, isNull);
      expect(result.modelCalls, 9);
      expect(budget.modelCalls, 9);
      expect(result.toolCalls, 6);
      expect(budget.toolCalls, 6);
      expect(result.internalOperations, 30);
      expect(budget.internalOperations, 30);
      expect(result.answer!.evidence.single.sourceId, 'source-1');
      expect(jsonEncode(result.toMetadata()), isNot(contains('Friday')));
    },
  );
  test(
    'normal mixed search hands only selected originals to the writer',
    () async {
      const original = 'The launch is Friday. The shipment was collected.';
      const notebookOnly = 'Unsupported release timing claim.';
      await store.ingest(
        SourceInput(
          eventId: 'dispatch-event',
          sourceId: 'dispatch',
          revision: 1,
          kind: SourceKind.userMessage,
          content: original,
          recordedAt: DateTime.utc(2026),
          ingestedAt: DateTime.utc(2026),
          finalized: true,
        ),
      );
      final notebook = await MemoryRun.start(
        store,
        runId: 'make-dispatch-note',
      );
      await notebook.readSource('dispatch');
      await notebook.readPage('dispatch-note');
      final evidence = SourceRef(
        sourceId: 'dispatch',
        revision: 1,
        startUtf16: 0,
        endUtf16: original.length,
      );
      await notebook.commit(
        operationId: 'record-note',
        pages: [
          PageDraft(
            id: 'dispatch-note',
            title: 'Release status',
            reason: 'Track dispatch',
            blocks: [
              MemoryBlock(
                id: 'release-timing',
                heading: 'Release timing',
                body: notebookOnly,
                evidence: [evidence],
              ),
            ],
          ),
        ],
      );
      await notebook.finish();
      final model = ai.defineModel(
        name: 'mixed-child',
        fn: (req, _) async {
          if (turn(req) == 0) {
            return f.toolCall('agp_search_passages', {
              'query': 'release timing',
            }, 0);
          }
          final result =
              req.messages.last.content.single.toolResponse!.output as Map;
          final hit = (result['hits'] as List).single as Map;
          expect(hit['discovery'], 'notebook_citation');
          expect(hit['text'], original);
          expect(hit['source'], evidence.toJson());
          expect(jsonEncode(result), isNot(contains(notebookOnly)));
          return f.answer(
            refs: [Map<String, Object>.from(hit['source'] as Map)],
          );
        },
      );
      memory = MemoryAgent(
        ai: ai,
        model: model,
        capabilities: ModelCapabilities(
          modelName: model.name,
          locality: ModelLocality.synthetic,
          toolCalling: true,
          maxContextCharacters: 32000,
        ),
        boundedPassages: true,
      );
      final agent = mainAgent((req) {
        if (turn(req) == 0) return call(0);
        final result =
            req.messages.last.content.single.toolResponse!.output as Map;
        final excerpt = (result['excerpts'] as List).single as Map;
        expect(excerpt['text'], original);
        expect(excerpt['source'], evidence.toJson());
        expect(jsonEncode(result), isNot(contains(notebookOnly)));
        expect(jsonEncode(result), isNot(contains('notebook_citation')));
        return f.answer(
          refs: [Map<String, Object>.from(excerpt['source'] as Map)],
        );
      });
      final result = await run(agent);
      expect(result.failure, isNull);
      expect(result.toolCalls, 2);
      expect(result.answer!.excerpts.single.text, original);
    },
  );

  test('parent may only cite spans delivered in the child answer', () async {
    final model = ai.defineModel(
      name: 'bounded-child',
      fn: (req, _) async => turn(req) == 0
          ? f.toolCall('agp_search_passages', {'query': 'launch'}, 0)
          : f.answer(),
    );
    memory = MemoryAgent(
      ai: ai,
      model: model,
      capabilities: ModelCapabilities(
        modelName: model.name,
        locality: ModelLocality.synthetic,
        toolCalling: true,
        maxContextCharacters: 32000,
      ),
      boundedPassages: true,
    );
    final agent = mainAgent((req) {
      if (turn(req) == 0) return call(0);
      final result =
          req.messages.last.content.single.toolResponse!.output as Map;
      final excerpt = (result['excerpts'] as List).single as Map;
      expect(excerpt['text'], f.syntheticSource().content);
      final ref = Map<String, Object>.from(excerpt['source'] as Map);
      ref['end_utf16'] = (ref['end_utf16'] as int) - 1;
      return f.answer(refs: [ref]);
    });
    final result = await run(agent);
    expect(result.failure, 'unread_evidence');
    expect(result.answer, isNull);
  });

  test(
    'conversation without evidence succeeds, invented evidence cannot leak between invocations',
    () async {
      final valid = await run(d.assistant(ai, memory));
      expect(valid.succeeded, isTrue);
      final forged = await run(mainAgent((_) => f.answer()));
      expect(forged.failure, 'unread_evidence');
      final chat = await run(mainAgent((_) => f.answer(refs: [])));
      expect(chat.succeeded, isTrue);
      expect(chat.answer!.evidence, isEmpty);
    },
  );
  test('unauthorized later update prevents every child in batch', () async {
    final result = await run(
      mainAgent((_) => batch([call(0), call(1, update: true)])),
    );
    expect(result.failure, 'update_permission');
    expect(result.modelCalls, 1);
    expect(await store.readPage('launch'), isNull);
  });
  for (final bad in ['malformed', 'duplicate', 'unknown']) {
    test('later $bad request prevents writable child', () async {
      final result = await run(
        mainAgent(
          (_) => batch([
            call(0, update: true),
            bad == 'malformed'
                ? f.toolCall('memory_search', {'query': 4}, 1)
                : bad == 'duplicate'
                ? call(0)
                : f.toolCall('erase', {}, 1),
          ]),
        ),
        update: true,
      );
      expect(
        result.failure,
        bad == 'malformed'
            ? 'malformed_input_or_output'
            : bad == 'duplicate'
            ? 'tool_protocol'
            : 'unknown_tool',
      );
      expect(result.modelCalls, 1);
      expect(result.receipts, isEmpty);
      expect(await store.readPage('launch'), isNull);
    });
  }
  test('shared model exhaustion in child is failure', () async {
    budget = RequestBudget(maxModelCalls: 2, maxToolCalls: 100);
    final result = await run(mainAgent((_) => call(0)));
    expect(result.failure, 'child_model_budget');
    expect(result.modelCalls, 2);
    expect(result.answer, isNull);
  });
  test('shared host fence exhaustion prevents dispatch', () async {
    budget = RequestBudget(maxModelCalls: 20, maxToolCalls: 1);
    final result = await run(mainAgent((_) => call(0)));
    expect(result.failure, 'tool_budget');
    expect(result.modelCalls, 0);
  });
  test(
    'own update preserves receipt and never redispatches old main context',
    () async {
      final result = await run(
        mainAgent((req) => call(turn(req), update: true)),
        update: true,
      );
      expect(result.failure, 'stale_context_retry');
      expect(result.receipts, hasLength(1));
      expect(result.modelCalls, 6); // main + five child turns
      expect((await store.readPage('launch'))!.revision, 1);
    },
  );
  for (final mutation in ['exclude', 'policy', 'delete']) {
    test('$mutation in final main turn suppresses release', () async {
      final agent = mainAgent((req) async {
        if (turn(req) == 0) return call(0);
        if (mutation == 'exclude') {
          await store.excludeSource('source-1', operationId: 'exclude');
        } else if (mutation == 'delete') {
          await store.deleteSource('source-1', operationId: 'delete');
        } else {
          await store.setPolicyVersion(1, 2);
        }
        return f.answer();
      });
      final result = await run(agent);
      expect(result.failure, 'stale_context_retry');
      expect(result.answer, isNull);
    });
  }
  test(
    'mutation after first child prevents second child or main dispatch',
    () async {
      var finals = 0;
      final model = ai.defineModel(
        name: 'mutator',
        fn: (req, _) async {
          final response = f.script(req);
          if (turn(req) == 2 && ++finals == 1) {
            await store.excludeSource('source-1', operationId: 'excluded');
          }
          return response;
        },
      );
      memory = MemoryAgent(
        ai: ai,
        model: model,
        capabilities: ModelCapabilities(
          modelName: model.name,
          locality: ModelLocality.synthetic,
          toolCalling: true,
          maxContextCharacters: 32000,
        ),
      );
      final result = await run(mainAgent((_) => batch([call(0), call(1)])));
      expect(result.failure, startsWith('child_'));
      expect(result.modelCalls, 4);
    },
  );
  test(
    'successful child prose is never redispatched after host exclusion',
    () async {
      memory = MutatingMemory(
        memory,
        () => store.excludeSource('source-1', operationId: 'after-child'),
      );
      var mainTurns = 0;
      final result = await run(
        mainAgent((_) {
          mainTurns++;
          return call(0);
        }),
      );
      expect(result.failure, 'stale_context_retry');
      expect(mainTurns, 1);
      expect(result.answer, isNull);
    },
  );
  test(
    'own commit after prior search invalidates earlier delivered prose',
    () async {
      final result = await run(
        mainAgent((req) => call(turn(req), update: turn(req) > 0)),
        update: true,
      );
      expect(result.failure, 'stale_context_retry');
      expect(result.receipts, hasLength(1));
      expect(result.modelCalls, 10);
      expect((await store.readPage('launch'))!.revision, 1);
    },
  );
  test('main cancellation returns when provider ignores token', () async {
    final entered = Completer<void>(), reply = Completer<ModelResponse>();
    final controller = CancellationController();
    final agent = mainAgent((_) {
      entered.complete();
      return reply.future;
    });
    final future = run(agent, cancel: controller.token);
    await entered.future;
    controller.cancel();
    final result = await future.timeout(const Duration(seconds: 2));
    reply.completeError(StateError('late provider failure'));
    expect(result.failure, 'cancelled');
    expect(result.answer, isNull);
  });
  test('child cancellation after commit retains receipt at parent', () async {
    final controller = CancellationController();
    memory = f.scriptedAgent(
      ai,
      fn: (req) {
        if (turn(req) == 4) controller.cancel();
        return f.script(req);
      },
    );
    final result = await run(
      mainAgent((_) => call(0, update: true)),
      update: true,
      cancel: controller.token,
    );
    expect(result.failure, 'cancelled');
    expect(result.receipts, hasLength(1));
    expect((await store.readPage('launch'))!.revision, 1);
  });
  test('main policy, context and deadline gate before model', () async {
    final agent = mainAgent((_) => f.answer(refs: []));
    expect((await run(agent, allowed: {})).failure, 'provider_policy');
    expect((await run(agent, context: 10)).failure, 'context_budget');
    expect(
      (await run(
        agent,
        deadline: DateTime.now().subtract(const Duration(seconds: 1)),
      )).failure,
      'deadline',
    );
    expect(budget.modelCalls, 0);
  });
  test('oversized child result fails without truncation', () async {
    final result = await run(mainAgent((_) => call(0)), childCap: 10);
    expect(result.failure, 'child_result_budget');
    expect(result.answer, isNull);
  });
  test('unsupported finish protocol and repeated correlation fail', () async {
    final invalid = await run(
      mainAgent(
        (_) => ModelResponse(
          finishReason: FinishReason.length,
          message: f.answer().message,
        ),
      ),
    );
    expect(invalid.failure, 'model_protocol');
    final duplicate = await run(mainAgent((_) => call(0)));
    expect(duplicate.failure, 'tool_protocol');
  });
  for (final historical in [false, true]) {
    test(
      'main requires exact historical flag delivered by child: $historical',
      () async {
        await store.ingest(
          SourceInput.fromJson(
            f.syntheticSource().toJson()
              ..['event_id'] = 'correction'
              ..['revision'] = 2
              ..['reason'] = 'Correction'
              ..['content'] = 'The launch is Monday.',
          ),
        );
        memory = f.scriptedAgent(
          ai,
          fn: (req) => turn(req) == 0
              ? f.toolCall('agp_read_source', {
                  'id': 'source-1',
                  'revision': 1,
                }, 0)
              : f.answer(
                  refs: [
                    {'id': 'source-1', 'revision': 1, 'historical': true},
                  ],
                ),
        );
        final result = await run(
          mainAgent(
            (req) => turn(req) == 0
                ? call(0)
                : f.answer(
                    refs: [
                      {
                        'id': 'source-1',
                        'revision': 1,
                        if (historical) 'historical': true,
                      },
                    ],
                  ),
          ),
        );
        expect(result.failure, historical ? isNull : 'unread_evidence');
      },
    );
  }
}

// Keeps the real registered child loop, adding a deterministic host mutation
// after successful finish and before the parent can admit the result.
class MutatingMemory extends MemoryAgent<dynamic> {
  MutatingMemory(MemoryAgent<dynamic> original, this.after)
    : super(
        ai: original.ai,
        model: original.model,
        capabilities: original.capabilities,
      );
  final Future<void> Function() after;
  @override
  Future<AgentOutcome> search({
    required MemoryRun run,
    required String query,
    required RequestBudget budget,
    required Set<ModelLocality> allowedLocalities,
    CancellationToken? cancel,
    DateTime? deadline,
    int maxContextCharacters = 32000,
  }) async {
    final result = await super.search(
      run: run,
      query: query,
      budget: budget,
      allowedLocalities: allowedLocalities,
      cancel: cancel,
      deadline: deadline,
      maxContextCharacters: maxContextCharacters,
    );
    if (!result.succeeded) throw StateError('Expected successful real child');
    await after();
    return result;
  }
}

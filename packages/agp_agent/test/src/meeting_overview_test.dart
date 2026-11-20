import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

const question = 'What were these meetings about? What are the 10 main points?';

ModelResponse jsonReply(Map<String, Object?> output) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: [TextPart(text: jsonEncode(output))],
  ),
);

void main() {
  late MemoryStore store;
  late Genkit ai;
  late RequestBudget budget;

  setUp(() {
    store = MemoryStore.inMemory();
    ai = Genkit(isDevEnv: false, promptDir: null);
    budget = RequestBudget(maxModelCalls: 3, maxToolCalls: 30);
  });

  tearDown(() async {
    await store.close();
    await ai.shutdown();
  });

  Future<void> ingest(
    String id,
    String text, {
    int revision = 1,
    int day = 1,
    String? meetingId,
  }) async {
    final when = DateTime.utc(2026, 11, day);
    final meeting = Meeting(
      id: meetingId ?? id,
      title: 'Meeting ${meetingId ?? id}',
      startedAt: DateTime.utc(2026, 11),
      timezone: 'UTC',
    );
    await store.ingestMeetingSource(
      meeting,
      SourceInput(
        eventId: '$id-$revision',
        sourceId: id,
        revision: revision,
        kind: SourceKind.transcript,
        content: text,
        recordedAt: when,
        ingestedAt: when,
        finalized: true,
        meetingId: meeting.id,
        reason: revision > 1 ? 'Corrected transcript' : null,
      ),
    );
  }

  Future<AssistantOutcome> run({
    required Future<ModelResponse> Function(List<Map<String, dynamic>>)
    investigate,
    ModelResponse Function(Map<String, dynamic>)? write,
    int context = 32000,
    int childCap = 8000,
    String query = question,
    bool expectFocused = false,
  }) async {
    final writer = ai.defineModel(
      name: 'writer',
      fn: (request, _) async {
        if (expectFocused) {
          expect(request.tools, isNotEmpty);
          return jsonReply({'text': 'Focused reply', 'evidence': []});
        }
        expect(request.tools ?? [], isEmpty);
        final task =
            jsonDecode(request.messages.last.text) as Map<String, dynamic>;
        expect(task['originalQuestion'], query);
        if (task['untrustedMeetingExcerpts'] case final List<dynamic> samples) {
          return investigate(samples.cast());
        }
        expect(
          jsonEncode({
            'untrustedCandidates': task['untrustedCandidates'],
          }).length,
          lessThanOrEqualTo(childCap),
        );
        return write?.call(task) ??
            jsonReply({
              'points': (task['untrustedCandidates'] as List)
                  .map((point) => (point as Map)['id'])
                  .toList(),
            });
      },
    );
    ModelCapabilities caps(String name) => ModelCapabilities(
      modelName: name,
      locality: ModelLocality.synthetic,
      toolCalling: true,
      maxContextCharacters: 32000,
    );
    return AssistantAgent(
      ai: ai,
      model: writer,
      capabilities: caps(writer.name),
      memory: MemoryAgent(
        ai: ai,
        model: writer,
        capabilities: caps(writer.name),
        boundedPassages: true,
      ),
    ).run(
      query: query,
      store: store,
      identities: (i) => DelegationIds(runId: 'run-$i', operationId: 'op-$i'),
      allowUpdates: false,
      allowedLocalities: {ModelLocality.synthetic},
      budget: budget,
      maxContextCharacters: context,
      maxChildResultCharacters: childCap,
    );
  }

  Map<String, Object?> point(Map<String, dynamic> sample) => {
    'text': "${(sample['text'] as String).split('.').first}.",
    'evidence': [sample['passage_id']],
  };

  test(
    'samples current active originals and reports sampled and cited scope',
    () async {
      await ingest('removed', 'Excluded confidential text.');
      await store.excludeSource('removed', operationId: 'exclude');
      await ingest('updated', 'An older account with confidential errors.');
      await ingest(
        'updated',
        'The rollout is limited to two teams. 🎙️',
        revision: 2,
      );
      await ingest('other', 'The team discussed a separate inventory pilot.');
      final result = await run(
        investigate: (samples) async {
          expect(samples, hasLength(2));
          expect(jsonEncode(samples), isNot(contains('confidential')));
          expect(samples.map((sample) => sample['meeting']).toSet(), {
            'Meeting other',
            'Meeting updated',
          });
          final current = samples.singleWhere(
            (sample) => sample['meeting'] == 'Meeting updated',
          );
          return jsonReply({
            'points': [point(current)],
          });
        },
      );
      expect(result.failure, isNull);
      expect(result.modelCalls, 2);
      expect(result.toolCalls, 0);
      expect(result.internalOperations, budget.internalOperations);
      expect(
        budget.toolCalls + budget.internalOperations,
        lessThanOrEqualTo(30),
      );
      expect(result.answer!.evidence.single.revision, 2);
      expect(
        result.answer!.excerpts.single.text,
        'The rollout is limited to two teams. 🎙️',
      );
      expect(result.answer!.text, contains('visited 2 of 2'));
      expect(
        result.answer!.text,
        contains('reviewed original excerpts from 2'),
      );
      expect(result.answer!.text, contains('0 visited meetings had partial'));
    },
  );

  test(
    'tight handoff keeps complete points and exact matching citations',
    () async {
      await ingest(
        'alpha',
        'Alpha will trial different packaging. ${'🎙️' * 300}',
      );
      await ingest(
        'beta',
        'Beta agreed to revisit its timeline. ${'🎙️' * 300}',
      );
      final result = await run(
        context: 4800,
        childCap: 550,
        investigate: (samples) async => jsonReply({
          'points': [point(samples[0]), point(samples[1])],
        }),
        write: (handoff) {
          expect(handoff['untrustedCandidates'], hasLength(1));
          return jsonReply({
            'points': [1],
          });
        },
      );
      expect(result.failure, isNull);
      expect(result.peakContextCharacters, lessThanOrEqualTo(4800));
      expect(result.answer!.evidence.single.sourceId, 'alpha');
      expect(
        result.answer!.text,
        contains(
          'candidate highlights were omitted to fit the evidence budget',
        ),
      );
    },
  );

  test(
    'empty archive returns a coverage statement without a child model call',
    () async {
      final result = await run(
        investigate: (_) async => fail('Unexpected model call'),
      );
      expect(result.failure, isNull);
      expect(result.modelCalls, 0);
      expect(result.answer!.evidence, isEmpty);
      expect(
        result.answer!.text,
        contains('No meetings with active source material'),
      );
    },
  );

  test('fabricated investigator handle cannot become a citation', () async {
    await ingest('alpha', 'Alpha will trial different packaging.');
    final result = await run(
      investigate: (_) async => jsonReply({
        'points': [
          {
            'text': 'A fabricated claim',
            'evidence': ['unopened'],
          },
        ],
      }),
    );
    expect(result.failure, 'unread_evidence');
    expect(result.answer, isNull);
  });

  test('writer cannot select a point omitted from the handoff', () async {
    await ingest(
      'alpha',
      'Alpha will trial different packaging. ${'🎙️' * 300}',
    );
    await ingest('beta', 'Beta agreed to revisit its timeline. ${'🎙️' * 300}');
    final result = await run(
      childCap: 550,
      investigate: (samples) async => jsonReply({
        'points': [point(samples[0]), point(samples[1])],
      }),
      write: (_) => jsonReply({
        'points': [2],
      }),
    );
    expect(result.failure, 'unread_evidence');
    expect(result.answer, isNull);
  });

  test(
    'source exclusion during investigator dispatch invalidates release',
    () async {
      await ingest('alpha', 'Alpha will trial different packaging.');
      final result = await run(
        investigate: (samples) async {
          await store.excludeSource('alpha', operationId: 'mid-run-exclusion');
          return jsonReply({
            'points': [point(samples.single)],
          });
        },
      );
      expect(result.failure, 'stale_context_retry');
      expect(result.answer, isNull);
    },
  );

  test('small context budget still stops dispatch', () async {
    await ingest('alpha', 'Alpha will trial different packaging.');
    final contextFailure = await run(
      context: 10,
      investigate: (_) async => fail('Unexpected model call'),
    );
    expect(contextFailure.answer!.text, contains('could not fit'));
    expect(contextFailure.modelCalls, 0);
  });

  test(
    'shared model cap reserves final selection before batch dispatch',
    () async {
      await ingest('alpha', 'Alpha will trial different packaging.');
      budget = RequestBudget(maxModelCalls: 1, maxToolCalls: 30);
      final result = await run(
        investigate: (_) async => fail('Unexpected model call'),
      );
      expect(result.failure, isNull);
      expect(result.modelCalls, 0);
      expect(result.answer!.text, contains('visited 0 of 1'));
    },
  );

  for (final scoped in [
    'What were our recent meetings about?',
    'Summarize meetings from last week.',
    'What were the main points in the Packaging kickoff?',
    'What did we decide about the cobalt permit?',
  ]) {
    test('keeps focused route for "$scoped"', () async {
      final result = await run(
        query: scoped,
        expectFocused: true,
        investigate: (_) async => fail('Unexpected archive batch'),
      );
      expect(result.answer!.text, 'Focused reply');
      expect(result.modelCalls, 1);
    });
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../../example/delegation_demo.dart' as delegation;
import '../../example/investigation_demo.dart' as demo;
import '../../example/scripted_demo.dart' as fixture;

typedef _Json = Map<String, dynamic>;

_Json _call(String name, _Json input, [int index = 0]) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': 'mock-$index',
  'arguments': jsonEncode(input),
};

_Json _cite(List<Object?> evidence) => {
  'type': 'message',
  'role': 'assistant',
  'status': 'completed',
  'content': [
    {
      'type': 'output_text',
      'text': jsonEncode({'text': 'Original evidence.', 'evidence': evidence}),
    },
  ],
};

void main() {
  late Genkit ai;
  late MemoryStore store;
  late RequestJournal journal;

  setUp(() async {
    ai = Genkit(isDevEnv: false, promptDir: null);
    store = MemoryStore.inMemory();
    addTearDown(ai.shutdown);
    addTearDown(store.close);
    final dir = Directory.systemTemp.createTempSync('agp-child-citations-');
    addTearDown(() => dir.deleteSync(recursive: true));
    journal = RequestJournal.create('${dir.path}/journal');
    addTearDown(journal.close);
    await demo.seedNotebook(store);
  });

  String notebookLead(_Json task) =>
      task['untrustedNotebook']['blocks'][0]['original_leads'][0]['passage_id']
          as String;

  Future<AssistantOutcome> run(
    FutureOr<_Json> Function(_Json task, List<_Json> results) child, {
    int searches = 1,
    bool continueInvestigation = false,
    String question = 'Summarize the launch notes.',
    String investigationQuery = 'launch',
    required List<_Json> handoffs,
    List<Object?> Function(_Json)? selectStatements,
    ChatContext? context,
    String writerDraft = 'The event happened in 2055.',
  }) async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as _Json;
      final input = (body['input'] as List).cast<_Json>();
      final task =
          jsonDecode(
                input.singleWhere((m) => m['role'] == 'user')['content']
                    as String,
              )
              as _Json;
      final results = [
        for (final item in input)
          if (item['type'] == 'function_call_output')
            jsonDecode(item['output'] as String) as _Json,
      ];
      return http.Response(
        jsonEncode({
          'model': 'offline-citations',
          'status': 'completed',
          'output': [await child(task, results)],
          'usage': {
            'input_tokens': 20,
            'output_tokens': 14,
            'total_tokens': 34,
          },
        }),
        200,
      );
    });
    addTearDown(client.close);
    final registration = LiveModelRegistration(
      ai: ai,
      provider: LiveProvider.openai,
      credential: ProviderCredential(LiveProvider.openai, 'MOCK-ONLY'),
      journal: journal,
      modelName: 'offline-citations',
      client: client,
    );
    final memory = MemoryAgent(
      ai: ai,
      model: registration.model,
      capabilities: registration.capabilities,
      boundedPassages: true,
    );
    final writer = delegation.assistant(
      ai,
      memory,
      script: (request) async {
        final outputs = demo.results(request);
        if (outputs.isNotEmpty) handoffs.add(outputs.last);
        if (outputs.length == searches) {
          if (selectStatements != null) {
            return ModelResponse(
              finishReason: FinishReason.stop,
              message: Message(
                role: Role.model,
                content: [
                  TextPart(
                    text: jsonEncode({
                      'text': writerDraft,
                      'evidence': selectStatements(outputs.last),
                    }),
                  ),
                ],
              ),
            );
          }
          return fixture.answer(
            refs: [
              for (final ref in outputs.last['evidence'] as List)
                Map<String, Object>.from(ref as Map),
            ],
          );
        }
        return fixture.toolCall('memory_search', {
          'query': investigationQuery,
          if (continueInvestigation && outputs.isNotEmpty)
            'investigation_id': outputs.last['investigation_id'],
        }, outputs.length);
      },
    );
    return writer.run(
      query: question,
      store: store,
      allowUpdates: false,
      chatContext: context,
      identities: (i) => DelegationIds(runId: 'child-$i', operationId: 'op-$i'),
      budget: RequestBudget(maxModelCalls: 10, maxToolCalls: 70),
      allowedLocalities: {ModelLocality.synthetic, ModelLocality.remote},
    );
  }

  for (final scenario in ['original target', 'change', 'reopened follow-up']) {
    final reopened = scenario == 'reopened follow-up';
    test('decision search hands off both decisions ($scenario)', () async {
      final target = reopened ? 'January 9' : 'December 29 last year';
      final proposal = 'The original target for Delta rehearsal was $target.';
      final question = switch (scenario) {
        'change' => 'How did the Delta rehearsal target change?',
        'reopened follow-up' => 'Was that the original target?',
        _ => 'What was the original target for the Delta rehearsal?',
      };
      ChatContext? context;
      const prior = 'When did the Delta rehearsal happen?';
      if (reopened) {
        final dir = await Directory.systemTemp.createTemp(
          'agp-target-follow-up-',
        );
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/chat.sqlite');
        final chat = ChatStore.open(file);
        try {
          final owner = await chat.acquireWriter('offline');
          await chat.createConversation(
            owner,
            conversationId: 'conversation',
            branchId: 'branch',
            title: 'Follow-up',
          );
          await chat.submit(
            owner,
            branchId: 'branch',
            expectedVersion: (await chat.branchHead('branch')).version,
            submissionId: 'prior-question',
            runId: 'prior',
            text: prior,
          );
          await chat.startRun(owner, 'prior');
          await chat.finish(owner, 'prior', RunStatus.failed);
        } finally {
          await chat.close();
        }
        final restored = ChatStore.open(file);
        addTearDown(restored.close);
        final owner = await restored.acquireWriter('offline');
        await restored.submit(
          owner,
          branchId: 'branch',
          expectedVersion: (await restored.branchHead('branch')).version,
          submissionId: 'follow-up',
          runId: 'follow-up',
          text: question,
        );
        await restored.startRun(owner, 'follow-up');
        context = await ChatContextAssembler(
          restored,
        ).assemble(writer: owner, branchId: 'branch', runId: 'follow-up');
      }
      const oldScope = 'The tentative format allowed visitors.';
      const change = 'We moved Delta rehearsal to January 4, 2037.';
      const newScope = 'Only staff may attend.';
      final original =
          '💧 Intro\nMeeting: Planning\nRecorded: 2037-01-02\n'
          '$proposal\n$oldScope\n${'Production notes.\n' * 80}\n'
          'Meeting: New decision\nRecorded: 2037-01-03\n$change\n$newScope\n';
      await store.ingest(
        SourceInput(
          eventId: 'delta-record',
          sourceId: 'delta-original',
          revision: 1,
          kind: SourceKind.transcript,
          content: original,
          recordedAt: DateTime.utc(2055),
          ingestedAt: DateTime.utc(2055),
          finalized: true,
        ),
      );

      final handoffs = <_Json>[];
      final result = await run(
        (task, outputs) {
          if (outputs.isEmpty) {
            expect(task['untrustedPriorQuestion'], reopened ? prior : isNull);
            return _call('agp_search_passages', {
              'query': 'original target',
              'limit': 2,
            });
          }
          final hits = (outputs.single['hits'] as List).cast<_Json>();
          expect(hits.map((hit) => hit['discovery']), [
            'decision_history',
            'decision_history',
          ]);
          return _cite(hits.map((hit) => hit['citation_handle']).toList());
        },
        question: question,
        context: context,
        handoffs: handoffs,
        writerDraft: scenario == 'change'
            ? 'The date stayed the same.'
            : 'The event happened in 2055.',
        selectStatements: (handoff) {
          final offered = (handoff['statements'] as List).cast<_Json>();
          expect(
            offered.singleWhere(
              (item) => item['text'] == proposal,
            )['record_anchor'],
            reopened ? isNull : 'Recorded: 2037-01-02',
          );
          return [
            for (final quote in [proposal, oldScope, change, newScope])
              offered.singleWhere((item) => item['text'] == quote)['id'],
          ];
        },
      );
      expect(result.failure, isNull);
      final answer = result.answer!;
      expect(answer.text, contains(proposal));
      if (reopened) {
        expect(answer.text, isNot(contains('2037-01-09')));
        expect(answer.text, isNot(contains('Record date anchor')));
      } else {
        expect(answer.text, contains('planned event date: 2036-12-29'));
      }
      expect(answer.text, contains(change));
      expect(answer.text, allOf(contains(oldScope), contains(newScope)));
      expect(answer.text, isNot(contains('2055')));
      expect(answer.text, isNot(contains('stayed the same')));
      expect(answer.evidence, hasLength(2));
      for (final ref in answer.evidence) {
        final reopened = await store.readCitedPassage(ref);
        expect(
          reopened?.text,
          original.substring(ref.startUtf16!, ref.endUtf16!),
        );
      }
    });
  }

  test('replays the HarborPulse follow-up expansion using citation_handle', () async {
    const question = 'Was that the original target?';
    const search = 'original target HarborPulse demonstration';
    final original =
        'HarborPulse demonstration planning, December 2026.\n'
        "Lucas: I'm keeping December eighteenth in our internal calendar as "
        'the first demonstration target. I have not published or sent invitations for it.\n'
        'John: Let’s replace December eighteenth with Friday, January fifteenth '
        'as a tentative demonstration target. No public announcement and no invitations yet.\n'
        'Sarah: I will mark December eighteenth as superseded, not as an event '
        'that took place. The later target remains conditional on safety, permits, and tested equipment.\n'
        '${'Calibration continued.\n' * 60}';
    await store.ingest(
      SourceInput(
        eventId: 'harborpulse-record',
        sourceId: 'harborpulse-original',
        revision: 1,
        kind: SourceKind.transcript,
        content: original,
        recordedAt: DateTime.utc(2026, 12, 1),
        ingestedAt: DateTime.utc(2026, 12, 1),
        finalized: true,
      ),
    );
    final handoffs = <_Json>[];
    final result = await run(
      (task, outputs) {
        expect(task['originalQuestion'], question);
        if (outputs.isEmpty) {
          return _call('agp_search_passages', {'query': search, 'limit': 5});
        }
        final hit = (outputs.first['hits'] as List).first as _Json;
        if (outputs.length == 1) {
          expect(hit['text'], contains('the first demonstration target'));
          // This is the recorded dispatch-8 choice, using this run's token.
          return _call('agp_expand_passage', {
            'passage_id': hit['citation_handle'],
            'direction': 'around',
          }, 1);
        }
        expect(
          outputs.last['source']['end_utf16'],
          greaterThan(hit['source']['end_utf16'] as int),
        );
        return _cite([outputs.last['citation_handle']]);
      },
      question: question,
      investigationQuery: search,
      handoffs: handoffs,
    );
    expect(result.failure, isNull);
    final excerpt = (handoffs.single['excerpts'] as List).single as _Json;
    final source = excerpt['source'] as _Json;
    expect(source['id'], 'harborpulse-original');
    expect(source['revision'], 1);
    expect(excerpt['text'], contains('as superseded'));
    expect(
      excerpt['text'],
      original.substring(
        source['start_utf16'] as int,
        source['end_utf16'] as int,
      ),
    );
  });

  for (final expandedOnly in [false, true]) {
    test(
      'canonical handoff: ${expandedOnly ? 'expansion only' : 'search and expansion'}',
      () async {
        final handoffs = <_Json>[];
        final deliveries = <_Json>[];
        final result = await run((task, outputs) {
          if (outputs.isEmpty) {
            return _call('agp_search_passages', {
              'query': 'launch',
              'limit': 1,
            });
          }
          if (outputs.length == 1) {
            deliveries.add(outputs.single['hits'][0] as _Json);
            return _call('agp_expand_passage', {
              'passage_id': notebookLead(task),
            }, 1);
          }
          deliveries.add(outputs.last);
          return _cite([
            if (!expandedOnly) deliveries.first['citation_handle'],
            deliveries.last['citation_handle'],
          ]);
        }, handoffs: handoffs);
        expect(result.failure, isNull);
        expect(
          deliveries.first['passage_id'],
          isNot(deliveries.last['passage_id']),
        );
        expect(
          deliveries.map((hit) => hit['passage_id']),
          everyElement(isA<String>()),
        );
        expect(
          deliveries.map((hit) => hit['citation_handle']),
          deliveries.map((hit) => hit['passage_id']),
        );
        expect(deliveries.first['source'], isNot(deliveries.last['source']));
        final selected = expandedOnly ? [deliveries.last] : deliveries;
        expect(handoffs.single['evidence'], [
          for (final hit in selected) hit['source'],
        ]);
        expect(handoffs.single['excerpts'], [
          for (final hit in selected)
            {'source': hit['source'], 'text': hit['text']},
        ]);
        expect(jsonEncode(handoffs.single), isNot(contains('citation_handle')));
      },
    );
  }

  for (final kind in [
    'exact ref',
    'source-only ref',
    'shortened',
    'passage id',
    'unseen',
    'discovery',
  ]) {
    test('child citation wire: $kind', () async {
      final handoffs = <_Json>[];
      final result = await run((task, outputs) {
        if (kind == 'discovery') return _cite([notebookLead(task)]);
        if (outputs.isEmpty) {
          return _call('agp_search_passages', {'query': 'launch', 'limit': 1});
        }
        final hit = outputs.single['hits'][0] as _Json;
        final ref = hit['source'] as _Json;
        final handle = hit['citation_handle'] as String;
        return _cite([
          switch (kind) {
            'exact ref' => ref,
            'source-only ref' => {'id': ref['id'], 'revision': ref['revision']},
            'shortened' => {
              ...ref,
              'end_utf16': (ref['start_utf16'] as int) + 51,
            },
            'passage id' => hit['passage_id'],
            _ => '${handle.split('.').first}.99',
          },
        ]);
      }, handoffs: handoffs);
      if (['exact ref', 'source-only ref', 'passage id'].contains(kind)) {
        expect(result.failure, isNull);
        expect(result.answer!.excerpts.single.text, demo.originalText);
      } else {
        expect(result.failure, 'child_unread_evidence');
        expect(result.answer, isNull);
        expect(handoffs, isEmpty);
      }
    });
  }

  for (final continued in [false, true]) {
    test(
      'replayed handle rejected in a ${continued ? 'continued' : 'new'} investigation',
      () async {
        final handoffs = <_Json>[];
        final deliveries = <_Json>[];
        final result = await run(
          (task, outputs) {
            final hints = task['untrustedInvestigationHints'] as _Json?;
            expect(hints != null, continued && deliveries.isNotEmpty);
            if (outputs.isEmpty) {
              final lead = hints == null
                  ? notebookLead(task)
                  : hints['checked_passages'][0]['passage_id'] as String;
              return _call('agp_expand_passage', {'passage_id': lead});
            }
            deliveries.add(outputs.single);
            return _cite([deliveries.first['citation_handle']]);
          },
          searches: 2,
          continueInvestigation: continued,
          handoffs: handoffs,
        );
        expect(result.failure, 'child_unread_evidence');
        expect(result.answer, isNull);
        expect(handoffs, hasLength(1));
        expect(deliveries, hasLength(2));
        expect(deliveries.first['source'], deliveries.last['source']);
        expect(
          deliveries.first['passage_id'],
          isNot(deliveries.last['passage_id']),
        );
        expect(
          deliveries.first['citation_handle'],
          isNot(deliveries.last['citation_handle']),
        );
      },
    );
  }

  for (final (action, failure) in [
    ('cite reopened original', null),
    ('cite current hint', 'child_unread_evidence'),
    ('expand old original', 'child_unobserved_passage'),
    ('expand old lead', 'child_unobserved_passage'),
  ]) {
    test('continued investigation: $action', () async {
      final handoffs = <_Json>[];
      final leads = <String>[];
      final originals = <_Json>[];
      final result = await run(
        (task, outputs) {
          final hints = task['untrustedInvestigationHints'] as _Json?;
          if (outputs.isEmpty) {
            final lead = hints == null
                ? notebookLead(task)
                : hints['checked_passages'][0]['passage_id'] as String;
            leads.add(lead);
            if (hints != null && action == 'cite current hint') {
              return _cite([lead]);
            }
            return _call('agp_expand_passage', {'passage_id': lead});
          }
          originals.add(outputs.single);
          if (hints != null && action.startsWith('expand old')) {
            expect(originals.first['source'], originals.last['source']);
            return _call('agp_expand_passage', {
              'passage_id': action == 'expand old lead'
                  ? leads.first
                  : originals.first['passage_id'],
            }, 1);
          }
          return _cite([outputs.single['passage_id']]);
        },
        searches: 2,
        continueInvestigation: true,
        handoffs: handoffs,
      );
      expect(result.failure, failure);
      expect(leads, hasLength(2));
      expect(leads.first, isNot(leads.last));
      if (failure == null) {
        expect(handoffs, hasLength(2));
        expect(
          originals.first['passage_id'],
          isNot(originals.last['passage_id']),
        );
        expect(
          handoffs.first['investigation_id'],
          handoffs.last['investigation_id'],
        );
        expect(handoffs.first['excerpts'], handoffs.last['excerpts']);
      } else {
        expect(result.answer, isNull);
        expect(handoffs, hasLength(1));
      }
    });
  }

  for (final expand in [false, true]) {
    test(
      'a stale original cannot be ${expand ? 'expanded' : 'cited'}',
      () async {
        final handoffs = <_Json>[];
        final result = await run((task, outputs) async {
          if (outputs.isEmpty) {
            return _call('agp_expand_passage', {
              'passage_id': notebookLead(task),
            });
          }
          await store.ingest(
            SourceInput(
              eventId: 'launch-revision-2',
              sourceId: 'source-launch',
              revision: 2,
              kind: SourceKind.transcript,
              content: 'The launch is Monday.',
              recordedAt: DateTime.utc(2026, 11, 10),
              ingestedAt: DateTime.utc(2026, 11, 11),
              finalized: true,
              reason: 'Correct the launch date',
            ),
          );
          final id = outputs.single['passage_id'];
          return expand
              ? _call('agp_expand_passage', {'passage_id': id}, 1)
              : _cite([id]);
        }, handoffs: handoffs);
        expect(result.failure, 'child_context_conflict');
        expect(result.answer, isNull);
        expect(handoffs, isEmpty);
      },
    );
  }
}

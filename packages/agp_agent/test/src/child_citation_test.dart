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
import '../../example/hybrid_delegation_demo.dart' show FixtureEncoder;
import '../../example/scripted_demo.dart' as fixture;

typedef _Json = Map<String, dynamic>;

_Json _call(String name, _Json input, [int index = 0]) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': 'mock-$index',
  'arguments': jsonEncode(input),
};

_Json _cite(List<Object?> evidence, {List<String>? gaps}) => {
  'type': 'message',
  'role': 'assistant',
  'status': 'completed',
  'content': [
    {
      'type': 'output_text',
      'text': jsonEncode({
        'text': evidence.isEmpty ? '' : 'Original evidence.',
        'evidence': evidence,
        'open_questions': ?gaps,
      }),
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
    MemoryStore? archive,
    RequestBudget? budget,
    bool prime = false,
    HybridRetrievalCapability? hybrid,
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
      primeDecisionSearch: prime,
      hybridRetrieval: hybrid,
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
      store: archive ?? store,
      allowUpdates: false,
      chatContext: context,
      identities: (i) => DelegationIds(runId: 'child-$i', operationId: 'op-$i'),
      budget: budget ?? RequestBudget(maxModelCalls: 10, maxToolCalls: 70),
      allowedLocalities: {ModelLocality.synthetic, ModelLocality.remote},
    );
  }

  Future<ChatContext> reopenedContext(String prior, String question) async {
    final dir = await Directory.systemTemp.createTemp('agp-target-follow-up-');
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
    return ChatContextAssembler(
      restored,
    ).assemble(writer: owner, branchId: 'branch', runId: 'follow-up');
  }

  for (final mode in ['hybrid', 'tight budget', 'notebook after priming']) {
    test('first decision search respects $mode', () async {
      final bounded = mode == 'tight budget';
      final encoder = FixtureEncoder();
      final budget = RequestBudget(
        maxModelCalls: 5,
        maxToolCalls: bounded ? 14 : 35,
      );
      final handoffs = <_Json>[];
      var inspected = false;
      final result = await run(
        (task, outputs) {
          if (outputs.isEmpty) {
            inspected = true;
            expect(
              task.containsKey('untrustedInitialSearch'),
              mode == 'notebook after priming',
            );
            return _call('agp_expand_passage', {
              'passage_id': notebookLead(task),
            });
          }
          expect(outputs.single['text'], isNotEmpty);
          return _cite([outputs.single['passage_id']]);
        },
        question: 'What was the original target for the launch?',
        investigationQuery: 'original target for the launch',
        handoffs: handoffs,
        prime: true,
        hybrid: mode == 'hybrid'
            ? HybridRetrievalCapability(
                encoder: encoder,
                generationId: 'local',
                locality: ModelLocality.synthetic,
                maxQueryCharacters: 256,
              )
            : null,
        budget: budget,
      );
      expect(inspected, isTrue, reason: result.failure);
      expect(encoder.queries, 0);
      expect(
        budget.toolCalls + budget.internalOperations,
        lessThanOrEqualTo(budget.maxToolCalls!),
      );
      if (bounded) {
        expect(result.failure, contains('tool_budget'));
        expect(result.answer, isNull);
      } else {
        expect(result.failure, isNull);
        expect(handoffs.single['excerpts'], hasLength(1));
      }
    });
  }

  test(
    'an oversized optional first packet grants no citation rights',
    () async {
      const text = 'Oriole rehearsal has an original target.';
      for (final id in ['x' * 40000, 'y' * 40000]) {
        await store.ingest(
          SourceInput(
            eventId: id,
            sourceId: id,
            revision: 1,
            kind: SourceKind.transcript,
            content: text,
            recordedAt: DateTime.utc(2041),
            ingestedAt: DateTime.utc(2041),
            finalized: true,
          ),
        );
      }
      var inspected = false;
      final outcome = await run(
        (task, outputs) {
          inspected = true;
          expect(task.containsKey('untrustedInitialSearch'), isFalse);
          expect(task.containsKey('untrustedNotebook'), isTrue);
          // Even an exact guess of the hidden original is ineligible.
          return _cite([
            {
              'id': 'x' * 40000,
              'revision': 1,
              'start_utf16': 0,
              'end_utf16': text.length,
            },
          ]);
        },
        prime: true,
        question: 'What was the original target for the Oriole rehearsal?',
        investigationQuery: 'original target for Oriole rehearsal',
        handoffs: [],
      );
      expect(inspected, isTrue, reason: outcome.failure);
      expect(outcome.failure, 'child_unread_evidence');
      expect(outcome.answer, isNull);
    },
  );

  const subject = 'Oriole inspection';
  const intent = 'original target for Oriole inspection';
  for (final (label, writerQuery, childQuery, meeting, limit, expected) in [
    ('topic only', intent, subject, null, 3, ['plan', 'summary', 'parallel']),
    (
      'writer omitted intent',
      subject,
      subject,
      null,
      3,
      ['summary', 'plan', 'parallel'],
    ),
    (
      'parallel delegation',
      'original target for Finch inspection',
      subject,
      null,
      3,
      ['summary', 'plan', 'parallel'],
    ),
    (
      'qualified parallel delegation',
      'original target for East Oriole inspection',
      subject,
      null,
      3,
      ['summary', 'plan', 'parallel'],
    ),
    ('focused', intent, 'valve gasket', null, 3, ['parallel']),
    ('identifier', intent, 'AB-120', null, 3, ['parallel']),
    ('meeting scope', intent, subject, 'other', 3, ['parallel']),
    ('single hit', intent, subject, null, 1, ['summary']),
    ('negative', intent, 'ZX-720', null, 3, <String>[]),
    (
      'qualified parallel original',
      intent,
      subject,
      null,
      3,
      ['plan', 'summary', 'qualified'],
    ),
    ('excluded original', intent, 'XY-750', null, 3, <String>[]),
  ]) {
    test('delegated decision ranking: $label', () async {
      for (final (id, meetingId, content) in [
        (
          'summary',
          'review',
          'Oriole inspection. The Oriole inspection notes describe the Oriole inspection.',
        ),
        (
          'plan',
          'planning',
          'Oriole inspection. The original target still stands. No change was approved.',
        ),
        (
          'parallel',
          'other',
          'Finch inspection. The original target for its valve gasket AB-120 was confirmed.',
        ),
        if (['focused', 'identifier', 'negative'].contains(label))
          (
            'decision',
            'planning',
            'The original target for Oriole inspection was May 9.',
          ),
        if (label == 'qualified parallel original')
          (
            'qualified',
            'qualified',
            'East Oriole inspection. Its original target was superseded.',
          ),
        (
          'excluded',
          'other',
          'Oriole inspection XY-750. Our original target was replaced.',
        ),
        (
          'unrelated',
          'other',
          'The original target for radar AB-121 has changed.',
        ),
      ]) {
        await store.ingestMeetingSource(
          Meeting(
            id: meetingId,
            title: meetingId,
            startedAt: DateTime.utc(2041),
            timezone: "UTC",
          ),
          SourceInput(
            eventId: id,
            sourceId: id,
            revision: 1,
            kind: SourceKind.transcript,
            content: content,
            meetingId: meetingId,
            recordedAt: DateTime.utc(2041),
            ingestedAt: DateTime.utc(2041),
            finalized: true,
          ),
        );
      }
      await store.excludeSource('excluded', operationId: 'exclude-record');
      var observed = false;
      final result = await run(
        (task, outputs) {
          if (outputs.isEmpty) {
            return _call('agp_search_passages', {
              'query': childQuery,
              'meeting_id': ?meeting,
              'limit': limit,
            });
          }
          final hits = (outputs.single['hits'] as List).cast<_Json>();
          expect(hits.map((h) => h['source']['id']), expected);
          expect(outputs.single['scan_limited'], false);
          // No decision that supersedes the plan exists in this corpus.
          expect(
            hits.expand((h) => (h['wording_cues'] as List?) ?? []),
            isNot(contains('replacement_terms')),
          );
          observed = true;
          return _cite(
            [if (hits.isNotEmpty) hits.first['passage_id']],
            gaps: ['replacement_terms'],
          );
        },
        question: 'What was the original target for the Oriole inspection?',
        writerDraft: '',
        investigationQuery: writerQuery,
        handoffs: [],
        selectStatements: (h) => [
          for (final row in (h['statements'] as List? ?? []).take(1)) row['id'],
        ],
      );
      expect(observed, isTrue, reason: result.failure);
      expect(result.failure, isNull);
      if (expected.isEmpty) expect(result.answer!.evidence, isEmpty);
      expect(result.toolCalls, 2);
    });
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
        context = await reopenedContext(prior, question);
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
          expect(
            outputs.single['decision_review']['unlocated_wording_cues'],
            isEmpty,
          );
          expect(hits.map((hit) => hit['wording_cues']), [
            ['initial_terms'],
            ['replacement_terms'],
          ]);
          expect(hits.map((hit) => hit['discovery']), [
            'decision_history',
            'decision_history',
          ]);
          return _cite(
            hits.map((hit) => hit['citation_handle']).toList(),
            gaps: [],
          );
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

  for (final revised in [true, false]) {
    test(
      'recovers outside the calendar or discloses missing terms ($revised)',
      () async {
        final subject = revised
            ? 'North viaduct inspection'
            : 'Elm turbine trial';
        final local = revised ? 'amber permit' : 'turbine rotation';
        final old = 'The $subject calendar reserves May 8 under $local.';
        final initial =
            'The $subject was provisionally open to residents under $local.';
        final change =
            'For $subject, $local now allows engineers only on May 12 if inspectors agree.';
        final parallel = revised
            ? 'South viaduct inspection'
            : 'Elm turbine backup trial';
        final decoy = 'For $parallel, $local now allows press only on May 19.';
        final original = [
          old,
          initial,
          if (revised) change,
          decoy,
        ].join('\n${'Unrelated materials.\n' * 85}\n');
        await store.ingest(
          SourceInput(
            eventId: 'event',
            sourceId: 'record',
            revision: 1,
            kind: SourceKind.transcript,
            content: original,
            recordedAt: DateTime.utc(2040),
            ingestedAt: DateTime.utc(2040),
            finalized: true,
          ),
        );
        final handoffs = <_Json>[];
        final outcome = await run(
          (task, results) {
            if (results.isEmpty) {
              return _call('agp_search_passages', {
                'query': 'calendar reserves',
                'limit': 2,
              });
            }
            final first = results.first['hits'][0];
            expect(first['text'], contains(old));
            expect(results.first['decision_review']['unlocated_wording_cues'], [
              'initial_terms',
              'replacement_terms',
            ]);
            if (results.length == 1) {
              return _call('agp_search_passages', {
                'query': local,
                'outside_passage_id': first['passage_id'],
                'limit': 5,
              }, 1);
            }
            final hits = (results.last['hits'] as List).cast<_Json>();
            expect(
              hits.any((h) => (h['text'] as String).contains(old)),
              isFalse,
            );
            expect(
              hits.any((h) => (h['text'] as String).contains(decoy)),
              isTrue,
            );
            final relevant = hits.where(
              (h) => [
                initial,
                change,
              ].any((line) => (h['text'] as String).contains(line)),
            );
            return _cite([
              first['passage_id'],
              for (final h in relevant) h['passage_id'],
            ], gaps: revised ? [] : ['replacement_terms', 'changed_scope']);
          },
          question: 'How did the $subject plan change?',
          handoffs: handoffs,
          budget: RequestBudget(maxModelCalls: 5, maxToolCalls: 40),
          selectStatements: (handoff) => [
            for (final item in (handoff['statements'] as List).cast<_Json>())
              if ([old, initial, change].contains(item['text'])) item['id'],
          ],
        );
        expect(outcome.failure, isNull);
        expect(outcome.modelCalls, 5);
        expect(outcome.toolCalls, 3);
        final answer = outcome.answer!;
        expect(answer.text, contains(initial));
        expect(answer.text, isNot(contains(decoy)));
        expect(answer.excerpts, hasLength(revised ? 3 : 2));
        expect(
          answer.text,
          revised
              ? contains(change)
              : contains(
                  'the replacement decision and its conditions, or how the scope changed',
                ),
        );
        expect(jsonEncode(handoffs.single['excerpts']), isNot(contains(decoy)));
        for (final excerpt in answer.excerpts) {
          expect(
            (await store.readCitedPassage(excerpt.source))?.text,
            excerpt.text,
          );
        }
      },
    );
  }

  test(
    'a one-sided named hit can pivot to the original behind a notebook alias',
    () async {
      const proposal =
          'The original target for Linden intake was June 3, open to all applicants.';
      const revised =
          'The north intake, also called Linden intake, now takes referred applicants only, subject to consent.';
      for (final (id, original) in [
        ('agenda', proposal),
        ('policy', revised),
      ]) {
        await store.ingest(
          SourceInput(
            eventId: id,
            sourceId: id,
            revision: 1,
            kind: SourceKind.transcript,
            content: original,
            recordedAt: DateTime.utc(2037),
            ingestedAt: DateTime.utc(2037),
            finalized: true,
          ),
        );
      }
      final publisher = await MemoryRun.start(store, runId: 'notebook');
      await publisher.readSource('policy');
      await publisher.readPage('intake');
      await publisher.commit(
        operationId: 'publish',
        pages: [
          PageDraft(
            id: 'intake',
            title: 'Linden intake',
            kind: 'meeting_account',
            reason: 'Index policy discussion',
            blocks: [
              MemoryBlock(
                id: 'audience',
                heading: 'Revised audience',
                body: 'North intake eligibility details.',
                evidence: [
                  SourceRef(
                    sourceId: 'policy',
                    revision: 1,
                    startUtf16: 0,
                    endUtf16: revised.length,
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      await publisher.finish();
      final outcome = await run(
        (task, results) {
          if (results.isEmpty) {
            return _call('agp_search_passages', {
              'query': 'June 3 agenda',
              'limit': 2,
            });
          }
          final first = results.first['hits'][0];
          expect(first['wording_cues'], ['initial_terms']);
          expect(results.first['decision_review']['unlocated_wording_cues'], [
            'replacement_terms',
          ]);
          if (results.length == 1) {
            final block = (task['untrustedNotebook']['blocks'] as List)
                .cast<_Json>()
                .singleWhere((b) => b['page_id'] == 'intake');
            return _call('agp_expand_passage', {
              'passage_id': block['original_leads'][0]['passage_id'],
            }, 1);
          }
          expect(results.last['text'], revised);
          return _cite([
            first['passage_id'],
            results.last['passage_id'],
          ], gaps: []);
        },
        question: 'How did the Linden intake plan change?',
        investigationQuery: 'Linden intake',
        budget: RequestBudget(maxModelCalls: 5, maxToolCalls: 40),
        handoffs: [],
        selectStatements: (handoff) => [
          for (final s in (handoff['statements'] as List).cast<_Json>())
            s['id'],
        ],
      );
      expect(outcome.failure, isNull);
      expect(
        outcome.answer!.text,
        allOf(contains(proposal), contains(revised)),
      );
      expect(outcome.answer!.evidence.map((r) => r.sourceId), [
        'agenda',
        'policy',
      ]);
    },
  );

  test(
    'settling on one listing without a review discloses coverage uncertainty',
    () async {
      final outcome = await run(
        (task, results) {
          if (results.isEmpty) {
            return _call('agp_search_passages', {
              'query': 'launch',
              'limit': 1,
            });
          }
          return _cite([results.single['hits'][0]['passage_id']]);
        },
        question: 'What was the original target for the launch?',
        handoffs: [],
        budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 30),
        selectStatements: (handoff) {
          expect(handoff['progress']['open_questions'], ['decision_coverage']);
          return [(handoff['statements'] as List).first['id']];
        },
      );
      expect(outcome.failure, isNull);
      expect(
        outcome.answer!.text,
        contains(
          'whether the selected originals cover both decisions and their scope',
        ),
      );
      expect(outcome.modelCalls, 4);
    },
  );

  test('an unopened notebook lead cannot exclude original results', () async {
    final handoffs = <_Json>[];
    final outcome = await run(
      (task, _) => _call('agp_search_passages', {
        'query': 'launch',
        'outside_passage_id': notebookLead(task),
      }),
      handoffs: handoffs,
    );
    expect(outcome.failure, 'child_unobserved_passage');
    expect(handoffs, isEmpty);
  });

  final baseline = Platform.environment['AGP_RELATED_BASELINE'] == '1';
  for (final scenario in ['calendar', 'replacement', 'parallel only']) {
    final calendar = scenario != 'replacement';
    test('independent proposal from a separate original ($scenario)', () async {
      final subject = calendar ? 'Kestrel crossing' : 'Larch induction';
      final date = calendar ? 'July 8' : 'April sixth';
      final anchor = calendar
          ? 'Schedule update: The $subject calendar reserves $date.'
          : 'Schedule update: Please replace $date with April ninth as the $subject target.';
      final proposal = calendar
          ? 'I suggest the $subject on $date.'
          : 'We propose $date as the public $subject date.';
      final scope = calendar
          ? 'Visitors may cross with a guide.'
          : 'All trainees could attend the opening.';
      for (final (id, body) in [
        ('schedule', anchor),
        if (scenario != 'parallel only')
          ('notes', 'Recorded: 2062-08-04\n$proposal\n$scope'),
        ('parallel', 'We propose $date as the public east $subject date.'),
      ]) {
        await store.ingest(
          SourceInput(
            eventId: id,
            sourceId: id,
            revision: 1,
            kind: SourceKind.transcript,
            content: body,
            recordedAt: DateTime.utc(2062),
            ingestedAt: DateTime.utc(2062),
            finalized: true,
          ),
        );
      }
      final handoffs = <_Json>[];
      final result = await run(
        (task, outputs) {
          if (outputs.isEmpty) {
            return _call('agp_search_passages', {'query': 'schedule update'});
          }
          final hits = (outputs.single['hits'] as List).cast<_Json>();
          final lead = hits
              .where((h) => h['discovery'] == 'possible_related_proposal')
              .firstOrNull;
          if (lead != null) {
            expect(lead['anchor_passage_id'], hits.first['passage_id']);
            expect(lead['shared_date_wording'], date.toLowerCase());
          }
          return _cite(
            [if (lead != null) lead['passage_id'], hits.first['passage_id']],
            gaps: [if (lead == null) 'initial_terms', 'event_year'],
          );
        },
        question: 'How did the $subject plan change?',
        investigationQuery: 'schedule update',
        handoffs: handoffs,
        selectStatements: (h) => [
          for (final item in (h['statements'] as List).take(5)) item['id'],
        ],
      );
      expect(result.failure, isNull);
      final answer = result.answer!;
      final recovered = !baseline && scenario != 'parallel only';
      expect(answer.text.contains(proposal), recovered);
      expect(answer.text.contains(scope), recovered);
      expect(answer.text, contains('the event year'));
      expect(answer.text, isNot(contains('2062')));
      expect(
        answer.excerpts.map((e) => e.source.sourceId),
        unorderedEquals([if (recovered) 'notes', 'schedule']),
      );
      print(
        jsonEncode({
          'scenario': scenario,
          'models': result.modelCalls,
          'tools': result.toolCalls,
          'handoff': handoffs.single['evidence'],
          'released': answer.text,
        }),
      );
      for (final e in answer.excerpts) {
        expect((await store.readCitedPassage(e.source))?.text, e.text);
      }
    });
  }

  final frozen = Platform.environment['AGP_FROZEN_PREFLIGHT'];
  for (final snapshot in ['full', 'pre-retrospective']) {
    test(
      'local date proposal handoff $snapshot',
      () async {
        final dir = await Directory.systemTemp.createTemp('agp-related-');
        addTearDown(() => dir.delete(recursive: true));
        final copy = await File(
          '$frozen/$snapshot/memory.sqlite',
        ).copy('${dir.path}/copy.sqlite');
        final archive = MemoryStore.open(copy);
        addTearDown(archive.close);
        const question = 'Was that the original target?';
        const query = 'original target HarborPulse demonstration';
        final handoffs = <_Json>[];
        late List<_Json> hits;
        late List<_Json> expansions;
        final elapsed = Stopwatch()..start();
        final outcome = await run(
          (task, results) {
            if (results.isEmpty) {
              return _call('agp_search_passages', {'query': query});
            }
            hits = (results.first['hits'] as List).cast<_Json>();
            if (results.length <= hits.length) {
              return _call('agp_expand_passage', {
                'passage_id': hits[results.length - 1]['passage_id'],
              }, results.length);
            }
            expansions = results.skip(1).toList();
            final proposal = hits
                .where((h) => h['discovery'] == 'possible_related_proposal')
                .firstOrNull;
            return _cite(
              [
                (proposal ?? hits.first)['passage_id'],
                hits[1]['passage_id'],
                results[2]['passage_id'],
              ],
              gaps: ['event_year'],
            );
          },
          question: question,
          investigationQuery: query,
          archive: archive,
          context: await reopenedContext(
            'When did the HarborPulse demonstration happen?',
            question,
          ),
          handoffs: handoffs,
          budget: RequestBudget(maxModelCalls: 7, maxToolCalls: 40),
          selectStatements: (handoff) => [
            for (final item
                in (handoff['statements'] as List)
                    .where(
                      (item) => RegExp(
                        r'\b(?:propos\w*|replace|superseded|public|initial|calendar|tentative)\b',
                        caseSensitive: false,
                      ).hasMatch(item['text'] as String),
                    )
                    .take(6))
              item['id'],
          ],
        );
        expect(outcome.failure, isNull);
        final answer = outcome.answer!;
        for (final ex in answer.excerpts) {
          expect((await archive.readCitedPassage(ex.source))?.text, ex.text);
        }
        final excerpts = (handoffs.single['excerpts'] as List).cast<_Json>();
        for (final hit in [...hits, ...expansions, ...excerpts]) {
          final ref = SourceRef.fromJson(hit['source'] as _Json);
          expect((await archive.readCitedPassage(ref))?.text, hit['text']);
        }
        print(
          jsonEncode({
            'snapshot': snapshot,
            'ms': elapsed.elapsedMilliseconds,
            'hits': [
              for (final h in hits)
                [h['start_utf16'], h['end_utf16'], h['discovery']],
            ],
            'expanded': [
              for (final h in expansions) [h['start_utf16'], h['end_utf16']],
            ],
            'search_bytes': utf8.encode(jsonEncode(hits)).length,
            'handoff': handoffs.single['evidence'],
            'tools': outcome.toolCalls,
            'models': outcome.modelCalls,
            'internal': outcome.internalOperations,
            'writer_excerpts': excerpts,
            'released': answer.text,
          }),
        );
        expect(
          answer.excerpts.any(
            (e) => e.text.contains('as the public demonstration date'),
          ),
          !baseline,
        );
        expect(
          answer.excerpts.any(
            (e) => e.text.contains('mark December eighteenth as superseded'),
          ),
          isTrue,
        );
        expect(answer.text, contains('the event year'));
        expect(answer.text, contains('replace December eighteenth'));
        expect(outcome.modelCalls, 7);
        expect(outcome.toolCalls, 5);
      },
      skip: frozen == null
          ? 'Set AGP_FROZEN_PREFLIGHT to saved stores.'
          : false,
    );
    for (final arm in ['repeat', 'reword', 'outside']) {
      final pivot = arm != 'repeat';
      test(
        'frozen calendar recovery $snapshot $arm',
        () async {
          final tmp = await Directory.systemTemp.createTemp('agp-gap-replay-');
          addTearDown(() => tmp.delete(recursive: true));
          final db = await File(
            '$frozen/$snapshot/memory.sqlite',
          ).copy('${tmp.path}/copy.sqlite');
          final archive = MemoryStore.open(db);
          addTearDown(archive.close);
          const question = 'Was that the original target?';
          const query = 'original target HarborPulse';
          final context = await reopenedContext(
            'When did the HarborPulse demonstration happen?',
            question,
          );
          final handoffs = <_Json>[];
          final batches = <List<_Json>>[];
          final selected = <String>[];
          final outcome = await run(
            (task, results) {
              if (results.isEmpty) {
                return _call('agp_search_passages', {
                  'query': query,
                  'limit': 3,
                });
              }
              final hits = (results.last['hits'] as List).cast<_Json>();
              batches.add(hits);
              final calendar = batches.first.first;
              expect(
                calendar['text'],
                contains('December eighteenth in our internal calendar'),
              );
              if (results.length == 1) {
                return _call('agp_search_passages', {
                  'query': pivot
                      ? 'December eighteenth demonstration public target'
                      : query,
                  if (arm == 'outside')
                    'outside_passage_id': calendar['passage_id'],
                  'limit': 3,
                }, 1);
              }
              // Explicit scripted selection, including the evaluator's expected phrases.
              final evidence = [
                for (final h in hits)
                  if ([
                    'as the public demonstration date',
                    "replace December eighteenth",
                  ].any((q) => (h['text'] as String).contains(q)))
                    h,
              ];
              return _cite(
                [
                  if (evidence.isEmpty) calendar['passage_id'],
                  for (final h in evidence) h['passage_id'],
                ],
                gaps: evidence.isEmpty
                    ? [
                        'initial_terms',
                        'replacement_terms',
                        'changed_scope',
                        'event_year',
                      ]
                    : ['event_year'],
              );
            },
            question: question,
            investigationQuery: query,
            context: context,
            archive: archive,
            handoffs: handoffs,
            budget: RequestBudget(maxModelCalls: 5, maxToolCalls: 40),
            selectStatements: (handoff) {
              final ids = <Object?>[];
              for (final item
                  in (handoff['statements'] as List).cast<_Json>()) {
                if ([
                      'in our internal calendar',
                      'as the public demonstration date',
                      'is our initial target',
                      'small site-walk window',
                      'replace December eighteenth',
                      "don't want a public announcement",
                      'No public announcement and no invitations yet',
                    ].any((q) => (item['text'] as String).contains(q)) &&
                    ids.length < 6) {
                  selected.add(item['text'] as String);
                  ids.add(item['id']);
                }
              }
              return ids;
            },
          );
          expect(outcome.failure, isNull);
          final answer = outcome.answer!;
          for (final ex in answer.excerpts) {
            expect((await archive.readCitedPassage(ex.source))?.text, ex.text);
          }
          print(
            jsonEncode({
              'snapshot': snapshot,
              'arm': arm,
              'retrieved': [
                for (final batch in batches)
                  [
                    for (final h in batch) [h['start_utf16'], h['end_utf16']],
                  ],
              ],
              'handoff': handoffs.single['evidence'],
              'selected': selected,
              'released': answer.text,
              'model_calls': outcome.modelCalls,
              'tools': outcome.toolCalls,
              'internal': outcome.internalOperations,
            }),
          );
          expect(selected, hasLength(pivot ? 6 : 1));
          expect(answer.excerpts, hasLength(pivot ? 2 : 1));
          expect(outcome.modelCalls, 5);
          expect(outcome.toolCalls, 3);
          expect(answer.text, contains('the event year'));
          if (pivot) {
            expect(answer.text, contains('small site-walk window'));
            expect(answer.text, contains('tentative demonstration target'));
          }
          expect(
            answer.text,
            contains(pivot ? 'December eighteenth' : 'internal calendar'),
          );
        },
        skip: frozen == null
            ? 'Set AGP_FROZEN_PREFLIGHT to the offline 2744a41 preflight directory.'
            : false,
      );
    }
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

  test('a notebook lead can cite the exact original it opened', () async {
    final handoffs = <_Json>[];
    late _Json opened;
    final result = await run((task, outputs) {
      final lead = notebookLead(task);
      if (outputs.isEmpty) {
        return _call('agp_expand_passage', {'passage_id': lead});
      }
      opened = outputs.single;
      expect(opened['passage_id'], isNot(lead));
      return _cite([lead]);
    }, handoffs: handoffs);
    expect(result.failure, isNull);
    final excerpt = (handoffs.single['excerpts'] as List).single as _Json;
    expect(excerpt['source'], opened['source']);
    expect(excerpt['text'], opened['text']);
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

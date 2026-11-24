import 'dart:convert';
import 'dart:async';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../example/hybrid_delegation_demo.dart' show FixtureEncoder;
import '../../example/scripted_demo.dart' as fixture;

const _boundedTools = [
  'agp_search_passages',
  'agp_expand_passage',
  'agp_find_sources',
  'agp_find_pages',
  'agp_read_page',
];

void main() {
  late Genkit ai;
  late MemoryStore store;
  late MemoryRun run;
  setUp(() async {
    ai = Genkit(isDevEnv: false, promptDir: null);
    store = MemoryStore.inMemory();
    await store.ingest(
      SourceInput(
        eventId: 'event',
        sourceId: 'source-1',
        revision: 1,
        kind: SourceKind.transcript,
        content:
            'Undispatched beginning.\n'
            '${'Background narrative.\n' * 500}'
            'The launch is Friday. Tracker HP-412.\n'
            '${'Background narrative.\n' * 500}'
            'Undispatched ending.',
        recordedAt: DateTime.utc(2026),
        ingestedAt: DateTime.utc(2026),
        finalized: true,
      ),
    );
    run = await MemoryRun.start(store, runId: 'bounded', readOnly: true);
  });
  tearDown(() async {
    await ai.shutdown();
    await store.close();
  });

  Future<AgentOutcome> search(
    FutureOr<ModelResponse> Function(ModelRequest) script, {
    HybridRetrievalCapability? hybrid,
    RequestBudget? budget,
    int maxContextCharacters = 12000,
  }) {
    final model = ai.defineModel(
      name: 'passage-test',
      fn: (request, _) async => script(request),
    );
    return MemoryAgent(
      ai: ai,
      model: model,
      capabilities: ModelCapabilities(
        modelName: 'passage-test',
        locality: ModelLocality.synthetic,
        toolCalling: true,
        maxContextCharacters: maxContextCharacters,
      ),
      boundedPassages: true,
      hybridRetrieval: hybrid,
    ).search(
      run: run,
      query: 'When is the launch?',
      budget: budget ?? RequestBudget(maxModelCalls: 4, maxToolCalls: 15),
      allowedLocalities: {ModelLocality.synthetic},
    );
  }

  Future<SourceRef> synthesizePages({
    bool exact = false,
    bool large = false,
  }) async {
    final writer = await MemoryRun.start(store, runId: 'page-writer');
    final content = (await writer.readSource('source-1'))!.input.content;
    final start = content.indexOf('The launch');
    final evidence = SourceRef(
      sourceId: 'source-1',
      revision: 1,
      startUtf16: exact ? start : null,
      endUtf16: exact ? start + 'The launch is Friday.'.length : null,
    );
    await writer.readPage('release-index');
    await writer.readPage('release-details');
    await writer.commit(
      operationId: 'synthesize-release',
      pages: [
        PageDraft(
          id: 'release-index',
          title: 'Release notebook',
          reason: 'Collect release notes',
          blocks: [],
          links: [PageLink(targetPageId: 'release-details')],
        ),
        PageDraft(
          id: 'release-details',
          title: 'Release details',
          reason: 'Summarize release timing',
          blocks: [
            if (large)
              for (var i = 0; i < 12; i++)
                MemoryBlock(
                  id: 'filler-$i',
                  heading: 'History',
                  body: 'Prior meeting background. ' * 45,
                  inference: true,
                ),
            MemoryBlock(
              id: 'timing',
              heading: 'Launch',
              body: 'Discussed the release schedule.',
              evidence: [evidence, if (large) ...List.filled(10, evidence)],
            ),
          ],
        ),
      ],
    );
    await writer.finish();
    return evidence;
  }

  Future<void> startInvestigation() async {
    run = await MemoryRun.start(store, runId: 'mixed', readOnly: true);
  }

  for (final useEncoder in [false, true]) {
    test('mixes lookup, pages and passages with encoder=$useEncoder', () async {
      await synthesizePages();
      final encoder = FixtureEncoder();
      if (useEncoder) {
        await buildEmbeddingBatch(store, 'serving', encoder);
        await store.activateEmbeddingGeneration('serving');
        await store.ingest(
          SourceInput(
            eventId: 'unindexed-event',
            sourceId: 'unindexed',
            revision: 1,
            kind: SourceKind.transcript,
            content: 'Another topic.',
            recordedAt: DateTime.utc(2026),
            ingestedAt: DateTime.utc(2026),
            finalized: true,
          ),
        );
      }
      await startInvestigation();
      final budget = RequestBudget(
        maxModelCalls: 6,
        maxToolCalls: useEncoder ? 17 : 14,
        maxEncodingCalls: useEncoder ? 1 : 0,
      );
      final result = await search(
        (request) {
          expect(
            request.tools!.map((tool) => tool.name),
            unorderedEquals([
              ..._boundedTools,
              if (useEncoder) 'agp_retrieve_sources',
            ]),
          );
          final turns = request.messages.where((m) => m.role == Role.tool);
          switch (turns.length) {
            case 0:
              return _batch([
                fixture.toolCall('agp_find_sources', {'query': 'HP-412'}, 0),
                fixture.toolCall('agp_find_pages', {'query': 'notebook'}, 1),
                if (useEncoder)
                  fixture.toolCall('agp_retrieve_sources', {
                    'query': 'shipment',
                  }, 2),
              ]);
            case 1:
              final results = turns.single.content;
              final literal = results[0].toolResponse!.output as List;
              expect((literal.single as Map)['source'], {
                'type': 'source',
                'id': 'source-1',
                'revision': 1,
              });
              expect(literal.single, isNot(contains('input')));
              expect(literal.single, isNot(contains('content')));
              if (useEncoder) {
                final hybrid = results[2].toolResponse!.output as Map;
                expect(hybrid['mode'], 'hybrid');
                expect(
                  ((hybrid['hits'] as List).single as Map)['source'],
                  (literal.single as Map)['source'],
                );
                expect((hybrid['coverage'] as Map)['complete'], isFalse);
              }
              final found = results[1].toolResponse!.output as Map;
              final page = (found['hits'] as List).single as Map;
              expect(page['title'], 'Release notebook');
              expect(page, isNot(contains('page')));
              return fixture.toolCall('agp_read_page', {
                'id': page['page_id'],
              }, 3);
            case 2:
              final read =
                  turns.last.content.single.toolResponse!.output as Map;
              final links = (read['page'] as Map)['links'] as List;
              return fixture.toolCall('agp_read_page', {
                'id': (links.single as Map)['target_page_id'],
              }, 4);
            case 3:
              final read =
                  turns.last.content.single.toolResponse!.output as Map;
              final blocks = (read['page'] as Map)['blocks'] as List;
              final block = blocks.single as Map;
              expect((block['evidence'] as List).single, {
                'type': 'source',
                'id': 'source-1',
                'revision': 1,
              });
              return fixture.toolCall('agp_search_passages', {
                'query': block['heading'],
              }, 5);
            case 4:
              final found =
                  turns.last.content.single.toolResponse!.output as Map;
              expect(found['scan_limited'], isFalse);
              final hit = (found['hits'] as List).single as Map;
              expect(hit['text'], contains('The launch is Friday.'));
              expect(hit['text'], isNot(contains('Undispatched')));
              return fixture.toolCall('agp_expand_passage', {
                'passage_id': hit['passage_id'],
                'direction': 'after',
              }, 6);
            default:
              final expanded =
                  turns.last.content.single.toolResponse!.output as Map;
              expect(expanded['text'], isNot(contains('Undispatched')));
              final source = expanded['source'] as Map;
              return fixture.answer(refs: [Map<String, Object>.from(source)]);
          }
        },
        hybrid: useEncoder
            ? HybridRetrievalCapability(
                encoder: encoder,
                generationId: 'serving',
                locality: ModelLocality.synthetic,
                maxQueryCharacters: 256,
              )
            : null,
        budget: budget,
        maxContextCharacters: 16000,
      );
      expect(result.failure, isNull);
      expect(result.answer!.evidence.single.sourceId, 'source-1');
      expect(result.answer!.evidence.single.revision, 1);
      expect(result.encodingCalls, useEncoder ? 1 : 0);
      expect(result.encodingCalls, budget.encodingCalls);
      expect(result.encodingCalls, encoder.queries);
      expect(result.toolCalls, useEncoder ? 7 : 6);
      expect(result.toolCalls + result.internalOperations, budget.maxToolCalls);
      expect(run.callsUsed, budget.maxToolCalls);
      if (useEncoder) {
        expect(result.retrievalCoverage.single!.eligible, 2);
        expect(result.retrievalCoverage.single!.indexed, 1);
      } else {
        expect(result.retrievalCoverage, isEmpty);
      }
    });
  }

  test(
    'notebook discovery surfaces a matching block beyond the page preview',
    () async {
      final citation = await synthesizePages(exact: true, large: true);
      await startInvestigation();
      final result = await search((request) {
        final turns = request.messages
            .where((m) => m.role == Role.tool)
            .toList();
        if (turns.isEmpty) {
          return fixture.toolCall('agp_find_pages', {
            'query': 'When did the release launch actually happen?',
          }, 0);
        }
        final output = turns.last.content.single.toolResponse!.output as Map;
        if (turns.length == 1) {
          final hit = (output['hits'] as List).first as Map;
          expect(hit['page_id'], 'release-details');
          expect(hit['matching_block_ids'], ['timing']);
          expect(output['scan_limited'], isFalse);
          return fixture.toolCall('agp_read_page', {
            'id': hit['page_id'],
            'revision': hit['revision'],
            'block_id': (hit['matching_block_ids'] as List).first,
          }, 1);
        }
        if (turns.length == 2) {
          final block = (output['page']['blocks'] as List).single as Map;
          final evidence = block['evidence'] as List;
          expect(evidence, hasLength(4));
          expect(output['limited'], isTrue);
          expect(
            utf8.encode(jsonEncode(output)).length,
            lessThanOrEqualTo(6144),
          );
          expect(run.hasPassageEvidence(citation), isFalse);
          return fixture.toolCall('agp_expand_passage', {
            'passage_id': evidence.first['passage_id'],
          }, 2);
        }
        expect(output['source'], citation.toJson());
        expect(output['text'], 'The launch is Friday.');
        expect(output['has_more_before'], isTrue);
        expect(output['has_more_after'], isTrue);
        return fixture.answer(
          refs: [Map<String, Object>.from(output['source'] as Map)],
        );
      });
      expect(result.failure, isNull);
      expect(result.answer!.evidence.single.toJson(), citation.toJson());
      expect(result.answer!.excerpts.single.text, 'The launch is Friday.');
      expect(result.toolCalls, 3);
    },
  );

  test('an unread citation span cannot authorize an answer', () async {
    final citation = await synthesizePages(exact: true);
    await startInvestigation();
    final result = await search((request) {
      if (!request.messages.any((m) => m.role == Role.tool)) {
        return fixture.toolCall('agp_read_page', {'id': 'release-details'}, 0);
      }
      return fixture.answer(
        refs: [Map<String, Object>.from(citation.toJson())],
      );
    });
    expect(result.failure, 'unread_evidence');
    expect(result.answer, isNull);
  });

  test(
    'a citation handle guessed in its page-read batch is rejected',
    () async {
      await synthesizePages(exact: true);
      await startInvestigation();
      final result = await search(
        (_) => _batch([
          fixture.toolCall('agp_read_page', {'id': 'release-details'}, 0),
          fixture.toolCall('agp_expand_passage', {'passage_id': 'c1'}, 1),
        ]),
      );
      expect(result.failure, 'unobserved_passage');
      expect(result.toolCalls, 0);
    },
  );

  test('changed evidence cannot be reopened from a stale notebook', () async {
    final citation = await synthesizePages(exact: true);
    final original = (await store.readSource('source-1'))!.input;
    await store.ingest(
      SourceInput(
        eventId: 'correct-evidence',
        sourceId: original.sourceId,
        kind: original.kind,
        revision: 2,
        content: original.content.replaceFirst('Friday', 'Monday'),
        recordedAt: original.recordedAt,
        ingestedAt: original.ingestedAt,
        finalized: true,
        reason: 'Corrected the record',
      ),
    );
    await startInvestigation();
    final result = await search((request) {
      final turns = request.messages.where((m) => m.role == Role.tool).toList();
      if (turns.isEmpty) {
        return fixture.toolCall('agp_read_page', {'id': 'release-details'}, 0);
      }
      final output = turns.last.content.single.toolResponse!.output as Map;
      if (turns.length == 1) {
        expect(output['health'], 'stale');
        return fixture.toolCall('agp_expand_passage', {
          'passage_id':
              output['page']['blocks'][0]['evidence'][0]['passage_id'],
        }, 1);
      }
      expect(output, {'status': 'citation_unavailable'});
      return fixture.answer(
        refs: [Map<String, Object>.from(citation.toJson())],
      );
    });
    expect(result.failure, 'unread_evidence');
    expect(result.answer, isNull);
    expect(run.hasPassageEvidence(citation), isFalse);
  });

  test(
    'a policy change after exact citation delivery prevents release',
    () async {
      final citation = await synthesizePages(exact: true);
      await startInvestigation();
      final result = await search((request) async {
        final turns = request.messages
            .where((m) => m.role == Role.tool)
            .toList();
        if (turns.isEmpty) {
          return fixture.toolCall('agp_read_page', {
            'id': 'release-details',
          }, 0);
        }
        final output = turns.last.content.single.toolResponse!.output as Map;
        if (turns.length == 1) {
          return fixture.toolCall('agp_expand_passage', {
            'passage_id':
                output['page']['blocks'][0]['evidence'][0]['passage_id'],
          }, 1);
        }
        expect(output['source'], citation.toJson());
        await store.setPolicyVersion(1, 2);
        return fixture.answer(
          refs: [Map<String, Object>.from(citation.toJson())],
        );
      });
      expect(result.failure, 'policy_denied');
      expect(result.answer, isNull);
    },
  );

  test('page, literal and hybrid leads cannot authorize a citation', () async {
    await synthesizePages();
    final encoder = FixtureEncoder();
    await startInvestigation();
    final result = await search(
      (request) {
        final turns = request.messages.where((m) => m.role == Role.tool);
        if (turns.isEmpty) {
          return _batch([
            fixture.toolCall('agp_find_sources', {'query': 'HP-412'}, 0),
            fixture.toolCall('agp_retrieve_sources', {'query': 'launch'}, 1),
            fixture.toolCall('agp_read_page', {'id': 'release-details'}, 2),
          ]);
        }
        final result = turns.single.content[1].toolResponse!.output as Map;
        expect(result['mode'], 'lexical');
        expect(result['coverage'], isNull);
        expect(result['hits'], isNotEmpty);
        return fixture.answer();
      },
      hybrid: HybridRetrievalCapability(
        encoder: encoder,
        generationId: 'unavailable',
        locality: ModelLocality.synthetic,
        maxQueryCharacters: 256,
      ),
    );
    expect(result.failure, 'unread_evidence');
    expect(result.toolCalls, 3);
    expect(result.retrievalCoverage, [null]);
    expect(result.encodingCalls, 0);
    expect(
      run.hasPassageEvidence(SourceRef(sourceId: 'source-1', revision: 1)),
      isFalse,
    );
  });

  for (final open in [false, true]) {
    test(
      'a ranked source handle requires opening the original before citing (open: $open)',
      () async {
        final result = await search((request) {
          final turns = request.messages
              .where((m) => m.role == Role.tool)
              .toList();
          if (turns.isEmpty) {
            return fixture.toolCall('agp_find_sources', {'query': 'HP-412'}, 0);
          }
          final last = turns.last.content.single.toolResponse!.output;
          final delivery =
              (turns.length == 1 ? (last as List).single : last)
                  as Map<String, dynamic>;
          if (turns.length == 1) {
            expect(delivery, isNot(contains('text')));
            if (open) {
              return fixture.toolCall('agp_expand_passage', {
                'passage_id': delivery['passage_id'],
              }, 1);
            }
          } else {
            expect((delivery['text'] as String).length, lessThanOrEqualTo(720));
          }
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [
                TextPart(
                  text: jsonEncode({
                    'text': 'Original evidence.',
                    'evidence': [delivery['passage_id']],
                  }),
                ),
              ],
            ),
          );
        });
        expect(result.failure, open ? isNull : 'unread_evidence');
        if (open) {
          expect(
            result.answer!.excerpts.single.text,
            contains('Tracker HP-412.'),
          );
        } else {
          expect(result.answer, isNull);
        }
      },
    );
  }

  test('a whole-original read is rejected before sibling dispatch', () async {
    final result = await search(
      (_) => _batch([
        fixture.toolCall('agp_find_sources', {'query': 'HP-412'}, 0),
        fixture.toolCall('agp_read_source', {'id': 'source-1'}, 1),
      ]),
    );
    expect(result.failure, 'unknown_tool');
    expect(result.toolCalls, 0);
  });

  test('a forged hybrid request without a binding is rejected', () async {
    final result = await search(
      (_) => fixture.toolCall('agp_retrieve_sources', {'query': 'launch'}, 0),
    );
    expect(result.failure, 'unknown_tool');
    expect(result.toolCalls, 0);
    expect(result.encodingCalls, 0);
  });

  test(
    'read-only model investigates a long original using exact bounded evidence',
    () async {
      late Map<String, Object> citation;
      late String deliveredText;
      final result = await search((request) {
        expect(request.tools!.map((tool) => tool.name), _boundedTools);
        final responses = request.messages
            .where((m) => m.role == Role.tool)
            .toList();
        switch (responses.length) {
          case 0:
            return fixture.toolCall('agp_search_passages', {
              'query': 'laucnh',
            }, 0);
          case 1:
            final output =
                responses.single.content.single.toolResponse!.output as Map;
            final hit = (output['hits'] as List).single as Map;
            citation = Map<String, Object>.from(hit['source'] as Map);
            deliveredText = hit['text'] as String;
            expect(hit['fuzzy_match'], isTrue);
            expect(hit['text'], contains('The launch is Friday.'));
            expect(hit['text'], isNot(contains('Undispatched')));
            return fixture.toolCall('agp_expand_passage', {
              'passage_id': hit['passage_id'],
              'direction': 'after',
            }, 1);
          default:
            final expansion =
                responses.last.content.single.toolResponse!.output as Map;
            expect(expansion['text'], isNot(contains('Undispatched')));
            return fixture.answer(refs: [citation, citation]);
        }
      });
      expect(result.failure, isNull);
      final ref = result.answer!.evidence.single;
      expect(ref.toJson(), citation);
      expect(result.answer!.excerpts.single.toJson(), {
        'source': citation,
        'text': deliveredText,
      });
      final original = (await store.readSource(ref.sourceId))!.input.content;
      expect(deliveredText, original.substring(ref.startUtf16!, ref.endUtf16!));
      expect(run.hasPassageEvidence(ref), isTrue);
      expect(run.hasReadSource(ref), isFalse);
    },
  );

  test('an overlapping span that was never delivered is rejected', () async {
    final result = await search((request) {
      final response = request.messages.where((m) => m.role == Role.tool);
      if (response.isEmpty) {
        return fixture.toolCall('agp_search_passages', {'query': 'launch'}, 0);
      }
      final output = response.single.content.single.toolResponse!.output as Map;
      final hit = (output['hits'] as List).single as Map;
      final citation = Map<String, Object>.from(hit['source'] as Map);
      citation['start_utf16'] = (citation['start_utf16'] as int) + 1;
      return fixture.answer(refs: [citation]);
    });
    expect(result.failure, 'unread_evidence');
    expect(result.answer, isNull);
  });

  test(
    'a guessed handle from a same-turn search does not authorize expansion',
    () async {
      final result = await search(
        (_) => ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(
            role: Role.model,
            content: [
              ...fixture
                  .toolCall('agp_search_passages', {'query': 'launch'}, 0)
                  .message!
                  .content,
              ...fixture
                  .toolCall('agp_expand_passage', {'passage_id': 'p1'}, 1)
                  .message!
                  .content,
            ],
          ),
        ),
      );
      expect(result.failure, 'unobserved_passage');
      expect(
        run.hasPassageEvidence(SourceRef(sourceId: 'source-1', revision: 1)),
        isFalse,
      );
    },
  );

  test('empty lookup does not authorize a citation', () async {
    final result = await search(
      (request) => request.messages.any((message) => message.role == Role.tool)
          ? fixture.answer()
          : fixture.toolCall('agp_search_passages', {'query': 'unknowable'}, 0),
    );
    expect(result.failure, 'unread_evidence');
  });

  test('a correction after delivering a passage suppresses release', () async {
    final result = await search((request) async {
      if (!request.messages.any((message) => message.role == Role.tool)) {
        return fixture.toolCall('agp_search_passages', {'query': 'launch'}, 0);
      }
      await store.ingest(
        SourceInput(
          eventId: 'correction',
          sourceId: 'source-1',
          revision: 2,
          kind: SourceKind.transcript,
          content: 'The launch is Thursday.',
          recordedAt: DateTime.utc(2026),
          ingestedAt: DateTime.utc(2026),
          finalized: true,
          reason: 'Corrected launch date',
        ),
      );
      return fixture.answer();
    });
    expect(result.failure, 'context_conflict');
    expect(result.answer, isNull);
  });
}

ModelResponse _batch(List<ModelResponse> responses) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: responses.expand((response) => response.message!.content).toList(),
  ),
);

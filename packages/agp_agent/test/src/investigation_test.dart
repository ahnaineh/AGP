import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../example/delegation_demo.dart' as delegation;
import '../../example/investigation_demo.dart' as demo;
import '../../example/scripted_demo.dart' as fixture;

void main() {
  late MemoryStore store;
  late Genkit ai;
  late ChatStore chat;
  late WriterToken writer;
  var invocation = 0;

  setUp(() async {
    store = MemoryStore.inMemory();
    ai = Genkit(isDevEnv: false, promptDir: null);
    chat = ChatStore.inMemory();
    writer = await chat.acquireWriter('local');
    for (final branch in ['main', 'other']) {
      await chat.createConversation(
        writer,
        conversationId: 'conversation-$branch',
        branchId: branch,
        title: branch,
      );
    }
    await demo.seedNotebook(store);
  });
  tearDown(() async {
    await chat.close();
    await ai.shutdown();
    await store.close();
  });

  Future<ChatContext> submit(String branch, String id) async {
    await chat.submit(
      writer,
      branchId: branch,
      expectedVersion: (await chat.branchHead(branch)).version,
      submissionId: 'submission-$id',
      runId: id,
      text: 'When was the launch?',
    );
    await chat.startRun(writer, id);
    return ChatContextAssembler(
      chat,
    ).assemble(writer: writer, branchId: branch, runId: id);
  }

  Future<AssistantOutcome> run(
    MemoryAgent<dynamic> memory,
    Future<ModelResponse> Function(ModelRequest) script, {
    ChatContext? context,
    MemoryStore? archive,
  }) {
    final runNumber = invocation++;
    return delegation
        .assistant(ai, memory, script: script, name: 'main-$runNumber')
        .run(
          query: 'When was the launch?',
          store: archive ?? store,
          allowUpdates: false,
          identities: (i) => DelegationIds(
            runId: 'child-$runNumber-$i',
            operationId: 'op-$runNumber-$i',
          ),
          allowedLocalities: {ModelLocality.synthetic},
          budget: RequestBudget(maxModelCalls: 12, maxToolCalls: 90),
          chatContext: context,
        );
  }

  ModelResponse openLead(ModelRequest request) {
    final blocks = demo.task(request)['untrustedNotebook']['blocks'] as List;
    return fixture.toolCall('agp_expand_passage', {
      'passage_id': blocks.first['original_leads'][0]['passage_id'],
    }, 0);
  }

  ModelResponse cite(
    Map<dynamic, dynamic> source, {
    bool openQuestion = false,
    bool temporal = false,
  }) => ModelResponse(
    finishReason: FinishReason.stop,
    message: Message(
      role: Role.model,
      content: [
        TextPart(
          text: jsonEncode({
            if (temporal)
              'temporal': {
                'intent': 'history',
                'subject': 'launch',
                'statements': [
                  {
                    'quote': 'Planning: The launch is Friday.',
                    'source': source,
                  },
                ],
              }
            else ...{
              'text': 'Launch was targeted for Friday.',
              'evidence': [source],
            },
            if (openQuestion) 'open_questions': ['later_changes'],
          }),
        ),
      ],
    ),
  );

  for (final hasOriginal in [true, false]) {
    test(
      'recovers an uncited child explanation (original: $hasOriginal)',
      () async {
        final archive = MemoryStore.inMemory();
        addTearDown(archive.close);
        if (hasOriginal) {
          final date = DateTime.utc(2031, 5, 1);
          await archive.ingest(
            SourceInput(
              eventId: 'launch-record',
              sourceId: 'launch-record',
              revision: 1,
              kind: SourceKind.transcript,
              content: 'Planning: The launch is Friday.',
              recordedAt: date,
              ingestedAt: date,
              finalized: true,
            ),
          );
        }
        var calls = 0;
        final memory = demo.investigator(ai, (request) {
          calls++;
          if (calls == 2) {
            expect(
              request.messages.last.text,
              contains('no original citations'),
            );
            return fixture.toolCall('agp_search_passages', {
              'query': 'launch',
            }, 0);
          }
          final outputs = demo.results(request);
          if (outputs.isNotEmpty && hasOriginal) {
            final hits = outputs.single['hits'] as List;
            return cite(hits.single['source'] as Map);
          }
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [
                TextPart(
                  text:
                      '{"text":"Uncited explanation.","evidence":[],"open_questions":[{"scope":"uncited"}]}',
                ),
              ],
            ),
          );
        });
        final result = await run(memory, (request) async {
          final outputs = demo.results(request);
          if (outputs.isEmpty) {
            return fixture.toolCall('memory_search', {'query': 'launch'}, 0);
          }
          if (hasOriginal) {
            return cite(outputs.single['evidence'][0] as Map, temporal: true);
          }
          expect(outputs.single['text'], isEmpty);
          expect(outputs.single['evidence'], isEmpty);
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [
                TextPart(text: '{"text":"Launch was Tuesday.","evidence":[]}'),
              ],
            ),
          );
        }, archive: archive);
        expect(calls, 3);
        expect(result.failure, isNull);
        if (hasOriginal) {
          expect(result.answer!.excerpts.single.text, contains('Friday'));
        } else {
          expect(result.answer!.evidence, isEmpty);
          expect(result.answer!.text, contains('couldn’t verify'));
          expect(result.answer!.text, isNot(contains('Tuesday')));
        }
      },
    );
  }

  test(
    'startup uses distinct budgets and explicit continuation carries only hints',
    () async {
      final tasks = <Map<String, dynamic>>[];
      final mainResults = <Map<String, dynamic>>[];
      final memory = demo.investigator(ai, (request) {
        final outputs = demo.results(request);
        if (outputs.isEmpty) {
          final task = demo.task(request);
          tasks.add(task);
          final notebook = jsonEncode(task['untrustedNotebook']);
          expect(utf8.encode(notebook).length, lessThanOrEqualTo(5000));
          expect(notebook, contains(demo.notebookText));
          expect(jsonEncode(task), isNot(contains(demo.recentNote)));
          expect(jsonEncode(task), isNot(contains(demo.originalText)));
          expect(
            request.messages
                .where((m) => m.role == Role.system)
                .map((m) => m.text)
                .join(),
            isNot(contains(demo.notebookText)),
          );
          final hints = task['untrustedInvestigationHints'] as Map?;
          if (hints == null) return openLead(request);
          expect(hints['open_questions'], ['later_changes']);
          return fixture.toolCall('agp_expand_passage', {
            'passage_id': hints['checked_passages'][0]['passage_id'],
          }, 0);
        }
        return cite(outputs.single['source'] as Map, openQuestion: true);
      });
      final result = await run(memory, (request) async {
        final outputs = demo.results(request);
        if (outputs.isEmpty) {
          final orientation = demo.task(
            request,
          )['untrustedNotebookOrientation'];
          final wire = jsonEncode(orientation);
          expect(utf8.encode(wire).length, lessThanOrEqualTo(1400));
          expect(
            request.messages
                .where((m) => m.role == Role.system)
                .map((m) => m.text)
                .join(),
            isNot(contains(demo.notebookText)),
          );
          expect(wire, contains(demo.notebookText));
          expect(wire, contains(demo.recentNote));
          expect(wire, isNot(contains(demo.originalText)));
          expect(wire, isNot(contains('original_leads')));
        }
        if (outputs.length == 3) {
          mainResults.addAll(outputs);
          return cite(outputs.last['evidence'][0] as Map, temporal: true);
        }
        return fixture.toolCall('memory_search', {
          'query': 'launch',
          if (outputs.length == 1)
            'investigation_id': outputs.single['investigation_id'],
        }, outputs.length);
      });
      expect(result.failure, isNull);
      expect(tasks, hasLength(3));
      expect(tasks.first['untrustedInvestigationHints'], isNull);
      expect(tasks[1]['untrustedInvestigationHints'], isNotNull);
      expect(tasks.last['untrustedInvestigationHints'], isNull);
      expect(
        mainResults[0]['investigation_id'],
        mainResults[1]['investigation_id'],
      );
      expect(
        mainResults[0]['investigation_id'],
        isNot(mainResults[2]['investigation_id']),
      );
      expect(
        result.answer!.excerpts.single.text,
        'Planning: The launch is Friday.',
      );
    },
  );

  test(
    'continuation and notebook leads cannot cite an unopened span',
    () async {
      var searches = 0;
      final memory = demo.investigator(ai, (request) {
        final outputs = demo.results(request);
        if (outputs.isNotEmpty) return cite(outputs.single['source'] as Map);
        if (searches++ == 0) return openLead(request);
        final checked =
            demo.task(
                  request,
                )['untrustedInvestigationHints']['checked_passages']
                as List;
        return cite(checked.single['source'] as Map);
      });
      final result = await run(memory, (request) async {
        final outputs = demo.results(request);
        return fixture.toolCall('memory_search', {
          'query': 'launch',
          if (outputs.isNotEmpty)
            'investigation_id': outputs.single['investigation_id'],
        }, outputs.length);
      });
      expect(result.failure, 'child_unread_evidence');
      expect(result.answer, isNull);
      expect(result.investigationCheckpoints, isEmpty);
    },
  );

  for (final invalidation in [
    'branch',
    'journal',
    'archive',
    'revision',
    'deletion',
    'deleted turn',
    'policy',
  ]) {
    test(
      'a checkpoint cannot resume after $invalidation invalidates it',
      () async {
        var childCalls = 0;
        final memory = demo.investigator(ai, (request) {
          childCalls++;
          final outputs = demo.results(request);
          return outputs.isEmpty
              ? openLead(request)
              : cite(outputs.single['source'] as Map, openQuestion: true);
        });
        late String investigationId;
        final first = await run(memory, (request) async {
          final outputs = demo.results(request);
          if (outputs.isEmpty) {
            return fixture.toolCall('memory_search', {'query': 'launch'}, 0);
          }
          investigationId = outputs.single['investigation_id'] as String;
          return cite(outputs.single['evidence'][0] as Map);
        }, context: await submit('main', 'first'));
        expect(first.failure, isNull);
        expect(first.investigationCheckpoints, hasLength(1));
        final encoded = jsonEncode({
          'version': 2,
          'text': 'Earlier answer',
          'evidence': <Object?>[],
          'investigationCheckpoints': first.investigationCheckpoints,
        });
        await chat.completeText(writer, 'first', [
          encoded,
        ], isCancelled: () => false);

        MemoryStore? differentArchive;
        switch (invalidation) {
          case 'branch':
            // Even copying the sidecar through a trusted host cannot rebind it.
            await submit('other', 'copy');
            await chat.completeText(writer, 'copy', [
              encoded,
            ], isCancelled: () => false);
          case 'journal':
            await chat.close();
            chat = ChatStore.inMemory();
            writer = await chat.acquireWriter('different-profile');
            await chat.createConversation(
              writer,
              conversationId: 'conversation-main',
              branchId: 'main',
              title: 'main',
            );
            await submit('main', 'copy');
            await chat.completeText(writer, 'copy', [
              encoded,
            ], isCancelled: () => false);
          case 'archive':
            differentArchive = MemoryStore.inMemory();
            addTearDown(differentArchive.close);
            await demo.seedNotebook(differentArchive);
          case 'revision':
            final original = (await store.readSource('source-launch'))!.input;
            await store.ingest(
              SourceInput(
                eventId: 'correction',
                sourceId: original.sourceId,
                revision: 2,
                kind: original.kind,
                content: 'Launch moved to Monday.',
                recordedAt: original.recordedAt,
                ingestedAt: original.ingestedAt,
                finalized: true,
                reason: 'Correct the date',
              ),
            );
          case 'deletion':
            await store.deleteSource('source-launch', operationId: 'delete');
          case 'deleted turn':
            await chat.deleteTurn(writer, branchId: 'main', runId: 'first');
          case 'policy':
            await store.setPolicyVersion(1, 2);
        }
        final context = await submit(
          invalidation == 'branch' ? 'other' : 'main',
          'followup',
        );
        final second = await run(
          memory,
          (request) async {
            final outputs = demo.results(request);
            if (outputs.isEmpty) {
              final payload = demo.task(request);
              if (invalidation == 'revision' || invalidation == 'deletion') {
                expect(jsonEncode(payload), isNot(contains(demo.notebookText)));
              }
              return fixture.toolCall('memory_search', {
                'query': 'verify any changes',
                'investigation_id': investigationId,
              }, 0);
            }
            expect(outputs.single, {'status': 'investigation_unavailable'});
            return fixture.answer(refs: []);
          },
          context: context,
          archive: differentArchive,
        );
        expect(second.failure, isNull);
        expect(second.investigationCheckpoints, isEmpty);
        expect(childCalls, 2);
      },
    );
  }
}

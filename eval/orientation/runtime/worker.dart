// One process per scenario and arm. The line protocol accepts one current
// packet at a time. This worker has no file input or provider registration.
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';

import 'probe.dart';
import 'transport.dart';

class ArchiveReader implements ContextEvidenceReader {
  ArchiveReader(this.store);
  final MemoryStore store;

  @override
  Future<int> version() => store.sequence;

  @override
  Future<bool> isEligible(ContextSourceRef ref) async {
    final head = await store.readSource(ref.sourceId);
    if (head?.state != SourceState.active) return false;
    if (head!.input.revision == ref.revision) return true;
    return ref.historical &&
        (await store.readSource(ref.sourceId, revision: ref.revision))?.state ==
            SourceState.active;
  }

  @override
  Future<String?> readExcerpt(ContextSourceRef ref) async => null;
}

SourceRef span(Wire source) => SourceRef(
  sourceId: source['id'] as String,
  revision: source['revision'] as int,
  startUtf16: 0,
  endUtf16: (source['text'] as String).length,
);

class FixtureArchive {
  final store = MemoryStore.inMemory(clock: () => DateTime.utc(2026, 1, 1));
  final pageOrigins = <(String, int), List<Object?>>{};
  Map<String, Wire> _frontier = {};

  Future<Wire> apply(Iterable<Wire> sources) async {
    final next = {for (final source in sources) source['id'] as String: source};
    final previous = _frontier;
    for (final id in previous.keys.where((id) => !next.containsKey(id))) {
      await store.deleteSource(id, operationId: 'delete-$id');
    }
    for (final source in next.values) {
      final id = source['id'] as String;
      final revision = source['revision'] as int;
      if (previous[id]?['revision'] == revision) {
        if (jsonEncode(previous[id]) != jsonEncode(source)) {
          throw StateError('Changed fixture without a revision');
        }
        continue;
      }
      final date = DateTime.utc(2026, 1, source['at'] as int);
      final meetingId = 'meeting-$id';
      final input = SourceInput(
        eventId: 'source-$id-$revision',
        sourceId: id,
        revision: revision,
        kind: SourceKind.transcript,
        content: source['text'] as String,
        meetingId: meetingId,
        recordedAt: date,
        ingestedAt: date,
        finalized: true,
        reason: revision > 1 ? 'Fixture correction' : null,
      );
      if (previous.containsKey(id)) {
        await store.ingest(input);
      } else {
        await store.ingestMeetingSource(
          Meeting(
            id: meetingId,
            title: source['meeting'] as String,
            startedAt: date,
            timezone: 'UTC',
          ),
          input,
        );
      }
      final seed = await MemoryRun.start(store, runId: 'seed-$id-$revision');
      final pageId = 'page-$id';
      try {
        await seed.readSource(id);
        await seed.readPage(pageId);
        final topics = (source['topics'] as List).join(', ');
        await seed.commit(
          operationId: 'publish-$id-$revision',
          pages: [
            PageDraft(
              id: pageId,
              title: "${source['project']} | ${source['meeting']} | $topics",
              kind: 'meeting_account',
              reason: 'Seed a metadata-only fixture notebook',
              blocks: [
                MemoryBlock(
                  id: 'topics',
                  heading: 'Topics',
                  body: topics,
                  evidence: [span(source)],
                ),
              ],
            ),
          ],
        );
      } finally {
        await seed.finish();
      }
      final page = (await store.readNotebookPage(pageId))!;
      pageOrigins[(pageId, page.revision)] = origin(
        object(span(source).toJson()),
      );
    }
    _frontier = next;

    // Independent host probes check actual source heads, exact passage access
    // and notebook invalidation before the dispatch under test.
    final active = <Wire>[];
    final invalidated = <Wire>[];
    for (final source in next.values) {
      final ref = span(source);
      final head = await store.readSource(ref.sourceId);
      final passage = await store.readCitedPassage(ref);
      final page = await store.readNotebookPage('page-${ref.sourceId}');
      if (head?.input.revision != ref.revision ||
          passage?.text != source['text'] ||
          pageOrigins[(page?.pageId, page?.revision)]?.join('/') !=
              [ref.sourceId, ref.revision].join('/')) {
        throw StateError('Runtime source/page did not match visible snapshot');
      }
      active.add({'source': ref.toJson(), 'page_revision': page!.revision});
    }
    for (final old in previous.values) {
      if (next[old['id']]?['revision'] == old['revision']) continue;
      final ref = span(old);
      final oldPage = pageOrigins.entries.singleWhere(
        (entry) =>
            entry.value.join('/') == [ref.sourceId, ref.revision].join('/'),
      );
      final passage = await store.readCitedPassage(ref);
      final page = await store.readNotebookPage(
        oldPage.key.$1,
        revision: oldPage.key.$2,
      );
      if (passage != null) {
        throw StateError('Superseded/deleted exact original still readable');
      }
      final headPage = await store.readNotebookPage(oldPage.key.$1);
      if (headPage?.revision == oldPage.key.$2) {
        throw StateError('Superseded/deleted page still readable as the head');
      }
      invalidated.add({
        'source': ref.toJson(),
        'current_citation_read': false,
        'notebook_head_is_old': false,
        'explicit_old_notebook_read': page != null,
        if (page != null) 'explicit_old_notebook_health': page.health.name,
      });
    }
    return {
      'active': active,
      'invalidated': invalidated,
      'sequence': await store.sequence,
    };
  }
}

Future<void> main() async {
  final archive = FixtureArchive();
  final chat = ChatStore.inMemory();
  final ai = Genkit(isDevEnv: false, promptDir: null);
  final checkpointOrigins = <String, List<List<Object?>>>{};
  late OfflineTurn turn;
  ModelRef<dynamic> model(String role) => ai.defineModel(
    name: 'offline-$role',
    fn: (request, _) async {
      try {
        return turn.dispatch(role, request);
      } catch (error, stack) {
        stderr.writeln('$role dispatch: $error\n$stack');
        rethrow;
      }
    },
  );
  ModelCapabilities capabilities(ModelRef<dynamic> model) => ModelCapabilities(
    modelName: model.name,
    locality: ModelLocality.synthetic,
    toolCalling: true,
    maxContextCharacters: 12000,
  );
  final child = model('investigator');
  final parent = model('assistant');
  final assistant = AssistantAgent(
    ai: ai,
    model: parent,
    capabilities: capabilities(parent),
    memory: MemoryAgent(
      ai: ai,
      model: child,
      capabilities: capabilities(child),
      boundedPassages: true,
    ),
  );
  try {
    final writer = await chat.acquireWriter('offline');
    await chat.createConversation(
      writer,
      conversationId: 'conversation',
      branchId: 'branch',
      title: 'Fixture scenario',
    );
    await for (final line
        in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
      final packet = object(jsonDecode(line));
      final storeAudit = await archive.apply(objects(packet['sources']));
      final id = 'turn-${packet['turn']}';
      final question = packet['question'] as String;
      await chat.submit(
        writer,
        branchId: 'branch',
        expectedVersion: (await chat.branchHead('branch')).version,
        submissionId: 'submission-$id',
        runId: id,
        text: question,
      );
      await chat.startRun(writer, id);
      final context = await ChatContextAssembler(
        chat,
        decodeAnswer: HistoricalAnswer.decodeInvestigation,
        evidenceReader: ArchiveReader(archive.store),
      ).assemble(writer: writer, branchId: 'branch', runId: id);

      final hasCheckpoints = context.history.any(
        (h) => h.investigationCheckpoints.isNotEmpty,
      );
      if (hasCheckpoints != (packet['mode'] == 'continued') ||
          jsonEncode(context.history.map((h) => h.request.text).toList()) !=
              jsonEncode(packet['prior_questions'])) {
        throw StateError('Portable dialogue/checkpoint mismatch');
      }
      turn = OfflineTurn(packet, archive.pageOrigins, checkpointOrigins);
      final budget = RequestBudget(
        maxModelCalls: object(packet['budget'])['requests'] as int,
        maxToolCalls: 90,
      );
      final result = await assistant.run(
        query: question,
        store: archive.store,
        chatContext: context,
        identities: (i) =>
            DelegationIds(runId: '$id-child-$i', operationId: '$id-op-$i'),
        allowUpdates: false,
        allowedLocalities: {ModelLocality.synthetic},
        budget: budget,
        maxContextCharacters: 12000,
      );
      if (!result.succeeded ||
          turn.requests.length != budget.modelCalls ||
          result.modelCalls != budget.modelCalls ||
          result.encodingCalls != 0) {
        throw StateError('Runtime failed at $id: ${result.failure}');
      }
      turn.verifyComplete(budget.toolCalls);
      final answer = result.answer!;
      final refs = answer.evidence.map((ref) => ref.toJson()).toList();
      final saved = packet['retain_checkpoint'] == true
          ? result.investigationCheckpoints
          : const <String>[];
      for (final encoded in saved) {
        final checkpoint = object(jsonDecode(encoded));
        checkpointOrigins[checkpoint['id'] as String] = objects(
          checkpoint['checked'],
        ).map((row) => origin(object(row['ref']))).toList();
      }
      await archive.store.withRunPublicationFence(
        () => chat.completeText(writer, id, [
          jsonEncode({
            'version': 2,
            'text': answer.text,
            'evidence': [
              for (final ref in refs) {'type': 'source', ...ref},
            ],
            'internalOperations': result.internalOperations,
            'investigationCheckpoints': saved,
          }),
        ], isCancelled: () => false),
        expectedSequence: storeAudit['sequence'] as int,
        expectedPolicy: await archive.store.policyVersion,
      );
      stdout.writeln(
        jsonEncode({
          for (final key in ['case', 'turn', 'arm', 'mode', 'snapshot'])
            key: packet[key],
          'requests': turn.requests,
          'answer': {
            'text': answer.text,
            'citations': refs.map(exactRef).toList(),
          },
          'runtime': {
            'model_calls': result.modelCalls,
            'tool_calls': result.toolCalls,
            'internal_operations': result.internalOperations,
            'peak_context_utf16': result.peakContextCharacters,
            'checkpoints_created': result.investigationCheckpoints.length,
            'checkpoints_saved': saved.length,
            'delegations': turn.delegations,
            'store': storeAudit,
            'prior_dialogue': [for (final h in context.history) h.toJson()],
          },
        }),
      );
      await stdout.flush();
    }
  } finally {
    await ai.shutdown();
    await chat.close();
    await archive.store.close();
  }
}

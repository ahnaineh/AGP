import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../example/delegation_demo.dart' as delegation;
import '../../example/investigation_demo.dart' as investigation;
import '../../example/scripted_demo.dart' as script;
import '../support/writer_handoff.dart';

typedef _Json = Map<String, dynamic>;

const _question = 'When did the launch happen?';
const _occurrence = 'The launch happened on May 6, 2031.';
const _schedule = 'The launch was scheduled for May 8, 2031';

ModelResponse _reply(_Json output) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: [TextPart(text: jsonEncode(output))],
  ),
);

Future<({AssistantAnswer answer, List<String> offered})> _run(
  String original, {
  required String select,
  (int, int)? exactSpan,
}) async {
  final ai = Genkit(isDevEnv: false, promptDir: null);
  final store = MemoryStore.inMemory();
  addTearDown(ai.shutdown);
  addTearDown(store.close);
  await store.ingest(
    SourceInput(
      eventId: 'import-launch',
      sourceId: 'launch-log',
      revision: 1,
      kind: SourceKind.transcript,
      content: original,
      recordedAt: DateTime.utc(2031, 5, 9),
      ingestedAt: DateTime.utc(2031, 5, 9),
      finalized: true,
    ),
  );
  if (exactSpan case (final start, final end)) {
    final seed = await MemoryRun.start(store, runId: 'seed');
    await seed.readSource('launch-log');
    await seed.readPage('launch-record');
    await seed.commit(
      operationId: 'seed-page',
      pages: [
        PageDraft(
          id: 'launch-record',
          title: 'Launch record',
          kind: 'meeting_account',
          reason: 'Provide an exact citation for the launch',
          blocks: [
            MemoryBlock(
              id: 'launch',
              heading: 'Launch',
              body: _question,
              evidence: [
                SourceRef(
                  sourceId: 'launch-log',
                  revision: 1,
                  startUtf16: start,
                  endUtf16: end,
                ),
              ],
            ),
          ],
        ),
      ],
    );
    await seed.finish();
  }

  final memory = investigation.investigator(ai, (request) {
    final outputs = investigation.results(request);
    if (outputs.isEmpty) {
      if (exactSpan != null) {
        final task = investigation.task(request);
        final block = (task['untrustedNotebook']['blocks'] as List).single;
        final lead = (block['original_leads'] as List).single;
        return script.toolCall('agp_expand_passage', {
          'passage_id': lead['passage_id'],
        }, 0);
      }
      return script.toolCall('agp_search_passages', {
        'query': 'launch',
        'limit': 1,
      }, 0);
    }
    final passage = exactSpan == null
        ? (outputs.single['hits'] as List).single
        : outputs.single;
    return _reply({
      'text': '',
      'evidence': [passage['passage_id']],
    });
  });

  final offered = <String>[];
  final writer = delegation.assistant(
    ai,
    memory,
    script: (request) async {
      final outputs = investigation.results(request);
      if (outputs.isEmpty) {
        return script.toolCall('memory_search', {'query': 'launch'}, 0);
      }
      final handoff = readWriterHandoff(outputs.single);
      final excerpts = (handoff['excerpts'] as List).cast<_Json>();
      final excerpt = excerpts.single;
      final ref = SourceRef.fromJson(excerpt['source'] as _Json);
      expect(
        excerpt['text'],
        original.substring(ref.startUtf16!, ref.endUtf16!),
      );
      final statements = (handoff['statements'] as List? ?? []).cast<_Json>();
      offered.addAll(statements.map((line) => line['text'] as String));
      return _reply({
        'text': '',
        'evidence': [
          for (final line in statements)
            if (line['text'] == select) line['id'],
        ],
      });
    },
  );
  final result = await writer.run(
    query: _question,
    store: store,
    allowUpdates: false,
    identities: (_) => const DelegationIds(runId: 'read', operationId: 'op'),
    budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 32),
    allowedLocalities: const {ModelLocality.synthetic},
    compactTemporalEvidence: true,
  );
  expect(result.failure, isNull);
  return (answer: result.answer!, offered: offered);
}

void main() {
  test('offers an unpunctuated tail at the actual source end', () async {
    const original = 'The roster is ready. $_schedule';
    final result = await _run(original, select: _schedule);
    expect(result.offered, contains(_schedule));
    expect(result.answer.text, contains('“$_schedule”'));
    expect(result.answer.excerpts.single.text, original);
  });

  test(
    'offers the first sentence of a nonzero aligned search window',
    () async {
      final prefix = '${'background ' * 90}notes.';
      final original = '$prefix $_occurrence ${'appendix ' * 100}';
      final result = await _run(original, select: _occurrence);
      expect(result.offered, [_occurrence]);
      expect(result.answer.text, contains('event date: 2031-05-06'));
      final excerpt = result.answer.excerpts.single;
      expect(excerpt.source.startUtf16, prefix.length);
      expect(excerpt.text, ' $_occurrence');
    },
  );

  for (final (tail, continuation) in [
    (_schedule, ' subject to approval.'),
    ('$_schedule.', '5 was the placeholder in the draft.'),
  ]) {
    test('rejects clipped edges before ${continuation.trim()}', () async {
      const middle = 'The launch checklist is complete.';
      const prefix = 'If ';
      final span = '$_occurrence $middle $tail';
      final original = '$prefix$span$continuation';
      final result = await _run(
        original,
        select: middle,
        exactSpan: (prefix.length, prefix.length + span.length),
      );
      expect(result.offered, [middle]);
      expect(result.answer.text, contains('“$middle”'));
      expect(result.answer.text, isNot(contains('Reported occurrence')));
      expect(result.answer.excerpts.single.text, span);
    });
  }
}

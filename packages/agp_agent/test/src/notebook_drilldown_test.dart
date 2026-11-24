import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../example/delegation_demo.dart' as demo;
import '../../example/investigation_demo.dart' show task;
import '../../example/scripted_demo.dart' show toolCall;

typedef Json = Map<String, dynamic>;

const _question =
    'Why did we pause the Cedar East opening, and did that decision stick?';
const _exactQuestion = 'What check used Cedar East opening code AX-732?';
const _discussion = 'For the eastern branch, keep "Blue Lantern" on standby.';
const _qualification =
    'That restriction only applies while the door sensor fails the wet-weather retest.';
const _clearance = 'At the eastern branch, "Blue Lantern" is cleared for opening.';
const _retest = 'The wet-weather retest passed.';
const _reversal = '$_clearance $_retest';
const _distractor = 'At the western branch, "Blue Lantern" stays on standby.';
const _corrected =
    'We had to pause the Cedar East opening because of a broken hinge, which was repaired.';
const _exact = 'The Cedar East opening code AX-732 was the hinge check.';
const _summary = 'The Cedar East opening remains on pause.';
const _qualificationCue = 'only applies';
const _reversalCue = 'cleared for opening';

enum _Case { current, stale, exact }

void main() {
  // Set only when replaying a disposable source copy with the automatic
  // opening disabled. Model policy and test inputs are identical in both arms.
  final ablation = Platform.environment['AGP_NOTEBOOK_OPENING_ABLATION'] == '1';

  for (final scenario in _Case.values) {
    test('ordinary chat investigates the ${scenario.name} case', () async {
      final store = MemoryStore.inMemory();
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(store.close);
      addTearDown(ai.shutdown);
      final originals = await _seed(store, corrected: scenario == _Case.stale);
      final question = scenario == _Case.exact ? _exactQuestion : _question;
      final calls = <String>[];
      final opened = <Json>[];
      final evidenceForWriter = <Json>[];
      final memoryModel = ai.defineModel(
        name: 'investigator',
        fn: (request, _) async =>
            _investigate(task(request), _results(request), calls, opened),
      );
      final memory = MemoryAgent(
        ai: ai,
        model: memoryModel,
        boundedPassages: true,
        primeDecisionSearch: true,
        capabilities: ModelCapabilities(
          modelName: memoryModel.name,
          locality: ModelLocality.synthetic,
          toolCalling: true,
          maxContextCharacters: 32000,
        ),
      );
      final assistant = demo.assistant(
        ai,
        memory,
        script: (request) async {
          final outputs = _results(request);
          if (outputs.isEmpty) {
            return toolCall('memory_search', {'query': question}, 0);
          }
          final handoff = outputs.single;
          evidenceForWriter.addAll((handoff['excerpts'] as List).cast<Json>());
          final statements = (handoff['statements'] as List).cast<Json>();
          return _answer(handoff['text'] as String, [
            for (final statement in statements)
              if (_lines(
                handoff['text'] as String,
              ).any((line) => line.contains(statement['text'] as String)))
                statement['id'],
          ]);
        },
      );
      final result = await assistant.run(
        query: question,
        store: store,
        identities: (i) =>
            DelegationIds(runId: 'chat-$i', operationId: 'operation-$i'),
        allowUpdates: false,
        allowedLocalities: {ModelLocality.synthetic},
        budget: RequestBudget(maxModelCalls: 8, maxToolCalls: 100),
      );

      expect(result.failure, isNull);
      final answer = result.answer!;
      final expected = switch (scenario) {
        _Case.current => [_qualification, _reversal],
        _Case.stale => [_corrected],
        _Case.exact => [_exact],
      };
      if (scenario == _Case.current) {
        // The notebook mentions Cedar East. The two originals only name
        // Blue Lantern and a branch. The notebook cannot prove the alias.
        expect(answer.text, contains('couldn’t verify'));
        expect(answer.text, contains('Cedar East'));
        expect(answer.text, isNot(contains(_clearance)));
      } else {
        expect(answer.text, expected.single);
      }
      expect(answer.text, isNot(contains('western branch')));
      expect(answer.text, isNot(contains(_summary)));
      expect(evidenceForWriter, hasLength(expected.length));
      expect(answer.excerpts, hasLength(scenario == _Case.current ? 0 : expected.length));
      for (final excerpt in answer.excerpts) {
        final ref = excerpt.source;
        expect(
          excerpt.text,
          originals[(ref.sourceId, ref.revision)]!.substring(
            ref.startUtf16!,
            ref.endUtf16!,
          ),
        );
      }
      final sourceIds = answer.evidence.map((ref) => ref.sourceId).toList();
      expect(
        sourceIds,
        unorderedEquals(switch (scenario) {
          _Case.current => <String>[],
          _Case.stale => ['planning'],
          _Case.exact => ['checks'],
        }),
      );
      if (scenario == _Case.stale) {
        expect(answer.evidence.single.revision, 2);
      }
      final scriptedCalls = switch (scenario) {
        _Case.current when ablation => [
          'open lead',
          'expand nearby',
          'search outside',
        ],
        _Case.current => ['search outside'],
        _Case.stale => ['search originals'],
        _Case.exact => ['literal lookup', 'open ranked source'],
      };
      expect(calls, scriptedCalls);
      final autoOpened = scenario == _Case.current && !ablation;
      expect(opened, hasLength(autoOpened ? 1 : 0));
      if (autoOpened) {
        final window = opened.single;
        expect(window['source']['id'], 'planning');
        expect(window['start_utf16'] as int, greaterThan(30000));
        expect(window['text'], contains(_qualification));
      }
      print(
        jsonEncode({
          'case': scenario.name,
          'auto_opened': opened.length,
          'calls': calls,
          'model_calls': result.modelCalls,
          'tool_calls': result.toolCalls,
          'internal_operations': result.internalOperations,
          'writer_spans': [
            for (final excerpt in evidenceForWriter) excerpt['source'],
          ],
          'released': [for (final ref in answer.evidence) ref.toJson()],
        }),
      );
    });
  }
}

ModelResponse _investigate(
  Json payload,
  List<Json> outputs,
  List<String> calls,
  List<Json> opened,
) {
  ModelResponse call(String label, String tool, Json input) {
    calls.add(label);
    return toolCall(tool, input, outputs.length);
  }

  ModelResponse finish(List<(Json, String)> findings) => _answer(
    findings.map((item) => item.$2).join('\n'),
    findings.map((item) => item.$1['passage_id']).toList(),
  );

  final question = payload['originalQuestion'] as String;
  final initial = payload['untrustedNotebookOriginal'] as Json?;
  final notebook = payload['untrustedNotebook'] as Json;
  if (outputs.isEmpty && initial != null) opened.add(initial);
  final identifier = RegExp(r'\b[A-Z]+-\d+\b').firstMatch(question)?.group(0);
  if (identifier != null) {
    expect(notebook['blocks'], isNotEmpty);
    if (outputs.isEmpty) {
      return call('literal lookup', 'agp_find_sources', {'query': identifier});
    }
    if (outputs.length == 1) {
      final source = (outputs.single['sources'] as List).cast<Json>().single;
      return call('open ranked source', 'agp_expand_passage', {
        'passage_id': source['passage_id'],
      });
    }
    final original = outputs.last;
    return finish([(original, _line(original, identifier))]);
  }

  final anchor =
      initial ??
      outputs.reversed
          .where((output) => output.containsKey('passage_id'))
          .firstOrNull;
  if (anchor == null) {
    final blocks = (notebook['blocks'] as List).cast<Json>();
    final note = blocks
        .where((block) => _containsTerms(question, block['body'] as String))
        .firstOrNull;
    final lead = (note?['original_leads'] as List?)?.cast<Json>().firstOrNull;
    if (lead != null && outputs.isEmpty) {
      return call('open lead', 'agp_expand_passage', {
        'passage_id': lead['passage_id'],
      });
    }
    if (outputs.isEmpty) {
      return call('search originals', 'agp_search_passages', {
        'query': question,
      });
    }
    final hits = (outputs.last['hits'] as List).cast<Json>();
    final hit = hits.firstWhere(
      (hit) => _containsTerms(question, hit['text'] as String),
    );
    return finish([(hit, (hit['text'] as String).trim())]);
  }

  if (!(anchor['text'] as String).contains(_qualificationCue)) {
    return call('expand nearby', 'agp_expand_passage', {
      'passage_id': anchor['passage_id'],
      'direction': 'around',
    });
  }

  final localWording = RegExp(
    r'\b(\w+ branch)[^\n]*"([^"]+)"',
  ).firstMatch(anchor['text'] as String)!;
  if (!outputs.any((output) => output.containsKey('hits'))) {
    return call('search outside', 'agp_search_passages', {
      'query': '${localWording[2]} ${localWording[1]}',
      'outside_passage_id': anchor['passage_id'],
    });
  }

  final hits = (outputs.last['hits'] as List).cast<Json>();
  expect(
    hits.any((hit) => (hit['text'] as String).contains('western branch')),
    isTrue,
  );
  final changed = hits.firstWhere((hit) {
    final text = hit['text'] as String;
    return text.contains(localWording[1]!) && text.contains(_reversalCue);
  });
  return finish([
    (anchor, _line(anchor, _qualificationCue)),
    (changed, _line(changed, _reversalCue)),
  ]);
}

List<Json> _results(ModelRequest request) => [
  for (final message in request.messages.where((m) => m.role == Role.tool))
    switch (message.content.single.toolResponse!.output) {
      final Json result => result,
      final List<Object?> sources => {'sources': sources},
      _ => throw StateError('Unexpected tool output'),
    },
];

List<String> _lines(String text) =>
    text.split('\n').map((line) => line.trim()).toList();

String _line(Json passage, String marker) => _lines(
  passage['text'] as String,
).singleWhere((line) => line.contains(marker));

bool _containsTerms(String question, String text) =>
    question
        .toLowerCase()
        .split(RegExp(r'\W+'))
        .where((word) => word.length >= 5 && text.toLowerCase().contains(word))
        .toSet()
        .length >=
    2;

ModelResponse _answer(String text, List<Object?> evidence) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: [
      TextPart(text: jsonEncode({'text': text, 'evidence': evidence})),
    ],
  ),
);

Future<Map<(String, int), String>> _seed(
  MemoryStore store, {
  required bool corrected,
}) async {
  final originals = <(String, int), String>{};
  Future<void> ingest(
    String id,
    int day,
    String text, {
    int revision = 1,
  }) async {
    originals[(id, revision)] = text;
    await store.ingest(
      SourceInput(
        eventId: '$id-event-$revision',
        sourceId: id,
        revision: revision,
        kind: SourceKind.transcript,
        content: text,
        recordedAt: DateTime.utc(2026, 9, day),
        ingestedAt: DateTime.utc(2026, 9, day + revision),
        finalized: true,
        reason: revision == 1 ? null : 'Correct the transcription',
      ),
    );
  }

  final filler =
      'Mia: Review the inventory and confirm the storage checklist.\n' * 580;
  final transcript = '$filler$_discussion\n$_qualification\n$filler';
  await ingest('planning', 1, transcript);
  await ingest('clearance', 2, _reversal);
  await ingest('parallel', 3, _distractor);
  await ingest('checks', 4, _exact);

  final writer = await MemoryRun.start(store, runId: 'publish-account');
  await writer.readSource('planning');
  await writer.readPage('opening-notes');
  await writer.commit(
    operationId: 'publish-opening-notes',
    pages: [
      PageDraft(
        id: 'opening-notes',
        title: 'Branch opening',
        kind: 'meeting_account',
        reason: 'Summarize the opening discussion',
        blocks: [
          MemoryBlock(
            id: 'opening-status',
            heading: 'Cedar East opening pause',
            body: _summary,
            evidence: [
              SourceRef(
                sourceId: 'planning',
                revision: 1,
                startUtf16: filler.length,
                endUtf16: filler.length + _discussion.length,
              ),
            ],
          ),
        ],
      ),
    ],
  );
  await writer.finish();
  if (corrected) await ingest('planning', 1, _corrected, revision: 2);
  return originals;
}

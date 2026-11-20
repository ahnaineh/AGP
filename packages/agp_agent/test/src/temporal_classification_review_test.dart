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

const _occurrence = 'The launch happened on May 6, 2031.';
const _limit = 'I couldn’t verify that the event happened';
const _conflict = 'The available original reports disagree';

ModelResponse _reply(_Json output) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: [TextPart(text: jsonEncode(output))],
  ),
);

Future<AssistantAnswer> _release(
  List<String> originals,
  String selected, {
  String question = 'When did the launch happen?',
  List<String> alsoSelected = const [],
}) async {
  final ai = Genkit(isDevEnv: false, promptDir: null);
  final store = MemoryStore.inMemory();
  addTearDown(ai.shutdown);
  addTearDown(store.close);
  for (final (index, original) in originals.indexed) {
    await store.ingest(
      SourceInput(
        eventId: 'review-import-$index',
        sourceId: 'review-source-$index',
        revision: 1,
        kind: SourceKind.transcript,
        content: original,
        recordedAt: DateTime.utc(2040, 6, index + 1),
        ingestedAt: DateTime.utc(2040, 6, index + 1),
        finalized: true,
      ),
    );
  }
  final memory = investigation.investigator(ai, (request) {
    final outputs = investigation.results(request);
    if (outputs.isEmpty) {
      return script.toolCall('agp_search_passages', {
        'query': 'launch',
        'limit': originals.length,
      }, 0);
    }
    final hits = (outputs.single['hits'] as List).cast<_Json>();
    expect(hits.map((hit) => hit['text']), unorderedEquals(originals));
    return _reply({
      'text': '',
      'evidence': [for (final hit in hits) hit['source']],
    });
  });
  final writer = delegation.assistant(
    ai,
    memory,
    script: (request) async {
      final outputs = investigation.results(request);
      if (outputs.isEmpty) {
        return script.toolCall('memory_search', {'query': 'launch'}, 0);
      }
      final handoff = readWriterHandoff(outputs.single);
      final statements = (handoff['statements'] as List).cast<_Json>();
      return _reply({
        'text': '',
        'evidence': [
          for (final quote in [selected, ...alsoSelected])
            statements.singleWhere((line) => line['text'] == quote)['id'],
        ],
      });
    },
  );
  final result = await writer.run(
    query: question,
    store: store,
    allowUpdates: false,
    identities: (_) => const DelegationIds(runId: 'read', operationId: 'op'),
    budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 32),
    allowedLocalities: const {ModelLocality.synthetic},
    compactTemporalEvidence: true,
  );
  expect(result.failure, isNull);
  return result.answer!;
}

void main() {
  test(
    'approval action dates do not establish authorized event dates',
    () async {
      const board = 'The board approved the launch on May 6, 2031.';
      const committee = 'The committee authorized the launch on May 7, 2031.';
      const question = 'What date was the launch authorized for?';
      final action = await _release(
        [board, committee],
        board,
        question: question,
      );
      expect(action.text, contains(board));
      expect(action.text, isNot(contains('authorized event date')));
      expect(action.text, isNot(contains('different authorized dates')));
      expect(action.excerpts.single.text, board);
    },
  );

  test(
    'an explicit event date can accompany a separate approval date',
    () async {
      const board = 'The board approved the launch on May 6, 2031.';
      const scheduled = 'The launch was approved for May 8, 2031.';
      final event = await _release(
        [board, scheduled],
        scheduled,
        question: 'What date was the launch authorized for?',
      );
      expect(event.text, contains('authorized event date: 2031-05-08'));
      expect(event.text, isNot(contains('different authorized dates')));
      expect(event.excerpts.single.text, scheduled);
    },
  );

  test(
    'a selected direct report releases with its immediate retraction',
    () async {
      const original = '$_occurrence That is incorrect.';
      final answer = await _release([original], _occurrence);
      expect(answer.text, contains('“$original”'));
      expect(answer.text, contains(_limit));
      expect(answer.text, isNot(contains('Reported occurrence')));
      expect(answer.excerpts.single.text, original);
    },
  );

  test('an affirmative clarification preserves the direct report', () async {
    const original = '$_occurrence To be clear, this was the public launch.';
    final answer = await _release([original], _occurrence);
    expect(
      answer.text,
      'Reported occurrence (event date: 2031-05-06): “$_occurrence”',
    );
  });

  test(
    'a retracted peer does not create an occurrence-date conflict',
    () async {
      const retracted =
          'The launch happened on May 7, 2031. That is incorrect.';
      final answer = await _release([_occurrence, retracted], _occurrence);
      expect(
        answer.text,
        startsWith('Reported occurrence (event date: 2031-05-06)'),
      );
      expect(answer.text, isNot(contains(_conflict)));
      expect(answer.excerpts.single.text, _occurrence);
    },
  );

  for (final quote in [
    'The launch never took place from 10:00 to 11:00 UTC.',
    'Suppose the launch happened on May 6, 2031.',
    'Imagine the launch happened on May 6, 2031.',
    'Assuming the launch happened on May 6, 2031.',
  ]) {
    test('retains the attributed excerpt for "$quote"', () async {
      final answer = await _release([quote], quote);
      expect(answer.text, startsWith('Original excerpt: “$quote”'));
      expect(answer.text, contains(_limit));
      expect(answer.text, isNot(contains('Reported occurrence')));
    });
  }

  test('weekday reports answer about two independent events', () async {
    const positive = 'Alice: The beacon launch occurred on Thursday.';
    const negative = 'Marek: The balloon launch did not happen on Thursday.';
    final answer = await _release(
      [positive, negative],
      positive,
      alsoSelected: [negative],
      question:
          'Did the beacon launch or the balloon launch happen on Thursday?',
    );
    expect(answer.text, contains('Reported occurrence: “$positive”'));
    expect(answer.text, contains('“$negative”'));
    expect(answer.text, isNot(contains(_limit)));
    expect(answer.text, isNot(contains(_conflict)));
    expect(
      answer.excerpts.map((excerpt) => excerpt.text),
      unorderedEquals([positive, negative]),
    );
  });

  test('a reported weekday does not establish a full date', () async {
    const report = 'The launch was held on Saturday.';
    final answer = await _release([report], report);
    expect(answer.text, startsWith('Reported occurrence: “$report”'));
    expect(answer.text, contains('I couldn’t verify a full date'));
    expect(answer.text, isNot(contains(_limit)));
  });

  test('a weekday report does not bypass a local retraction', () async {
    const report = 'The launch took place on Sunday.';
    const original = '$report That is incorrect.';
    final answer = await _release([original], report);
    expect(answer.text, contains('Original excerpt: “$original”'));
    expect(answer.text, contains(_limit));
  });

  test('weekday-specific denial preserves its scope', () async {
    const report = 'The launch took place on Monday.';
    const denial = 'The launch did not take place on Wednesday.';
    final answer = await _release([report, denial], report);
    expect(answer.text, startsWith('Reported occurrence: “$report”'));
    expect(answer.excerpts.single.text, report);
  });

  test('same-event weekday reports can disagree about occurrence', () async {
    const report = 'The launch took place on Wednesday.';
    const denial = 'The launch did not take place on Wednesday.';
    final answer = await _release([report, denial], report);
    expect(answer.text, startsWith(_conflict));
    expect(
      answer.excerpts.map((excerpt) => excerpt.text),
      unorderedEquals([report, denial]),
    );
  });

  test('an affirmative timed occurrence still releases', () async {
    const quote = 'The launch took place from 10:00 to 11:00 UTC.';
    final answer = await _release([quote], quote);
    expect(answer.text, startsWith('Reported occurrence: “$quote”'));
    expect(answer.text, isNot(contains(_limit)));
  });

  for (final denial in [
    'The launch did not happen on May 6, 2031.',
    'Alice: The launch did not happen.',
  ]) {
    test('includes the conflicting original "$denial"', () async {
      final answer = await _release([_occurrence, denial], _occurrence);
      expect(answer.text, startsWith(_conflict));
      expect(answer.text, contains(_occurrence));
      expect(answer.text, contains(denial));
      expect(
        answer.excerpts.map((excerpt) => excerpt.text),
        unorderedEquals([_occurrence, denial]),
      );
    });
  }

  test('an immediately retracted denial no longer conflicts', () async {
    const denial = 'The launch did not happen.';
    const correction = 'That is incorrect.';
    const original = '$denial $correction $_occurrence';
    final report = await _release([original], _occurrence);
    expect(report.text, startsWith('Reported occurrence'));
    expect(report.text, isNot(contains(_conflict)));
    final retraction = await _release([original], denial);
    expect(retraction.text, contains('“$denial $correction”'));
    expect(retraction.text, isNot(contains(_conflict)));
  });

  test('a denial on a different date does not contradict the report', () async {
    const denial = 'The launch did not happen on May 7, 2031.';
    final answer = await _release([_occurrence, denial], _occurrence);
    expect(
      answer.text,
      startsWith('Reported occurrence (event date: 2031-05-06)'),
    );
    expect(answer.excerpts.single.text, _occurrence);
  });

  test('a hypothetical label is not treated as a speaker', () async {
    const hypothetical = 'Hypothetical: The launch did not happen.';
    final answer = await _release([_occurrence, hypothetical], _occurrence);
    expect(
      answer.text,
      startsWith('Reported occurrence (event date: 2031-05-06)'),
    );
    expect(answer.excerpts.single.text, _occurrence);
  });
}

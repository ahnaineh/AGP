import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart' show call, message, offlineProvider;

typedef Json = Map<String, dynamic>;

const _first = 'When did the HarborPulse demonstration happen?';
const _question = 'Was that the original target?';
const _query = 'original target HarborPulse demonstration';
const _source = 'harborpulse-full-original';
const _account = 'meeting-account:$_source';

List<Json> _objects(Object? value) => (value as List).cast<Json>();

Future<void> _seed(Directory directory, Json prior) async {
  final desktop = await DesktopController.open(directory);
  try {
    expect(desktop.turns, isEmpty);
  } finally {
    await desktop.close();
  }
  final store = ChatStore.open(File('${directory.path}/chat.sqlite'));
  try {
    final writer = await store.acquireWriter('seed-writer');
    const runId = 'seeded-first-turn';
    await store.submit(
      writer,
      branchId: DesktopController.branch,
      expectedVersion: (await store.branchHead(DesktopController.branch))
          .version,
      submissionId: 'seeded-first-submission',
      runId: runId,
      text: prior['question'] as String,
    );
    await store.startRun(writer, runId);
    if (prior['answer'] case final Json answer) {
      expect(answer, isNot(contains('investigationCheckpoints')));
      await store.appendText(writer, runId, jsonEncode(answer));
    }
    await store.finish(
      writer,
      runId,
      RunStatus.values.byName(prior['status'] as String),
      reason: prior['reason'] as String,
    );
  } finally {
    await store.close();
  }
}

Future<(int, int)> _verifyArchive(
  DesktopController desktop,
  String original,
) async {
  final archive = await desktop.memory.observeRun(() async {
    final source = (await desktop.memory.readSource(_source))!;
    expect(source.input.content, original);
    expect(source.input.revision, 1);
    expect(source.state, SourceState.active);
    expect(source.generation, 1);
    final account = (await desktop.memory.readPage(_account))!;
    expect(account.revision, 1);
    expect(account.health.name, 'supported');
    expect(account.page, isNotNull);
  });
  expect(archive.policyVersion, 1);
  return (archive.sequence, archive.policyVersion);
}

Json _packet(Json item) => {'source': item['source'], 'text': item['text']};

class _Script {
  _Script(this.prior, this.recordedCalls, this.comparison) {
    client = MockClient.streaming((request, stream) async {
      try {
        final entered = clock.elapsedMicroseconds;
        final bytes = await stream.toBytes();
        expect(request is http.AbortableRequest, isTrue);
        expect(request.method, 'POST');
        expect(request.url, Uri.parse('https://api.openai.com/v1/responses'));
        expect(request.followRedirects, isFalse);
        expect(bytes.length, lessThanOrEqualTo(60000));
        expect(ordinal, lessThan(8));
        final raw = utf8.decode(bytes);
        expect(seen.add(raw), isTrue, reason: 'Duplicate dispatch');
        final requestBody = jsonDecode(raw) as Json;
        expect(requestBody['store'], isFalse);
        expect(requestBody['max_output_tokens'], 2048);
        expect(requestBody['model'], offlineProvider().modelId);
        expect(
          _objects(requestBody['tools']).map((tool) => tool['name']),
          everyElement(
            isIn({
              'memory_search',
              'agp_search_passages',
              'agp_expand_passage',
              'agp_find_sources',
              'agp_find_pages',
              'agp_read_page',
            }),
          ),
        );
        final input = _objects(requestBody['input']);
        final task = jsonDecode(
          input.lastWhere((entry) => entry['role'] == 'user')['content']
              as String,
        ) as Json;
        expect(task, isNot(contains('untrustedAvailableInvestigations')));
        expect(task, isNot(contains('untrustedInvestigationHints')));
        final outputs = [
          for (final item in input)
            if (item['type'] == 'function_call_output')
              jsonDecode(item['output'] as String) as Json,
        ];
        if (comparison != null) {
          await Future<void>.delayed(
            Duration(milliseconds: comparison!['delay_ms'] as int),
          );
        }
        final response = reply(ordinal++, task, outputs);
        final responseBytes = utf8.encode(
          jsonEncode({
            'status': 'completed',
            'model': requestBody['model'],
            'output': [response],
          }),
        );
        checks.add({
          'request_bytes': bytes.length,
          if (comparison != null)
            'contains_original_hits':
                task['untrustedInitialSearch'] != null ||
                outputs.any((o) => o.containsKey('hits')),
          'reply': response['name'] ?? 'selection',
        });
        timings.add({
          'fence_entered_us': fences[ordinal - 1],
          'mock_entered_us': entered,
          'mock_reply_ready_us': clock.elapsedMicroseconds,
        });
        return http.StreamedResponse(Stream.value(responseBytes), 200);
      } catch (error, stack) {
        failure = (error, stack);
        rethrow;
      }
    });
  }

  final Json prior;
  final Json? comparison;
  final List<Json>? recordedCalls;
  late final http.Client client;
  final clock = Stopwatch();
  final fences = <int>[];
  final timings = <Json>[];
  final checks = <Json>[];
  final seen = <String>{};
  (Object, StackTrace)? failure;
  int ordinal = 0;
  late Json priorWire;
  final retrieval = <Json>[];
  final writer = <Json>[];
  final selectedStatements = <String>[];

  Map<String, Object?> reply(int index, Json task, List<Json> results) {
    if (index == 0 || task.containsKey('currentQuestion')) {
      expect(task['currentQuestion'], _question);
      priorWire = _objects(task['untrustedPriorTurns']).single;
      expect(priorWire, {
        'sequence': 2,
        'question': _first,
        'status': prior['status'],
        if (prior['answer'] != null) 'answer': prior['answer']['text'],
      });
      expect(task['untrustedFollowUpToSequence'], priorWire['sequence']);
      if (index == 0) {
        expect(results, isEmpty);
        return call(
          'memory_search',
          recordedCalls?.first['arguments'] as Json? ?? {'query': _query},
          'delegate',
        );
      }

      final handoff = readWriterHandoff(results.single);
      writer.addAll(_objects(handoff['excerpts']).map(_packet));
      final cues = RegExp(
        r'\b(?:public|initial|tentative|site.walk|replac\w*|supersed\w*)\b',
        caseSensitive: false,
      );
      final selected = _objects(handoff['statements'])
          .where(
            (statement) =>
                (recordedCalls != null && comparison == null) ||
                cues.hasMatch(statement['text'] as String),
          )
          .take(6)
          .toList();
      expect(selected, isNotEmpty);
      selectedStatements.addAll(
        selected.map((entry) => entry['text'] as String),
      );
      return message(
        jsonEncode({
          'text': '',
          'evidence': selected.map((entry) => entry['id']).toList(),
        }),
      );
    }

    expect(task['originalQuestion'], _question);
    expect(task['untrustedPriorQuestion'], _first);
    expect(task, isNot(contains('untrustedPriorTurns')));
    if (task['untrustedInitialSearch'] case final Json initial) {
      results = [initial, ...results];
    }
    if (results.isEmpty) {
      return call(
        'agp_search_passages',
        recordedCalls?[1]['arguments'] as Json? ??
            {'query': _query, 'limit': 3},
        'search',
      );
    }
    final hits = _objects(results.first['hits']);
    if (results.length == 1) retrieval.addAll(hits.map(_packet));
    if (recordedCalls case final calls? when comparison == null) {
      if (results.length > 1) retrieval.add(_packet(results.last));
      if (results.length <= 2) {
        final rank = calls[results.length + 1]['rank'] as int;
        return call('agp_expand_passage', {
          'passage_id': hits[rank - 1]['passage_id'],
        }, 'open-${results.length}');
      }
      // The live trace ends here. Hand off both expanded originals by position.
      return message(
        jsonEncode({
          'text': '',
          'evidence': results
              .skip(1)
              .map((entry) => entry['citation_handle'])
              .toList(),
        }),
      );
    }
    final proposal = hits.singleWhere(
      (hit) => hit['discovery'] == 'possible_related_proposal',
    );
    final replacementCue = RegExp(
      r'\b(?:replac\w*|supersed\w*)\b',
      caseSensitive: false,
    );
    final replacement = hits.singleWhere(
      (hit) => replacementCue.hasMatch(hit['text'] as String),
    );
    final chosen = [proposal, replacement];
    if (comparison?['direct'] == true) {
      return message(
        jsonEncode({
          'text': '',
          'evidence': chosen.map((entry) => entry['passage_id']).toList(),
          'open_questions': ['event_year'],
        }),
      );
    }
    if (results.length > 1) retrieval.add(_packet(results.last));
    if (results.length <= chosen.length) {
      return call('agp_expand_passage', {
        'passage_id': chosen[results.length - 1]['passage_id'],
      }, 'open-${results.length}');
    }
    return message(
      jsonEncode({
        'text': '',
        'evidence': results
            .skip(1)
            .map((entry) => entry['citation_handle'])
            .toList(),
      }),
    );
  }
}

void main() {
  final staged = Platform.environment['AGP_SEEDED_FOLLOWUP'];
  test(
    'seeded HarborPulse original target through desktop reopen',
    () async {
      final directory = Directory(staged!);
      final data = Directory('${directory.path}/desktop');
      final original = await File('${directory.path}/original.txt')
          .readAsString();
      final prior = jsonDecode(
        await File('${directory.path}/prior.json').readAsString(),
      ) as Json;
      expect(prior['question'], _first);
      expect(prior['status'], anyOf('failed', 'succeeded'));
      await _seed(data, prior);

      final calls = File('${directory.path}/replay-calls.json');
      final options = File('${directory.path}/comparison.json');
      final comparison = await options.exists()
          ? jsonDecode(await options.readAsString()) as Json
          : null;
      final script = _Script(
        prior,
        await calls.exists()
            ? _objects(jsonDecode(await calls.readAsString()))
            : null,
        comparison,
      );
      addTearDown(script.client.close);
      late String journal;
      late (int, int) before;
      late String firstEncodedAnswer;
      var desktop = await DesktopController.open(data);
      try {
        final first = desktop.turns.single;
        expect(first.question, _first);
        expect(first.status.name, prior['status']);
        expect(first.reason, prior['reason']);
        expect(first.answer, prior['answer']);
        expect(first.partialEvidence, isEmpty);
        firstEncodedAnswer = first.encodedAnswer;
        expect(
          await desktop.chat.readPartialEvidence(
            branchId: DesktopController.branch,
            runId: first.runId,
          ),
          isNull,
        );
        before = await _verifyArchive(desktop, original);
        desktop.configure(offlineProvider());
        desktop.beforeProviderDispatch = () async {
          script.fences.add(script.clock.elapsedMicroseconds);
        };

        script.clock.start();
        await HttpOverrides.runZoned(
          () => desktop.ask(
            _question,
            client: script.client,
            primeDecisionSearch: comparison?['prime'] == true,
          ),
          createHttpClient: (_) =>
              throw StateError('Offline case forbids HTTP sockets'),
        );
        script.clock.stop();
        if (script.failure case (final error, final stack)) {
          Error.throwWithStackTrace(error, stack);
        }
        expect(
          script.ordinal,
          6 -
              (comparison?['prime'] == true ? 1 : 0) -
              (comparison?['direct'] == true ? 2 : 0),
        );
        expect(script.fences, hasLength(script.ordinal));
        expect(desktop.turns.map((turn) => turn.question), [_first, _question]);
        final followUp = desktop.turns.last;
        expect(followUp.status, RunStatus.succeeded, reason: followUp.reason);
        expect(followUp.runId, isNot(first.runId));
        journal = 'request-${followUp.runId}.jsonl';
      } finally {
        await desktop.close();
      }

      desktop = await DesktopController.open(data);
      try {
        expect(await _verifyArchive(desktop, original), before);
        expect(desktop.turns.map((turn) => turn.question), [_first, _question]);
        expect(desktop.turns.first.encodedAnswer, firstEncodedAnswer);
        final followUp = desktop.turns.last;
        expect(followUp.status, RunStatus.succeeded);
        final answer = followUp.answer!;
        final reopened = <Json>[];
        for (final raw in _objects(answer['evidence'])) {
          final ref = SourceRef.fromJson(raw);
          final saved = await readSavedExcerpt(desktop.memory, ref);
          expect(saved.newerRevision, isFalse);
          final packet = saved.excerpt.toJson();
          expect(script.writer, contains(equals(packet)));
          expect(
            packet['text'],
            original.substring(ref.startUtf16!, ref.endUtf16),
          );
          reopened.add(packet);
        }
        final journalFile = File('${data.path}/$journal');
        final journalRows = (await journalFile.readAsLines())
            .map((row) => jsonDecode(row) as Json)
            .toList();
        expect(
          journalRows.where((row) => row['event'] == 'admission'),
          hasLength(script.ordinal),
        );
        expect(
          journalRows
              .where((row) => row['event'] == 'outcome')
              .map((row) => row['status']),
          List.filled(script.ordinal, 'received'),
        );
        await File('${directory.path}/journal-name').writeAsString(journal);
        await File('${directory.path}/observed.json').writeAsString(
          jsonEncode({
            'evidence': {
              'prior_wire': script.priorWire,
              'retrieval': script.retrieval,
              'writer': script.writer,
              'reopened': reopened,
              'selected_statements': script.selectedStatements,
              'answer': answer['text'],
              'status': followUp.status.name,
              'dispatches': script.checks,
              'model_calls': answer['modelCalls'],
              'tool_calls': answer['toolCalls'],
              'internal_operations': answer['internalOperations'],
            },
            'timing': {
              'ask_elapsed_us': script.clock.elapsedMicroseconds,
              'dispatches': script.timings,
            },
          }),
        );
      } finally {
        await desktop.close();
      }
    },
    skip: staged == null
        ? 'Use eval/chronology/seeded_followup/run.py.'
        : false,
  );
}

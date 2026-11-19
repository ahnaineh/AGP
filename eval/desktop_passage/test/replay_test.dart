import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

typedef Json = Map<String, dynamic>;

const _model = 'offline-harborpulse-script';
const _receipt = 'Offline retrieval probe.';

class _NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw StateError('Use the offline mock client.');
}

Json? _task(String content, String question, {required bool writer}) {
  if (content == question) return null;
  final task = jsonDecode(content) as Json;
  expect(task[writer ? 'currentQuestion' : 'originalQuestion'], question);
  if (task.containsKey('untrustedPriorTurns')) {
    expect(task['untrustedPriorTurns'], isA<List<dynamic>>());
  }
  return task;
}

void main() {
  test('recognizes legacy, orientation-only and specialist task shapes', () {
    const question = 'Evaluate the test project.';
    expect(_task(question, question, writer: true), isNull);
    final orientation = _task(
      jsonEncode({
        'currentQuestion': question,
        'untrustedNotebookOrientation': <String, Object?>{},
      }),
      question,
      writer: true,
    );
    expect(orientation?['untrustedNotebookOrientation'], isA<Json>());
    expect(
      _task(
        jsonEncode({
          'currentQuestion': question,
          'untrustedPriorTurns': <Object?>[],
        }),
        question,
        writer: true,
      )?['untrustedPriorTurns'],
      isEmpty,
    );
    final child = _task(
      jsonEncode({
        'originalQuestion': question,
        'untrustedInitialSearch': {'hits': <Object?>[]},
      }),
      question,
      writer: false,
    );
    expect(child?['untrustedInitialSearch']['hits'], isEmpty);
  });

  test('replay the questions through the desktop controller', () async {
    final input = Platform.environment['HARBORPULSE_PACKET'];
    final output = Platform.environment['HARBORPULSE_TRACE'];
    if (input == null || output == null) {
      throw ArgumentError('Set HARBORPULSE_PACKET and HARBORPULSE_TRACE.');
    }
    final bytes = File(input).readAsBytesSync();
    final packet = jsonDecode(utf8.decode(bytes)) as Json;
    expect(packet.keys, unorderedEquals(['schema', 'sources', 'cases']));
    expect(packet['schema'], 'harborpulse-desktop-packet-v1');
    final disablePriming =
        Platform.environment['HARBORPULSE_DISABLE_PRIMING'] == '1';
    final scratch = await Directory(File(output).parent.path)
        .createTemp('desktop-profile-');
    addTearDown(() => scratch.delete(recursive: true));
    var desktop = await DesktopController.open(scratch);
    addTearDown(() => desktop.close());
    for (final source in (packet['sources'] as List<dynamic>).cast<Json>()) {
      expect(source.keys, unorderedEquals(['id', 'recorded_at', 'text']));
      final id = source['id'] as String;
      await desktop.importTranscript(
        meeting: Meeting(
          id: id,
          title: id,
          startedAt: DateTime.parse(source['recorded_at'] as String),
          timezone: 'UTC',
        ),
        sourceId: id,
        revision: 1,
        text: source['text'] as String,
      );
    }
    final sourceSequence = await desktop.memory.sequence;

    // SessionProvider requires a nonempty string. This inert protocol value
    // stays inside MockClient. The runner reads no credentials.
    desktop.configure(SessionProvider(LiveProvider.openai, _model, 'offline'));
    final rows = <Json>[];
    for (final row in (packet['cases'] as List<dynamic>).cast<Json>()) {
      expect(row.keys, unorderedEquals(['id', 'query']));
      final query = row['query'] as String;
      final script = _Script(query);
      final client = MockClient(script.respond);
      try {
        await HttpOverrides.runWithHttpOverrides(() async {
          if (disablePriming) {
            // The switch exists on the candidate only. Default arms use the
            // typed entry point so this test also compiles on older exports.
            await Function.apply(
              desktop.ask,
              [query],
              {#client: client, #primeDecisionSearch: false},
            );
          } else {
            await desktop.ask(query, client: client);
          }
        }, _NoNetwork());
      } finally {
        client.close();
      }
      final saved = desktop.turns.last;
      expect(saved.question, query);
      // An expectation failure in the mock can be translated into a provider
      // error by the runtime. Re-throw it here so a protocol drift fails replay.
      if (script.error case final error?) throw error;
      rows.add({
        'id': row['id'],
        'query': query,
        'status': saved.status.name,
        'failure': saved.reason.isEmpty ? null : saved.reason,
        'requests': script.requests,
        'request_bytes': script.requestBytes,
        'initial_search': script.initialSearch,
        'writer_excerpts': script.writerExcerpts,
        'search': script.search,
        'expansion': script.expansion,
        'child_evidence': script.childEvidence,
        'saved_answer': saved.answer,
      });
    }
    expect(await desktop.memory.sequence, sourceSequence);
    await desktop.close();
    desktop = await DesktopController.open(scratch);
    expect(desktop.turns.length, rows.length);
    for (final (index, saved) in desktop.turns.indexed) {
      final row = rows[index];
      expect(saved.question, row['query']);
      expect(saved.status.name, row['status']);
      expect(saved.answer, row['saved_answer']);
      final reopened = <Json>[];
      for (final raw in (saved.answer?['evidence'] as List<dynamic>? ?? [])) {
        final ref = SourceRef.fromJson(raw as Json);
        await desktop.inspectCitation(ref);
        final source = desktop.selectedSource!;
        expect(source.input.sourceId, ref.sourceId);
        expect(source.input.revision, ref.revision);
        reopened.add({
          'source': raw,
          if (ref.startUtf16 case final start?)
            'text': source.input.content.substring(start, ref.endUtf16!),
        });
      }
      row['reopened_citations'] = reopened;
    }
    final trace = {
      'schema': 'harborpulse-desktop-trace-v2',
      'priming_disabled': disablePriming,
      'route': 'desktop-bounded-passages',
      'source_sequence': sourceSequence,
      'packet_sha256': sha256.convert(bytes).toString(),
      'cases': rows,
    };
    final file = File(output)..createSync(exclusive: true);
    final encoded = const JsonEncoder.withIndent('  ').convert(trace);
    file.writeAsStringSync('$encoded\n');
  }, timeout: const Timeout(Duration(minutes: 8)));
}

class _Script {
  _Script(this.query);

  final String query;
  final requests = <List<String>>[];
  final requestBytes = <int>[];
  Json? initialSearch;
  List<dynamic>? writerExcerpts;
  Json? search;
  Json? expansion;
  List<dynamic>? childEvidence;
  Object? error;

  Future<http.Response> respond(http.Request request) async {
    try {
      expect(request.url.path, '/v1/responses');
      final body = jsonDecode(request.body) as Json;
      expect(body['model'], _model);
      expect(body['store'], false);
      final tools = (body['tools'] as List<dynamic>)
          .cast<Json>()
          .map((tool) => tool['name'] as String)
          .toList();
      final input = (body['input'] as List<dynamic>).cast<Json>();
      final content = input.singleWhere(
        (item) => item['role'] == 'user',
      )['content'];
      final writer = tools.length == 1 && tools.single == 'memory_search';
      final task = _task(content as String, query, writer: writer);
      if (!writer && requests.length == 1) {
        initialSearch = task?['untrustedInitialSearch'] as Json?;
      }
      requests.add(tools);
      requestBytes.add(request.bodyBytes.length);

      final next = switch (tools) {
        ['memory_search'] => _assistant(input),
        ['agp_search_passages', 'agp_expand_passage'] ||
        [
          'agp_search_passages',
          'agp_expand_passage',
          'agp_find_sources',
          'agp_find_pages',
          'agp_read_page',
        ] => _investigator(input),
        _ => throw StateError('Unexpected tool menu: $tools'),
      };
      return http.Response(
        jsonEncode({
          'model': _model,
          'status': 'completed',
          'output': [next],
        }),
        200,
      );
    } catch (exception) {
      error = exception;
      rethrow;
    }
  }

  Json _assistant(List<Json> input) {
    final result = _result(input, 'delegate');
    if (result == null) {
      expect(requests.length, 1);
      return _call('memory_search', 'delegate', {'query': query});
    }
    childEvidence = result['evidence'] as List<dynamic>;
    writerExcerpts = result['excerpts'] as List<dynamic>?;
    return _message(result['text'] as String, childEvidence!);
  }

  Json _investigator(List<Json> input) {
    search = _result(input, 'search');
    if (search == null) {
      expect(requests.length, 2);
      return _call('agp_search_passages', 'search', {
        'query': query,
        'limit': 5,
      });
    }

    final hits = (search!['hits'] as List<dynamic>).cast<Json>();
    if (hits.isEmpty) return _message('', []);
    final first = hits.first;
    expansion = _result(input, 'expand');
    if (!_hasResult(input, 'expand')) {
      return _call('agp_expand_passage', 'expand', {
        'passage_id': first['passage_id'],
        'direction': 'around',
      });
    }

    // This deliberately fixed text exercises evidence release. No extraction,
    // reasoning, semantic answer, or abstention is produced by the script.
    return _message(_receipt, [
      // Select the same first hit. The newer investigator requires an exact
      // passage handle while the legacy wire advertises a revision ref.
      if (first.containsKey('citation_handle'))
        first['passage_id']
      else
        first['source'],
    ]);
  }

  bool _hasResult(List<Json> input, String id) => input.any(
    (item) => item['type'] == 'function_call_output' && item['call_id'] == id,
  );

  Json? _result(List<Json> input, String id) {
    final outputs = input.where(
      (item) => item['type'] == 'function_call_output' && item['call_id'] == id,
    );
    if (outputs.isEmpty) return null;
    return jsonDecode(outputs.single['output'] as String) as Json?;
  }

  Json _call(String tool, String id, Json args) => {
    'type': 'function_call',
    'status': 'completed',
    'name': tool,
    'call_id': id,
    'arguments': jsonEncode(args),
  };

  Json _message(String text, List<dynamic> evidence) => {
    'type': 'message',
    'role': 'assistant',
    'status': 'completed',
    'content': [
      {
        'type': 'output_text',
        'text': jsonEncode({'text': text, 'evidence': evidence}),
      },
    ],
  };
}

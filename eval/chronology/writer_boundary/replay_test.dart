import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';

typedef Json = Map<String, dynamic>;

Json decode(String value) => jsonDecode(value) as Json;
List<Json> objects(Object? value) => (value as List).cast<Json>();
Json answerItem(Json draft) => {
  'type': 'message',
  'status': 'completed',
  'role': 'assistant',
  'content': [
    {'type': 'output_text', 'text': jsonEncode(draft)},
  ],
};

Json toolCall(String name, Json args, int ordinal) => {
  'type': 'function_call',
  'status': 'completed',
  'call_id': 'fixture-$ordinal',
  'name': name,
  'arguments': jsonEncode(args),
};

List<int> span(Json ref) => [
  ref['start_utf16'] as int,
  ref['end_utf16'] as int,
];

Json normalized(
  Json body, {
  required bool ignoreOffers,
  bool compact = false,
}) => {
  ...body,
  'input': [
    for (final input in objects(body['input']))
      switch (input['type']) {
        'function_call' =>
          Json.of(input)
            ..remove('id')
            ..remove('call_id'),
        'function_call_output' => {
          'type': 'function_call_output',
          'output': normalizeHandoff(
            readWriterHandoff(decode(input['output'] as String)),
            ignoreOffers: ignoreOffers,
          ),
        },
        _
            when compact &&
                input['role'] == 'system' &&
                (input['content'] as String).startsWith(
                  'Final output is always JSON',
                ) =>
          {
            ...input,
            'content': (input['content'] as String)
                .split('Never copy quotes')
                .last,
          },
        _ => input,
      },
  ],
};

Json normalizeHandoff(Json handoff, {required bool ignoreOffers}) =>
    Json.of(handoff)
      ..remove('investigation_id')
      ..remove('statements')
      ..addAll({
        if (!ignoreOffers)
          'statements': [
            for (final offer in objects(handoff['statements']))
              Json.of(offer)..remove('id'),
          ],
      });

Future<void> seedPrior(DesktopController desk, String question) async {
  final writer = await desk.chat.acquireWriter('writer-fixture');
  const runId = 'prior-turn';
  await desk.chat.submit(
    writer,
    branchId: DesktopController.branch,
    expectedVersion: (await desk.chat.branchHead(DesktopController.branch))
        .version,
    submissionId: runId,
    runId: runId,
    text: question,
  );
  await desk.chat.startRun(writer, runId);
  await desk.chat.finish(writer, runId, RunStatus.failed, reason: 'deadline');
}

Future<List<Json>> seedIndependent(DesktopController desk, Json fixture) async {
  final records = (fixture['records'] as List).cast<String>();
  final original = '${records.join('\n\n')}\n';
  final recorded = DateTime.utc(2088, 1, 1);
  await desk.memory.ingest(
    SourceInput(
      eventId: 'history-input',
      sourceId: 'decision-history',
      revision: 1,
      kind: SourceKind.transcript,
      content: original,
      recordedAt: recorded,
      ingestedAt: recorded,
      finalized: true,
    ),
  );
  final refs = <SourceRef>[];
  for (final record in records) {
    final start = original.indexOf(record);
    refs.add(
      SourceRef(
        sourceId: 'decision-history',
        revision: 1,
        startUtf16: start,
        endUtf16: start + record.length + 1,
      ),
    );
  }
  final run = await MemoryRun.start(desk.memory, runId: 'seed-note');
  await run.readSource('decision-history');
  await run.readPage('history-note');
  await run.commit(
    operationId: 'seed-note',
    pages: [
      PageDraft(
        id: 'history-note',
        title: 'Decision history',
        kind: 'meeting_account',
        reason: 'Register the original notes',
        blocks: [
          MemoryBlock(
            id: 'notes',
            heading: fixture['topic'] as String,
            body: 'Original planning notes and scheduling discussion.',
            evidence: refs,
          ),
        ],
      ),
    ],
  );
  await run.finish();
  return [
    for (final ref in refs)
      {
        'source': ref.toJson(),
        'text': original.substring(ref.startUtf16!, ref.endUtf16!),
      },
  ];
}

class Replay {
  Replay(this.fixture, this.recorded, this.arm, this.control);

  final Json fixture;
  final bool recorded;
  final String arm;
  final String control;
  int calls = 0;
  late Json observation;
  late List<Json> originals;

  Json reply(Json body) {
    final input = objects(body['input']);
    final task = decode(
      input.lastWhere((item) => item['role'] == 'user')['content'] as String,
    );
    final outputs = [
      for (final item in input)
        if (item['type'] == 'function_call_output')
          decode(item['output'] as String),
    ];
    final index = calls++;
    if (index > 0 && task.containsKey('currentQuestion')) {
      expect(index, 5);
      expect(body['max_output_tokens'], 2048);
      expect(body['store'], false);
      expect(utf8.encode(jsonEncode(body)).length, lessThanOrEqualTo(60000));
      final wire = outputs.single;
      if (arm == 'compact') {
        expect(wire.containsKey('statements'), isFalse);
        expect(
          objects(wire['excerpts']).any((e) => e.containsKey('parts')),
          isTrue,
        );
        expect(
          input
              .where((i) => i['role'] == 'system')
              .map((i) => i['content'])
              .join(' '),
          contains('[ID, text]'),
        );
      }
      final handoff = readWriterHandoff(wire);
      expect(handoff['excerpts'], originals);
      if (recorded) {
        final captured = fixture['wire'] as Json;
        expect(
          normalized(
            body,
            ignoreOffers: arm != 'baseline',
            compact: arm == 'compact',
          ),
          normalized(
            captured,
            ignoreOffers: arm != 'baseline',
            compact: arm == 'compact',
          ),
        );
      }
      final statements = objects(handoff['statements']);
      if (control == 'recorded_reply') {
        // Rebind only the exact archived offer handles to the freshly offered
        // handles. Leave the draft untouched when production must reject it.
        final captured = fixture['wire'] as Json;
        final originalHandoff = decode(
          objects(captured['input']).last['output'] as String,
        );
        final idMap = {
          for (final (i, offer) in objects(
            originalHandoff['statements'],
          ).indexed)
            offer['id']: statements[i]['id'],
        };
        final reply = fixture['writer_reply'] as Json;
        final item = Json.of(objects(reply['output']).single);
        final content = Json.of(objects(item['content']).single);
        expect(content['type'], 'output_text');
        final wireText = content['text'] as String;
        try {
          final draft = decode(wireText);
          if (draft['evidence'] case final List ids) {
            content['text'] = jsonEncode({
              ...draft,
              'evidence': ids.map((id) => idMap[id] ?? id).toList(),
            });
          }
        } on FormatException {
          // Replay malformed JSON through the production parser, too.
        } on TypeError {
          // Wrong JSON shape is a production parser error.
        }
        item['content'] = [content];
        observation = {'originals': originals};
        return {
          ...reply,
          'output': [item],
        };
      }
      final picks = switch (control) {
        'complete' || 'unsupported_year' => (fixture['wanted'] as List).toSet(),
        'decoy' => {fixture['decoy']},
        'abstention' || 'foreign_id' => <Object?>{},
        _ => throw StateError(control),
      };
      final selected = statements
          .where((s) => picks.contains(s['text']))
          .toList();
      expect(selected.length, lessThanOrEqualTo(6));
      if (control == 'decoy') expect(selected, hasLength(1));
      observation = {
        'handoff_characters': jsonEncode(wire).length,
        'request_count': calls,
        'request_bytes': utf8.encode(jsonEncode(body)).length,
        'originals': originals,
        'offers': [for (final s in statements) Json.of(s)..remove('id')],
        'selected': selected.map((s) => s['text']).toList(),
      };
      return {
        'status': 'completed',
        'output': [
          answerItem({
            'text': control == 'unsupported_year' ? fixture['assertion'] : '',
            'evidence': [
              if (control == 'foreign_id') 'st_wrong_invocation_1',
              ...selected.map((s) => s['id']),
            ],
          }),
        ],
      };
    }
    if (recorded) {
      final response = objects(fixture['replies'])[index];
      final item = Json.of(objects(response['output']).single);
      if (index == 2 || index == 3) {
        final lookup = (fixture['expansions'] as List)[index - 2];
        final hit = objects(outputs.first['hits']).singleWhere(
          (h) => jsonEncode(span(h['source'] as Json)) == jsonEncode(lookup),
        );
        final args = decode(item['arguments'] as String);
        item['arguments'] = jsonEncode({
          ...args,
          'passage_id': hit['passage_id'],
        });
      } else if (index == 4) {
        final content = Json.of(objects(item['content']).single);
        final draft = decode(content['text'] as String);
        content['text'] = jsonEncode({
          ...draft,
          'evidence': outputs.skip(1).map((o) => o['citation_handle']).toList(),
        });
        item['content'] = [content];
      }
      return {
        ...response,
        'output': [item],
      };
    }
    final item = switch (index) {
      0 => toolCall('memory_search', {
        'query': 'original target ${fixture['topic']}',
      }, index),
      1 || 2 || 3 => toolCall('agp_expand_passage', {
        'passage_id': objects(
          objects((task['untrustedNotebook'] as Json)['blocks'])
              .single['original_leads'],
        )[index - 1]['passage_id'],
      }, index),
      4 => answerItem({
        'text': '',
        'evidence': outputs.map((o) => o['citation_handle']).toList(),
      }),
      _ => throw StateError('Unexpected dispatch $index'),
    };
    return {
      'status': 'completed',
      'output': [item],
    };
  }
}

Future<Json> exercise(
  Directory staging,
  Json fixture,
  String arm,
  String control, {
  required bool recorded,
}) async {
  final path = staging.createTempSync('desktop-');
  final replay = Replay(fixture, recorded, arm, control);
  final question = recorded
      ? fixture['question'] as String
      : 'Was that the original target?';
  if (recorded) {
    File('${staging.path}/memory.sqlite')
        .copySync('${path.path}/memory.sqlite');
    final wire = fixture['wire'] as Json;
    replay.originals = objects(
      decode(objects(wire['input']).last['output'] as String)['excerpts'],
    );
  }
  Object? error;
  StackTrace? stack;
  final client = MockClient((request) async {
    try {
      expect(request.url, Uri.parse('https://api.openai.com/v1/responses'));
      expect(request.followRedirects, false);
      final body = decode(request.body);
      expect(request.bodyBytes, utf8.encode(jsonEncode(body)));
      return http.Response(
        jsonEncode({
          ...replay.reply(body),
          'model': body['model'],
          'service_tier': 'default',
        }),
        200,
      );
    } catch (e, s) {
      error = e;
      stack = s;
      rethrow;
    }
  });
  try {
    var desk = await DesktopController.open(path);
    try {
      if (recorded) {
        final transcript = File('${staging.path}/original.txt')
            .readAsStringSync();
        final source = (await desk.memory.readSource(
          'harborpulse-full-original',
        ))!;
        expect(source.input.content, transcript);
        expect(source.input.revision, 1);
        for (final interval in fixture['audited_spans'] as List) {
          final [start as int, end as int] = interval as List;
          final ref = SourceRef(
            sourceId: source.input.sourceId,
            revision: 1,
            startUtf16: start,
            endUtf16: end,
          );
          final passage = await desk.memory.readCitedPassage(ref);
          expect(passage?.text, transcript.substring(start, end));
          final saved = await readSavedExcerpt(desk.memory, ref);
          expect(saved.excerpt.text, passage!.text);
        }
      } else {
        replay.originals = await seedIndependent(desk, fixture);
      }
      await seedPrior(
        desk,
        recorded
            ? fixture['prior'] as String
            : 'When did the ${fixture['topic']} happen?',
      );
    } finally {
      await desk.close();
    }

    desk = await DesktopController.open(path);
    late RunStatus status;
    late String reason;
    late Json? savedAnswer;
    try {
      expect(desk.turns.single.status, RunStatus.failed);
      desk.configure(
        SessionProvider(
          LiveProvider.openai,
          'gpt-4.1-mini-2025-04-14',
          'offline-only',
        ),
      );
      await HttpOverrides.runZoned(
        () => desk.ask(question, client: client, primeDecisionSearch: false),
        createHttpClient: (_) => throw StateError('Network forbidden'),
      );
      if (error != null) Error.throwWithStackTrace(error!, stack!);
      expect(replay.calls, 6, reason: desk.turns.last.reason);
      status = desk.turns.last.status;
      reason = desk.turns.last.reason;
      savedAnswer = desk.turns.last.answer;
    } finally {
      await desk.close();
    }

    desk = await DesktopController.open(path);
    try {
      final turn = desk.turns.last;
      expect(turn.status, status);
      expect(turn.answer, savedAnswer);
      final reopened = <Json>[];
      for (final citation in objects(turn.answer?['evidence'] ?? [])) {
        final original = await readSavedExcerpt(
          desk.memory,
          SourceRef.fromJson(citation),
        );
        expect(original.newerRevision, false);
        final excerpt = original.excerpt.toJson();
        expect(replay.originals, contains(equals(excerpt)));
        reopened.add(excerpt);
      }
      return {
        ...replay.observation,
        'status': turn.status.name,
        'reason': reason,
        'released': turn.answer?['text'],
        'reopened': reopened,
      };
    } finally {
      await desk.close();
    }
  } finally {
    client.close();
    path.deleteSync(recursive: true);
  }
}

void main() {
  test('fixed final writer handoff and synthetic decision histories', () async {
    final staging = Directory(Platform.environment['AGP_WRITER_BOUNDARY']!);
    final arm = Platform.environment['AGP_WRITER_ARM']!;
    final input = decode(File('${staging.path}/input.json').readAsStringSync());
    final results = <String, Json>{};
    if (input['recorded_reply'] case final Json fixture) {
      results['reply_replay'] = await exercise(
        staging,
        fixture,
        arm,
        'recorded_reply',
        recorded: true,
      );
      File('${staging.path}/$arm.json').writeAsStringSync(jsonEncode(results));
      return;
    }
    for (final entry in {
      'harbor': input['recorded'],
      ...input['independent'] as Json,
    }.entries) {
      results[entry.key] = {
        for (final control in [
          'complete',
          'decoy',
          'unsupported_year',
          'abstention',
          'foreign_id',
        ])
          control: await exercise(
            staging,
            entry.value as Json,
            arm,
            control,
            recorded: entry.key == 'harbor',
          ),
      };
    }
    File('${staging.path}/$arm.json').writeAsStringSync(jsonEncode(results));
  });
}

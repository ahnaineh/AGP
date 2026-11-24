import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'probe.dart' as holdout;

typedef Json = holdout.Json;

final _literal = RegExp(r'"([^"]+)"|\b([A-Z][A-Z0-9]*-\d+[A-Z0-9-]*)\b');
final _followUp = RegExp(
  r'^(why did they\b|what was wrong with\b)',
  caseSensitive: false,
);

Json _call(String name, Json args, [int index = 0]) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': 'offline-$name-$index',
  'arguments': jsonEncode(args),
};

Json _message(List<String> handles) => {
  'type': 'message',
  'status': 'completed',
  'role': 'assistant',
  'content': [
    {
      'type': 'output_text',
      'text': jsonEncode({'text': '', 'evidence': handles}),
    },
  ],
};

class Transport {
  final events = <Json>[];

  late final client = MockClient((request) async {
    expect(request.method, 'POST');
    expect(request.url, Uri.parse('https://api.openai.com/v1/responses'));
    expect(request.followRedirects, false);
    final body = holdout.decode(request.body);
    expect(body['store'], false);
    final task = holdout.userTask(body);
    final tools = holdout.objects(body['tools']).map((tool) => tool['name']);
    final outputs = [
      for (final item in holdout.objects(body['input']))
        if (item['type'] == 'function_call_output')
          jsonDecode(item['output'] as String),
    ];
    final List<Json> reply;
    final String role;
    if (task.containsKey('originalQuestion')) {
      role = 'investigator';
      final question = task['originalQuestion'] as String;
      if (outputs.isEmpty) {
        final literal = _literal.firstMatch(question);
        reply = [
          if (literal != null)
            _call('agp_find_sources', {
              'query': literal[1] ?? literal[2],
              'limit': 5,
            })
          else
            _call(
              tools.contains('agp_retrieve_sources')
                  ? 'agp_retrieve_sources'
                  : 'agp_search_passages',
              {'query': task['investigationQuery'] ?? question, 'limit': 5},
            ),
        ];
      } else {
        final first = outputs.first;
        final hits = holdout
            .objects(first is Map ? first['hits'] : first)
            .toList();
        final leads = hits.where((hit) => !hit.containsKey('text')).toList();
        if (outputs.length == 1 && leads.isNotEmpty) {
          reply = [
            for (final (index, lead) in leads.indexed)
              _call('agp_expand_passage', {
                'passage_id': lead['passage_id'],
              }, index),
          ];
        } else {
          reply = [
            _message([
              for (final hit in [
                ...hits.where((hit) => hit.containsKey('text')),
                ...outputs
                    .skip(1)
                    .whereType<Json>()
                    .where((hit) => hit.containsKey('text')),
              ].take(3))
                hit['passage_id'] as String,
            ]),
          ];
        }
      }
    } else if (outputs.isEmpty) {
      role = 'writer_start';
      final question = task['currentQuestion'] as String;
      final prior =
          task['untrustedPriorQuestion'] as String? ??
          holdout.objects(task['untrustedPriorTurns']).lastOrNull?['question']
              as String?;
      reply = [
        _call('memory_search', {
          'query': _followUp.hasMatch(question) && prior != null
              ? '$question $prior'
              : question,
        }),
      ];
    } else {
      final scripted = holdout.intercept(body);
      role = scripted.role;
      reply = [scripted.response];
    }
    events.add({'role': role, 'request': body, 'output': reply});
    return http.Response(
      jsonEncode({
        'model': body['model'],
        'status': 'completed',
        'output': reply,
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

Future<List<Json>> _citations(DesktopController c, Json? answer) async => [
  for (final citation in holdout.objects(answer?['evidence']))
    (await readSavedExcerpt(
      c.memory,
      SourceRef.fromJson(citation),
    )).excerpt.toJson(),
];

Future<Json> _run(
  Directory stage,
  List<Json> records,
  List<Json> cases,
  String wording,
  String? cache,
  String? install,
) async {
  final profile = stage.createTempSync('profile-');
  final hybrid = cache != null || install != null;
  final transport = Transport();
  var c = await DesktopController.open(profile);
  try {
    c.configure(
      SessionProvider(LiveProvider.openai, 'offline-fixture', 'fixture-key'),
    );
    expect(c.backgroundSynthesisEnabled, false);
    if (install != null) {
      final manifest = LinuxX64E5Bundle.manifest;
      final verified = await LinuxX64E5Bundle.verifyInstalled(
        Directory(install),
      );
      final destination = Directory(
        '${c.embeddings.models.path}/${manifest.id}',
      );
      destination.createSync(recursive: true);
      for (final pin in manifest.artifacts.values) {
        await File('${verified.directory}/${pin.path}')
            .copy('${destination.path}/${pin.path}');
      }
    }
    final setup = Stopwatch()..start();
    if (hybrid) {
      await c.enableEmbeddings(cache: cache == null ? null : Directory(cache));
      expect(c.embeddings.enabled, true, reason: c.embeddings.message);
    }
    final setupMs = setup.elapsedMilliseconds;
    final frontier = <String, int>{};
    final turns = <Json>[];
    var imported = 0;
    for (final entry in cases) {
      final through = entry['through'] as int? ?? records.length;
      final index = Stopwatch()..start();
      for (final record in records.sublist(imported, through)) {
        final id = record['id'] as String;
        final revision = record['revision'] as int? ?? 1;
        await c.importTranscript(
          meeting: Meeting(
            id: id,
            title: record['title'] as String,
            startedAt: DateTime.utc(2031, 3, record['day'] as int? ?? 1),
            timezone: 'UTC',
          ),
          sourceId: id,
          revision: revision,
          text: record['text'] as String,
          reason: 'Frozen benchmark fixture',
        );
        frontier[id] = revision;
      }
      if (hybrid && imported != through) {
        await c.buildEmbeddings();
        expect(
          c.embeddings.target?.complete,
          true,
          reason: c.embeddings.message,
        );
        if (!c.embeddings.serving) await c.activateEmbeddings();
        expect(
          c.embeddings.active?.complete,
          true,
          reason: c.embeddings.message,
        );
        expect(c.embeddings.active?.indexed, frontier.length);
      }
      final preparationMs = index.elapsedMilliseconds;
      imported = through;
      final question = entry[wording] as String;
      final watch = Stopwatch()..start();
      await c.ask(question, client: transport.client);
      final elapsedUs = watch.elapsedMicroseconds;
      final saved = c.turns.last;
      turns.add({
        'id': entry['id'],
        'question': question,
        'frontier': Map.of(frontier),
        'coverage': c.embeddings.active?.toJson(),
        'prepare_ms': preparationMs,
        'ask_us': elapsedUs,
        'status': saved.status.name,
        'reason': saved.reason,
        'answer': saved.answer,
        'citations': await _citations(c, saved.answer),
        'requests': List.of(transport.events),
      });
      transport.events.clear();
    }
    await c.close();
    c = await DesktopController.open(profile);
    expect(c.turns, hasLength(turns.length));
    for (final (index, saved) in c.turns.indexed) {
      expect(saved.answer, turns[index]['answer']);
      expect(await _citations(c, saved.answer), turns[index]['citations']);
    }
    return {
      'arm': hybrid ? 'hybrid' : 'lexical',
      'wording': wording,
      'setup_ms': setupMs,
      if (hybrid) 'bundle': LinuxX64E5Bundle.manifest.id,
      'turns': turns,
    };
  } finally {
    await c.close();
    transport.client.close();
    profile.deleteSync(recursive: true);
  }
}

void main() {
  test(
    'focused investigation runs the frozen natural questions offline',
    () async {
      final env = Platform.environment;
      final stage = Directory(env['LONG_MEMORY_STAGE']!);
      final holdoutPlan = holdout.decode(
        File('${stage.path}/inputs/plan.json').readAsStringSync(),
      );
      final controls = holdout.decode(
        File('${stage.path}/controls.json').readAsStringSync(),
      );
      final records = [
        for (final record in holdout.objects(holdoutPlan['meetings']))
          {
            ...record,
            'text': File('${stage.path}/inputs/transcripts/${record['file']}')
                .readAsStringSync(),
          },
      ];
      final cases = holdout
          .objects(holdoutPlan['cases'])
          .where((c) => c['id'] != 'overview')
          .toList();
      final cache = env['AGP_E5_TEST_CACHE'];
      final install = env['AGP_E5_TEST_INSTALL'];
      final results = await HttpOverrides.runZoned(
        () async => [
          for (final hybrid in [
            false,
            if (cache != null || install != null) true,
          ]) ...[
            for (final wording in ['paraphrase', 'literal'])
              await _run(
                stage,
                records,
                cases,
                wording,
                hybrid ? cache : null,
                hybrid ? install : null,
              ),
            await _run(
              stage,
              holdout.objects(controls['meetings']).toList(),
              holdout.objects(controls['cases']).toList(),
              'question',
              hybrid ? cache : null,
              hybrid ? install : null,
            ),
          ],
        ],
        createHttpClient: (_) => throw StateError('External HTTP is disabled'),
      );
      File('${stage.path}/raw.json').writeAsStringSync(jsonEncode(results));
    },
    timeout: const Timeout(Duration(minutes: 30)),
  );
}

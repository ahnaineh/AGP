import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const model = 'openai/gpt-6.1-terra';
const learning =
    'I prefer a two-line afternoon text for Larch Cutover updates.';
const mixed =
    'For Larch Cutover, how do I personally like updates, and what does the team require before releasing the crate?';
const recognized =
    'What format do I prefer for Larch Cutover, and what does the team require before releasing the Larch Cutover crate?';
const original =
    'For Larch Cutover the team requires two signatures on the amber checklist before releasing the crate. The blue checklist is for Larch Returns only.';
const baseline = bool.fromEnvironment('PR48_BASELINE');
final savedRoute = SessionProvider(
  LiveProvider.openrouter,
  model,
  'FIXTURE',
  upstream: 'openai',
);

void main() {
  final replies = jsonDecode(
    File('test/fixtures/pr48_openrouter_replies.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  late Directory directory;
  late DesktopController desktop;

  Future<void> open({bool consent = true}) async {
    desktop = await DesktopController.open(directory);
    desktop.configure(savedRoute);
    expect(desktop.personalMemoryEnabled, isFalse);
    if (consent) desktop.setPersonalMemoryEnabled(true);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-mixed-replay-');
    await open();
  });

  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  Future<void> run(
    String prompt,
    List<dynamic> script, {
    String? transcriptId,
    bool mixedRoute = false,
  }) async {
    final pending = List<dynamic>.of(script);
    var calls = 0;
    await desktop.ask(
      prompt,
      client: MockClient((request) async {
        calls++;
        expect(request.url.host, 'openrouter.ai');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['model'], model);
        if (mixedRoute && !baseline) {
          expect(request.body, isNot(contains('two-line')));
          expect(request.body, isNot(contains('in the afternoon')));
          expect(request.body, isNot(contains('agp_search_personal_memory')));
          expect(request.body, isNot(contains('short voice note')));
          expect(request.body, isNot(contains('personally like updates')));
        }
        final response =
            jsonDecode(jsonEncode(pending.removeAt(0))) as Map<String, dynamic>;
        final message =
            response['choices'][0]['message'] as Map<String, dynamic>;

        // The archive mints nonportable handles. Rebind each selection by its
        // opened original in the new request, never by a guessed citation.
        final payloads = <Map<String, dynamic>>[];
        for (final message in body['messages'] as List) {
          if (message['role'] != 'tool') continue;
          payloads.add(
            jsonDecode(message['content'] as String) as Map<String, dynamic>,
          );
        }
        String? newPassage;
        final statementIds = <String>[];
        for (final payload in payloads) {
          for (final hit in payload['hits'] as List? ?? const []) {
            if (hit['source']?['id'] == transcriptId) {
              newPassage ??= hit['passage_id'] as String?;
            }
          }
          for (final excerpt in payload['excerpts'] as List? ?? const []) {
            if (excerpt['source']?['id'] != transcriptId) continue;
            for (final part in excerpt['parts'] as List? ?? const []) {
              if (part is List && part.first is String) {
                statementIds.add(part.first as String);
              }
            }
          }
        }

        String remap(String value) => value
            .replaceAllMapped(
              RegExp(r'("[\w-]+\.1")'),
              (match) =>
                  newPassage == null ? match[0]! : jsonEncode(newPassage),
            )
            .replaceAllMapped(RegExp(r'st_[\w-]+_(\d+)'), (match) {
              final index = int.parse(match[1]!) - 1;
              return index < statementIds.length
                  ? statementIds[index]
                  : match[0]!;
            });
        if (message['content'] case final String value) {
          message['content'] = remap(value);
        }
        if (message['tool_calls'] case final List<dynamic> tools) {
          if (mixedRoute && !baseline) {
            tools.removeWhere(
              (tool) =>
                  tool['function']['name'] == 'agp_search_personal_memory',
            );
          }
          for (final tool in tools) {
            final function = tool['function'] as Map<String, dynamic>;
            function['arguments'] = remap(function['arguments'] as String);
          }
        }
        return http.Response(
          jsonEncode({
            'id': 'recorded-$calls',
            'object': 'chat.completion',
            'provider': 'OpenAI',
            'model': model,
            'choices': response['choices'],
            'usage': response['usage'],
          }),
          response['status'] as int,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    expect(pending, isEmpty);
    expect(calls, script.length);
    // ignore: avoid_print
    print(
      'REPLAY $prompt calls=$calls status=${desktop.turns.last.status.name} reason=${desktop.turns.last.reason}',
    );
  }

  Future<void> importOriginal(String id, String title, String text) =>
      desktop.importTranscript(
        meeting: Meeting(
          id: id,
          title: title,
          startedAt: DateTime.utc(2026, 11, 20),
          timezone: 'UTC',
        ),
        sourceId: 'original-$id',
        revision: 1,
        text: text,
      );

  test(
    'mixed reply preserves the meeting gap beside a sourced preference',
    () async {
      await run(learning, replies['personal-save'] as List);
      await run(mixed, const []);
      final turn = desktop.turns.last;
      final sections = turn.answer!['mixedSections'] as Map;
      expect(sections['personal'], contains('two-line'));
      expect(sections['meeting'], contains('couldn’t verify an answer'));
      expect(turn.personalCitations, isNotEmpty);
      expect(turn.answer!['evidence'], isEmpty);
      expect(turn.meetingNoteText, isNull);
    },
    skip: baseline,
  );

  for (final (caseId, question) in [
    ('mixed', mixed),
    ('mixed-repeat', mixed),
    ('empty-record', mixed),
    ('mixed', recognized),
  ]) {
    test('recorded $caseId with $question', () async {
      await run(learning, replies['personal-save'] as List);
      expect(desktop.turns.last.status, RunStatus.succeeded);
      expect(desktop.personalMemory.entries(), hasLength(2));
      await importOriginal('M', 'Larch Cutover', original);
      final invalid = baseline && question == recognized;
      final script = switch (caseId) {
        _ when invalid => <dynamic>[],
        'empty-record' => <dynamic>[
          (replies['empty-record'] as List).single,
          if (!baseline) ...(replies['mixed'] as List).skip(1),
        ],
        _ => replies[caseId] as List<dynamic>,
      };
      await run(question, script, transcriptId: 'original-M', mixedRoute: true);
      final turn = desktop.turns.last;
      if (baseline) {
        expect(turn.status, RunStatus.failed);
        expect(
          turn.reason,
          invalid ? 'invalid_request' : 'malformed_input_or_output',
        );
        return;
      }
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      expect(turn.question, question);
      expect(
        turn.answer?['text'],
        allOf(
          contains('two-line'),
          question == recognized
              ? isNot(contains('afternoon'))
              : contains('afternoon'),
          contains('two signatures on the amber checklist'),
          isNot(contains('blue checklist')),
        ),
      );
      final sections = turn.answer!['mixedSections'] as Map;
      expect(sections['personal'], contains('two-line'));
      expect(sections['meeting'], turn.meetingNoteText);
      expect(
        turn.answer!['text'],
        "${sections['personalLabel']} — ${sections['personal']}\n\nMeeting records — ${sections['meeting']}",
      );
      final personal = turn.answer?['personalEvidence'] as List;
      expect(personal, hasLength(question == recognized ? 1 : 2));
      expect(turn.answer?['automaticContext'], isFalse);
      expect(
        turn.answer?['meetingText'],
        allOf(
          contains('two signatures'),
          isNot(contains('two-line')),
          isNot(contains('afternoon')),
        ),
      );
      final archive = SourceRef.fromJson(
        (turn.answer!['evidence'] as List).single as Map<String, dynamic>,
      );
      await desktop.close();
      await open(consent: false);
      expect(desktop.turns.last.answer?['personalEvidence'], personal);
      for (final ref in personal) {
        final source = desktop.personalMemory
            .sources(ref['entry'] as int)
            .single;
        expect(source.submissionId, ref['submission']);
        expect(source.quote, learning);
      }
      expect(
        (await desktop.memory.readCitedPassage(archive))?.text,
        contains('amber checklist'),
      );
    });
  }
  test(
    'original qualified correction response reproduces the baseline failure',
    skip: !baseline,
    () async {
      const correction =
          'Correction: for Larch Cutover updates I prefer a single morning email.';
      await run(learning, replies['personal-save'] as List);
      await run(correction, replies['correction'] as List);
      expect(
        desktop.turns.last.answer?['text'],
        'No personal preference was saved.',
      );
      expect(
        desktop.personalMemory.entries().every(
          (entry) => entry.supersedes == null,
        ),
        isTrue,
      );
    },
  );

  test('recorded meeting-only compound answer retains obligations and their original', () async {
    const question =
        'What must Nila and Omar each deliver for Sable Dispatch, by when, and what condition applies to Omar?';
    const transcript =
        'For Sable Dispatch Nila must deliver the axle log by Tuesday noon. Omar must deliver the seal photo by Thursday dusk, only after the depot confirms receipt. For Sable Returns Nila sends the seal photo Monday noon and Omar files the axle log Friday dusk.';
    desktop.setPersonalMemoryEnabled(false);
    await importOriginal('S', 'Sable Dispatch', transcript);
    await run(
      question,
      replies['compound'] as List,
      transcriptId: 'original-S',
    );
    final turn = desktop.turns.last;
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    expect(
      turn.answer?['text'],
      allOf(
        contains('Nila must deliver the axle log by Tuesday noon'),
        contains('Omar must deliver the seal photo by Thursday dusk'),
        contains('only after the depot confirms receipt'),
        isNot(contains('Returns')),
      ),
    );
    expect(turn.answer?['personalEvidence'], isNull);
    final ref = SourceRef.fromJson(
      (turn.answer!['evidence'] as List).single as Map<String, dynamic>,
    );
    await desktop.close();
    await open(consent: false);
    final quote = (await desktop.memory.readCitedPassage(ref))?.text;
    expect(
      quote,
      allOf(contains('axle log'), contains('after the depot confirms receipt')),
    );
  });

  List<dynamic> copy(String name) =>
      jsonDecode(jsonEncode(replies[name])) as List<dynamic>;

  test(
    'nearly matching archive scopes, withheld personal data and invalid offers',
    skip: baseline,
    () async {
      const learn =
          'For Copper Survey I prefer a short voice note for updates.';
      const statement =
          'The user prefers a short voice note for Copper Survey updates.';
      const named =
          'What did the committee require for Copper Survey shipments, and which delivery format do I prefer for Copper Survey updates?';
      const neighbor =
          'For Copper Survey Annex, which delivery format do I prefer, and what did the committee require before shipment?';
      const missing =
          'For Copper Survey, what delivery format do I prefer, and what did the committee require before opening the annex?';
      const transcript =
          'The Copper Survey committee requires a tamper-evident seal before shipment. The Copper Survey Annex committee requires a printed label before shipment.';
      final learnScript = copy('personal-save');
      learnScript[1]['choices'][0]['message']['content'] = jsonEncode({
        'proposals': [
          {
            'scope': 'project',
            'label': 'Copper Survey',
            'key': 'delivery-format',
            'title': 'Delivery format',
            'statement': statement,
            'quote': learn,
            'replaces': null,
          },
        ],
      });
      await run(learn, learnScript);
      expect(desktop.turns.last.answer?['text'], contains(statement));
      await importOriginal('CS', 'Copper Survey', transcript);

      List<dynamic> scenario(
        String route, {
        int selection = 1,
        bool unread = false,
      }) {
        final trace = copy('mixed');
        trace[0] = copy('empty-record').single;
        for (final i in [0, 1, 2]) {
          for (final call
              in trace[i]['choices'][0]['message']['tool_calls'] as List) {
            final function = call['function'];
            final args = jsonDecode(
              function['arguments'] as String,
            ) as Map<String, dynamic>;
            args['query'] = route;
            function['arguments'] = jsonEncode(args);
          }
        }
        trace[3]['choices'][0]['message']['content'] = jsonEncode({
          'text': transcript,
          'evidence': <String>['fixture.1'],
          'open_questions': <String>[],
        });
        trace[4]['choices'][0]['message']['content'] = jsonEncode({
          'text': 'The user prefers a fax. The committee requires a false certificate.',
          'claims': [
            {
              'kind': 'paraphrase',
              'evidence': <String>[
                unread ? 'st_unread_999' : 'st_fixture_$selection',
              ],
            },
          ],
          'gaps': <String>[],
        });
        return trace;
      }

      await run(
        named,
        scenario('Copper Survey shipments'),
        transcriptId: 'original-CS',
        mixedRoute: true,
      );
      expect(
        desktop.turns.last.answer?['text'],
        allOf(
          contains('voice note'),
          contains('tamper-evident seal'),
          isNot(contains('fax')),
          isNot(contains('false certificate')),
          isNot(contains('printed label')),
        ),
      );
      await run(
        neighbor,
        scenario('Copper Survey Annex shipments', selection: 2),
        transcriptId: 'original-CS',
        mixedRoute: true,
      );
      expect(
        desktop.turns.last.answer?['text'],
        allOf(
          contains('couldn’t verify a saved personal preference'),
          contains('printed label'),
          isNot(contains('voice note')),
          isNot(contains('tamper-evident seal')),
        ),
      );
      await run(missing, [
        copy('mixed').last..['choices'][0]['message']['content'] = '{"text":"The committee requires a false certificate.","evidence":[]}',
      ], mixedRoute: true);
      expect(
        desktop.turns.last.answer?['text'],
        allOf(
          contains('voice note'),
          contains('couldn’t verify an answer'),
          contains('opening the annex'),
          isNot(contains('false certificate')),
        ),
      );
      expect(desktop.turns.last.answer?['evidence'], isEmpty);
      await run(
        named,
        scenario('Copper Survey shipments', unread: true),
        transcriptId: 'original-CS',
        mixedRoute: true,
      );
      expect(desktop.turns.last.reason, 'unread_evidence');
      expect(desktop.turns.last.answer, isNull);

      desktop.setPersonalMemoryEnabled(false);
      await run(
        named,
        scenario('Copper Survey shipments'),
        transcriptId: 'original-CS',
        mixedRoute: true,
      );
      expect(
        desktop.turns.last.answer?['text'],
        contains('tamper-evident seal'),
      );
      expect(desktop.turns.last.answer?['text'], isNot(contains('voice note')));
      expect(desktop.turns.last.answer?['personalEvidence'], isNull);
    },
  );

  test(
    'qualified correction binds both existing properties and recall never widens to neighbors',
    skip: baseline,
    () async {
      const correction =
          'Correction: for Larch Cutover updates I prefer a single morning email.';
      const unqualified =
          'Correction: for Larch Cutover I prefer a single morning email.';
      await run(learning, copy('personal-save'));
      final old = {
        for (final entry in desktop.personalMemory.entries())
          entry.key: entry.id,
      };
      expect(old, hasLength(2));
      expect(
        desktop.personalMemory.synthesisCandidates(correction),
        hasLength(2),
      );
      for (final label in [
        'Larch Cutover Updates',
        'Larch Cutover Annex updates',
        'Larch Cutover updates Annex',
        'larch cutover updates annex',
      ]) {
        final q = 'What format do I prefer for $label?';
        expect(desktop.personalMemory.search(q, userTurn: q), isEmpty);
        expect(
          desktop.personalMemory.synthesisCandidates(
            'Correction: for $label I prefer printouts.',
          ),
          isEmpty,
        );
      }
      final trace = copy('scoped-correction');
      trace[1]['choices'][0]['message']['content'] =
          (trace[1]['choices'][0]['message']['content'] as String).replaceAll(
            unqualified,
            correction,
          );
      await run(correction, trace);
      expect(
        desktop.turns.last.answer?['text'],
        allOf(contains('morning'), contains('single email')),
      );
      final current = desktop.personalMemory.entries().where(
        (e) => e.supersedes != null,
      );
      expect(current, hasLength(2));
      for (final e in current) {
        expect(e.supersedes, old[e.key]);
        expect(desktop.personalMemory.sources(e.id).single.quote, correction);
      }
      await desktop.close();
      await open();
      const recall = 'What do I prefer for Larch Cutover updates?';
      final recalled = jsonEncode(
        desktop.personalMemory.search(recall, userTurn: recall),
      );
      expect(
        recalled,
        allOf(
          contains('morning'),
          contains('single email'),
          isNot(contains('two-line')),
        ),
      );
    },
  );
}

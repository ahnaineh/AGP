import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart' show call, message, offlineProvider;
import 'desktop_model_led_investigation_test.dart' show input, reply, results;
import 'support/personal_memory_fixture.dart';

void main() {
  late Directory directory;
  late DesktopController desktop;

  Future<void> open({bool personal = false}) async {
    desktop = await DesktopController.open(directory);
    desktop.configure(
      personal
          ? SessionProvider(LiveProvider.openai, model, secret)
          : offlineProvider(),
    );
    if (personal) desktop.setPersonalMemoryEnabled(true);
  }

  Future<void> mount(WidgetTester tester, {bool personal = false}) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      directory = await Directory.systemTemp.createTemp('agp-scope-review-');
      await open(personal: personal);
    });
    addTearDown(() async {
      await desktop.close();
      await directory.delete(recursive: true);
    });
    await tester.pumpWidget(AgpApp(controller: desktop));
  }

  Future<void> restart(WidgetTester tester, {bool personal = false}) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await desktop.close();
      await open(personal: personal);
    });
    await tester.pumpWidget(AgpApp(controller: desktop));
  }

  Future<void> send(
    WidgetTester tester,
    String question,
    http.Client client, {
    RunStatus status = RunStatus.succeeded,
  }) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Ask a question or follow up'),
      question,
    );
    await tester.pump();
    await tester.runAsync(() async {
      final complete = Completer<void>();
      void changed() {
        if (!desktop.busy &&
            desktop.turns.lastOrNull?.question == question &&
            !complete.isCompleted) {
          complete.complete();
        }
      }

      desktop.addListener(changed);
      try {
        await http.runWithClient(() async {
          await tester.tap(find.text('Send'));
          await complete.future.timeout(const Duration(seconds: 25));
        }, () => client);
      } finally {
        desktop.removeListener(changed);
        client.close();
      }
    });
    await tester.pump();
    expect(
      desktop.turns.last.status,
      status,
      reason: desktop.turns.last.reason,
    );
  }

  Future<Map<String, dynamic>> archive(
    WidgetTester tester,
    String question,
    String search,
    Map<String, String> sources,
    List<String> choices, {
    Map<String, Object?>? record,
    String wireFormat = 'claims',
    String? anchor,
    String? extraMeeting,
    DateTime? clock,
    bool clickSources = false,
    bool observeSearch = false,
    Map<String, DateTime> recorded = const {},
  }) async {
    await tester.runAsync(() async {
      desktop.configure(offlineProvider());
      for (final (index, entry) in sources.entries.indexed) {
        await desktop.importTranscript(
          meeting: Meeting(
            id: entry.key,
            title: entry.key,
            startedAt: recorded[entry.key] ?? DateTime.utc(2025, 1, index + 1),
            timezone: 'UTC',
          ),
          sourceId: entry.key,
          revision: 1,
          text: entry.value,
        );
      }
    });
    if (observeSearch) {
      final matches = (await tester.runAsync(
        () => desktop.memory.searchPassages(question),
      ))!;
      stdout.writeln(
        'LEXICAL top 3 ${matches.hits.map((hit) => hit.source.sourceId).toList()}',
      );
    }
    if (clock != null) desktop.investigationClock = () => clock;
    var requests = 0;
    var bytes = 0;
    await send(
      tester,
      question,
      MockClient((request) async {
        bytes += request.bodyBytes.length;
        final output = results(input(request));
        switch (++requests) {
          case 1:
            return reply([
              call('memory_search', {
                'query': search,
                'record': ?record,
              }, 'archive'),
            ]);
          case 2:
            return reply([
              call('agp_search_passages', {
                'query': search,
                'meeting_id': ?anchor,
              }, 'original'),
              if (extraMeeting != null)
                call('agp_search_passages', {
                  'query': search,
                  'meeting_id': extraMeeting,
                }, 'other'),
            ]);
          case 3:
            final results = extraMeeting == null
                ? [output.last]
                : output.skip(output.length - 2);
            final ids = <Object?>[
              for (final result in results)
                for (final hit in (result['hits'] as List).take(
                  extraMeeting == null && anchor == null ? 2 : 1,
                ))
                  hit['passage_id'],
            ];
            return reply([
              message(
                jsonEncode({'evidence': ids, 'open_questions': <String>[]}),
              ),
            ]);
          case 4:
            final handoff = readWriterHandoff(output.last);
            final statements = (handoff['statements'] as List)
                .cast<Map<String, dynamic>>();
            stdout.writeln(
              'OFFERED ${statements.map((s) => s['text']).toList()}',
            );
            final ids = [
              for (final choice in choices)
                statements.singleWhere(
                  (row) => (row['text'] as String).contains(choice),
                )['id'],
            ];
            final selection = wireFormat == 'refs'
                ? [
                    for (final id in ids)
                      (handoff['excerpts'] as List)[statements.singleWhere(
                            (row) => row['id'] == id,
                          )['excerpt_index']
                          as int]['source'],
                  ]
                : ids;
            return reply([
              message(
                jsonEncode(
                  wireFormat != 'claims'
                      ? {
                          'text':
                              'A draft must not decide which value to publish.',
                          'evidence': selection,
                        }
                      : {
                          'claims': [
                            {'kind': 'report', 'evidence': ids},
                          ],
                          'gaps': <String>[],
                        },
                ),
              ),
            ]);
        }
        throw StateError('Unexpected request');
      }),
    );
    final turn = desktop.turns.last;
    if (turn.status != RunStatus.succeeded) {
      stdout.writeln(
        '${choices.join(' / ')}: $requests requests, $bytes UTF-8 bytes, ${turn.reason}',
      );
    }
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    final answer = turn.answer!;
    final refs = (answer['evidence'] as List)
        .cast<Map<String, dynamic>>()
        .map(SourceRef.fromJson)
        .toList();
    stdout.writeln(
      '${choices.join(' / ')}: $requests requests, $bytes UTF-8 bytes, '
      '${answer['toolCalls']} tools, ${answer['internalOperations']} operations, '
      '${refs.map((ref) => ref.sourceId).join(', ')}',
    );
    expect(requests, 4);
    // The matched PR41 reviewer requests were about 34 KB with the same
    // request count. Leave room for provider tool metadata and typed fields.

    stdout.writeln('VISIBLE ${answer['text']}');
    await tester.pumpAndSettle();
    expect(find.text(answer['text'] as String), findsOneWidget);
    await restart(tester);
    expect(desktop.turns.last.answer?['text'], answer['text']);
    for (final (index, ref) in refs.indexed) {
      final saved = (await tester.runAsync(
        () => readSavedExcerpt(desktop.memory, ref),
      ))!;
      expect(
        saved.excerpt.text,
        sources[ref.sourceId]!.substring(ref.startUtf16!, ref.endUtf16!),
      );
      expect(ref.revision, 1);
      if (ref.sourceId == 'mixed') {
        expect(saved.excerpt.text, 'The Sable crew muster starts at 04:25.');
      }
      stdout.writeln(
        'REOPEN ${ref.sourceId} ${ref.startUtf16}..${ref.endUtf16} ${saved.excerpt.text}',
      );
      if (clickSources) {
        Future<void> waitFor(Finder finder) async {
          for (var attempt = 0; attempt < 80; attempt++) {
            await tester.pump(const Duration(milliseconds: 20));
            if (finder.evaluate().isNotEmpty) return;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
          }
          expect(finder, findsOneWidget);
        }

        final sources = find.text('Sources (${refs.length})');
        await tester.ensureVisible(sources);
        await tester.tap(sources);
        final row = find.text('Excerpt ${index + 1}');
        await waitFor(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        final preview = find.byWidgetPredicate(
          (widget) =>
              widget is SelectableText && widget.data == saved.excerpt.text,
        );
        await waitFor(preview);
        expect(preview, findsOneWidget);
        stdout.writeln('CLICK Excerpt ${index + 1} ${saved.excerpt.text}');
        final closeSidePanel = find.byTooltip('Close evidence');
        await tester.tap(
          closeSidePanel.evaluate().isNotEmpty
              ? closeSidePanel
              : find.widgetWithText(TextButton, 'Close'),
        );
        await tester.pumpAndSettle();
      }
    }
    return answer;
  }

  const event = 'Larch ferry inspection';
  const compound =
      'Which room and time apply to the Larch ferry inspection, and who authorized it?';
  const room = 'Which room currently applies to the Larch ferry inspection?';
  const booking = 'The Larch ferry inspection is booked in Room Birch.';
  const move =
      'The Larch ferry inspection has moved from Room Birch to Room Ash effective January 4, 2099.';

  void check(
    Map<String, dynamic> answer,
    String expected,
    Set<String> sources,
  ) {
    expect(answer['text'], contains(expected));
    expect(
      (answer['evidence'] as List)
          .map(
            (row) => SourceRef.fromJson(row as Map<String, dynamic>).sourceId,
          )
          .toSet(),
      sources,
    );
  }

  for (final hint in [false, true]) {
    for (final mode in ['claims', 'ids', 'refs']) {
      for (final pick in ['08:12', '08:42']) {
        testWidgets('conflict hint=$hint mode=$mode pick=$pick', (
          tester,
        ) async {
          await mount(tester);
          final result = await archive(
            tester,
            compound,
            event,
            {
              'a': 'The Larch ferry inspection starts at 08:12.',
              'b': 'The Larch ferry inspection starts at 08:42.',
            },
            [pick],
            anchor: 'a',
            extraMeeting: 'b',
            wireFormat: mode,
            record: hint
                ? {
                    'event': event,
                    'fields': {
                      'time': 'operative',
                      'location': 'operative',
                      'approver': 'operative',
                    },
                  }
                : null,
          );
          check(result, 'disagree', {'a', 'b'});
          expect(
            result['text'],
            allOf(
              contains('08:12'),
              contains('08:42'),
              contains('location'),
              contains('approv'),
            ),
          );
        });
      }
    }
  }

  for (final day in [3, 4, 5]) {
    for (final pick in ['is booked', 'has moved']) {
      testWidgets('controlled date Jan $day pick=$pick', (tester) async {
        await mount(tester);
        final result = await archive(
          tester,
          room,
          event,
          {'a': booking, 'b': move},
          [pick],
          anchor: 'a',
          extraMeeting: 'b',
          clock: DateTime.utc(2099, 1, day),
        );
        check(result, day < 4 ? 'Birch' : 'Ash', {day < 4 ? 'a' : 'b'});
        if (day >= 4) expect(result['text'], contains('January 4, 2099'));
      });
    }
  }

  for (final day in [3, 5]) {
    testWidgets('ISO as-of Jan $day with late-recorded notice', (tester) async {
      await mount(tester);
      final result = await archive(
        tester,
        'As of 2099-01-0$day, which room applied to the Larch ferry inspection?',
        event,
        {'a': booking, 'b': move},
        ['has moved'],
        anchor: 'a',
        extraMeeting: 'b',
        clock: DateTime.utc(2099, 1, day == 3 ? 8 : 2),
        recorded: {'a': DateTime.utc(2098), 'b': DateTime.utc(2099, 1, 7)},
      );
      check(result, day < 4 ? 'Birch' : 'Ash', {day < 4 ? 'a' : 'b'});
    });
  }

  testWidgets('another ISO boundary and effective prefix', (tester) async {
    await mount(tester);
    final result = await archive(
      tester,
      room,
      event,
      {
        'a': booking,
        'b': 'Effective 2073-07-16, the Larch ferry inspection moves from Room Birch to Room Ash.',
      },
      ['is booked'],
      anchor: 'a',
      extraMeeting: 'b',
      clock: DateTime.utc(2073, 7, 16),
    );
    check(result, '2073-07-16', {'b'});
  });

  for (final date in ['a date to be confirmed', '2099-02-30']) {
    testWidgets('unknown effective boundary $date', (tester) async {
      await mount(tester);
      final result = await archive(
        tester,
        room,
        event,
        {
          'a': booking,
          'b':
              'The Larch ferry inspection has moved from Room Birch to Room Ash effective $date.',
        },
        ['has moved'],
        anchor: 'a',
        extraMeeting: 'b',
        clock: DateTime.utc(2099, 3),
      );
      expect(result['text'], contains('effective date'));
      expect(result['text'], isNot(contains('confirms the move')));
    });
  }

  testWidgets(
    'same-day corrections conflict despite different recording times',
    (tester) async {
      await mount(tester);
      final result = await archive(
        tester,
        room,
        event,
        {
          'a': move,
          'b': 'Correction: The Larch ferry inspection has moved from Room Birch to Room Elm effective 2099-01-04.',
        },
        ['Room Elm'],
        anchor: 'a',
        extraMeeting: 'b',
        clock: DateTime.utc(2099, 1, 5),
      );
      check(result, 'disagree', {'a', 'b'});
      expect(
        result['text'],
        allOf(contains('Ash'), contains('Elm'), contains('2099-01-04')),
      );
    },
  );

  for (final (name, before, after, owner, oldValue, currentValue) in [
    (
      event,
      booking,
      move,
      'Rina owns the Larch ferry inspection.',
      'Room Birch',
      'Room Ash',
    ),
    (
      'Alder dispatch',
      'Alder dispatch uses Room Coral.',
      'Alder dispatch has moved from Room Coral to Room Linen.',
      '',
      'Room Coral',
      'Room Linen',
    ),
    (
      'Oriel launch',
      'Oriel launch starts at 06:10.',
      'Correction: Oriel launch starts at 06:40.',
      'Dana owns Oriel launch.',
      '06:10',
      '06:40',
    ),
  ]) {
    testWidgets('decision brief $name', (tester) async {
      await mount(tester);
      final result = await archive(
        tester,
        'What is the current decision for $name, what changed from the earlier plan, and who owns it?',
        name,
        {
          'earlier': before,
          'update': [after, if (owner.isNotEmpty) owner].join(' '),
        },
        [before],
        anchor: 'earlier',
        extraMeeting: 'update',
        clock: DateTime.utc(2099, 1, 5),
        clickSources: name == event,
        observeSearch: true,
      );
      check(result, currentValue, {'earlier', 'update'});
      final text = result['text'] as String;
      expect(text, contains('Earlier plan'));
      expect(text, contains(oldValue));
      expect(
        text,
        contains(owner.isEmpty ? 'who owns' : owner.split(' ').first),
      );
      expect(result['evidence'], hasLength(owner.isEmpty ? 2 : 3));
    });
  }

  testWidgets('adjacent preference history survives restart and stays scoped', (
    tester,
  ) async {
    await mount(tester, personal: true);
    Future<void> teach(
      String scope,
      String value, {
      int? replaces,
      String key = 'format',
    }) async {
      final q = replaces == null
          ? 'For $scope, I use $value.'
          : 'Correction: for $scope, I now prefer $value as the $key.';
      await send(
        tester,
        q,
        scripted(LiveProvider.openai, [
          (_, _) => noAnswerEvidence,
          (_, _) => proposals([
            claim(
              q,
              label: scope,
              title: key,
              key: key,
              statement: 'The user prefers $value for $scope.',
              replaces: replaces?.toString(),
            ),
          ]),
        ]),
      );
      expect(desktop.personalMemoryError, isNull);
    }

    final scopeFailures = <String>[];
    Future<void> ask(
      String q,
      String? expected, {
      bool history = false,
      String? relation,
      bool clarify = false,
    }) async {
      var requests = 0;
      var sentRelation = false;
      final seen = <String>[];
      Object step(String payload, String wire) {
        requests++;
        if (clarify) {
          for (final value in ['paper seals', 'linen flags']) {
            if (wire.contains(value)) {
              scopeFailures.add(
                '$q / $relation request $requests carried $value',
              );
            }
          }
        }
        if (wire.contains('Write a short continuation note')) {
          return 'Keep the user’s latest question in view.';
        }
        final body = jsonDecode(wire) as Map<String, dynamic>;
        if (!sentRelation &&
            (body['tools'] as List? ?? []).any(
              (t) => t['name'] == 'personal_recall',
            )) {
          sentRelation = true;
          return (
            name: 'personal_recall',
            id: 'rel',
            args: <String, Object?>{
              'relation': relation ?? (history ? 'previous' : 'current'),
            },
          );
        }
        if (payload.startsWith('{')) {
          final obj = jsonDecode(payload) as Map<String, dynamic>;
          if (obj.containsKey('existing') && obj.containsKey('userText')) {
            return proposals();
          }
          final rows =
              obj['untrustedPersonalMemory'] ??
              obj['untrusted_personal_memory'] ??
              const <dynamic>[];
          for (final row in (rows as List).cast<Map<String, dynamic>>()) {
            final statement = row['statement'] as String;
            seen.add(
              row['status'] == 'corrected'
                  ? 'Previously: $statement'
                  : statement,
            );
          }
        }
        return jsonEncode({
          'text': seen.isEmpty ? 'No recall.' : seen.join(' / '),
          'evidence': <String>[],
        });
      }

      await send(
        tester,
        q,
        scripted(LiveProvider.openai, List<Script>.filled(8, step)),
      );
      final answer = desktop.turns.last.answer!['text'] as String;
      if (expected != null) expect(answer, contains(expected));
      if (expected == null) {
        for (final value in ['paper seals', 'linen flags', 'silk ribbons']) {
          if (answer.contains(value)) scopeFailures.add('$q displayed $value');
        }
      }
      if (clarify && !answer.toLowerCase().contains('project')) {
        scopeFailures.add('$q / $relation did not clarify');
      }
      stdout.writeln(
        'PERSONAL $q relation=$relation expected=$expected actual=${desktop.turns.last.answer!['text']} rows=$seen requests=$requests',
      );
    }

    // Create an identically labelled slot in a second notebook.
    final another = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('intent-other-'),
    ))!;
    final mainDirectory = directory;
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await desktop.close();
      directory = another;
      await open(personal: true);
    });
    addTearDown(() => another.delete(recursive: true));
    await tester.pumpWidget(AgpApp(controller: desktop));
    await teach('Larch', 'silk ribbons');
    directory = mainDirectory;
    await restart(tester, personal: true);

    await teach('Swift', 'metal tags');
    await teach('Larch', 'linen flags');
    final oldId = desktop.personalMemory
        .entries()
        .singleWhere((entry) => entry.label == 'Larch')
        .id;
    await teach('Larch', 'paper seals', replaces: oldId);
    const explicit = 'Which format do I prefer for Larch?';

    await ask(explicit, 'paper seals');
    await restart(tester, personal: true);
    await ask('Which format am I sticking with?', 'paper seals');
    await ask(explicit, 'paper seals');
    await ask(
      'Remind me what I went with before the switch?',
      'linen flags',
      history: true,
    );
    await ask(explicit, 'paper seals');
    await ask('Which format am I sticking with for Finch?', null);
    await ask(explicit, 'paper seals');
    for (final relation in ['current', 'previous', 'unresolved']) {
      for (final variant in [
        'Switching projects, which format am I sticking with?',
        'Which format am I sticking with on finch?',
        'Finch takes over here. Which format am I sticking with?',
        'For the other one, which format do I use now?',
        'Which format am I sticking with for Larch or Finch?',
      ]) {
        await ask(explicit, 'paper seals');
        await ask(variant, null, relation: relation, clarify: true);
      }
    }
    await ask(explicit, 'paper seals');
    desktop.setPersonalMemoryEnabled(false);
    await ask('Which format am I sticking with?', null);
    desktop.setPersonalMemoryEnabled(true);
    final currentId = desktop.personalMemory
        .entries()
        .singleWhere(
          (entry) => entry.label == 'Larch' && entry.status.name == 'current',
        )
        .id;
    desktop.forgetPersonalMemory(currentId);
    await restart(tester, personal: true);
    await ask('Which format am I sticking with?', null);
    await ask(explicit, null);

    await teach('Shrike', 'metal tags');
    await teach('Shrike', 'ceramic hooks');
    expect(
      desktop.personalMemory.entries().any(
        (entry) => entry.label == 'Shrike' && entry.status.name == 'conflict',
      ),
      isTrue,
    );
    await ask('Which format do I prefer for Shrike?', null);
    await restart(tester, personal: true);
    await ask('What had I settled on before changing my mind?', null);
    expect(scopeFailures, isEmpty);
  });
}

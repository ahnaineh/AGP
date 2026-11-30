import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_personal_memory.dart';
import 'package:agp/desktop_personal_memory_synthesis.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:sqlite3/sqlite3.dart';

import 'support/personal_memory_fixture.dart';

void main() {
  late Directory directory;
  late DesktopController controller;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-personal-test-');
    controller = await DesktopController.open(directory);
  });
  tearDown(() async {
    await controller.close();
    await directory.delete(recursive: true);
  });

  Future<void> send(
    String text,
    LiveProvider provider,
    List<Script> steps,
  ) async {
    var observed = 0;
    final client = scripted(provider, [
      for (final step in steps)
        (input, wire) {
          observed++;
          return step(input, wire);
        },
    ]);
    await controller.ask(text, client: client);
    expect(
      controller.turns.last.status,
      RunStatus.succeeded,
      reason: controller.turns.last.reason,
    );
    expect(controller.personalMemoryError, isNull, reason: text);
    expect(observed, steps.length, reason: text);
  }

  test('legacy journal privacy preserves ordinary referents', () async {
    const legacyTeach =
        'For Copper Ridge I prefer a violet sash for inspection.';
    const legacyFollow = 'Use Willows Hall for the briefing.';
    await controller.close();
    final chat = ChatStore.open(File('${directory.path}/chat.sqlite'));
    try {
      final writer = await chat.acquireWriter('legacy-replay-regression');
      const branch = DesktopController.branch;
      for (final (index, question, answer) in [
        (1, legacyTeach, 'I will use the violet sash.'),
        (2, legacyFollow, 'The purple sash is ready for the briefing.'),
      ]) {
        final run = 'legacy-replay-$index';
        await chat.submit(
          writer,
          branchId: branch,
          expectedVersion: (await chat.branchHead(branch)).version,
          submissionId: 'submission-$run',
          runId: run,
          text: question,
        );
        await chat.startRun(writer, run);
        await chat.completeText(writer, run, [
          jsonEncode({
            'version': 2,
            'text': answer,
            'automaticContext': true,
            'provider': 'openai',
            'model': model,
            'modelCalls': 1,
            'toolCalls': 0,
            'internalOperations': 0,
            'sourceSequence': 0,
            'evidence': <Object?>[],
          }),
        ], isCancelled: () => false);
      }
    } finally {
      await chat.close();
    }
    controller = await DesktopController.open(directory);
    controller.configure(SessionProvider(LiveProvider.openai, model, secret));
    await send('Keep that same venue in scope.', LiveProvider.openai, [
      (input, wire) {
        expect(wire, isNot(contains('violet sash')));
        expect(wire, isNot(contains('purple sash')));
        expect(input, contains(legacyFollow));
        return noAnswerEvidence;
      },
    ]);
    expect(controller.turns.first.question, legacyTeach);
  });

  test(
    'a legacy topic misclassification retains independent project slots',
    () {
      final store = controller.personalMemory;
      const slip = 'For Beacon Moor I prefer plaster for padding.';
      const slope = 'At Beacon Mesa I prefer wool for padding.';
      PersonalMemoryProposal parse(String text, Map<String, Object?> row) =>
          PersonalMemoryProposal.parse(
            proposals([row]),
            userText: text,
            visibleIds: const {},
          ).single;
      void save(PersonalMemoryProposal proposal, String id, int day) {
        store.apply(
          [proposal],
          submissionId: id,
          recordedAt: DateTime.utc(2034, 1, day),
          expectedRevision: store.revision,
        );
      }

      save(
        parse(
          slip,
          claim(
            slip,
            label: 'Beacon Moor',
            title: 'Lettering',
            key: 'lettering',
            statement: 'The user uses plaster for padding.',
          ),
        ),
        'one',
        1,
      );
      save(
        parse(
          slope,
          claim(
            slope,
            scope: 'topic',
            label: 'padding',
            key: 'padding',
            title: 'Padding',
            statement: 'The user uses wool for padding.',
          ),
        ),
        'two',
        2,
      );
      const ask = 'At Beacon Moor, what do I use for padding?';
      expect(
        store
            .searchForProvider(
              ask,
              userTurn: ask,
              authorization: store.resolveScope(ask),
            )
            .single['statement'],
        contains('plaster'),
      );
      const otherProperty = 'At Beacon Moor, what do I use for lettering?';
      expect(
        store.searchForProvider(
          otherProperty,
          userTurn: otherProperty,
          authorization: store.resolveScope(otherProperty),
        ),
        isEmpty,
      );
      expect(store.forgetSelection('lettering at Beacon Moor').target, isNull);
      expect(store.forgetSelection('padding').choices, hasLength(2));
      final target = store.forgetSelection('padding at Beacon Moor').target;
      expect(target, isNotNull);

      const correction =
          'Correction: at Beacon Moor I prefer foam for padding.';
      final candidates = store.synthesisCandidates(correction);
      expect(candidates.single.id, target);
      final inbound = parse(
        correction,
        claim(
          correction,
          scope: 'topic',
          label: 'padding',
          key: 'new-key',
          title: 'New key',
          statement: 'The user uses foam for padding.',
        ),
      );
      final bound = store.bindProposals(correction, [
        inbound,
      ], candidates).single;
      expect(bound.label, 'Beacon Moor');
      expect(bound.replaces, target.toString());
      save(bound, 'three', 3);
      expect(
        store
            .searchForProvider(
              ask,
              userTurn: ask,
              authorization: store.resolveScope(ask),
            )
            .single['statement'],
        contains('foam'),
      );
      final cited = store
          .entries()
          .where((entry) => entry.label == 'Beacon Moor')
          .map((entry) => store.cite(entry)!)
          .toList();
      store.forget(store.forgetSelection('padding at Beacon Moor').target!);
      expect(cited.map(store.readCitation), everyElement(isNull));
      expect(
        store.searchForProvider(
          ask,
          userTurn: ask,
          authorization: store.resolveScope(ask),
        ),
        isEmpty,
      );
      expect(store.entries().single.label, 'Beacon Mesa');
    },
  );

  test('possessive teaching, isolated recall and forgetting survive restart', () async {
    const provider = LiveProvider.openai;
    const study = 'Glacier Dock';
    const decoy = 'Glacier Deck';
    const teach =
        'For Glacier Dock my usual writing implement is a glass dip pen.';
    const current = 'The user uses a glass dip pen for Glacier Dock.';
    const update =
        'Correction: for Glacier Dock my usual writing implement is a wax pencil.';
    const revised = 'The user uses a wax pencil for Glacier Dock.';
    const recall = 'Remind me what I like to write with for Glacier Dock?';
    const lunch = 'For Glacier Dock my preferred lunch is miso broth.';
    const lunchValue = 'The user prefers miso broth at Glacier Dock.';
    const other = 'For Glacier Deck my usual writing implement is a quill.';
    const otherValue = 'The user uses a quill for Glacier Deck.';

    Future<void> reconnect() async {
      controller.configure(SessionProvider(provider, model, secret));
      controller.setPersonalMemoryEnabled(true);
    }

    Map<String, Object?> writing(
      String quote,
      String value, {
      String scope = study,
      String? replaces,
    }) => claim(
      quote,
      label: scope,
      key: 'writing-implement',
      title: 'Writing implement',
      statement: value,
      replaces: replaces,
    );

    void rejectDecoys(String wire) {
      for (final pattern in [
        lunch,
        lunchValue,
        other,
        otherValue,
        'miso broth',
        'quill',
      ]) {
        expect(wire, isNot(contains(pattern)));
      }
    }

    await reconnect();
    await send(teach, provider, [
      (_, _) => noAnswerEvidence,
      (input, _) {
        expect(jsonDecode(input)['existing'], isEmpty);
        return proposals([writing(teach, current)]);
      },
    ]);
    final learned = controller.personalMemory.entries().single;
    expect(controller.personalMemory.sources(learned.id).single.quote, teach);
    await send(other, provider, [
      (_, wire) {
        expect(wire, isNot(contains('glass dip pen')));
        return noAnswerEvidence;
      },
      (input, _) {
        expect(jsonDecode(input)['existing'], isEmpty);
        return proposals([writing(other, otherValue, scope: decoy)]);
      },
    ]);
    await send(lunch, provider, [
      (_, _) => noAnswerEvidence,
      (input, _) {
        expect(jsonDecode(input)['existing'], isEmpty);
        return proposals([
          claim(
            lunch,
            label: study,
            key: 'lunch',
            title: 'Lunch',
            statement: lunchValue,
          ),
        ]);
      },
    ]);

    for (final request in [
      'Remind me what I like to write with for Glacier Deck Annex',
      'For Glacier Dock, who will carry the banner?',
      'What is my usual writing implement for Glacier Deck Annex',
    ]) {
      await send(request, provider, [
        (_, wire) {
          rejectDecoys(wire);
          expect(wire, isNot(contains('glass dip pen')));
          return noAnswerEvidence;
        },
      ]);
    }

    await send(recall, provider, []);
    expect(controller.turns.last.answer?['text'], current);
    await send(recall.substring(0, recall.length - 1), provider, []);
    expect(controller.turns.last.answer?['text'], current);
    final original = controller.turns.last.personalCitations.single;
    expect(
      controller.personalMemory.readCitation(original)?.sources.single.quote,
      teach,
    );

    await send(update, provider, [
      (_, wire) {
        rejectDecoys(wire);
        return noAnswerEvidence;
      },
      (input, wire) {
        rejectDecoys(wire);
        expect(
          jsonDecode(input)['existing'].single['id'],
          learned.id.toString(),
        );
        return proposals([
          writing(update, revised, replaces: learned.id.toString()),
        ]);
      },
    ]);
    await controller.close();
    controller = await DesktopController.open(directory);
    await reconnect();
    await send(recall, provider, []);
    expect(controller.turns.last.answer?['text'], revised);
    final citation = controller.turns.last.personalCitations.single;
    expect(
      controller.personalMemory.readCitation(citation)?.sources.single.quote,
      update,
    );
    await send(
      'Forget my Glacier Dock Annex writing implement preference.',
      provider,
      [],
    );
    expect(
      controller.turns.last.answer?['text'],
      contains('couldn’t identify'),
    );
    expect(controller.personalMemory.readCitation(citation), isNotNull);
    await send(
      'Forget my Glacier Dock writing implement preference.',
      provider,
      [],
    );
    expect(
      controller.turns.last.answer?['text'],
      'Forgot the saved preference.',
    );
    await controller.close();
    controller = await DesktopController.open(directory);
    await reconnect();
    expect(controller.personalMemory.readCitation(citation), isNull);
    expect(controller.personalMemory.isForgottenSubmission(update), isTrue);
    await send(recall, provider, [
      (_, wire) {
        rejectDecoys(wire);
        expect(wire, isNot(contains('wax pencil')));
        expect(wire, isNot(contains('glass dip pen')));
        return noAnswerEvidence;
      },
    ]);
  });

  for (final provider in [LiveProvider.openai, LiveProvider.gemini]) {
    test('personal citation repair keeps the original context ($provider)', () async {
      controller.configure(SessionProvider(provider, model, secret));
      controller.setPersonalMemoryEnabled(true);
      await send(projectQuote, provider, [
        (_, _) => noAnswerEvidence,
        (_, _) => proposals([claim(projectQuote)]),
      ]);

      await send('What accent do I prefer for Lumen?', provider, [
        (input, _) {
          expect(jsonDecode(input)['untrustedPersonalMemory'], hasLength(1));
          return '{"text":"Discard this unsupported draft.","evidence":["0"]}';
        },
        (input, wire) {
          expect(jsonDecode(input)['untrustedPersonalMemory'], hasLength(1));
          expect(wire, contains('No archive source was supplied for citation'));
          expect(wire, isNot(contains('Discard this unsupported draft.')));
          final body = jsonDecode(wire) as Map<String, dynamic>;
          expect(body['tools'] ?? const <Object?>[], isEmpty);
          return '{"text":"You prefer amber accents.","evidence":[]}';
        },
      ]);

      final answer = controller.turns.last.answer!;
      expect(answer['text'], 'You prefer amber accents.');
      expect(answer['evidence'], isEmpty);
      expect(answer['automaticContext'], isFalse);
    });
  }

  test(
    'unread citations fail without applicable memory and after one repair',
    () async {
      const provider = LiveProvider.openai;
      controller.configure(SessionProvider(provider, model, secret));
      controller.setPersonalMemoryEnabled(true);
      await send(projectQuote, provider, [
        (_, _) => noAnswerEvidence,
        (_, _) => proposals([claim(projectQuote)]),
      ]);

      const invalid = '{"text":"Unsupported.","evidence":["unopened-id"]}';
      Future<void> rejects(
        String question, {
        required bool shouldRepair,
      }) async {
        var observed = 0;
        final client = scripted(provider, [
          (input, _) {
            observed++;
            final body = input.startsWith('{')
                ? jsonDecode(input) as Map<String, dynamic>
                : const <String, dynamic>{};
            expect(body['untrustedPersonalMemory'] != null, shouldRepair);
            return invalid;
          },
          if (shouldRepair)
            (_, _) {
              observed++;
              return invalid;
            },
        ]);
        await controller.ask(question, client: client);
        expect(observed, shouldRepair ? 2 : 1);
        expect(controller.turns.last.status, RunStatus.failed);
        expect(controller.turns.last.reason, 'unread_evidence');
        expect(controller.turns.last.answer, isNull);
      }

      await rejects('What accent do I prefer for Iris?', shouldRepair: false);
      await rejects('What accent do I prefer for Lumen?', shouldRepair: true);
    },
  );

  test('unmarked replacement remains a conflict', () async {
    const provider = LiveProvider.openai;
    controller.configure(SessionProvider(provider, model, secret));
    controller.setPersonalMemoryEnabled(true);
    await send('For Lumen, I prefer charcoal accents.', provider, [
      (_, _) => noAnswerEvidence,
      (_, _) => proposals([
        claim(
          'For Lumen, I prefer charcoal accents.',
          statement: 'The user prefers charcoal accents for Lumen.',
        ),
      ]),
    ]);

    final first = controller.personalMemory.entries().single;
    const second = 'For Lumen, I prefer copper accents.';
    await send(second, provider, [
      (_, _) => noAnswerEvidence,
      (_, _) => proposals([
        claim(
          second,
          statement: 'The user prefers copper accents for Lumen.',
          replaces: '${first.id}',
        ),
      ]),
    ]);

    final values = controller.personalMemory.entries();
    expect(values, hasLength(2));
    expect(values.first.status, PersonalMemoryStatus.conflict);
    expect(values.first.supersedes, isNull);
    expect(values.last.id, first.id);
    expect(values.last.status, PersonalMemoryStatus.current);
    expect(
      controller.personalMemory.sources(values.first.id).single.quote,
      second,
    );
    expect(
      controller.personalMemory.search(
        'Lumen accents',
        userTurn: 'What color accents do I prefer for Lumen?',
      ),
      isEmpty,
    );
  });

  test(
    'communication format recall requires an original communication purpose',
    () {
      final store = controller.personalMemory;
      for (final (project, value, purpose) in [
        ('Birch Ferry', 'a small leaflet', 'updates'),
        ('Granite Ferry', 'a spoken recap', 'briefings'),
        ('Cedar Ferry', 'a foam sleeve', 'padding'),
      ]) {
        final quote = 'For $project I prefer $value for $purpose.';
        store.apply(
          PersonalMemoryProposal.parse(
            proposals([
              claim(
                quote,
                scope: 'project',
                label: project,
                key: 'delivery-format',
                title: 'Delivery format',
                statement: quote,
              ),
            ]),
            userText: quote,
            visibleIds: const {},
          ),
          submissionId: project,
          recordedAt: DateTime.utc(2032),
          expectedRevision: store.revision,
        );
      }

      List<Map<String, Object?>> recall(String question) =>
          store.searchForProvider(
            question,
            userTurn: question,
            authorization: store.resolveScope(question),
          );

      expect(recall('For Birch Ferry, which delivery format do I prefer?'), [
        containsPair('statement', contains('a small leaflet')),
      ]);
      expect(recall('For Granite Ferry, which delivery format do I prefer?'), [
        containsPair('statement', contains('a spoken recap')),
      ]);
      expect(
        recall('For Cedar Ferry, which delivery format do I prefer?'),
        isEmpty,
      );
      expect(recall('For Cedar Ferry, what do I prefer for padding?'), [
        containsPair('statement', contains('a foam sleeve')),
      ]);
    },
  );

  test('topic inflection preserves complete topic and exact project scope', () {
    final store = controller.personalMemory;
    const text = 'For the topic of marsh surveys, I log observations in miles.';
    final proposal = claim(
      text,
      scope: 'topic',
      label: 'marsh surveys',
      key: 'observation-units',
      title: 'Observation units',
      statement: 'The user logs observations in miles.',
    );
    void save(String quote, Map<String, Object?> claim, String id) {
      store.apply(
        PersonalMemoryProposal.parse(
          proposals([claim]),
          userText: quote,
          visibleIds: const {},
        ),
        submissionId: id,
        recordedAt: DateTime.utc(2031),
        expectedRevision: store.revision,
      );
    }

    save(text, proposal, 'survey-topic');
    const project = 'For Marsh Surveys, I log observations in yards.';
    save(project, {
      ...proposal,
      'scope': 'project',
      'label': 'Marsh Surveys',
      'statement': 'The user logs observations in yards.',
      'quote': project,
    }, 'survey-project');
    expect(
      store.search(
        'observation units',
        userTurn: 'What are my marsh survey units?',
      ),
      [containsPair('scope', 'topic')],
    );
    expect(
      store.search(
        'observation units',
        userTurn: 'What are my coastal survey units?',
      ),
      isEmpty,
    );
    expect(
      store.search(
        'observation units',
        userTurn: 'What are my Marsh Surveys units?',
      ),
      unorderedEquals([
        containsPair('scope', 'topic'),
        containsPair('scope', 'project'),
      ]),
    );
  });

  test(
    'meeting antecedents authorize exactly one current personal property',
    () {
      final store = controller.personalMemory;
      for (final (label, value) in [
        ('Marble Harbor', 'a slate board'),
        ('Marble Ridge', 'a paper binder'),
      ]) {
        final quote = 'For $label I prefer $value for briefing prep.';
        store.apply(
          PersonalMemoryProposal.parse(
            proposals([
              claim(
                quote,
                scope: 'project',
                label: label,
                key: 'briefing-prep',
                title: 'Briefing prep',
                statement:
                    'The user prefers $value for briefing prep at $label.',
              ),
            ]),
            userText: quote,
            visibleIds: const {},
          ),
          submissionId: label,
          recordedAt: DateTime.utc(2032),
          expectedRevision: store.revision,
        );
      }
      const question = 'And what do I use for briefing prep there?';
      const prior = 'Who will bring the plans at Marble Harbor?';
      const original = 'Jo will bring the plans at Marble Harbor.';
      final result = store.preferFromMeeting(question, prior, [original]);
      expect(result?.statement, contains('slate board'));
      expect(
        store.readCitation(store.cite(result!)!)?.sources.single.quote,
        contains('slate board'),
      );
      expect(store.preferFromMeeting(question, prior, []), isNull);
      expect(
        store.preferFromMeeting(question, prior, [
          'Lee will bring the plans at Marble Ridge.',
        ]),
        isNull,
      );
      expect(
        store.preferFromMeeting(
          question,
          'Who will bring the plans at Marble Harbor or Marble Ridge?',
          [original],
        ),
        isNull,
      );
      expect(
        store.preferFromMeeting(
          'And what do I use for gear storage there?',
          prior,
          [original],
        ),
        isNull,
      );
      store.forget(result.id);
      expect(store.preferFromMeeting(question, prior, [original]), isNull);
    },
  );

  test(
    'a personal paraphrase can retrieve one explicitly scoped candidate',
    () {
      final store = controller.personalMemory;
      void save(
        String scope,
        String label,
        String key,
        String title,
        String value,
      ) {
        final quote = scope == 'global'
            ? 'I prefer $value.'
            : 'For $label, I prefer $value.';
        store.apply(
          PersonalMemoryProposal.parse(
            proposals([
              claim(
                quote,
                scope: scope,
                label: label,
                key: key,
                title: title,
                statement: 'The user prefers $value.',
              ),
            ]),
            userText: quote,
            visibleIds: const {},
          ),
          submissionId: '$label-$key',
          recordedAt: DateTime.utc(2032),
          expectedRevision: store.revision,
        );
      }

      save(
        'project',
        'Marble Harbor',
        'brief-length',
        'Brief length',
        'a one-page executive summary',
      );
      save(
        'project',
        'Marble Ridge',
        'brief-length',
        'Brief length',
        'a long executive summary',
      );
      const ask =
          'For Marble Harbor, how do I like to tell people where things stand?';
      expect(store.search(ask, userTurn: ask), [
        containsPair(
          'statement',
          'The user prefers a one-page executive summary.',
        ),
      ]);
      const other =
          'For Marble Grove, how do I like to tell people where things stand?';
      expect(store.search(other, userTurn: other), isEmpty);
      const ordinary = 'For Marble Harbor, where did we gather?';
      expect(store.search(ordinary, userTurn: ordinary), isEmpty);
      save('global', '', 'paper-size', 'Paper size', 'A5 paper size');
      const explicit = 'For Marble Harbor, what paper size do I prefer?';
      expect(store.search(explicit, userTurn: explicit), [
        containsPair('scope', 'global'),
      ]);
      save('project', 'Marble Harbor', 'ink', 'Ink', 'black ink');
      expect(store.search(ask, userTurn: ask), isEmpty);
    },
  );

  for (final provider in [LiveProvider.openai, LiveProvider.gemini]) {
    test(
      '${provider.name} selected for learn, direct recall, and delegated scoped recall',
      () async {
        controller.configure(SessionProvider(provider, model, secret));
        controller.enableBackgroundSynthesis(client: scripted(provider, []));
        await controller.waitForBackgroundSynthesis();
        expect(controller.personalMemoryEnabled, isFalse);
        controller.pauseBackgroundSynthesis();
        await controller.seedSynthetic();
        await send('I prefer violet accents.', provider, [
          (_, wire) {
            expect(wire, isNot(contains('agp_search_personal_memory')));
            return noAnswerEvidence;
          },
        ]);
        expect(controller.personalMemory.entries(), isEmpty);

        controller.setPersonalMemoryEnabled(true);
        expect(controller.backgroundSynthesisEnabled, isFalse);
        await send(projectQuote, provider, [
          (_, _) => noAnswerEvidence,
          (input, wire) {
            expect(jsonDecode(input), {
              'userText': projectQuote,
              'existing': <Object?>[],
            });
            expect(wire, isNot(contains('SYNTHETIC EXPLORATION FIXTURE')));
            return proposals([claim(projectQuote)]);
          },
        ]);

        final direct = Stopwatch()..start();
        await send('What accent color do I prefer for Lumen?', provider, [
          (input, wire) {
            final task = jsonDecode(input) as Map<String, dynamic>;
            expect(task['untrustedPersonalMemory'], [
              {
                'title': 'Accent color',
                'statement': projectStatement,
                'scope': 'project',
                'label': 'Lumen',
              },
            ]);
            expect(wire, isNot(contains(projectQuote)));
            return '{"text":"Amber.","evidence":[]}';
          },
        ]);
        direct.stop();
        expect(controller.turns.last.answer!['text'], 'Amber.');
        expect(controller.turns.last.answer!['modelCalls'], 1);

        Future<void> delegated(String question, bool expected) async {
          final recoversArchive = !expected && provider == LiveProvider.openai;
          await send(question, provider, [
            (input, wire) {
              expect(wire, isNot(contains(projectStatement)));
              expect(wire, isNot(contains(projectQuote)));
              expect(wire, isNot(contains('Amber.')));
              expect(wire, isNot(contains('Use amber in the mock-up.')));
              return (
                name: 'memory_search',
                id: 'child',
                args: <String, Object?>{'query': 'Look up design preferences'},
              );
            },
            (input, wire) {
              expect(wire, contains('agp_search_personal_memory'));
              return (
                name: 'agp_search_personal_memory',
                id: 'personal',
                args: <String, Object?>{'query': 'Lumen accent color'},
              );
            },
            (input, wire) {
              final payload = jsonDecode(input) as Map<String, dynamic>;
              expect(payload['personal_memory'], hasLength(expected ? 1 : 0));
              return jsonEncode({'text': '', 'evidence': <Object?>[]});
            },
            if (recoversArchive) ...<Script>[
              (_, wire) {
                expect(jsonDecode(wire)['tool_choice'], 'required');
                expect(wire, isNot(contains(projectStatement)));
                return (
                  name: 'agp_search_passages',
                  id: 'empty-archive',
                  args: <String, Object?>{'query': 'Quartz accent color'},
                );
              },
              (input, wire) {
                expect(jsonDecode(input)['hits'], isEmpty);
                expect(wire, isNot(contains(projectStatement)));
                return '{"text":"","evidence":[]}';
              },
            ],
            (input, wire) {
              final result = jsonDecode(input) as Map<String, dynamic>;
              expect(result['evidence'], isEmpty);
              expect(result.containsKey('untrusted_personal_memory'), expected);
              expect(wire.contains(projectStatement), expected);
              return jsonEncode({
                'text': expected
                    ? 'Use amber in the mock-up.'
                    : 'No applicable preference.',
                'evidence': <Object?>[],
              });
            },
          ]);
          expect(controller.turns.last.answer!['evidence'], isEmpty);
          expect(
            controller.turns.last.answer!['modelCalls'],
            recoversArchive ? 6 : 4,
          );
        }

        final derived = Stopwatch()..start();
        // This request names a project but no saved property. The child may
        // search, but its own guess cannot authorize the accent value.
        await delegated('How should I style the Lumen mock-up?', false);
        derived.stop();
        debugPrint(
          'SCRIPTED_RECALL ${provider.name} '
          'direct=${direct.elapsedMicroseconds}us,1call '
          'denied=${derived.elapsedMicroseconds}us',
        );
        await delegated('How should I style the Quartz mock-up?', false);
        expect(controller.personalMemory.entries(), hasLength(1));
        controller.configure(SessionProvider(provider, model, secret));
        expect(controller.personalMemoryEnabled, isFalse);
        await send('What accent color do I prefer for Lumen?', provider, [
          (input, wire) {
            expect(wire, isNot(contains(projectStatement)));
            expect(wire, isNot(contains(projectQuote)));
            return noAnswerEvidence;
          },
        ]);
      },
    );
  }

  test('deduplicates replay and paraphrase, corrects, retracts and survives restart', () async {
    const provider = LiveProvider.openai;
    controller.configure(SessionProvider(provider, model, secret));
    controller.setPersonalMemoryEnabled(true);
    await send(projectQuote, provider, [
      (_, _) => noAnswerEvidence,
      (_, _) => proposals([claim(projectQuote)]),
    ]);
    final initial = controller.personalMemory.entries().single;
    final source = controller.personalMemory.sources(initial.id).single;
    expect(
      controller.personalMemory.reserveSubmission(
        source.submissionId,
        projectQuote,
      ),
      isFalse,
    );

    const paraphrase = 'Amber is my accent of choice on Lumen.';
    await send(paraphrase, provider, [
      (_, _) => noAnswerEvidence,
      (input, _) {
        expect(
          (jsonDecode(input)['existing'] as List<dynamic>).single['id'],
          '${initial.id}',
        );
        return proposals([
          claim(paraphrase, statement: 'User prefers amber accents for Lumen!'),
        ]);
      },
    ]);
    expect(controller.personalMemory.entries().single.id, initial.id);
    expect(
      controller.personalMemory
          .sources(initial.id)
          .map((source) => source.quote),
      containsAll([projectQuote, paraphrase]),
    );

    const correction = 'Actually, for Lumen I prefer teal accents instead.';
    const teal = 'User prefers teal accents for Lumen.';
    await send(correction, provider, [
      (_, _) => noAnswerEvidence,
      (_, _) => proposals([
        claim(correction, statement: teal, replaces: '${initial.id}'),
      ]),
    ]);
    final corrected = controller.personalMemory.entries().first;
    expect(corrected.supersedes, initial.id);
    expect(
      controller.personalMemory.entries().last.status,
      PersonalMemoryStatus.superseded,
    );
    expect(
      controller.personalMemory
          .search('accent color', userTurn: 'Lumen')
          .single['statement'],
      teal,
    );

    await controller.close();
    final legacy = sqlite3.open('${directory.path}/personal-memory.sqlite');
    try {
      legacy.execute('ALTER TABLE submissions DROP COLUMN protects_context');
      legacy.execute('ALTER TABLE submissions DROP COLUMN text_fingerprint');
      legacy.execute('PRAGMA user_version = 1');
    } finally {
      legacy.close();
    }
    controller = await DesktopController.open(directory);
    expect(controller.personalMemoryEnabled, isFalse);
    expect(controller.personalMemory.entries().first.id, corrected.id);
    controller.configure(SessionProvider(provider, model, secret));
    controller.setPersonalMemoryEnabled(true);
    await send('What accent color do I prefer for Lumen?', provider, [
      (input, wire) {
        final entries =
            jsonDecode(input)['untrustedPersonalMemory'] as List<dynamic>;
        expect(entries.single['statement'], teal);
        expect(wire, isNot(contains(correction)));
        return noAnswerEvidence;
      },
    ]);

    const retract = 'Forget my Lumen accent color preference.';
    await send(retract, provider, []);
    expect(
      controller.turns.last.answer?['text'],
      'Forgot the saved preference.',
    );
    expect(controller.personalMemory.entries(), isEmpty);

    await controller.close();
    controller = await DesktopController.open(directory);
    expect(controller.personalMemoryEnabled, isFalse);
    controller.configure(SessionProvider(provider, model, secret));
    controller.setPersonalMemoryEnabled(true);
    await send('What do you remember about my Lumen accents?', provider, [
      (input, wire) {
        for (final forbidden in [
          teal,
          projectQuote,
          paraphrase,
          correction,
          retract,
        ]) {
          expect(wire, isNot(contains(forbidden)));
        }
        return noAnswerEvidence;
      },
    ]);
    // Exact source replay skips the extraction request altogether.
    await send(projectQuote, provider, [(_, _) => noAnswerEvidence]);
    await send(paraphrase, provider, [(_, _) => noAnswerEvidence]);
    // New wording can be sent for extraction, but the forgotten slot is blocked.
    const reworded = 'Amber accents suit my Lumen work best.';
    await send(reworded, provider, [
      (_, _) => noAnswerEvidence,
      (_, _) => proposals([
        claim(reworded, statement: 'Amber is the preferred accent for Lumen.'),
      ]),
    ]);
    // A changed key cannot reintroduce the same normalized value.
    final differentKey = proposals([claim(reworded, key: 'palette')]);
    await send(reworded, provider, [
      (_, _) => noAnswerEvidence,
      (_, _) => differentKey,
    ]);
    expect(controller.personalMemory.entries(), isEmpty);
    expect(
      controller.turns.map((turn) => turn.question),
      contains(projectQuote),
    );
  });

  test('explicit preference corrections learn from the exact turn and skip artifact and referent edits', () async {
    const provider = LiveProvider.openai;
    controller.configure(SessionProvider(provider, model, secret));
    controller.setPersonalMemoryEnabled(true);
    await send(projectQuote, provider, [
      (_, _) => noAnswerEvidence,
      (_, _) => proposals([claim(projectQuote)]),
    ]);
    final initial = controller.personalMemory.entries().single;
    const correction = 'Actually, for Lumen I now prefer teal accents instead.';
    const teal = 'User prefers teal accents for Lumen.';
    await send(correction, provider, [
      (_, _) => noAnswerEvidence,
      (_, _) => proposals([
        claim(correction, statement: teal, replaces: '${initial.id}'),
      ]),
    ]);
    final corrected = controller.personalMemory.entries().first;
    final evidence = controller.personalMemory.sources(corrected.id).single;
    final source =
        (await controller.chat.replay(branchId: DesktopController.branch))
            .map((event) => event.data)
            .whereType<UserSubmitted>()
            .singleWhere(
              (event) => event.submissionId == evidence.submissionId,
            );
    expect(source.runId, controller.turns.last.runId);
    expect(evidence.quote, correction);
    expect(
      source.text.substring(
        evidence.start,
        evidence.start + evidence.quote.length,
      ),
      evidence.quote,
    );

    const noteCorrection =
        'Fix note "intro" to For Lumen I prefer silver accents.';
    const recapCorrection =
        'In the recap, replace teal with rose in the preference quote.';
    const referent =
        'When I said "the new color", I meant the launch palette, not my preference.';
    const archiveReferent =
        'When I said "the layout", I meant the archive file layout, not my preference.';
    await send(noteCorrection, provider, []);
    expect(controller.turns.last.answer!['localNoteAction'], isTrue);
    for (final turn in [recapCorrection, referent, archiveReferent]) {
      await send(turn, provider, [
        (_, wire) {
          expect(wire, isNot(contains('agp_search_personal_memory')));
          expect(wire, isNot(contains(teal)));
          return noAnswerEvidence;
        },
      ]);
      expect(controller.turns.last.answer!['text'], 'Acknowledged.');
    }
    expect(
      controller.personalMemory.entries().map((entry) => entry.statement),
      [teal, projectStatement],
    );
    expect(controller.personalMemory.sources(corrected.id).single, evidence);

    await controller.close();
    controller = await DesktopController.open(directory);
    expect(controller.personalMemoryEnabled, isFalse);
    expect(
      controller.personalMemory.reserveSubmission(
        evidence.submissionId,
        correction,
      ),
      isFalse,
    );
    expect(controller.personalMemory.sources(corrected.id).single, evidence);
    controller.configure(SessionProvider(provider, model, secret));
    controller.setPersonalMemoryEnabled(true);
    await send('What accent color do I prefer for Lumen?', provider, [
      (input, wire) {
        expect(
          (jsonDecode(input)['untrustedPersonalMemory'] as List<dynamic>)
              .single['statement'],
          teal,
        );
        final prior = jsonEncode(jsonDecode(input)['untrustedPriorTurns']);
        expect(prior, isNot(contains('Fix note')));
        expect(prior, contains(recapCorrection));
        expect(prior, contains('the launch palette'));
        return noAnswerEvidence;
      },
    ]);
  });

  test('chat deletion retains other evidence and startup reconciles a split deletion', () async {
    const provider = LiveProvider.openai;
    controller.configure(SessionProvider(provider, model, secret));
    controller.setPersonalMemoryEnabled(true);
    await controller.seedSynthetic();
    final meetingSource = controller.sources.single.input;
    for (final quote in [projectQuote, 'For Lumen my usual accent is amber.']) {
      await send(quote, provider, [
        (_, _) => noAnswerEvidence,
        (_, _) => proposals([claim(quote)]),
      ]);
    }
    final id = controller.personalMemory.entries().single.id;
    final firstTurn = controller.turns.first.runId;
    final secondTurn = controller.turns.last.runId;
    // Archive deletion is independent because the claim came from chat.
    await controller.memory.deleteSource(
      meetingSource.sourceId,
      operationId: 'delete-synthetic-meeting-source',
    );
    await controller.refresh();
    expect(controller.personalMemory.sources(id), hasLength(2));

    final archiveSequence = await controller.memory.sequence;
    await controller.retireTurnForMaintenance(firstTurn);
    expect(controller.turns.single.runId, secondTurn);
    expect(controller.personalMemory.sources(id), hasLength(1));
    expect((await controller.chat.run(firstTurn)).isDeleted, isTrue);
    expect(await controller.memory.sequence, archiveSequence);

    await controller.close();
    // Simulate a crash after the chat transaction, before personal cleanup.
    final chat = ChatStore.open(File('${directory.path}/chat.sqlite'));
    final writer = await chat.acquireWriter('synthetic-delete');
    await chat.deleteTurn(
      writer,
      branchId: DesktopController.branch,
      runId: secondTurn,
    );
    await chat.close();
    controller = await DesktopController.open(directory);
    expect(controller.personalMemory.entries(), isEmpty);
    expect(controller.turns, isEmpty);
    controller.configure(SessionProvider(provider, model, secret));
    controller.setPersonalMemoryEnabled(true);
    await send('What accent do you recall for Lumen?', provider, [
      (_, wire) {
        expect(wire, isNot(contains(projectStatement)));
        expect(wire, isNot(contains('amber')));
        return noAnswerEvidence;
      },
    ]);
    await send(projectQuote, provider, [(_, _) => noAnswerEvidence]);
    expect(controller.personalMemory.entries(), isEmpty);
  });

  test('in-flight result cannot publish after its evidence is deleted, and replay dispatches once', () async {
    const provider = LiveProvider.openai;
    controller.configure(SessionProvider(provider, model, secret));
    await send(projectQuote, provider, [(_, _) => noAnswerEvidence]);
    final run = controller.turns.single.runId;
    final activeWriter = await controller.chat.acquireWriter(
      'synthetic-replay',
    );
    await controller.chat.submit(
      activeWriter,
      branchId: DesktopController.branch,
      expectedVersion: (await controller.chat.branchHead(
        DesktopController.branch,
      )).version,
      submissionId: 'pending-submission',
      runId: 'pending-run',
      text: projectQuote,
    );
    await controller.chat.startRun(activeWriter, 'pending-run');
    final current = (await ChatContextAssembler(controller.chat).assemble(
      writer: activeWriter,
      branchId: DesktopController.branch,
      runId: 'pending-run',
    )).current;
    await controller.chat.finish(
      activeWriter,
      'pending-run',
      RunStatus.failed,
      reason: 'fixture',
    );
    final pending = Completer<ModelResponse>();
    final entered = Completer<void>();
    var calls = 0;
    Future<void> extract() => synthesizePersonalMemory(
      store: controller.personalMemory,
      source: current,
      recordedAt: DateTime.utc(2026),
      sourceIsLive: () async =>
          !(await controller.chat.run(current.runId)).isDeleted,
      generate: (_, {cancel}) {
        calls++;
        entered.complete();
        return pending.future;
      },
      cancel: CancellationController().token,
    );
    final attempt = extract();
    await entered.future;
    await extract();
    await controller.chat.deleteTurn(
      activeWriter,
      branchId: DesktopController.branch,
      runId: current.runId,
    );
    pending.complete(
      ModelResponse(
        finishReason: FinishReason.stop,
        message: Message(
          role: Role.model,
          content: [
            TextPart(text: proposals([claim(projectQuote)])),
          ],
        ),
      ),
    );
    await attempt;
    await extract();
    expect(calls, 1);
    expect(controller.personalMemory.entries(), isEmpty);
    expect((await controller.chat.run(run)).isDeleted, isFalse);
  });

  test('provider failure makes one selected-provider attempt with no fallback or write', () async {
    const provider = LiveProvider.openai;
    controller.configure(SessionProvider(provider, model, secret));
    controller.setPersonalMemoryEnabled(true);
    var synthesisCalls = 0;
    await controller.ask(
      projectQuote,
      client: scripted(provider, [
        (_, _) => noAnswerEvidence,
        (_, _) {
          synthesisCalls++;
          return http.Response('{}', 503);
        },
      ]),
    );
    expect(controller.turns.last.status, RunStatus.succeeded);
    expect(controller.personalMemoryError, isNotNull);
    expect(synthesisCalls, 1);
    expect(controller.personalMemory.entries(), isEmpty);
    expect(
      directory.listSync().where(
        (file) => file.path.contains('personal-memory-'),
      ),
      hasLength(1),
    );
  });

  testWidgets(
    'Settings enables memory and supports inspect, resolve, edit and forget',
    (tester) async {
      const provider = LiveProvider.openai;
      await tester.runAsync(() async {
        controller.configure(SessionProvider(provider, model, secret));
        controller.setPersonalMemoryEnabled(true);
        await send(projectQuote, provider, [
          (_, _) => noAnswerEvidence,
          (_, _) => proposals([claim(projectQuote)]),
        ]);
        const conflict = 'For Lumen I prefer copper accents.';
        await send(conflict, provider, [
          (_, _) => noAnswerEvidence,
          (_, _) => proposals([
            claim(
              conflict,
              statement: 'User prefers copper accents for Lumen.',
            ),
          ]),
        ]);
        controller.setPersonalMemoryEnabled(false);
      });
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(AgpApp(controller: controller));
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Settings'));
      await tap(find.text('Memory & notes'));
      expect(controller.personalMemoryEnabled, isFalse);
      await tap(
        find.widgetWithText(SwitchListTile, 'Learn and recall in this session'),
      );
      expect(controller.personalMemoryEnabled, isTrue);
      expect(controller.backgroundSynthesisEnabled, isFalse);
      expect(find.text('Project · Lumen'), findsOneWidget);
      expect(
        controller.personalMemory.search('accents', userTurn: 'Lumen'),
        isEmpty,
      );
      await tap(find.text('Accent color'));
      await tap(find.text('Evidence').first);
      expect(find.text('For Lumen I prefer copper accents.'), findsOneWidget);
      await tap(find.text('Close').last);
      await tap(find.text('Keep this value').first);
      expect(
        controller.personalMemory
            .search('accents', userTurn: 'Lumen')
            .single['statement'],
        contains('copper'),
      );
      await tap(find.text('Edit'));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Title'),
        'Design palette',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Saved statement'),
        'User prefers cobalt accents for Lumen.',
      );
      await tap(find.text('Save changes'));
      expect(
        controller.personalMemory
            .search('accents', userTurn: 'Lumen')
            .single['statement'],
        contains('cobalt'),
      );
      expect(find.text('Design palette'), findsOneWidget);
      await tap(find.text('Forget'));
      await tap(find.text('Forget subject'));
      expect(controller.personalMemory.entries(), isEmpty);
      expect(controller.turns, hasLength(2));
      expect(find.textContaining('No saved entries'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

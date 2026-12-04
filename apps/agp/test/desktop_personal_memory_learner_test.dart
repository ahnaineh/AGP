import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_agent_actions.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_data_reset.dart';
import 'package:agp/desktop_personal_memory_learner.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;

bool _isLearner(http.Request request) =>
    request.body.contains('You keep a private list of lasting facts');

/// The learner's input payload: turns and existing entries.
Map<String, dynamic> _learnerInput(http.Request request) {
  final body = jsonDecode(request.body) as Map<String, dynamic>;
  final user = (body['input'] as List).lastWhere(
    (item) => item['role'] == 'user',
  );
  return jsonDecode(user['content'] as String) as Map<String, dynamic>;
}

http.Response _changes(List<Map<String, Object?>> changes) =>
    openAiResponse(message(jsonEncode({'changes': changes})));

http.Response _answer(String text) => openAiResponse(
  message(jsonEncode({'answer': text, 'citations': <String>[]})),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late DesktopController desktop;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-learner-');
    desktop = await DesktopController.open(dir);
    // These tests let the assistant write without the approval card.
    await desktop.agentActions.setMode(AgentActionMode.auto);
    desktop.configure(offlineProvider());
  });

  tearDown(() async {
    await desktop.close();
    await dir.delete(recursive: true);
  });

  Future<void> ask(String question, http.Client client) async {
    await desktop.ask(question, client: client);
    await desktop.personalMemoryLearner.idle();
  }

  test('a fact mentioned in chat appears in Memory without asking', () async {
    desktop.setPersonalMemoryEnabled(true);
    final learner = <http.Request>[];
    final chat = <http.Request>[];
    final client = MockClient((request) async {
      if (_isLearner(request)) {
        learner.add(request);
        return _changes([
          {'action': 'add', 'turn': 0, 'statement': 'Is vegetarian'},
        ]);
      }
      chat.add(request);
      return _answer('Try a chickpea curry tonight.');
    });
    addTearDown(client.close);

    await ask("I'm vegetarian. What should I cook tonight?", client);

    expect(desktop.turns.single.status, RunStatus.succeeded);
    // The agent is told learning happens in the background.
    expect(chat.single.body, contains('a separate background step reads'));
    expect(learner, hasLength(1));
    final body = jsonDecode(learner.single.body) as Map<String, dynamic>;
    expect(body['model'], 'explicit-model-id');
    final input = _learnerInput(learner.single);
    expect(input['turns'], [
      {
        'turn': 0,
        'user': "I'm vegetarian. What should I cook tonight?",
        'assistant_excerpt': 'Try a chickpea curry tonight.',
      },
    ]);
    final entry = desktop.personalMemory.entries().single;
    expect(entry.statement, 'Is vegetarian');
    expect(entry.learned, isTrue);
    expect(entry.sourceRunId, desktop.turns.single.runId);
    // A learned entry is not an assistant write, so retry rules are kept.
    expect(
      desktop.personalMemory.hasWritesFromTurn(entry.sourceRunId!),
      isFalse,
    );
    final usage = desktop.usage
        .report(from: DateTime(2020), through: DateTime(2040))
        .features[UsageFeature.personalMemory];
    expect(usage?.requests, 1);
    expect(desktop.personalMemoryLearner.learnedThisSession, 1);
  });

  test('closing the workspace stops an in-flight learning request', () async {
    desktop.setPersonalMemoryEnabled(true);
    final started = Completer<void>();
    final release = Completer<void>();
    final client = MockClient((request) async {
      if (_isLearner(request)) {
        started.complete();
        await release.future;
        return _changes([
          {'action': 'add', 'turn': 0, 'statement': 'Is vegetarian'},
        ]);
      }
      return _answer('Try a chickpea curry tonight.');
    });
    addTearDown(client.close);

    await desktop.ask("I'm vegetarian. What should I cook?", client: client);
    await started.future;
    final closing = desktop.close();
    release.complete();
    await closing;

    final reopened = await DesktopController.open(dir);
    addTearDown(reopened.close);
    expect(reopened.personalMemory.entries(), isEmpty);
  });

  test("the assistant's explicit save is not learned twice", () async {
    desktop.setPersonalMemoryEnabled(true);
    var chatCalls = 0;
    Map<String, dynamic>? learnerInput;
    final client = MockClient((request) async {
      if (_isLearner(request)) {
        learnerInput = _learnerInput(request);
        // Even if the model proposes it again, the store keeps one entry.
        return _changes([
          {'action': 'add', 'turn': 0, 'statement': 'Is vegetarian'},
        ]);
      }
      return ++chatCalls == 1
          ? openAiResponse(
              call('agp_personal_save', {
                'statement': 'I am vegetarian.',
              }, 'save'),
            )
          : _answer('Saved: you are vegetarian.');
    });
    addTearDown(client.close);

    await ask('Please remember that I am vegetarian.', client);

    final existing = learnerInput!['existing'] as List;
    expect(existing.single['statement'], 'I am vegetarian.');
    expect(existing.single['saved_by_assistant_in_these_turns'], isTrue);
    final entry = desktop.personalMemory.entries().single;
    expect(entry.statement, 'I am vegetarian.');
    expect(entry.learned, isFalse);
    expect(desktop.personalMemoryLearner.learnedThisSession, 0);
  });

  test(
    'turns sent while learning is off are never learned; the choice persists',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (_isLearner(request)) {
          bodies.add(_learnerInput(request));
          return _changes([]);
        }
        return _answer('Noted.');
      });
      addTearDown(client.close);

      // Personal memory sharing is off: nothing is sent for learning.
      await ask('I work at Example Labs.', client);
      expect(bodies, isEmpty);

      desktop.setPersonalMemoryEnabled(true);
      desktop.personalMemoryLearner.setEnabled(false);
      await ask('I prefer short answers.', client);
      expect(bodies, isEmpty);

      await desktop.close();
      desktop = await DesktopController.open(dir);
      desktop.configure(offlineProvider());
      desktop.setPersonalMemoryEnabled(true);
      expect(desktop.personalMemoryLearner.enabled, isFalse);
      expect(
        desktop.personalMemoryLearner.status,
        contains('saved only when you ask'),
      );

      desktop.personalMemoryLearner.setEnabled(true);
      await ask('Call me Sam.', client);
      expect(bodies, hasLength(1));
      expect(
        [for (final turn in bodies.single['turns'] as List) turn['user']],
        ['Call me Sam.'],
      );
    },
  );

  test(
    'a failed pass never blocks chat and retries with the next exchange',
    () async {
      desktop.setPersonalMemoryEnabled(true);
      final learnerTurns = <List<String>>[];
      final client = MockClient((request) async {
        if (_isLearner(request)) {
          final turns = [
            for (final turn in _learnerInput(request)['turns'] as List)
              turn['user'] as String,
          ];
          learnerTurns.add(turns);
          if (learnerTurns.length == 1) return http.Response('{}', 500);
          return _changes([
            {'action': 'add', 'turn': 0, 'statement': 'Is vegetarian'},
            {'action': 'add', 'turn': 1, 'statement': 'Works at Example Labs'},
          ]);
        }
        return _answer('Okay.');
      });
      addTearDown(client.close);

      await ask("I'm vegetarian.", client);
      expect(desktop.turns.single.status, RunStatus.succeeded);
      expect(desktop.personalMemoryLearner.error, isNotNull);
      expect(desktop.personalMemory.entries(), isEmpty);

      await ask('I work at Example Labs.', client);
      expect(desktop.turns.last.status, RunStatus.succeeded);
      // One request per exchange; the retry reads both stored turns.
      expect(learnerTurns, [
        ["I'm vegetarian."],
        ["I'm vegetarian.", 'I work at Example Labs.'],
      ]);
      expect(desktop.personalMemoryLearner.error, isNull);
      final learned = desktop.personalMemory.entries();
      expect(learned.map((e) => e.statement).toSet(), {
        'Is vegetarian',
        'Works at Example Labs',
      });
      expect(learned.map((e) => e.sourceRunId).toSet(), {
        for (final turn in desktop.turns) turn.runId,
      });
    },
  );

  test('a turn that failed and then succeeded on retry is learned', () async {
    desktop.setPersonalMemoryEnabled(true);
    final failing = MockClient((request) async {
      expect(_isLearner(request), isFalse);
      return http.Response('unavailable', 503);
    });
    addTearDown(failing.close);
    await ask("I'm vegetarian. What should I cook?", failing);
    final runId = desktop.turns.single.runId;
    expect(desktop.turns.single.status, RunStatus.failed);

    final learnerTurns = <List<String>>[];
    final retry = MockClient((request) async {
      if (_isLearner(request)) {
        learnerTurns.add([
          for (final turn in _learnerInput(request)['turns'] as List)
            turn['user'] as String,
        ]);
        return _changes([
          {'action': 'add', 'turn': 0, 'statement': 'Is vegetarian'},
        ]);
      }
      return _answer('Try a chickpea curry.');
    });
    addTearDown(retry.close);
    await desktop.retry(runId, client: retry);
    await desktop.personalMemoryLearner.idle();

    expect(desktop.turns.single.status, RunStatus.succeeded);
    expect(learnerTurns, [
      ["I'm vegetarian. What should I cook?"],
    ]);
    final entry = desktop.personalMemory.entries().single;
    expect(entry.statement, 'Is vegetarian');
    expect(entry.sourceRunId, runId);

    // Learned once: a later exchange does not send the retried turn again.
    await ask('Thanks!', retry);
    expect(learnerTurns.last, ['Thanks!']);
    expect(desktop.personalMemory.entries(), hasLength(1));
  });

  test('a learner replacement never fails the answer in progress', () async {
    desktop.setPersonalMemoryEnabled(true);
    final tea = desktop.personalMemory.save(statement: 'Prefers tea');
    final learnerReply = Completer<void>();
    var learnerCalls = 0;
    var chatCalls = 0;
    final client = MockClient((request) async {
      if (_isLearner(request)) {
        if (++learnerCalls == 1) {
          await learnerReply.future;
          return _changes([
            {
              'action': 'replace',
              'id': tea.id,
              'turn': 0,
              'statement': 'Prefers coffee',
            },
          ]);
        }
        return _changes([]);
      }
      switch (++chatCalls) {
        case 1:
          return _answer('Coffee it is.');
        case 2:
          // The second answer reads the tea entry...
          return openAiResponse(
            call('agp_personal_search', {'query': 'prefers tea'}, 'search'),
          );
        case 3:
          // ...the learner's pass for the first exchange finishes meanwhile...
          learnerReply.complete();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          // ...and the user's explicit request is then saved.
          return openAiResponse(
            call('agp_personal_save', {
              'statement': 'Works at Example Labs',
            }, 'save'),
          );
        default:
          return _answer('Saved: you work at Example Labs.');
      }
    });
    addTearDown(client.close);

    // The learner request for this exchange is still in flight afterwards.
    await desktop.ask('These days I prefer coffee over tea.', client: client);
    await ask('Please remember that I work at Example Labs.', client);

    expect(desktop.turns.last.status, RunStatus.succeeded);
    final current = {
      for (final e in desktop.personalMemory.entries())
        if (e.current) e.statement,
    };
    expect(current, {'Prefers coffee', 'Works at Example Labs'});
    expect(desktop.personalMemory.entry(tea.id)!.current, isFalse);
  });

  test('an entry forgotten while learning runs is not brought back', () async {
    desktop.setPersonalMemoryEnabled(true);
    final tea = desktop.personalMemory.save(statement: 'Prefers tea');
    final veg = desktop.personalMemory.save(statement: 'Is vegetarian');
    final reply = Completer<void>();
    final started = Completer<void>();
    final client = MockClient((request) async {
      if (_isLearner(request)) {
        started.complete();
        await reply.future;
        return _changes([
          {
            'action': 'replace',
            'id': tea.id,
            'turn': 0,
            'statement': 'Prefers coffee',
          },
          {'action': 'add', 'turn': 0, 'statement': 'I am vegetarian'},
        ]);
      }
      return _answer('Noted.');
    });
    addTearDown(client.close);
    await desktop.ask(
      'As a vegetarian, I now prefer coffee over tea.',
      client: client,
    );
    await started.future;
    desktop.forgetPersonalMemory(tea.id);
    desktop.forgetPersonalMemory(veg.id);
    reply.complete();
    await desktop.personalMemoryLearner.idle();
    expect(desktop.personalMemory.entries(), isEmpty);
  });

  test('turning sharing off stops queued and in-flight learning', () async {
    desktop.setPersonalMemoryEnabled(true);
    final reply = Completer<void>();
    final started = Completer<void>();
    var learnerCalls = 0;
    final client = MockClient((request) async {
      if (_isLearner(request)) {
        learnerCalls++;
        started.complete();
        await reply.future;
        return _changes([
          {'action': 'add', 'turn': 0, 'statement': 'Is vegetarian'},
        ]);
      }
      return _answer('Okay.');
    });
    addTearDown(client.close);
    await desktop.ask("I'm vegetarian.", client: client);
    await started.future;
    // A second exchange queues behind the running request.
    await desktop.ask('I work at Example Labs.', client: client);
    desktop.setPersonalMemoryEnabled(false);
    reply.complete();
    await desktop.personalMemoryLearner.idle().timeout(
      const Duration(seconds: 5),
    );
    expect(learnerCalls, 1);
    expect(desktop.personalMemory.entries(), isEmpty);
    expect(desktop.personalMemoryLearner.running, isFalse);
  });

  test('erasing chat history restarts learning on the new chat', () async {
    desktop.setPersonalMemoryEnabled(true);
    final learnerTurns = <List<String>>[];
    final client = MockClient((request) async {
      if (_isLearner(request)) {
        learnerTurns.add([
          for (final turn in _learnerInput(request)['turns'] as List)
            turn['user'] as String,
        ]);
        return _changes([]);
      }
      return _answer('Okay.');
    });
    addTearDown(client.close);
    for (var i = 1; i <= 4; i++) {
      await ask('Old message $i.', client);
    }
    expect(learnerTurns, hasLength(4));

    await desktop.close();
    await DesktopDataReset(dir).stage(DataReset.chat);
    desktop = await DesktopController.open(dir);
    desktop.configure(offlineProvider());
    desktop.setPersonalMemoryEnabled(true);
    expect(desktop.turns, isEmpty);
    await ask("I'm vegetarian.", client);
    await ask('I work at Example Labs.', client);
    expect(learnerTurns.skip(4), [
      ["I'm vegetarian."],
      ['I work at Example Labs.'],
    ]);
  });

  test('erasing personal memory does not relearn old chat', () async {
    desktop.setPersonalMemoryEnabled(true);
    final learnerTurns = <List<String>>[];
    final client = MockClient((request) async {
      if (_isLearner(request)) {
        learnerTurns.add([
          for (final turn in _learnerInput(request)['turns'] as List)
            turn['user'] as String,
        ]);
        return _changes([
          {'action': 'add', 'turn': 0, 'statement': 'Is vegetarian'},
        ]);
      }
      return _answer('Okay.');
    });
    addTearDown(client.close);
    await ask("I'm vegetarian.", client);
    expect(desktop.personalMemory.entries(), hasLength(1));

    await desktop.close();
    await File(p.join(dir.path, 'personal-learning-fixture.jsonl')).create();
    await DesktopDataReset(dir).stage(DataReset.assistant);
    desktop = await DesktopController.open(dir);
    desktop.configure(offlineProvider());
    desktop.setPersonalMemoryEnabled(true);
    expect(desktop.personalMemory.entries(), isEmpty);
    expect(
      dir.listSync().where(
        (f) => p.basename(f.path).startsWith('personal-learning-'),
      ),
      isEmpty,
    );
    await ask('Thanks.', client);
    // The erased fact is not learned again from the kept chat.
    expect(learnerTurns.last, ['Thanks.']);
  });

  test('invalid decisions are rejected', () {
    expect(
      parseLearnedChanges(
        '```json\n{"changes":[{"action":"add","turn":0,"statement":"Is tall"}]}\n```',
        turns: ['r1'],
        existingIds: {},
      ).single.sourceRunId,
      'r1',
    );
    for (final text in [
      '{"changes":[{"action":"replace","id":9,"turn":0,"statement":"x"}]}',
      '{"changes":[{"action":"add","turn":3,"statement":"x"}]}',
      '{"changes":[{"action":"add","turn":0,"statement":""}]}',
      '{"changes":[],"note":"extra"}',
    ]) {
      expect(
        () => parseLearnedChanges(text, turns: ['r1'], existingIds: {1}),
        throwsFormatException,
        reason: text,
      );
    }
  });
}

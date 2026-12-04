import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_personal_memory_learner.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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

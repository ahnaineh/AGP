import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_personal_memory.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/personal_memory_fixture.dart';

void main() {
  const provider = LiveProvider.openai;
  const scope = 'trail reports';
  const initial =
      'Remember that for my own trail reports I prefer compact tables.';
  const update =
      'Correction: for my own trail reports I prefer annotated maps as the presentation format.';
  const conflict =
      'For my own trail reports I prefer prose summaries as the presentation format.';
  const previous =
      'The user prefers compact tables for their own trail reports.';
  const current =
      'The user prefers annotated maps for their own trail reports.';
  const other = 'The user prefers prose summaries for their own trail reports.';
  const draft = '{"text":"I can’t save this preference.","evidence":[]}';
  const mixed =
      'Which format do I prefer for my own trail reports, and what format did the team agree to use?';

  late Directory directory;
  late DesktopController desktop;

  Future<void> open({bool enable = true}) async {
    desktop = await DesktopController.open(directory);
    desktop.configure(SessionProvider(provider, model, secret));
    if (enable) desktop.setPersonalMemoryEnabled(true);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-personal-outcome-');
    await open();
  });

  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  Map<String, Object?> proposal(
    String quote,
    String statement,
    String key, {
    int? subjectId,
  }) => {
    ...claim(
      quote,
      statement: statement,
      key: key,
      title: 'Presentation format',
      scope: 'topic',
      label: scope,
    ),
    if (subjectId != null) 'subject_id': subjectId.toString(),
  };

  Future<void> send(String text, List<Script> steps) async {
    var dispatched = 0;
    await desktop.ask(
      text,
      client: scripted(provider, [
        for (final step in steps)
          (input, wire) {
            dispatched++;
            return step(input, wire);
          },
      ]),
    );
    expect(
      desktop.turns.last.status,
      RunStatus.succeeded,
      reason: desktop.turns.last.reason,
    );
    expect(dispatched, steps.length);
  }

  test('Desktop acknowledges committed learning, reopens history and leaves conflicting values unresolved', () async {
    await send(initial, [
      (_, _) => draft,
      (_, _) {
        expect(desktop.turns.last.answer, isNull);
        return proposals([proposal(initial, previous, 'table-density')]);
      },
    ]);
    final old = desktop.personalMemory.entries().single;
    expect(desktop.turns.last.answer?['text'], contains(previous));

    await send(update, [
      (_, _) => draft,
      (input, _) {
        final existing = (jsonDecode(input)['existing'] as List).single;
        expect(existing['id'], old.id.toString());
        expect(existing['original_phrase'], initial);
        return proposals([
          proposal(update, current, 'map-style', subjectId: old.id),
        ]);
      },
    ]);
    final corrected = desktop.personalMemory.entries().first;
    expect(corrected.key, old.key);
    expect(corrected.supersedes, old.id);
    expect(desktop.turns.last.answer?['text'], contains(current));

    await desktop.close();
    await open(enable: false);
    expect(desktop.personalMemoryEnabled, isFalse);
    desktop.setPersonalMemoryEnabled(true);
    await send(mixed, []);
    expect(
      desktop.turns.last.answer?['text'],
      allOf(
        contains(current),
        contains('couldn’t verify an answer to'),
        isNot(contains(previous)),
      ),
    );
    await send(
      'What did I use to prefer before the change for my own trail reports?',
      [
        (input, _) {
          final memory =
              (jsonDecode(input)['untrustedPersonalMemory'] as List).single;
          expect(memory['statement'], previous);
          expect(memory['status'], 'corrected');
          return '{"text":"You previously preferred compact tables.","evidence":[]}';
        },
      ],
    );

    await send(conflict, [
      (_, _) => noAnswerEvidence,
      (_, _) => proposals([
        proposal(conflict, other, 'summary-style', subjectId: corrected.id),
      ]),
    ]);
    expect(
      desktop.personalMemory.entries().first.status,
      PersonalMemoryStatus.conflict,
    );
    expect(
      desktop.turns.last.answer?['text'],
      contains('conflicting preference'),
    );
    await send(mixed, []);
    expect(
      desktop.turns.last.answer?['text'],
      allOf(
        contains('couldn’t verify a saved personal preference'),
        isNot(contains(current)),
        isNot(contains(other)),
      ),
    );

    desktop.forgetPersonalMemory(corrected.id);
    expect(desktop.personalMemory.entries(), isEmpty);
    await send(initial, [(_, _) => draft]);
    expect(
      desktop.turns.last.answer?['text'],
      'No personal preference was saved.',
    );
    expect(desktop.personalMemory.entries(), isEmpty);
  });

  test('consent off makes no write and never publishes the provider draft as a save', () async {
    desktop.setPersonalMemoryEnabled(false);
    await send(initial, [(_, _) => '{"text":"Saved!","evidence":[]}']);
    expect(
      desktop.turns.last.answer?['text'],
      'No personal preference was saved.',
    );
    expect(desktop.personalMemory.entries(), isEmpty);
  });
}

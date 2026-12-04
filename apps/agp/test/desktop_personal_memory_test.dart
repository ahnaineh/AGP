import 'dart:io';

import 'package:agp/desktop_personal_memory.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory dir;
  late DesktopPersonalMemory store;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-personal-');
    store = DesktopPersonalMemory.open('${dir.path}/personal.sqlite');
  });
  tearDown(() async {
    store.close();
    await dir.delete(recursive: true);
  });

  test('restoring an older entry retires the current end of its chain', () {
    final a = store.save(statement: 'I prefer tea.');
    final b = store.save(statement: 'I prefer coffee.', replaces: a.id);
    final c = store.save(statement: 'I prefer water.', replaces: b.id);

    store.restore(a.id);

    final current = store.entries().where((e) => e.current).toList();
    expect(current.map((e) => e.id), [a.id]);
    expect(store.entry(c.id)!.replacedBy, a.id);
    // Earlier history is kept.
    expect(store.entry(b.id)!.replacedBy, c.id);
    expect(store.search('prefer').where((e) => e.current), hasLength(1));
  });

  test('forgetting a middle entry preserves the chain for restore', () {
    final tue = store.save(statement: 'Meet on Tuesday.');
    final wed = store.save(statement: 'Meet on Wednesday.', replaces: tue.id);
    final thu = store.save(statement: 'Meet on Thursday.', replaces: wed.id);
    expect(store.forget(wed.id), isTrue);
    expect(store.entry(wed.id), isNull);
    store.restore(tue.id);
    expect(store.entries().where((e) => e.current).map((e) => e.id), [tue.id]);
    expect(store.entry(thu.id)!.replacedBy, tue.id);
  });

  test('restoring the immediate predecessor still works', () {
    final a = store.save(statement: 'Meetings in the morning.');
    final b = store.save(statement: 'Meetings after lunch.', replaces: a.id);

    store.restore(a.id);

    expect(store.entry(a.id)!.current, isTrue);
    expect(store.entry(b.id)!.current, isFalse);
    expect(store.entry(b.id)!.replacedBy, a.id);
  });

  test('replacing an already replaced entry replaces the current one', () {
    final a = store.save(statement: 'I prefer tea.');
    final b = store.save(statement: 'I prefer coffee.', replaces: a.id);
    final c = store.save(statement: 'I prefer water.', replaces: a.id);

    expect(store.entries().where((e) => e.current).map((e) => e.id), [c.id]);
    expect(store.entry(b.id)!.replacedBy, c.id);
    expect(store.entry(a.id)!.replacedBy, b.id);
  });

  test(
    'a restore in Settings while answering is caught, own saves are not',
    () async {
      final a = store.save(statement: 'I prefer tea.');
      final b = store.save(statement: 'I prefer coffee.', replaces: a.id);
      final tools = PersonalMemoryTools(store, canSave: true);
      await tools.search('prefer');
      expect(tools.deliveredUnchanged, isTrue);
      // This Send replaces coffee with water: expected.
      await tools.save(statement: 'I prefer water.', replaces: b.id);
      expect(tools.deliveredUnchanged, isTrue);
      // The user makes tea current again in Settings: not expected.
      store.restore(a.id);
      expect(tools.deliveredUnchanged, isFalse);
    },
  );

  test('a Settings edit to another delivered entry is not masked by save or forget', () async {
    final tea = store.save(statement: 'I prefer tea.');
    final coffee = store.save(statement: 'I prefer coffee.', replaces: tea.id);
    final brief = store.save(statement: 'I prefer brief answers.');
    final tools = PersonalMemoryTools(store, canSave: true);
    await tools.search('prefer');
    expect(tools.deliveredUnchanged, isTrue);

    // Replacing an older link refreshes the chain head (coffee) without error.
    final water = await tools.save(
      statement: 'I prefer water.',
      replaces: tea.id,
    );
    expect(tools.deliveredUnchanged, isTrue);
    expect(store.entry(coffee.id)!.current, isFalse);

    // Settings edits a different delivered entry while the request is in flight.
    store.edit(brief.id, statement: 'I prefer detailed answers.');

    await expectLater(
      tools.save(statement: 'I prefer juice.', replaces: water.id),
      throwsA(
        isA<AgentFailure>().having(
          (e) => e.code,
          'code',
          'personal_memory_changed',
        ),
      ),
    );
    expect(tools.deliveredUnchanged, isFalse);
    expect(store.entry(water.id)!.current, isTrue);

    await expectLater(
      tools.forget(water.id),
      throwsA(
        isA<AgentFailure>().having(
          (e) => e.code,
          'code',
          'personal_memory_changed',
        ),
      ),
    );
    expect(tools.deliveredUnchanged, isFalse);
    expect(store.entry(water.id), isNotNull);
  });

  test('the store keeps one entry for a near-duplicate statement', () {
    final first = store.save(statement: 'I am vegetarian.');
    expect(store.save(statement: 'Is vegetarian').id, first.id);
    expect(store.save(statement: '  i AM Vegetarian ').id, first.id);
    expect(store.entries(), hasLength(1));
    // A different topic or meaning is a different entry.
    store.save(statement: 'Is vegetarian', topic: 'Retreat');
    store.save(statement: 'Is not vegetarian');
    expect(store.entries(), hasLength(3));
    // Replacing with text that already exists retires the old entry.
    final tea = store.save(statement: 'Prefers tea.');
    final saved = store.save(statement: 'I am vegetarian', replaces: tea.id);
    expect(saved.id, first.id);
    expect(store.entry(tea.id)!.replacedBy, first.id);
    expect(store.entries().where((e) => e.current), hasLength(3));
  });

  test('learning applies changes and moves its cursor together', () {
    final tea = store.save(statement: 'Prefers tea.', sourceRunId: 'r0');
    expect(store.learnerCursor('branch'), isNull);
    final saved = store.applyLearned(
      branchId: 'branch',
      expectedCursor: null,
      throughSequence: 7,
      changes: [
        (
          statement: 'Prefers coffee',
          topic: null,
          replaces: tea.id,
          sourceRunId: 'r1',
        ),
        (
          statement: 'Is vegetarian',
          topic: null,
          replaces: null,
          sourceRunId: 'r1',
        ),
        (
          statement: 'Prefers coffee.',
          topic: null,
          replaces: null,
          sourceRunId: 'r1',
        ),
      ],
    );
    expect(saved.map((e) => e.statement), ['Prefers coffee', 'Is vegetarian']);
    expect(saved.every((e) => e.learned && e.sourceRunId == 'r1'), isTrue);
    expect(store.entry(tea.id)!.current, isFalse);
    expect(store.learnerCursor('branch'), 7);
    expect(store.hasWritesFromTurn('r1'), isFalse);
    expect(store.assistantSaves(['r0']).single.id, tea.id);
    // A pass that read an older cursor cannot apply twice.
    expect(
      () => store.applyLearned(
        branchId: 'branch',
        expectedCursor: null,
        throughSequence: 9,
        changes: const [],
      ),
      throwsStateError,
    );
    store.skipLearning('branch', 5);
    expect(store.learnerCursor('branch'), 7);
    expect(store.forget(saved.last.id, sourceRunId: 'r2'), isTrue);
    expect(store.forgotDuringTurn('r2'), isTrue);
  });

  test('failed turns wait for a retry by run ID, newest kept', () {
    store.applyLearned(
      branchId: 'branch',
      expectedCursor: null,
      throughSequence: 40,
      changes: const [],
      addRetries: {
        for (var i = 0; i < DesktopPersonalMemory.maxLearnerRetries + 2; i++)
          'r$i': i + 1,
      },
    );
    final retries = store.learnerRetries('branch');
    expect(retries, hasLength(DesktopPersonalMemory.maxLearnerRetries));
    expect(retries.containsKey('r0'), isFalse);
    expect(retries['r33'], 34);
    // A pass that saw other retries cannot apply.
    expect(
      () => store.applyLearned(
        branchId: 'branch',
        expectedCursor: 40,
        expectedRetries: const {},
        throughSequence: null,
        changes: const [],
      ),
      throwsStateError,
    );
    store.applyLearned(
      branchId: 'branch',
      expectedCursor: 40,
      expectedRetries: retries,
      throughSequence: null,
      changes: const [],
      removeRetries: {'r33'},
    );
    expect(store.learnerRetries('branch').containsKey('r33'), isFalse);
    expect(store.learnerCursor('branch'), 40);
    store.skipLearning('branch', 41, runId: 'r32');
    expect(store.learnerRetries('branch').containsKey('r32'), isFalse);
  });

  test('word order matters for duplicates', () {
    final tea = store.save(statement: 'I prefer tea over coffee.');
    final coffee = store.save(
      statement: 'I prefer coffee over tea.',
      replaces: tea.id,
    );
    expect(coffee.id, isNot(tea.id));
    expect(store.entry(tea.id)!.current, isFalse);
    expect(store.entries().where((e) => e.current).single.id, coffee.id);
  });

  test('learning never replaces a forgotten or replaced entry', () {
    final tea = store.save(statement: 'Prefers tea');
    final walk = store.save(statement: 'Walks to work');
    store.save(statement: 'Cycles to work', replaces: walk.id);
    store.forget(tea.id);
    final saved = store.applyLearned(
      branchId: 'branch',
      expectedCursor: null,
      throughSequence: 3,
      changes: [
        (
          statement: 'Prefers coffee',
          topic: null,
          replaces: tea.id,
          sourceRunId: 'r1',
        ),
        (
          statement: 'Drives to work',
          topic: null,
          replaces: walk.id,
          sourceRunId: 'r1',
        ),
      ],
    );
    expect(saved, isEmpty);
    expect(store.entry(tea.id), isNull);
    expect(store.entries().map((e) => e.statement), [
      'Cycles to work',
      'Walks to work',
    ]);
    expect(store.learnerCursor('branch'), 3);
  });

  test('a version 1 database is upgraded in place', () async {
    store.close();
    final path = '${dir.path}/v1.sqlite';
    final db = sqlite3.open(path);
    db.execute('''
      PRAGMA application_id = ${0x41475050};
      PRAGMA user_version = 1;
      CREATE TABLE revision (value INTEGER NOT NULL);
      INSERT INTO revision VALUES (3);
      CREATE TABLE memories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        statement TEXT NOT NULL,
        topic TEXT,
        recorded_at TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('current', 'replaced')),
        replaced_by INTEGER,
        source_run TEXT,
        edited INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE mutation_runs (run_id TEXT PRIMARY KEY NOT NULL);
      INSERT INTO memories(statement, recorded_at, status, source_run)
      VALUES ('Prefers tea.', '2026-12-01T00:00:00.000Z', 'current', 'r1');
      INSERT INTO mutation_runs VALUES ('r1');
    ''');
    db.close();
    store = DesktopPersonalMemory.open(path);
    final entry = store.entries().single;
    expect(entry.statement, 'Prefers tea.');
    expect(entry.learned, isFalse);
    expect(store.hasWritesFromTurn('r1'), isTrue);
    expect(store.learnerCursor('branch'), isNull);
    store.close();
    store = DesktopPersonalMemory.open(path);
    expect(store.entries(), hasLength(1));
  });
}

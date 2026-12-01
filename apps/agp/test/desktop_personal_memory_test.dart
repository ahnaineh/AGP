import 'dart:io';

import 'package:agp/desktop_personal_memory.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';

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
}

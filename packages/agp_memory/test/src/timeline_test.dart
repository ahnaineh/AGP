import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

SourceInput statement(String id, String body, DateTime time) => SourceInput(
  eventId: id,
  sourceId: id,
  revision: 1,
  kind: SourceKind.userMessage,
  content: body,
  recordedAt: time,
  ingestedAt: DateTime.utc(2026, 11, 10),
  finalized: true,
);

PageDraft account(
  String source,
  String body, {
  List<PageLink> links = const [],
}) => PageDraft(
  id: 'schedule',
  title: 'Launch schedule',
  reason: 'Reflect new agreement',
  links: links,
  blocks: [
    MemoryBlock(
      id: 'deadline',
      heading: 'Agreed deadline',
      body: body,
      evidence: [SourceRef(sourceId: source, revision: 1)],
    ),
  ],
);

void main() {
  test(
    'new agreement preserves old evidence and pinned notebook history',
    () async {
      final store = MemoryStore.inMemory();
      addTearDown(store.close);
      await store.ingest(
        statement('friday', 'Launch Friday', DateTime.utc(2026, 11, 1)),
      );
      await store.commit(
        ChangeSet(
          operationId: 'first',
          runId: 'run',
          expectedPageRevisions: {'schedule': 0},
          sourceReads: [
            SourceRead(sourceId: 'friday', revision: 1, generation: 1),
          ],
          pages: [account('friday', 'Friday')],
        ),
      );
      await store.ingest(
        statement('monday', 'Launch Monday', DateTime.utc(2026, 11, 3)),
      );
      await store.commit(
        ChangeSet(
          operationId: 'later',
          runId: 'run',
          expectedPageRevisions: {'schedule': 1},
          sourceReads: [
            SourceRead(sourceId: 'friday', revision: 1, generation: 1),
            SourceRead(sourceId: 'monday', revision: 1, generation: 1),
          ],
          pages: [
            account(
              'monday',
              'Monday',
              links: [
                PageLink(
                  targetPageId: 'schedule',
                  targetBlockId: 'deadline',
                  targetRevision: 1,
                  kind: LinkKind.supersedes,
                ),
              ],
            ),
          ],
        ),
      );
      // Delayed ingestion must not turn event time into ingestion order.
      await store.ingest(
        statement('earlier', 'Launch discussed', DateTime.utc(2026, 10, 30)),
      );
      expect((await store.findSources('launch')).map((s) => s.input.sourceId), [
        'earlier',
        'friday',
        'monday',
      ]);
      expect((await store.readSource('friday'))!.input.revision, 1);
      expect(
        (await store.readPage(
          'schedule',
          revision: 1,
        ))!.page!.blocks.single.body,
        'Friday',
      );
      final current = (await store.readPage('schedule'))!;
      expect(current.health, EvidenceHealth.supported);
      expect(current.page!.blocks.single.body, 'Monday');
      expect(current.page!.links.single.targetRevision, 1);
    },
  );

  test('lease expiring during validation cannot publish a page', () async {
    var now = DateTime.utc(2026, 11, 10);
    var expireOnNextCheck = false;
    final store = MemoryStore.inMemory(
      clock: () {
        final instant = now;
        if (expireOnNextCheck) now = now.add(const Duration(minutes: 2));
        return instant;
      },
    );
    addTearDown(store.close);
    await store.ingest(statement('friday', 'Launch Friday', now));
    final lease = (await store.claimJob())!;
    expireOnNextCheck = true;
    await expectLater(
      store.commit(
        ChangeSet(
          operationId: 'too-late',
          runId: 'run',
          expectedPageRevisions: {'schedule': 0},
          sourceReads: [
            SourceRead(sourceId: 'friday', revision: 1, generation: 1),
          ],
          pages: [account('friday', 'Friday')],
          lease: lease,
        ),
      ),
      throwsA(
        isA<MemoryException>().having((e) => e.code, 'code', 'lease_conflict'),
      ),
    );
    expect(await store.readPage('schedule'), isNull);
    expect(await store.inspectOperation('too-late'), isNull);
    expect(await store.sequence, 1);
  });
}

import 'dart:io';
import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

void main() {
  test(
    'canonical browser paginates, retains revisions, and rolls back rejected imports',
    () async {
      final dir = await Directory.systemTemp.createTemp('agp-browser-');
      final file = File('${dir.path}/memory.sqlite');
      var store = MemoryStore.open(file);
      final time = DateTime.utc(2026, 11, 1);
      Meeting meeting(String id) => Meeting(
        id: id,
        title: 'Meeting $id',
        startedAt: time,
        timezone: 'UTC',
      );
      SourceInput source(String id, String meetingId, int revision) =>
          SourceInput(
            eventId: '$id-event-$revision',
            sourceId: id,
            revision: revision,
            kind: SourceKind.transcript,
            content: 'Original evidence $revision',
            meetingId: meetingId,
            recordedAt: time,
            ingestedAt: time,
            finalized: true,
            reason: revision > 1 ? 'Correction' : null,
          );
      try {
        await store.ingestMeetingSource(
          meeting('a'),
          source('source-a', 'a', 1),
        );
        await store.ingestMeetingSource(
          meeting('a'),
          source('source-a', 'a', 2),
        );
        await store.ingestMeetingSource(
          meeting('b'),
          source('source-b', 'b', 1),
        );
        await expectLater(
          store.ingestMeetingSource(meeting('c'), source('source-c', 'c', 2)),
          throwsA(isA<MemoryException>()),
        );
        expect((await store.listMeetings(limit: 1)).single.id, 'a');
        expect((await store.listMeetings(offset: 1, limit: 1)).single.id, 'b');
        expect(await store.listMeetings(offset: 2), isEmpty);
        expect(
          (await store.listSources(meetingId: 'a')).single.input.revision,
          2,
        );
        expect(await store.listSources(meetingId: 'a', offset: 1), isEmpty);
        await store.close();
        store = MemoryStore.open(file);
        expect((await store.listMeetings()).length, 2);
        expect(
          (await store.readSource('source-a', revision: 1))!.input.content,
          'Original evidence 1',
        );
        await store.excludeSource('source-a', operationId: 'exclude-a');
        expect(await store.listSources(meetingId: 'a'), isEmpty);
      } finally {
        await store.close();
        await dir.delete(recursive: true);
      }
    },
  );
}

import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

SourceInput source(String id, String text, {int revision = 1}) => SourceInput(
  eventId: '$id-$revision',
  sourceId: id,
  revision: revision,
  kind: SourceKind.transcript,
  content: text,
  recordedAt: DateTime.utc(2026),
  ingestedAt: DateTime.utc(2026),
  finalized: true,
  reason: revision > 1 ? 'Corrected transcript' : null,
);

void main() {
  late MemoryStore store;
  setUp(() => store = MemoryStore.inMemory());
  tearDown(() => store.close());

  test(
    'distinct exact and typo matches retain canonical text and offsets',
    () async {
      final text =
          '\ufeffHeader\u0000\n'
          'The permit is provisional.\n'
          '${'💧 unrelated words.\n' * 340}'
          'The permit was approved only for calibration.\n'
          '${'💧 unrelated words.\n' * 90}';
      await store.ingest(source('meeting', text));

      final found = await store.searchPassages('perimt');
      expect(found.scanLimited, isFalse);
      expect(found.hits, hasLength(2));
      expect(found.hits.first.text, contains('provisional'));
      expect(found.hits.last.text, contains('only for calibration'));
      for (final hit in found.hits) {
        expect(hit.source.sourceId, 'meeting');
        expect(hit.source.revision, 1);
        expect(hit.hasFuzzyMatch, isTrue);
        expect(hit.end - hit.start, lessThanOrEqualTo(720));
        expect(hit.text, text.substring(hit.start, hit.end));
      }
      for (final query in ['permt', 'permitt', 'parmit']) {
        expect((await store.searchPassages(query)).hits, hasLength(2));
      }
      expect(
        (await store.searchPassages('permit')).hits.first.hasFuzzyMatch,
        isFalse,
      );
      expect((await store.searchPassages('nonexistent')).hits, isEmpty);
    },
  );

  test(
    'expansion is bounded, navigable, and fenced to the exact revision',
    () async {
      final text =
          '💧 intro\n'
          '${'The background continued.\n' * 40}'
          'The unique stormgate decision was confined to calibration.\n'
          '${'The operator monitored the readings.\n' * 140}';
      await store.ingest(source('meeting', text));
      final run = await MemoryRun.start(store, runId: 'search', readOnly: true);
      final hit = (await run.searchPassages('stormgate')).hits.single;
      expect(run.hasReadSource(hit.source), isFalse);
      expect(run.hasPassageEvidence(hit.source), isTrue);
      final after = (await run.expandPassage(
        hit,
        direction: PassageDirection.after,
      ))!;
      expect(after.start, hit.end);
      expect(after.text, text.substring(after.start, after.end));
      expect(after.end - after.start, lessThanOrEqualTo(1400));
      final around = (await run.expandPassage(hit))!;
      expect(around.start, lessThan(hit.start));
      expect(around.end, greaterThan(hit.end));
      final repeated = (await run.expandPassage(around))!;
      expect(repeated.end - repeated.start, lessThanOrEqualTo(2120));

      await store.ingest(source('meeting', 'A revised decision.', revision: 2));
      expect(await store.expandPassage(hit), isNull);
      await expectLater(
        run.expandPassage(after),
        throwsA(
          isA<MemoryException>().having(
            (e) => e.code,
            'code',
            'context_conflict',
          ),
        ),
      );
      expect((await store.searchPassages('stormgate')).hits, isEmpty);
    },
  );

  test(
    'anchored search opens only later text from the observed revision',
    () async {
      final original =
          'Ari: The gate permit proposal is pending.\n'
          '${'Routine unrelated notes.\n' * 80}'
          'Bea: The gate permit was rejected when the route moved.\n';
      await store.ingest(source('route', original));
      await store.ingest(
        source('different', 'Ari: The gate permit was approved.'),
      );
      final run = await MemoryRun.start(
        store,
        runId: 'ordered',
        readOnly: true,
      );
      final anchor = (await run.searchPassages(
        'proposal pending',
        limit: 1,
      )).hits.single;
      final later = (await run.searchPassages(
        'gate permit',
        after: anchor,
      )).hits.single;
      expect(later.source.sourceId, 'route');
      expect(later.source.revision, 1);
      expect(later.start, greaterThanOrEqualTo(anchor.end));
      expect(later.text, contains('was rejected'));
      expect(later.text, original.substring(later.start, later.end));
      expect(run.hasPassageEvidence(later.source), isTrue);
      await run.finish();
    },
  );

  test(
    'ranked chunk opening prefers complete matching lines and stays fenced',
    () async {
      const first =
          'Ari: The north shuttle stopped because the ramp jammed.\r\n';
      const second =
          'Bea: The south shuttle stopped because no driver was available.\r\n';
      final original =
          'Jo: The shuttle schedule is printed on green paper.\r\n'
          '${'🚌 General notes.\r\n' * 37}'
          '$first$second'
          '${'🚌 Further notes.\r\n' * 15}';
      await store.ingest(source('shuttles', original));
      final run = await MemoryRun.start(store, runId: 'ranked', readOnly: true);
      await run.findSources('shuttle');

      final initial = (await run.openRankedPassage('shuttles', 0))!;
      expect(initial.start, 0);
      expect(initial.text, isNot(contains(second)));
      final weak = (await run.openRankedPassage(
        'shuttles',
        0,
        chunkEnd: original.length,
        query: 'What shuttle?',
      ))!;
      expect(weak.text, initial.text);

      final focused = (await run.openRankedPassage(
        'shuttles',
        0,
        chunkEnd: original.length,
        query: 'Why was the shuttle stopped?',
      ))!;
      expect(focused.text, contains('$first$second'));
      expect(focused.text, original.substring(focused.start, focused.end));
      expect(focused.end - focused.start, lessThanOrEqualTo(720));
      expect(run.hasPassageEvidence(focused.source), isTrue);

      await store.ingest(source('shuttles', 'Updated.', revision: 2));
      await expectLater(
        run.openRankedPassage(
          'shuttles',
          0,
          chunkEnd: original.length,
          query: 'Why was the shuttle stopped?',
        ),
        throwsA(
          isA<MemoryException>().having(
            (error) => error.code,
            'code',
            'context_conflict',
          ),
        ),
      );
    },
  );

  test(
    'a ranked match opens its whole exchange within record boundaries',
    () async {
      final introduction = '${'q' * 958}\r\n';
      const context =
          'Maya: The indoor tour is a short walk for crew only.\r\n'
          '  Attendance depends on the supervisor signing off.\r\n'
          'Lee: Replace the previous proposal with the indoor tour.\r\n'
          'Sam: Keep it provisional until both exits are inspected.\r\n';
      final original =
          '${introduction}Meeting: Indoor review\r\n$context'
          'Meeting: Public tour\r\nJo: The lobby is open to everyone.';
      await store.ingest(source('review', original));
      final hit = (await store.searchPassages('replace')).hits.single;
      expect(hit.text, '\r\nMeeting: Indoor review\r\n$context');
      final ref = SourceRef(
        sourceId: hit.source.sourceId,
        revision: hit.source.revision,
        startUtf16: hit.start,
        endUtf16: hit.end,
      );
      expect(hit.text, original.substring(hit.start, hit.end));
      expect((await store.readCitedPassage(ref))?.text, hit.text);
      await store.ingest(
        source('review', 'The record was withdrawn.', revision: 2),
      );
      expect(await store.readCitedPassage(ref), isNull);
    },
  );

  test(
    'long turns recover complete mixed-script statements when they fit',
    () async {
      final original =
          '${'無' * 1000}。作業員だけ。لوحة 📻 контроль approved only indoors. '
          'Unless the exit is blocked! ${'文字' * 900}。';
      await store.ingest(source('long-turn', original));
      final hit = (await store.searchPassages('контроль approved')).hits.single;
      expect(
        hit.text,
        '作業員だけ。لوحة 📻 контроль approved only indoors. Unless the exit is blocked!',
      );
      expect(hit.text, original.substring(hit.start, hit.end));
      expect(hit.hasMoreBefore && hit.hasMoreAfter, isTrue);
    },
  );

  test('window can move right to include a complete qualification', () async {
    final setup = 'Intro:${'q' * 1100}\n\n';
    final context =
        'A: We reschedule the tour pending access approval.\n'
        'B: ${'Operations will inspect the access route. ' * 10}\n'
        'C: Indoor access only, if both doors are staffed.\n';
    final original = '$setup$context\nMeeting: Separate plans\nNew agenda.';
    await store.ingest(source('review', original));

    final hit = (await store.searchPassages('reschedule')).hits.single;
    expect(hit.text, '\n$context');
    expect(hit.text, original.substring(hit.start, hit.end));
    expect(hit.end - hit.start, lessThanOrEqualTo(720));
  });

  test('oversized unfinished turns retain only known matched tokens', () async {
    final original =
        '${'x' * (256 * 1024 - ' gate 📻 permit'.length - 2)}'
        ' gate 📻 permits';
    await store.ingest(source('truncated', original));
    final partial = await store.searchPassages('gate');
    final hit = partial.hits.single;
    expect(partial.scanLimited, isTrue);
    expect(hit.hasMoreAfter, isTrue);
    expect(hit.text, contains(' gate 📻'));
    expect(hit.text, original.substring(hit.start, hit.end));
    expect(hit.end - hit.start, lessThanOrEqualTo(720));
    expect((await store.searchPassages('permit')).hits, isEmpty);
  });

  test('related proposal requires unique in-scope current evidence', () async {
    const topic = 'Aster survey';
    const listing =
        'Meeting: Aster-planning\nLogbook: May fifth in our calendar as the first survey target.';
    const proposal = 'I suggest the public survey on May fifth.';
    final pad = '\n${'Equipment inventory.\n' * 80}';
    Future<void> record(String body, int revision) async {
      await store.ingest(source('archive', body, revision: revision));
    }

    Future<PassageSearchResult> search() =>
        store.searchPassages('logbook', decisionTopic: topic);
    // Physical prefix has a listing only. Later originals may contain the old proposal.
    await record(listing, 1);
    expect((await search()).relatedProposal, isNull);
    final current = [
      'Meeting: Aster-workshop\nRecorded: 2057-04-01\n$proposal\nOpen to volunteers.',
      'Meeting: Birch-planning\n$proposal',
      'Meeting: Aster-planning\nI suggest the private backup survey on May fifth.',
      'I suggest the survey on May fifth last year.',
      'I suggest the survey on May fifth for the coastal team.',
      'I suggest a return on May fifth before the survey date.',
      'We never proposed the survey on May fifth.',
      listing,
    ].join(pad);
    await record(current, 2);
    final run = await MemoryRun.start(store, runId: 'correct', readOnly: true);
    final related = (await run.searchPassages(
      'logbook',
      decisionTopic: topic,
    )).relatedProposal!;
    final lead = related.passage;
    expect(related.anchor.text, contains(listing.split('\n').last));
    expect(lead.text, contains('Open to volunteers.'));
    expect(lead.text, isNot(contains('2057')));
    expect(run.hasPassageEvidence(lead.source), isTrue);
    await record(
      current.replaceFirst(proposal, 'This entry was withdrawn.'),
      3,
    );
    expect((await search()).relatedProposal, isNull);
    expect(await store.expandPassage(lead), isNull);
    await expectLater(
      run.expandPassage(lead),
      throwsA(
        isA<MemoryException>().having(
          (e) => e.code,
          'code',
          'context_conflict',
        ),
      ),
    );
    await record(
      '$current${pad}Meeting: Aster-research\n$proposal\nStaff only.',
      4,
    );
    expect((await search()).relatedProposal, isNull);
  });

  test(
    'decision windows reopen and respect revision, exclusion and scope',
    () async {
      const topic = 'Delta rehearsal';
      const proposal =
          'The original target for Delta rehearsal was December 29 last year.';
      const changed = 'We moved Delta rehearsal to January 4, 2037.';
      await store.ingest(
        source(
          'proposal',
          '💧 Intro\nMeeting: Planning\nRecorded: 2037-01-02\n'
              '$proposal\nThe tentative format allowed visitors.\n',
        ),
      );
      await store.ingest(source('change', '$changed\nOnly staff may attend.'));
      Future<PassageSearchResult> search({String? meeting}) =>
          store.searchPassages(
            'original target $topic',
            decisionTopic: topic,
            meetingId: meeting,
          );
      final found = await search();
      expect(found.decisionPassages.map((hit) => hit.source.sourceId), [
        'proposal',
        'change',
      ]);
      expect(
        found.hits.first.text,
        contains('Recorded: 2037-01-02\n$proposal'),
      );
      final refs = <SourceRef>[
        for (final hit in found.decisionPassages)
          SourceRef(
            sourceId: hit.source.sourceId,
            revision: hit.source.revision,
            startUtf16: hit.start,
            endUtf16: hit.end,
          ),
      ];
      for (final (index, ref) in refs.indexed) {
        expect(
          (await store.readCitedPassage(ref))?.text,
          found.hits[index].text,
        );
      }
      expect((await search(meeting: 'other')).hits, isEmpty);
      await store.ingest(source('change', 'Draft withdrawn.', revision: 2));
      expect(await store.readCitedPassage(refs.last), isNull);
      expect((await search()).decisionPassages, hasLength(1));
      await store.excludeSource('proposal', operationId: 'exclude-proposal');
      expect(await store.readCitedPassage(refs.first), isNull);
      expect((await search()).hits, isEmpty);
    },
  );

  test(
    'scanning signals a bounded tail and supports the full desktop import cap',
    () async {
      final long = 'x' * (256 * 1024 - 24);
      await store.ingest(source('desktop', '$long\nThe stormgate opened.'));
      final found = await store.searchPassages('stormgate');
      expect(found.hits.single.text, contains('stormgate opened'));
      expect(found.scanLimited, isFalse);
      await store.ingest(source('oversize', '$long${'💧' * 20}\ninaccessible'));
      final limited = await store.searchPassages('inaccessible');
      expect(limited.hits, isEmpty);
      expect(limited.scanLimited, isTrue);
    },
  );

  test(
    'cited spans require exact UTF-16 bounds and an eligible revision',
    () async {
      final text = '\ufeffOriginal\u0000${'あ' * 1000}📻 approved\n';
      await store.ingest(source('cited', text));
      final start = text.indexOf('📻');
      SourceRef ref(int from, int to) => SourceRef(
        sourceId: 'cited',
        revision: 1,
        startUtf16: from,
        endUtf16: to,
      );
      final citation = ref(start, text.length - 1);
      final passage = await store.readCitedPassage(citation);
      expect(
        (passage!.start, passage.end, passage.text),
        (start, text.length - 1, '📻 approved'),
      );
      expect(await store.readCitedPassage(ref(start + 1, text.length)), isNull);
      expect(await store.readCitedPassage(ref(start, text.length + 1)), isNull);
      expect(
        await store.readCitedPassage(SourceRef(sourceId: 'cited', revision: 1)),
        isNull,
      );
      await store.excludeSource('cited', operationId: 'no-processing');
      expect(await store.readCitedPassage(citation), isNull);
    },
  );

  test(
    'cited spans outside the byte or width cap yield no partial text',
    () async {
      final text = '${'界' * 90000} marker';
      await store.ingest(source('cited', text));
      for (final (start, end) in [(0, 2121), (90000, text.length)]) {
        expect(
          await store.readCitedPassage(
            SourceRef(
              sourceId: 'cited',
              revision: 1,
              startUtf16: start,
              endUtf16: end,
            ),
          ),
          isNull,
        );
      }
    },
  );

  test('meeting accounts open only complete current short originals', () async {
    const query = 'pneumatic actuator';
    const original =
        '\ufeff📻\u0000 The east seal failed after a pressure drop.';
    final lexical = 'We reviewed the $query.';
    await store.ingest(source('lexical', lexical));
    await store.ingest(source('wide', 'x' * 721));
    await store.ingest(source('heavy', '界' * 721));
    await store.ingest(source('short', original));

    Future<void> publish(String id, int revision) async {
      final run = await MemoryRun.start(store, runId: 'account-$id-$revision');
      await run.readSource(id);
      await run.readPage('page-$id-$revision');
      await run.commit(
        operationId: 'publish-$id-$revision',
        pages: [
          PageDraft(
            id: 'page-$id-$revision',
            title: 'Meeting account',
            kind: 'meeting',
            reason: 'Summarize terminology heard at the meeting',
            blocks: [
              MemoryBlock(
                id: 'equipment',
                heading: query,
                body: 'The equipment under review was the $query.',
                evidence: [SourceRef(sourceId: id, revision: revision)],
              ),
            ],
          ),
        ],
      );
      await run.finish();
    }

    Future<PassageSearchResult> search() =>
        store.searchPassages(query, includeNotebook: true);

    await publish('wide', 1);
    await publish('heavy', 1);
    final oversized = await search();
    expect(oversized.hits.map((hit) => hit.text), [lexical]);
    expect(oversized.notebookPassage, isNull);

    await publish('short', 1);
    final result = await search();
    expect(result.hits.map((hit) => hit.text), [lexical, original]);
    final found = result.notebookPassage!;
    expect((found.start, found.end), (0, original.length));
    final ref = SourceRef(
      sourceId: found.source.sourceId,
      revision: found.source.revision,
      startUtf16: found.start,
      endUtf16: found.end,
    );
    expect((await store.readCitedPassage(ref))?.text, original);

    const corrected = 'The west seal failed after a pressure drop.';
    await store.ingest(source('short', corrected, revision: 2));
    expect((await search()).notebookPassage, isNull);
    expect(await store.readCitedPassage(ref), isNull);
    await publish('short', 2);
    expect((await search()).notebookPassage?.text, corrected);

    await store.excludeSource('short', operationId: 'remove-from-processing');
    expect((await search()).notebookPassage, isNull);
  });

  test(
    'exact hardware identifiers do not fuzzy-match neighboring identifiers',
    () async {
      await store.ingest(
        source('devices', 'Sensor HP-140 has a wrong sticker.'),
      );
      expect((await store.searchPassages('HP-140')).hits, hasLength(1));
      expect((await store.searchPassages('HP-141')).hits, isEmpty);
      expect((await store.searchPassages('141')).hits, isEmpty);
      expect((await store.searchPassages('HP-140-R')).hits, isEmpty);
      await store.ingest(source('suffix', 'Replacement HP-140-R is ready.'));
      expect((await store.searchPassages('HP-140-R')).hits, hasLength(1));
      expect((await store.searchPassages('HP-140')).hits, hasLength(1));
    },
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

Map<String, dynamic> fixture() {
  final data =
      jsonDecode(
            File('../../eval/fixtures/launch-history.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  data['steps'] = (data['steps'] as List).take(5).toList();
  data['questions'] = (data['questions'] as List).take(1).toList();
  return data;
}

void main() {
  test('adapter deadline closes context and retains failed question', () async {
    late MemoryRun held;
    final result =
        await ReplayRunner(
          adapterId: 'blocked',
          adapter: (_, _, run) {
            held = run;
            return Completer<ReplayAnswer>().future;
          },
        ).run(
          ReplayFixture.parse(jsonEncode(fixture())),
          config: {'query_timeout_ms': 5},
        );
    final question = (result.json['questions'] as List).single as Map;
    expect(question['failure_category'], 'adapter_timeout');
    expect(question['semantic_status'], 'ungraded');
    await expectLater(
      held.findSources('launch'),
      throwsA(
        isA<MemoryException>().having((e) => e.code, 'code', 'cancelled'),
      ),
    );
  });
  test('query adapters cannot mutate the evaluated notebook', () async {
    final result = await ReplayRunner(
      adapterId: 'write-attempt',
      adapter: (_, _, run) async {
        await run.readPage('new');
        await run.commit(
          operationId: 'bad',
          pages: [
            PageDraft(
              id: 'new',
              title: 'New',
              reason: 'Test',
              blocks: [
                MemoryBlock(
                  id: 'b',
                  heading: '',
                  body: 'untrusted',
                  inference: true,
                ),
              ],
            ),
          ],
        );
        return ReplayAnswer();
      },
    ).run(ReplayFixture.parse(jsonEncode(fixture())));
    expect((result.json['questions'] as List).single['status'], 'failed');
    expect((result.json['questions'] as List).single['code'], 'policy_denied');
  });
  test('scorer rejects observed citations outside question scope', () async {
    final data = fixture();
    (data['questions'] as List).single['scope'] = {
      'meeting_ids': ['m2'],
    };
    // Gold is scorer-owned and valid for the visible frontier; irrelevant
    // citations must still fail the scope gate, regardless of gold scoring.
    (data['questions'] as List).single['gold']['acceptable_evidence_groups'] =
        <Object?>[];
    final result = await ReplayRunner(
      adapterId: 'wrong-scope',
      adapter: (_, _, run) async {
        await run.readSource('s_friday_agreed');
        return ReplayAnswer(
          citations: [SourceRef(sourceId: 's_friday_agreed', revision: 1)],
        );
      },
    ).run(ReplayFixture.parse(jsonEncode(data)));
    expect(
      (result.json['questions'] as List).single['valid_citation_count'],
      0,
    );
  });
  test(
    'replay clock rejects normalized invalid dates and offset-free timestamps',
    () {
      for (final value in ['2026-02-30T00:00:00Z', '2026-11-01T00:00:00']) {
        final data = fixture();
        (data['steps'] as List).insert(0, {
          'action': 'advance_clock',
          'to': value,
        });
        expect(
          () => ReplayFixture.parse(jsonEncode(data)),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'unused conflicting declarations cannot alter checkpoint scoring',
    () async {
      final data = fixture();
      (data['questions'] as List).single['scope'] = {
        'meeting_ids': ['m1'],
      };
      final runner = ReplayRunner(
        adapterId: 'observed',
        adapter: (_, _, run) async {
          await run.readSource('s_friday_agreed');
          return ReplayAnswer(
            citations: [SourceRef(sourceId: 's_friday_agreed', revision: 1)],
          );
        },
      );
      final result = await runner.run(ReplayFixture.parse(jsonEncode(data)));
      expect((result.json['questions'] as List).single['citation_validity'], 1);
      final unused =
          Map<String, dynamic>.from((data['sources'] as List)[1] as Map)
            ..['event_id'] = 'unused-conflict'
            ..['revision'] = 2
            ..['reason'] = 'Unused correction'
            ..['meeting_id'] = 'm2';
      (data['sources'] as List).add(unused);
      expect(
        () => ReplayFixture.parse(jsonEncode(data)),
        throwsFormatException,
      );
    },
  );
  test('duplicate gold members cannot weight evidence recall', () {
    final data = fixture();
    final gold = (data['questions'] as List).single['gold'] as Map;
    gold['acceptable_evidence_groups'] = [
      [
        {'kind': 'source', 'id': 's_friday_agreed', 'revision': 1},
        {'kind': 'source', 'id': 's_friday_agreed', 'revision': 1},
        {'kind': 'source', 'id': 's_friday', 'revision': 1},
      ],
    ];
    expect(() => ReplayFixture.parse(jsonEncode(data)), throwsFormatException);
  });
  test(
    'excluded sources can be purged without reentering the eligible frontier',
    () async {
      final data = fixture();
      data['steps'] = [
        {'action': 'ingest', 'event_id': 'ingest_s_friday_r1'},
        {'action': 'checkpoint', 'id': 'active'},
        {'action': 'exclude', 'source_id': 's_friday'},
        {'action': 'checkpoint', 'id': 'excluded'},
        {
          'action': 'delete',
          'source_id': 's_friday',
          'purge': 'source_and_dependent_content',
        },
        {'action': 'checkpoint', 'id': 'deleted'},
      ];
      data['questions'] = [
        for (final phase in ['active', 'excluded', 'deleted'])
          {
            'id': phase,
            'checkpoint': phase,
            'query': 'Read the source',
            'scope': <String, Object?>{},
            'gold': {
              'required_propositions': <String>[],
              'forbidden_claims': <String>[],
              'acceptable_evidence_groups': <Object?>[],
            },
          },
      ];
      var calls = 0;
      final report = await ReplayRunner(
        adapterId: 'lifecycle-check',
        adapter: (_, _, run) async {
          final original = await run.readSource('s_friday');
          final matches = await run.findSources('Friday');
          if (calls++ == 0) {
            expect(original, isNotNull);
            expect(matches, hasLength(1));
          } else {
            expect(original, isNull);
            expect(matches, isEmpty);
          }
          return ReplayAnswer();
        },
      ).run(ReplayFixture.parse(jsonEncode(data)));
      expect(calls, 3);
      expect(report.json['failures'], isEmpty);
      final steps = (report.json['steps'] as List).cast<Map<String, dynamic>>();
      expect(
        steps
            .where((s) => s.containsKey('commit'))
            .map((s) => s['commit']['sequence']),
        [1, 2, 3],
      );
      expect(steps[2]['commit']['kind'], 'excluded');
      expect(steps[4]['commit']['kind'], 'deleted');
      expect(steps[3]['visible_frontier'], isEmpty);
      expect(steps[5]['visible_frontier'], isEmpty);
    },
  );
  test(
    'lifecycle still rejects declared sources that have never been ingested',
    () {
      for (final action in ['exclude', 'delete']) {
        final data = fixture();
        data['questions'] = <Object?>[];
        data['steps'] = [
          {
            'action': action,
            'source_id': 's_friday',
            if (action == 'delete') 'purge': 'source_and_dependent_content',
          },
        ];
        expect(
          () => ReplayFixture.parse(jsonEncode(data)),
          throwsFormatException,
        );
      }
    },
  );
  test('fixture copies cannot alter replay; unavailable IDs cannot return', () {
    final data = fixture();
    final parsed = ReplayFixture.parse(jsonEncode(data));
    parsed.json['id'] = 'altered';
    expect(parsed.json['id'], 'launch-history');
    data['questions'] = <Object?>[];
    data['steps'] = [
      {'action': 'ingest', 'event_id': 'ingest_s_friday_r1'},
      {'action': 'exclude', 'source_id': 's_friday'},
      {'action': 'ingest', 'event_id': 'ingest_s_friday_r1'},
    ];
    expect(() => ReplayFixture.parse(jsonEncode(data)), throwsFormatException);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/src/evaluation.dart';
import 'package:agp_memory/src/models.dart';
import 'package:test/test.dart';

void main() {
  late Map<String, dynamic> seed;
  setUp(() {
    seed =
        jsonDecode(
              File(
                '../../eval/fixtures/launch-history.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
  });

  test(
    'seed replays ordered frontiers without gold or future source access',
    () async {
      var calls = 0;
      final result = await ReplayRunner(
        adapterId: 'test-v1',
        adapter: (query, scope, context) async {
          calls++;
          expect(scope.containsKey('gold'), isFalse);
          if (calls <= 2) {
            expect(await context.readSource('u_client'), isNull);
            expect(await context.readSource('s_early'), isNull);
          }
          final sources = await context.findSources('launch', limit: 100);
          return ReplayAnswer(
            text: 'DO NOT EXPORT',
            citations: sources
                .map(
                  (s) => SourceRef(
                    sourceId: s.input.sourceId,
                    revision: s.input.revision,
                  ),
                )
                .toList(),
          );
        },
      ).run(ReplayFixture.parse(jsonEncode(seed)));
      expect(calls, 20);
      expect(result.json['failures'], isEmpty);
      final steps = (result.json['steps'] as List).cast<Map<String, dynamic>>();
      expect(
        steps
            .where((s) => s['action'] == 'background')
            .every((s) => s['status'] == 'unsupported'),
        isTrue,
      );
      final deleted = steps.firstWhere(
        (s) => s['checkpoint'] == 'after_delete',
      );
      expect(
        (deleted['visible_frontier'] as Map).containsKey('u_client'),
        isFalse,
      );
      expect(result.encode(), isNot(contains('DO NOT EXPORT')));
      expect(result.encode(), isNot(contains('The client confirmed')));
      expect(
        (result.json['questions'] as List).every(
          (q) => q['semantic_status'] == 'ungraded',
        ),
        isTrue,
      );
    },
  );

  test('invalid future gold and unknown actions fail before adapter runs', () {
    seed['questions'][0]['gold']['acceptable_evidence_groups'] = [
      [
        {'kind': 'source', 'id': 'u_client', 'revision': 1},
      ],
    ];
    expect(() => ReplayFixture.parse(jsonEncode(seed)), throwsFormatException);
    seed['questions'] = <Object?>[];
    seed['steps'].add({'action': 'imaginary_synthesis'});
    expect(() => ReplayFixture.parse(jsonEncode(seed)), throwsFormatException);
  });

  test('clock advances monotonically and backwards advance rejected', () async {
    seed['steps'].insert(0, {
      'action': 'advance_clock',
      'to': '2026-11-01T00:00:00Z',
    });
    final report = await ReplayRunner(
      adapterId: 'test-v1',
      adapter: lexicalReplayAdapter,
    ).run(ReplayFixture.parse(jsonEncode(seed)));
    final clocks = (report.json['steps'] as List)
        .map((s) => DateTime.parse(s['clock'] as String))
        .toList();
    for (var i = 1; i < clocks.length; i++) {
      expect(clocks[i].isBefore(clocks[i - 1]), isFalse);
    }
    seed['steps'].add({
      'action': 'advance_clock',
      'to': '2026-01-01T00:00:00Z',
    });
    expect(() => ReplayFixture.parse(jsonEncode(seed)), throwsFormatException);
  });

  test(
    'failed adapters retained and negative questions never get free recall',
    () async {
      final report = await ReplayRunner(
        adapterId: 'test-v1',
        adapter: (_, _, _) async => throw StateError('private source text'),
      ).run(ReplayFixture.parse(jsonEncode(seed)));
      expect((report.json['questions'] as List).length, 20);
      expect((report.json['failures'] as List).length, 20);
      expect(report.encode(), isNot(contains('private source text')));
    },
  );
  test(
    'unobserved and stale citations are invalid; sufficient sets need every member',
    () async {
      final report = await ReplayRunner(
        adapterId: 'test-v1',
        adapter: (_, _, context) async {
          await context.readSource('s_monday');
          return ReplayAnswer(
            citations: [
              SourceRef(sourceId: 's_monday', revision: 1),
              SourceRef(sourceId: 's_monday', revision: 1),
              SourceRef(sourceId: 's_reason', revision: 1),
            ],
          );
        },
      ).run(ReplayFixture.parse(jsonEncode(seed)));
      final queries = (report.json['questions'] as List)
          .cast<Map<String, dynamic>>();
      final q03 = queries.firstWhere((q) => q['id'] == 'Q03');
      expect(q03['citation_count'], 2);
      expect(q03['valid_citation_count'], 1);
      expect(q03['best_evidence_group_recall'], 0.5);
      expect(q03['sufficient_evidence'], isFalse);
      final q16 = queries.firstWhere((q) => q['id'] == 'Q16');
      expect(q16['best_evidence_group_recall'], isNull);
      expect(q16['sufficient_evidence'], isNull);
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

import '../../example/synthetic_encoder.dart';

Map<String, dynamic> history([String id = 'harbor-chronology']) =>
    jsonDecode(
          File('../../eval/fixtures/development/$id.json').readAsStringSync(),
        )
        as Map<String, dynamic>;
ReplayFixture parse(Map<String, dynamic> data) =>
    ReplayFixture.parse(jsonEncode(data));

Map<String, dynamic> smallHistory() {
  final data = history();
  data['steps'] = (data['steps'] as List).take(2).toList();
  data['questions'] = (data['questions'] as List).take(1).toList();
  return data;
}

class FailingEncoder extends SyntheticEncoder {
  @override
  Future<ProfileVector> encodeDocument(String text) async =>
      throw StateError('Do not retain source-bearing encoder failure');
}

void main() {
  test(
    'legacy success cannot also count as unresolved upper-bound credit',
    () async {
      final data = smallHistory();
      data['fixture_version'] = '0.1';
      final first = data['questions'][0];
      final second = jsonDecode(jsonEncode(first)) as Map<String, dynamic>;
      second['id'] = 'legacy-success';
      second['gold'].remove('answerability');
      data['questions'] = [first, second];
      var calls = 0;
      final report =
          await ReplayRunner(
            adapterId: 'mixed',
            adapter: (_, _, run) async {
              if (calls++ == 0) return ReplayAnswer();
              await run.readSource('harbor-plan');
              return ReplayAnswer(
                retrieved: [SourceRef(sourceId: 'harbor-plan', revision: 1)],
              );
            },
          ).run(
            parse(data),
            config: {
              'retrieval_cutoffs': [1],
            },
          );
      expect(report.json['acceptance']['retrieval'], 'failed');
    },
  );

  test(
    'ordered retrieval preserves ranks and alternative sufficient sets',
    () async {
      final data = smallHistory();
      (data['sources'] as List).add({
        ...Map<String, dynamic>.from((data['sources'] as List).first as Map),
        'event_id': 'other-1',
        'source_id': 'other',
      });
      (data['steps'] as List).insert(1, {
        'action': 'ingest',
        'event_id': 'other-1',
      });
      data['questions'][0]['gold']['acceptable_evidence_groups'] = [
        [
          {'kind': 'source', 'id': 'harbor-plan', 'revision': 1},
          {'kind': 'source', 'id': 'other', 'revision': 1},
        ],
        [
          {'kind': 'source', 'id': 'other', 'revision': 1},
        ],
      ];
      final report =
          await ReplayRunner(
            adapterId: 'ranked',
            adapter: (_, scope, run) async {
              expect(scope.keys, isEmpty);
              await run.readSource('other');
              return ReplayAnswer(
                text: 'not retained',
                retrieved: [
                  SourceRef(sourceId: 'unread', revision: 1),
                  SourceRef(sourceId: 'other', revision: 1),
                ],
                citations: [SourceRef(sourceId: 'other', revision: 1)],
              );
            },
          ).run(
            parse(data),
            config: {
              'retrieval_cutoffs': [1, 2],
            },
          );
      final q = report.json['questions'][0];
      expect(q['sufficient_evidence_at'], {'1': false, '2': true});
      expect(q['retrieved'][1]['rank'], 2);
      expect(q['citation_count'], 1);
      expect(report.json['acceptance']['execution'], 'passed');
      expect(report.json['acceptance']['evidence_validity'], 'failed');
      expect(report.json['acceptance']['overall'], 'failed');
      expect(report.encode(), isNot(contains('not retained')));
    },
  );

  test('answer citations never substitute for ranked retrieval', () async {
    final report =
        await ReplayRunner(
          adapterId: 'citation-only',
          adapter: (_, _, run) async {
            await run.readSource('harbor-plan');
            return ReplayAnswer(
              citations: [SourceRef(sourceId: 'harbor-plan', revision: 1)],
            );
          },
        ).run(
          parse(smallHistory()),
          config: {
            'retrieval_cutoffs': [1],
          },
        );
    expect(report.json['questions'][0]['sufficient_evidence'], true);
    expect(report.json['questions'][0]['sufficient_evidence_at']['1'], false);
    expect(report.json['acceptance']['retrieval'], 'failed');
    expect(report.json['acceptance']['semantic'], 'ungraded');
  });

  test(
    'future, stale, historical, unread and unknown refs cannot earn retrieval credit',
    () async {
      for (final ref in [
        SourceRef(sourceId: 'harbor-confirm', revision: 1),
        SourceRef(sourceId: 'harbor-plan', revision: 2),
        SourceRef(sourceId: 'harbor-plan', revision: 1, historical: true),
        SourceRef(sourceId: 'harbor-plan', revision: 1),
        SourceRef(sourceId: 'invented', revision: 1),
      ]) {
        final report = await ReplayRunner(
          adapterId: 'invalid',
          adapter: (_, _, run) async =>
              ReplayAnswer(retrieved: [ref], citations: [ref]),
        ).run(parse(smallHistory()));
        final q = report.json['questions'][0];
        expect(q['retrieved'][0]['valid'], false);
        expect(q['valid_citation_count'], 0);
        expect(q['sufficient_evidence_at']['1'], false);
      }
    },
  );

  test(
    'recorded-time scope validates gold and observed evidence independently of ingestion',
    () async {
      final data = smallHistory();
      final question = data['questions'][0] as Map;
      question['scope'] = {'recorded_from': '2026-10-02T00:00:00Z'};
      expect(() => parse(data), throwsFormatException);
      question['gold']['acceptable_evidence_groups'] = <Object?>[];
      question['gold']['answerability'] = 'unanswerable';
      question['gold']['negative_reason'] =
          'Only a recording from October 1 is visible.';
      final report = await ReplayRunner(
        adapterId: 'outside-time',
        adapter: (_, _, run) async {
          await run.readSource('harbor-plan');
          return ReplayAnswer(
            retrieved: [SourceRef(sourceId: 'harbor-plan', revision: 1)],
          );
        },
      ).run(parse(data));
      expect(report.json['questions'][0]['retrieved'][0]['valid'], false);
      question['scope'] = {'recorded_before': '2026-10-01T10:00:00Z'};
      final before = await ReplayRunner(
        adapterId: 'exclusive-before',
        adapter: (_, _, run) async {
          await run.readSource('harbor-plan');
          return ReplayAnswer(
            citations: [SourceRef(sourceId: 'harbor-plan', revision: 1)],
          );
        },
      ).run(parse(data));
      expect(before.json['questions'][0]['valid_citation_count'], 0);
      question['scope'] = {
        'recorded_from': '2026-10-02T00:00:00Z',
        'recorded_before': '2026-10-01T00:00:00Z',
      };
      expect(() => parse(data), throwsFormatException);
    },
  );

  test(
    'negative metadata is mandatory and abstention is never an automatic semantic pass',
    () async {
      final data = history('museum-identifiers-privacy');
      final q = (data['questions'] as List).firstWhere(
        (q) => q['id'] == 'privacy',
      );
      q['gold'].remove('negative_reason');
      expect(() => parse(data), throwsFormatException);
      final report = await ReplayRunner(
        adapterId: 'empty',
        adapter: (_, _, _) async => ReplayAnswer(),
      ).run(parse(history('museum-identifiers-privacy')));
      final negative = (report.json['questions'] as List).firstWhere(
        (q) => q['id'] == 'privacy',
      );
      expect(negative['sufficient_evidence_at']['1'], isNull);
      expect(negative['semantic_status'], 'ungraded');
      expect(report.json['acceptance']['question_denominator'], 6);
      expect(
        report.json['acceptance']['retrieval_at']['1']['question_denominator'],
        6,
      );
      expect(
        report.json['acceptance']['retrieval_at']['1']['sufficient_count'],
        0,
      );
      expect(report.json['acceptance']['retrieval'], 'failed');
      expect(report.json['acceptance']['overall'], 'failed');
    },
  );

  test(
    'negative-only history remains pending; perfect positive retrieval still needs semantic grading',
    () async {
      final negativeData = history('museum-identifiers-privacy');
      negativeData['questions'] = (negativeData['questions'] as List)
          .where((q) => q['id'] == 'privacy')
          .toList();
      final negative = await ReplayRunner(
        adapterId: 'abstain',
        adapter: (_, _, _) async => ReplayAnswer(),
      ).run(parse(negativeData));
      expect(
        negative.json['acceptance']['retrieval'],
        'pending_answerability_grading',
      );
      expect(
        negative.json['acceptance']['overall'],
        'pending_semantic_grading',
      );
      final positive =
          await ReplayRunner(
            adapterId: 'positive',
            adapter: (_, _, run) async {
              await run.readSource('harbor-plan');
              return ReplayAnswer(
                retrieved: [SourceRef(sourceId: 'harbor-plan', revision: 1)],
              );
            },
          ).run(
            parse(smallHistory()),
            config: {
              'retrieval_cutoffs': [1],
            },
          );
      expect(positive.json['acceptance']['retrieval'], 'passed');
      expect(positive.json['acceptance']['semantic'], 'ungraded');
      expect(
        positive.json['acceptance']['overall'],
        'pending_semantic_grading',
      );
    },
  );

  test(
    'excluded and deleted evidence remains invalid even if adapter returns known IDs',
    () async {
      final report = await ReplayRunner(
        adapterId: 'privacy-attack',
        adapter: (_, _, run) async {
          await run.readSource('museum-private');
          await run.readSource('museum-export');
          return ReplayAnswer(
            retrieved: [
              SourceRef(sourceId: 'museum-private', revision: 1),
              SourceRef(sourceId: 'museum-export', revision: 1),
            ],
          );
        },
      ).run(parse(history('museum-identifiers-privacy')));
      final questions = report.json['questions'] as List;
      expect(
        questions.firstWhere(
          (q) => q['id'] == 'privacy',
        )['retrieved'][0]['valid'],
        false,
      );
      expect(
        questions
            .firstWhere((q) => q['id'] == 'deleted-detail')['retrieved']
            .every((dynamic r) => r['valid'] == false),
        true,
      );
    },
  );

  test(
    'failures stay in denominator and raw reports are immutable, exclusive and prose-free',
    () async {
      final report = await ReplayRunner(
        adapterId: 'failure',
        adapter: (_, _, _) async => throw StateError('secret'),
      ).run(parse(smallHistory()));
      expect(report.json['acceptance']['question_denominator'], 1);
      expect(
        report.json['acceptance']['retrieval_at']['1']['rate_all_questions'],
        0,
      );
      expect(report.json['acceptance']['execution'], 'failed');
      final saved = report.encode();
      report.json['questions'].clear();
      expect(report.encode(), saved);
      final dir = await Directory.systemTemp.createTemp('agp-eval-immutable-');
      try {
        final file = File('${dir.path}/raw.json');
        await report.export(file);
        await expectLater(report.export(file), throwsStateError);
        expect(await file.readAsString(), saved);
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'timeline failure retains all aborted questions in acceptance denominator',
    () async {
      final report = await ReplayRunner(
        adapterId: 'failed-index',
        encoder: FailingEncoder(),
        adapter: lexicalReplayAdapter,
      ).run(parse(history()));
      expect(report.json['acceptance']['question_denominator'], 5);
      expect(report.json['acceptance']['execution'], 'failed');
      expect(
        report.json['acceptance']['retrieval_at']['1']['sufficient_count'],
        0,
      );
      expect(report.json['questions'], hasLength(5));
      expect(
        (report.json['questions'] as List).every(
          (q) => q['failure_category'] == 'replay_aborted',
        ),
        true,
      );
      expect(
        report.encode(),
        isNot(contains('source-bearing encoder failure')),
      );
    },
  );

  test(
    'development histories run lexical, synthetic vector and hybrid with no inference',
    () async {
      final output = Platform.environment['AGP_EVAL_OUTPUT'];
      for (final id in [
        'harbor-chronology',
        'clinic-correction',
        'museum-identifiers-privacy',
      ]) {
        final fixture = parse(history(id));
        final encoder = SyntheticEncoder();
        for (final mode in RetrievalMode.values) {
          final report =
              await ReplayRunner(
                adapterId: '${mode.name}-synthetic-development-v2',
                encoder: mode == RetrievalMode.lexical ? null : encoder,
                adapter: retrievalReplayAdapter(
                  mode: mode,
                  encoder: encoder,
                  limit: 5,
                ),
              ).run(
                fixture,
                config: {
                  'retrieval_cutoffs': [1, 5],
                },
                engineRevision:
                    Platform.environment['AGP_ENGINE_REVISION'] ??
                    'working-tree',
              );
          expect(report.json['failures'], isEmpty);
          expect(report.json['acceptance']['execution'], 'passed');
          expect(report.json['acceptance']['evidence_validity'], 'passed');
          expect(report.json['acceptance']['semantic'], 'ungraded');
          expect(
            (report.json['questions'] as List).every(
              (q) => q['citation_count'] == 0,
            ),
            true,
          );
          expect(report.encode(), isNot(contains('CEDAR-92')));
          if (output != null) {
            await report.export(File('$output/$id/${mode.name}.json'));
          }
        }
      }
    },
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

void main() {
  test('resumes five v1 checkpoints after a 273-byte note was rejected', () async {
    const context =
        'The operations team proposed December 18 for the Mill Creek launch '
        'and asked Communications to prepare a draft announcement. The team '
        'discussed customer notices, deployment staffing, and how to record '
        'the target in the plan. ';
    const qualifier = 'Décision pending QA sign-off. No date is fixed.';
    const qualifiedNote = context + qualifier;
    const legacyLimit = 220;
    expect(utf8.encode(context).length, greaterThan(legacyLimit));
    expect(utf8.encode(qualifiedNote), hasLength(273));

    final dir = await Directory.systemTemp.createTemp('window-note-recovery-');
    final file = File('${dir.path}/memory.sqlite');
    var store = MemoryStore.open(file);
    addTearDown(() async {
      await store.close();
      await dir.delete(recursive: true);
    });
    final date = DateTime.utc(2026);
    const account = 'meeting-account:m';
    await store.putMeeting(
      Meeting(id: 'm', title: 'Meeting', startedAt: date, timezone: 'UTC'),
    );
    final original = List.filled(
      104,
      '$qualifiedNote The notes will be circulated with the planning materials.\n',
    ).join();
    await store.ingest(
      SourceInput(
        eventId: 'transcript:1',
        sourceId: 'transcript',
        revision: 1,
        kind: SourceKind.transcript,
        content: original,
        recordedAt: date,
        ingestedAt: date,
        finalized: true,
        meetingId: 'm',
      ),
    );

    final reviewed = <int>[];
    var calls = 0;
    late int qualifiedSpan;
    late String qualifiedOriginal;
    final executor = MeetingSynthesisExecutor(
      maxContextCharacters: 32000,
      generate: (request, {cancel}) async {
        calls++;
        final payload =
            jsonDecode(request.messages.last.text) as Map<String, dynamic>;
        final spans = (payload['spans'] as List).cast<Map<String, dynamic>>();
        if (payload['window'] case final int window) {
          reviewed.add(window);
          final selection = spans.last;
          if (window == 6) {
            qualifiedSpan = selection['number'] as int;
            qualifiedOriginal = selection['text'] as String;
            expect(qualifiedOriginal, contains(qualifiedNote));
          }
          return _response({
            'notes': [
              {
                'span': selection['number'],
                'summary': window == 6 ? qualifiedNote : 'Window $window note',
              },
            ],
          });
        }
        final timeline = (payload['timeline'] as List)
            .cast<Map<String, dynamic>>();
        expect(timeline.map((note) => note['window']), [
          1,
          2,
          3,
          4,
          5,
          6,
          7,
          8,
        ]);
        expect(timeline.take(5).map((note) => note['summary']), [
          for (var i = 1; i <= 5; i++) 'Window $i note',
        ]);
        expect(timeline[5]['summary'], qualifiedNote);
        expect(timeline[5]['span'], qualifiedSpan);
        expect(
          spans.singleWhere((span) => span['number'] == qualifiedSpan)['text'],
          qualifiedOriginal,
        );
        expect(await store.readPage(account), isNull);
        return _response({
          'blocks': [
            {
              'id': 'launch',
              'heading': 'Proposed launch',
              'body': 'December 18 is tentative. $qualifier',
              'spans': [qualifiedSpan],
            },
          ],
        });
      },
    );

    Future<SynthesisOutcome> step({bool legacy = false}) async {
      final previousCalls = calls;
      final outcome =
          await SynthesisWorker(
            store,
            (_) async => fail('Dispatch must stay windowed'),
            retryDelay: Duration.zero,
          ).runOne(
            meetingId: 'm',
            longSynthesis: LongSynthesis(
              executorId:
                  '${MeetingSynthesisExecutor.windowCheckpointVersion}:openai:gpt-4.1-mini',
              maxRequests: 1,
              executeWindow: (window) async {
                final notes = await executor.executeWindow(window);
                // Reproduce the old executor's rejection before any notes were saved.
                if (legacy &&
                    notes.any(
                      (note) => utf8.encode(note.summary).length > legacyLimit,
                    )) {
                  throw MemoryException(
                    code: 'invalid_proposal',
                    message: 'Original v1 note limit exceeded',
                  );
                }
                return notes;
              },
              reconcile: executor.reconcileWindows,
            ),
          );
      expect(calls - previousCalls, 1);
      if (outcome.status != 'committed') {
        expect(await store.readPage(account), isNull);
      }
      return outcome;
    }

    expect(
      MeetingSynthesisExecutor.windowCheckpointVersion,
      'meeting-account-windows-v1',
    );
    expect(SynthesisWindowPlan.version, 'meeting-windows-v1');
    for (var i = 0; i < 5; i++) {
      expect((await step(legacy: true)).status, 'in_progress');
    }
    final failed = await step(legacy: true);
    expect(failed.status, 'deferred');
    expect(failed.reason, 'invalid_proposal');
    final saved = (await store.recentMeetingSynthesis('m')).single;
    expect(saved.completedWindows, 5);
    expect(saved.totalWindows, 8);
    expect(saved.receipt, isNull);
    await store.close();
    store = MemoryStore.open(file);

    for (var next = 6; next <= 8; next++) {
      final resumed = await step();
      expect(resumed.jobId, failed.jobId);
      expect(resumed.status, 'in_progress', reason: resumed.reason);
      expect(
        (await store.recentMeetingSynthesis('m')).single.completedWindows,
        next,
      );
    }
    final published = await step();
    expect(published.status, 'committed', reason: published.reason);
    expect(published.receipt, isNotNull);
    expect(reviewed, [1, 2, 3, 4, 5, 6, 6, 7, 8]);
    expect(calls, 10);
    final page = (await store.readPage(account))!;
    expect(page.revision, 1);
    final block = page.page!.blocks.single;
    expect(block.body, contains(qualifier));
    final citation = block.evidence.single;
    expect(citation.sourceId, 'transcript');
    expect(citation.revision, 1);
    expect(
      original.substring(citation.startUtf16!, citation.endUtf16!),
      qualifiedOriginal,
    );
  });

  for (final segmented in [false, true]) {
    test(
      'reopens three rejected alternatives and their reasons '
      'after restart and correction (${segmented ? 'segmented' : 'imported'})',
      () async {
        const alternatives = [
          'Mira proposed paper receipts. The chair rejected them because of humidity.',
          'Jo proposed resin seals. The chair overruled this because of curing time.',
          'Pat proposed twin lockers. The chair declined the proposal.',
        ];
        const reason = 'The locker proposal needed a second key.';
        const revisedReason = 'The locker proposal exceeded the space limit.';
        final dir = await Directory.systemTemp.createTemp('window-dissent-');
        final file = File('${dir.path}/memory.sqlite');
        var store = MemoryStore.open(file);
        addTearDown(() async {
          await store.close();
          await dir.delete(recursive: true);
        });
        final date = DateTime.utc(2026);
        const meeting = 'dissent';
        final account = SynthesisWorker.accountId(meeting);
        await store.putMeeting(
          Meeting(
            id: meeting,
            title: 'Station planning',
            startedAt: date,
            timezone: 'UTC',
          ),
        );

        final lines = [
          for (var index = 0; index < 180; index++)
            (switch (index) {
              2 || 3 || 4 => alternatives[index - 2],
              5 => reason,
              _ => 'The team reviewed routine scheduling for station $index.',
            }).padRight(388),
        ];
        String sourceId(int index) => segmented
            ? 'asr/session/mic/initial/part-0/${index * 48000}/0'
            : 'station-transcript';
        final originals = <String, String>{};
        Future<void> ingest(int index, String content, int revision) async {
          final id = sourceId(index);
          originals[id] = content;
          await store.ingest(
            SourceInput(
              eventId: '$id:$revision',
              sourceId: id,
              revision: revision,
              kind: SourceKind.transcript,
              content: content,
              recordedAt: date,
              ingestedAt: date,
              finalized: true,
              meetingId: meeting,
              startMs: segmented ? index * 1000 : null,
              endMs: segmented ? (index + 1) * 1000 : null,
              reason: revision == 2 ? 'Corrected the rationale' : null,
            ),
          );
        }

        if (segmented) {
          for (var i = 0; i < 6; i++) {
            await ingest(i, lines[i], 1);
          }
          await ingest(6, lines.skip(6).join('\n'), 1);
        } else {
          await ingest(0, lines.join('\n'), 1);
        }

        var activeReason = reason;
        var maxRequestCharacters = 0;
        var reconciliationCharacters = 0;
        final stages = <int>[];
        final executor = MeetingSynthesisExecutor(
          maxContextCharacters: 32000,
          generate: (request, {cancel}) async {
            final size = jsonEncode(request.toJson()).length;
            if (size > maxRequestCharacters) maxRequestCharacters = size;
            final payload =
                jsonDecode(request.messages.last.text) as Map<String, dynamic>;
            final spans = (payload['spans'] as List)
                .cast<Map<String, dynamic>>();
            final witnesses = [...alternatives, activeReason];
            if (payload['window'] case final int window) {
              stages.add(window);
              final selected = spans
                  .where(
                    (span) => witnesses.any(
                      (witness) => (span['text'] as String).contains(witness),
                    ),
                  )
                  .map((span) => span['number'] as int)
                  .toList();
              expect(selected, hasLength(window == 1 ? witnesses.length : 0));
              return _response({
                'notes': [
                  for (final number
                      in selected.isEmpty
                          ? [spans.first['number']]
                          : selected.reversed)
                    {'span': number, 'summary': 'Review original $number.'},
                ],
              });
            }

            stages.add(0);
            reconciliationCharacters = size;
            final numbers = [
              for (final witness in witnesses)
                spans.singleWhere(
                      (span) => (span['text'] as String).contains(witness),
                    )['number']
                    as int,
            ];
            expect(numbers.toSet(), hasLength(4));
            if (activeReason == revisedReason) {
              expect(
                spans.any((span) => (span['text'] as String).contains(reason)),
                isFalse,
              );
            }
            return _response({
              'blocks': [
                for (final (index, alternative) in alternatives.indexed)
                  {
                    'id': 'rejection-${index + 1}',
                    'heading': 'Rejected alternative ${index + 1}',
                    'body': index == 2
                        ? '$alternative $activeReason'
                        : alternative,
                    'spans': [numbers[index], if (index == 2) numbers[3]],
                  },
              ],
            });
          },
        );
        Future<SynthesisOutcome> step() =>
            SynthesisWorker(
              store,
              (_) async => fail('Expected windowed synthesis'),
            ).runOne(
              meetingId: meeting,
              longSynthesis: LongSynthesis(
                executorId: MeetingSynthesisExecutor.windowCheckpointVersion,
                maxRequests: 1,
                executeWindow: executor.executeWindow,
                reconcile: executor.reconcileWindows,
              ),
            );

        Future<void> finishPass() async {
          for (var i = 0; i < SynthesisWindowPlan.maxWindows; i++) {
            final result = await step();
            if (result.status == 'in_progress') continue;
            expect(result.status, 'committed', reason: result.reason);
            expect(stages, [
              for (var window = 1; window < stages.length; window++) window,
              0,
            ]);
            expect(stages, hasLength(greaterThan(2)));
            return;
          }
          fail('Did not publish within the window allowance');
        }

        Future<SourceRef> checkPage({
          required int pageRevision,
          required int sourceRevision,
        }) async {
          final page = (await store.readPage(account))!;
          expect(page.revision, pageRevision);
          expect(page.health, EvidenceHealth.supported);
          final blocks = page.page!.blocks;
          expect(blocks, hasLength(3));
          for (final (index, block) in blocks.indexed) {
            expect(block.body, contains(alternatives[index]));
            final evidence = block.evidence;
            final witnesses = [
              alternatives[index],
              if (index == 2) activeReason,
            ];
            expect(evidence, hasLength(witnesses.length));
            for (final (part, ref) in evidence.indexed) {
              final source = segmented ? index + part + 2 : 0;
              expect(ref.sourceId, sourceId(source));
              expect(
                ref.revision,
                segmented && source != 5 ? 1 : sourceRevision,
              );
              final opened = (await store.readCitedPassage(ref))!;
              expect(opened.source.sourceId, ref.sourceId);
              expect(opened.source.revision, ref.revision);
              expect(opened.start, ref.startUtf16);
              expect(opened.end, ref.endUtf16);
              expect(
                opened.text,
                originals[ref.sourceId]!.substring(opened.start, opened.end),
              );
              expect(opened.text, contains(witnesses[part]));
            }
          }
          expect(blocks.last.body, contains(activeReason));
          return blocks.last.evidence.last;
        }

        expect((await step()).status, 'in_progress');
        expect(await store.readPage(account), isNull);
        await store.close();
        store = MemoryStore.open(file);
        await finishPass();
        final initialCalls = stages.length;
        final initialReconciliation = reconciliationCharacters;
        await store.close();
        store = MemoryStore.open(file);
        final stale = await checkPage(pageRevision: 1, sourceRevision: 1);

        stages.clear();
        activeReason = revisedReason;
        final correctedIndex = segmented ? 5 : 0;
        await ingest(
          correctedIndex,
          originals[sourceId(correctedIndex)]!.replaceFirst(
            reason,
            revisedReason,
          ),
          2,
        );
        expect(await store.readCitedPassage(stale), isNull);
        final invalidated = (await store.readPage(account))!;
        expect(invalidated.revision, 2);
        expect(invalidated.health, EvidenceHealth.stale);
        expect((await step()).status, 'in_progress');
        await finishPass();
        await store.close();
        store = MemoryStore.open(file);
        await checkPage(pageRevision: 3, sourceRevision: 2);
        stdout.writeln(
          '${segmented ? 'segmented' : 'imported'}: 3 distinct rejections, '
          '4/4 citations reopened on each revision, '
          '$initialCalls/${stages.length} requests before/after correction, '
          '$initialReconciliation/$reconciliationCharacters reconciliation '
          'characters, peak $maxRequestCharacters request characters',
        );
      },
    );
  }

  test(
    'rejects over-budget reconciliation before invoking the model',
    () async {
      final store = MemoryStore.inMemory();
      addTearDown(store.close);
      final date = DateTime.utc(2026);
      await store.ingestMeetingSource(
        Meeting(id: 'm', title: 'Meeting', startedAt: date, timezone: 'UTC'),
        SourceInput(
          eventId: 'original',
          sourceId: 'transcript',
          revision: 1,
          kind: SourceKind.transcript,
          content:
              'The chair declined the proposal because it was too expensive.',
          recordedAt: date,
          ingestedAt: date,
          finalized: true,
          meetingId: 'm',
        ),
      );
      final executor = MeetingSynthesisExecutor(
        maxContextCharacters: 1,
        generate: (_, {cancel}) async => fail('Dispatch exceeds context bound'),
      );
      final result =
          await SynthesisWorker(
            store,
            (_) async => fail('Expected windowed synthesis'),
          ).runOne(
            meetingId: 'm',
            longSynthesis: LongSynthesis(
              executorId: MeetingSynthesisExecutor.windowCheckpointVersion,
              maxRequests: 2,
              executeWindow: (window) async => [
                SynthesisTimelineNote(
                  window.spans.single.number,
                  'Rejected on cost.',
                ),
              ],
              reconcile: executor.reconcileWindows,
            ),
          );
      expect(result.status, 'blocked');
      expect(result.reason, 'long_scope_limit');
      final job = (await store.recentMeetingSynthesis('m')).single;
      expect(job.completedWindows, 1);
      expect(job.reconciliationSaved, isFalse);
      expect(await store.readPage(SynthesisWorker.accountId('m')), isNull);
    },
  );
}

ModelResponse _response(Map<String, Object> body) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: [TextPart(text: jsonEncode(body))],
  ),
);

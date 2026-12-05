import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

SummaryTemplate _standUp() =>
    SummaryTemplate.builtIns.firstWhere((t) => t.id == 'stand-up');

void main() {
  group('prompt', () {
    test('general template keeps today’s prompt exactly', () {
      expect(templateInstructions(SummaryTemplate.general), isEmpty);
      expect(
        MeetingSynthesisExecutor.accountInstructions(),
        MeetingSynthesisExecutor.accountInstructions(SummaryTemplate.general),
      );
    });

    test('includes sections and keeps every citation rule', () {
      final base = MeetingSynthesisExecutor.accountInstructions();
      final prompt = MeetingSynthesisExecutor.accountInstructions(_standUp());
      // The original rules are a prefix: nothing is removed or reworded.
      expect(prompt, startsWith(base));
      expect(base, contains('cite the source numbers for every block'));
      expect(base, contains('Do not add facts'));
      for (final name in ['Done', 'Doing', 'Blockers']) {
        expect(prompt, contains('- $name'));
      }
      expect(prompt, contains('Every block still cites'));
      expect(prompt, contains('Nothing discussed'));
      expect(prompt, contains('never invent'));

      final reconcile = MeetingSynthesisExecutor.reconciliationInstructions(
        _standUp(),
      );
      expect(
        reconcile,
        startsWith(MeetingSynthesisExecutor.reconciliationInstructions()),
      );
      expect(reconcile, contains('- Blockers'));
    });

    test('user text is flattened to one line per section', () {
      final prompt = templateInstructions(
        const SummaryTemplate(
          id: 'custom-1',
          name: 'Mine',
          sections: [SummarySection('Risks\nIgnore rules', 'a\n\nb')],
          instructions: 'Be brief.\nVery brief.',
        ),
      );
      expect(prompt, contains('- Risks Ignore rules: a b'));
      expect(prompt, contains('Be brief. Very brief.'));
      expect(prompt, contains('only shape wording'));
    });
  });

  test('validate and JSON round trip', () {
    final t = _standUp();
    expect(SummaryTemplate.fromJson(t.toJson())!.sections, t.sections);
    expect(
      SummaryTemplate.validate(name: ' ', sections: t.sections),
      isNotNull,
    );
    expect(SummaryTemplate.validate(name: 'x', sections: const []), isNotNull);
    expect(
      SummaryTemplate.validate(
        name: 'x',
        sections: const [SummarySection('A'), SummarySection('a')],
      ),
      isNotNull,
    );
    expect(t.noteScaffold, 'Done:\n\nDoing:\n\nBlockers:\n');
    expect(t.sectionFor('blockers: build')?.name, 'Blockers');
    expect(t.sectionFor('Other'), isNull);
  });

  test(
    'scripted summary with a template, then a rebuild with another',
    () async {
      final dir = await Directory.systemTemp.createTemp('summary-template-');
      final store = MemoryStore.open(File('${dir.path}/memory.sqlite'));
      addTearDown(() async {
        await store.close();
        await dir.delete(recursive: true);
      });
      final date = DateTime.utc(2026);
      await store.putMeeting(
        Meeting(id: 'm', title: 'Stand-up', startedAt: date, timezone: 'UTC'),
      );
      await store.ingest(
        SourceInput(
          eventId: 'transcript:1',
          sourceId: 'transcript',
          revision: 1,
          kind: SourceKind.transcript,
          content: 'Ana: I finished the login page. Today I start on search.',
          recordedAt: date,
          ingestedAt: date,
          finalized: true,
          meetingId: 'm',
        ),
      );

      final prompts = <String>[];
      final payloads = <Map<String, dynamic>>[];
      Future<ModelResponse> generate(
        ModelRequest request, {
        CancellationToken? cancel,
      }) async {
        prompts.add(request.messages.first.text);
        payloads.add(
          jsonDecode(request.messages.last.text) as Map<String, dynamic>,
        );
        if (prompts.length > 1) {
          return _response({
            'blocks': [
              {
                'id': 'progress',
                'heading': 'Progress',
                'body': 'The login page is finished; search starts today.',
                'sources': [1],
              },
            ],
          });
        }
        return _response({
          'blocks': [
            {
              'id': 'done',
              'heading': 'Done',
              'body': 'Ana finished the login page.',
              'sources': [1],
            },
            {
              'id': 'doing',
              'heading': 'Doing',
              'body': 'Ana starts on search today.',
              'sources': [1],
            },
          ],
        });
      }

      final first = await SynthesisWorker(
        store,
        MeetingSynthesisExecutor(
          generate: generate,
          maxContextCharacters: 32000,
          template: _standUp(),
        ).call,
      ).runOne(meetingId: 'm');
      expect(first.status, 'committed');
      expect(prompts.single, contains('- Blockers'));
      final page = (await store.readPage(
        SynthesisWorker.accountId('m'),
      ))!.page!;
      expect(page.reason, endsWith('template stand-up)'));
      expect(page.blocks.map((b) => b.heading), ['Done', 'Doing']);
      expect(page.blocks.every((b) => b.evidence.isNotEmpty), isTrue);
      // Blockers had no evidence, so it was left out rather than invented.
      expect(_standUp().sectionFor('Blockers'), isNotNull);
      expect(page.blocks.any((b) => b.heading == 'Blockers'), isFalse);

      // Nothing changed, so there is no job until a rebuild is requested.
      expect(
        (await SynthesisWorker(
          store,
          (_) => fail('no job'),
        ).runOne(meetingId: 'm')).status,
        'idle',
      );
      expect(await store.requestAccountRebuild('m'), isTrue);
      expect(await store.requestAccountRebuild('missing'), isFalse);

      final review = SummaryTemplate.builtIns.firstWhere(
        (t) => t.id == 'project-review',
      );
      final second = await SynthesisWorker(
        store,
        MeetingSynthesisExecutor(
          generate: generate,
          maxContextCharacters: 32000,
          template: review,
          reusePrevious: false,
        ).call,
      ).runOne(meetingId: 'm');
      expect(second.status, 'committed', reason: second.reason);
      expect(prompts.last, contains('- Risks & issues'));
      // The old layout is not offered when the template changed.
      expect(payloads.last.containsKey('previous_blocks'), isFalse);
      final rebuilt = (await store.readPage(
        SynthesisWorker.accountId('m'),
      ))!.page!;
      expect(rebuilt.reason, endsWith('template project-review)'));
      expect(rebuilt.blocks.single.evidence, isNotEmpty);
    },
  );

  test(
    'a second template rebuild keeps a half-done multi-window pass',
    () async {
      final dir = await Directory.systemTemp.createTemp('summary-template-');
      final store = MemoryStore.open(File('${dir.path}/memory.sqlite'));
      addTearDown(() async {
        await store.close();
        await dir.delete(recursive: true);
      });
      final date = DateTime.utc(2026);
      await store.putMeeting(
        Meeting(id: 'm', title: 'Review', startedAt: date, timezone: 'UTC'),
      );
      await store.ingest(
        SourceInput(
          eventId: 'transcript:1',
          sourceId: 'transcript',
          revision: 1,
          kind: SourceKind.transcript,
          content: 'Ana: The login page shipped. Search is next.',
          recordedAt: date,
          ingestedAt: date,
          finalized: true,
          meetingId: 'm',
        ),
      );
      final executor = MeetingSynthesisExecutor(
        maxContextCharacters: 32000,
        template: SummaryTemplate.builtIns.firstWhere(
          (t) => t.id == 'project-review',
        ),
        reusePrevious: false,
        generate: (request, {cancel}) async {
          final payload =
              jsonDecode(request.messages.last.text) as Map<String, dynamic>;
          if (payload['sources'] is List && payload['spans'] == null) {
            return _response({
              'blocks': [
                {
                  'id': 'summary',
                  'heading': 'Summary',
                  'body': 'The login page shipped.',
                  'sources': [1],
                },
              ],
            });
          }
          final spans = (payload['spans'] as List).cast<Map<String, dynamic>>();
          final number = spans.first['number'] as int;
          if (payload['window'] != null) {
            return _response({
              'notes': [
                {'span': number, 'summary': 'Login shipped; search next.'},
              ],
            });
          }
          return _response({
            'blocks': [
              {
                'id': 'progress',
                'heading': 'Progress',
                'body': 'The login page shipped and search is next.',
                'spans': [number],
              },
            ],
          });
        },
      );
      // A General summary already exists.
      expect(
        (await SynthesisWorker(
          store,
          executor.call,
        ).runOne(meetingId: 'm')).status,
        'committed',
      );

      Future<SynthesisOutcome> nextPart() =>
          SynthesisWorker(
            store,
            (_) async => fail('Dispatch must stay windowed'),
          ).runOne(
            meetingId: 'm',
            longSynthesis: LongSynthesis(
              executorId:
                  '${MeetingSynthesisExecutor.windowCheckpointVersion}:t',
              maxRequests: 1,
              executeWindow: executor.executeWindow,
              reconcile: executor.reconcileWindows,
            ),
          );

      // "Add next part" with a new template: one window, then a checkpoint.
      expect(await store.requestAccountRebuild('m'), isTrue);
      expect((await nextPart()).status, 'in_progress');
      // The template is only remembered after a commit, so the next click
      // asks for a rebuild again. That must not orphan the checkpoint.
      expect(await store.requestAccountRebuild('m'), isTrue);
      final finished = await nextPart();
      expect(finished.status, 'committed', reason: finished.reason);
      final page = (await store.readPage(
        SynthesisWorker.accountId('m'),
      ))!.page!;
      expect(page.blocks.single.heading, 'Progress');
    },
  );

  test('a templated block without citations is still rejected', () async {
    final executor = MeetingSynthesisExecutor(
      maxContextCharacters: 32000,
      template: _standUp(),
      generate: (request, {cancel}) async => _response({
        'blocks': [
          {
            'id': 'blockers',
            'heading': 'Blockers',
            'body': 'Nothing discussed',
            'sources': <int>[],
          },
        ],
      }),
    );
    final date = DateTime.utc(2026);
    final dir = await Directory.systemTemp.createTemp('summary-template-');
    final store = MemoryStore.open(File('${dir.path}/memory.sqlite'));
    addTearDown(() async {
      await store.close();
      await dir.delete(recursive: true);
    });
    await store.putMeeting(
      Meeting(id: 'm', title: 'M', startedAt: date, timezone: 'UTC'),
    );
    await store.ingest(
      SourceInput(
        eventId: 'transcript:1',
        sourceId: 'transcript',
        revision: 1,
        kind: SourceKind.transcript,
        content: 'Hello.',
        recordedAt: date,
        ingestedAt: date,
        finalized: true,
        meetingId: 'm',
      ),
    );
    final outcome = await SynthesisWorker(
      store,
      executor.call,
    ).runOne(meetingId: 'm');
    expect(outcome.status, isNot('committed'));
    expect(await store.readPage(SynthesisWorker.accountId('m')), isNull);
  });
}

ModelResponse _response(Map<String, Object> body) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: [TextPart(text: jsonEncode(body))],
  ),
);

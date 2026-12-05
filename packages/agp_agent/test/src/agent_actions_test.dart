import 'package:agp_agent/agp_agent.dart';
import 'package:agp_agent/src/prompts.dart' show actionApprovalGuidance;
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../example/scripted_demo.dart';

class _Notes implements MeetingNotesWriter {
  final added = <String>[];
  @override
  Future<UserNote> add({
    required String meetingId,
    required String text,
    SourceAnchor? anchor,
  }) async {
    added.add(text);
    return UserNote(
      meetingId: meetingId,
      noteId: 'n${added.length}',
      revision: 'r1',
      text: text,
    );
  }

  @override
  Future<UserNote> revise({
    required String meetingId,
    required String noteId,
    required String expectedRevision,
    required String text,
  }) => throw UnimplementedError();
}

void main() {
  late MemoryStore store;
  late Genkit ai;
  var n = 0;
  setUp(() async {
    store = MemoryStore.inMemory();
    ai = Genkit(isDevEnv: false, promptDir: null);
    await store.ingestMeetingSource(
      Meeting(
        id: 'm1',
        title: 'Kickoff',
        startedAt: DateTime.utc(2026, 10, 5),
        timezone: 'UTC',
      ),
      SourceInput(
        eventId: 'e1',
        sourceId: 'src-m1',
        revision: 1,
        kind: SourceKind.transcript,
        content: '[00:00:04] Rania: Kickoff.',
        recordedAt: DateTime.utc(2026, 10, 5),
        ingestedAt: DateTime.utc(2026, 10, 5),
        finalized: true,
        meetingId: 'm1',
      ),
    );
  });
  tearDown(() => store.close());

  Future<AssistantOutcome> ask(AssistantAgent<dynamic> a) async => a.answer(
    run: await AnswerRun.start(store, runId: 'r${n++}'),
    question: 'Note that the fee is two dollars.',
    budget: RequestBudget(maxModelCalls: 6),
    allowedLocalities: {ModelLocality.synthetic},
  );

  ModelResponse Function(ModelRequest) noteThenAnswer(List<Object?> seen) =>
      (r) {
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) {
          return toolCall('agp_note_add', {
            'meeting_id': 'm1',
            'text': 'Fee is two dollars',
          });
        }
        seen.add(outputs.last);
        return answer('Done.');
      };

  test('Ask: a note waits for approval, then is written', () async {
    final notes = _Notes();
    final asked = <AgentAction>[];
    final finished = <(AgentAction, Object?)>[];
    final seen = <Object?>[];
    final outcome = await ask(
      scriptedAgent(
        ai,
        noteThenAnswer(seen),
        name: 'm${n++}',
        notesWriter: notes,
        approveAction: (action) async {
          asked.add(action);
          // Nothing is written while the user decides.
          expect(notes.added, isEmpty);
          return true;
        },
        onActionFinished: (action, error) => finished.add((action, error)),
      ),
    );
    expect(outcome.failure, isNull);
    expect(asked.single.tool, 'agp_note_add');
    expect(asked.single.meetingId, 'm1');
    expect(asked.single.details, contains(('Note', 'Fee is two dollars')));
    expect(notes.added, ['Fee is two dollars']);
    expect(finished.single.$2, isNull);
    expect((seen.single! as Map)['saved'], isNotNull);
  });

  test('Ask: a declined note is not written and the agent continues', () async {
    final notes = _Notes();
    final seen = <Object?>[];
    final outcome = await ask(
      scriptedAgent(
        ai,
        noteThenAnswer(seen),
        name: 'm${n++}',
        notesWriter: notes,
        approveAction: (_) async => false,
      ),
    );
    expect(outcome.failure, isNull);
    expect(outcome.answer!.text, 'Done.');
    expect(notes.added, isEmpty);
    expect((seen.single! as Map)['declined'], isTrue);
  });

  test('host write tools are gated; reads are not', () async {
    final sent = <String>[];
    final asked = <String>[];
    final seen = <Object?>[];
    final outcome = await ask(
      scriptedAgent(
        ai,
        (r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) return toolCall('demo_read', {});
          if (outputs.length == 1) {
            return toolCall('demo_send', {'text': 'hello'});
          }
          seen.add(outputs.last);
          return answer('Sent.');
        },
        name: 'm${n++}',
        hostTools: [
          HostTool(
            name: 'demo_read',
            description: 'Read.',
            inputSchema: const {'type': 'object'},
            call: (_) async => {'items': <Object?>[]},
          ),
          HostTool(
            name: 'demo_send',
            description: 'Send.',
            inputSchema: const {'type': 'object'},
            mutatesHostState: true,
            describeAction: (input) => AgentAction(
              tool: 'demo_send',
              title: 'Send a message',
              details: [('Message', '${input['text']}')],
            ),
            call: (input) async {
              sent.add('${input['text']}');
              return {'sent': true};
            },
          ),
        ],
        approveAction: (action) async {
          asked.add(action.tool);
          return true;
        },
      ),
    );
    expect(outcome.failure, isNull);
    expect(asked, ['demo_send']);
    expect(sent, ['hello']);
    expect(seen.single, {'sent': true});
  });

  test('compaction preserves host tool identifiers and metadata', () async {
    const context = 16000;
    final prefix = 'x' * 299;
    final metadata = {
      'id': 'item-${'a' * 340}',
      'relatedId': 'related-${'b' * 340}',
      'source_ids': ['source-${'c' * 340}'],
      'handle': 'H1',
      'nextPageToken': 'token-${'t' * 500}',
      'resumeCursor': 'cursor-${'c' * 500}',
      'token': 'key-${'k' * 500}',
      'next_page': 'next-${'n' * 500}',
      'date': '2026-12-05',
    };
    late Object? shown;
    final outcome = await ask(
      scriptedAgent(
        ai,
        (r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) return toolCall('demo_read', {});
          shown = outputs.single;
          return answer('Read the planning notes.');
        },
        name: 'm${n++}',
        maxContextCharacters: context,
        hostTools: [
          HostTool(
            name: 'demo_read',
            description: 'Read planning notes.',
            inputSchema: const {'type': 'object'},
            call: (_) async => {
              'items': [
                {
                  ...metadata,
                  'meeting': 'm' * 1200,
                  'pageTitle': 'p' * 400,
                  'speakers': ['Rania', 's' * 400, 'Nour'],
                  'text': '$prefix📌${' notes' * 2500}',
                },
              ],
            },
          ),
        ],
      ),
    );
    expect(outcome.failure, isNull);
    final shortened = shown! as Map;
    expect(shortened, contains('shortened'));
    expect(shortened['items'], [
      {
        ...metadata,
        'meeting': '${'m' * 120}…',
        'pageTitle': '${'p' * 120}…',
        'speakers': ['Rania', '${'s' * 113}…'],
        'text': '$prefix…',
      },
    ]);
    expect(outcome.peakContextCharacters, lessThanOrEqualTo(context));
  });

  for (final forceErasure in [false, true]) {
    test(
      forceErasure
          ? 'erasing a mixed batch preserves a declined action'
          : 'compaction keeps a result when the extract would cost more',
      () async {
        final small = {'text': 'x' * 350};
        late List<Object?> shown;
        final notes = _Notes();
        final outcome = await ask(
          scriptedAgent(
            ai,
            (request) {
              final outputs = toolOutputs(request);
              if (outputs.isNotEmpty) {
                shown = outputs;
                return answer('The note was declined.');
              }
              return ModelResponse(
                finishReason: FinishReason.stop,
                message: Message(
                  role: Role.model,
                  content: [
                    ...toolCall('demo_read', {
                      'small': true,
                    }, 'small').message!.content,
                    ...toolCall('demo_read', {}, 'large').message!.content,
                    ...toolCall('agp_note_add', {
                      'meeting_id': 'm1',
                      'text': 'The fee is two dollars.',
                    }, 'write').message!.content,
                  ],
                ),
              );
            },
            name: 'm${n++}',
            maxContextCharacters: 16000,
            notesWriter: notes,
            approveAction: (_) async => false,
            hostTools: [
              HostTool(
                name: 'demo_read',
                description: 'Read planning notes.',
                inputSchema: const {'type': 'object'},
                call: (input) async => input['small'] == true
                    ? small
                    : {forceErasure ? 'token' : 'text': 'z' * 22000},
              ),
            ],
          ),
        );
        expect(outcome.failure, isNull);
        expect(shown, hasLength(3));
        if (forceErasure) {
          expect(shown[1], contains('elided'));
        } else {
          expect(shown[0], small);
          expect(shown[1], contains('shortened'));
        }
        expect(shown[2], {
          'declined': true,
          'message': contains('do not try it again'),
        });
        expect(notes.added, isEmpty);
      },
    );
  }

  test(
    'approval guidance appears only when asking with a write tool',
    () async {
      Future<String> systemFor({
        required bool asks,
        MeetingNotesWriter? notes,
      }) async {
        late String system;
        final model = noteThenAnswer([]);
        await ask(
          scriptedAgent(
            ai,
            (r) {
              system = r.messages.first.text;
              return notes == null ? answer('Done.') : model(r);
            },
            name: 'm${n++}',
            notesWriter: notes,
            approveAction: (_) async => true,
            asksBeforeActions: asks,
          ),
        );
        return system;
      }

      final notes = _Notes();
      expect(
        await systemFor(asks: true, notes: notes),
        contains(actionApprovalGuidance),
      );
      // Auto-accept never waits, and a chat with nothing to write has nothing
      // to approve: the request stays the size it was before approvals.
      expect(
        await systemFor(asks: false, notes: notes),
        isNot(contains(actionApprovalGuidance)),
      );
      expect(
        await systemFor(asks: true),
        isNot(contains(actionApprovalGuidance)),
      );
      expect(notes.added, hasLength(2));
    },
  );
}

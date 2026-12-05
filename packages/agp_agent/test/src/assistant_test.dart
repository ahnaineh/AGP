import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_agent/src/prompts.dart' show finalTurnNotice;
import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:genkit/genkit.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../../example/scripted_demo.dart';

const _kickoff = '''
[00:00:04] Rania: Okay, let's start the kickoff for the delivery pilot.
[00:02:00] Karim: I proposed a hundred and fifty thousand lira per delivery.
[00:02:05] Lina: I don't want to price in lira. Two dollars flat.
[00:02:30] Rania: Decision: delivery fee is two dollars flat. Agreed?
[00:02:40] Karim: Yes.
''';

class _Notes implements MeetingNotesWriter {
  final added = <(String, String, SourceAnchor?)>[];
  final expected = <String>[];
  @override
  Future<UserNote> add({
    required String meetingId,
    required String text,
    SourceAnchor? anchor,
  }) async {
    added.add((meetingId, text, anchor));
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
  }) async {
    expected.add(expectedRevision);
    return UserNote(
      meetingId: meetingId,
      noteId: noteId,
      revision: 'r2',
      text: text,
    );
  }
}

class _Personal implements PersonalMemoryStore {
  _Personal({this.canSave = true});
  @override
  final bool canSave;
  final items = <PersonalMemoryItem>[];
  @override
  Future<List<PersonalMemoryItem>> search(String query) async => [
    for (final i in items)
      if (words(query).any(words(i.statement).contains)) i,
  ];
  @override
  Future<PersonalMemoryItem> save({
    required String statement,
    String? topic,
    int? replaces,
  }) async {
    if (statement.length > 500) {
      throw ArgumentError('A statement of 1 to 500 characters is required');
    }
    if (replaces != null) {
      final old = items.indexWhere((i) => i.id == replaces);
      items[old] = PersonalMemoryItem(
        id: items[old].id,
        statement: items[old].statement,
        topic: items[old].topic,
        recordedAt: items[old].recordedAt,
        current: false,
      );
    }
    final item = PersonalMemoryItem(
      id: items.length + 1,
      statement: statement,
      topic: topic,
      recordedAt: DateTime.utc(2026, 11, 30),
    );
    items.add(item);
    return item;
  }

  @override
  Future<bool> forget(int id) async {
    final before = items.length;
    items.removeWhere((i) => i.id == id);
    return items.length < before;
  }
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
        content: _kickoff,
        recordedAt: DateTime.utc(2026, 10, 5),
        ingestedAt: DateTime.utc(2026, 10, 5),
        finalized: true,
        meetingId: 'm1',
      ),
    );
  });
  tearDown(() => store.close());

  AssistantAgent<dynamic> agent(
    ModelResponse Function(ModelRequest) fn, {
    int context = 60000,
    PersonalMemoryStore? personal,
    bool learns = false,
    UserNotesReader? notes,
    MeetingNotesWriter? writer,
    SemanticScores? semantic,
    bool enableReports = false,
  }) => scriptedAgent(
    ai,
    fn,
    name: 'm${n++}',
    maxContextCharacters: context,
    clock: () => DateTime.utc(2026, 11, 30, 9),
    personalMemory: personal,
    learnsPersonalMemory: learns,
    userNotes: notes,
    notesWriter: writer,
    semanticScores: semantic,
    enableReports: enableReports,
  );

  Future<AssistantOutcome> ask(
    AssistantAgent<dynamic> a, {
    String question = 'What is the delivery fee?',
    List<ChatTurn> history = const [],
    int maxModelCalls = 10,
  }) async => a.answer(
    run: await AnswerRun.start(store, runId: 'r${n++}'),
    question: question,
    history: history,
    budget: RequestBudget(maxModelCalls: maxModelCalls),
    allowedLocalities: {ModelLocality.synthetic},
  );

  String firstCite(Object? output) =>
      ((output! as Map)['passages'] as List).first['cite'] as String;

  test(
    'installed task instructions respect the selected meeting and active recording',
    () async {
      final selected = (await store.listMeetings()).single;
      final other = Meeting(
        id: 'other-id',
        title: 'Other meeting',
        startedAt: DateTime.utc(2026, 11, 15),
        timezone: 'UTC',
      );
      await store.ingestMeetingSource(
        other,
        SourceInput(
          eventId: 'other-event',
          sourceId: 'other-source',
          revision: 1,
          kind: SourceKind.transcript,
          meetingId: other.id,
          content: '[00:00:01] UnrelatedSpeaker: This is another transcript.',
          recordedAt: other.startedAt,
          ingestedAt: other.startedAt,
          finalized: true,
        ),
      );
      final prompt = <String>[];
      final model = modelRef<dynamic>('fixture/installed');
      final installed = AssistantAgent(
        ai: ai,
        model: model,
        capabilities: ModelCapabilities(
          modelName: model.name,
          locality: ModelLocality.synthetic,
          toolCalling: true,
          maxContextCharacters: 60000,
        ),
        taskRunner:
            ({
              required instructions,
              required conversation,
              required tools,
              required cancel,
            }) async {
              prompt.add(instructions);
              return '{"answer":"Hello","citations":[]}';
            },
      );
      for (final scope in [selected, other, null]) {
        final result = await installed.answer(
          run: await AnswerRun.start(store, runId: 'task-${n++}'),
          question: 'Hello',
          activeRecording: other,
          selectedMeeting: scope,
          budget: RequestBudget(),
          allowedLocalities: {ModelLocality.synthetic},
        );
        expect(result.failure, isNull);
      }
      final [scoped, recording, global] = prompt;
      for (final value in [selected.title, 'Rania']) {
        expect(scoped, contains(value));
        expect(recording, isNot(contains(value)));
        expect(global, contains(value));
      }
      for (final value in [
        other.id,
        other.title,
        '2026-11-15',
        'UnrelatedSpeaker',
        'Active recording right now',
      ]) {
        expect(scoped, isNot(contains(value)));
        expect(recording, contains(value));
        expect(global, contains(value));
      }
    },
  );

  test('searches, reads context and releases an exact span citation', () async {
    late String system;
    final outcome = await ask(
      agent((r) {
        system = r.messages.first.text;
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) {
          return toolCall('agp_search', {'query': 'delivery fee'});
        }
        if (outputs.length == 1) {
          final p = ((outputs.last! as Map)['passages'] as List).first as Map;
          return toolCall('agp_read_source', {
            'source_id': p['source_id'],
            'chunk': p['chunk'],
          });
        }
        expect((outputs.last! as Map)['text'], contains('Two dollars flat'));
        return answer(
          'Two dollars flat, agreed at the kickoff.',
          citations: [(outputs.last! as Map)['cite'] as String],
        );
      }),
    );
    expect(outcome.failure, isNull);
    final ref = outcome.answer!.sources.single;
    expect(ref.sourceId, 'src-m1');
    expect(ref.startUtf16, isNotNull);
    expect(
      _kickoff.substring(ref.startUtf16!, ref.endUtf16!),
      contains('two dollars flat'),
    );
    expect(system, contains('2026-11-30'));
    expect(system, contains('"id":"m1","date":"2026-10-05","title":"Kickoff"'));
  });

  test('unrenamed transcript sends byte-identical prompts and tools', () async {
    final packets = <Object?>[];
    final outcome = await ask(
      agent((request) {
        packets.add(request.toJson());
        final outputs = toolOutputs(request);
        return switch (outputs.length) {
          0 => toolCall('agp_list_meetings', {}),
          1 => toolCall('agp_search', {'query': 'delivery fee'}),
          2 => toolCall('agp_read_source', {'source_id': 'src-m1'}),
          _ => answer(
            'Two dollars.',
            citations: [(outputs.last as Map)['cite'] as String],
          ),
        };
      }),
    );
    expect(outcome.failure, isNull);
    expect(packets, hasLength(4));
    // Captured from origin/main a814c3b with this scripted conversation.
    final bytes = utf8.encode(jsonEncode(packets));
    expect(
      sha256.convert(bytes).toString(),
      '8089ce2720beb6255b6e11cb2ecaea5aaa69cee6a8ea02b04660d513a1a5e98f',
    );
  });

  test(
    'renamed speakers round-trip through tools and report quotes keep strict evidence',
    () async {
      // The byte-for-byte test above keeps the original plain-text fixture.
      // This revision is a timed transcript with inline speaker metadata.
      final original = (await store.readSource('src-m1'))!.input;
      await store.ingest(
        SourceInput(
          eventId: 'timed-revision',
          sourceId: original.sourceId,
          revision: 2,
          kind: original.kind,
          content: original.content,
          recordedAt: original.recordedAt,
          ingestedAt: original.ingestedAt,
          meetingId: original.meetingId,
          finalized: true,
          startMs: 0,
          endMs: 160000,
          reason: 'Restore source timing.',
        ),
      );
      final baseline = (await store.searchChunks(
        ChunkSearchRequest(query: 'delivery fee', speakers: {'Rania'}),
      )).passages.first;
      await store.setSpeakerName(
        'm1',
        importedTranscriptTrack,
        'Rania',
        'Sara',
      );
      final outcome = await ask(
        agent((request) {
          final outputs = toolOutputs(request);
          if (outputs.isEmpty) return toolCall('agp_list_meetings', {});
          if (outputs.length == 1) {
            final meeting =
                ((outputs.single as Map)['meetings'] as List).single as Map;
            final speaker = (meeting['speakers'] as List).firstWhere(
              (s) => s == 'Sara (Rania)',
            );
            return toolCall('agp_search', {
              'query': 'what did Sara say about the delivery fee?',
              'speakers': [speaker],
            });
          }
          if (outputs.length == 2) {
            final passage =
                ((outputs.last as Map)['passages'] as List).first as Map;
            expect(passage['speakers'], contains('Sara (Rania)'));
            return toolCall('agp_read_source', {'source_id': 'src-m1'});
          }
          final read = outputs[2] as Map;
          expect(read['text'], contains('Sara (Rania):'));
          final cite = read['cite'] as String;
          if (outputs.length == 3) {
            final quote = (read['text'] as String).split('\n').first;
            return toolCall('create_report', {
              'title': 'Delivery report',
              'sections': [
                {
                  'heading': 'Transcript',
                  'blocks': [
                    {'type': 'quote', 'source': cite, 'text': quote},
                    {
                      'type': 'quote',
                      'source': cite,
                      'text': quote.replaceFirst('Sara', 'Maya'),
                    },
                    {
                      'type': 'quote',
                      'source': cite,
                      'text': quote.replaceFirst('kickoff', 'wrap-up'),
                    },
                  ],
                },
              ],
            });
          }
          return answer('Two dollars.', citations: [cite]);
        }, enableReports: true),
      );
      expect(outcome.failure, isNull);
      final report = outcome.answer!.reports.single;
      expect(
        report.draft.sections.single.blocks.whereType<ReportQuote>().map(
          (quote) => quote.source,
        ),
        ['[1]', '(unverified)', '(unverified)'],
      );
      expect(report.evidence.single.transcript?.sourceId, 'src-m1');
      expect((await store.readCitedPassage(baseline.ref))?.text, baseline.text);
      expect(
        (await store.readCitedPassage(outcome.answer!.sources.single))?.text,
        startsWith('[00:00:04] Rania:'),
      );
    },
  );

  Map<String, Object?> hostResults(ModelRequest r) {
    final text = r.messages.last.text;
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    return jsonDecode(text.substring(start, end + 1)) as Map<String, Object?>;
  }

  test('single retrieval answers from one host search without tools', () async {
    final requests = <ModelRequest>[];
    final outcome = await ask(
      scriptedAgent(
        ai,
        (r) {
          requests.add(r);
          // No tool messages: the passages arrive as plain text.
          expect(toolOutputs(r), isEmpty);
          return answer(
            'Two dollars flat.',
            citations: [firstCite(hostResults(r))],
          );
        },
        name: 'm${n++}',
        singleRetrieval: true,
      ),
    );
    expect(outcome.failure, isNull);
    expect(requests, hasLength(1));
    expect(requests.single.tools ?? const [], isEmpty);
    expect(outcome.modelCalls, 1);
    expect(outcome.toolCalls, 2); // the meeting index and the one search
    expect(outcome.answer!.sources, hasLength(1));
    expect(outcome.answer!.limitations, isEmpty);
  });

  test(
    'single retrieval with one model call keeps a malformed reply as partial',
    () async {
      final outcome = await ask(
        scriptedAgent(
          ai,
          (_) => ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [TextPart(text: 'Two dollars flat, I think.')],
            ),
          ),
          name: 'm${n++}',
          singleRetrieval: true,
        ),
        maxModelCalls: 1,
      );
      expect(outcome.failure, isNull);
      expect(outcome.answer!.status, AnswerStatus.partial);
      expect(outcome.modelCalls, 1);
    },
  );

  test('tool mistakes come back as errors the model can fix', () async {
    final outcome = await ask(
      agent((r) {
        final outputs = toolOutputs(r);
        return switch (outputs.length) {
          0 => toolCall('agp_nonexistent', {}),
          1 => toolCall('agp_search', {'order': 'sideways', 'query': 'fee'}),
          2 => toolCall('agp_search', {'query': 'fee'}),
          _ => answer('Two dollars.', citations: [firstCite(outputs.last)]),
        };
      }),
    );
    expect(outcome.failure, isNull);
    expect(outcome.recoveredErrors, 2);
    expect(outcome.answer!.sources, hasLength(1));
  });

  test(
    'fenced JSON is accepted; malformed replies get another chance',
    () async {
      var finals = 0;
      final outcome = await ask(
        agent((r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) return toolCall('agp_search', {'query': 'fee'});
          if (finals++ == 0) return text('The fee is two dollars.');
          return text(
            '```json\n${jsonEncode({
              'answer': 'Two dollars.',
              'citations': [firstCite(outputs.last)],
            })}\n```',
          );
        }),
      );
      expect(outcome.failure, isNull);
      expect(outcome.recoveredErrors, 1);
      expect(outcome.answer!.text, 'Two dollars.');
    },
  );

  test('inventing a citation handle triggers feedback, not failure', () async {
    var tries = 0;
    final outcome = await ask(
      agent((r) {
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) return toolCall('agp_search', {'query': 'fee'});
        if (tries++ == 0) return answer('Two dollars.', citations: ['S99']);
        return answer('Two dollars.', citations: [firstCite(outputs.last)]);
      }),
    );
    expect(outcome.failure, isNull);
    expect(outcome.recoveredErrors, 1);
    expect(outcome.answer!.sources.single.sourceId, 'src-m1');
  });

  test('a stripped invented citation leaves the answer partial', () async {
    final outcome = await ask(
      agent((r) {
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) return toolCall('agp_search', {'query': 'fee'});
        return answer(
          'Two dollars [${firstCite(outputs.last)}]. Budget 900 [S99].',
          citations: [firstCite(outputs.last), 'S99'],
        );
      }),
    );
    expect(outcome.failure, isNull);
    // The uncited claim stays, so the answer is no longer fully supported.
    expect(outcome.answer!.status, AnswerStatus.partial);
    expect(outcome.answer!.sources.single.sourceId, 'src-m1');
    expect(outcome.answer!.limitations, [
      'Removed 1 citation(s) to evidence the assistant was not shown.',
    ]);
  });

  ModelResponse cutOff(String value) => ModelResponse(
    finishReason: FinishReason.length,
    message: Message(
      role: Role.model,
      content: [TextPart(text: value)],
    ),
  );

  for (final (reply, saved) in [
    // A structured reply keeps only the readable prefix of its answer.
    (
      r'{"answer":"Two dollars \"flat\", per deli',
      'Two dollars "flat", per deli',
    ),
    // Plain text is kept as it is.
    ('Two dollars flat, I th', 'Two dollars flat, I th'),
  ]) {
    test('a reply cut off every time is saved as partial: $reply', () async {
      final outcome = await ask(agent((_) => cutOff(reply)));
      expect(outcome.failure, isNull);
      expect(outcome.answer!.text, saved);
      expect(outcome.answer!.status, AnswerStatus.partial);
      expect(outcome.answer!.sources, isEmpty);
      expect(outcome.answer!.limitations, [
        'The reply had no verified structure or citations.',
      ]);
    });
  }

  test(
    'a cut-off JSON reply with no readable answer is a protocol error',
    () async {
      final outcome = await ask(
        agent((_) => cutOff('{"status":"answered","citations":["S1"],"answ')),
      );
      expect(outcome.failure, 'model_protocol');
      expect(outcome.answer, isNull);
    },
  );

  test(
    'a malformed function call or incomplete reply is asked again',
    () async {
      var calls = 0;
      final outcome = await ask(
        agent((r) {
          if (calls++ == 0) throw const RecoverableReplyFailure();
          expect(r.messages.last.text, contains('could not be read'));
          return answer('Not discussed.', status: 'not_found');
        }),
      );
      expect(outcome.failure, isNull);
      expect(outcome.recoveredErrors, 1);
      expect(outcome.answer!.status, AnswerStatus.notFound);
    },
  );

  test('a reply that is never readable ends as a protocol error', () async {
    var calls = 0;
    final outcome = await ask(
      agent((_) {
        calls++;
        throw const RecoverableReplyFailure();
      }),
    );
    expect(outcome.failure, 'model_protocol');
    expect(calls, greaterThan(1));
  });

  test('readablePartialAnswer decodes the answer prefix', () {
    expect(
      readablePartialAnswer('{"answer":"Jon will book the tele'),
      'Jon will book the tele',
    );
    // The text alias, escapes, a cut \u escape and a fence.
    expect(
      readablePartialAnswer('```json\n{"text": "a\\nb\\u00e9\\u00'),
      'a\nbé',
    );
    // A nested "answer" is not the top-level one.
    expect(
      readablePartialAnswer('{"presentation":{"answer":"no"},"answer":"yes'),
      'yes',
    );
    // A cut surrogate pair drops its first half.
    expect(readablePartialAnswer(r'{"answer":"ok \ud83d'), 'ok');
    expect(readablePartialAnswer('{"answer":"'), isNull);
    expect(readablePartialAnswer('{"citations":["S1"'), isNull);
    expect(readablePartialAnswer('  plain  '), 'plain');
    expect(readablePartialAnswer('  '), isNull);
  });

  test('when the budget runs out the model answers with what it has', () async {
    final offered = <bool>[];
    final outcome = await ask(
      agent((r) {
        offered.add(r.tools?.isNotEmpty ?? false);
        if (r.tools?.isEmpty ?? true) {
          expect(r.messages.last.text, contains('Stop investigating'));
          return answer('Probably two dollars.', status: 'partial');
        }
        return toolCall('agp_search', {
          'query': 'fee ${toolOutputs(r).length}',
        });
      }),
      maxModelCalls: 3,
    );
    expect(offered, [true, true, false]);
    expect(outcome.answer!.status, AnswerStatus.partial);
    expect(outcome.answer!.limitations.join(), contains('cut short'));
  });

  test('a transcript arriving mid-answer is harmless', () async {
    var ingested = false;
    final outcome = await ask(
      agent((r) {
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) return toolCall('agp_search', {'query': 'fee'});
        if (!ingested) {
          ingested = true;
          store.ingest(
            SourceInput(
              eventId: 'live',
              sourceId: 'live',
              revision: 1,
              kind: SourceKind.userMessage,
              content: 'Unrelated note about lunch.',
              recordedAt: DateTime.utc(2026, 11, 30),
              ingestedAt: DateTime.utc(2026, 11, 30),
              finalized: true,
            ),
          );
        }
        return answer('Two dollars.', citations: [firstCite(outputs.first)]);
      }),
    );
    expect(outcome.failure, isNull);
    expect(outcome.answer!.sources, hasLength(1));
  });

  test(
    'deleting a source trimmed out of a search result is harmless',
    () async {
      for (final id in ['big', 'small']) {
        await store.ingest(
          SourceInput(
            eventId: id,
            sourceId: id,
            revision: 1,
            kind: SourceKind.userMessage,
            content: id == 'big'
                ? 'Courier rota courier rota. ${'Courier rota notes. ' * 70}'
                : 'Courier rota mentioned once.',
            recordedAt: DateTime.utc(2026, 11, 20),
            ingestedAt: DateTime.utc(2026, 11, 20),
            finalized: true,
          ),
        );
      }
      var deleted = false;
      List<String>? shown;
      final outcome = await ask(
        scriptedAgent(
          ai,
          (r) {
            final outputs = toolOutputs(r);
            if (outputs.isEmpty) {
              return toolCall('agp_search', {'query': 'courier rota'});
            }
            if (!deleted) {
              deleted = true;
              shown = [
                for (final p in (outputs.last! as Map)['passages'] as List)
                  p['source_id'] as String,
              ];
              final dropped = {'big', 'small'}.difference(shown!.toSet());
              for (final id in dropped) {
                store.deleteSource(id, operationId: 'drop-$id');
              }
              return toolCall('agp_list_meetings', {});
            }
            return answer('A courier rota exists.');
          },
          name: 'trim${n++}',
          clock: () => DateTime.utc(2026, 11, 30, 9),
          maxToolResultCharacters: 1500,
        ),
      );
      expect(shown, hasLength(1));
      expect(outcome.failure, isNull);
    },
  );

  test('a passage trimmed out of a search result cannot be cited', () async {
    for (final id in ['big', 'small']) {
      await store.ingest(
        SourceInput(
          eventId: id,
          sourceId: id,
          revision: 1,
          kind: SourceKind.userMessage,
          content: id == 'big'
              ? 'Courier rota courier rota. ${'Courier rota notes. ' * 70}'
              : 'Courier rota mentioned once.',
          recordedAt: DateTime.utc(2026, 11, 20),
          ingestedAt: DateTime.utc(2026, 11, 20),
          finalized: true,
        ),
      );
    }
    String? shownId;
    final outcome = await ask(
      scriptedAgent(
        ai,
        (r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) {
            return toolCall('agp_search', {'query': 'courier rota'});
          }
          final shown = (outputs.last! as Map)['passages'] as List;
          expect(shown, hasLength(1));
          shownId = shown.single['source_id'] as String;
          // S2 would have been the trimmed passage's handle.
          return answer('A courier rota exists.', citations: ['S1', 'S2']);
        },
        name: 'trim${n++}',
        clock: () => DateTime.utc(2026, 11, 30, 9),
        maxToolResultCharacters: 1500,
      ),
    );
    expect(
      outcome.answer?.sources.map((s) => s.sourceId).toSet() ?? const {},
      everyElement(shownId),
    );
  });

  test('compaction before first dispatch cannot authorize a passage', () async {
    const parallelSearches = 16;
    for (var i = 0; i < parallelSearches; i++) {
      await store.ingest(
        SourceInput(
          eventId: 'long-$i',
          sourceId: 'long-$i',
          revision: 1,
          kind: SourceKind.userMessage,
          content: 'Shuttle$i schedule. ${'Route information. ' * 130}',
          recordedAt: DateTime.utc(2031),
          ingestedAt: DateTime.utc(2031),
          finalized: true,
        ),
      );
    }
    var calls = 0;
    List<Object?> outputs = [];
    final model = agent((r) {
      if (++calls == 1) {
        return ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(
            role: Role.model,
            content: [
              for (var i = 0; i < parallelSearches; i++)
                ToolRequestPart(
                  toolRequest: ToolRequest(
                    name: 'agp_search',
                    ref: 'search$i',
                    input: {'query': 'shuttle$i', 'exact': true, 'limit': 1},
                  ),
                ),
            ],
          ),
        );
      }
      outputs = toolOutputs(r);
      return answer('Result.', citations: ['S1']);
    }, context: 13500);
    final outcome = await ask(model, maxModelCalls: 2);
    expect(calls, 2);
    expect(outputs, hasLength(parallelSearches));
    expect(outputs.first, contains('elided'));
    expect(firstCite(outputs.last), 'S16');
    expect(outcome.failure, isNull);
    expect(outcome.answer!.sources, isEmpty);
  });

  for (final showFullFirst in [false, true]) {
    test(
      showFullFirst
          ? 'a later shortened delivery preserves the earlier full span'
          : 'a shortened first delivery only verifies the visible prefix',
      () async {
        const prefixQuote = 'Shuttle schedule starts on Monday.';
        const suffixQuote = 'The final departure is cancelled.';
        final prefix = '$prefixQuote ${'x' * (298 - prefixQuote.length)}';
        final original = '$prefix📌 ${'regular service ' * 45}$suffixQuote';
        await store.ingest(
          SourceInput(
            eventId: 'shuttle',
            sourceId: 'shuttle',
            revision: 1,
            kind: SourceKind.userMessage,
            content: original,
            recordedAt: DateTime.utc(2031),
            ingestedAt: DateTime.utc(2031),
            finalized: true,
          ),
        );
        const search = {'query': 'shuttle', 'limit': 1};
        var calls = 0;
        final outcome = await ask(
          scriptedAgent(
            ai,
            (request) {
              calls++;
              final outputs = toolOutputs(request);
              if (showFullFirst && calls == 1) {
                return toolCall('agp_search', search, 'first');
              }
              if (calls == (showFullFirst ? 2 : 1)) {
                if (showFullFirst) {
                  expect(
                    (outputs.single as Map)['passages'].single['text'],
                    original,
                  );
                }
                return ModelResponse(
                  finishReason: FinishReason.stop,
                  message: Message(
                    role: Role.model,
                    content: [
                      for (var i = 0; i < 6; i++)
                        ToolRequestPart(
                          toolRequest: ToolRequest(
                            name: 'agp_search',
                            ref: 'search$i',
                            input: search,
                          ),
                        ),
                    ],
                  ),
                );
              }
              if (calls == (showFullFirst ? 3 : 2)) {
                for (final output in outputs.skip(showFullFirst ? 1 : 0)) {
                  final passage = ((output as Map)['passages'] as List).single;
                  expect(passage['cite'], 'S1');
                  expect(passage['text'], '$prefix…');
                }
                return toolCall('create_report', {
                  'title': 'Shuttle schedule',
                  'sections': [
                    {
                      'heading': 'Service',
                      'blocks': [
                        for (final quote in [prefixQuote, suffixQuote])
                          {'type': 'quote', 'text': quote, 'source': 'S1'},
                      ],
                    },
                  ],
                }, 'report');
              }
              return answer('Shuttle schedule [S1].', citations: ['S1']);
            },
            name: 'm${n++}',
            enableReports: true,
            maxContextCharacters: 15000,
          ),
        );

        expect(outcome.failure, isNull);
        final released = outcome.answer!;
        final expectedEnd = showFullFirst ? original.length : prefix.length;
        expect(released.sources.single.startUtf16, 0);
        expect(released.sources.single.endUtf16, expectedEnd);
        final report = released.reports.single;
        expect(report.sources.single.endUtf16, expectedEnd);
        expect(
          report.draft.sections.single.blocks.whereType<ReportQuote>().map(
            (quote) => quote.source,
          ),
          ['[1]', showFullFirst ? '[1]' : '(unverified)'],
        );
      },
    );
  }

  test('deleting a cited source mid-answer withholds the answer', () async {
    var deleted = false;
    final outcome = await ask(
      agent((r) {
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) return toolCall('agp_search', {'query': 'fee'});
        if (!deleted) {
          deleted = true;
          store.deleteSource('src-m1', operationId: 'privacy');
          return toolCall('agp_list_meetings', {});
        }
        return answer('Two dollars.', citations: [firstCite(outputs.first)]);
      }),
    );
    expect(outcome.failure, 'evidence_withdrawn');
    expect(outcome.answer, isNull);
    // The deleted text is never sent to the model again.
    expect(outcome.modelCalls, 2);
  });

  test('a source deleted by a later tool in the batch is never sent', () async {
    final delivered = <Object?>[];
    var deleted = false;
    final outcome = await ask(
      scriptedAgent(
        ai,
        (request) {
          delivered.addAll(toolOutputs(request));
          if (delivered.isNotEmpty) return answer('Two dollars.');
          return ModelResponse(
            finishReason: FinishReason.stop,
            message: Message(
              role: Role.model,
              content: [
                ...toolCall('agp_search', {
                  'query': 'delivery fee',
                }, 'search').message!.content,
                ...toolCall('another_read', {}, 'read').message!.content,
              ],
            ),
          );
        },
        hostTools: [
          HostTool(
            name: 'another_read',
            description: 'Read the accompanying document.',
            inputSchema: const {'type': 'object'},
            call: (_) async {
              await store.deleteSource(
                'src-m1',
                operationId: 'withdraw-before-send',
              );
              deleted = true;
              return {'read': true};
            },
          ),
        ],
      ),
    );
    expect(deleted, isTrue);
    expect(
      outcome.toolCalls,
      3,
    ); // Meeting metadata and the two requested tools.
    expect(outcome.modelCalls, 1);
    expect(delivered, isEmpty);
    expect(outcome.failure, 'evidence_withdrawn');
  });

  test('excluding a searched source stops the next model dispatch', () async {
    var excluded = false;
    final outcome = await ask(
      agent((r) {
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) return toolCall('agp_search', {'query': 'fee'});
        if (!excluded) {
          excluded = true;
          store.excludeSource('src-m1', operationId: 'hide');
          return toolCall('agp_list_meetings', {});
        }
        return answer('Two dollars.', citations: [firstCite(outputs.first)]);
      }),
    );
    expect(outcome.failure, 'evidence_withdrawn');
    expect(outcome.answer, isNull);
    expect(outcome.modelCalls, 2);
  });

  test(
    'a searched source that stops reading back stops the next model dispatch',
    () async {
      // A store over a raw handle, so the test can damage a stored payload.
      final raw = sqlite3.openInMemory();
      await store.close();
      store = MemoryStore.withExecutor(
        NativeDatabase.opened(raw, enableMigrations: false),
      );
      await store.ingest(
        SourceInput(
          eventId: 'e1',
          sourceId: 'src-m1',
          revision: 1,
          kind: SourceKind.userMessage,
          content: _kickoff,
          recordedAt: DateTime.utc(2026, 10, 5),
          ingestedAt: DateTime.utc(2026, 10, 5),
          finalized: true,
        ),
      );
      var damaged = false;
      final outcome = await ask(
        agent((r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) return toolCall('agp_search', {'query': 'fee'});
          if (!damaged) {
            damaged = true;
            raw.execute(
              "UPDATE source_versions SET payload='{broken' "
              "WHERE source_id='src-m1'",
            );
            return toolCall('agp_list_meetings', {});
          }
          return answer('Two dollars.', citations: [firstCite(outputs.first)]);
        }),
      );
      expect(outcome.failure, 'evidence_unavailable');
      expect(outcome.answer, isNull);
      // The unreadable text is never sent to the model again.
      expect(outcome.modelCalls, 2);
    },
  );

  test('a correction after reading makes the citation historical', () async {
    var corrected = false;
    final outcome = await ask(
      agent((r) {
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) return toolCall('agp_search', {'query': 'fee'});
        if (!corrected) {
          corrected = true;
          store.ingest(
            SourceInput(
              eventId: 'fix',
              sourceId: 'src-m1',
              revision: 2,
              kind: SourceKind.transcript,
              content: _kickoff.replaceAll('Two dollars', 'Three dollars'),
              recordedAt: DateTime.utc(2026, 10, 5),
              ingestedAt: DateTime.utc(2026, 10, 6),
              finalized: true,
              meetingId: 'm1',
              reason: 'Transcription fix',
              replaces: [SourceRef(sourceId: 'src-m1', revision: 1)],
            ),
          );
        }
        return answer('Two dollars.', citations: [firstCite(outputs.first)]);
      }),
    );
    expect(outcome.failure, isNull);
    expect(outcome.answer!.sources.single.historical, isTrue);
    expect(outcome.answer!.limitations.join(), contains('corrected'));
  });

  test('earlier conversation is part of the context', () async {
    late List<Message> seen;
    await ask(
      agent((r) {
        seen = r.messages;
        return answer('You asked about the fee.');
      }),
      question: 'What did I just ask?',
      history: const [
        ChatTurn.user('What is the delivery fee?'),
        ChatTurn.assistant('Two dollars flat.'),
      ],
    );
    expect(seen[1].role, Role.user);
    expect(seen[1].text, 'What is the delivery fee?');
    expect(seen[2].role, Role.model);
    expect(seen.last.text, 'What did I just ask?');
  });

  test(
    'personal memory: the model saves, replaces and cites entries',
    () async {
      final personal = _Personal();
      final save = await ask(
        agent((r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) {
            return toolCall('agp_personal_save', {
              'statement': 'Prefers weekly summaries on Monday',
              'topic': 'pilot',
            });
          }
          return answer('Noted.');
        }, personal: personal),
        question: 'For the pilot, I like weekly summaries on Monday.',
      );
      expect(save.saved.single.statement, contains('Monday'));
      final update = await ask(
        agent((r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) {
            return toolCall('agp_personal_search', {'query': 'summaries'});
          }
          if (outputs.length == 1) {
            final id = ((outputs.last! as Map)['entries'] as List).first['id'];
            return toolCall('agp_personal_save', {
              'statement': 'Prefers weekly summaries on Friday',
              'topic': 'pilot',
              'replaces': id,
            });
          }
          final cite =
              ((outputs.last! as Map)['saved'] as Map)['cite'] as String;
          return answer('Updated to Friday.', citations: [cite]);
        }, personal: personal),
        question: 'Actually, make the summaries Friday.',
      );
      expect(update.failure, isNull);
      expect(personal.items.first.current, isFalse);
      expect(update.answer!.personal.single.statement, contains('Friday'));
    },
  );

  test('saving is not offered without consent', () async {
    late List<String> offered;
    await ask(
      agent((r) {
        offered = [for (final t in r.tools ?? <ToolDefinition>[]) t.name];
        return answer('Okay.');
      }, personal: _Personal(canSave: false)),
    );
    expect(offered, contains('agp_personal_search'));
    expect(offered, isNot(contains('agp_personal_save')));
  });

  Future<String> systemPrompt({
    required bool canSave,
    bool learns = true,
  }) async {
    late String system;
    await ask(
      agent(
        (r) {
          system = r.messages.first.text;
          return answer('Okay.');
        },
        personal: _Personal(canSave: canSave),
        learns: learns,
      ),
    );
    return system;
  }

  test(
    'with background learning the agent saves only on explicit request',
    () async {
      final system = await systemPrompt(canSave: true);
      expect(
        system,
        contains('a separate background step reads the new chat turns'),
      );
      expect(system, contains('meeting content is stored separately'));
      expect(
        system,
        contains('view, edit and forget entries on the Memory page'),
      );
      expect(
        system,
        contains(
          'Do not call agp_personal_save for facts the user merely mentions',
        ),
      );
      expect(system, contains('saving them too would duplicate them'));
      expect(system, contains('"Got it, I\'ll keep that in mind"'));
      expect(
        system,
        contains('never say something is already saved unless you saved it'),
      );
      expect(
        system,
        contains('only when the user explicitly asks you to remember or save'),
      );
      expect(
        system,
        contains(
          'Do not save things said about other people, meeting content, or '
          'one-off requests.',
        ),
      );
      expect(system, isNot(contains('saving is off')));
    },
  );

  test('without background learning the prompt says so truthfully', () async {
    final system = await systemPrompt(canSave: true, learns: false);
    expect(system, contains('automatic learning from chat is turned off'));
    expect(system, isNot(contains('background step reads')));
    expect(system, isNot(contains('keep that in mind')));
    expect(
      system,
      contains('only when the user explicitly asks you to remember or save'),
    );
  });

  test('with saving off the prompt forbids claiming a save', () async {
    final system = await systemPrompt(canSave: false);
    expect(
      system,
      contains('a separate background step reads the new chat turns'),
    );
    expect(system, contains('Saving personal memory is off for this answer'));
    expect(system, contains('say that saving is off for this answer'));
    expect(system, contains('Never claim you saved it.'));
    expect(system, isNot(contains('merely mentions')));
  });

  test(
    'a mentioned fact is left to the learner; an explicit request is saved',
    () async {
      final personal = _Personal();
      AssistantAgent<dynamic> following() => agent(
        (r) {
          final system = r.messages.first.text;
          final question = r.messages
              .lastWhere((m) => m.role == Role.user)
              .text;
          final outputs = toolOutputs(r);
          final explicit = question.toLowerCase().contains('remember');
          // Follow the prompt: save only what the user explicitly asks for.
          final mayRememberMentions = !system.contains('merely mentions');
          if (outputs.isEmpty && (explicit || mayRememberMentions)) {
            return toolCall('agp_personal_save', {
              'statement': 'Is vegetarian',
            });
          }
          return answer(
            outputs.isEmpty
                ? 'Got it, I\'ll keep that in mind.'
                : 'Saved: you are vegetarian.',
          );
        },
        personal: personal,
        learns: true,
      );

      final mentioned = await ask(
        following(),
        question: "I'm vegetarian. Any lunch ideas?",
      );
      expect(mentioned.failure, isNull);
      expect(mentioned.saved, isEmpty);
      expect(personal.items, isEmpty);

      final requested = await ask(
        following(),
        question: 'Please remember that I am vegetarian.',
      );
      expect(requested.failure, isNull);
      expect(requested.saved.single.statement, 'Is vegetarian');
      expect(personal.items.single.statement, 'Is vegetarian');
    },
  );

  test('user notes are readable and citable', () async {
    final outcome = await ask(
      agent(
        (r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) {
            return toolCall('agp_user_notes', {'meeting_id': 'm1'});
          }
          final cite =
              ((outputs.last! as Map)['notes'] as List).first['cite'] as String;
          return answer('Your note says to check the fee.', citations: [cite]);
        },
        notes: (meeting) async => [
          UserNote(
            meetingId: meeting,
            noteId: 'note-1',
            revision: 'r1',
            text: 'Check the fee with Lina.',
            offsetMs: 125000,
          ),
        ],
      ),
    );
    expect(outcome.answer!.notes.single.noteId, 'note-1');
    expect(outcome.answer!.notes.single.toJson()['author'], 'user');
  });

  for (final showFullFirst in [false, true]) {
    test(
      showFullFirst
          ? 'a later shortened note keeps the longer delivered span'
          : 'a shortened first note delivery cites only the visible prefix',
      () async {
        final prefix = '📌 ${'Budget notes. ' * 21}xxx';
        expect(prefix.length, 300);
        final original =
            '${prefix}The remaining notes are below. ${'detail ' * 30}';
        const args = {'meeting_id': 'm1'};
        final firstBatch = showFullFirst ? 2 : 1;
        var calls = 0;
        Object? initialNote, compactedNote;
        Object? noteFrom(Object? output) => switch (output) {
          {'notes': [final note]} => note,
          _ => null,
        };
        final outcome = await ask(
          scriptedAgent(
            ai,
            (request) {
              final outputs = toolOutputs(request);
              calls++;
              if (showFullFirst && calls == 1) {
                return toolCall('agp_user_notes', args, 'initial');
              }
              if (calls == firstBatch) {
                if (showFullFirst) initialNote = noteFrom(outputs.single);
                return ModelResponse(
                  finishReason: FinishReason.stop,
                  message: Message(
                    role: Role.model,
                    content: [
                      ToolRequestPart(
                        toolRequest: ToolRequest(
                          name: 'agp_user_notes',
                          ref: 'notes',
                          input: args,
                        ),
                      ),
                      ToolRequestPart(
                        toolRequest: ToolRequest(
                          name: 'read_detail',
                          ref: 'detail',
                          input: const {},
                        ),
                      ),
                    ],
                  ),
                );
              }
              compactedNote = noteFrom(outputs[showFullFirst ? 1 : 0]);
              return answer('Budget notes [N1].', citations: ['N1']);
            },
            name: 'm${n++}',
            maxContextCharacters: 16000,
            userNotes: (_) async => [
              UserNote(
                meetingId: 'm1',
                noteId: 'note-1',
                revision: 'r1',
                text: original,
              ),
            ],
            hostTools: [
              HostTool(
                name: 'read_detail',
                description: 'Read the accompanying document.',
                inputSchema: const {'type': 'object'},
                call: (_) async => {'text': 'detail ' * 3000},
              ),
            ],
          ),
        );
        expect(outcome.failure, isNull);
        if (showFullFirst) expect(initialNote, containsPair('text', original));
        expect(compactedNote, containsPair('cite', 'N1'));
        expect(compactedNote, containsPair('text', '$prefix…'));
        final citation = outcome.answer!.notes.single;
        expect(
          (citation.meetingId, citation.noteId, citation.revision),
          ('m1', 'note-1', 'r1'),
        );
        expect(
          citation.endUtf16,
          showFullFirst ? original.length : prefix.length,
        );
      },
    );
  }

  test(
    'a correction is recorded as a note anchored to the cited span',
    () async {
      final writer = _Notes();
      final outcome = await ask(
        agent((r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) return toolCall('agp_search', {'query': 'fee'});
          if (outputs.length == 1) {
            return toolCall('agp_note_add', {
              'meeting_id': 'm1',
              'text': 'The fee was actually three dollars.',
              'cite': firstCite(outputs.last),
            });
          }
          return answer('Noted the correction.');
        }, writer: writer),
        question: 'Actually the fee was three dollars.',
      );
      expect(outcome.failure, isNull);
      final (meeting, text, anchor) = writer.added.single;
      expect(meeting, 'm1');
      expect(text, contains('three dollars'));
      expect(anchor!.sourceId, 'src-m1');
      expect(outcome.notesWritten.single.noteId, 'n1');
    },
  );

  test('writes can only target handles delivered before the batch', () async {
    final personal = _Personal();
    final entry = await personal.save(statement: 'Travel by train.');
    final writer = _Notes();
    final results = <Object?>[];
    final outcome = await ask(
      agent(
        (request) {
          final outputs = toolOutputs(request);
          if (outputs.isEmpty) {
            final calls = [
              ('agp_user_notes', {'meeting_id': 'm1'}),
              ('agp_note_revise', {'note': 'N1', 'text': 'Unseen revision'}),
              ('agp_search', {'query': 'delivery fee'}),
              (
                'agp_note_add',
                {'meeting_id': 'm1', 'text': 'Unseen citation', 'cite': 'S1'},
              ),
              ('agp_personal_search', {'query': 'travel'}),
              (
                'agp_personal_save',
                {'replaces': entry.id, 'statement': 'Travel by bus.'},
              ),
              ('agp_personal_forget', {'id': entry.id}),
            ];
            return ModelResponse(
              finishReason: FinishReason.stop,
              message: Message(
                role: Role.model,
                content: [
                  for (final (i, call) in calls.indexed)
                    ToolRequestPart(
                      toolRequest: ToolRequest(
                        name: call.$1,
                        input: call.$2,
                        ref: 'call-$i',
                      ),
                    ),
                ],
              ),
            );
          }
          if (results.isEmpty) {
            results.addAll(outputs);
            return toolCall('agp_note_revise', {
              'note': 'N1',
              'text': 'Authorized revision',
            });
          }
          return answer('Updated the note.');
        },
        notes: (_) async => [
          const UserNote(
            meetingId: 'm1',
            noteId: 'note',
            revision: 'r1',
            text: 'Original note',
          ),
        ],
        writer: writer,
        personal: personal,
      ),
    );
    expect(outcome.failure, isNull);
    for (final i in [1, 3, 5, 6]) {
      expect(results[i], containsPair('error', 'invalid_arguments'));
    }
    expect(outcome.notesWritten.single.text, 'Authorized revision');
    expect(personal.items.single, same(entry));
  });

  test('revisions in one batch expect the revision the model saw', () async {
    final writer = _Notes();
    await ask(
      agent(
        (request) {
          final outputs = toolOutputs(request);
          if (outputs.isEmpty) {
            return toolCall('agp_user_notes', {'meeting_id': 'm1'});
          }
          if (outputs.length == 1) {
            return ModelResponse(
              finishReason: FinishReason.stop,
              message: Message(
                role: Role.model,
                content: [
                  for (final (i, text) in ['First', 'Second'].indexed)
                    ToolRequestPart(
                      toolRequest: ToolRequest(
                        name: 'agp_note_revise',
                        input: {'note': 'N1', 'text': text},
                        ref: 'revise-$i',
                      ),
                    ),
                ],
              ),
            );
          }
          return answer('Done.');
        },
        notes: (_) async => [
          const UserNote(
            meetingId: 'm1',
            noteId: 'note',
            revision: 'r1',
            text: 'Original note',
          ),
        ],
        writer: writer,
      ),
    );
    // The writer rejects a stale expected revision; the second call must not
    // silently inherit the first call's unseen result.
    expect(writer.expected, ['r1', 'r1']);
  });

  test('compaction shortens old results but keeps their handles', () async {
    final long = [
      for (var i = 0; i < 40; i++)
        '[00:${(i + 10).toString().padLeft(2, '0')}:00] Rania: The delivery fee '
            'discussion, part $i: ${'we compared couriers and zones again ' * 12}',
    ].join('\n');
    await store.ingestMeetingSource(
      Meeting(
        id: 'm2',
        title: 'Courier review',
        startedAt: DateTime.utc(2026, 10, 12),
        timezone: 'UTC',
      ),
      SourceInput(
        eventId: 'e2',
        sourceId: 'src-m2',
        revision: 1,
        kind: SourceKind.transcript,
        content: long,
        recordedAt: DateTime.utc(2026, 10, 12),
        ingestedAt: DateTime.utc(2026, 10, 12),
        finalized: true,
        meetingId: 'm2',
      ),
    );
    Object? original;
    Object? first;
    final outcome = await ask(
      agent((r) {
        final outputs = toolOutputs(r);
        if (outputs.length == 1) original = outputs.first;
        if (outputs.length < 6) {
          return toolCall('agp_search', {
            'query': 'delivery fee',
            'meeting_ids': ['m2'],
            'limit': 15,
          });
        }
        first = outputs.first;
        return answer('Two dollars flat.', citations: [firstCite(first)]);
      }, context: 20000),
      maxModelCalls: 8,
    );
    expect(outcome.failure, isNull);
    final shortened = first! as Map;
    expect(shortened, contains('shortened'));
    final passages = shortened['passages'] as List;
    final originals = (original! as Map)['passages'] as List;
    expect(passages, hasLength(originals.length));
    final passage = passages.first as Map;
    final full = originals.first as Map;
    expect(passage, {
      ...full,
      'text': '${(full['text'] as String).substring(0, 300)}…',
    });
    expect(passage['cite'], startsWith('S'));
    expect(passage['meeting_id'], 'm2');
    expect(passage['speakers'], ['Rania']);
    expect(outcome.answer!.sources.single.sourceId, passage['source_id']);
    expect(outcome.peakContextCharacters, lessThanOrEqualTo(20000));
  });

  const pluginRead = 'mcp__fixture__read';
  final pluginReply = {'result': 'p' * 6000};
  final plugin = HostTool(
    name: pluginRead,
    description: 'Read a plugin record.',
    inputSchema: const {'type': 'object'},
    call: (_) async => pluginReply,
  );
  final notePages = [
    for (var i = 0; i < 60; i++)
      UserNote(
        meetingId: 'm1',
        noteId: 'n$i',
        revision: 'r1',
        text: 'Note $i about the delivery fee. ${'Schedule details. ' * 20}',
      ),
  ];

  const floor = {
    'elided':
        'Earlier result removed to save space. Its citation handles still work; re-run the tool to see the text.',
  };

  test('three older note pages leave room for the newest MCP reply', () async {
    var pages = 0;
    late List<Object?> delivered;
    final outcome = await ask(
      scriptedAgent(
        ai,
        (request) {
          final outputs = toolOutputs(request);
          if (pages < 3) {
            final offset = outputs.isEmpty
                ? 0
                : (outputs.last! as Map)['next_offset']! as int;
            return toolCall('agp_user_notes', {
              'meeting_id': 'm1',
              'offset': offset,
            }, 'page-${pages++}');
          }
          if (outputs.length == 3) return toolCall(pluginRead, {}, 'plugin');
          delivered = outputs;
          return answer('Read the plugin record.');
        },
        name: 'm${n++}',
        maxContextCharacters: 32000,
        userNotes: (_) async => notePages,
        hostTools: [plugin],
      ),
      history: [ChatTurn.user('h' * 9000)],
    );
    expect(outcome.failure, isNull);
    expect(delivered, hasLength(4));
    expect(delivered.last, pluginReply);
    expect(delivered.first, floor);
  });

  test(
    'the newest batch retains at least the evidence main would send',
    () async {
      const notes = ('agp_user_notes', {'meeting_id': 'm1', 'offset': 59});
      const search = ('agp_search', {'query': 'delivery fee', 'limit': 1});
      const transcript = ('agp_read_source', {'source_id': 'src-m1'});
      const pluginCall = (pluginRead, <String, Object?>{});
      const oldNotes = ('agp_user_notes', {'meeting_id': 'm1'});

      int wireSize(List<Message> messages) => jsonEncode(
        messages.map((message) => message.toJson()).toList(),
      ).length;

      // Earlier pages can change how many handles had been allocated.
      Object? withoutCites(Object? value) => switch (value) {
        final Map<Object?, Object?> map => {
          for (final MapEntry(:key, :value) in map.entries)
            if (key != 'cite') key: withoutCites(value),
        },
        final List<Object?> list => list.map(withoutCites).toList(),
        _ => value,
      };

      var keptOnMain = 0, elidedOnMain = 0;
      for (final (older, latest) in const [
        ([oldNotes, search, transcript], [pluginCall]),
        ([oldNotes, pluginCall, search], [notes, pluginCall]),
        ([oldNotes, transcript, pluginCall], [search, pluginCall]),
        ([oldNotes, pluginCall, search], [transcript, pluginCall]),
        ([oldNotes, search, transcript], [pluginCall, pluginCall, pluginCall]),
      ]) {
        final batches = [
          for (final call in older) [call],
          latest,
        ];
        Future<({int peak, List<Message> messages})> replay(int limit) async {
          var step = 0;
          late List<Message> messages;
          final outcome = await ask(
            scriptedAgent(
              ai,
              (request) {
                if (step == batches.length) {
                  messages = request.messages;
                  return answer('Read the evidence.');
                }
                final calls = batches[step++];
                return ModelResponse(
                  finishReason: FinishReason.stop,
                  message: Message(
                    role: Role.model,
                    content: [
                      for (final (i, (name, args)) in calls.indexed)
                        ...toolCall(name, args, '$step-$i').message!.content,
                    ],
                  ),
                );
              },
              name: 'm${n++}',
              maxContextCharacters: limit,
              userNotes: (_) async => notePages,
              hostTools: [plugin],
            ),
            history: [ChatTurn.user('h' * 9000)],
          );
          expect(outcome.failure, isNull);
          expect(outcome.peakContextCharacters, lessThanOrEqualTo(limit));
          return (peak: outcome.peakContextCharacters, messages: messages);
        }

        // The latest built-in call reads one note, hit or short transcript.
        // It returns the same evidence at both limits before compaction.
        final raw = await replay(80000);
        final rawBatch = raw.messages.last;
        final toolSize = raw.peak - wireSize(raw.messages);
        for (final context in [32000, 38000]) {
          final actual = await replay(context);
          final newestIndex = actual.messages.lastIndexWhere(
            (message) => message.role == Role.tool,
          );
          final delivered = actual.messages[newestIndex];
          final mainWithLatest = [
            for (final (index, message) in actual.messages.indexed)
              if (index == newestIndex)
                rawBatch
              else if (message.role == Role.tool)
                Message(
                  role: Role.tool,
                  content: [
                    for (final part in message.content)
                      ToolResponsePart(
                        toolResponse: ToolResponse(
                          name: part.toolResponse!.name,
                          ref: part.toolResponse!.ref,
                          output: floor,
                        ),
                      ),
                  ],
                )
              else if (message.text != finalTurnNotice)
                message,
          ];
          // Main sends the full newest batch if it fits with earlier placeholders.
          // Otherwise it sends no evidence from that batch.
          if (wireSize(mainWithLatest) + toolSize <= context * 0.85) {
            keptOnMain++;
            expect(
              [
                for (final part in delivered.content)
                  withoutCites(part.toolResponse!.output),
              ],
              [
                for (final part in rawBatch.content)
                  withoutCites(part.toolResponse!.output),
              ],
              reason: '$latest after $older at $context characters',
            );
          } else {
            elidedOnMain++;
          }
        }
      }
      expect(keptOnMain, greaterThan(0));
      expect(elidedOnMain, greaterThan(0));
    },
  );

  test('meeting notes give the model each note’s stored author', () async {
    late List<Object?> rows;
    final outcome = await ask(
      agent(
        (request) {
          final outputs = toolOutputs(request);
          if (outputs.isEmpty) {
            final prompt = request.messages.first.text;
            expect(prompt, contains('author "user" is the user\'s own words'));
            expect(prompt, contains('author "assistant" is a note Duo saved'));
            return toolCall('agp_user_notes', {'meeting_id': 'm1'});
          }
          rows = (outputs.single! as Map)['notes'] as List<Object?>;
          return answer('The notes cover timing and budget.');
        },
        notes: (_) async => const [
          UserNote(
            meetingId: 'm1',
            noteId: 'user-note',
            revision: 'r1',
            text: 'Confirm the budget.',
          ),
          UserNote(
            meetingId: 'm1',
            noteId: 'duo-note',
            revision: 'r1',
            text: 'Follow up next week.',
            author: 'assistant',
          ),
        ],
      ),
    );
    expect(outcome.failure, isNull);
    expect(rows, [
      {'cite': 'N1', 'author': 'user', 'text': 'Confirm the budget.'},
      {'cite': 'N2', 'author': 'assistant', 'text': 'Follow up next week.'},
    ]);
  });

  test('a truncated result cannot authorize a guessed memory id', () async {
    final personal = _Personal();
    for (var i = 0; i < 40; i++) {
      await personal.save(statement: 'Travel choice $i. ${'x' * 450}');
    }
    final observed = <Object?>[];
    final outcome = await ask(
      agent(
        (request) {
          final outputs = toolOutputs(request);
          if (outputs.isEmpty) {
            return toolCall('agp_personal_search', {'query': 'travel'});
          }
          if (outputs.length == 1) {
            observed.add(outputs.single);
            return toolCall('agp_personal_forget', {'id': 40});
          }
          observed.add(outputs.last);
          return answer('No change.');
        },
        personal: personal,
        context: 16000,
      ),
    );
    expect(outcome.failure, isNull);
    final page = observed.first! as Map;
    expect(page, containsPair('truncated', true));
    final entries = page['entries'] as List;
    expect(entries, isNotEmpty);
    expect(entries.map((entry) => entry['id']), isNot(contains(40)));
    expect(observed.last, containsPair('error', 'invalid_arguments'));
    expect(personal.items, hasLength(40));
  });

  for (final count in [80, 13]) {
    test(
      'compacted notes resume after the delivered prefix of $count notes',
      () async {
        const offset = 4;
        // JSON escaping makes the page exceed the serialized context budget.
        String noteText(int index) => 'Note $index ${'\u0001' * 210}';
        const args = {'meeting_id': 'm1', 'offset': offset};
        final pages = <Map<String, Object?>>[];
        var calls = 0;
        final outcome = await ask(
          agent(
            (request) {
              final outputs = toolOutputs(request);
              switch (calls++) {
                case 0:
                  return toolCall('agp_user_notes', args, 'first');
                case 1:
                  final page = Map<String, Object?>.from(outputs.single as Map);
                  pages.add(page);
                  return toolCall('agp_user_notes', {
                    ...args,
                    'offset': page['next_offset'],
                  }, 'following');
                default:
                  pages.add(Map<String, Object?>.from(outputs.last as Map));
                  return answer('Read the notes.');
              }
            },
            context: 16000,
            notes: (meetingId) async => [
              for (var i = 0; i < count; i++)
                UserNote(
                  meetingId: meetingId,
                  noteId: 'n$i',
                  revision: 'r1',
                  text: noteText(i),
                ),
            ],
          ),
        );

        expect(outcome.failure, isNull);
        expect(pages, hasLength(2));
        final first = pages.first;
        expect(first, containsPair('truncated', true));
        final visible = first['notes']! as List;
        expect(visible, isNotEmpty);
        expect(first['omitted_count'], greaterThan(0));
        if (count == 13) {
          expect(first['omitted_count'], count - offset - visible.length);
        }
        final next = offset + visible.length;
        expect(first['next_offset'], next);
        final following = pages.last['notes']! as List;
        expect(following.first['text'], noteText(next));
      },
    );
  }

  test('a note found with agp_user_notes is revised by its handle', () async {
    final writer = _Notes();
    late Object? bad;
    final outcome = await ask(
      agent(
        (r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) {
            return toolCall('agp_user_notes', {'meeting_id': 'm1'});
          }
          if (outputs.length == 1) {
            return toolCall('agp_note_revise', {'note': 'N9', 'text': 'x'});
          }
          if (outputs.length == 2) {
            bad = outputs.last;
            final cite =
                ((outputs.first! as Map)['notes'] as List).first['cite']
                    as String;
            return toolCall('agp_note_revise', {
              'note': cite,
              'text': 'Check the fee with Rania.',
            });
          }
          return answer('Updated your note.');
        },
        notes: (meeting) async => [
          UserNote(
            meetingId: meeting,
            noteId: 'note-1',
            revision: 'r1',
            text: 'Check the fee with Lina.',
          ),
        ],
        writer: writer,
      ),
      question: 'Change my note to say Rania, not Lina.',
    );
    expect((bad! as Map)['error'], isNotNull);
    final revised = outcome.notesWritten.single;
    expect(
      (revised.meetingId, revised.noteId, revised.revision),
      ('m1', 'note-1', 'r2'),
    );
  });

  test('a tool batch larger than the budget still ends in an answer', () async {
    var finalTools = -1;
    final outcome =
        await agent((r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) {
            return ModelResponse(
              finishReason: FinishReason.stop,
              message: Message(
                role: Role.model,
                content: [
                  for (var i = 0; i < 4; i++)
                    ToolRequestPart(
                      toolRequest: ToolRequest(
                        name: 'agp_search',
                        ref: 'c$i',
                        input: {'query': 'fee $i'},
                      ),
                    ),
                ],
              ),
            );
          }
          finalTools = r.tools?.length ?? 0;
          return answer('Two dollars.', citations: [firstCite(outputs.first)]);
        }).answer(
          run: await AnswerRun.start(store, runId: 'batch'),
          question: 'What is the delivery fee?',
          budget: RequestBudget(maxModelCalls: 5, maxToolCalls: 4),
          allowedLocalities: {ModelLocality.synthetic},
        );
    expect(outcome.failure, isNull);
    expect(outcome.answer!.text, 'Two dollars.');
    expect(outcome.toolCalls, 4);
    expect(finalTools, 0); // the next turn was forced to answer
  });

  test('an invalid personal save is a recoverable tool error', () async {
    final personal = _Personal();
    final outcome = await ask(
      agent((r) {
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) {
          return toolCall('agp_personal_save', {'statement': 'x' * 600});
        }
        if (outputs.length == 1) {
          expect((outputs.last! as Map)['error'], 'invalid_arguments');
          return toolCall('agp_personal_save', {
            'statement': 'I prefer short answers.',
          });
        }
        return answer('Noted.');
      }, personal: personal),
      question: 'Remember that I prefer short answers.',
    );
    expect(outcome.failure, isNull);
    expect(outcome.saved.single.statement, 'I prefer short answers.');
  });

  test('a long prompt before any tool result still gets an answer', () async {
    var calls = 0;
    final outcome = await ask(
      agent((r) {
        calls++;
        return answer('Two dollars.');
      }, context: 30000),
      // Prompt plus question lands between 85% and 100% of the context.
      question: 'What is the fee? ${'x' * 23500}',
    );
    expect(outcome.failure, isNull);
    expect(outcome.answer!.text, 'Two dollars.');
    expect(calls, 1);
  });

  test('many long notes come back in bounded pages', () async {
    final pages = <Map<String, Object?>>[];
    final outcome = await ask(
      agent(
        (r) {
          final outputs = toolOutputs(r);
          if (outputs.isNotEmpty) {
            pages.add(Map<String, Object?>.from(outputs.last! as Map));
          }
          final next = outputs.isEmpty ? 0 : pages.last['next_offset'];
          if (next is int) {
            return toolCall('agp_user_notes', {
              'meeting_id': 'm1',
              'offset': next,
            }, 'p$next');
          }
          return answer('Read them all.');
        },
        notes: (meeting) async => [
          for (var i = 0; i < 10; i++)
            UserNote(
              meetingId: meeting,
              noteId: 'note-$i',
              revision: 'r1',
              text: '$i ${'y' * 7990}',
            ),
        ],
      ),
      question: 'What are all my notes?',
      maxModelCalls: 20,
    );
    expect(outcome.failure, isNull);
    final seen = [
      for (final page in pages)
        for (final note in page['notes'] as List) note['cite'],
    ];
    expect(seen.toSet(), hasLength(10));
    for (final page in pages) {
      expect(jsonEncode(page).length, lessThan(9000));
    }
  });

  test('semantic scores are fused into search when allowed', () async {
    // A corrected source: only its current revision is searchable.
    for (final (revision, content) in [
      (1, 'Courier bonus rules were drafted.'),
      (2, 'Courier bonus rules were finalized on Thursday.'),
    ]) {
      await store.ingest(
        SourceInput(
          eventId: 'sem-$revision',
          sourceId: 'sem',
          revision: revision,
          kind: SourceKind.userMessage,
          content: content,
          recordedAt: DateTime.utc(2026, 10, 20),
          ingestedAt: DateTime.utc(2026, 10, 20),
          finalized: true,
          reason: revision > 1 ? 'correction' : null,
        ),
      );
    }
    String? query;
    List<Object?>? passages;
    final outcome = await ask(
      agent(
        (r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) {
            // No word of this query occurs in the archive: any hit can only
            // come from the forwarded semantic scores.
            return toolCall('agp_search', {'query': 'qwzx vrrpt'});
          }
          passages = (outputs.last! as Map)['passages'] as List;
          return answer('Finalized.', citations: [firstCite(outputs.last)]);
        },
        semantic: (q) async {
          query = q;
          return {('sem', 1, 0): 0.99, ('sem', 2, 0): 0.4};
        },
      ),
    );
    expect(query, 'qwzx vrrpt');
    expect(outcome.encodingCalls, 1);
    expect(outcome.failure, isNull);
    // The stale revision's higher score is ignored; the current one is cited.
    expect(passages, hasLength(1));
    expect((passages!.single! as Map)['source_id'], 'sem');
    final cited = outcome.answer!.sources.single;
    expect(cited.sourceId, 'sem');
    expect(cited.revision, 2);
    expect(cited.historical, isFalse);
  });

  test('bursts of parallel searches cannot overflow the context', () async {
    for (var i = 0; i < 8; i++) {
      await store.ingest(
        SourceInput(
          eventId: 'burst$i',
          sourceId: 'burst$i',
          revision: 1,
          kind: SourceKind.userMessage,
          content: List.filled(80, 'note $i on pricing and fees.').join(' '),
          recordedAt: DateTime.utc(2026, 10, 10 + i),
          ingestedAt: DateTime.utc(2026, 10, 10 + i),
          finalized: true,
        ),
      );
    }
    var turn = 0;
    final outcome = await ask(
      agent((r) {
        if (r.tools?.isEmpty ?? true) {
          return answer('Not recorded.', status: 'not_found');
        }
        turn++;
        return ModelResponse(
          finishReason: FinishReason.stop,
          message: Message(
            role: Role.model,
            content: [
              for (var i = 0; i < 6; i++)
                ToolRequestPart(
                  toolRequest: ToolRequest(
                    name: 'agp_search',
                    ref: 't$turn-$i',
                    input: {'query': 'pricing fees $i $turn', 'limit': 15},
                  ),
                ),
            ],
          ),
        );
      }, context: 20000),
      maxModelCalls: 12,
    );
    expect(outcome.failure, isNull);
    expect(outcome.answer!.status, AnswerStatus.notFound);
    expect(outcome.peakContextCharacters, lessThanOrEqualTo(20000));
  });

  test('a provider failure keeps its own error code', () async {
    final outcome = await ask(
      agent((r) => throw const AgentFailure('provider_auth')),
    );
    expect(outcome.failure, 'provider_auth');
  });

  test('a disallowed provider locality is refused before any call', () async {
    final outcome = await agent((r) => throw StateError('not called')).answer(
      run: await AnswerRun.start(store, runId: 'x'),
      question: 'q',
      budget: RequestBudget(),
      allowedLocalities: {ModelLocality.sameMachine},
    );
    expect(outcome.failure, 'provider_policy');
    expect(outcome.modelCalls, 0);
  });

  test('a presentation is kept only when every quote is verbatim', () async {
    Future<AssistantOutcome> withRows(
      List<Map<String, Object?>> Function(List<String>) rows, {
      bool citeAll = true,
    }) => ask(
      agent((r) {
        final outputs = toolOutputs(r);
        if (outputs.isEmpty) {
          return toolCall('agp_search', {'query': 'dollars', 'limit': 5});
        }
        final cites = [
          for (final p in (outputs.last! as Map)['passages'] as List)
            p['cite'] as String,
        ];
        return text(
          jsonEncode({
            'answer': 'Two dollars, from lira.',
            'citations': citeAll ? cites : const <String>[],
            'presentation': {'kind': 'table', 'rows': rows(cites)},
          }),
        );
      }),
    );
    final kept = await withRows(
      (c) => [
        {'cite': c[0], 'quote': 'Two dollars flat'},
        {'cite': c[0], 'quote': 'lira per delivery'},
      ],
    );
    final presentation = kept.answer!.presentation!;
    expect(presentation.kind, AnswerPresentationKind.table);
    expect(presentation.rows.first.source.startUtf16, isNotNull);
    expect(
      AnswerPresentation.restore(presentation.toJson())!.rows,
      hasLength(2),
    );
    final invented = await withRows(
      (c) => [
        {'cite': c[0], 'quote': 'Three dollars flat'},
        {'cite': c[0], 'quote': 'lira per delivery'},
      ],
    );
    expect(invented.answer!.presentation, isNull);
    expect(invented.answer!.text, 'Two dollars, from lira.');
    // A row whose source the answer does not cite skipped the release check.
    final uncited = await withRows(
      (c) => [
        {'cite': c[0], 'quote': 'Two dollars flat'},
        {'cite': c[0], 'quote': 'lira per delivery'},
      ],
      citeAll: false,
    );
    expect(uncited.answer!.presentation, isNull);
  });

  test('a chart needs plain numbers taken from its quotes', () async {
    await store.ingest(
      SourceInput(
        eventId: 'tickets',
        sourceId: 'tickets',
        revision: 1,
        kind: SourceKind.userMessage,
        content:
            'Open tickets on Monday: 12. Open tickets on Friday: 1,200. Change in open tickets: -12. Open tickets change: −12. Net: −12 open tickets.',
        recordedAt: DateTime.utc(2026, 11, 20),
        ingestedAt: DateTime.utc(2026, 11, 20),
        finalized: true,
      ),
    );
    Future<AnswerPresentation?> chart(
      String a,
      String b, {
      String metric = 'open tickets',
      String firstQuote = 'Open tickets on Monday: 12',
    }) async {
      final outcome = await ask(
        agent((r) {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) {
            return toolCall('agp_search', {'query': 'open tickets'});
          }
          final cite = ((outputs.last! as Map)['passages'] as List).firstWhere(
            (p) => (p['text'] as String).contains('tickets'),
          )['cite'];
          return text(
            jsonEncode({
              'answer': 'Tickets went up.',
              'citations': [cite],
              'presentation': {
                'kind': 'chart',
                'metric': metric,
                'rows': [
                  {'cite': cite, 'quote': firstQuote, 'value': a},
                  {
                    'cite': cite,
                    'quote': 'Open tickets on Friday: 1,200',
                    'value': b,
                  },
                ],
              },
            }),
          );
        }),
      );
      return outcome.answer!.presentation;
    }

    final kept = await chart('12', '1200');
    expect(kept!.kind, AnswerPresentationKind.chart);
    // Not drawable, or not what the quote says.
    expect(await chart('12', '1,200'), isNull);
    expect(await chart('twelve', '1200'), isNull);
    expect(await chart('1200', '1200'), isNull);
    expect(await chart('12', '1200', metric: 'closed bugs'), isNull);
    for (final quote in [
      'Change in open tickets: -12',
      'Open tickets change: −12',
    ]) {
      expect(await chart('12', '1200', firstQuote: quote), isNull);
      final signed = await chart('-12', '1200', firstQuote: quote);
      expect(
        AnswerPresentation.restore(signed!.toJson())!.rows.first.value,
        '-12',
      );
    }
    expect(await chart('-12', '1200'), isNull);
    expect(await chart('12', '1200', firstQuote: '12 open tickets'), isNull);
    final oldChart = kept.toJson();
    ((oldChart['rows'] as List).first as Map)['quote'] =
        'Change in open tickets: -12';
    expect(AnswerPresentation.restore(oldChart), isNull);
    final stored = kept.toJson();
    ((stored['rows'] as List).first as Map)['value'] = 'NaN';
    expect(AnswerPresentation.restore(stored), isNull);
  });

  test('parseFinalAnswer tolerates prose, aliases and object citations', () {
    final p = parseFinalAnswer(
      'Here: {"text": "x", "evidence": ["S1", {"cite": "N2"}, 5], "status": "not_found"} done',
    )!;
    expect(p.answer, 'x');
    expect(p.status, AnswerStatus.notFound);
    expect(p.citations, ['S1', 'N2']);
    expect(parseFinalAnswer('no json'), isNull);
  });

  test(
    'singleRetrieval ignores tool-schema size and sizes passages to remaining context',
    () async {
      for (var i = 0; i < 8; i++) {
        await store.ingest(
          SourceInput(
            eventId: 'sr-tight-$i',
            sourceId: 'sr-tight-$i',
            revision: 1,
            kind: SourceKind.userMessage,
            content: List.filled(
              45,
              'delivery fee quote $i is two dollars flat.',
            ).join(' '),
            recordedAt: DateTime.utc(2026, 10, 1 + i),
            ingestedAt: DateTime.utc(2026, 10, 1 + i),
            finalized: true,
          ),
        );
      }
      var seenTools = -1;
      final model = ai.defineModel(
        name: 'sr-tight-${n++}',
        fn: (r, _) async {
          seenTools = r.tools?.length ?? 0;
          return answer(
            'Two dollars flat.',
            citations: [firstCite(hostResults(r))],
          );
        },
      );
      final outcome =
          await AssistantAgent<dynamic>(
            ai: ai,
            model: model,
            capabilities: ModelCapabilities(
              modelName: model.name,
              locality: ModelLocality.synthetic,
              toolCalling: false,
              maxContextCharacters: 6500,
            ),
            singleRetrieval: true,
          ).answer(
            run: await AnswerRun.start(store, runId: 'sr-tight'),
            question: 'What is the delivery fee?',
            budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 10),
            allowedLocalities: {ModelLocality.synthetic},
            maxContextCharacters: 6500,
          );
      expect(outcome.failure, isNull);
      expect(seenTools, 0);
      expect(outcome.answer!.text, 'Two dollars flat.');
      expect(outcome.peakContextCharacters, lessThanOrEqualTo(6500));
    },
  );

  test(
    'singleRetrieval repairs a malformed reply without retrieving again',
    () async {
      var calls = 0;
      final model = ai.defineModel(
        name: 'sr-repair-${n++}',
        fn: (r, _) async {
          calls++;
          if (calls == 1) return text('Two dollars flat (not JSON)');
          return answer('Two dollars flat.', citations: ['S1']);
        },
      );
      final outcome =
          await AssistantAgent<dynamic>(
            ai: ai,
            model: model,
            capabilities: ModelCapabilities(
              modelName: model.name,
              locality: ModelLocality.synthetic,
              toolCalling: false,
              maxContextCharacters: 40000,
            ),
            singleRetrieval: true,
          ).answer(
            run: await AnswerRun.start(store, runId: 'sr-repair'),
            question: 'What is the delivery fee?',
            budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 10),
            allowedLocalities: {ModelLocality.synthetic},
          );
      expect(outcome.failure, isNull);
      expect(calls, 2);
      expect(outcome.modelCalls, 2);
      expect(outcome.recoveredErrors, 1);
      // Meetings list + 1 host search only (no second retrieval on repair).
      expect(outcome.toolCalls, 2);
      expect(outcome.answer!.text, 'Two dollars flat.');
    },
  );
  test(
    'singleRetrieval drops a last passage that does not fit instead of overflowing',
    () async {
      await store.ingest(
        SourceInput(
          eventId: 'sr-long',
          sourceId: 'sr-long',
          revision: 1,
          kind: SourceKind.userMessage,
          content: List.filled(
            36,
            'delivery fee quote is two dollars flat.',
          ).join(' '),
          recordedAt: DateTime.utc(2026, 10, 2),
          ingestedAt: DateTime.utc(2026, 10, 2),
          finalized: true,
        ),
      );
      const limit = 5000;
      final sizes = <int>[];
      Map<String, Object?>? shown;
      final model = ai.defineModel(
        name: 'sr-fit-${n++}',
        fn: (r, _) async {
          sizes.add(
            jsonEncode(r.messages.map((m) => m.toJson()).toList()).length,
          );
          shown = hostResults(r);
          final passages = shown!['passages']! as List;
          return answer(
            'I could not find that in the records.',
            status: 'not_found',
            citations: [
              if (passages.isNotEmpty)
                (passages.first as Map)['cite'] as String,
            ],
          );
        },
      );
      final outcome =
          await AssistantAgent<dynamic>(
            ai: ai,
            model: model,
            capabilities: ModelCapabilities(
              modelName: model.name,
              locality: ModelLocality.synthetic,
              toolCalling: false,
              maxContextCharacters: limit,
            ),
            singleRetrieval: true,
          ).answer(
            run: await AnswerRun.start(store, runId: 'sr-fit'),
            question: 'What is the delivery fee quote?',
            budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 10),
            allowedLocalities: {ModelLocality.synthetic},
            maxContextCharacters: limit,
          );
      expect(sizes, isNotEmpty, reason: '${outcome.failure}');
      for (final s in sizes) {
        expect(s, lessThanOrEqualTo(limit));
      }
      expect(outcome.peakContextCharacters, lessThanOrEqualTo(limit));
      expect(shown!['passages'], isEmpty);
      expect(shown!['truncated'], contains('No passage fit'));
    },
  );

  test(
    'singleRetrieval measures JSON-heavy passages as sent, not as raw results',
    () async {
      // Quotes and backslashes double again when the result is escaped into
      // the message text.
      await store.ingest(
        SourceInput(
          eventId: 'sr-json',
          sourceId: 'sr-json',
          revision: 1,
          kind: SourceKind.userMessage,
          content: List.filled(40, r'delivery fee "\"\"\"\"\"" ').join(),
          recordedAt: DateTime.utc(2026, 10, 3),
          ingestedAt: DateTime.utc(2026, 10, 3),
          finalized: true,
        ),
      );
      for (var limit = 4500; limit <= 9000; limit += 250) {
        final sizes = <int>[];
        final model = ai.defineModel(
          name: 'sr-json-${n++}',
          fn: (r, _) async {
            sizes.add(
              jsonEncode(r.messages.map((m) => m.toJson()).toList()).length,
            );
            final passages = hostResults(r)['passages']! as List;
            return answer(
              'Two dollars.',
              status: passages.isEmpty ? 'not_found' : 'answered',
              citations: [
                if (passages.isNotEmpty)
                  (passages.first as Map)['cite'] as String,
              ],
            );
          },
        );
        final outcome =
            await AssistantAgent<dynamic>(
              ai: ai,
              model: model,
              capabilities: ModelCapabilities(
                modelName: model.name,
                locality: ModelLocality.synthetic,
                toolCalling: false,
                maxContextCharacters: limit,
              ),
              singleRetrieval: true,
            ).answer(
              run: await AnswerRun.start(store, runId: 'sr-json-$limit'),
              question: 'What is the delivery fee?',
              budget: RequestBudget(maxModelCalls: 4, maxToolCalls: 10),
              allowedLocalities: {ModelLocality.synthetic},
              maxContextCharacters: limit,
            );
        expect(outcome.failure, isNull, reason: 'limit $limit');
        for (final s in sizes) {
          expect(s, lessThanOrEqualTo(limit), reason: 'limit $limit');
        }
      }
    },
  );

  test(
    'checked sources drop a presentation quoting evidence that is no longer current',
    () {
      SourceRef ref(String id) =>
          SourceRef(sourceId: id, revision: 1, startUtf16: 0, endUtf16: 10);
      final answer = AssistantAnswer(
        'Two dollars.',
        sources: [ref('readable'), ref('unreadable')],
        presentation: AnswerPresentation(AnswerPresentationKind.table, null, [
          AnswerPresentationRow(ref('readable'), 'two dollars', null, null),
          AnswerPresentationRow(ref('unreadable'), 'secret quote', null, null),
        ]),
      );
      final mixed = answer.withCheckedSources(
        ReleaseReport(
          current: [ref('readable')],
          superseded: const [],
          withdrawn: const [],
          unavailable: [ref('unreadable')],
        ),
      );
      expect(mixed.sources.map((s) => s.sourceId), ['readable']);
      expect(mixed.presentation, isNull);

      final allCurrent = answer.withCheckedSources(
        ReleaseReport(
          current: [ref('readable'), ref('unreadable')],
          superseded: const [],
          withdrawn: const [],
        ),
      );
      expect(allCurrent.presentation?.rows, hasLength(2));
    },
  );
}

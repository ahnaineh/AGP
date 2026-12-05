import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_mcp.dart';
import 'package:agp/export/desktop_export.dart';
import 'package:agp/export/desktop_report.dart';
import 'package:agp/export/export_content.dart';
import 'package:agp/export/export_document.dart';
import 'package:agp/export/export_docx.dart';
import 'package:agp/export/export_markdown.dart';
import 'package:agp/export/export_pdf.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:xml/xml.dart';

import 'desktop_integration_test.dart' show call, message, offlineProvider;

class _LongMcpReply implements McpConnection {
  @override
  Future<List<McpToolInfo>> listTools() async => const [
    McpToolInfo(name: 'read_detail', readOnly: true),
  ];

  @override
  Future<String> callTool(String name, Map<String, dynamic> arguments) async =>
      'Detail ' * 5000;

  @override
  Future<void> close() async {}
}

http.Response _response(
  Map<String, Object?> item, {
  List<Map<String, Object?>> more = const [],
}) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'model': 'explicit-model-id',
      'status': 'completed',
      'usage': {'input_tokens': 3000, 'output_tokens': 140},
      'output': [item, ...more],
    }),
  ),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

final _meeting = Meeting(
  id: 'pilot',
  title: 'Design pilot',
  startedAt: DateTime(2026, 12, 3, 13, 30),
  timezone: 'Asia/Beirut',
);

const _arabic = 'اتفقنا على إطلاق Pilot 2 يوم الثلاثاء.';
const _englishFirst = 'Pilot 2 يبدأ يوم الثلاثاء at 10:30.';
const _quote = 'Launch on Tuesday.';
const _untrusted = '''
![hidden](https://example.test/tracker.png)
<img src="https://example.test/tracker.png">
![reference][pixel]
[pixel]: https://example.test/tracker.png
<iframe src="https://example.test/tracker.html"></iframe>
''';

SourceInput _source({int revision = 1, String content = '$_quote $_arabic'}) =>
    SourceInput(
      eventId: 'turn-$revision',
      sourceId: 'transcript-turn',
      revision: revision,
      kind: SourceKind.transcript,
      content: content,
      recordedAt: _meeting.startedAt,
      ingestedAt: _meeting.startedAt,
      finalized: true,
      meetingId: _meeting.id,
      speakerLabel: 'ليلى',
      speakerPersonId: 'leila',
      attribution: 'user_confirmed',
      startMs: 1500,
      endMs: 6400,
      reason: revision == 1 ? null : 'Correct the meeting day.',
    );

SavedTurn _turn(
  SourceRef ref, {
  String text = 'Launch on **Tuesday**. [1]\n\n$_englishFirst',
}) => SavedTurn('run', 'When does the pilot start?')
  ..status = RunStatus.succeeded
  ..encodedAnswer = jsonEncode({
    'version': 2,
    'text': text,
    'citationOrder': ['S1'],
    'provider': 'offline',
    'model': 'fixture',
    'modelCalls': 1,
    'toolCalls': 1,
    'sourceSequence': 1,
    'evidence': [ref.toJson()],
  });

Future<String?> _extractPdfText(Uint8List pdf, {String? subsetFont}) async {
  // Poppler is optional on developer machines and Windows CI.
  const tool = '/usr/bin/pdftotext';
  if (!Platform.isLinux || !File(tool).existsSync()) return null;
  final temp = await Directory.systemTemp.createTemp('agp-export-pdf-');
  addTearDown(() => temp.delete(recursive: true));
  final file = await File(p.join(temp.path, 'report.pdf')).writeAsBytes(pdf);
  const fonts = '/usr/bin/pdffonts';
  if (subsetFont != null && File(fonts).existsSync()) {
    final listed = await Process.run(fonts, [file.path]);
    expect(listed.exitCode, 0, reason: '${listed.stderr}');
    expect(
      listed.stdout,
      matches(RegExp('${RegExp.escape(subsetFont)}.* yes +yes +yes ')),
    );
  }
  final result = await Process.run(tool, ['-layout', file.path, '-']);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return result.stdout as String;
}

ExportMeeting _fixture() {
  final accountId = SynthesisWorker.accountId(_meeting.id);
  return (
    meeting: _meeting,
    account: PageSnapshot(
      pageId: accountId,
      revision: 1,
      health: EvidenceHealth.supported,
      commitSequence: 1,
      page: PageDraft(
        id: accountId,
        title: _meeting.title,
        blocks: [
          MemoryBlock(
            id: 'summary',
            heading: 'Summary',
            body:
                '$_arabic\n\n| Owner | Task |\n| --- | --- |\n| Layla | Send invitations |',
            evidence: [],
            inference: true,
          ),
        ],
        reason: 'fixture',
      ),
    ),
    headsUp: [
      for (final (i, kind) in [
        HeadsUpKind.agreed,
        HeadsUpKind.action,
        HeadsUpKind.conflict,
      ].indexed)
        (
          id: 'heads-up-$i',
          meetingId: _meeting.id,
          editedTitle: null,
          dismissed: false,
          history: [
            (
              kind: kind,
              title: 'Review item ${i + 1}',
              evidence: [],
              action: null,
            ),
          ],
        ),
    ],
  );
}

void main() {
  test(
    'renamed speaker appears in transcript and saved answer exports',
    () async {
      final dir = await Directory.systemTemp.createTemp('agp-speaker-export-');
      addTearDown(() => dir.delete(recursive: true));
      final c = await DesktopController.open(dir);
      addTearDown(c.close);
      final original = _source();
      await c.memory.ingestMeetingSource(_meeting, original);
      final ref = SourceRef(
        sourceId: original.sourceId,
        revision: original.revision,
        startUtf16: 0,
        endUtf16: _quote.length,
      );
      final saved = _turn(ref);
      final before = saved.encodedAnswer;
      await c.renameSpeaker(
        _meeting.id,
        importedTranscriptTrack,
        original.speakerLabel!,
        'Sara',
      );
      final transcript = await loadTranscript(c, _meeting);
      final answer = await loadChatReport(c, [saved]);
      expect(renderTranscriptText(transcript), contains('Sara (ليلى)'));
      final footnote = answer.blocks.whereType<ExportFootnote>().single;
      expect(footnote.attribution, contains('Sara (ليلى)'));
      expect(footnote.quote, _quote);
      expect(saved.encodedAnswer, before);
      final font = ByteData.sublistView(
        File('assets/fonts/DejaVuSans.ttf').readAsBytesSync(),
      );
      for (final document in [transcript, answer]) {
        expect(renderMarkdown(document), contains('Sara'));
        final zip = ZipDecoder().decodeBytes(renderDocx(document, font));
        expect(
          utf8.decode(zip.findFile('word/document.xml')!.content),
          contains('Sara'),
        );
        if (await _extractPdfText(await renderPdf(document, font))
            case final text?) {
          expect(text, contains('Sara'));
        }
      }
    },
  );

  test('an answer citing a web page exports its title and link', () async {
    final directory = await Directory.systemTemp.createTemp('agp-web-export-');
    addTearDown(() => directory.delete(recursive: true));
    final controller = await DesktopController.open(directory);
    addTearDown(controller.close);
    const text = 'The ECB deposit rate is 2.00% [1].';
    final start = text.indexOf('[1]');
    const url = 'https://www.ecb.europa.eu/rates/key';
    final turn = SavedTurn('web-export', 'What is the ECB rate?')
      ..status = RunStatus.succeeded
      ..encodedAnswer = jsonEncode({
        'version': 2,
        'text': text,
        'provider': 'fixture',
        'model': 'fixture',
        'modelCalls': 2,
        'toolCalls': 1,
        'sourceSequence': 0,
        'evidence': <Object>[],
        'citationOrder': ['W1'],
        'citationSpans': [
          {
            'start': start,
            'end': start + 3,
            'numbers': [1],
          },
        ],
        'webEvidence': [
          WebSource(
            url: Uri.parse(url),
            title: 'Key ECB interest rates',
          ).toJson(),
        ],
      });
    final report = await loadChatReport(controller, [turn]);
    final font = ByteData.sublistView(
      File('assets/fonts/DejaVuSans.ttf').readAsBytesSync(),
    );
    final markdown = renderMarkdown(report);
    expect(markdown, contains('Key ECB interest rates'));
    expect(markdown, contains('ecb.europa.eu/rates/key'));
    expect(markdown, contains('not meeting evidence'));
    final archive = ZipDecoder().decodeBytes(renderDocx(report, font));
    final word = XmlDocument.parse(
      utf8.decode(archive.findFile('word/document.xml')!.content),
    ).innerText;
    expect(word, contains('Key ECB interest rates'));
    expect(word, contains(url));
    if (await _extractPdfText(await renderPdf(report, font)) case final pdf?) {
      expect(pdf, contains('Key ECB interest rates'));
      expect(pdf.replaceAll(RegExp(r'\s'), ''), contains(url));
    }
  });

  test('long notes export only the passage delivered to the model', () async {
    final directory = await Directory.systemTemp.createTemp('agp-long-note-');
    addTearDown(() => directory.delete(recursive: true));
    final controller = await DesktopController.open(directory);
    addTearDown(controller.close);
    await controller.memory.ingestMeetingSource(_meeting, _source());
    await controller.refresh();
    controller.configure(offlineProvider());
    const appendix = 'PRIVATE APPENDIX FOR LAYLA ONLY';
    final body =
        ('Public budget notes. ' * 380).substring(0, 7402 - appendix.length) +
        appendix;
    controller.notes.addUser(_meeting.id, 'long-note', body);
    var step = 0;
    await controller.ask(
      'What does my note say?',
      client: MockClient((request) async {
        if (step++ == 0) {
          return _response(
            call('agp_user_notes', {'meeting_id': _meeting.id}, 'notes'),
          );
        }
        expect(request.body, contains('Public budget notes.'));
        expect(request.body, isNot(contains(appendix)));
        return _response(
          message(
            '{"answer":"The note discusses the budget [N1].","status":"answered","citations":["N1"]}',
          ),
        );
      }),
    );
    expect(controller.turns.single.status, RunStatus.succeeded);
    final report = await loadChatReport(
      controller,
      controller.turns,
      answerOnly: true,
    );
    final quote = report.blocks.whereType<ExportFootnote>().single.quote!;
    expect(quote, startsWith('Public budget notes.'));
    expect(quote, isNot(contains(appendix)));
    expect(quote, endsWith('…'));
    expect(quote.length, lessThanOrEqualTo(501));
    expect(body[quote.length - 1], ' ');
    expect(renderMarkdown(report).contains(appendix), isFalse);
    final font = ByteData.sublistView(
      File('assets/fonts/DejaVuSans.ttf').readAsBytesSync(),
    );
    final word = ZipDecoder().decodeBytes(renderDocx(report, font));
    final wordText = utf8.decode(word.findFile('word/document.xml')!.content);
    expect(wordText.contains(appendix), isFalse);
    if (await _extractPdfText(await renderPdf(report, font)) case final text?) {
      expect(text.contains(appendix), isFalse);
    }
  });

  for (final author in ['user', 'assistant']) {
    test(
      'a compacted $author note exports its delivered prefix after reopening',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'agp-compact-note-',
        );
        addTearDown(() => directory.delete(recursive: true));
        Future<DesktopController> open() => DesktopController.open(
          directory,
          mcpConnector: (_, _, _) async => _LongMcpReply(),
        );
        var controller = await open();
        addTearDown(() => controller.close());
        await controller.memory.ingestMeetingSource(_meeting, _source());
        await controller.refresh();
        controller.configure(offlineProvider());
        await controller.mcp.addFromJson(
          '{"mcpServers":{"fixture":{"command":"fixture"}}}',
        );
        await controller.mcp.reconnect('fixture');
        final prefix = 'Budget notes ' * 23 + '.';
        final body =
            '${prefix}The rest of these notes follows below. ${'detail ' * 16}';
        if (author == 'user') {
          controller.notes.addUser(_meeting.id, 'snippet', body);
        } else {
          controller.notes.applyCorrection(
            runId: 'earlier-chat',
            meetingId: _meeting.id,
            text: body,
          );
        }
        final saved = controller.notes.list(_meeting.id).single;
        expect(saved.author, author);
        Map<String, dynamic>? delivered;
        var step = 0;
        await controller.ask(
          'What does my note say?',
          client: MockClient((request) async {
            if (step++ == 0) {
              final page = call('agp_user_notes', {
                'meeting_id': _meeting.id,
              }, 'note');
              return _response(
                page,
                more: [
                  for (var i = 0; i < 4; i++)
                    call('mcp__fixture__read_detail', {}, 'detail-$i'),
                ],
              );
            }
            final input = (jsonDecode(request.body) as Map)['input'] as List;
            final reply = input.singleWhere(
              (item) =>
                  item['type'] == 'function_call_output' &&
                  item['call_id'] == 'note',
            );
            final output = jsonDecode(reply['output'] as String) as Map;
            delivered = (output['notes'] as List)
                .cast<Map<String, dynamic>>()
                .single;
            return _response(
              message(
                '{"answer":"The note discusses the budget [N1].","citations":["N1"]}',
              ),
            );
          }),
        );
        expect(controller.turns.single.status, RunStatus.succeeded);
        expect(delivered, containsPair('text', '$prefix…'));

        await controller.close();
        controller = await open();
        final cite = controller.turns.single.noteCitations.single;
        expect((cite.noteId, cite.revision), (saved.id, saved.revision));
        expect(cite.author, saved.author);
        expect(cite.endUtf16, 300);
        final report = await loadChatReport(
          controller,
          controller.turns,
          answerOnly: true,
        );
        final footnote = report.blocks.whereType<ExportFootnote>().single;
        expect(footnote.quote, prefix);
        expect(
          footnote.attribution,
          endsWith(author == 'assistant' ? 'Duo note' : 'User note'),
        );
        controller.notes.edit(_meeting.id, saved.id, 'A newer note revision.');
        final edited = await loadChatReport(controller, controller.turns);
        expect(edited.blocks.whereType<ExportFootnote>().single.quote, isNull);
      },
    );
  }

  test(
    'legacy Duo note citations export the stored revision’s author',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'agp-legacy-note-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final setup = await DesktopController.open(directory);
      await setup.memory.ingestMeetingSource(_meeting, _source());
      const excerpt = 'Duo saved the decision.';
      setup.notes.applyCorrection(
        runId: 'earlier-chat',
        meetingId: _meeting.id,
        text: '$excerpt Additional details.',
      );
      final saved = setup.notes.list(_meeting.id).single;
      expect(saved.author, 'assistant');
      final legacy = NoteCitation(
        meetingId: saved.meetingId,
        noteId: saved.id,
        revision: saved.revision,
        author: 'user',
        endUtf16: excerpt.length,
      );
      await setup.close();

      final store = ChatStore.open(File(p.join(directory.path, 'chat.sqlite')));
      final writer = await store.acquireWriter('seed');
      await store.submit(
        writer,
        branchId: DesktopController.branch,
        expectedVersion: 1,
        submissionId: 'submit',
        runId: 'saved',
        text: 'What did Duo save?',
      );
      await store.startRun(writer, 'saved');
      await store.completeText(writer, 'saved', [
        jsonEncode({
          'version': 2,
          'text': 'The decision [1].',
          'citationOrder': ['N1'],
          'provider': 'offline',
          'model': 'fixture',
          'modelCalls': 2,
          'toolCalls': 1,
          'sourceSequence': 1,
          'evidence': const <Object?>[],
          'noteEvidence': [legacy.toJson()],
        }),
      ], isCancelled: () => false);
      await store.close();

      final reopened = await DesktopController.open(directory);
      addTearDown(reopened.close);
      expect(reopened.turns.single.noteCitations.single.author, 'user');
      final report = await loadChatReport(reopened, reopened.turns);
      final footnote = report.blocks.whereType<ExportFootnote>().single;
      expect(footnote.attribution, endsWith(' · Duo note'));
      expect(footnote.quote, excerpt);

      reopened.notes.edit(_meeting.id, saved.id, 'A newer revision.');
      final edited = await loadChatReport(reopened, reopened.turns);
      final unavailable = edited.blocks.whereType<ExportFootnote>().single;
      expect(unavailable.attribution, 'Cited note unavailable.');
      expect(unavailable.quote, isNull);
    },
  );

  test('exports keep retained notes and label retention tombstones', () async {
    final directory = await Directory.systemTemp.createTemp(
      'agp-retained-export-',
    );
    addTearDown(() => directory.delete(recursive: true));
    var controller = await DesktopController.open(directory);
    addTearDown(() => controller.close());
    final source = _source();
    await controller.memory.ingestMeetingSource(_meeting, source);
    await controller.close();
    // Feed the same persisted deletion reason as the retention workflow in
    // PR #94. The export branch has no retention writer.
    final archive = sqlite3.open(p.join(directory.path, 'memory.sqlite'));
    try {
      archive.execute('''
        CREATE TABLE meeting_deletion_reasons (
          id TEXT PRIMARY KEY REFERENCES meeting_records(id),
          reason TEXT NOT NULL
        )
      ''');
      archive.execute('INSERT INTO meeting_deletion_reasons VALUES (?, ?)', [
        _meeting.id,
        'retention',
      ]);
    } finally {
      archive.close();
    }
    controller = await DesktopController.open(directory);
    final memory = controller.memory;
    const passage = 'The retained note.';
    controller.notes.addUser(
      _meeting.id,
      'retained',
      '$passage Private appendix.',
    );
    final current = controller.notes.readNote((
      meetingId: _meeting.id,
      noteId: 'retained',
    ))!;
    final note = NoteCitation(
      meetingId: current.meetingId,
      noteId: current.id,
      revision: current.revision,
      endUtf16: passage.length,
    );
    final ref = SourceRef(
      sourceId: source.sourceId,
      revision: source.revision,
      startUtf16: 0,
      endUtf16: _quote.length,
    );
    final turn = _turn(ref);
    turn.encodedAnswer = jsonEncode({
      ...turn.answer!,
      'citationOrder': ['N1', 'S1'],
      'noteEvidence': [note.toJson()],
    });
    await memory.deleteMeeting(_meeting.id);
    await controller.refresh();
    expect(
      controller.notes.readNote((meetingId: _meeting.id, noteId: 'retained')),
      isNotNull,
    );

    final generated = StoredReport.fromJson({
      'createdAt': _meeting.startedAt.toIso8601String(),
      'document': {
        'title': 'Retained notes',
        'sections': [
          {
            'heading': 'Findings',
            'blocks': [
              {'type': 'paragraph', 'text': 'A finding.'},
            ],
          },
        ],
      },
      'evidence': [
        {'note': note.toJson()},
        {'source': ref.toJson()},
      ],
    });
    final reports = [
      await loadChatReport(controller, [turn]),
      await loadGeneratedReport(controller, generated),
    ];
    for (final report in reports) {
      expect(
        report.blocks.whereType<ExportFootnote>().map(
          (footnote) => (footnote.attribution, footnote.quote),
        ),
        [
          ('Meeting note · User note', passage),
          ('This source was deleted by retention.', null),
        ],
      );
    }
  });

  Future<ExportDocument> citedAnswer({
    required String answer,
    required List<String> citations,
    bool correctFirst = false,
    Map<String, Object> modelMetadata = const {},
    void Function(SavedTurn)? verifyTurn,
  }) async {
    final directory = await Directory.systemTemp.createTemp('agp-cite-export-');
    addTearDown(() => directory.delete(recursive: true));
    final controller = await DesktopController.open(directory);
    addTearDown(controller.close);
    final budget = SourceInput(
      eventId: 'budget-event',
      sourceId: 'budget-source',
      revision: 1,
      kind: SourceKind.transcript,
      content: 'The budget was approved.',
      recordedAt: _meeting.startedAt,
      ingestedAt: _meeting.startedAt,
      finalized: true,
      meetingId: _meeting.id,
    );
    await controller.memory.ingestMeetingSource(_meeting, _source());
    await controller.memory.ingestMeetingSource(_meeting, budget);
    await controller.refresh();
    controller.configure(offlineProvider());
    var step = 0;
    await controller.ask(
      'What did the meeting say?',
      client: MockClient((request) async {
        switch (step++) {
          case 0:
            return _response(
              call('agp_read_source', {
                'source_id': _source().sourceId,
              }, 'first'),
            );
          case 1:
            return _response(
              call('agp_read_source', {'source_id': budget.sourceId}, 'second'),
            );
          default:
            if (correctFirst) {
              await controller.memory.ingestMeetingSource(
                _meeting,
                _source(revision: 2, content: 'The pilot starts on Friday.'),
              );
            }
            return _response(
              message(
                jsonEncode({
                  'answer': answer,
                  'status': 'answered',
                  'citations': citations,
                  ...modelMetadata,
                }),
              ),
            );
        }
      }),
    );
    expect(
      controller.turns.single.status,
      RunStatus.succeeded,
      reason: controller.turns.single.reason,
    );
    verifyTurn?.call(controller.turns.single);
    final report = await loadChatReport(
      controller,
      controller.turns,
      answerOnly: true,
    );
    if (verifyTurn == null) {
      expect(
        report.blocks.whereType<ExportParagraph>().first.text,
        controller.turns.single.meetingNoteText,
      );
    }
    return report;
  }

  const literalAnswer =
      'Use `items[0]` and `` [S1] and `tick` ``.\n\n'
      '````dart\nconst first = values[0];\n```\nconst tag = "[S1]";\n````\n\n'
      '~~~mermaid\ngraph TD\nA[1] --> B[2]\n~~~\n\n'
      '```svg\n<svg><text>[1]</text></svg>\n```\n\n';
  const verifiedProse = 'Budget [S2], then the pilot [S1], unchecked [92].';

  test(
    'Markdown answer export preserves code indentation and safe fences',
    () async {
      const body =
          'if ready:\n'
          '    run()\n'
          '    # ``` and ![hidden](https://example.test/pixel)\n'
          '\treturn  \n';
      const answer = 'Example:\n\n````python\n$body````\n\nDone.';
      final report = await citedAnswer(
        answer: answer,
        citations: [],
        verifyTurn: (turn) => expect(turn.meetingNoteText, answer),
      );
      final markdown = renderMarkdown(report);
      expect(markdown, contains('````\n$body````'));
      final parsed = md.Document().parse(markdown).whereType<md.Element>();
      expect(parsed.singleWhere((node) => node.tag == 'pre').textContent, body);
      expect(parsed.any((node) => node.tag == 'img'), isFalse);
    },
  );

  test(
    'new answers rewrite prose citations and preserve code and visual source',
    () async {
      final report = await citedAnswer(
        answer: '$literalAnswer$verifiedProse',
        citations: ['S1', 'S2'],
        verifyTurn: (turn) {
          expect(
            turn.answer!['text'],
            '${literalAnswer}Budget [1], then the pilot [2], unchecked.',
          );
          expect(turn.meetingNoteText, turn.answer!['text']);
        },
      );
      expect(
        report.blocks.whereType<ExportFootnote>().first.quote,
        'The budget was approved.',
      );
      final rendered = renderMarkdown(report);
      expect(rendered, contains('values[0]'));
      expect(rendered, contains('A[1]'));
    },
  );

  test(
    'saved answers preserve literal source with and without an occurrence map',
    () {
      final turn = _turn(SourceRef(sourceId: 'pilot-source', revision: 1));
      final text = '${literalAnswer}Budget [1], then the pilot [2].';
      final budget = text.indexOf(' [1]', literalAnswer.length);
      final pilot = text.indexOf(' [2]', literalAnswer.length);
      turn.encodedAnswer = jsonEncode({
        ...turn.answer!,
        'text': text,
        'evidence': [
          SourceRef(sourceId: 'budget-source', revision: 1).toJson(),
          SourceRef(sourceId: 'pilot-source', revision: 1).toJson(),
        ],
        'citationOrder': ['S2', 'S1'],
        'citationSpans': [
          {
            'start': budget,
            'end': budget + 4,
            'numbers': [1],
          },
          {
            'start': pilot,
            'end': pilot + 4,
            'numbers': [2],
          },
        ],
      });
      expect(turn.meetingNoteText, text);
      expect(turn.citationView.markdown, startsWith(literalAnswer));
      expect(
        turn.citationView.markdown,
        contains('\uE000${turn.citationView.token}:1\uE001'),
      );
      turn.encodedAnswer = jsonEncode(
        {...turn.answer!}
          ..remove('citationOrder')
          ..remove('citationSpans'),
      );
      expect(turn.meetingNoteText, text);
      expect(turn.citationView.markdown, text);
    },
  );

  test('Markdown references never issue an answer citation', () async {
    const reference =
        'The supplier cancelled [1][S2]. Budget is flat [S1].\n\n'
        '[S2]: https://example.org/notice';
    final report = await citedAnswer(
      answer: reference,
      citations: ['S1', 'S2'],
      verifyTurn: (turn) {
        expect(turn.answer!['citationSpans'], hasLength(1));
        expect(
          turn.meetingNoteText,
          startsWith('The supplier cancelled [1][S2].'),
        );
      },
    );
    expect(
      report.blocks.whereType<ExportParagraph>().first.text,
      'The supplier cancelled. Budget is flat [1].',
    );
  });

  test('entity-encoded unchecked markers disappear from all answer exports', () async {
    const claim = 'The supplier cancelled.';
    final report = await citedAnswer(
      answer:
          'The supplier cancelled &#91;1&#93;. Budget is flat &#x5b;S2&#x5d;.',
      citations: ['S2'],
      verifyTurn: (turn) {
        expect(turn.meetingNoteText, '$claim Budget is flat [1].');
        expect(turn.answer!['citationSpans'], hasLength(1));
      },
    );
    final font = ByteData.sublistView(
      File('assets/fonts/DejaVuSans.ttf').readAsBytesSync(),
    );
    expect(renderMarkdown(report), contains(claim));
    final archive = ZipDecoder().decodeBytes(renderDocx(report, font));
    final word = XmlDocument.parse(
      utf8.decode(archive.findFile('word/document.xml')!.content),
    );
    expect(word.innerText, contains(claim));
    if (await _extractPdfText(await renderPdf(report, font)) case final text?) {
      expect(text, contains(claim));
    }
  });

  test('adjacent unchecked markers never expose a verified ordinal', () async {
    await citedAnswer(
      answer: 'The supplier cancelled [1][2]. Budget is flat [S2].',
      citations: ['S2'],
      verifyTurn: (turn) {
        expect(
          turn.answer!['text'],
          'The supplier cancelled. Budget is flat [1].',
        );
        expect(turn.meetingNoteText, turn.answer!['text']);
      },
    );
  });

  test('an uncited new answer persists an empty occurrence map', () async {
    await citedAnswer(
      answer: 'Budget flat. Unchecked [1][2].',
      citations: [],
      modelMetadata: {
        'citationOrder': ['S2'],
        'citationSpans': [
          {
            'start': 20,
            'end': 23,
            'numbers': [1],
          },
        ],
      },
      verifyTurn: (turn) {
        expect(turn.answer!['citationOrder'], isEmpty);
        expect(turn.answer!['citationSpans'], isEmpty);
        expect(turn.citationView.sources, isEmpty);
        expect(turn.meetingNoteText, 'Budget flat. Unchecked.');
      },
    );
  });

  test(
    'grouped numeric claims cannot borrow unrelated verified sources',
    () async {
      final report = await citedAnswer(
        answer: 'The supplier cancelled [1, 2]. No proof [ 1 — 3 ]. Budget and launch [ S2, 1, S99, S1 ]. Launch range [S1-S2].',
        citations: ['S1', 'S2'],
      );
      expect(
        report.blocks.whereType<ExportParagraph>().first.text,
        'The supplier cancelled. No proof. Budget and launch [1, 2]. Launch range [2, 1].',
      );
      expect(
        report.blocks.whereType<ExportFootnote>().first.quote,
        'The budget was approved.',
      );
      expect(renderMarkdown(report), isNot(contains(r'cancelled \[1, 2\]')));
    },
  );

  test(
    'a quoted fence delimiter preserves code in new and saved answers',
    () async {
      const example = '```markdown\n> ```\nconst first = values[0];\n```\n\n';
      await citedAnswer(
        answer: '${example}Budget [S2].',
        citations: ['S2'],
        verifyTurn: (turn) {
          expect(turn.answer!['text'], '${example}Budget [1].');
          expect(turn.meetingNoteText, '${example}Budget [1].');
        },
      );
      final saved = _turn(SourceRef(sourceId: 'legacy', revision: 1));
      saved.encodedAnswer = jsonEncode(
        {...saved.answer!, 'text': '${example}Previous [1].'}
          ..remove('citationOrder'),
      );
      expect(saved.meetingNoteText, '${example}Previous [1].');
    },
  );

  test(
    'legacy numeric citations keep both stored links after reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'agp-legacy-links-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = ChatStore.open(File(p.join(directory.path, 'chat.sqlite')));
      final writer = await store.acquireWriter('seed');
      await store.createConversation(
        writer,
        conversationId: 'legacy',
        branchId: DesktopController.branch,
        title: 'Legacy',
      );
      await store.submit(
        writer,
        branchId: DesktopController.branch,
        expectedVersion: 1,
        submissionId: 'submit',
        runId: 'saved',
        text: 'What happened?',
      );
      await store.startRun(writer, 'saved');
      final turn = _turn(SourceRef(sourceId: 'legacy-first', revision: 1));
      await store.completeText(writer, 'saved', [
        jsonEncode(
          {
            ...turn.answer!,
            'text': 'First confirmed [1], then second [2].',
            'evidence': [
              SourceRef(sourceId: 'legacy-first', revision: 1).toJson(),
              SourceRef(sourceId: 'legacy-second', revision: 3).toJson(),
            ],
          }..remove('citationOrder'),
        ),
      ], isCancelled: () => false);
      await store.close();
      final reopened = await DesktopController.open(directory);
      addTearDown(reopened.close);
      final saved = reopened.turns.single;
      expect(saved.meetingNoteText, 'First confirmed [1], then second [2].');
      expect(
        saved.citationView.sources.whereType<SourceRef>().map(
          (ref) => ref.sourceId,
        ),
        ['legacy-first', 'legacy-second'],
      );
    },
  );

  test('an unchecked claim cannot inherit the budget citation', () async {
    final report = await citedAnswer(
      answer: 'The launch was cancelled [1]. The budget was approved [S2].',
      citations: ['S2'],
    );
    expect(
      report.blocks.whereType<ExportParagraph>().first.text,
      'The launch was cancelled. The budget was approved [1].',
    );
    expect(
      report.blocks.whereType<ExportFootnote>().single.quote,
      'The budget was approved.',
    );
  });

  test(
    'corrected and current sources follow first marker appearance',
    () async {
      final report = await citedAnswer(
        answer: 'Tuesday [S1]. The budget was approved [S2].',
        citations: ['S2', 'S1'],
        correctFirst: true,
      );
      expect(
        report.blocks.whereType<ExportParagraph>().first.text,
        'Tuesday [1]. The budget was approved [2].',
      );
      final sources = report.blocks.whereType<ExportFootnote>().toList();
      expect(sources.first.attribution, contains('Historical revision 1'));
      expect(sources.last.quote, 'The budget was approved.');
    },
  );

  test(
    'a verified S2 becomes the single footnote and stray handles disappear',
    () async {
      final report = await citedAnswer(
        answer: 'Budget approved [S2]. Unchecked [S77].',
        citations: ['S2'],
      );
      expect(
        report.blocks.whereType<ExportParagraph>().first.text,
        'Budget approved [1]. Unchecked.',
      );
      expect(report.blocks.whereType<ExportFootnote>().single.label, '[1]');
    },
  );

  test(
    'answer exports include verified personal memory in citation order',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'agp-personal-export-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final controller = await DesktopController.open(directory);
      addTearDown(controller.close);
      controller.configure(offlineProvider());
      controller.setPersonalMemoryEnabled(true);
      final entry = controller.personalMemory.save(
        statement: 'I travel by tram.',
      );
      var step = 0;
      await controller.ask(
        'How do I travel?',
        client: MockClient(
          (_) async => step++ == 0
              ? _response(
                  call('agp_personal_search', {'query': 'travel'}, 'personal'),
                )
              : _response(
                  message(
                    '{"answer":"By tram [P1].","status":"answered","citations":["P1"]}',
                  ),
                ),
        ),
      );
      final report = await loadChatReport(
        controller,
        controller.turns,
        answerOnly: true,
      );
      expect(
        report.blocks.whereType<ExportParagraph>().first.text,
        'By tram [1].',
      );
      expect(
        report.blocks.whereType<ExportFootnote>().single.quote,
        'I travel by tram.',
      );
      controller.personalMemory.edit(entry.id, statement: 'I travel by ferry.');
      final edited = await loadChatReport(
        controller,
        controller.turns,
        answerOnly: true,
      );
      expect(edited.blocks.whereType<ExportFootnote>().single.quote, isNull);
    },
  );

  for (final showFullFirst in [false, true]) {
    test(
      showFullFirst
          ? 'a compacted personal-memory citation keeps the earlier full delivery'
          : 'a compacted personal-memory citation exports only the delivered prefix',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'agp-personal-export-',
        );
        addTearDown(() => directory.delete(recursive: true));
        Future<DesktopController> open() => DesktopController.open(
          directory,
          mcpConnector: (_, _, _) async => _LongMcpReply(),
        );
        var controller = await open();
        addTearDown(() => controller.close());
        controller.configure(offlineProvider());
        controller.setPersonalMemoryEnabled(true);
        await controller.mcp.addFromJson(
          '{"mcpServers":{"fixture":{"command":"fixture"}}}',
        );
        await controller.mcp.reconnect('fixture');
        final prefix = 'I travel by tram. 🚋 ${'Latest stop details. ' * 21}'
            .substring(0, 300);
        const suffix = 'Use the north entrance.';
        final entry = controller.personalMemory.save(
          statement: '$prefix${'Route details. ' * 8}$suffix',
        );
        Map<String, Object?> search(String id) =>
            call('agp_personal_search', {'query': 'travel'}, id);
        String? statementIn(http.Request request, String callId) {
          final input = (jsonDecode(request.body) as Map)['input'] as List;
          final reply = input.singleWhere(
            (item) =>
                item['type'] == 'function_call_output' &&
                item['call_id'] == callId,
          );
          final output = jsonDecode(reply['output'] as String) as Map;
          return (output['entries'] as List).first['statement'] as String?;
        }

        final firstBatch = showFullFirst ? 1 : 0;
        String? longDelivery, shortDelivery;
        var step = 0;
        await controller.ask(
          'Create a downloadable report about how I travel.',
          client: MockClient((request) async {
            final turn = step++;
            if (showFullFirst && turn == 0) return _response(search('first'));
            if (turn == firstBatch) {
              if (showFullFirst) longDelivery = statementIn(request, 'first');
              return _response(
                search('personal'),
                more: [
                  for (var i = 0; i < 4; i++)
                    call('mcp__fixture__read_detail', {}, 'detail-$i'),
                ],
              );
            }
            if (turn == firstBatch + 1) {
              shortDelivery = statementIn(request, 'personal');
              return _response(
                call('create_report', {
                  'title': 'Travel preferences',
                  'summary': 'I travel by tram [P1].',
                  'sections': [
                    {
                      'heading': 'Route',
                      'blocks': [
                        {
                          'type': 'quote',
                          'text': 'I travel by tram.',
                          'source': 'P1',
                        },
                      ],
                    },
                  ],
                }, 'report'),
              );
            }
            return _response(
              message(
                '{"answer":"By tram [P1].","status":"answered","citations":["P1"]}',
              ),
            );
          }),
        );
        expect(
          controller.turns.single.status,
          RunStatus.succeeded,
          reason: controller.turns.single.reason,
        );
        if (showFullFirst) expect(longDelivery, entry.statement);
        expect(shortDelivery, '$prefix…');

        await controller.close();
        controller = await open();
        final turn = controller.turns.single;
        expect(turn.personalEvidence.single.id, entry.id);
        final expectedQuote = showFullFirst ? entry.statement : prefix;
        expect(turn.personalEvidence.single.endUtf16, expectedQuote.length);
        Future<String?> reopenedQuote() async {
          final report = await loadChatReport(controller, [
            turn,
          ], answerOnly: true);
          return report.blocks.whereType<ExportFootnote>().single.quote;
        }

        final saved = turn.reports.single;
        expect(await reopenedQuote(), expectedQuote);
        final generated = await loadGeneratedReport(controller, saved);
        expect(
          generated.blocks.whereType<ExportFootnote>().single.quote,
          expectedQuote,
        );
        controller.personalMemory.edit(
          entry.id,
          statement: '${prefix}Use the south entrance.',
        );
        expect(await reopenedQuote(), isNull);
        final edited = await loadGeneratedReport(controller, saved);
        expect(edited.blocks.whereType<ExportFootnote>().single.quote, isNull);
      },
    );
  }

  test(
    'an older mapped answer cannot turn unverified numeric groups into links',
    () {
      final turn = _turn(SourceRef(sourceId: 'tram', revision: 1));
      turn.encodedAnswer = jsonEncode({
        ...turn.answer!,
        'text': 'The supplier cancelled [1, 2]. The budget was approved [2].',
        'evidence': [
          SourceRef(sourceId: 'tram', revision: 1).toJson(),
          SourceRef(sourceId: 'budget', revision: 1).toJson(),
        ],
        'citationOrder': ['S1', 'S2'],
      });
      final view = turn.citationView;
      expect(view.text, turn.answer!['text']);
      expect(view.markdown, view.text);
      expect(view.token, isNotNull);
      expect((view.sources.first as SourceRef).sourceId, 'tram');
    },
  );

  test('stored mappings link only issued occurrences in the same text', () {
    const text = 'Unmapped [1]. Second [1], then first [2].';
    final turn = _turn(SourceRef(sourceId: 'first', revision: 1));
    turn.encodedAnswer = jsonEncode({
      ...turn.answer!,
      'text': text,
      'evidence': [
        SourceRef(sourceId: 'second', revision: 1).toJson(),
        SourceRef(sourceId: 'first', revision: 1).toJson(),
      ],
      'citationOrder': ['S2', 'S1'],
      'citationSpans': [
        {
          'start': 20,
          'end': 24,
          'numbers': [1],
        },
        {
          'start': 36,
          'end': 40,
          'numbers': [2],
        },
      ],
    });
    final view = turn.citationView;
    expect(view.text, text);
    expect(
      view.markdown,
      'Unmapped [1]. Second \uE000${view.token}:1\uE001, then first \uE000${view.token}:2\uE001.',
    );
    expect(view.sources.whereType<SourceRef>().map((ref) => ref.sourceId), [
      'second',
      'first',
    ]);
  });

  test(
    'PDF embeds and extracts Chinese, Japanese and Korean under 1 MB',
    () async {
      const line = '中文 日本語 한국어';
      final font = ByteData.sublistView(
        File('assets/fonts/DejaVuSans.ttf').readAsBytesSync(),
      );
      final pdf = await renderPdf(
        ExportDocument('Languages', [const ExportParagraph(line)]),
        font,
        fontPaths: const [
          '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
        ],
      );
      if (await _extractPdfText(pdf, subsetFont: 'NotoSansCJK')
          case final text?) {
        expect(text, contains(line));
      }
      expect(pdf.length, lessThan(1000000), reason: 'PDF size in bytes');
    },
    skip:
        !Platform.isLinux ||
        !File('/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc')
            .existsSync(),
  );

  test(
    'mixed Arabic and English citations keep balanced brackets in PDF and Word',
    () async {
      const line = 'أقر الاجتماع مبلغ 250 USD [1].';
      final report = ExportDocument('Budget', [const ExportParagraph(line)]);
      final font = ByteData.sublistView(
        File('assets/fonts/DejaVuSans.ttf').readAsBytesSync(),
      );
      if (await _extractPdfText(await renderPdf(report, font))
          case final text?) {
        expect(text, contains('250 USD [1]'));
      }
      final archive = ZipDecoder().decodeBytes(renderDocx(report, font));
      final word = XmlDocument.parse(
        utf8.decode(archive.findFile('word/document.xml')!.content),
      );
      final run = word
          .findAllElements('w:r')
          .singleWhere((node) => node.innerText.contains('250 USD'));
      expect(run.innerText, contains('250 USD [1]'));
      expect(run.findAllElements('w:rtl'), isEmpty);
    },
  );

  test(
    'assistant creates a checked report, restores it, and deletes it with chat',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'agp-report-reopen-',
      );
      addTearDown(() => directory.delete(recursive: true));
      var controller = await DesktopController.open(directory);
      addTearDown(() => controller.close());
      await controller.memory.ingestMeetingSource(_meeting, _source());
      await controller.refresh();
      controller.configure(offlineProvider());
      var calls = 0;
      final client = MockClient((request) async {
        final wire = jsonDecode(request.body) as Map<String, dynamic>;
        switch (calls++) {
          case 0:
            expect(
              wire['tools'],
              contains(
                isA<Map<String, dynamic>>().having(
                  (tool) => tool['name'],
                  'name',
                  'create_report',
                ),
              ),
            );
            return _response(
              call('agp_read_source', {
                'source_id': _source().sourceId,
              }, 'read'),
            );
          case 1:
            return _response(
              call('create_report', {
                'title': 'Pilot follow-up',
                'summary': 'Cancelled [1]. The pilot starts Tuesday [S1]. Launch is free [S99].',
                'sections': [
                  {
                    'heading': 'Decisions',
                    'blocks': [
                      {'type': 'paragraph', 'text': _arabic},
                      {'type': 'quote', 'text': _quote, 'source': 'S1'},
                      {
                        'type': 'quote',
                        'text': 'A fabricated quote.',
                        'source': 'S1',
                      },
                      {
                        'type': 'bullets',
                        'items': ['Invite the team'],
                      },
                      {
                        'type': 'table',
                        'columns': ['Owner', 'Task'],
                        'rows': [
                          ['Layla', 'Invite'],
                        ],
                      },
                    ],
                  },
                ],
              }, 'report'),
            );
          default:
            return _response(
              message(
                '{"answer":"Your report is ready.","status":"answered","citations":[]}',
              ),
            );
        }
      });
      await controller.ask(
        'Create a downloadable report about the pilot.',
        client: client,
      );
      expect(calls, 3, reason: controller.turns.single.reason);
      final runId = controller.turns.single.runId;
      expect(controller.turns.single.status, RunStatus.succeeded);
      expect(controller.turns.single.answer!['evidence'], isEmpty);
      await controller.close();

      controller = await DesktopController.open(directory);
      final saved = controller.turns.single.reports.single;
      expect(
        saved.draft.summary,
        'Cancelled. The pilot starts Tuesday [1]. Launch is free (unverified).',
      );
      expect(saved.evidence.single.source?.sourceId, _source().sourceId);
      final report = await loadGeneratedReport(controller, saved);
      expect(
        report.blocks.whereType<ExportQuote>().map((quote) => quote.text),
        ['$_quote [1]', 'A fabricated quote. (unverified)'],
      );
      expect(
        report.blocks.whereType<ExportFootnote>().single.quote,
        contains(_quote),
      );
      expect(
        report.blocks.whereType<ExportFootnote>().single.attribution,
        contains('Design pilot'),
      );
      expect(renderMarkdown(report), contains(_arabic));

      final payload = (await controller.chat.readReports(
        DesktopController.branch,
      ))[runId]!;
      final legacy = StoredReport.fromJson(
        (jsonDecode(payload) as List).single as Map<String, dynamic>
          ..remove('verifiedMarkers'),
      );
      expect(
        legacy.draft.summary,
        'Cancelled. The pilot starts Tuesday. Launch is free (unverified).',
      );
      expect(legacy.evidence, hasLength(1));
      await controller.deleteReports();
      expect(controller.turns.single.answer, isNotNull);
      expect(controller.turns.single.reports, isEmpty);

      await controller.close();

      // A second report verifies the normal turn-deletion path.
      final store = ChatStore.inMemory();
      addTearDown(store.close);
      final writer = await store.acquireWriter('test');
      await store.createConversation(
        writer,
        conversationId: 'chat',
        branchId: 'branch',
        title: 'Test',
      );
      await store.submit(
        writer,
        branchId: 'branch',
        expectedVersion: 1,
        submissionId: 'submit',
        runId: 'run',
        text: 'Report',
      );
      await store.startRun(writer, 'run');
      await store.completeText(
        writer,
        'run',
        ['Answer'],
        isCancelled: () => false,
        reportPayload: payload,
      );
      expect(await store.readReports('branch'), containsPair('run', payload));
      await store.deleteTurn(writer, branchId: 'branch', runId: 'run');
      expect(await store.readReports('branch'), isEmpty);
    },
  );

  test('assistant report fields and size limits are validated', () {
    const paragraph = {'type': 'paragraph', 'text': 'Decision'};
    Map<String, Object?> draft(
      int sections,
      int blocks, {
      String title = 'Report',
    }) => {
      'title': title,
      'sections': List.generate(
        sections,
        (i) => {
          'heading': 'Heading $i',
          'blocks': List.filled(blocks, paragraph),
        },
      ),
    };
    expect(ReportDraft.parse(draft(30, 6)).sections, hasLength(30));
    expect(
      ReportDraft.parse(draft(1, 200, title: 'ع' * 120)).sections.single.blocks,
      hasLength(200),
    );
    expect(() => ReportDraft.parse(draft(31, 1)), throwsFormatException);
    expect(() => ReportDraft.parse(draft(2, 101)), throwsFormatException);
    expect(
      () => ReportDraft.parse(draft(1, 1, title: 'ع' * 121)),
      throwsFormatException,
    );
    expect(
      () => ReportBlock.parse({'type': 'raw_html', 'text': '<script/>'}),
      throwsFormatException,
    );
    expect(
      () => ReportBlock.parse({'type': 'quote', 'text': 'No source'}),
      throwsFormatException,
    );
    expect(
      () => ReportBlock.parse({
        'type': 'table',
        'columns': ['Two', 'columns'],
        'rows': [
          ['short'],
        ],
      }),
      throwsFormatException,
    );
  });

  test(
    'meeting notes and transcript formats use the available local content',
    () {
      final report = meetingNotesReport(_fixture());
      expect(report.title, _meeting.title);
      expect(
        (report.blocks.first as ExportParagraph).text,
        startsWith('2026-12-03 13:30 '),
      );
      expect(
        report.blocks.whereType<ExportParagraph>().map((b) => b.text),
        contains(_arabic),
      );
      expect(
        report.blocks.whereType<ExportHeading>().map((b) => b.text),
        containsAll(['Summary', 'Heads Up']),
      );
      expect(report.blocks.whereType<ExportTable>().single.rows, [
        ['Layla', 'Send invitations'],
      ]);
      expect(report.blocks.whereType<ExportList>().single.items, [
        'Decision: Review item 1',
        'Action: Review item 2',
        'Conflict: Review item 3',
      ]);

      final transcript = transcriptReport(_meeting, [
        _source(content: '$_quote\n$_arabic'),
      ]);
      expect(
        renderTranscriptText(transcript),
        'ليلى · 00:00:01.500–00:00:06.400 · $_quote $_arabic\n',
      );
      expect(renderMarkdown(report), contains('## Meeting account'));
    },
  );

  test('transcript export interleaves microphone and system audio in time', () {
    SourceInput turn(String route, String epoch, int start, String text) =>
        SourceInput(
          eventId: '$route-$epoch-$start',
          sourceId: 'asr/${_meeting.id}/$route/$epoch/live/mono/t$start',
          revision: 1,
          kind: SourceKind.transcript,
          content: text,
          recordedAt: _meeting.startedAt,
          ingestedAt: _meeting.startedAt,
          finalized: true,
          meetingId: _meeting.id,
          startMs: start,
          endMs: start + 900,
        );
    final lines = renderTranscriptText(
      transcriptReport(_meeting, [
        turn('microphone', 'resume-1', 0, 'fourth'),
        turn('microphone', 'initial', 5000, 'third'),
        turn('playbackStream', 'initial', 3000, 'second'),
        turn('microphone', 'initial', 1000, 'first'),
      ]),
    ).trim().split('\n');
    expect(
      [for (final line in lines) line.split(' · ').last],
      ['first', 'second', 'third', 'fourth'],
    );
  });

  test(
    'chat fixture exports the pinned quote and preserves source numbering',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'agp-export-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final controller = await DesktopController.open(directory);
      addTearDown(controller.close);
      final source = _source();
      await controller.memory.ingestMeetingSource(_meeting, source);
      await controller.memory.ingest(
        _source(revision: 2, content: 'Launch on Wednesday.'),
      );
      await controller.refresh();

      final turn = _turn(
        SourceRef(
          sourceId: source.sourceId,
          revision: 1,
          startUtf16: 0,
          endUtf16: _quote.length,
        ),
      );
      final marker = (turn.answer!['text'] as String).indexOf('[1]');
      turn.encodedAnswer = jsonEncode({
        ...turn.answer!,
        'citationSpans': [
          {
            'start': marker,
            'end': marker + 3,
            'numbers': [1],
          },
        ],
      });
      final second = SavedTurn('pending', 'Who will send invitations?');
      final report = await loadChatReport(controller, [turn, second]);
      expect(report.title, 'Chat conversation');
      final footnote = report.blocks.whereType<ExportFootnote>().single;
      expect(footnote.label, '[1]');
      expect(
        footnote.attribution,
        allOf(
          startsWith('Design pilot · 2026-12-03 13:30'),
          endsWith('· ليلى · Historical revision 1'),
        ),
      );
      expect(footnote.quote, _quote);
      expect(
        report.blocks.whereType<ExportParagraph>().map((b) => b.text),
        containsAllInOrder([
          turn.question,
          'Launch on Tuesday. [1]',
          second.question,
        ]),
      );

      await controller.memory.deleteMeeting(_meeting.id);
      final removed = await loadChatReport(controller, [turn]);
      final unavailable = removed.blocks.whereType<ExportFootnote>().single;
      expect(unavailable.attribution, 'Cited source unavailable.');
      expect(unavailable.quote, isNull);
    },
  );

  test('list items keep inline text together and separate blocks', () async {
    final turn = _turn(
      SourceRef(sourceId: _source().sourceId, revision: 1),
      text:
          '- **Owner**: Layla\n- un**break**able\n\n'
          '1. **State**: queued\n\n   Follow-up paragraph.\n\n'
          '   > Quoted **note**.',
    );
    final report = chatReport([(turn: turn, sources: [])], answerOnly: true);
    final lists = report.blocks.whereType<ExportList>();

    expect(lists.first.items, ['Owner: Layla', 'unbreakable']);
    expect(lists.last.items, [
      'State: queued\nFollow-up paragraph.\nQuoted note.',
    ]);
    expect(renderMarkdown(report), contains('- Owner: Layla\n- unbreakable'));

    final font = ByteData.sublistView(
      File('assets/fonts/DejaVuSans.ttf').readAsBytesSync(),
    );
    final archive = ZipDecoder().decodeBytes(renderDocx(report, font));
    final word = XmlDocument.parse(
      utf8.decode(archive.findFile('word/document.xml')!.content),
    );
    final owner = word
        .findAllElements('w:p')
        .singleWhere((paragraph) => paragraph.innerText.contains('Owner'));
    expect(owner.innerText, contains('Owner: Layla'));
    if (await _extractPdfText(await renderPdf(report, font)) case final text?) {
      expect(text, allOf(contains('Owner: Layla'), contains('unbreakable')));
    }
  });

  test(
    'Markdown golden preserves structure, Arabic and inert literal text',
    () {
      final document = ExportDocument('Meeting report', [
        const ExportHeading(2, 'Table of contents'),
        const ExportList(['Design pilot', 'متابعة المشروع'], numbered: true),
        const ExportHeading(2, 'Design pilot'),
        const ExportParagraph(_arabic),
        const ExportTable(
          ['Owner', 'Task'],
          [
            ['Layla', 'Invite | review'],
          ],
        ),
        const ExportQuote('Ready <today> & tomorrow.'),
        const ExportHeading(3, 'Sources'),
        const ExportFootnote(
          '[1]',
          'Design pilot · 3 Dec 2026 · Layla',
          _quote,
        ),
      ]);
      final expected = File('test/fixtures/report.md')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      expect(renderMarkdown(document), expected);

      final attack = ExportDocument('![title](https://example.test/pixel)', [
        const ExportParagraph(_untrusted),
        const ExportList([_untrusted]),
        const ExportQuote(_untrusted),
        const ExportTable(
          ['Input'],
          [
            [_untrusted],
          ],
        ),
        const ExportFootnote('[1]', _untrusted, _untrusted),
      ]);
      final html = md.markdownToHtml(
        renderMarkdown(attack),
        extensionSet: md.ExtensionSet.gitHubFlavored,
      );
      expect(html, isNot(contains(RegExp(r'<(?:img|iframe)\b'))));
    },
  );

  test(
    'PDF and Word generate static documents with Arabic and long text',
    () async {
      final font = ByteData.sublistView(
        File('assets/fonts/DejaVuSans.ttf').readAsBytesSync(),
      );
      final fixture = meetingNotesReport(_fixture());
      final document = ExportDocument(fixture.title, [
        ...fixture.blocks,
        const ExportParagraph(_englishFirst),
        const ExportParagraph(_untrusted),
        ExportParagraph(
          List.filled(
            480,
            'A long finalized transcript with several pages.',
          ).join(' '),
        ),
      ]);

      final pdf = await renderPdf(document, font);
      final pdfText = latin1.decode(pdf);
      expect(pdfText, startsWith('%PDF-'));
      expect(pdfText, contains('/FontFile2'));
      expect(
        pdfText,
        isNot(
          contains(
            RegExp(r'/(JavaScript|Launch|OpenAction|URI|EmbeddedFiles)\b'),
          ),
        ),
      );
      expect(
        RegExp(r'/Type\s*/Page\b').allMatches(pdfText).length,
        greaterThan(1),
      );

      final docx = ZipDecoder().decodeBytes(
        renderDocx(document, font),
        verify: true,
      );
      expect(
        docx.files.map((file) => file.name),
        unorderedEquals([
          '[Content_Types].xml',
          '_rels/.rels',
          'word/document.xml',
          'word/_rels/document.xml.rels',
          'word/fontTable.xml',
          'word/_rels/fontTable.xml.rels',
          'word/fonts/DejaVuSans.odttf',
        ]),
      );
      XmlDocument part(String path) =>
          XmlDocument.parse(utf8.decode(docx.findFile(path)!.content));
      for (final relation in docx.files.where(
        (file) => file.name.endsWith('.rels'),
      )) {
        expect(
          part(relation.name).rootElement.childElements.single
              .getAttribute('TargetMode'),
          isNull,
        );
      }
      final xml = part('word/document.xml');
      const namespace =
          'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
      final paragraphs = xml.findAllElements('p', namespaceUri: namespace);
      String textOf(XmlElement paragraph) => paragraph
          .findAllElements('t', namespaceUri: namespace)
          .map((n) => n.innerText)
          .join()
          .replaceAll(RegExp(r'[\u2066\u2069]'), '');
      final arabic = paragraphs.firstWhere((p) => textOf(p) == _arabic);
      final mixed = paragraphs.firstWhere((p) => textOf(p) == _englishFirst);
      expect(
        arabic.findAllElements('bidi', namespaceUri: namespace),
        isNotEmpty,
      );
      expect(mixed.findAllElements('bidi', namespaceUri: namespace), isEmpty);
      expect(mixed.findAllElements('rtl', namespaceUri: namespace), isNotEmpty);
      expect(
        xml.rootElement.innerText,
        contains('<img src="https://example.test/tracker.png">'),
      );

      final fontTable = part('word/fontTable.xml');
      final entry = fontTable
          .findAllElements('embedRegular', namespaceUri: namespace)
          .single;
      final hex = entry
          .getAttribute('fontKey', namespaceUri: namespace)!
          .replaceAll(RegExp('[{}-]'), '');
      final key = [
        for (var i = 0; i < 32; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ];
      final embedded = docx.findFile('word/fonts/DejaVuSans.odttf')!.content;
      for (var i = 0; i < 32; i++) {
        embedded[i] ^= key[15 - i % 16];
      }
      expect(embedded, font.buffer.asUint8List());

      if (await _extractPdfText(pdf) case final text?) {
        expect(
          text,
          allOf(
            contains('Design pilot'),
            contains('Pilot 2'),
            contains('10:30'),
          ),
        );
      }
    },
  );
}

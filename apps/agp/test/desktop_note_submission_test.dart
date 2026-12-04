import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/ui/settings/settings_overlay.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_note_suggestions.dart';
import 'package:agp/desktop_note_wording.dart';
import 'package:agp/desktop_notes.dart';
import 'package:agp/main.dart';
import 'package:agp/ui/settings/settings_kit.dart';
import 'package:agp_agent/agp_agent.dart' show LiveProvider;
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';

import 'desktop_integration_test.dart' show message, offlineProvider;

const _meetingId = 'note-submission-fixture';
const _transcript =
    'Mira: The report may be ready before noon. Sam could check the valve on Friday.';
const _cases = [
  (
    'we needs send report before noon',
    'We need to send the report before noon.',
  ),
  (
    'Alex do not has final numbers yet',
    'Alex does not have the final numbers yet.',
  ),
  (
    'Sam might checks valve on friday??',
    'Sam might check the valve on Friday??',
  ),
  ('we was not able sends the file', 'We were not able to send the file.'),
];
const _ambiguous = 'check with Lee maybe??';

class _RealHttp extends HttpOverrides {}

http.Response _reply(
  String wording, {
  List<int> context = const [],
  List<Object?> interpretations = const [],
}) => http.Response(
  jsonEncode({
    'model': _model(false),
    'status': 'completed',
    'output': [
      message(
        jsonEncode({
          'wording': wording,
          'context': context,
          'interpretations': interpretations,
        }),
      ),
    ],
  }),
  200,
);

Meeting _meeting() => Meeting(
  id: _meetingId,
  title: 'Synthetic note submission',
  startedAt: DateTime.utc(2032),
  timezone: 'UTC',
);

// Live proofs call OpenAI Terra. Offline runs check that the request uses the
// connected route's model.
SessionProvider _provider(bool live) => live
    ? SessionProvider(
        LiveProvider.openai,
        'gpt-6.1-terra',
        'OFFLINE-ONLY-SECRET',
      )
    : offlineProvider();

String _model(bool live) => _provider(live).modelId;

void main() {
  test('lexical fence rejects changed owner, uncertainty, negation, date and content', () {
    for (final (original, proposed) in _cases) {
      expect(
        preservesNoteWording(original, proposed),
        isTrue,
        reason: proposed,
      );
    }
    for (final (original, proposed) in [
      ('Sam check Fri??', 'Sam will check on Friday.'),
      ('Alex do not has final numbers yet', 'Alex has the final numbers now.'),
      ('I needs send report', 'We need to send the report.'),
      ('ask Lee when can check', 'Ask Lee when Alex can check.'),
      ('Sam can check 12.5 volts', 'Sam can check 125 volts.'),
      ('No answer yet', 'Answer yet.'),
      ('Maybe Friday??', 'Maybe Friday?'),
      ('Sam check Fri??', 'Sam, check Friday??'),
      ('US needs send report', 'Us need to send the report.'),
      ('Sam told Lee check pump', 'Sam told Lee to check the pump.'),
    ]) {
      expect(
        preservesNoteWording(original, proposed),
        isFalse,
        reason: proposed,
      );
    }
  });

  final livePath = Platform.environment['AGP_NOTE_SUBMISSION_LIVE_PROOF'];
  for (final live in [false, true]) {
    testWidgets(
      live ? 'three bounded Terra low automatic submissions' : 'automatic suggestions follow normal save and leave the note intact',
      skip: live && livePath == null,
      timeout: const Timeout(Duration(minutes: 4)),
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        late Directory workspace;
        late DesktopController desktop;
        await tester.runAsync(() async {
          workspace = await Directory.systemTemp.createTemp(
            'agp-submission-test-',
          );
          desktop = await DesktopController.open(workspace);
          desktop.configure(_provider(live));
          await desktop.importTranscript(
            meeting: _meeting(),
            sourceId: 'synthetic-note-context',
            revision: 1,
            text: _transcript,
          );
        });
        addTearDown(() async {
          await desktop.close();
          await workspace.delete(recursive: true);
        });
        await tester.pumpWidget(AgpApp(controller: desktop));
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Privacy & data'));
        await tester.pumpAndSettle();
        final automatic = find.descendant(
          of: find.widgetWithText(
            SettingsSwitchRow,
            'Suggest note wording on save',
          ),
          matching: find.byType(Switch),
        );
        expect(tester.widget<Switch>(automatic).value, isFalse);
        // An earlier manual opt-in still cannot switch on Save dispatch.
        desktop.noteSuggestions.consent(true);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(automatic).value, isFalse);
        await tester.ensureVisible(automatic);
        await tester.tap(automatic);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(automatic).value, isTrue);
        // Settings is a modal over the whole window; close it to navigate.
        await tester.tap(find.byKey(SettingsOverlayHost.closeButtonKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Meetings'));
        await tester.pumpAndSettle();
        // The Notes and Heads Up panel docks beside the meeting when it fits
        // and slides over it otherwise; open it if it is not showing.
        final panelToggle = find.byKey(const ValueKey('meeting-panel-toggle'));
        if (find.text('Add a meeting note').evaluate().isEmpty) {
          await tester.tap(panelToggle);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Notes'));
        await tester.pumpAndSettle();

        final records = <Map<String, Object?>>[];
        final outcomes = <Map<String, Object?>>[];
        void writeProof() {
          if (live) {
            File(livePath!).writeAsStringSync(
              const JsonEncoder.withIndent('  ')
                  .convert({'requests': records, 'outcomes': outcomes}),
            );
          }
        }

        final transport = live
            ? IOClient(_RealHttp().createHttpClient(null))
            : null;
        final client = MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final input = jsonDecode(
            (body['input'] as List).last['content'] as String,
          ) as Map<String, dynamic>;
          final original = input['saved_note'] as String;
          expect(
            desktop.notes.list(_meetingId).any((note) => note.text == original),
            isTrue,
          );
          expect(body['model'], _model(live));
          expect(body['reasoning'], {'effort': 'low'});
          expect(body['store'], false);
          final record = <String, Object?>{
            'input': input,
            'model': body['model'],
            'effort': 'low',
          };
          records.add(record);
          if (transport == null) {
            if (original == _ambiguous) {
              return _reply('Lee will check it on Friday.');
            }
            final expected = _cases
                .singleWhere((item) => item.$1 == original)
                .$2;
            return _reply(
              expected,
              context: original == _cases.first.$1 ? [0] : [],
              interpretations: original == _cases.first.$1
                  ? [
                      {
                        'text': 'The report could be ready before noon.',
                        'context': [0],
                      },
                    ]
                  : [],
            );
          }
          final endpoint = Uri.parse('https://api.openai.com/v1/responses');
          if (records.length > 3 ||
              request.url != endpoint ||
              request.method != 'POST' ||
              !{_cases[0].$1, _cases[1].$1, _ambiguous}.contains(original)) {
            throw StateError('Unexpected live note fixture request.');
          }
          writeProof();
          final key = File(
            Platform.environment['AGP_NOTE_SUBMISSION_KEY_FILE']!,
          ).readAsStringSync().trim();
          final outgoing = http.Request('POST', endpoint)
            ..followRedirects = false
            ..headers.addAll({
              'content-type': 'application/json',
              'authorization': 'Bearer $key',
            })
            ..body = request.body;
          final reply = await http.Response.fromStream(
            await transport.send(outgoing),
          );
          final payload = jsonDecode(reply.body) as Map;
          record['http'] = reply.statusCode;
          record['usage'] = payload['usage'];
          record['output'] = [
            for (final entry in payload['output'] as List? ?? [])
              if (entry is Map && entry['type'] == 'message')
                for (final part in entry['content'] as List)
                  if (part is Map && part['type'] == 'output_text')
                    part['text'],
          ];
          writeProof();
          return reply;
        });
        addTearDown(() {
          client.close();
          transport?.close();
        });

        Future<MeetingNote> submit(String text, {bool attach = false}) async {
          final textbox = find.widgetWithText(TextField, 'Add a meeting note');
          await tester.ensureVisible(textbox);
          await tester.enterText(textbox, text);
          if (attach) {
            await tester.tap(find.text('Attach selected transcript segment'));
          }
          late MeetingNote saved;
          await tester.runAsync(() async {
            await http.runWithClient(() async {
              await tester.tap(find.text('Save note'));
              saved = desktop.notes
                  .list(_meetingId)
                  .firstWhere((note) => note.text == text);
              final watch = Stopwatch()..start();
              while (desktop.noteSuggestions.waiting(saved.link)) {
                if (watch.elapsed > const Duration(seconds: 65)) {
                  fail('Suggestion did not settle.');
                }
                await Future<void>.delayed(const Duration(milliseconds: 20));
              }
            }, () => client);
          });
          await tester.pumpAndSettle();
          expect(desktop.notes.readNote(saved.link)?.revision, saved.revision);
          expect(desktop.notes.readNote(saved.link)?.text, text);
          expect(find.text('Review note wording'), findsNothing);
          return saved;
        }

        for (final (index, (raw, expected)) in _cases.indexed) {
          if (live && index == 2) break;
          final note = await submit(raw, attach: index == 0);
          final suggestion = desktop.noteSuggestions.ready(note.link);
          expect(
            suggestion,
            isNotNull,
            reason: '$raw, provider response ${records.lastOrNull}',
          );
          if (live) {
            expect(suggestion!.wording, isNot(raw));
            expect(preservesNoteWording(raw, suggestion.wording), isTrue);
            expect(
              suggestion.wording,
              matches(
                index == 0
                    ? RegExp(
                        r'^We need to send (?:the )?report before noon\.?$',
                        caseSensitive: false,
                      )
                    : RegExp(
                        r"^Alex (?:does not|doesn't|doesn’t) have (?:the )?final numbers yet\.?$",
                        caseSensitive: false,
                      ),
              ),
            );
          } else {
            expect(suggestion!.wording, expected);
          }
          final draft = suggestion;
          expect(draft.automatic, isTrue);
          if (index == 0 && !live) {
            expect(draft.context.single.text, _transcript);
            expect(
              draft.interpretations.single.sources.single.text,
              _transcript,
            );
            final review = find.text('Review suggestion…');
            expect(review, findsOneWidget);
            await tester.ensureVisible(review);
            await tester.tap(review);
            await tester.pumpAndSettle();
            expect(find.text(expected), findsOneWidget);
            expect(find.text('Possible interpretation'), findsOneWidget);
            await tester.tap(find.text('Keep original'));
            await tester.pumpAndSettle();
            expect(desktop.notes.readNote(note.link)?.text, raw);
            expect(desktop.noteSuggestions.ready(note.link), isNull);
          }
          outcomes.add({
            'original': raw,
            'suggestion': draft.wording,
            'saved_before_accept': true,
          });
          writeProof();
        }
        final uncertain = await submit(_ambiguous);
        final suggestion = desktop.noteSuggestions.ready(uncertain.link);
        expect(
          records.last['input'],
          containsPair('nearby_transcript', isEmpty),
        );
        expect(suggestion?.context ?? [], isEmpty);
        expect(suggestion?.interpretations ?? [], isEmpty);
        expect(
          (suggestion?.wording ?? _ambiguous).toLowerCase(),
          _ambiguous.toLowerCase(),
        );
        expect(records, hasLength(live ? 3 : _cases.length + 1));
        outcomes.add({
          'original': _ambiguous,
          'suggestion': suggestion?.wording,
          'saved_before_accept': true,
        });
        writeProof();
      },
    );
  }

  test('automatic queue waits, expires, deduplicates and resets independently of manual consent', () async {
    final workspace = await Directory.systemTemp.createTemp('agp-note-queue-');
    final desktop = await DesktopController.open(workspace);
    addTearDown(() async {
      await desktop.close();
      await workspace.delete(recursive: true);
    });
    desktop.configure(offlineProvider());
    final notes = desktop.notes;
    notes.startCapture(_meetingId, _meeting().startedAt);
    var now = DateTime.utc(2032);
    final service = DesktopNoteSuggestions(
      notes,
      desktop.memory,
      workspace,
      connection: () => desktop.configuration,
      canStart: () => true,
      newId: newId,
      waitForTranscript: const Duration(milliseconds: 210),
      pollInterval: const Duration(milliseconds: 12),
      now: () => now,
    );
    addTearDown(service.close);
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return _reply(_cases.first.$2, context: [0]);
    });
    addTearDown(client.close);
    await http.runWithClient(() async {
      const old = (meetingId: _meetingId, noteId: 'saved-under-manual');
      service.consent(true);
      notes.addUser(_meetingId, old.noteId, _cases.first.$1);
      service.submitted(old);
      expect(service.automaticEnabled, isFalse);
      expect(service.waiting(old), isFalse);
      service.automaticConsent(true);
      expect(calls, 0);
      const anchor = RecordingNoteAnchor('first', 'microphone', 96000, 48000);
      const link = (meetingId: _meetingId, noteId: 'waiting-expired');
      notes.addUser(_meetingId, link.noteId, _cases.first.$1, anchor: anchor);
      service.submitted(link);
      expect(service.waiting(link), isTrue);
      now = now.add(const Duration(milliseconds: 211));
      service.wake();
      final expiry = Stopwatch()..start();
      while (service.waiting(link) &&
          expiry.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(service.waiting(link), isFalse);
      expect(calls, 0);

      notes.finishEpoch(_meetingId, 'first', {'microphone': 100000});
      const current = (meetingId: _meetingId, noteId: 'new-revision');
      notes.addUser(
        _meetingId,
        current.noteId,
        _cases.first.$1,
        anchor: anchor,
      );
      service.submitted(current);
      service.submitted(current);
      expect(service.waiting(current), isTrue);
      expect(calls, 0);
      await desktop.memory.ingestMeetingSource(
        _meeting(),
        SourceInput(
          eventId: 'late',
          sourceId: 'asr/$_meetingId/microphone/first/segment/0/0',
          revision: 1,
          kind: SourceKind.transcript,
          content: _transcript,
          meetingId: _meetingId,
          recordedAt: _meeting().startedAt,
          ingestedAt: _meeting().startedAt,
          finalized: true,
          startMs: 1500,
          endMs: 2200,
        ),
      );
      service.wake();
      final watch = Stopwatch()..start();
      while (service.waiting(current) &&
          watch.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final suggestion = service.ready(current);
      expect(suggestion?.wording, _cases.first.$2);
      expect(calls, 1);
      service.submitted(current);
      service.connectionChanged();
      expect(service.automaticEnabled, isFalse);
      expect(service.enabled, isFalse);
      expect(service.ready(current), isNull);
      await expectLater(service.accept(suggestion!), throwsStateError);
      expect(notes.readNote(current)?.text, _cases.first.$1);
    }, () => client);
  });

  test(
    'automatic in-flight work cannot survive edit, deletion or reconnect',
    () async {
      final workspace = await Directory.systemTemp.createTemp(
        'agp-queued-notes-',
      );
      var desktop = await DesktopController.open(workspace);
      addTearDown(() async {
        await desktop.close();
        await workspace.delete(recursive: true);
      });
      desktop.configure(offlineProvider());
      final service = desktop.noteSuggestions..automaticConsent(true);
      final admissions = <Completer<http.Response>>[];
      final client = MockClient((_) {
        final admission = Completer<http.Response>();
        admissions.add(admission);
        return admission.future;
      });
      addTearDown(client.close);

      Future<void> until(bool Function() condition) async {
        final watch = Stopwatch()..start();
        while (!condition()) {
          if (watch.elapsed > const Duration(seconds: 8)) {
            fail('Automatic note request did not settle.');
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      await http.runWithClient(() async {
        for (final (index, change) in ['edit', 'delete', 'reconnect'].indexed) {
          final link = (meetingId: _meetingId, noteId: change);
          desktop.notes.addUser(_meetingId, change, _cases.first.$1);
          service.submitted(link);
          await until(() => admissions.length == index + 1);
          switch (change) {
            case 'edit':
              desktop.notes.edit(_meetingId, change, 'We may need the report.');
            case 'delete':
              desktop.notes.delete(_meetingId, change);
            case 'reconnect':
              desktop.configure(offlineProvider());
          }
          admissions[index].complete(_reply(_cases.first.$2));
          await until(() => !service.running && !service.waiting(link));
          expect(service.ready(link), isNull);
        }
        expect(service.automaticEnabled, isFalse);
        expect(
          desktop.notes.list(_meetingId).map((note) => note.text),
          unorderedEquals(['We may need the report.', _cases.first.$1]),
        );
      }, () => client);
      await desktop.close();
      desktop = await DesktopController.open(workspace);
      desktop.configure(offlineProvider());
      expect(desktop.noteSuggestions.automaticEnabled, isFalse);
      expect(desktop.noteSuggestions.enabled, isFalse);
      expect(desktop.noteSuggestions.readyLinks, isEmpty);
      expect(admissions, hasLength(3));
    },
  );
}

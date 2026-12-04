import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_notes.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart' show LiveProvider;
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

import 'desktop_integration_test.dart' show message, offlineProvider;
import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

const _meetingId = 'synthetic-valve';
const _raw = 'Sam check Fri??';
const _wording = 'Sam check Friday??';
const _context =
    'Mira: Sam could check the valve Friday if the replacement arrives. '
    'Sam has not agreed to a time.';

class _RealHttp extends HttpOverrides {}

http.Response _reply([String wording = _wording]) => http.Response(
  jsonEncode({
    'model': _model(false),
    'status': 'completed',
    'output': [
      message(
        jsonEncode({
          'wording': wording,
          'context': [0],
          'interpretations': <Object?>[],
        }),
      ),
    ],
  }),
  200,
);

Meeting _meeting() => Meeting(
  id: _meetingId,
  title: 'Synthetic valve review',
  startedAt: DateTime.utc(2031, 5, 13),
  timezone: 'UTC',
);

Future<void> _timed(
  DesktopController desktop,
  String track, {
  int start = 1500,
  int end = 3000,
  bool finalized = true,
  String epoch = 'first',
  String? text,
}) => desktop.memory.ingestMeetingSource(
  _meeting(),
  SourceInput(
    eventId: '$track-$epoch-$start-$finalized',
    sourceId: 'asr/$_meetingId/$track/$epoch/$start/0/0',
    revision: 1,
    kind: SourceKind.transcript,
    content: text ?? _context,
    meetingId: _meetingId,
    recordedAt: _meeting().startedAt,
    ingestedAt: _meeting().startedAt,
    finalized: finalized,
    startMs: start,
    endMs: end,
  ),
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
  final liveProof = Platform.environment['AGP_NOTE_SUGGESTION_LIVE_PROOF'];
  for (final live in [false, true]) {
    testWidgets(
      live
          ? 'Terra low normal meeting-note review'
          : 'Meeting notes save first and review wording',
      skip: live && liveProof == null,
      timeout: const Timeout(Duration(minutes: 2)),
      (tester) async {
        final boundary = GlobalKey();
        final screenshot = Platform.environment['AGP_NOTE_SUGGESTION_SCREEN'];
        if (screenshot != null) {
          await tester.runAsync(() async {
            final font = File(
              '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
            );
            if (font.existsSync()) {
              await (FontLoader('DejaVu Sans')..addFont(
                    Future.value(ByteData.sublistView(font.readAsBytesSync())),
                  ))
                  .load();
            }
          });
        }
        await tester.binding.setSurfaceSize(const Size(1100, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        late DesktopController desktop;
        late Directory workspace;
        await tester.runAsync(() async {
          workspace = await Directory.systemTemp.createTemp('agp-note-review-');
          desktop = await DesktopController.open(workspace);
          desktop.configure(_provider(live));
          await desktop.importTranscript(
            meeting: _meeting(),
            sourceId: 'selected-segment',
            revision: 1,
            text: _context,
          );
        });
        addTearDown(() async {
          await desktop.close();
          await workspace.delete(recursive: true);
        });
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: AgpApp(controller: desktop),
          ),
        );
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
        await tester.enterText(
          find.widgetWithText(TextField, 'Add a meeting note'),
          _raw,
        );
        await tester.tap(find.text('Attach selected transcript segment'));
        await tester.tap(find.text('Save note'));
        await tester.pumpAndSettle();
        final original = desktop.notes.list(_meetingId).single;
        expect(original.text, _raw);
        expect(original.citation?.sourceId, 'selected-segment');

        Future<void> openReview() async {
          await tester.tap(find.text('Review wording…'));
          await tester.pumpAndSettle();
        }

        await openReview();
        final suggest = find.widgetWithText(FilledButton, 'Suggest wording');
        expect(tester.widget<FilledButton>(suggest).onPressed, isNull);
        await tester.tap(find.text('Allow note suggestions'));
        await tester.pumpAndSettle();
        final requests = <Map<String, Object?>>[];

        Future<void> suggestWording() async {
          await tester.runAsync(() async {
            final transport = live
                ? IOClient(_RealHttp().createHttpClient(null))
                : null;
            final client = MockClient((request) async {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              final messages = body['input'] as List;
              final payload = jsonDecode(
                (messages.last as Map)['content'] as String,
              ) as Map;
              expect(payload['saved_note'], _raw);
              expect(payload['nearby_transcript'], [
                {'id': 0, 'text': _context},
              ]);
              expect(body['model'], _model(live));
              expect(body['reasoning'], {'effort': 'low'});
              expect(body['store'], false);
              expect(desktop.notes.readNote(original.link)?.text, _raw);
              final record = <String, Object?>{
                'model': body['model'],
                'effort': 'low',
                'payload': payload,
              };
              requests.add(record);
              if (transport == null) {
                return _reply();
              }
              final endpoint = Uri.parse('https://api.openai.com/v1/responses');
              if (requests.length != 1 ||
                  request.url != endpoint ||
                  request.method != 'POST') {
                throw StateError('Unexpected synthetic live request');
              }
              final key = File(
                Platform.environment['AGP_NOTE_SUGGESTION_KEY_FILE']!,
              ).readAsStringSync().trim();
              final outgoing = http.Request('POST', endpoint)
                ..followRedirects = false
                ..headers.addAll({
                  'content-type': 'application/json',
                  'authorization': 'Bearer $key',
                })
                ..body = request.body;
              final response = await http.Response.fromStream(
                await transport.send(outgoing),
              );
              final decoded = jsonDecode(response.body) as Map;
              record['http'] = response.statusCode;
              record['usage'] = decoded['usage'];
              record['response'] = [
                for (final item in decoded['output'] as List? ?? [])
                  if (item is Map && item['type'] == 'message')
                    for (final part in item['content'] as List)
                      if (part is Map && part['type'] == 'output_text')
                        part['text'],
              ];
              File(liveProof!)
                  .writeAsStringSync(jsonEncode({'requests': requests}));
              return response;
            });
            final service = desktop.noteSuggestions;
            final finished = Completer<void>();
            var started = false;
            void changed() {
              started |= service.running;
              if (started && !service.running && !finished.isCompleted) {
                finished.complete();
              }
            }

            service.addListener(changed);
            try {
              await http.runWithClient(() async {
                await tester.tap(suggest);
                await finished.future.timeout(const Duration(seconds: 65));
              }, () => client);
            } finally {
              service.removeListener(changed);
              client.close();
              transport?.close();
            }
          });
          await tester.pumpAndSettle();
          expect(find.text(_wording), findsOneWidget);
          expect(find.text('Transcript context'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(AlertDialog).last,
              matching: find.text(_context),
            ),
            findsOneWidget,
          );
          expect(
            desktop.notes.readNote(original.link)?.revision,
            original.revision,
          );
        }

        await suggestWording();
        if (screenshot case final path?) {
          await tester.runAsync(() async {
            final render =
                boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await render.toImage();
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            File(path).writeAsBytesSync(bytes.buffer.asUint8List());
            image.dispose();
          });
        }
        if (!live) {
          await tester.tap(find.text('Keep original'));
          await tester.pumpAndSettle();
          expect(desktop.notes.readNote(original.link)?.text, _raw);
          await openReview();
          await suggestWording();
          await tester.tap(find.text('Edit'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.widgetWithText(TextField, 'Edit suggestion'),
            '$_wording (tentative)',
          );
        }
        await tester.runAsync(() async {
          await tester.tap(find.text(live ? 'Accept' : 'Accept edit'));
          final watch = Stopwatch()..start();
          while (desktop.noteSuggestions.running ||
              desktop.notes.readNote(original.link)?.revision ==
                  original.revision) {
            if (watch.elapsed > const Duration(seconds: 8)) {
              fail('No accepted note revision was saved.');
            }
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
        });
        await tester.pumpAndSettle();
        final revised = desktop.notes.readNote(original.link)!;
        final expected = live ? _wording : '$_wording (tentative)';
        expect(revised.text, expected);
        expect(revised.author, 'user');
        expect(revised.citation?.toJson(), original.citation?.toJson());
        expect(
          desktop.notes.suggestionContext(revised).single.sourceId,
          'selected-segment',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await desktop.close();
          desktop = await DesktopController.open(workspace);
          expect(desktop.noteSuggestions.enabled, isFalse);
          expect(desktop.notes.readNote(original.link)?.text, expected);
          final db = sqlite3.open(
            '${workspace.path}/meeting-notes.sqlite',
            mode: OpenMode.readOnly,
          );
          try {
            final step = db.select(
              'SELECT previous_revision, previous_body FROM note_suggestion_revisions WHERE revision=?',
              [revised.revision],
            ).single;
            expect(step['previous_revision'], original.revision);
            expect(step['previous_body'], _raw);
          } finally {
            db.close();
          }
          if (live) {
            File(liveProof!).writeAsStringSync(
              const JsonEncoder.withIndent('  ').convert({
                'passed': true,
                'requests': requests,
                'original': _raw,
                'accepted': expected,
                'author': revised.author,
                'anchor': revised.citation?.toJson(),
                'context': desktop.notes
                    .suggestionContext(revised)
                    .map((ref) => ref.toJson())
                    .toList(),
                'after_reopen_consent': desktop.noteSuggestions.enabled,
              }),
            );
          }
        });
      },
    );
  }

  test('retained recording mark waits for nearby final transcript and rejects stale acceptance', () async {
    final workspace = await Directory.systemTemp.createTemp('agp-notes-late-');
    var desktop = await DesktopController.open(workspace);
    addTearDown(() async {
      await desktop.close();
      await workspace.delete(recursive: true);
    });
    desktop.configure(offlineProvider());
    final link = (meetingId: _meetingId, noteId: 'recorded-note');
    desktop.notes.startCapture(_meetingId, _meeting().startedAt);
    desktop.notes.addUser(
      _meetingId,
      link.noteId,
      '  $_raw  ',
      anchor: const RecordingNoteAnchor('first', 'microphone', 96000, 48000),
    );
    expect(desktop.notes.readNote(link)?.text, '  $_raw  ');
    final service = desktop.noteSuggestions;
    var sent = 0;
    final client = MockClient((request) async {
      sent++;
      final body = jsonDecode(request.body) as Map;
      final payload = jsonDecode(
        ((body['input'] as List).last as Map)['content'] as String,
      ) as Map;
      expect(payload['nearby_transcript'], [
        {'id': 0, 'text': _context},
      ]);
      final text = payload['saved_note'] as String;
      return _reply(text.replaceFirst('Fri', 'Friday'));
    });
    addTearDown(client.close);
    await expectLater(service.request(link, client: client), throwsStateError);
    service.consent(true);
    expect(await service.request(link, client: client), isNull);
    desktop.notes.finishEpoch(_meetingId, 'first', {'microphone': 144000});
    await _timed(desktop, 'loopback', text: 'Other track.');
    await _timed(desktop, 'microphone', epoch: 'second', text: 'Other epoch.');
    await _timed(desktop, 'microphone', finalized: false, text: 'Unfinished.');
    await _timed(
      desktop,
      'microphone',
      start: 60000,
      end: 62500,
      text: 'Far away.',
    );
    expect(await service.request(link, client: client), isNull);
    expect(sent, 0);
    await _timed(desktop, 'microphone', start: 2000);
    final first = (await service.request(link, client: client))!;
    expect(first.wording, '  $_wording  ');
    service.consent(false);
    service.consent(true);
    await expectLater(service.accept(first), throwsStateError);
    final second = (await service.request(link, client: client))!;
    desktop.notes.edit(_meetingId, link.noteId, 'Sam check Fri?? ask Mira');
    await expectLater(service.accept(second), throwsStateError);
    final third = (await service.request(link, client: client))!;
    await desktop.memory.setPolicyVersion(third.policy, third.policy + 1);
    await expectLater(service.accept(third), throwsStateError);
    final beforeRestart = (await service.request(link, client: client))!;
    await desktop.close();
    desktop = await DesktopController.open(workspace);
    desktop.configure(offlineProvider());
    expect(desktop.noteSuggestions.enabled, isFalse);
    desktop.noteSuggestions.consent(true);
    await expectLater(
      desktop.noteSuggestions.accept(beforeRestart),
      throwsStateError,
    );
    final fourth = (await desktop.noteSuggestions.request(
      link,
      client: client,
    ))!;
    desktop.notes.delete(_meetingId, link.noteId);
    await expectLater(desktop.noteSuggestions.accept(fourth), throwsStateError);
    expect(desktop.notes.readNote(link), isNull);
    expect(sent, 5);
  });

  test(
    'revoking session permission discards an in-flight suggestion',
    () async {
      final workspace = await Directory.systemTemp.createTemp(
        'agp-note-revoke-',
      );
      final desktop = await DesktopController.open(workspace);
      addTearDown(() async {
        await desktop.close();
        await workspace.delete(recursive: true);
      });
      desktop.configure(offlineProvider());
      await _timed(desktop, 'microphone');
      final notes = desktop.notes;
      notes.startCapture(_meetingId, _meeting().startedAt);
      notes.addUser(
        _meetingId,
        'note',
        _raw,
        anchor: const RecordingNoteAnchor('first', 'microphone', 96000, 48000),
      );
      notes.finishEpoch(_meetingId, 'first', {'microphone': 144000});
      const link = (meetingId: _meetingId, noteId: 'note');
      final original = notes.readNote(link)!;
      final service = desktop.noteSuggestions..consent(true);
      final started = Completer<void>();
      final response = Completer<http.Response>();
      final client = MockClient((_) {
        started.complete();
        return response.future;
      });
      addTearDown(client.close);
      final result = expectLater(
        service.request(link, client: client),
        throwsStateError,
      );
      await started.future.timeout(const Duration(seconds: 10));
      service.consent(false);
      response.complete(_reply());
      await result;
      expect(notes.readNote(link)?.revision, original.revision);
      expect(notes.readNote(link)?.text, _raw);
    },
  );

  test('suggestions use a non-OpenAI route and its model', () async {
    final workspace = await Directory.systemTemp.createTemp('agp-note-route-');
    final desktop = await DesktopController.open(workspace);
    addTearDown(() async {
      await desktop.close();
      await workspace.delete(recursive: true);
    });
    final service = desktop.noteSuggestions;
    expect(service.available, isFalse);
    expect(
      () => service.consent(true),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Connect a provider to enable note suggestions.',
        ),
      ),
    );
    desktop.configure(
      SessionProvider(
        LiveProvider.openrouter,
        'offline/note-fixture',
        'sk-or-v1-agp-offline-note-suggestion',
        upstream: 'offline',
      ),
    );
    expect(service.available, isTrue);
    expect(service.destination, contains('OpenRouter'));
    await _timed(desktop, 'microphone');
    final notes = desktop.notes;
    notes.startCapture(_meetingId, _meeting().startedAt);
    notes.addUser(
      _meetingId,
      'note',
      _raw,
      anchor: const RecordingNoteAnchor('first', 'microphone', 96000, 48000),
    );
    notes.finishEpoch(_meetingId, 'first', {'microphone': 144000});
    final requests = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      expect(
        request.url.toString(),
        'https://openrouter.ai/api/v1/chat/completions',
      );
      requests.add(jsonDecode(request.body) as Map<String, dynamic>);
      final suggestion = jsonEncode({
        'wording': _wording,
        'context': [0],
        'interpretations': <Object?>[],
      });
      return http.Response(
        jsonEncode({
          'model': 'offline/note-fixture',
          'choices': [
            {
              'finish_reason': 'stop',
              'message': {
                'role': 'assistant',
                'content': '```json\n$suggestion\n```',
              },
            },
          ],
        }),
        200,
      );
    });
    addTearDown(client.close);
    service.consent(true);
    final proposal = await service.request((
      meetingId: _meetingId,
      noteId: 'note',
    ), client: client);
    expect(requests.single['model'], 'offline/note-fixture');
    expect(requests.single['max_tokens'], 512);
    expect(proposal!.wording, _wording);
    expect(proposal.context.single.text, _context);
  });

  test(
    'the note suggestion model is its own setting, kept across restarts',
    () async {
      final workspace = await Directory.systemTemp.createTemp(
        'agp-note-model-',
      );
      final keyring = ControlledKeyring();
      var desktop = await DesktopController.open(
        workspace,
        providerKeyring: keyring,
      );
      addTearDown(() async {
        await desktop.close();
        await workspace.delete(recursive: true);
      });
      desktop.configure(offlineProvider());
      // Unset, it follows the memory model, which follows chat.
      expect(
        desktop.providerForRole(ProviderRole.noteSuggestions),
        same(desktop.providerForRole(ProviderRole.memory)),
      );
      await desktop.saveProviderProfile(
        name: 'Notes',
        provider: LiveProvider.openrouter,
        model: '',
        keyChange: ProfileKeyChange.remember,
        key: 'sk-or-v1-agp-offline-note-model',
        authorizeForSession: true,
      );
      final route = (
        connectionId: desktop.providerProfiles.single.id,
        model: 'offline/note-model',
        upstream: 'offline',
      );
      desktop.noteSuggestions.consent(true);
      await desktop.assignProviderRole(ProviderRole.noteSuggestions, route);
      // A different destination needs fresh consent.
      expect(desktop.noteSuggestions.enabled, isFalse);
      expect(
        desktop.noteSuggestions.destination,
        contains('offline/note-model'),
      );
      expect(
        desktop.providerForRole(ProviderRole.memory)?.modelId,
        'explicit-model-id',
      );

      await desktop.close();
      desktop = await DesktopController.open(
        workspace,
        providerKeyring: keyring,
      );
      expect(desktop.providerRoute(ProviderRole.noteSuggestions), route);
      await desktop.authorizeConnection(route.connectionId);
      expect(
        desktop.providerForRole(ProviderRole.noteSuggestions)?.modelId,
        'offline/note-model',
      );
      expect(desktop.noteSuggestions.available, isTrue);
    },
  );
}

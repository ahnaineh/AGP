import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_notes.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';

import 'support/personal_memory_fixture.dart' as seed;

typedef _Json = Map<String, dynamic>;

class _RealHttp extends HttpOverrides {}

void main() {
  final env = Platform.environment;
  final path = env['AGP_PERSONAL_TERRA_FIXTURE'];
  final out = env['AGP_PERSONAL_TERRA_OUTPUT'];
  final keyFile = env['AGP_PERSONAL_TERRA_CREDENTIAL_FILE'];
  final effort = env['AGP_PERSONAL_TERRA_EFFORT'];
  if (path == null || out == null || keyFile == null) {
    test('live personal-memory acceptance is opt-in', () {}, skip: true);
    return;
  }
  if (effort != 'low' && effort != 'medium') throw StateError('Invalid effort');
  final fixture = jsonDecode(File(path).readAsStringSync()) as _Json;

  testWidgets('Terra $effort personal memory through Desktop Send', (
    tester,
  ) async {
    final trace = File('$out/trace.jsonl');
    expect(trace.existsSync(), isFalse);
    void log(_Json row) =>
        trace.writeAsStringSync('${jsonEncode(row)}\n', mode: FileMode.append);
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late final Directory workspace;
    late DesktopController desktop;
    var closed = false;
    const noteLink = (meetingId: 'synthetic-note', noteId: 'prototype-review');
    void connect() {
      desktop.configure(
        SessionProvider(
          LiveProvider.openai,
          'gpt-6.1-terra',
          'synthetic-placeholder',
        ),
      );
      desktop.setPersonalMemoryEnabled(true);
    }

    Future<List<_Json>> entries() async {
      final users = {
        for (final event in await desktop.chat.replay(
          branchId: DesktopController.branch,
        ))
          if (event.data case final UserSubmitted user) user.submissionId: user,
      };
      return [
        for (final entry in desktop.personalMemory.entries().reversed)
          {
            ...entry.toContext(),
            'id': entry.id,
            'key': entry.key,
            'status': entry.status.name,
            'supersedes': entry.supersedes,
            'sources': [
              for (final source in desktop.personalMemory.sources(entry.id))
                {
                  'quote': source.quote,
                  'start_utf16': source.start,
                  'end_utf16': source.start + source.quote.length,
                  'submission_id': source.submissionId,
                  'exact': _matchesSource(
                    users[source.submissionId],
                    source.start,
                    source.quote,
                  ),
                },
            ],
          },
      ];
    }

    await tester.runAsync(() async {
      workspace = await Directory(out).createTemp('desktop-');
      desktop = await DesktopController.open(workspace);
      if (fixture['seeds'] case final List<Object?> seeds) {
        desktop.configure(
          SessionProvider(LiveProvider.openai, seed.model, seed.secret),
        );
        desktop.setPersonalMemoryEnabled(true);
        for (final item in seeds.cast<_Json>()) {
          final quote = item['text'] as String;
          final client = seed.scripted(LiveProvider.openai, [
            (_, _) => seed.noAnswerEvidence,
            (_, _) => seed.proposals([
              {
                'scope': item['scope'],
                'label': item['label'],
                'key': item['key'],
                'title': item['title'],
                'statement': item['statement'],
                'quote': quote,
                'replaces': null,
              },
            ]),
          ]);
          try {
            await desktop.ask(quote, client: client);
            expect(desktop.personalMemoryError, isNull);
          } finally {
            client.close();
          }
        }
        expect(await entries(), hasLength(seeds.length));
      }
      if (fixture['initialNote'] case final String initial) {
        final started = DateTime.utc(2032);
        desktop.notes.startCapture(noteLink.meetingId, started);
        desktop.notes.addUser(
          noteLink.meetingId,
          noteLink.noteId,
          initial,
          anchor: const RecordingNoteAnchor(
            'initial',
            'microphone',
            96000,
            48000,
          ),
        );
        desktop.notes.finishEpoch(noteLink.meetingId, 'initial', {
          'microphone': 144000,
        });
        desktop.notes.endCapture(
          noteLink.meetingId,
          1,
          3000,
          interrupted: false,
        );
        await desktop.refresh();
      }
      connect();
      log({
        'phase': 'initialized',
        'entries': await entries(),
        'effort': effort,
      });
    });
    addTearDown(() async {
      if (!closed) await tester.runAsync(desktop.close);
    });
    Future<void> mount() => tester.pumpWidget(AgpApp(controller: desktop));
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await mount();

    final key = File(keyFile).readAsStringSync().trim();
    final endpoint = Uri.parse('https://api.openai.com/v1/responses');
    final transport = IOClient(_RealHttp().createHttpClient(null));
    addTearDown(transport.close);
    var admissions = 0;
    var attempts = 0;
    final holdout = fixture.containsKey('seeds');
    final cap = holdout ? 5 : 32;
    final skip = env['AGP_PERSONAL_TERRA_SKIP_DEV_PARAPHRASE'] == '1';
    for (final step in (fixture['steps'] as List).cast<_Json>()) {
      final id = step['id'] as String;
      if (skip && id == 'paraphrase-dev') continue;
      if (step['prompt'] case final String prompt) {
        await tester.enterText(
          find.widgetWithText(TextField, 'Ask a question or follow up'),
          prompt,
        );
        await tester.pump();
        await tester.runAsync(() async {
          final before = await entries();
          final count = desktop.turns.length;
          final revision = desktop.personalMemory.revision;
          final clock = Stopwatch()..start();
          final callsBefore = admissions;
          var providerFailed = false;
          final client = MockClient((incoming) async {
            final attempt = ++attempts;
            final payload = jsonDecode(incoming.body) as _Json;
            final tokens = payload['max_output_tokens'];
            if (incoming.url != endpoint ||
                payload['model'] != 'gpt-6.1-terra' ||
                payload['store'] != false ||
                (tokens != 2048 && tokens != 1600) ||
                admissions >= cap ||
                admissions - callsBefore >= 5) {
              log({'phase': 'blocked', 'step': id, 'attempt': attempt});
              throw StateError('Unapproved personal-memory dispatch');
            }
            payload['reasoning'] = {
              ...?payload['reasoning'] as Map<String, dynamic>?,
              'effort': effort,
            };
            final admission = ++admissions;
            log({
              'phase': 'admitted',
              'step': id,
              'attempt': attempt,
              'admission': admission,
              'use': tokens == 1600 ? 'extraction' : 'reply',
              'max_output_tokens': tokens,
              'input': [
                for (final item in (payload['input'] as List).cast<_Json>())
                  if (item['type'] != 'reasoning' && item['role'] != 'system')
                    item,
              ],
            });
            try {
              final request = http.Request('POST', endpoint)
                ..followRedirects = false
                ..headers['content-type'] = 'application/json'
                ..headers['authorization'] = 'Bearer $key'
                ..body = jsonEncode(payload);
              final response = await http.Response.fromStream(
                await transport.send(request),
              );
              final wire = jsonDecode(response.body) as _Json;
              providerFailed = response.statusCode != 200;
              log({
                'phase': 'response',
                'step': id,
                'admission': admission,
                'http': response.statusCode,
                'status': wire['status'],
                'error': (wire['error'] as _Json?)?['code'],
                'model': wire['model'],
                'usage': wire['usage'],
                'output': [
                  for (final item
                      in (wire['output'] as List? ?? []).cast<_Json>())
                    if (item['type'] == 'message' ||
                        item['type'] == 'function_call')
                      item,
                ],
              });
              return response;
            } catch (error) {
              providerFailed = true;
              log({
                'phase': 'transport_error',
                'step': id,
                'admission': admission,
                'type': '${error.runtimeType}',
              });
              rethrow;
            }
          });
          try {
            await http.runWithClient(() async {
              await tester.tap(find.widgetWithText(FilledButton, 'Send'));
              while (desktop.providerBusy || desktop.turns.length <= count) {
                if (clock.elapsed > const Duration(seconds: 100)) {
                  throw StateError('Desktop Send did not settle at $id');
                }
                await Future<void>.delayed(const Duration(milliseconds: 30));
              }
            }, () => client);
          } finally {
            client.close();
          }
          final turn = desktop.turns.last;
          final after = await entries();
          log({
            'phase': 'step',
            'step': id,
            'prompt': prompt,
            'status': turn.status.name,
            'reason': turn.reason,
            'answer': turn.answer,
            'learning_error': desktop.personalMemoryError,
            'calls': admissions - callsBefore,
            'memory_revision_before': revision,
            'memory_revision_after': desktop.personalMemory.revision,
            'entries': after,
            'entries_unchanged': jsonEncode(before) == jsonEncode(after),
            if (id == 'note') 'note': desktop.notes.readNote(noteLink)?.text,
            'elapsed_ms': clock.elapsedMilliseconds,
          });
          if (providerFailed) {
            throw StateError('Stopped after a failed live attempt at $id');
          }
        });
        await tester.pumpAndSettle();
      } else if (id.startsWith('restart')) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          final before = await entries();
          await desktop.close();
          closed = true;
          desktop = await DesktopController.open(workspace);
          closed = false;
          final after = await entries();
          log({
            'phase': 'step',
            'step': id,
            'entries': after,
            'entries_unchanged': jsonEncode(before) == jsonEncode(after),
            'session_reset':
                !desktop.personalMemoryEnabled && desktop.configuration == null,
          });
          connect();
        });
        await mount();
      } else if (id == 'forget') {
        final project = fixture['project'];
        final matching = desktop.personalMemory.entries().where(
          (entry) =>
              entry.label == project && entry.status.name != 'superseded',
        );
        final beforeTurns = desktop.turns.length;
        if (matching.isNotEmpty) {
          final target = matching.first;
          await tap(find.text('Settings'));
          await tap(find.text('Memory & notes'));
          final tile = find
              .descendant(
                of: find.byKey(ValueKey(target.subjectId)),
                matching: find.byType(ExpansionTile),
              )
              .first;
          await tap(tile);
          await tap(find.descendant(of: tile, matching: find.text('Forget')));
          await tap(find.text('Forget subject'));
          await tap(find.text('Close').last);
          await tap(find.text('Close').last);
        }
        await tester.runAsync(() async {
          log({
            'phase': 'step',
            'step': id,
            'entries': await entries(),
            'used_ui': matching.isNotEmpty,
            'turns_remain': desktop.turns.length == beforeTurns,
          });
        });
      }
      if (effort == 'medium' && fixture['mediumStopAfter'] == id) break;
    }
    log({'phase': 'finished', 'attempts': attempts, 'admissions': admissions});
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 12)));
}

bool _matchesSource(UserSubmitted? user, int start, String quote) =>
    user != null &&
    start >= 0 &&
    start + quote.length <= user.text.length &&
    user.text.substring(start, start + quote.length) == quote;

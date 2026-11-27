import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_openrouter.dart';
import 'package:agp/desktop_provider_dialog.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/desktop_workspace.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_media/agp_media.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

const key = 'synthetic-router-key';
const routing = {
  'only': ['example/region'],
  'allow_fallbacks': false,
  'require_parameters': true,
};

http.Response jsonResponse(Object value, [int status = 200]) =>
    http.Response(jsonEncode(value), status);

Map<String, Object?> chatReply(Map<String, dynamic> body, String text) => {
  'model': body['model'],
  'choices': [
    {
      'finish_reason': 'stop',
      'message': {'role': 'assistant', 'content': text},
    },
  ],
};

void main() {
  late Directory work;
  late DesktopController c;
  late ControlledKeyring keyring;

  Future<void> open() async {
    c = await DesktopController.open(work, providerKeyring: keyring);
  }

  Future<String> addRouter({bool remember = false}) async {
    await c.saveProviderProfile(
      name: 'Work OpenRouter',
      provider: LiveProvider.openrouter,
      model: '',
      key: remember ? key : '',
      keyChange: remember ? ProfileKeyChange.remember : ProfileKeyChange.keep,
    );
    final id = c.providerProfiles.last.id;
    await c.authorizeConnection(id, sessionKey: remember ? null : key);
    return id;
  }

  ProviderRoute route(String id, String model) =>
      (connectionId: id, model: model, upstream: 'example/region');

  setUp(() async {
    work = await Directory.systemTemp.createTemp('agp-shared-connections-');
    keyring = ControlledKeyring();
    await open();
  });

  tearDown(() async {
    await c.close();
    await work.delete(recursive: true);
  });

  test(
    'speech credentials migrate by reference and require unlock after restart',
    () async {
      const slot = 'transcription-0000000000000000000000000000000d';
      keyring.items[slot] = 'synthetic-deepgram-secret';
      final config = File('${work.path}/transcription-profiles-v1.json');
      await config.writeAsString(
        jsonEncode({
          'version': 1,
          'selected': 'deepgram',
          'profiles': [
            {
              'provider': 'deepgram',
              'model': 'nova-3',
              'language': 'bilingual',
              'python': '',
              'whisper': '',
              'diarizer': '',
              'slot': slot,
              'remembered': true,
            },
          ],
        }),
      );
      var speech = DesktopSpeechProfiles(work, keyring: keyring);
      await speech.load();
      await speech.migrateCredentials(c);
      speech.bindConnections(c);
      final id = c.providerProfiles.single.id;
      expect(c.providerProfiles.single.provider, LiveProvider.deepgram);
      expect(c.providerProfiles.single.remembersKey, isTrue);
      expect(c.providerRoute(ProviderRole.transcription)?.connectionId, id);
      expect(c.configuredRoutes(ProviderRole.chat), isEmpty);
      expect(keyring.reads, 0);
      expect(speech.dispatch, SpeechDispatch.manual);
      expect(speech.ready(SpeechProvider.deepgram), isFalse);
      expect(
        speech.profile(SpeechProvider.deepgram).language,
        SpeechOption.bilingual,
      );
      expect(await config.readAsString(), isNot(contains(slot)));
      await c.authorizeConnection(id);
      expect(
        speech.keyFor(speech.profile(SpeechProvider.deepgram)),
        keyring.items[slot],
      );
      speech.setDispatch(SpeechDispatch.automatic);
      expect(speech.automatic?.profile.model, 'nova-3');
      speech.dispose();
      await c.close();
      await open();
      speech = DesktopSpeechProfiles(work, keyring: keyring);
      await speech.load();
      await speech.migrateCredentials(c);
      speech.bindConnections(c);
      expect(c.providerProfiles.single.id, id);
      expect(c.connectionAuthorized(id), isFalse);
      expect(speech.automatic, isNull);
      await c.assignProviderRole(ProviderRole.transcription, null);
      await c.deleteProviderProfile(id);
      expect(keyring.items, isEmpty);
      speech.dispose();
    },
  );

  test(
    'v1 slots migrate in place without rekeying or authorizing on restart',
    () async {
      await c.close();
      const slot = '11111111111111111111111111111111';
      const id = '22222222222222222222222222222222';
      keyring.items[slot] = 'SYNTHETIC-LEGACY';
      final file = File('${work.path}/provider-profiles-v1.json');
      await file.writeAsString(
        jsonEncode({
          'version': 1,
          'profiles': [
            {
              'id': id,
              'name': 'Legacy',
              'provider': 'openai',
              'model': 'fixture',
              'keyringId': slot,
            },
          ],
          'retiredKeyringIds': <String>[],
        }),
      );
      await open();
      expect(c.providerProfiles.single.modelId, 'fixture');
      await c.assignProviderRole(ProviderRole.chat, (
        connectionId: id,
        model: 'fixture',
        upstream: null,
      ));
      expect(c.configuration, isNull);
      expect(keyring.reads, 0);
      await c.authorizeConnection(id);
      expect(c.configuration?.modelId, 'fixture');
      expect(keyring.items.keys, [slot]);
      expect(jsonDecode(await file.readAsString())['version'], 2);
      expect(await file.readAsString(), isNot(contains('SYNTHETIC-LEGACY')));
      await c.close();
      await open();
      expect(c.providerRoute(ProviderRole.chat)?.connectionId, id);
      expect(c.configuration, isNull);
      expect(c.backgroundSynthesisEnabled, isFalse);
      expect(keyring.reads, 1);
    },
  );

  test(
    'Heads-up detection uses its authorized role and pinned upstream',
    () async {
      final chatId = await addRouter();
      await c.assignProviderRole(
        ProviderRole.chat,
        route(chatId, 'fixture/chat'),
      );
      await c.saveProviderProfile(
        name: 'Independent detector',
        provider: LiveProvider.openrouter,
        model: '',
        key: '',
        keyChange: ProfileKeyChange.keep,
      );
      final detectorId = c.providerProfiles.last.id;
      final models = <String>[];
      const speech = 'I will send the agenda.';
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://openrouter.ai/api/v1/chat/completions',
        );
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final model = body['model'] as String;
        models.add(model);
        if (model == 'fixture/heads-up') {
          expect(request.headers['authorization'], 'Bearer detector-key');
          expect(body['provider'], {
            ...routing,
            'only': ['detector/upstream'],
          });
        } else {
          expect(request.headers['authorization'], 'Bearer $key');
          expect(body['provider'], routing);
        }
        return jsonResponse(
          chatReply(
            body,
            jsonEncode({
              'items': [
                {
                  'kind': 'action',
                  'title': 'Send the agenda',
                  'item': null,
                  'sources': [
                    {'turn': 0, 'quote': speech},
                  ],
                },
              ],
            }),
          ),
        );
      });
      SessionProvider? resolve() => c.headsUpProvider;
      final detector = DesktopHeadsUp(
        work,
        connection: resolve,
        client: client,
      );
      addTearDown(detector.dispose);
      addTearDown(client.close);
      detector.setEnabled(true);
      Future<int> detect(String meeting) async {
        detector.acceptFinalizedTurns([
          (
            meetingId: meeting,
            track: 'microphone',
            epoch: 'initial',
            connection: 1,
            speaker: 'Speaker 1',
            startMs: 0,
            endMs: 900,
            text: speech,
          ),
        ]);
        await detector.drain();
        return detector.items(meeting).length;
      }

      expect(resolve(), same(c.configuration));
      expect(await detect('inherit'), 1);
      await c.assignProviderRole(ProviderRole.headsUp, (
        connectionId: detectorId,
        model: 'fixture/heads-up',
        upstream: 'detector/upstream',
      ));
      expect(resolve(), isNull);
      expect(await detect('locked'), 0);
      await c.authorizeConnection(detectorId, sessionKey: 'detector-key');
      expect(resolve(), same(resolve()));
      expect(await detect('override'), 1);
      await c.disconnectConnection(detectorId);
      expect(resolve(), isNull);
      expect(await detect('disconnected'), 0);
      await c.assignProviderRole(ProviderRole.headsUp, null);
      expect(await detect('inherit-again'), 1);
      expect(models, ['fixture/chat', 'fixture/heads-up', 'fixture/chat']);
    },
  );

  test(
    'chat tool loop, memory and compaction use their assigned models',
    () async {
      final id = await addRouter(remember: true);
      await c.assignProviderRole(ProviderRole.chat, route(id, 'fixture/chat'));
      expect(c.providerForRole(ProviderRole.headsUp)?.modelId, 'fixture/chat');
      expect(
        c.providerForRole(ProviderRole.compaction)?.modelId,
        'fixture/chat',
      );
      await c.assignProviderRole(
        ProviderRole.memory,
        route(id, 'fixture/memory'),
      );
      await c.assignProviderRole(
        ProviderRole.compaction,
        route(id, 'fixture/compact'),
      );
      await c.assignProviderRole(
        ProviderRole.headsUp,
        route(id, 'fixture/heads-up'),
      );
      expect(
        c.providerForRole(ProviderRole.headsUp)?.modelId,
        'fixture/heads-up',
      );
      expect(c.backgroundSynthesisEnabled, isFalse);
      expect(keyring.reads, 1);

      var toolIssued = false;
      var toolContinued = false;
      var compactions = 0;
      var synthesis = 0;
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://openrouter.ai/api/v1/chat/completions',
        );
        expect(request.headers['authorization'], 'Bearer $key');
        expect(request.followRedirects, isFalse);
        final wire = jsonDecode(request.body) as Map<String, dynamic>;
        expect(wire['provider'], routing);
        expect(wire.containsKey('models'), isFalse);
        final messages = wire['messages'] as List;
        if (request.body.contains('Write a short continuation note')) {
          expect(wire['model'], 'fixture/compact');
          expect(wire['tools'], isNull);
          compactions++;
          return jsonResponse(chatReply(wire, 'Synthetic chat summary.'));
        }
        if (wire['model'] == 'fixture/memory') {
          synthesis++;
          expect(wire['tools'], isNull);
          expect(request.body, contains('synthetic-planning-transcript'));
          return jsonResponse(
            chatReply(
              wire,
              jsonEncode({
                'blocks': [
                  {
                    'id': 'booking',
                    'heading': 'Telescope room',
                    'body': 'Jon will book the telescope room by Tuesday.',
                    'sources': [1],
                  },
                ],
              }),
            ),
          );
        }

        expect(wire['model'], 'fixture/chat');
        final tools = wire['tools'] as List? ?? const [];
        final readTool = tools
            .map((t) => t['function']['name'])
            .where((name) => name == 'memory_search')
            .firstOrNull;
        if (!toolIssued && readTool != null) {
          toolIssued = true;
          return jsonResponse({
            'model': wire['model'],
            'choices': [
              {
                'finish_reason': 'tool_calls',
                'message': {
                  'role': 'assistant',
                  'content': null,
                  'tool_calls': [
                    {
                      'id': 'fixture-call',
                      'type': 'function',
                      'function': {
                        'name': readTool,
                        'arguments': '{"query":"synthetic"}',
                      },
                    },
                  ],
                },
              },
            ],
          });
        }
        if (messages.any((row) => row['tool_call_id'] == 'fixture-call')) {
          expect(
            messages.any(
              (row) => row['tool_calls']?[0]['id'] == 'fixture-call',
            ),
            isTrue,
          );
          toolContinued = true;
        }
        return jsonResponse(
          chatReply(wire, '{"text":"Recorded.","evidence":[]}'),
        );
      });
      addTearDown(client.close);
      await c.seedSynthetic();
      await c.selectMeeting(c.meetings.single);
      final outcome = await c.synthesizeMeeting(
        'synthetic-planning',
        client: client,
      );
      expect(outcome.status, 'committed', reason: outcome.reason);
      expect(synthesis, 1);
      for (var i = 0; i < 24 && (compactions == 0 || !toolContinued); i++) {
        await c.ask(
          'Synthetic discussion $i. ${'Neutral planning detail. ' * 19}',
          client: client,
        );
        expect(
          c.turns.last.status,
          RunStatus.succeeded,
          reason: c.turns.last.reason,
        );
      }
      expect(toolIssued && toolContinued, isTrue);
      expect(compactions, greaterThan(0));
      c.setPersonalMemoryEnabled(true);
      expect(c.personalMemoryEnabled, isTrue);
      await c.disconnectConnection(id);
      expect(c.personalMemoryEnabled, isFalse);
    },
  );

  test(
    'a rejected OpenRouter route never uses another saved connection',
    () async {
      c.configure(
        SessionProvider(LiveProvider.openai, 'direct-fixture', 'synthetic'),
      );
      final id = await addRouter();
      await c.assignProviderRole(ProviderRole.chat, route(id, 'fixture/chat'));
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.url.host, 'openrouter.ai');
        expect(request.followRedirects, isFalse);
        return http.Response('', 401);
      });
      addTearDown(client.close);
      await c.ask('Synthetic rejected-route question.', client: client);
      expect(requests, 1);
      expect(c.turns.single.reason, 'provider_auth');
    },
  );

  test(
    'a disconnected override never falls back to the connected chat',
    () async {
      final id = await addRouter();
      await c.assignProviderRole(
        ProviderRole.headsUp,
        route(id, 'fixture/heads-up'),
      );
      c.configure(
        SessionProvider(LiveProvider.openai, 'direct-fixture', 'synthetic'),
      );
      await c.disconnectConnection(id);
      expect(c.configuration?.modelId, 'direct-fixture');
      expect(c.providerForRole(ProviderRole.headsUp), isNull);
      await c.assignProviderRole(ProviderRole.headsUp, null);
      expect(c.providerForRole(ProviderRole.headsUp), same(c.configuration));
    },
  );

  test(
    'shared transcription route is manual and the wire requires timed speakers',
    () async {
      final id = await addRouter();
      final speech = DesktopSpeechProfiles(work)..bindConnections(c);
      addTearDown(speech.dispose);
      await c.assignProviderRole(
        ProviderRole.transcription,
        route(id, 'fixture/stt'),
      );
      expect(speech.batchProvider, SpeechProvider.openrouter);
      expect(speech.automatic, isNull);
      expect(
        () => speech.setDispatch(SpeechDispatch.automatic),
        throwsA(isA<SpeechFailure>()),
      );
      const capture = 'capture-1795000000000000-a1';
      final media = Directory('${work.path}/router-audio');
      final library = await MediaLibrary.open(libraryRoot: media);
      addTearDown(library.close);
      final writer = await library.begin(
        SegmentSpec(
          sessionId: capture,
          trackId: 'playbackStream',
          epochId: 'initial',
          segmentId: 'part-1',
          relativePath: '$capture/playbackStream/part-1.wav',
          format: PcmFormat(sampleRate: 16000, channels: 1),
          maxFrames: 16000,
          startFrame: 0,
        ),
      );
      await writer.write(Uint8List(32000));
      await writer.finalize();
      var requests = 0;
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://openrouter.ai/api/v1/audio/transcriptions',
        );
        expect(request.headers['authorization'], 'Bearer $key');
        expect(request.followRedirects, isFalse);
        final wire = jsonDecode(request.body) as Map<String, dynamic>;
        expect(wire['model'], 'fixture/stt');
        expect(wire['provider'], routing);
        expect(wire['response_format'], 'verbose_json');
        expect(wire['diarize'], isTrue);
        final audio = base64Decode(wire['input_audio']['data'] as String);
        expect(ascii.decode(audio.sublist(0, 4)), 'RIFF');
        expect(ascii.decode(audio.sublist(8, 12)), 'WAVE');
        return jsonResponse({
          'text': 'Hello again',
          'words': [
            {'word': 'Hello', 'start': 0, 'end': 0.2, 'speaker': 0},
            {
              'word': 'again',
              'start': 0.2,
              'end': 0.4,
              if (++requests == 2) 'speaker_label': 'Speaker B',
            },
          ],
        });
      });
      addTearDown(client.close);
      final run = DesktopSpeechRun(
        profiles: speech,
        routerClient: client,
        memory: c.memory,
        mediaRoot: media,
        inspectMedia: library.reconcileCatalog,
        save: c.withFinalizedSourceBatch,
        onSaved: (_, _, _) async {},
      );
      addTearDown(run.dispose);
      final profile = speech.profile(SpeechProvider.openrouter);
      final current = speech.routerSession!;
      await expectLater(
        run.batch(capture, profile),
        throwsA(isA<SpeechFailure>()),
      );
      expect(requests, 0);
      await expectLater(
        run.batch(capture, profile, approvedRouter: current),
        throwsA(isA<SpeechFailure>()),
      );
      expect(await c.memory.findSources('Hello'), isEmpty);
      await run.batch(capture, profile, approvedRouter: current);
      await run.batch(capture, profile, approvedRouter: current);
      expect(
        (await c.memory.findSources('Hello')).single.input.speakerLabel,
        'Speaker 1',
      );
      expect(
        (await c.memory.findSources('again')).single.input.speakerLabel,
        'Speaker 2',
      );
      expect(requests, 2);
      await c.disconnectConnection(id);
      expect(speech.batchProvider, SpeechProvider.openrouter);
      expect(speech.routerSession, isNull);
    },
  );

  testWidgets('changing a connection to speech resets its model editor', (
    tester,
  ) async {
    await tester.runAsync(
      () => c.saveProviderProfile(
        name: 'Unassigned',
        provider: LiveProvider.openai,
        model: '',
        keyChange: ProfileKeyChange.keep,
        key: '',
      ),
    );
    final id = c.providerProfiles.single.id;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: c,
              builder: (_, _) => ConnectionsPanel(c),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Models (0)'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Model ID'),
      'chat-draft',
    );
    await tester.runAsync(
      () => c.saveProviderProfile(
        id: id,
        name: 'Unassigned',
        provider: LiveProvider.deepgram,
        model: '',
        keyChange: ProfileKeyChange.keep,
        key: '',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Models (0)'));
    await tester.pumpAndSettle();
    final models = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Speech model',
    );
    tester.widget<DropdownButtonFormField<String>>(models).onChanged!('nova-3');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save model'));
    await tester.tap(find.text('Save model'));
    for (
      var frame = 0;
      frame < 100 && c.providerProfiles.single.models.isEmpty;
      frame++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(c.providerProfiles.single.models.single, (
      id: 'nova-3',
      upstream: null,
      capability: ModelCapability.speech,
    ));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Settings shows shared connection and advanced inheritance', (
    tester,
  ) async {
    const frame = ValueKey('settings-frame');
    final id = (await tester.runAsync(() async {
      final id = await addRouter(remember: true);
      await c.assignProviderRole(ProviderRole.chat, route(id, 'fixture/chat'));
      await c.assignProviderRole(
        ProviderRole.memory,
        route(id, 'fixture/memory'),
      );
      return id;
    }))!;
    tester.view.physicalSize = const Size(1200, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await loadEvidenceFonts(tester);
    await tester.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: AgpApp(controller: c),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
    }

    await tap('Settings');
    await tap('Connections');
    expect(find.text('Work OpenRouter'), findsOneWidget);
    expect(find.text('Key available for this session'), findsOneWidget);
    await captureEvidence(tester, frame, 'connections');
    await tap('Advanced');
    await tap('Model overrides');
    expect(find.text('Heads-up'), findsOneWidget);
    expect(c.providerForRole(ProviderRole.headsUp)?.modelId, 'fixture/chat');
    await captureEvidence(tester, frame, 'model-overrides');
    await tap('Connections');
    await tap('Disconnect');
    expect(c.connectionAuthorized(id), isFalse);
    expect(c.configuration, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'OpenRouter discovery filters and searches, then selects one upstream',
    (tester) async {
      const frame = ValueKey('discovery-frame');
      final id = (await tester.runAsync(() => addRouter()))!;
      final fake = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.host, 'openrouter.ai');
        expect(request.headers['authorization'], 'Bearer $key');
        expect(request.followRedirects, isFalse);
        expect(request.body, isEmpty);
        final endpoints = request.url.path.endsWith('/endpoints');
        expect(
          request.url.toString(),
          endpoints
              ? 'https://openrouter.ai/api/v1/models/fixture/chat/endpoints'
              : 'https://openrouter.ai/api/v1/models?output_modalities=${request.url.queryParameters['output_modalities']}',
        );
        return jsonResponse(
          endpoints
              ? {
                  'data': {
                    'endpoints': [
                      {
                        'tag': 'example/region',
                        'name': 'Example Region',
                        'supported_parameters': ['tools'],
                      },
                      {
                        'tag': 'bare',
                        'name': 'Bare Endpoint',
                        'supported_parameters': <String>[],
                      },
                    ],
                  },
                }
              : {
                  'data': [
                    {
                      'id': 'fixture/chat',
                      'name': 'Synthetic Chat Model',
                      'supported_parameters': ['tools'],
                    },
                    {
                      'id': 'fixture/other',
                      'name': 'Other Tool Model',
                      'supported_parameters': ['tools'],
                    },
                    {
                      'id': 'fixture/base',
                      'name': 'Text Only Model',
                      'supported_parameters': ['temperature'],
                    },
                  ],
                },
        );
      });
      addTearDown(fake.close);
      tester.view.physicalSize = const Size(900, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await loadEvidenceFonts(tester);
      await tester.pumpWidget(
        RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: workspaceTheme(Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(32),
                child: ListenableBuilder(
                  listenable: c,
                  builder: (_, _) => ConnectionsPanel(
                    c,
                    catalogClient: (credential) =>
                        OpenRouterCatalog(credential, client: fake),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Models (0)'));
      await tester.pumpAndSettle();

      Future<void> tapWithIo(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        for (var frame = 0; frame < 200; frame++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
          if (find.text('Working…').evaluate().isEmpty) break;
        }
        await tester.pumpAndSettle();
      }

      await tapWithIo(find.text('Refresh catalog'));
      expect(find.text('Text Only Model'), findsNothing);
      expect(find.text('Other Tool Model'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Search catalog'),
        'synthetic',
      );
      await tester.pumpAndSettle();
      expect(find.text('Other Tool Model'), findsNothing);
      await tapWithIo(find.text('Synthetic Chat Model'));
      await tester.tap(
        find.widgetWithText(DropdownButtonFormField<String>, 'Pinned upstream'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Bare Endpoint'), findsNothing);
      await tester.tap(find.text('Example Region · example/region').last);
      await tester.pumpAndSettle();
      await captureEvidence(tester, frame, 'openrouter-discovery');
      await tapWithIo(find.text('Save model'));
      expect(c.readyRoutes(ProviderRole.chat), [route(id, 'fixture/chat')]);
      expect(c.readyRoutes(ProviderRole.memory), [route(id, 'fixture/chat')]);
      await tester.runAsync(() async {
        final saved = c.readyRoutes(ProviderRole.chat).single;
        await c.assignProviderRole(ProviderRole.chat, saved);
        await c.assignProviderRole(ProviderRole.memory, saved);
      });
      await tester.pumpAndSettle();
      expect(
        c.providerForRole(ProviderRole.memory)?.upstream,
        'example/region',
      );
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> loadEvidenceFonts(WidgetTester tester) async {
  if (Platform.environment['AGP_SETTINGS_SCREENSHOTS'] == null) return;
  await tester.runAsync(() async {
    for (final (family, file) in [
      ('DejaVu Sans', 'DejaVuSans'),
      ('DejaVu Serif', 'DejaVuSerif'),
    ]) {
      final bytes = await File('/usr/share/fonts/truetype/dejavu/$file.ttf')
          .readAsBytes();
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
    final material = Platform.environment['AGP_SETTINGS_ICON_FONT'];
    if (material != null) {
      final bytes = await File(material).readAsBytes();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
}

Future<void> captureEvidence(
  WidgetTester tester,
  Key frame,
  String name,
) async {
  final output = Platform.environment['AGP_SETTINGS_SCREENSHOTS'];
  if (output == null) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(frame),
    );
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_provider_dialog.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

/// An OpenAI-compatible server on 127.0.0.1. `qwen3-8b` calls tools;
/// `gemma-2b` answers in text only.
class _FakeServer {
  _FakeServer._(this._server) {
    _server.listen(_handle);
  }
  static Future<_FakeServer> start() async =>
      _FakeServer._(await HttpServer.bind('127.0.0.1', 0));

  final HttpServer _server;
  String get base => 'http://127.0.0.1:${_server.port}/v1';

  Future<void> _handle(HttpRequest request) async {
    final text = await utf8.decodeStream(request);
    final response = request.response..headers.contentType = ContentType.json;
    if (request.uri.path == '/v1/models') {
      response.write(
        jsonEncode({
          'data': [
            {'id': 'qwen3-8b'},
            {'id': 'gemma-2b'},
          ],
        }),
      );
    } else if (request.uri.path == '/v1/chat/completions') {
      final body = jsonDecode(text) as Map<String, dynamic>;
      final tools = body['model'] == 'qwen3-8b';
      response.write(
        jsonEncode({
          'choices': [
            {
              'finish_reason': tools ? 'tool_calls' : 'stop',
              'message': {
                'role': 'assistant',
                if (tools)
                  'tool_calls': [
                    {
                      'id': 'call_1',
                      'type': 'function',
                      'function': {
                        'name': 'duo_ready',
                        'arguments': '{"ok":true}',
                      },
                    },
                  ]
                else
                  'content': 'ok',
              },
            },
          ],
        }),
      );
    } else {
      response.statusCode = 404;
    }
    await response.close();
  }

  Future<void> close() => _server.close(force: true);
}

class _ScreenshotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

const _screensEnv = 'AGP_COMPATIBLE_SCREENS';
const _surface = ValueKey('compatible-test-surface');

Future<void> _loadFonts(WidgetTester tester) => tester.runAsync(() async {
  Future<ByteData> read(String path) async =>
      ByteData.sublistView(File(path).readAsBytesSync());
  final lato = FontLoader('Lato');
  for (final weight in ['Regular', 'Semibold', 'Bold']) {
    lato.addFont(read('assets/fonts/Lato-$weight.ttf'));
  }
  await lato.load();
  final cache = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final icons = File(
    '${cache.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(read(icons.path))).load();
  }
});

Future<void> _capture(WidgetTester tester, String name) async {
  final dir = Platform.environment[_screensEnv];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject(find.byKey(_surface)) as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    image.dispose();
  });
}

/// Pumps real I/O until [done] holds; never waits on animations.
Future<void> _waitUntil(WidgetTester tester, bool Function() done) async {
  await tester.runAsync(() async {
    final clock = Stopwatch()..start();
    while (!done() && clock.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 50));
    }
  });
  expect(done(), isTrue);
}

/// The models editor ignores taps while it lists or saves the catalog.
bool _idle() => find.text('Working…').evaluate().isEmpty;

bool _tileEnabled(WidgetTester tester, String model) => tester
    .widgetList<ListTile>(
      find.ancestor(of: find.text(model), matching: find.byType(ListTile)),
    )
    .any((tile) => tile.enabled && tile.onTap != null);

bool _buttonEnabled(WidgetTester tester, String label) => tester
    .widgetList<TextButton>(
      find.ancestor(of: find.text(label), matching: find.byType(TextButton)),
    )
    .any((button) => button.onPressed != null);

void main() {
  if (Platform.environment[_screensEnv] != null) _ScreenshotBinding();
  late Directory work;
  late ControlledKeyring keyring;
  late DesktopController c;
  late _FakeServer server;
  HttpOverrides? overrides;

  setUp(() async {
    // Widget tests block real HTTP; these tests talk to a local fake server.
    overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    server = await _FakeServer.start();
    work = await Directory.systemTemp.createTemp('agp-compatible-');
    keyring = ControlledKeyring();
    c = await DesktopController.open(work, providerKeyring: keyring);
  });

  tearDown(() async {
    await c.close();
    await server.close();
    await work.delete(recursive: true);
    HttpOverrides.global = overrides;
  });

  Future<String> addServer(
    String name,
    String url, {
    String key = '',
    bool connect = true,
  }) async {
    await c.saveProviderProfile(
      name: name,
      provider: LiveProvider.openaiCompatible,
      model: '',
      keyChange: key.isEmpty
          ? ProfileKeyChange.keep
          : ProfileKeyChange.remember,
      key: key,
      authorizeForSession: connect,
      baseUrl: url,
    );
    return c.providerProfiles.last.id;
  }

  test(
    'changing the server address asks for background consent again',
    () async {
      final id = await addServer('Local server', server.base);
      final route = (
        connectionId: id,
        model: 'qwen3-8b',
        upstream: null as String?,
      );
      await c.assignProviderRole(ProviderRole.chat, route);
      c.enableBackgroundSynthesis(
        client: MockClient((_) async => fail('No provider request expected')),
      );
      await c.waitForBackgroundSynthesis();
      expect(c.backgroundSynthesisEnabled, isTrue);
      expect(c.backgroundSynthesisWaiting, isFalse);

      Future<void> moveTo(String url) => c.saveProviderProfile(
        id: id,
        name: 'Local server',
        provider: LiveProvider.openaiCompatible,
        model: '',
        keyChange: ProfileKeyChange.keep,
        key: '',
        authorizeForSession: true,
        baseUrl: url,
      );

      // Saving the same address keeps the consent.
      await moveTo(server.base);
      expect(c.backgroundSynthesisWaiting, isFalse);

      // Same connection, model and (empty) key, but a new destination.
      await moveTo('http://192.168.1.20:1234/v1');
      expect(c.connectionAuthorized(id), isTrue);
      expect(c.backgroundSynthesisWaiting, isTrue);

      // Moving back does not need consent again: it was given for that server.
      await moveTo(server.base);
      expect(c.backgroundSynthesisWaiting, isFalse);
    },
  );

  test('several servers persist, reconnect and serve every job', () async {
    final studio = await addServer('LM Studio', server.base);
    final llama = await addServer('llama.cpp', 'http://192.168.1.40:8080/v1');
    await c.setConnectionModels(studio, [
      (id: 'qwen3-8b', upstream: null, capability: ModelCapability.chat),
    ]);
    await c.setConnectionModels(llama, [
      (id: 'gemma-2b', upstream: null, capability: ModelCapability.text),
    ]);

    // A model without tools never appears as a Chat choice.
    expect(c.configuredRoutes(ProviderRole.chat).map((r) => r.model), [
      'qwen3-8b',
    ]);
    for (final role in [
      ProviderRole.memory,
      ProviderRole.noteSuggestions,
      ProviderRole.headsUp,
      ProviderRole.compaction,
    ]) {
      expect(
        c.configuredRoutes(role).map((r) => r.model),
        containsAll(['qwen3-8b', 'gemma-2b']),
        reason: role.name,
      );
    }

    await c.assignProviderRole(ProviderRole.chat, (
      connectionId: studio,
      model: 'qwen3-8b',
      upstream: null,
    ));
    for (final role in [
      ProviderRole.memory,
      ProviderRole.noteSuggestions,
      ProviderRole.headsUp,
    ]) {
      await c.assignProviderRole(role, (
        connectionId: llama,
        model: 'gemma-2b',
        upstream: null,
      ));
    }

    await c.close();
    c = await DesktopController.open(work, providerKeyring: keyring);
    final profiles = {for (final p in c.providerProfiles) p.name: p};
    expect(profiles['LM Studio']!.baseUrl, server.base);
    expect(profiles['llama.cpp']!.baseUrl, 'http://192.168.1.40:8080/v1');
    expect(c.connectionAuthorized(studio), isTrue);
    expect(c.connectionAuthorized(llama), isTrue);
    expect(
      c.providerForRole(ProviderRole.chat)!.credential.compatibleServer,
      Uri.parse(server.base),
    );
    for (final role in [
      ProviderRole.memory,
      ProviderRole.noteSuggestions,
      ProviderRole.headsUp,
    ]) {
      final session = c.providerForRole(role)!;
      expect(session.modelId, 'gemma-2b', reason: role.name);
      expect(
        session.credential.compatibleServer.toString(),
        'http://192.168.1.40:8080/v1',
      );
    }
  });

  test('plain http to the internet is refused with a clear reason', () async {
    await expectLater(
      addServer('Remote', 'http://models.example.com/v1'),
      throwsA(
        isA<ProviderProfileException>().having(
          (e) => e.message,
          'message',
          contains('Use https'),
        ),
      ),
    );
    expect(c.providerProfiles, isEmpty);
    final remote = await addServer(
      'Remote',
      'https://models.example.com/v1',
      key: 'remote-key',
    );
    expect(c.connectionCredential(remote)!.compatibleServer!.scheme, 'https');
    // A saved key is never sent to a new address without asking again.
    await expectLater(
      c.saveProviderProfile(
        id: remote,
        name: 'Remote',
        provider: LiveProvider.openaiCompatible,
        model: '',
        keyChange: ProfileKeyChange.keep,
        key: '',
        baseUrl: 'https://other.example.com/v1',
      ),
      throwsA(isA<ProviderProfileException>()),
    );
    expect(c.providerProfiles.single.baseUrl, 'https://models.example.com/v1');
  });

  testWidgets(
    'adds a server, lists models and explains a model without tools',
    (tester) async {
      await _loadFonts(tester);
      tester.view.physicalSize = const Size(760, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        RepaintBoundary(
          key: _surface,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAgpThemeData(
              tokens: AgpPalettes.warmEditorial.tokensFor(Brightness.light),
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: ListenableBuilder(
                  listenable: c,
                  builder: (_, _) => ConnectionsPanel(c),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Add connection'));
      await tester.pump();
      await tester.tap(find.text('OpenRouter').last);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('OpenAI-compatible server').last);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('LM Studio'), findsOneWidget);
      expect(find.text('llama.cpp'), findsOneWidget);
      expect(find.text('vLLM'), findsOneWidget);
      final address = find.widgetWithText(TextField, 'Server address');
      expect(
        tester.widget<TextField>(address).controller!.text,
        'http://127.0.0.1:1234/v1',
      );

      // The http/https rule shows while typing.
      await tester.enterText(address, 'http://models.example.com/v1');
      await tester.pump();
      expect(find.textContaining('Use https for a server'), findsOneWidget);
      await tester.tap(find.text('llama.cpp'));
      await tester.pump();
      expect(find.textContaining('Use https for a server'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextField, 'Connection name'),
        'LM Studio on this PC',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await _capture(tester, 'add-server');

      await tester.enterText(address, server.base);
      await tester.pump();
      await tester.tap(find.text('Save connection'));
      await _waitUntil(
        tester,
        () => find.text('List server models').evaluate().isNotEmpty,
      );
      final id = c.providerProfiles.single.id;
      expect(c.connectionAuthorized(id), isTrue);
      await _waitUntil(
        tester,
        () => find.text('gemma-2b').evaluate().isNotEmpty,
      );
      expect(find.text('qwen3-8b'), findsOneWidget);

      await _waitUntil(
        tester,
        () => _idle() && _tileEnabled(tester, 'qwen3-8b'),
      );
      await tester.ensureVisible(find.text('qwen3-8b'));
      await tester.pump();
      await tester.tap(find.text('qwen3-8b'));
      await tester.pump();
      await _waitUntil(
        tester,
        () => _buttonEnabled(tester, 'Check and save model'),
      );
      await tester.ensureVisible(find.text('Check and save model'));
      await tester.pump();
      await tester.tap(find.text('Check and save model'));
      await _waitUntil(
        tester,
        () => c.providerProfiles.single.models.isNotEmpty,
      );
      await tester.pump();
      expect(
        c.providerProfiles.single.models.single.capability,
        ModelCapability.chat,
      );
      await _waitUntil(
        tester,
        () => _idle() && _tileEnabled(tester, 'gemma-2b'),
      );
      await tester.ensureVisible(find.text('gemma-2b'));
      await tester.pump();
      await tester.tap(find.text('gemma-2b'));
      await tester.pump();
      await _waitUntil(
        tester,
        () => _buttonEnabled(tester, 'Check and save model'),
      );
      await tester.ensureVisible(find.text('Check and save model'));
      await tester.pump();
      await tester.tap(find.text('Check and save model'));
      await _waitUntil(
        tester,
        () => c.providerProfiles.single.models.length == 2,
      );
      await tester.pump();
      expect(
        c.providerProfiles.single.models.last.capability,
        ModelCapability.text,
      );
      expect(find.textContaining('cannot answer in Chat'), findsOneWidget);

      await _waitUntil(tester, () => !c.changingProvider && !c.busy);
      await tester.pump(const Duration(milliseconds: 400));
      await _capture(tester, 'server-models');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_transcription_vocabulary.dart';
import 'package:agp/ui/settings/vocabulary_settings.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _ScreenshotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

/// Writes PNGs of the test surface when this names a directory.
const _screensEnv = 'AGP_VOCABULARY_SCREENS';
const _surface = ValueKey('vocabulary-test-surface');

Widget _app(Widget child, {Brightness brightness = Brightness.light}) =>
    RepaintBoundary(
      key: _surface,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAgpThemeData(
          tokens: AgpPalettes.warmEditorial.tokensFor(brightness),
        ),
        builder: (context, child) => MediaQuery(
          // Reduced motion keeps the Duo poses still, so pumps settle.
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => ColoredBox(
              color: AgpThemeTokens.of(context).canvas,
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: 640,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: SingleChildScrollView(child: child),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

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

/// File writes run on real I/O; pump frames until [ready] or time out.
Future<void> _until(WidgetTester tester, bool Function() ready) async {
  final clock = Stopwatch()..start();
  while (!ready() && clock.elapsed < const Duration(seconds: 30)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pump();
  expect(ready(), isTrue);
}

void main() {
  if (Platform.environment[_screensEnv] == null) {
    TestWidgetsFlutterBinding.ensureInitialized();
  } else {
    _ScreenshotBinding();
  }
  setUpAll(() async {
    if (Platform.environment[_screensEnv] == null) return;
    final lato = FontLoader('Lato');
    for (final style in ['Regular', 'Semibold', 'Bold']) {
      lato.addFont(rootBundle.load('assets/fonts/Lato-$style.ttf'));
    }
    await lato.load();
    final arabic = FontLoader('Noto Sans Arabic');
    for (final style in ['Regular', 'Bold']) {
      arabic.addFont(rootBundle.load('assets/fonts/NotoSansArabic-$style.ttf'));
    }
    await arabic.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  late Directory root;
  late TranscriptionVocabulary vocabulary;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('agp-vocabulary-ui-');
    vocabulary = TranscriptionVocabulary(root);
  });
  tearDown(() {
    vocabulary.dispose();
    root.deleteSync(recursive: true);
  });

  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(680, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('add, edit and remove terms; they persist', (tester) async {
    size(tester);
    await tester.pumpWidget(_app(VocabularySettings(vocabulary: vocabulary)));
    expect(find.text('No terms yet'), findsOneWidget);
    await _capture(tester, 'vocabulary-empty');

    Future<void> add(String term, [String alias = '']) async {
      await tester.tap(find.byKey(VocabularySettings.addKey));
      await tester.pump();
      await tester.enterText(find.byKey(VocabularySettings.termFieldKey), term);
      await tester.enterText(
        find.byKey(VocabularySettings.aliasFieldKey),
        alias,
      );
      final before = vocabulary.terms.length;
      await tester.tap(find.byKey(VocabularySettings.saveKey));
      await _until(tester, () => vocabulary.terms.length == before + 1);
    }

    await add('Aseel', 'a seal');
    await add('Larkspur', 'lark spur');
    await add('EECE 503P');
    await add('أسيل');
    expect(find.text('Sounds like “lark spur”'), findsOneWidget);

    // A duplicate shows an error in the form and saves nothing.
    await tester.tap(find.byKey(VocabularySettings.addKey));
    await tester.pump();
    await tester.enterText(
      find.byKey(VocabularySettings.termFieldKey),
      'larkspur',
    );
    await tester.tap(find.byKey(VocabularySettings.saveKey));
    await _until(
      tester,
      () =>
          find.text('"larkspur" is already in the list.').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await _capture(tester, 'vocabulary-list');

    // Edit adds an alias.
    await tester.tap(find.byKey(VocabularySettings.editKey('EECE 503P')));
    await tester.pump();
    await tester.enterText(
      find.byKey(VocabularySettings.aliasFieldKey),
      'eece five oh three',
    );
    await tester.tap(find.byKey(VocabularySettings.saveKey));
    await _until(
      tester,
      () => vocabulary.terms[2].soundsLike == 'eece five oh three',
    );

    await tester.tap(find.byKey(VocabularySettings.removeKey('Aseel')));
    await _until(tester, () => vocabulary.terms.length == 3);
    expect(find.text('Aseel'), findsNothing);

    final saved = TranscriptionVocabulary(root);
    await tester.runAsync(saved.load);
    expect(saved.terms, vocabulary.terms);
    saved.dispose();
  });

  testWidgets('Add from Memory adds only the picked terms', (tester) async {
    size(tester);
    await tester.runAsync(() => vocabulary.add('Larkspur'));
    final found = Completer<List<String>>();
    await tester.pumpWidget(
      _app(
        VocabularySettings(vocabulary: vocabulary, suggest: () => found.future),
      ),
    );
    await tester.tap(find.byKey(VocabularySettings.fromMemoryKey));
    await tester.pump();
    expect(
      find.text('Looking through memory and meeting titles…'),
      findsOneWidget,
    );
    found.complete(['Aseel Haddad', 'larkspur', 'EECE 503P', 'Nour']);
    await tester.pump();
    await tester.pump();
    // Terms already in the list are not suggested again.
    expect(
      find.byKey(VocabularySettings.suggestionKey('larkspur')),
      findsNothing,
    );
    final addSelected = find.byKey(VocabularySettings.addSelectedKey);
    expect(tester.widget<FilledButton>(addSelected).onPressed, isNull);
    await tester.tap(
      find.byKey(VocabularySettings.suggestionKey('Aseel Haddad')),
    );
    await tester.tap(find.byKey(VocabularySettings.suggestionKey('EECE 503P')));
    await tester.pump();
    expect(find.text('Add 2 terms'), findsOneWidget);
    // Let the button and chips finish their enable/select transitions.
    await tester.pump(const Duration(milliseconds: 400));
    await _capture(tester, 'vocabulary-from-memory');
    await tester.tap(addSelected);
    await _until(tester, () => vocabulary.terms.length == 3);
    expect(vocabulary.terms.map((item) => item.term), [
      'Larkspur',
      'Aseel Haddad',
      'EECE 503P',
    ]);
    expect(find.text('Nour'), findsNothing);
  });

  testWidgets('dark theme renders the list', (tester) async {
    size(tester);
    await tester.runAsync(() async {
      await vocabulary.add('Aseel', soundsLike: 'a seal');
      await vocabulary.add('Larkspur', soundsLike: 'lark spur');
      await vocabulary.add('EECE 503P');
      await vocabulary.add('أسيل');
    });
    await tester.pumpWidget(
      _app(
        VocabularySettings(vocabulary: vocabulary, suggest: () async => []),
        brightness: Brightness.dark,
      ),
    );
    expect(find.text('أسيل'), findsOneWidget);
    await _capture(tester, 'vocabulary-list-dark');
    // With nothing new in memory, Duo says so instead of an empty picker.
    await tester.tap(find.byKey(VocabularySettings.fromMemoryKey));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('No new names or terms found in memory or meeting titles.'),
      findsOneWidget,
    );
  });
}

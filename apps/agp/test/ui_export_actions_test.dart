import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/export/export_document.dart';
import 'package:agp/export/export_staging.dart';
import 'package:agp/export/export_wav.dart';
import 'package:agp/ui/chat/answer_blocks.dart';
import 'package:agp/ui/chat/chat_view.dart';
import 'package:agp/ui/export/export_menu.dart';
import 'package:agp/ui/export/export_file.dart';
import 'package:agp/ui/meetings/meeting_detail_workspace.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_capture/agp_capture.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:archive/archive.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:file_selector_windows/file_selector_windows.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

class _SavePicker extends FileSelectorPlatform {
  _SavePicker(this.directory);
  final Directory directory;
  final names = <String>[];

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    final name = options.suggestedName!;
    names.add(name);
    expect(acceptedTypeGroups!.single.extensions, [
      p.extension(name).substring(1),
    ]);
    return FileSaveLocation(p.join(directory.path, name));
  }
}

class _WindowsPicker extends FileSelectorWindows {
  _WindowsPicker(this.path);
  final String path;
  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    expect(File(path).existsSync(), isFalse);
    return FileSaveLocation(path);
  }
}

class _CaptureBackend implements CaptureBackend {
  @override
  Future<CaptureDiscovery> discover() async =>
      const CaptureDiscovery(true, [], []);

  @override
  Future<CaptureRecording> startRolling({
    required MediaLibrary library,
    required CaptureTarget target,
    required String sessionId,
    required String trackId,
    required PcmFormat format,
    required int segmentFrames,
    int startFrame = 0,
    CapturePcmTap? onPcm,
    String epochId = 'initial',
  }) => throw UnsupportedError('The test uses a retained WAV.');
}

const _exportSurface = ValueKey('export-test-surface');

class _ScreenshotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

Widget _app(Widget child, {Brightness brightness = Brightness.light}) =>
    RepaintBoundary(
      key: _exportSurface,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAgpThemeData(
          tokens: AgpPalettes.warmEditorial.tokensFor(brightness),
        ),
        home: Scaffold(body: child),
      ),
    );

void _expectMenu(
  WidgetTester tester,
  Finder trigger,
  Map<String, IconData> items, {
  bool above = false,
  bool atRowEnd = false,
}) {
  final button = tester.getRect(trigger);
  final popup = Theme.of(tester.element(trigger)).popupMenuTheme;
  final firstItem = find.widgetWithText(MenuItemButton, items.keys.first);
  final surface = find.ancestor(
    of: firstItem,
    matching: find.byWidgetPredicate(
      (widget) => widget is Material && widget.elevation == popup.elevation,
    ),
  );
  final material = tester.widget<Material>(surface);
  final menu = tester.getRect(surface);
  expect(material.color, popup.color);
  expect(material.shape, popup.shape);
  if (atRowEnd) {
    // A trigger at the end of a row opens its menu toward the start and
    // keeps it on screen.
    final view = tester.view;
    expect(menu.left, lessThanOrEqualTo(button.left + 0.5));
    expect(
      menu.right,
      lessThanOrEqualTo(view.physicalSize.width / view.devicePixelRatio),
    );
  } else {
    expect(menu.left, closeTo(button.left, 0.5));
  }
  if (above) {
    expect(menu.bottom, lessThanOrEqualTo(button.top));
  } else {
    expect(menu.top, greaterThanOrEqualTo(button.bottom));
  }
  expect(tester.getSize(firstItem).height, closeTo(36, 1));
  for (final MapEntry(:key, :value) in items.entries) {
    final item = tester.widget<MenuItemButton>(
      find.widgetWithText(MenuItemButton, key),
    );
    expect(
      item.leadingIcon,
      isA<Icon>().having((icon) => icon.icon, 'icon', value),
    );
  }
}

Future<void> _captureMenu(WidgetTester tester, String name) async {
  final directory = Platform.environment['AGP_EXPORT_SCREENSHOTS'];
  if (directory == null) return;
  final surface = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_exportSurface),
  );
  await tester.runAsync(() async {
    final image = await surface.toImage(pixelRatio: 1.5);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await File(p.join(directory, name)).writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

Future<File> _export(
  WidgetTester tester,
  Directory directory,
  String action,
  String filename,
) async {
  final output = File(p.join(directory.path, filename));
  final messenger = ScaffoldMessenger.of(tester.element(find.byType(Scaffold)));
  messenger.removeCurrentSnackBar();
  await tester.pump();
  await tester.runAsync(() => tester.tap(find.text(action)));
  final notice = find.text('Exported $filename');
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while ((!output.existsSync() || notice.evaluate().isEmpty) &&
      DateTime.now().isBefore(deadline)) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  expect(
    output.existsSync(),
    isTrue,
    reason: 'Expected $filename from $action',
  );
  await tester.pump(const Duration(milliseconds: 250));
  expect(notice, findsOneWidget);
  expect(find.text('Show in folder'), findsOneWidget);
  return output;
}

void main() {
  if (Platform.environment['AGP_EXPORT_SCREENSHOTS'] == null) {
    TestWidgetsFlutterBinding.ensureInitialized();
  } else {
    _ScreenshotBinding();
  }
  setUpAll(() async {
    if (Platform.environment['AGP_EXPORT_SCREENSHOTS'] == null) return;
    final lato = FontLoader('Lato');
    for (final style in ['Regular', 'Semibold', 'Bold']) {
      lato.addFont(rootBundle.load('assets/fonts/Lato-$style.ttf'));
    }
    await lato.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  late Directory directory;
  late DesktopController controller;
  late _SavePicker picker;
  final meeting = Meeting(
    id: 'budget',
    title: 'Design: pilot',
    startedAt: DateTime(2026, 2, 7, 11),
    timezone: 'UTC',
  );
  final source = SourceInput(
    eventId: 'turn',
    sourceId: 'pilot-transcript',
    revision: 1,
    kind: SourceKind.transcript,
    content: 'Launch on Tuesday.',
    recordedAt: meeting.startedAt,
    ingestedAt: meeting.startedAt,
    finalized: true,
    meetingId: meeting.id,
    speakerLabel: 'Layla',
    startMs: 1000,
    endMs: 3000,
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-export-actions-');
    controller = await DesktopController.open(directory);
    await initializeExportCleanup(directory);
    final previous = FileSelectorPlatform.instance;
    picker = _SavePicker(directory);
    FileSelectorPlatform.instance = picker;
    addTearDown(() async {
      FileSelectorPlatform.instance = previous;
      await controller.close();
      await directory.delete(recursive: true);
    });
  });

  Future<void> seedMeeting() async {
    await controller.memory.ingestMeetingSource(meeting, source);
    await controller.refresh();
    await controller.selectMeeting(meeting);
  }

  test(
    'export names cap 60 emoji on whole graphemes within 200 UTF-8 bytes',
    () {
      const emoji = '👩🏾‍💻';
      final name = exportFileName(
        emoji * 60,
        DateTime(2026, 2, 7),
        ExportFormat.pdf,
      );
      const suffix = ' – 2026-02-07.pdf';
      expect(utf8.encode(name).length, lessThanOrEqualTo(200));
      expect(
        name,
        emoji *
                ((200 - utf8.encode(suffix).length) ~/
                    utf8.encode(emoji).length) +
            suffix,
      );
    },
  );

  testWidgets(
    'existing export requires Replace and Cancel keeps the prior file',
    (tester) async {
      const name = 'Existing – 2026-02-07.md';
      final file = File(p.join(directory.path, name))
        ..writeAsStringSync('previous');
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) {
              return TextButton(
                onPressed: () => saveExportFile(
                  context,
                  title: 'Existing',
                  date: DateTime(2026, 2, 7),
                  format: ExportFormat.markdown,
                  write: (file) async => file.writeAsString('replacement'),
                ),
                child: const Text('Save'),
              );
            },
          ),
        ),
      );
      Future<void> settleIo() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }

      await tester.runAsync(() => tester.tap(find.text('Save')));
      await settleIo();
      expect(find.text('Replace "$name"?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settleIo();
      expect(file.readAsStringSync(), 'previous');
      await tester.runAsync(() => tester.tap(find.text('Save')));
      await settleIo();
      await tester.runAsync(() => tester.tap(find.text('Replace')));
      await settleIo();
      expect(file.readAsStringSync(), 'replacement');
    },
  );

  testWidgets('two saves to a new name give the second save a Replace prompt', (
    tester,
  ) async {
    const name = 'Concurrent – 2026-02-07.md';
    final saved = File(p.join(directory.path, name));
    final alternatePath = Platform.isWindows
        ? r'\\?\' + saved.absolute.path
        : p.join(directory.path, '.', name);
    final firstStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    final pending = <Future<void>>[];
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            return Column(
              children: [
                for (final label in ['First', 'Second'])
                  TextButton(
                    onPressed: () {
                      FileSelectorPlatform.instance = _WindowsPicker(
                        label == 'First' ? saved.path : alternatePath,
                      );
                      pending.add(
                        saveExportFile(
                          context,
                          title: 'Concurrent',
                          date: DateTime(2026, 2, 7),
                          format: ExportFormat.markdown,
                          write: (file) async {
                            if (label == 'First') {
                              firstStarted.complete();
                              await releaseFirst.future;
                            }
                            await file.writeAsString(label);
                          },
                        ),
                      );
                    },
                    child: Text(label),
                  ),
              ],
            );
          },
        ),
      ),
    );
    Future<void> settleIo() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }

    await tester.runAsync(() => tester.tap(find.text('First')));
    final startDeadline = DateTime.now().add(const Duration(seconds: 3));
    while (!firstStarted.isCompleted &&
        DateTime.now().isBefore(startDeadline)) {
      await settleIo();
    }
    expect(firstStarted.isCompleted, isTrue);
    await tester.runAsync(() => tester.tap(find.text('Second')));
    await settleIo();
    await tester.runAsync(() async => releaseFirst.complete());
    final prompt = find.text('Replace "$name"?');
    final promptDeadline = DateTime.now().add(const Duration(seconds: 3));
    while (prompt.evaluate().isEmpty &&
        DateTime.now().isBefore(promptDeadline)) {
      await settleIo();
    }
    expect(prompt, findsOneWidget);
    final beforeCancel = saved.readAsStringSync();
    await tester.tap(find.text('Cancel'));
    await settleIo();
    await tester.runAsync(() => Future.wait(pending));
    expect(beforeCancel, 'First');
    expect(saved.readAsStringSync(), 'First');
  });

  testWidgets(
    'Windows picker cannot approve a file that appears after selection',
    (tester) async {
      final path = p.join(directory.path, 'race.md');
      FileSelectorPlatform.instance = _WindowsPicker(path);
      await tester.pumpWidget(_app(const Text('Anchor')));
      final context = tester.element(find.text('Anchor'));
      late Future<void> save;
      await tester.runAsync(() async {
        final staged = Completer<void>();
        final fileArrived = Completer<void>();
        save = saveExportFile(
          context,
          title: 'Race',
          date: DateTime(2026),
          format: ExportFormat.markdown,
          write: (file) async {
            await file.writeAsString('second');
            staged.complete();
            await fileArrived.future;
          },
        );
        try {
          await staged.future.timeout(const Duration(seconds: 5));
          final target = File(path);
          expect(await target.exists(), isFalse);
          await target.writeAsString('first', flush: true);
        } finally {
          fileArrived.complete();
        }
      });
      final prompt = find.text('Replace "race.md"?');
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (prompt.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
      }
      expect(prompt, findsOneWidget);
      expect(File(path).readAsStringSync(), 'first');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => save);
      expect(File(path).readAsStringSync(), 'first');
    },
  );

  testWidgets(
    'failed export only cleans the staged file and keeps a later destination',
    (tester) async {
      final path = p.join(directory.path, 'Race – 2026-01-01.md');
      await tester.pumpWidget(_app(const Text('Anchor')));
      final context = tester.element(find.text('Anchor'));
      var destinationDuringWrite = false;
      await tester.runAsync(
        () => saveExportFile(
          context,
          title: 'Race',
          date: DateTime(2026),
          format: ExportFormat.markdown,
          write: (stage) async {
            destinationDuringWrite = File(path).existsSync();
            await stage.writeAsString('incomplete');
            await File(path).writeAsString('another save');
            throw StateError('Interrupted writing');
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(destinationDuringWrite, isFalse);
      expect(File(path).readAsStringSync(), 'another save');
      expect(
        directory.listSync().where(
          (e) => p.basename(e.path).startsWith('.agp-export-'),
        ),
        isEmpty,
      );
    },
  );

  testWidgets('multipart export leaves existing files and folders untouched', (
    tester,
  ) async {
    const stem = 'Pilot – 2026-01-01';
    final part1 = File(p.join(directory.path, '$stem – part 1.wav'));
    final part2 = File(p.join(directory.path, '$stem – part 2.wav'))
      ..writeAsStringSync('original 2');
    final oldFolder = Directory(p.join(directory.path, '$stem – audio parts'))
      ..createSync();
    final existing = File(p.join(oldFolder.path, 'existing.wav'))
      ..writeAsStringSync('existing');
    await tester.pumpWidget(_app(const Text('Anchor')));
    final context = tester.element(find.text('Anchor'));
    late Future<void> saving;
    await tester.runAsync(() async {
      saving = saveExportParts(
        context,
        title: 'Pilot',
        date: DateTime(2026),
        format: ExportFormat.wav,
        count: 2,
        write: (file, index) async {
          await file.writeAsString('new $index');
          if (index == 1) await part1.writeAsString('external 1');
        },
      );
    });
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    while (find.text('Exported 2 WAV parts').evaluate().isEmpty &&
        find.byType(AlertDialog).evaluate().isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
    expect(find.byType(AlertDialog), findsNothing);
    await tester.runAsync(() => saving);
    expect(part1.readAsStringSync(), 'external 1');
    expect(part2.readAsStringSync(), 'original 2');
    expect(existing.readAsStringSync(), 'existing');
    final output = Directory(
      p.join(directory.path, '$stem – audio parts (2)', 'parts'),
    );
    expect(output.listSync().length, 2);
  });

  test(
    'startup preserves an unregistered user folder with an export-like name',
    () async {
      final user = Directory(p.join(directory.path, '.agp-export-2026'))
        ..createSync();
      final recording = File(p.join(user.path, 'final.wav'))
        ..writeAsStringSync('mine');
      if (Platform.isLinux) {
        final touched = await Process.run('touch', [
          '-m',
          '-d',
          '3 hours ago',
          user.path,
        ]);
        expect(touched.exitCode, 0);
        expect(
          DateTime.now().difference(user.statSync().modified).inHours,
          greaterThanOrEqualTo(2),
        );
      }
      await sweepExportStaging(directory);
      expect(recording.readAsStringSync(), 'mine');
    },
  );

  test(
    'startup reclaims valid entries around a truncated UTF-8 entry',
    () async {
      final first = await ExportStaging.create(directory.path);
      final firstFile = first.fileFor('first.wav')..writeAsStringSync('first');
      final registry = Directory(p.join(directory.path, 'export-staging'));
      final corrupt = File(
        p.join(registry.path, '88888888-8888-4888-8888-888888888888.json'),
      )..writeAsBytesSync([...utf8.encode('{"path":"台'), 0xe5, 0x8c]);
      final second = await ExportStaging.create(directory.path);
      final secondFile = second.fileFor('second.wav')
        ..writeAsStringSync('second');
      await initializeExportCleanup(directory);
      expect(firstFile.existsSync(), isFalse);
      expect(secondFile.existsSync(), isFalse);
      expect(registry.listSync().map((entry) => entry.path), [corrupt.path]);
    },
  );

  testWidgets(
    'PDF warns before opening the picker if no font covers the text',
    (tester) async {
      await tester.pumpWidget(_app(const Text('Anchor')));
      final context = tester.element(find.text('Anchor'));
      await tester.runAsync(
        () => downloadDocument(
          context,
          title: 'Languages',
          date: DateTime(2026),
          format: ExportFormat.pdf,
          pdfFontPaths: const [],
          load: () async => ExportDocument('Languages', [
            const ExportParagraph('中文 日本語 한국어'),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          "This PDF can't display some characters on this computer. Export as Word "
          'or Markdown instead, or install a font that covers them.',
        ),
        findsOneWidget,
      );
      expect(picker.names, isEmpty);
    },
  );

  test('interrupted multipart staging exposes no partial set and is reclaimed', () async {
    final folder = Directory(p.join(directory.path, 'exports'))..createSync();
    final stage = await ExportStaging.create(
      folder.path,
      multipartStem: 'Pilot',
    );
    final first = stage.fileFor('part 1.wav')..writeAsStringSync('partial');
    expect(stage.parts.existsSync(), isFalse);
    final registry = Directory(p.join(directory.path, 'export-staging'));
    final corrupt = File(
      p.join(registry.path, '00000000-0000-4000-8000-000000000000.json'),
    )..writeAsBytesSync([0xff]);
    // No dispose call: startup finds the staging directory after interruption.
    await initializeExportCleanup(directory);
    expect(first.existsSync(), isFalse);
    expect(folder.listSync(), isEmpty);
    expect(registry.listSync().map((f) => f.path), [corrupt.path]);

    final published = await ExportStaging.create(
      folder.path,
      multipartStem: 'Pilot',
    );
    published.fileFor('part 1.wav').writeAsStringSync('complete 1');
    published.fileFor('part 2.wav').writeAsStringSync('complete 2');
    await published.publishParts();
    // An interruption after the directory rename preserves the complete set.
    await initializeExportCleanup(directory);
    expect(published.parts.listSync(), hasLength(2));
    expect(
      File(p.join(published.parts.path, 'part 1.wav')).readAsStringSync(),
      'complete 1',
    );
    expect(registry.listSync().map((f) => f.path), [corrupt.path]);
  });

  testWidgets('meeting exports an intact retained WAV', (tester) async {
    // A PCM16 mono WAV with one silent sample.
    final original = base64.decode(
      'UklGRiYAAABXQVZFZm10IBAAAAABAAEAgLsAAAB3AQACABAAZGF0YQIAAAAAAA==',
    );
    final saved = RecoveryEntry(
      SegmentSpec(
        sessionId: meeting.id,
        trackId: 'microphone',
        epochId: 'initial',
        segmentId: 'clip',
        relativePath: 'clip.wav',
        format: PcmFormat(sampleRate: 48000, channels: 1),
        startFrame: 0,
        maxFrames: 1,
      ),
      RecoveryState.ready,
      frames: 1,
    );
    final capture = (await tester.runAsync(() async {
      await seedMeeting();
      final capture = await DesktopCaptureHost.open(
        directory,
        capture: _CaptureBackend(),
        companionWindowSupported: false,
      );
      await capture.mediaRoot.create(recursive: true);
      await File(p.join(capture.mediaRoot.path, 'clip.wav'))
          .writeAsBytes(original);
      return capture;
    }))!;
    addTearDown(capture.close);
    await tester.pumpWidget(
      _app(
        MeetingDetailWorkspace(
          controller: controller,
          meeting: meeting,
          capture: capture,
          recordingStatus: 'Audio saved',
          savedAudioLoader: () async => [saved],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Export'));
    await tester.pumpAndSettle();
    expect(find.text('Audio (WAV): whole meeting'), findsOneWidget);
    expect(find.text('Audio clips (WAV)…'), findsOneWidget);
    final wav = await _export(
      tester,
      directory,
      'Audio (WAV): whole meeting',
      'Design pilot – 2026-02-07.wav',
    );
    expect(wav.readAsBytesSync(), original);
  });

  testWidgets('meeting WAV joins ordered clips with recorded silence', (
    tester,
  ) async {
    RecoveryEntry clip(int start, int number, {int? gap}) => RecoveryEntry(
      SegmentSpec(
        sessionId: meeting.id,
        trackId: 'microphone',
        epochId: 'initial',
        segmentId: 'clip-$number',
        relativePath: 'clip-$number.wav',
        format: PcmFormat(sampleRate: 48000, channels: 1),
        startFrame: start,
        maxFrames: 480,
        gaps: [
          if (gap != null)
            MediaGap(
              beforeFrame: start,
              reason: 'test',
              durationMicroseconds: gap,
            ),
        ],
      ),
      RecoveryState.ready,
      frames: 480,
    );
    final first = clip(0, 1);
    final last = clip(480, 2, gap: 1000000);
    final capture = (await tester.runAsync(() async {
      await seedMeeting();
      final capture = await DesktopCaptureHost.open(
        directory,
        capture: _CaptureBackend(),
        companionWindowSupported: false,
      );
      await capture.mediaRoot.create(recursive: true);
      for (final (entry, value) in [(first, 100), (last, 200)]) {
        final wav = ByteData(44 + 480 * 2);
        final bytes = wav.buffer.asUint8List();
        bytes.setAll(
          0,
          base64
              .decode(
                'UklGRiYAAABXQVZFZm10IBAAAAABAAEAgLsAAAB3AQACABAAZGF0YQIAAAAAAA==',
              )
              .take(44),
        );
        wav.setUint32(4, bytes.length - 8, Endian.little);
        wav.setUint32(40, bytes.length - 44, Endian.little);
        for (var offset = 44; offset < bytes.length; offset += 2) {
          wav.setInt16(offset, value, Endian.little);
        }
        await File(p.join(capture.mediaRoot.path, entry.spec.relativePath))
            .writeAsBytes(bytes);
      }
      return capture;
    }))!;
    addTearDown(capture.close);
    await tester.pumpWidget(
      _app(
        MeetingDetailWorkspace(
          controller: controller,
          meeting: meeting,
          capture: capture,
          recordingStatus: 'Audio saved',
          savedAudioLoader: () async => [last, first],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Export'));
    await tester.pumpAndSettle();
    final file = await _export(
      tester,
      directory,
      'Audio (WAV): whole meeting',
      'Design pilot – 2026-02-07.wav',
    );
    final wav = ByteData.sublistView(file.readAsBytesSync());
    expect(picker.names, ['Design pilot – 2026-02-07.wav']);
    expect(wav.getUint32(40, Endian.little) ~/ 2, 480 + 48000 + 480);
    expect(wav.getInt16(44, Endian.little), 100);
    expect(wav.getInt16(44 + 480 * 2, Endian.little), 0);
    expect(wav.getInt16(44 + (480 + 48000) * 2, Endian.little), 200);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Export'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Audio clips (WAV)…'));
    await tester.pumpAndSettle();
    expect(find.text('Choose audio to export (2 clips)'), findsOneWidget);
    final downloaded = await _export(
      tester,
      directory,
      'Microphone · WAV 1',
      'Design pilot – WAV 1 – 2026-02-07.wav',
    );
    expect(
      downloaded.readAsBytesSync(),
      File(p.join(capture.mediaRoot.path, 'clip-2.wav')).readAsBytesSync(),
    );
  });

  testWidgets(
    'whole-meeting WAV splits into numbered parts at a segment boundary',
    (tester) async {
      final format = PcmFormat(sampleRate: 48000, channels: 1);
      final clips = [
        for (var i = 0; i < 3; i++)
          RecoveryEntry(
            SegmentSpec(
              sessionId: meeting.id,
              trackId: 'microphone',
              epochId: 'initial',
              segmentId: 'p$i',
              relativePath: 'p$i.wav',
              format: format,
              startFrame: i * 480,
              maxFrames: 480,
            ),
            RecoveryState.ready,
            frames: 480,
          ),
      ];
      final capture = (await tester.runAsync(() async {
        await seedMeeting();
        final capture = await DesktopCaptureHost.open(
          directory,
          capture: _CaptureBackend(),
          companionWindowSupported: false,
        );
        await capture.mediaRoot.create(recursive: true);
        for (final (i, clip) in clips.indexed) {
          final data = ByteData(960);
          for (var frame = 0; frame < 480; frame++) {
            data.setInt16(frame * 2, i + 1, Endian.little);
          }
          await File(p.join(capture.mediaRoot.path, clip.spec.relativePath))
              .writeAsBytes([
                ...pcmWavHeader(format, data.lengthInBytes),
                ...data.buffer.asUint8List(),
              ]);
        }
        return capture;
      }))!;
      addTearDown(capture.close);
      await tester.pumpWidget(
        _app(
          MeetingDetailWorkspace(
            controller: controller,
            meeting: meeting,
            capture: capture,
            recordingStatus: 'Saved',
            savedAudioLoader: () async => clips,
            maxExportWavBytes: 44 + 1200 * 2,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Export'));
      await tester.pumpAndSettle();
      final whole = find.text('Audio (WAV): whole meeting');
      await tester.runAsync(() => tester.tap(whole));
      final done = find.text('Exported 2 WAV parts');
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      do {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      } while (done.evaluate().isEmpty && DateTime.now().isBefore(deadline));
      expect(done, findsOneWidget);
      expect(picker.names, ['Design pilot – 2026-02-07.wav']);
      for (final (part, frames, firstSample) in [(1, 960, 1), (2, 480, 3)]) {
        final path = p.join(
          directory.path,
          'Design pilot – 2026-02-07 – audio parts',
          'parts',
          'Design pilot – 2026-02-07 – part $part.wav',
        );
        final wav = ByteData.sublistView(File(path).readAsBytesSync());
        expect(wav.lengthInBytes, 44 + frames * 2);
        expect(wav.getInt16(44, Endian.little), firstSample);
      }
      expect(
        File(p.join(directory.path, picker.names.single)).existsSync(),
        isFalse,
      );
    },
  );

  test('WAV mixes tracks at their shared capture timestamps', () async {
    final format = PcmFormat(sampleRate: 48000, channels: 1);
    Future<RecoveryEntry> clip(
      String track,
      String id,
      int startFrame,
      int time,
      int frames,
      int sample, {
      String epoch = 'initial',
    }) async {
      final spec = SegmentSpec(
        sessionId: meeting.id,
        trackId: track,
        epochId: epoch,
        segmentId: id,
        relativePath: '$id.wav',
        format: format,
        startFrame: startFrame,
        maxFrames: frames,
        anchors: [
          TimelineAnchor(
            frame: startFrame,
            clockId: 'shared',
            microseconds: time,
          ),
        ],
      );
      final data = ByteData(frames * format.bytesPerFrame);
      for (var i = 0; i < frames; i++) {
        data.setInt16(i * 2, sample, Endian.little);
      }
      await File(p.join(directory.path, spec.relativePath)).writeAsBytes([
        ...pcmWavHeader(format, data.lengthInBytes),
        ...data.buffer.asUint8List(),
      ]);
      return RecoveryEntry(spec, RecoveryState.ready, frames: frames);
    }

    final mic = await clip('microphone', 'm1', 0, 10000000, 480, 28000);
    final micNext = await clip('microphone', 'm2', 480, 10010000, 480, 1000);
    final system = await clip('playbackStream', 's1', 0, 10005000, 480, 32000);
    final output = File(p.join(directory.path, 'mixed.wav'));
    await writeMeetingWav(output, [
      system,
      micNext,
      mic,
    ], (entry) async => File(p.join(directory.path, entry.spec.relativePath)));
    final wav = ByteData.sublistView(output.readAsBytesSync());
    expect(wav.getUint32(40, Endian.little) ~/ 2, 960);
    int sample(int frame) => wav.getInt16(44 + 2 * frame, Endian.little);
    expect(
      [
        sample(239),
        sample(240),
        sample(479),
        sample(480),
        sample(719),
        sample(720),
      ],
      [28000, 30000, 30000, 16500, 16500, 1000],
    );

    final resumed = await clip(
      'microphone',
      'm3',
      960,
      10030000,
      480,
      1500,
      epoch: 'resume-000000000001',
    );
    await writeMeetingWav(output, [
      resumed,
      system,
      micNext,
      mic,
    ], (entry) async => File(p.join(directory.path, entry.spec.relativePath)));
    final afterPause = ByteData.sublistView(output.readAsBytesSync());
    expect(afterPause.getUint32(40, Endian.little) ~/ 2, 1920);
    expect(afterPause.getInt16(44 + 2 * 960, Endian.little), 0);
    expect(afterPause.getInt16(44 + 2 * 1440, Endian.little), 1500);
  });

  test('mixed WAV formats normalize the samples and a long gap becomes two seconds', () async {
    Future<RecoveryEntry> clip(
      PcmFormat format,
      int frames,
      String id,
      List<int> samples, {
      bool gap = false,
    }) async {
      final spec = SegmentSpec(
        sessionId: meeting.id,
        trackId: 'microphone',
        epochId: gap ? 'resume-000000000001' : 'initial',
        segmentId: id,
        relativePath: '$id.wav',
        format: format,
        startFrame: 0,
        maxFrames: frames,
        gaps: [
          if (gap)
            MediaGap(
              beforeFrame: 0,
              reason: 'pause',
              durationMicroseconds: 61000000,
            ),
        ],
      );
      final pcm = ByteData(frames * format.bytesPerFrame);
      for (var frame = 0; frame < frames; frame++) {
        for (var channel = 0; channel < format.channels; channel++) {
          pcm.setInt16(
            frame * format.bytesPerFrame + channel * 2,
            samples[channel],
            Endian.little,
          );
        }
      }
      await File(p.join(directory.path, spec.relativePath)).writeAsBytes([
        ...pcmWavHeader(format, pcm.lengthInBytes),
        ...pcm.buffer.asUint8List(),
      ]);
      return RecoveryEntry(spec, RecoveryState.ready, frames: frames);
    }

    final first = await clip(
      PcmFormat(sampleRate: 24000, channels: 1),
      240,
      'mono',
      [150],
    );
    final last = await clip(
      PcmFormat(sampleRate: 48000, channels: 2),
      480,
      'stereo',
      [250, -250],
      gap: true,
    );
    final output = File(p.join(directory.path, 'joined.wav'));
    await writeMeetingWav(output, [
      last,
      first,
    ], (entry) async => File(p.join(directory.path, entry.spec.relativePath)));
    final wav = ByteData.sublistView(output.readAsBytesSync());
    expect(wav.getUint16(22, Endian.little), 2);
    expect(wav.getUint32(24, Endian.little), 48000);
    expect(wav.getUint32(40, Endian.little) ~/ 4, 480 + 96000 + 480);
    expect(wav.getInt16(44, Endian.little), 150);
    expect(wav.getInt16(46, Endian.little), 150);
    final lastOffset = 44 + (480 + 96000) * 4;
    expect(wav.getInt16(lastOffset - 2, Endian.little), 0);
    expect(wav.getInt16(lastOffset, Endian.little), 250);
    expect(wav.getInt16(lastOffset + 2, Endian.little), -250);
  });

  testWidgets('opening Export reads WAV metadata without blocking recording', (
    tester,
  ) async {
    final capture = (await tester.runAsync(() async {
      await seedMeeting();
      final root = Directory(p.join(directory.path, 'media'));
      final library = await MediaLibrary.open(libraryRoot: root);
      final writer = await library.begin(
        SegmentSpec(
          sessionId: meeting.id,
          trackId: 'microphone',
          epochId: 'initial',
          segmentId: 'indexed',
          relativePath: 'indexed.wav',
          format: PcmFormat(sampleRate: 48000, channels: 1),
          startFrame: 0,
          maxFrames: 1,
        ),
      );
      await writer.write(Uint8List(2));
      await writer.finalize();
      await library.close();
      return DesktopCaptureHost.open(
        directory,
        capture: _CaptureBackend(),
        companionWindowSupported: false,
      );
    }))!;
    addTearDown(capture.close);
    final retained = await tester.runAsync(
      () => capture.savedAudio(meeting.id),
    );
    expect(retained, hasLength(1));
    await tester.pumpWidget(
      _app(
        MeetingDetailWorkspace(
          controller: controller,
          meeting: meeting,
          capture: capture,
          recordingStatus: 'Audio saved',
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(capture.canConfigure, isTrue);
    final readiness = <bool>[];
    capture.addListener(() => readiness.add(capture.canConfigure));
    await tester.runAsync(
      () => tester.tap(find.widgetWithText(OutlinedButton, 'Export')),
    );
    final wavItem = find.widgetWithText(
      MenuItemButton,
      'Audio (WAV): whole meeting',
    );
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    do {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    } while (tester.widget<MenuItemButton>(wavItem).onPressed == null &&
        DateTime.now().isBefore(deadline));
    expect(readiness, isNot(contains(false)));
    expect(tester.widget<MenuItemButton>(wavItem).onPressed, isNotNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'meeting Export menu in ${brightness.name} disables missing audio and saves all document formats',
      (tester) async {
        await tester.runAsync(seedMeeting);
        await tester.pumpWidget(
          _app(
            MeetingDetailWorkspace(controller: controller, meeting: meeting),
            brightness: brightness,
          ),
        );
        final trigger = find.widgetWithText(OutlinedButton, 'Export');
        Future<void> openMenu() async {
          await tester.tap(trigger);
          await tester.pumpAndSettle();
        }

        await openMenu();
        _expectMenu(tester, trigger, {
          'Transcript (Markdown)': Icons.description_outlined,
          'Summary report (PDF)': Icons.picture_as_pdf_outlined,
          'Summary report (Word)': Icons.description_outlined,
          'Audio (WAV): whole meeting': Icons.audio_file_outlined,
          'Audio clips (WAV)…': Icons.audio_file_outlined,
        }, atRowEnd: true);
        expect(
          tester
              .widget<MenuItemButton>(
                find.widgetWithText(
                  MenuItemButton,
                  'Audio (WAV): whole meeting',
                ),
              )
              .onPressed,
          isNull,
        );
        expect(
          find.byTooltip('No audio saved for this meeting'),
          findsNWidgets(2),
        );
        expect(find.text('No audio saved for this meeting'), findsNWidgets(2));
        await _captureMenu(
          tester,
          'meeting-export-menu-${brightness.name}.png',
        );
        final transcript = await _export(
          tester,
          directory,
          'Transcript (Markdown)',
          'Design pilot – 2026-02-07.md',
        );
        expect(
          transcript.readAsStringSync(),
          contains('Layla · 00:00:01.000–00:00:03.000 · Launch on Tuesday.'),
        );
        await openMenu();
        final pdf = await _export(
          tester,
          directory,
          'Summary report (PDF)',
          'Design pilot – 2026-02-07.pdf',
        );
        expect(latin1.decode(pdf.readAsBytesSync()), startsWith('%PDF-'));
        await openMenu();
        final word = await _export(
          tester,
          directory,
          'Summary report (Word)',
          'Design pilot – 2026-02-07.docx',
        );
        final archive = ZipDecoder().decodeBytes(
          word.readAsBytesSync(),
          verify: true,
        );
        final content = XmlDocument.parse(
          utf8.decode(archive.findFile('word/document.xml')!.content),
        );
        expect(content.innerText, contains('Meeting account'));
      },
    );

    testWidgets(
      'answer action in ${brightness.name} offers document formats and preserves numbered sources',
      (tester) async {
        await tester.runAsync(seedMeeting);
        controller.turns = [
          SavedTurn('answer', 'When is the launch?')
            ..status = RunStatus.succeeded
            ..encodedAnswer = jsonEncode({
              'version': 2,
              'status': 'answered',
              'text': 'Launch on Tuesday [1].',
              'citationOrder': ['S1'],
              'citationSpans': [
                {
                  'start': 18,
                  'end': 21,
                  'numbers': [1],
                },
              ],
              'provider': 'fixture',
              'model': 'offline',
              'modelCalls': 1,
              'toolCalls': 1,
              'sourceSequence': 1,
              'evidence': [
                SourceRef(
                  sourceId: source.sourceId,
                  revision: 1,
                  startUtf16: 0,
                  endUtf16: source.content.length,
                ).toJson(),
              ],
            }),
        ];
        final question = TextEditingController();
        final focus = FocusNode();
        addTearDown(question.dispose);
        addTearDown(focus.dispose);
        await tester.pumpWidget(
          _app(
            ChatView(
              controller: controller,
              questionController: question,
              questionFocus: focus,
              onAct: (action) => action(),
              onOpenConnections: () {},
            ),
            brightness: brightness,
          ),
        );
        Finder action(String tooltip) => find.ancestor(
          of: find.byTooltip(tooltip),
          matching: find.byType(IconButton),
        );

        final trigger = action('Export answer');
        final bookmark = action('Bookmark answer');
        final copy = action('Copy answer');
        expect(tester.getSize(trigger), tester.getSize(bookmark));
        expect(tester.getSize(trigger), tester.getSize(copy));
        expect(tester.getTopLeft(trigger).dy, tester.getTopLeft(bookmark).dy);
        expect(
          tester.getTopLeft(trigger).dx - tester.getTopRight(bookmark).dx,
          tester.getTopLeft(bookmark).dx - tester.getTopRight(copy).dx,
        );
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        _expectMenu(tester, trigger, {
          'Markdown': Icons.description_outlined,
          'PDF': Icons.picture_as_pdf_outlined,
          'Word': Icons.description_outlined,
        });
        await _captureMenu(tester, 'answer-export-menu-${brightness.name}.png');
        final date = DateTime.now().toIso8601String().split('T').first;
        final markdown = await _export(
          tester,
          directory,
          'Markdown',
          'When is the launch – $date.md',
        );
        expect(
          markdown.readAsStringSync(),
          allOf(
            contains(r'Launch on Tuesday \[1\].'),
            contains('## Sources'),
            contains('Design: pilot'),
            contains('Layla'),
            contains('> Launch on Tuesday.'),
          ),
        );
      },
    );
  }

  testWidgets('export menu flips above a trigger near the bottom', (
    tester,
  ) async {
    const triggerKey = ValueKey('low-export-trigger');
    await tester.pumpWidget(
      _app(
        Align(
          alignment: Alignment.bottomLeft,
          child: ExportMenu(
            items: [
              ExportMenuItem(
                icon: Icons.description_outlined,
                label: 'Word',
                onPressed: () {},
              ),
            ],
            builder: (context, menu, _) => OutlinedButton(
              key: triggerKey,
              onPressed: menu.open,
              child: const Text('Export'),
            ),
          ),
        ),
      ),
    );
    final trigger = find.byKey(triggerKey);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    _expectMenu(tester, trigger, {
      'Word': Icons.description_outlined,
    }, above: true);
  });

  testWidgets('visual card saves PNG and a local declarative SVG', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 600,
            child: VisualCanvasBlockView(
              block: VisualCanvasBlock(
                title: 'Pilot flow',
                format: 'SVG',
                source:
                    '<svg viewBox="0 0 100 30"><style>rect{fill:var(--accent)}</style>'
                    '<rect width="50" height="20" onclick="go()"/><script>go()</script>'
                    '<image href="https://example.invalid/load.png"/></svg>',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final date = DateTime.now().toIso8601String().split('T').first;
    final png = await _export(
      tester,
      directory,
      'Save as PNG',
      'Pilot flow – $date.png',
    );
    expect(png.readAsBytesSync().take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    final svg = await _export(
      tester,
      directory,
      'Save as SVG',
      'Pilot flow – $date.svg',
    );
    final xml = XmlDocument.parse(svg.readAsStringSync());
    expect(xml.rootElement.namespaceUri, 'http://www.w3.org/2000/svg');
    expect(xml.rootElement.getAttribute('viewBox'), '0 0 100 30');
    expect(xml.rootElement.childElements.map((e) => e.localName), ['rect']);
    expect(
      xml.rootElement.childElements.single.getAttribute('fill'),
      startsWith('#'),
    );
    expect(
      svg.readAsStringSync(),
      isNot(contains(RegExp(r'onclick|<script|example\.invalid'))),
    );
  });

  testWidgets(
    'saved SVG preserves shapes and labels in unsupported containers',
    (tester) async {
      await tester.pumpWidget(
        _app(
          const VisualCanvasBlockView(
            block: VisualCanvasBlock(
              title: 'Linked diagram',
              format: 'SVG',
              source: '''
<svg viewBox="0 0 100 30">
  <a href="https://example.invalid" transform="translate(4 5)" fill="#345678">
    <rect id="shape" width="12" height="12"/>
    <switch transform="scale(2)"><text id="label" x="16" y="10">Label</text></switch>
  </a>
</svg>''',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final date = DateTime.now().toIso8601String().split('T').first;
      final output = await _export(
        tester,
        directory,
        'Save as SVG',
        'Linked diagram – $date.svg',
      );
      final doc = XmlDocument.parse(output.readAsStringSync());
      final rect = doc.findAllElements('rect').single;
      final label = doc.findAllElements('text').single;
      expect(rect.getAttribute('fill'), '#345678');
      expect(
        (rect.parent as XmlElement).getAttribute('transform'),
        'translate(4 5)',
      );
      expect(label.innerText, 'Label');
      expect(label.getAttribute('fill'), '#345678');
      expect(
        (label.parent as XmlElement).getAttribute('transform'),
        'scale(2)',
      );
      expect(output.readAsStringSync(), isNot(contains('example.invalid')));
    },
  );

  testWidgets('saved SVG keeps the native fill and stroke of each shape', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const VisualCanvasBlockView(
          block: VisualCanvasBlock(
            title: 'Paint styles',
            format: 'SVG',
            source: '''
<svg viewBox="0 0 100 30">
  <style>.outlined { stroke: var(--accent); } .filled { fill: currentColor; }</style>
  <defs>
    <linearGradient id="gradient" gradientUnits="userSpaceOnUse">
      <stop offset="0" stop-color="#000"/>
      <stop offset="1" stop-color="#fff"/>
    </linearGradient>
  </defs>
  <g class="outlined" color="#38506f">
    <rect id="outline" width="12" height="12"/>
    <circle id="filled" class="filled" cx="22" cy="6" r="6"/>
    <text id="label" x="38" y="12">Label</text>
    <rect id="shaded" width="12" height="12" fill="url(#gradient)" stroke="none"/>
  </g>
  <path id="solid" d="M40 15h10v10z"/>
  <polyline id="open" points="60,15 65,25 70,15"/>
</svg>''',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final date = DateTime.now().toIso8601String().split('T').first;
    final output = await _export(
      tester,
      directory,
      'Save as SVG',
      'Paint styles – $date.svg',
    );
    final doc = XmlDocument.parse(output.readAsStringSync());
    XmlElement element(String id) => doc.descendants
        .whereType<XmlElement>()
        .singleWhere((node) => node.getAttribute('id') == id);
    final tokens = AgpThemeTokens.of(tester.element(find.byType(Scaffold)));
    String hex(Color color) =>
        '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

    expect(element('outline').getAttribute('fill'), 'none');
    expect(element('outline').getAttribute('stroke'), hex(tokens.accent));
    expect(element('filled').getAttribute('fill'), '#38506f');
    expect(element('solid').getAttribute('fill'), hex(tokens.textPrimary));
    expect(element('solid').getAttribute('stroke'), 'none');
    expect(element('open').getAttribute('fill'), 'none');
    expect(element('label').getAttribute('stroke'), 'none');
    expect(element('label').getAttribute('fill'), hex(tokens.textPrimary));
    expect(double.parse(element('label').getAttribute('font-size')!), 13);
    expect(element('label').getAttribute('font-family'), 'Lato');
    expect(element('shaded').getAttribute('fill'), 'url(#gradient)');
    expect(element('shaded').getAttribute('stroke'), 'none');
    expect(double.parse(element('gradient').getAttribute('x2')!), 1);
  });
}

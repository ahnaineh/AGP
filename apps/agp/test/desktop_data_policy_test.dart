import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_data_reset.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_notes.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/desktop_retention.dart';
import 'package:agp/desktop_saved_recordings.dart';
import 'package:agp/desktop_settings_page.dart';
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/ui/chat/evidence_inspector.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/settings/privacy_data_section.dart' show formatDataSize;
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'desktop_evidence_integrity_test.dart' show readSource, reply, source;
import 'desktop_integration_test.dart' show offlineProvider;

final _now = DateTime.utc(2026, 11, 22, 12);
final _old = _now.subtract(const Duration(days: 370));
const _spoken = 'The red shuttle leaves at nine.';

String _id(DateTime date, int index) =>
    'capture-${date.microsecondsSinceEpoch}-${index.toRadixString(16)}';

Future<String> _writeAudio(
  MediaLibrary library,
  String id, {
  String part = 'part',
  int frames = 2,
}) async {
  final spec = SegmentSpec(
    sessionId: id,
    trackId: 'microphone',
    epochId: 'initial',
    segmentId: part,
    relativePath: '$id/$part.wav',
    format: PcmFormat(sampleRate: 48000, channels: 1),
    startFrame: 0,
    maxFrames: frames,
  );
  final writer = await library.begin(spec);
  await writer.write(Uint8List(frames * 2));
  await writer.finalize();
  return spec.relativePath;
}

Future<void> _meeting(DesktopController controller, String id, DateTime date) =>
    controller.memory.putMeeting(recordingMeeting(id, date));

class _RetrySpeechCloud extends SpeechCloud {
  bool failing = true;

  @override
  Future<void> validate(SpeechProfile profile, String key) async {}

  @override
  Future<List<SpeechWord>> batch(
    SpeechProfile profile,
    String key,
    File wav,
  ) async {
    if (failing) throw const SpeechFailure('Fixture transcription failed.');
    return [
      (start: 0, end: 0.05, text: 'Recovered', speaker: '1', overlap: false),
    ];
  }
}

Future<DesktopRetention> _service(
  DesktopController controller, {
  bool Function()? transcribing,
}) async {
  final capture = await DesktopCaptureHost.open(controller.directory);
  final headsUp = DesktopHeadsUp(controller.directory, connection: () => null);
  final retention = DesktopRetention(
    controller: controller,
    capture: capture,
    headsUp: headsUp,
    transcribing: transcribing ?? () => false,
    now: () => _now,
  );
  addTearDown(() async {
    await retention.stop();
    retention.dispose();
    headsUp.dispose();
    await capture.close();
  });
  return retention;
}

void main() {
  late Directory workspace;
  late DesktopController controller;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('agp-data-policy-');
    controller = await DesktopController.open(workspace);
  });
  tearDown(() async {
    await controller.close();
    await workspace.delete(recursive: true);
  });

  test(
    'fake clock previews all audio and meeting settings at their boundaries',
    () async {
      final library = await MediaLibrary.open(
        libraryRoot: Directory(p.join(workspace.path, 'media')),
      );
      final ages = <Duration>[
        const Duration(seconds: -1),
        for (final days in [0, 1, 3, 7, 30, 90, 365]) Duration(days: days),
      ];
      for (final (index, age) in ages.indexed) {
        final date = _now.subtract(age);
        final id = _id(date, index);
        await _meeting(controller, id, date);
        controller.notes.setTranscriptionState(
          id,
          RecordingTranscription.complete,
        );
        await _writeAudio(library, id);
      }
      await library.close();
      await controller.refresh();
      final retention = await _service(controller);

      const audioCounts = [7, 6, 5, 4, 3, 0];
      for (final period in AudioRetention.values) {
        final plan = await retention.preview((
          audio: period,
          meetings: MeetingRetention.forever,
        ));
        expect(plan.files, (
          files: audioCounts[period.index],
          bytes: audioCounts[period.index] * 48,
        ));
        expect(plan.meetings, isEmpty);
      }
      const meetingCounts = [0, 3, 2, 1];
      for (final period in MeetingRetention.values) {
        final plan = await retention.preview((
          audio: AudioRetention.forever,
          meetings: period,
        ));
        expect(plan.meetings, hasLength(meetingCounts[period.index]));
        expect(plan.files.files, 0);
      }
    },
  );

  test('protects active capture, running and failed transcription, and untranscribed audio', () async {
    final library = await MediaLibrary.open(
      libraryRoot: Directory(p.join(workspace.path, 'media')),
    );
    final active = _id(_old, 1);
    final running = _id(_old, 2);
    final failed = _id(_old, 3);
    final complete = _id(_old, 4);
    final untranscribed = _id(_old, 5);
    final legacyPartial = _id(_old, 6);
    controller.notes.startCapture(active, _old);
    for (final id in [
      active,
      running,
      failed,
      complete,
      untranscribed,
      legacyPartial,
    ]) {
      await _meeting(controller, id, _old);
      await _writeAudio(library, id);
    }
    final missing = await _writeAudio(library, legacyPartial, part: 'missing');
    await File(p.join(workspace.path, 'media', missing)).delete();
    await library.close();
    controller.notes.setTranscriptionState(
      active,
      RecordingTranscription.complete,
    );
    controller.notes.setTranscriptionState(
      running,
      RecordingTranscription.running,
    );
    controller.notes.setTranscriptionState(
      failed,
      RecordingTranscription.retry,
    );
    controller.notes.setTranscriptionState(
      complete,
      RecordingTranscription.complete,
    );
    controller.notes.setTranscriptionState(
      legacyPartial,
      RecordingTranscription.complete,
    );
    await controller.refresh();

    var inFlight = true;
    final retention = await _service(controller, transcribing: () => inFlight);
    const policy = (
      audio: AudioRetention.afterTranscription,
      meetings: MeetingRetention.month,
    );
    await expectLater(retention.preview(policy), throwsStateError);
    await retention.sweep();
    expect(retention.policy, defaultRetention);

    inFlight = false;
    final plan = await retention.preview(policy);
    expect(plan.audio.keys, [complete]);
    expect(plan.meetings, {complete});
    expect(
      plan.keptRecordings.keys,
      unorderedEquals([running, failed, untranscribed, legacyPartial]),
    );
    await retention.apply(policy, plan);

    for (final id in [active, running, failed, untranscribed, legacyPartial]) {
      expect(
        File(p.join(workspace.path, 'media', id, 'part.wav')).existsSync(),
        true,
      );
    }
    expect(
      File(p.join(workspace.path, 'media', complete, 'part.wav')).existsSync(),
      false,
    );
    expect(await controller.memory.isMeetingDeleted(active), false);
    expect(
      controller.notes.transcriptionState(failed),
      RecordingTranscription.retry,
    );
  });

  test('an expired meeting remains transcribable until a failed recording finishes', () async {
    final id = _id(_old, 1);
    final root = Directory(p.join(workspace.path, 'media'));
    final library = await MediaLibrary.open(libraryRoot: root);
    final wav = await _writeAudio(library, id, frames: 4800);
    await library.close();
    await _meeting(controller, id, _old);
    await controller.refresh();

    final retention = await _service(controller);
    final capture = retention.capture!;
    final recordings = DesktopSavedRecordings(
      memory: controller.memory,
      inspectMedia: capture.inspectMedia,
    );
    final cloud = _RetrySpeechCloud();
    final profiles = DesktopSpeechProfiles(workspace, cloud: cloud);
    final speech = DesktopSpeechRun(
      profiles: profiles,
      memory: controller.memory,
      mediaRoot: root,
      inspectMedia: capture.inspectMedia,
      save: controller.withFinalizedSourceBatch,
      onRecordingState: controller.notes.setTranscriptionState,
      onSaved: (_, _, _) async => controller.refresh(),
    );
    addTearDown(speech.dispose);
    final profile = profiles.profile(SpeechProvider.deepgram);
    await profiles.validateAndSave(profile, 'fixture-key');
    await expectLater(speech.batch(id, profile), throwsA(isA<SpeechFailure>()));
    expect(
      controller.notes.transcriptionState(id),
      RecordingTranscription.retry,
    );

    const policy = (
      audio: AudioRetention.day,
      meetings: MeetingRetention.month,
    );
    await retention.apply(policy, await retention.preview(policy));
    expect((await recordings.recordings()).map((recording) => recording.id), [
      id,
    ]);
    expect(await controller.memory.isMeetingDeleted(id), isFalse);

    cloud.failing = false;
    await speech.batch(id, profile);
    expect(
      controller.notes.transcriptionState(id),
      RecordingTranscription.complete,
    );
    expect(await controller.memory.listSources(meetingId: id), isNotEmpty);
    await retention.sweep();
    expect(await controller.memory.isMeetingDeleted(id), isTrue);
    expect(await File(p.join(root.path, wav)).exists(), isFalse);
  });

  test('confirmed policy is loaded and applied on next startup', () async {
    final retention = await _service(controller);
    const policy = (
      audio: AudioRetention.forever,
      meetings: MeetingRetention.month,
    );
    await retention.apply(policy, await retention.preview(policy));
    await _meeting(controller, 'old-meeting', _old);
    await controller.refresh();
    await retention.start();
    expect(retention.policy, policy);
    expect(await controller.memory.isMeetingDeleted('old-meeting'), true);
    expect(retention.headsUp.meetings, isEmpty);
  });

  testWidgets('a cited answer reopens after retention with a deleted source', (
    tester,
  ) async {
    late SourceRef ref;
    await tester.runAsync(() async {
      await _meeting(controller, 'old-meeting', _old);
      final input = source('shuttle', meeting: 'old-meeting');
      await controller.memory.ingest(input);
      controller.configure(offlineProvider());
      var requests = 0;
      await controller.ask(
        'When does the shuttle leave?',
        client: MockClient((_) async {
          return ++requests == 1
              ? readSource('shuttle')
              : reply(_spoken, cites: ['S1']);
        }),
      );
      expect(controller.turns, hasLength(1));
      final retention = await _service(controller);
      const policy = (
        audio: AudioRetention.forever,
        meetings: MeetingRetention.month,
      );
      await retention.apply(policy, await retention.preview(policy));
      await retention.stop();
      await controller.close();
      controller = await DesktopController.open(workspace);
      expect(controller.turns.single.question, 'When does the shuttle leave?');
      final saved = controller.turns.single.answer!['evidence'] as List;
      ref = SourceRef.fromJson(Map<String, dynamic>.from(saved.single as Map));
      expect(ref.sourceId, 'shuttle');
      expect(await controller.memory.readSource('shuttle'), isNull);
      expect(await controller.memory.sourceDeletedByRetention('shuttle'), true);
    });

    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (value) {
            context = value;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.runAsync(() async {
      final entry = await verifyTranscriptEvidence(
        context,
        controller: controller,
        ref: ref,
      );
      expect(entry.text, deletedByRetention);
      expect(entry.save, isNull);
      expect(entry.meetingId, isNull);
    });
  });

  for (final action in DataReset.values) {
    test(
      '${action.name} resumes after interruption and has the expected scope',
      () async {
        const meeting = 'reset-fixture';
        await _meeting(controller, meeting, _old);
        await controller.memory.ingest(
          source('reset-passage', meeting: meeting),
        );
        controller.personalMemory.save(statement: 'Personal fixture');
        controller.notes.addUser(meeting, 'user-note', 'User fixture');
        controller.notes.addAssistant(
          meeting,
          'assistant-note',
          'Assistant fixture',
          passage: SourceRef(
            sourceId: 'reset-passage',
            revision: 1,
            startUtf16: 0,
            endUtf16: 3,
          ),
        );
        final headsUp = DesktopHeadsUp(workspace, connection: () => null);
        headsUp.setTimeZone('Asia/Beirut');
        headsUp.dispose();
        await controller.close();
        final fixtures = {
          'media/recording.wav': {DataReset.audio},
          'meeting-records-v1.sqlite': {DataReset.meetings},
          'request-fixture.jsonl': {DataReset.chat},
          'note-suggestion-fixture.jsonl': {
            DataReset.assistant,
            DataReset.meetings,
          },
          'integrations-v1.sqlite3': {DataReset.integrations},
          'ui-preferences.json': {DataReset.settings},
          'embedding-models/download.bin': <DataReset>{},
        };
        for (final path in fixtures.keys) {
          final file = File(p.join(workspace.path, path));
          await file.parent.create(recursive: true);
          await file.writeAsString('fixture');
        }
        final reset = DesktopDataReset(workspace);
        final usage = (await reset.usage())[action]!;
        expect(usage.removed.files, greaterThan(0));
        expect(usage.affected.bytes, greaterThanOrEqualTo(usage.removed.bytes));
        await reset.stage(action);
        await expectLater(
          reset.recover(
            const DesktopProviderKeyring(),
            afterStep: (step) {
              if (step != 'provider keys') {
                throw StateError('simulated interruption');
              }
            },
          ),
          throwsStateError,
        );
        expect(
          File(p.join(workspace.path, '.pending-data-reset')).existsSync(),
          true,
        );
        controller = await DesktopController.open(workspace);
        expect(
          File(p.join(workspace.path, '.pending-data-reset')).existsSync(),
          false,
        );
        final all = action == DataReset.everything;
        for (final entry in fixtures.entries) {
          expect(
            File(p.join(workspace.path, entry.key)).existsSync(),
            !all && !entry.value.contains(action),
            reason: entry.key,
          );
        }
        expect(
          await controller.memory.readSource('reset-passage') != null,
          !all && action != DataReset.meetings,
        );
        expect(
          controller.personalMemory.entries().isNotEmpty,
          !all && action != DataReset.assistant,
        );
        expect(
          controller.notes.list(meeting).map((note) => note.author).toSet(),
          all || action == DataReset.meetings
              ? <String>{}
              : action == DataReset.assistant
              ? {'user'}
              : {'user', 'assistant'},
        );
      },
    );
  }

  testWidgets(
    'privacy and reset show storage, nonzero counts and a separate danger zone',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      Future<void> waitFor(Finder finder) async {
        for (var attempt = 0; attempt < 100; attempt++) {
          await tester.pumpAndSettle();
          if (finder.evaluate().isNotEmpty) return;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      }

      final retention = await tester.runAsync(() async {
        await _meeting(controller, 'old-meeting', _old);
        await controller.refresh();
        final model = File(
          p.join(workspace.path, 'embedding-models', 'model.bin'),
        );
        await model.parent.create();
        final handle = await model.open(mode: FileMode.write);
        await handle.truncate(440100);
        await handle.close();
        final audio = File(
          p.join(workspace.path, 'media', 'fixture', 'recording.wav'),
        );
        await audio.parent.create(recursive: true);
        await audio.writeAsBytes(Uint8List(1000));
        return _service(controller);
      });
      final resets = <DataReset>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: UiPreferences.defaults.themeDataFor(Brightness.light),
          home: Scaffold(
            body: DesktopSettingsPage(
              controller: controller,
              profiles: null,
              capture: null,
              retention: retention!,
              resetWorkspace: (action) async => resets.add(action),
              leave: () {},
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Privacy & data').first);
        await waitFor(find.text('440.1 KB'));
      });
      expect(find.text('Storage'), findsOneWidget);
      expect(find.text('Downloaded models'), findsOneWidget);
      expect(find.text('440.1 KB'), findsOneWidget);
      expect(find.text('Keep audio recordings'), findsOneWidget);
      expect(find.text('Keep meetings and transcripts'), findsOneWidget);
      expect(
        find.byType(DropdownButtonFormField<MeetingRetention>),
        findsNothing,
      );
      await tester.tap(find.byType(DropdownButton<MeetingRetention>));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('1 month').last);
        await waitFor(find.text('Change retention?'));
      });
      expect(
        find.textContaining('1 meeting and 0 audio files (0 B)'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(retention.policy, defaultRetention);
      await tester.runAsync(() async {
        await tester.ensureVisible(find.text('Reset and delete data'));
        await tester.tap(find.text('Reset and delete data'));
        await waitFor(find.textContaining(RegExp(r'^1 recording · ')));
      });
      final zone = find.byKey(const ValueKey('reset-danger-zone'));
      final dangerTitle = find.descendant(
        of: zone,
        matching: find.text('Danger zone'),
      );
      expect(dangerTitle, findsOneWidget);
      expect(
        tester.widget<Text>(dangerTitle).style?.color,
        Theme.of(tester.element(dangerTitle)).colorScheme.error,
      );
      expect(
        find.descendant(of: zone, matching: find.text('Erase everything')),
        findsNothing,
      );
      expect(find.textContaining(RegExp(r'^1 recording · ')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^1 meeting · ')), findsOneWidget);
      expect(find.text('Empty'), findsNWidgets(3));
      expect(find.textContaining('0 items'), findsNothing);
      final settings = find
          .ancestor(of: find.text('Settings'), matching: find.byType(InkWell))
          .first;
      expect(
        find.descendant(of: settings, matching: find.byType(Text)),
        findsNWidgets(2),
      );
      expect(
        find.descendant(of: zone, matching: find.text('Erase everything…')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: zone, matching: find.text('Settings')),
        findsNothing,
      );
      expect(
        tester.getBottomLeft(find.text('Settings')).dy,
        lessThan(tester.getTopLeft(zone).dy),
      );

      Future<void> openConfirmation(String action, String question) async {
        await tester.runAsync(() async {
          await tester.ensureVisible(find.text(action));
          await tester.tap(find.text(action));
          await waitFor(find.text(question));
        });
      }

      await openConfirmation('Chat history', 'Delete chat history?');
      expect(find.text('Delete chat history?'), findsOneWidget);
      expect(find.text('Nothing is stored yet.'), findsOneWidget);
      expect(find.text("This can't be undone."), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      });

      await openConfirmation('Erase everything…', 'Erase everything?');
      expect(find.text('Erase everything?'), findsOneWidget);
      expect(find.text('• 1 meeting'), findsOneWidget);
      expect(find.text('Nothing is stored yet.'), findsNothing);
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining(
            RegExp(r'• 0 |0 (chat messages|recordings|assistant notes)'),
          ),
        ),
        findsNothing,
      );
      expect(
        find.text(
          "You'll be signed out of connected accounts, and AGP will restart with an empty workspace.",
        ),
        findsOneWidget,
      );
      final erase = find.widgetWithText(FilledButton, 'Erase everything');
      expect(tester.widget<FilledButton>(erase).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'Erase');
      await tester.pump();
      expect(tester.widget<FilledButton>(erase).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'erase');
      await tester.pump();
      expect(tester.widget<FilledButton>(erase).onPressed, isNotNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(resets, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );
  test('storage sizes use decimal units with one decimal place', () {
    expect(formatDataSize(0), '0 B');
    expect(formatDataSize(440100), '440.1 KB');
    expect(formatDataSize(5400000), '5.4 MB');
    expect(formatDataSize(1200000000), '1.2 GB');
  });
}

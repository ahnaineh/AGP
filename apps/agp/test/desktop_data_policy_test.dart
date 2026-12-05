import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_agent_actions.dart';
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
import 'package:agp/desktop_speech_dialog.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/desktop_transcription_identity.dart';
import 'package:agp/desktop_transcription_vocabulary.dart' show VocabularyTerm;
import 'package:agp/main.dart' show EraseRecoveryPage, launchDesktop;
import 'package:agp/ui/meetings/meeting_import_sheet.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:agp/ui/chat/evidence_inspector.dart';
import 'package:agp/ui/meetings/meetings_workspace.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/settings/privacy_data_section.dart'
    show PrivacyDataSection, formatDataSize;
import 'package:agp_agent/agp_agent.dart' show BeginProviderUsage;
import 'package:agp_capture/agp_capture.dart' show captureClock;
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'support/desktop_speech_fixture.dart';
import 'desktop_evidence_integrity_test.dart' show readSource, reply, source;
import 'desktop_integration_test.dart'
    show call, offlineProvider, openAiResponse;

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
  int startFrame = 0,
  String track = 'microphone',
  int sample = 0,
  List<MediaGap> gaps = const [],
}) async {
  final spec = SegmentSpec(
    sessionId: id,
    trackId: track,
    epochId: 'initial',
    segmentId: part,
    relativePath: '$id/$part.wav',
    format: PcmFormat(sampleRate: 48000, channels: 1),
    startFrame: startFrame,
    maxFrames: frames,
    gaps: gaps,
  );
  final writer = await library.begin(spec);
  await writer.write(Uint8List.fromList(List.filled(frames * 2, sample)));
  await writer.finalize();
  return spec.relativePath;
}

Future<void> _meeting(DesktopController controller, String id, DateTime date) =>
    controller.memory.putMeeting(recordingMeeting(id, date));

SourceInput _localizedSource(
  String id,
  String language, {
  String? meeting,
  SourceKind kind = SourceKind.transcript,
}) => SourceInput(
  eventId: '$id-1',
  sourceId: id,
  revision: 1,
  kind: kind,
  content: _spoken,
  recordedAt: _old,
  ingestedAt: _old,
  finalized: true,
  meetingId: meeting,
  language: language,
);

class _RetrySpeechCloud extends SpeechCloud {
  bool failing = true;
  List<SpeechWord> Function(List<int>)? decode;

  @override
  Future<void> validate(SpeechProfile profile, String key) async {}

  @override
  Future<List<SpeechWord>> batch(
    SpeechProfile profile,
    String key,
    File wav, {
    BeginProviderUsage? beginUsage,
    int? sampleRate,
    void Function()? beforeDispatch,
    List<VocabularyTerm> vocabulary = const [],
  }) async {
    beforeDispatch?.call();
    if (failing) throw const SpeechFailure('Fixture transcription failed.');
    if (decode case final provider?) return provider(await wav.readAsBytes());
    return [
      (
        start: 0,
        end: wav.lengthSync() == 9644 ? 0.1 : 0.05,
        text: 'Recovered',
        speaker: '1',
        overlap: false,
        language: 'en-US',
      ),
    ];
  }
}

class _ResetKeyring implements ProviderKeyring {
  bool locked = true;
  final removed = <String>[];

  @override
  Future<String> read(String id) => throw UnimplementedError();

  @override
  Future<void> write(String id, String key) => throw UnimplementedError();

  @override
  Future<void> remove(String id) async {
    if (locked) throw ProviderKeyringException(KeyringProblem.locked);
    removed.add(id);
  }
}

Future<DesktopRetention> _service(
  DesktopController controller, {
  bool Function()? transcribing,
  DateTime Function()? now,
  Duration Function()? elapsed,
  RetentionClock? clock,
}) async {
  final capture = await DesktopCaptureHost.open(controller.directory);
  final headsUp = DesktopHeadsUp(controller.directory, connection: () => null);
  final retention = DesktopRetention(
    controller: controller,
    capture: capture,
    headsUp: headsUp,
    transcribing: transcribing ?? () => false,
    now: now ?? () => _now,
    elapsed: elapsed,
    clock: clock,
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
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late Directory workspace;
  late DesktopController controller;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('agp-data-policy-');
    controller = await DesktopController.open(workspace);
    // These tests let the assistant write without the approval card.
    await controller.agentActions.setMode(AgentActionMode.auto);
  });
  tearDown(() async {
    await controller.close();
    await workspace.delete(recursive: true);
  });

  Future<void> saveSilentWavProof(RecoveryEntry entry, DateTime date) async {
    final spec = entry.spec;
    await controller.memory.commitCaptureWindow(
      meeting: recordingMeeting(spec.sessionId, date),
      decoder: 'fixture',
      windowId: 'silent/${spec.identity}',
      fingerprint: entry.sha256!,
      segments: [],
      processedWavs: {spec.identity},
      wavDigests: {spec.identity: entry.sha256!},
    );
    controller.notes.markTranscribedWavs(spec.sessionId, {
      spec.relativePath: entry.sha256!,
    });
  }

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
      for (final entry in (await library.reconcileCatalog()).segments) {
        final index = int.parse(
          entry.spec.sessionId.split('-').last,
          radix: 16,
        );
        await saveSilentWavProof(entry, _now.subtract(ages[index]));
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
    final ready = (await library.reconcileCatalog()).segments.firstWhere(
      (entry) => entry.spec.sessionId == complete,
    );
    await saveSilentWavProof(ready, _old);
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

    final launch = DateTime.now();
    var elapsed = Duration.zero;
    final retention = await _service(
      controller,
      now: () => launch.add(elapsed),
      elapsed: () => elapsed,
    );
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
      recordingNotes: controller.notes,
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
    expect(await controller.memory.isMeetingDeleted(id), isFalse);
    expect(await File(p.join(root.path, wav)).exists(), isFalse);
    elapsed = const Duration(days: 8);
    await retention.sweep();
    expect(await controller.memory.isMeetingDeleted(id), isTrue);
  });

  const monthAndAudio = (
    audio: AudioRetention.afterTranscription,
    meetings: MeetingRetention.month,
  );
  const monthOnly = (
    audio: AudioRetention.forever,
    meetings: MeetingRetention.month,
  );

  Future<(String, File)> oldRecording({List<MediaGap> gaps = const []}) async {
    final id = _id(_old, 1);
    final root = Directory(p.join(workspace.path, 'media'));
    final library = await MediaLibrary.open(libraryRoot: root);
    final wav = await _writeAudio(library, id, frames: 4800, gaps: gaps);
    await library.close();
    await _meeting(controller, id, _old);
    await controller.refresh();
    return (id, File(p.join(root.path, wav)));
  }

  Future<void> finishBatch(
    DesktopRetention retention,
    String id, {
    bool failing = false,
    List<SpeechWord> Function(List<int>)? decode,
  }) async {
    final capture = retention.capture!;
    final profiles = DesktopSpeechProfiles(
      workspace,
      cloud: _RetrySpeechCloud()
        ..failing = failing
        ..decode = decode,
    );
    final profile = profiles.profile(SpeechProvider.deepgram);
    await profiles.validateAndSave(profile, 'fixture-key');
    final speech = DesktopSpeechRun(
      profiles: profiles,
      memory: controller.memory,
      mediaRoot: capture.mediaRoot,
      inspectMedia: capture.inspectMedia,
      save: controller.withFinalizedSourceBatch,
      onRecordingState: controller.notes.setTranscriptionState,
      recordingNotes: controller.notes,
      onSaved: (_, _, _) => controller.refresh(),
    );
    try {
      await speech.batch(id, profile);
    } finally {
      speech.dispose();
    }
  }

  test('unbacked legacy checksum cannot authorize audio retention', () async {
    final (id, _) = await oldRecording();
    final retention = await _service(controller);
    final wav = (await retention.capture!.inspectMedia())!.segments.single;
    controller.notes.markTranscribedWavs(id, {
      wav.spec.relativePath: wav.sha256!,
    });
    controller.notes.setTranscriptionState(id, RecordingTranscription.complete);
    expect((await retention.preview(monthAndAudio)).audio, isEmpty);
  });

  test(
    'legacy silent repair preserves verified proof without uploading',
    () async {
      final (id, _) = await oldRecording();
      final retention = await _service(controller);
      final wav = (await retention.capture!.inspectMedia())!.segments.single;
      final fingerprint = transcriptionDigest([
        [wav.spec.toJson(), wav.sha256, wav.frames],
      ]);
      await controller.memory.commitCaptureWindow(
        meeting: controller.meetings.single,
        decoder: 'diarized-batch-v1/deepgram',
        windowId: '$id/diarized-repair/$fingerprint',
        fingerprint: fingerprint,
        segments: [],
      );
      controller.notes.markTranscribedWavs(id, {
        wav.spec.relativePath: wav.sha256!,
      });
      controller.notes.setTranscriptionState(
        id,
        RecordingTranscription.complete,
      );
      var uploads = 0;
      await finishBatch(
        retention,
        id,
        decode: (_) {
          uploads++;
          return [];
        },
      );
      expect(uploads, 0);
      expect(await controller.memory.boundCaptureWavDigests(id), {
        wav.spec.identity: wav.sha256,
      });
      expect((await retention.preview(monthAndAudio)).audio, hasLength(1));
    },
  );

  for (final repaired in [true, false]) {
    test(
      repaired
          ? 'legacy repair retains both previously transcribed WAVs'
          : 'legacy main retry sends only the two restored WAVs',
      () async {
        final (id, _) = await oldRecording();
        final root = Directory(p.join(workspace.path, 'media'));
        final lib = await MediaLibrary.open(libraryRoot: root);
        for (final (part, start, sample) in [
          ('b', 4800, 22),
          ('c', 9600, 33),
          ('d', 14400, 44),
        ].take(repaired ? 1 : 3)) {
          await _writeAudio(
            lib,
            id,
            part: part,
            frames: 4800,
            startFrame: start,
            sample: sample,
          );
        }
        final entries = await lib.reconcile();
        await lib.close();
        RecoveryEntry entry(String part) =>
            entries.singleWhere((e) => e.spec.segmentId == part);
        String fingerprint(List<String> parts) => transcriptionDigest([
          for (final part in parts)
            [entry(part).spec.toJson(), entry(part).sha256, entry(part).frames],
        ]);
        SourceInput passage(String mode, int start, int index) => SourceInput(
          eventId: '$mode-$index',
          sourceId: 'asr/$id/microphone/initial/$mode/mono/1-$index',
          revision: 1,
          kind: SourceKind.transcript,
          content: 'Saved $start',
          recordedAt: _old,
          ingestedAt: _old,
          finalized: true,
          meetingId: id,
          startMs: start,
          endMs: start + 90,
        );
        await controller.memory.commitCaptureWindow(
          meeting: controller.meetings.single,
          decoder: 'diarized-batch-v1/deepgram',
          windowId: '$id/diarized',
          fingerprint: fingerprint(repaired ? ['part'] : ['c', 'part']),
          segments: [
            passage('batch', 0, 0),
            if (!repaired) passage('batch', 200, 1),
          ],
        );
        if (repaired) {
          await controller.memory.commitCaptureWindow(
            meeting: controller.meetings.single,
            decoder: 'diarized-batch-v1/deepgram',
            windowId: '$id/diarized-repair/legacy',
            fingerprint: fingerprint(['b']),
            segments: [passage('batch-repair-legacy', 100, 0)],
          );
          controller.notes.markTranscribedWavs(id, {
            for (final wav in entries) wav.spec.relativePath: wav.sha256!,
          });
        }
        controller.notes.setTranscriptionState(
          id,
          RecordingTranscription.complete,
        );
        final sent = <int>[];
        await finishBatch(
          await _service(controller),
          id,
          decode: (wav) {
            sent.add(wav[44]);
            return [
              (
                start: 0,
                end: 0.05,
                text: 'Restored',
                speaker: '1',
                overlap: false,
                language: 'en',
              ),
            ];
          },
        );
        expect(sent, repaired ? isEmpty : [22, 44]);
      },
    );
  }

  test(
    'reset after expiry clears deletion proof and rebuilds the WAV',
    () async {
      final (id, wav) = await oldRecording();
      final before = await _service(controller);
      await finishBatch(before, id);
      await before.apply(monthOnly, await before.preview(monthOnly));
      expect(await controller.memory.meetingDeletedByRetention(id), isTrue);
      await before.stop();
      await before.capture!.close();
      await DesktopDataReset(workspace).stage(DataReset.meetings);
      await controller.close();
      controller = await DesktopController.open(workspace);
      final after = await _service(controller);
      final preview = await after.preview(monthAndAudio);
      var uploads = 0;
      await finishBatch(
        after,
        id,
        decode: (_) {
          uploads++;
          return [
            (
              start: 0,
              end: 0.1,
              text: 'Rebuilt',
              speaker: '1',
              overlap: false,
              language: 'en',
            ),
          ];
        },
      );
      expect(
        (preview.audio.isEmpty, uploads, await wav.exists()),
        (true, 1, true),
      );
      expect(await controller.memory.rebuiltMeetingForRecording(id), isNotNull);
    },
  );

  test(
    'legacy Notes UI receipt protects ownership after a later chat revision',
    () async {
      const meeting = 'legacy-ui';
      final note = controller.notes.applyCorrection(
        runId: 'create',
        meetingId: meeting,
        text: 'Chat fact',
      );
      final db = sqlite3.open(p.join(workspace.path, 'meeting-notes.sqlite'));
      db.execute("UPDATE notes SET author='user' WHERE id=?", [note.noteId]);
      db.close();
      controller.notes.acceptSuggestion(
        controller.notes.readNote(note)!,
        'Edited in Notes',
        [],
      );
      controller.notes.applyCorrection(
        runId: 'revise',
        meetingId: meeting,
        noteId: note.noteId,
        text: 'Later chat wording',
      );
      await controller.close();
      final old = sqlite3.open(p.join(workspace.path, 'meeting-notes.sqlite'));
      old.execute('ALTER TABLE notes DROP COLUMN user_written');
      old.userVersion = 0;
      old.close();
      await DesktopDataReset(workspace).stage(DataReset.assistant);
      controller = await DesktopController.open(workspace);
      expect(controller.notes.list(meeting).single.userWritten, isTrue);
      expect(controller.notes.list(meeting).single.text, 'Later chat wording');
    },
  );

  test('batch rollover numbers distinct request speakers separately', () async {
    final (id, _) = await oldRecording();
    final lib = await MediaLibrary.open(
      libraryRoot: Directory(p.join(workspace.path, 'media')),
    );
    await _writeAudio(
      lib,
      id,
      part: 'b',
      startFrame: 4800,
      frames: 4800,
      sample: 22,
    );
    await lib.close();
    final r = await _service(controller);
    await finishBatch(
      r,
      id,
      decode: (wav) => [
        (
          start: 0,
          end: 0.1,
          text: 'Part ${wav[44]}',
          speaker: '${wav[44]}',
          overlap: false,
          language: 'en',
        ),
      ],
    );
    final rows =
        (await controller.memory.listSources(meetingId: id))
            .map((r) => r.input)
            .toList()
          ..sort((a, b) => a.startMs!.compareTo(b.startMs!));
    expect(rows.map((row) => row.speakerLabel), ['Speaker 1', 'Speaker 2']);
  });

  for (final action in [
    'retry',
    'edit',
    'delete',
    'exclude',
    'socket failure',
  ]) {
    test('partial live WAV: $action', () async {
      final (id, _) = await oldRecording();
      final root = Directory(p.join(workspace.path, 'media'));
      final lib = await MediaLibrary.open(libraryRoot: root);
      final failure = action == 'socket failure';
      if (failure) {
        await _writeAudio(
          lib,
          id,
          part: 'first',
          startFrame: 4800,
          frames: 48000,
          sample: 11,
        );
      }
      await _writeAudio(
        lib,
        id,
        part: 'long',
        startFrame: failure ? 52800 : 4800,
        frames: failure ? 48000 : 120000,
        sample: 22,
      );
      await lib.close();
      final fixture = await SpeechFixture.open();
      addTearDown(fixture.close);
      fixture
        ..deepgramLanguage = SpeechOption.bilingual
        ..finalCovers = 1
        ..metadataSeconds = 1
        ..deepgramFinal = [
          (
            start: 0,
            end: 0.1,
            text: 'Live words',
            speaker: '0',
            overlap: false,
            language: 'en',
          ),
        ];
      final profiles = DesktopSpeechProfiles(workspace, cloud: fixture.cloud);
      addTearDown(profiles.dispose);
      await profiles.validateAndSave(
        profiles.profile(SpeechProvider.deepgram),
        'fixture-dg',
      );
      profiles.setDispatch(SpeechDispatch.live);
      final retention = await _service(controller);
      final speech = DesktopSpeechRun(
        profiles: profiles,
        memory: controller.memory,
        mediaRoot: root,
        inspectMedia: retention.capture!.inspectMedia,
        save: controller.withFinalizedSourceBatch,
        onRecordingState: controller.notes.setTranscriptionState,
        recordingNotes: controller.notes,
        onSaved: (_, _, _) => controller.refresh(),
      );
      addTearDown(speech.dispose);
      Future<void> waitFor(bool Function() condition) async {
        final timer = Stopwatch()..start();
        while (!condition() && timer.elapsed < const Duration(seconds: 6)) {
          await Future<void>.delayed(const Duration(milliseconds: 12));
        }
        expect(condition(), isTrue);
      }

      speech.startCapture(id);
      final inputs = failure
          ? [('first', 4800), ('long', 52800)]
          : [('long', 4800)];
      if (failure) {
        fixture.deepgramFinal = [
          (
            start: 0,
            end: 0.05,
            text: 'Live words',
            speaker: '0',
            overlap: false,
            language: 'en',
          ),
        ];
      }
      for (final (index, (part, start)) in inputs.indexed) {
        final pcm = await File(p.join(root.path, id, '$part.wav'))
            .readAsBytes();
        speech.addPcm(
          'microphone',
          'initial',
          PcmFormat(sampleRate: 48000, channels: 1),
          start,
          Uint8List.sublistView(pcm, 44),
          captureClock.elapsed,
          wavId: '$id/microphone/initial/$part',
        );
        await waitFor(() => speech.liveCaptions.finalCount == index + 1);
      }
      if (failure) {
        await waitFor(() => fixture.sockets.length == 1);
        fixture.failClose = true;
      }
      speech.endCapture(id, false);
      await speech.wait();
      final rows = await controller.memory.listSources(meetingId: id);
      if (failure) {
        expect(rows.single.input.content, 'Live words');
        expect(await controller.memory.boundCaptureWavs(id), {
          '$id/microphone/initial/first',
        });
      } else {
        expect(rows.single.input.content, 'Live words');
        expect(
          controller.notes.transcriptionState(id),
          RecordingTranscription.retry,
        );
        expect(await controller.memory.boundCaptureWavs(id), isEmpty);
        expect(controller.notes.transcribedWavs(id), isEmpty);
        switch (action) {
          case 'edit':
            await controller.changeTranscript(
              rows.single.input,
              text: 'User edit',
              reason: 'Correction',
            );
          case 'delete':
            await controller.changeTranscript(rows.single.input);
          case 'exclude':
            await controller.memory.excludeSource(
              rows.single.input.sourceId,
              operationId: 'withdraw',
            );
        }
      }
      final sent = <int>[];
      await finishBatch(
        retention,
        id,
        decode: (wav) {
          sent.add(wav[44]);
          return [
            (
              start: 0,
              end: 0.05,
              text: 'Whole WAV',
              speaker: '0',
              overlap: false,
              language: 'en',
            ),
          ];
        },
      );
      // The short pre-existing WAV is independent of the partial live item.
      expect(sent.contains(22), failure || action == 'retry');
      if (failure) expect(sent, [0, 22]);
      if (action == 'retry') {
        expect(
          (await controller.memory.listSources(meetingId: id))
              .map((row) => row.input.content),
          everyElement('Whole WAV'),
        );
      }
    });
  }

  for (final replaceAudio in [false, true]) {
    test(
      'retry reconciles a committed WAV after a crash ${replaceAudio ? 'with replaced audio' : 'with verified audio'}',
      () async {
        final (id, wav) = await oldRecording();
        final before = await _service(controller);
        final capture = before.capture!;
        final root = capture.mediaRoot;
        final profiles = DesktopSpeechProfiles(
          workspace,
          cloud: _RetrySpeechCloud()..failing = false,
        );
        final profile = profiles.profile(SpeechProvider.deepgram);
        await profiles.validateAndSave(profile, 'fixture-key');
        final interrupted = DesktopSpeechRun(
          profiles: profiles,
          memory: controller.memory,
          mediaRoot: root,
          inspectMedia: capture.inspectMedia,
          save: (commit) async {
            await controller.withFinalizedSourceBatch(commit);
            throw StateError('Interrupted after committing the WAV binding');
          },
          onRecordingState: (recording, state) {
            if (state == RecordingTranscription.running) {
              controller.notes.setTranscriptionState(recording, state);
            }
          },
          onSaved: (_, _, _) async {},
        );
        try {
          await expectLater(interrupted.batch(id, profile), throwsStateError);
        } finally {
          interrupted.dispose();
          profiles.dispose();
        }
        expect(await controller.memory.boundCaptureWavs(id), hasLength(1));
        expect(
          controller.notes.transcriptionState(id),
          RecordingTranscription.running,
        );
        expect(controller.notes.transcribedWavs(id), isEmpty);
        final original = await TranscriptionFileIdentity.read(wav);
        await before.stop();
        await capture.close();
        await controller.close();

        if (replaceAudio) {
          final bytes = await wav.readAsBytes();
          bytes[bytes.length - 1] ^= 1;
          await wav.writeAsBytes(bytes);
          final replacement = await TranscriptionFileIdentity.read(wav);
          final catalog = sqlite3.open(p.join(root.path, '.agp-media.sqlite'));
          try {
            catalog.execute('UPDATE assets SET digest=?', [replacement.digest]);
          } finally {
            catalog.close();
          }
        }

        controller = await DesktopController.open(workspace);
        expect(
          controller.notes.transcriptionState(id),
          RecordingTranscription.retry,
        );
        final retryStarted = DateTime.now();
        var wall = retryStarted;
        final after = await _service(
          controller,
          now: () => wall,
          elapsed: () => wall.difference(retryStarted),
        );
        await after.apply(monthOnly, await after.preview(monthOnly));
        var sends = 0;
        await finishBatch(
          after,
          id,
          decode: (_) {
            sends++;
            return [];
          },
        );

        final plan = await after.preview(monthAndAudio);
        expect(
          (
            state: controller.notes.transcriptionState(id),
            proven: controller.notes.transcribedWavs(id).values.singleOrNull,
            eligibleAudio: plan.audio.containsKey(id),
            sends: sends,
          ),
          (
            state: RecordingTranscription.complete,
            proven: replaceAudio ? null : original.digest,
            eligibleAudio: !replaceAudio,
            sends: 0,
          ),
        );

        final retryEnded = DateTime.now();
        await after.sweep();
        expect(
          await controller.memory.listSources(meetingId: id),
          hasLength(1),
        );
        const grace = Duration(days: 7);
        final deadline = controller.notes.retentionGrace(id)!;
        expect(deadline.isBefore(retryStarted.add(grace)), isFalse);
        expect(deadline.isAfter(retryEnded.add(grace)), isFalse);

        wall = deadline.subtract(const Duration(milliseconds: 1));
        await after.sweep();
        expect(
          await controller.memory.listSources(meetingId: id),
          hasLength(1),
        );

        wall = deadline;
        await after.sweep();
        expect(await controller.memory.isMeetingDeleted(id), isTrue);
        expect(await controller.memory.listSources(meetingId: id), isEmpty);
      },
    );
  }

  test('retry verifies a WAV from an older whole-file checkpoint', () async {
    final (id, _) = await oldRecording();
    final retention = await _service(controller);
    final entry = (await retention.capture!.inspectMedia())!.segments.single;
    final spec = entry.spec;
    final digest = entry.sha256!;
    // Older batch commits stored the checksum inside the fingerprint only.
    await controller.memory.commitCaptureWindow(
      meeting: controller.meetings.single,
      decoder: 'diarized-batch-v1/deepgram',
      windowId: '$id/wav/${transcriptionDigest([spec.identity])}',
      fingerprint: transcriptionDigest([spec.toJson(), digest, entry.frames]),
      segments: [],
      processedWavs: {spec.identity},
    );
    controller.notes.setTranscriptionState(id, RecordingTranscription.retry);
    var sends = 0;
    await finishBatch(
      retention,
      id,
      decode: (_) {
        sends++;
        return [];
      },
    );
    expect(sends, 0);
    expect(
      controller.notes.transcriptionState(id),
      RecordingTranscription.complete,
    );
    expect(controller.notes.transcribedWavs(id), {spec.relativePath: digest});
  });

  test(
    'retention recovers a WAV unlinked before its catalog row was deleted',
    () async {
      final (id, wav) = await oldRecording();
      final before = await _service(controller);
      await finishBatch(before, id);
      final root = before.capture!.mediaRoot;
      final catalog = p.join(root.path, '.agp-media.sqlite');
      T queryCatalog<T>(T Function(Database) query) {
        final db = sqlite3.open(catalog);
        try {
          return query(db);
        } finally {
          db.close();
        }
      }

      int assetCount() => queryCatalog(
        (db) =>
            db.select('SELECT COUNT(*) AS n FROM assets').single['n'] as int,
      );
      // Abort the SQL commit after the WAV has been unlinked.
      queryCatalog(
        (db) => db.execute('''
      CREATE TRIGGER interrupt_audio_retirement BEFORE DELETE ON assets
      BEGIN SELECT RAISE(ABORT, 'Simulated interruption after WAV unlink'); END
    '''),
      );
      await expectLater(
        before.apply(monthAndAudio, await before.preview(monthAndAudio)),
        throwsA(isA<SqliteException>()),
      );
      expect(await wav.exists(), isFalse);
      expect(assetCount(), 1);
      expect(await controller.memory.isMeetingDeleted(id), isFalse);
      await before.stop();
      await before.capture!.close();
      await controller.close();

      queryCatalog(
        (db) => db.execute('DROP TRIGGER interrupt_audio_retirement'),
      );
      final preview = await MediaLibrary.inspectInventory(root);
      controller = await DesktopController.open(workspace);
      final after = await _service(controller);
      await after.start();
      final rowsAfterSweep = assetCount();
      final picker = DesktopSavedRecordings(
        memory: controller.memory,
        inspectMedia: after.capture!.inspectMedia,
        notes: controller.notes,
      );
      expect(
        (
          inventoryEntries: preview.segments.length,
          catalogRows: rowsAfterSweep,
          pickerEntries: (await picker.recordings()).length,
          state: controller.notes.transcriptionState(id),
          meetingExpired: await controller.memory.isMeetingDeleted(id),
        ),
        (
          inventoryEntries: 0,
          catalogRows: 0,
          pickerEntries: 0,
          state: RecordingTranscription.complete,
          meetingExpired: true,
        ),
      );
    },
  );

  test('per WAV repeated batch after a reset is a no-op', () async {
    final (id, _) = await oldRecording();
    var retention = await _service(controller);
    await finishBatch(retention, id);
    await retention.stop();
    await retention.capture!.close();
    await DesktopDataReset(workspace).stage(DataReset.meetings);
    await controller.close();
    controller = await DesktopController.open(workspace);
    retention = await _service(controller);
    var calls = 0;
    List<SpeechWord> decode(List<int> _) {
      calls++;
      return [
        (
          start: 0.01,
          end: 0.05,
          text: 'Rebuilt',
          speaker: '1',
          overlap: false,
          language: 'en',
        ),
      ];
    }

    await finishBatch(retention, id, decode: decode);
    controller.notes.setTranscriptionState(
      id,
      RecordingTranscription.completeWithGaps,
    );
    final grace = controller.notes.retentionGrace(id);
    await finishBatch(retention, id, decode: decode);
    expect(calls, 1);
    expect(
      controller.notes.transcriptionState(id),
      RecordingTranscription.completeWithGaps,
    );
    expect(controller.notes.retentionGrace(id), grace);
  });

  test(
    'per WAV main batch checkpoint recovers only the restored WAV',
    () async {
      final (id, _) = await oldRecording();
      final root = Directory(p.join(workspace.path, 'media'));
      final library = await MediaLibrary.open(libraryRoot: root);
      final restored = await _writeAudio(
        library,
        id,
        part: 'restored',
        frames: 4800,
        startFrame: 4800,
        sample: 42,
      );
      final first = (await library.reconcile()).singleWhere(
        (entry) => entry.spec.relativePath != restored,
      );
      await library.close();
      final old = SourceInput(
        eventId: 'main-checkpoint',
        sourceId: 'asr/$id/microphone/initial/batch/mono/1-0',
        revision: 1,
        kind: SourceKind.transcript,
        content: 'Original',
        recordedAt: _old,
        ingestedAt: _old,
        finalized: true,
        meetingId: id,
        startMs: 0,
        endMs: 90,
      );
      await controller.memory.commitCaptureWindow(
        meeting: controller.meetings.single,
        decoder: 'diarized-batch-v1/deepgram',
        windowId: '$id/diarized',
        fingerprint: transcriptionDigest([
          [first.spec.toJson(), first.sha256, first.frames],
        ]),
        segments: [old],
      );
      final sent = <int>[];
      await finishBatch(
        await _service(controller),
        id,
        decode: (wav) {
          sent.addAll(wav.skip(44));
          return [
            (
              start: 0.01,
              end: 0.04,
              text: 'Restored',
              speaker: '1',
              overlap: false,
              language: 'en',
            ),
          ];
        },
      );
      expect(sent, hasLength(9600));
      expect(sent, everyElement(42));
      expect(
        (await controller.memory.listSources(meetingId: id))
            .map((s) => s.input.content),
        unorderedEquals(['Original', 'Restored']),
      );
    },
  );

  for (final action in ['delete', 'exclude', 'correct']) {
    test('per WAV legacy transcript with $action is never resent', () async {
      final (id, _) = await oldRecording();
      final input = SourceInput(
        eventId: 'legacy-live',
        sourceId: 'asr/$id/microphone/initial/live/mono/1-0',
        revision: 1,
        kind: SourceKind.transcript,
        content: 'Private',
        recordedAt: _old,
        ingestedAt: _old,
        finalized: true,
        meetingId: id,
        startMs: 2,
        endMs: 5,
      );
      await controller.memory.commitCaptureWindow(
        meeting: controller.meetings.single,
        decoder: 'diarized-live-v1',
        windowId: '$id/diarized',
        fingerprint: 'legacy',
        segments: [input],
      );
      controller.notes.setTranscriptionState(
        id,
        RecordingTranscription.complete,
      );
      switch (action) {
        case 'delete':
          await controller.changeTranscript(input);
        case 'exclude':
          await controller.memory.excludeSource(
            input.sourceId,
            operationId: 'exclude-legacy',
          );
        case 'correct':
          await controller.changeTranscript(
            input,
            text: 'Corrected',
            reason: 'Manual edit',
          );
      }
      var calls = 0;
      await finishBatch(
        await _service(controller),
        id,
        decode: (wav) {
          calls++;
          return [
            (
              start: 0.04,
              end: 0.08,
              text: 'Private',
              speaker: '1',
              overlap: false,
              language: 'en',
            ),
          ];
        },
      );
      expect(calls, 0);
      final sources = await controller.memory.listSources(meetingId: id);
      expect(
        sources.map((row) => row.input.content),
        action == 'correct' ? ['Corrected'] : isEmpty,
      );
    });
  }

  test(
    'per WAV a reset rebuilds previously excluded audio in both epochs',
    () async {
      final (id, _) = await oldRecording();
      final root = Directory(p.join(workspace.path, 'media'));
      final library = await MediaLibrary.open(libraryRoot: root);
      final spec = SegmentSpec(
        sessionId: id,
        trackId: 'microphone',
        epochId: 'resume-1',
        segmentId: 'part',
        relativePath: '$id/resumed.wav',
        format: PcmFormat(sampleRate: 48000, channels: 1),
        startFrame: 0,
        maxFrames: 4800,
      );
      final writer = await library.begin(spec);
      await writer.write(Uint8List.fromList(List.filled(9600, 42)));
      await writer.finalize();
      await library.close();
      final retention = await _service(controller);
      await finishBatch(retention, id);
      final first = (await controller.memory.listSources(meetingId: id))
          .firstWhere((s) => s.input.sourceId.contains('/initial/'));
      await controller.memory.excludeSource(
        first.input.sourceId,
        operationId: 'exclude-before-fresh-rebuild',
      );
      await retention.stop();
      await retention.capture!.close();
      await DesktopDataReset(workspace).stage(DataReset.meetings);
      await controller.close();
      controller = await DesktopController.open(workspace);
      final next = await _service(controller);
      final sent = <int>[];
      await finishBatch(
        next,
        id,
        decode: (wav) {
          sent.add(wav[44]);
          return [
            (
              start: 0,
              end: 0.1,
              text: 'Fresh',
              speaker: '1',
              overlap: false,
              language: 'en',
            ),
          ];
        },
      );
      expect(sent, unorderedEquals([0, 42]));
    },
  );

  test(
    'per WAV picker lists an expired recording again after Meetings reset',
    () async {
      final (id, _) = await oldRecording();
      final first = await _service(controller);
      controller.notes.setTranscriptionState(
        id,
        RecordingTranscription.incomplete,
      );
      await first.apply(monthOnly, await first.preview(monthOnly));
      await finishBatch(first, id);
      await first.stop();
      await first.capture!.close();
      await DesktopDataReset(workspace).stage(DataReset.meetings);
      await controller.close();
      controller = await DesktopController.open(workspace);
      final next = await _service(controller);
      final picker = DesktopSavedRecordings(
        memory: controller.memory,
        inspectMedia: next.capture!.inspectMedia,
        notes: controller.notes,
      );
      expect((await picker.recordings()).single.id, id);
    },
  );

  test(
    'per WAV round legacy chat-only revisions remain assistant-owned',
    () async {
      const meeting = 'legacy-revised-chat';
      final link = controller.notes.applyCorrection(
        runId: 'legacy-fact',
        meetingId: meeting,
        text: 'Original',
      );
      controller.notes.applyCorrection(
        runId: 'legacy-revise',
        meetingId: meeting,
        noteId: link.noteId,
        text: 'Second assistant wording',
      );
      controller.notes.addUser(meeting, 'manual', 'Manual wording');
      await controller.close();
      final db = sqlite3.open(p.join(workspace.path, 'meeting-notes.sqlite'));
      db.execute("UPDATE notes SET author='user' WHERE id=?", [link.noteId]);
      db.execute('ALTER TABLE notes DROP COLUMN user_written');
      db.userVersion = 0;
      db.close();
      await DesktopDataReset(workspace).stage(DataReset.assistant);
      controller = await DesktopController.open(workspace);
      expect(controller.notes.list(meeting).map((note) => note.text), [
        'Manual wording',
      ]);
    },
  );

  test(
    'recheck A1 imported lookalike cannot resolve to the original recording',
    () async {
      final (id, wav) = await oldRecording();
      final imported = '$id-retained-audio';
      await _meeting(controller, imported, _old);
      await controller.refresh();
      expect(
        recordingIdForMeeting(
          controller.meetings.singleWhere((meeting) => meeting.id == imported),
        ),
        imported,
      );
      final capture = (await _service(controller)).capture!;
      await controller.deleteMeeting(
        imported,
        cleanUp: () async => capture.deleteMeetingAudio(
          await controller.memory.deletedMeetingRecordingId(imported),
        ),
      );
      expect(await wav.exists(), isTrue);
    },
  );

  test(
    'recheck A2 retry skips an import occupying the first candidate',
    () async {
      final (id, _) = await oldRecording();
      await controller.memory.deleteMeeting(id, keepAudio: true);
      final imported = '$id-retained-audio';
      await _meeting(controller, imported, _now);
      await finishBatch(await _service(controller), id);
      expect(await controller.memory.listSources(meetingId: imported), isEmpty);
      await controller.refresh();
      expect(controller.meetings.map((meeting) => meeting.id), hasLength(2));
    },
  );

  testWidgets('recheck A3 rebuilt meeting resolves its audio and gets grace', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final capture = await tester.runAsync(() async {
      final (id, _) = await oldRecording();
      await controller.memory.deleteMeeting(id, keepAudio: true);
      final retention = await _service(controller);
      await finishBatch(retention, id);
      final rebuilt = controller.meetings.single;
      expect(recordingIdForMeeting(rebuilt), id);
      expect(controller.notes.retentionGrace(id), isNotNull);
      expect((await retention.preview(monthOnly)).meetings, isEmpty);
      await controller.selectMeeting(rebuilt);
      return retention.capture!;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: UiPreferences.defaults.themeDataFor(Brightness.light),
        home: Scaffold(
          body: MeetingsWorkspace(controller: controller, capture: capture!),
        ),
      ),
    );
    final audioButton = find.text('Open audio');
    await tester.runAsync(() async {
      final clock = Stopwatch()..start();
      while (audioButton.evaluate().isEmpty &&
          clock.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 100));
      }
    });
    expect(audioButton, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'recheck A4 a successful manual retry protects the meeting for seven days',
    () async {
      final (id, _) = await oldRecording();
      controller.notes.setTranscriptionState(id, RecordingTranscription.retry);
      await finishBatch(await _service(controller), id);
      final days = controller.notes
          .retentionGrace(id)
          ?.difference(DateTime.now())
          .inDays;
      expect(days, inInclusiveRange(6, 7));
    },
  );

  test(
    'recheck B expiry preserves both original and edited assistant notes',
    () async {
      const meeting = 'authorship';
      await controller.memory.putMeeting(
        Meeting(
          id: meeting,
          title: 'Authorship review',
          startedAt: _old,
          timezone: 'UTC',
        ),
      );
      await controller.memory.ingest(source('quoted', meeting: meeting));
      final quote = SourceRef(
        sourceId: 'quoted',
        revision: 1,
        startUtf16: 0,
        endUtf16: 3,
      );
      controller.notes.addAssistant(
        meeting,
        'untouched',
        _spoken,
        passage: quote,
      );
      controller.notes.addAssistant(meeting, 'edited', _spoken, passage: quote);
      final edited = controller.notes.findAssistant(
        meeting,
        'edited',
        passage: quote,
      )!;
      controller.notes.edit(meeting, edited.id, 'My own replacement');
      await controller.refresh();
      final retention = await _service(controller);
      await retention.apply(monthOnly, await retention.preview(monthOnly));
      final notes = controller.notes.list(meeting);
      expect(
        notes.map((note) => note.text),
        unorderedEquals([_spoken, 'My own replacement']),
      );
      expect(
        notes.map((note) => note.citation?.sourceId),
        everyElement(quote.sourceId),
      );
      expect(
        controller.notes.standaloneNoteTitles[meeting],
        contains('Authorship review'),
      );
    },
  );

  test('recheck C1 local models survive startup and every reset', () async {
    final model = File(
      p.join(workspace.path, 'Local-Speech-Models', 'whisper', 'weights'),
    );
    await model.parent.create(recursive: true);
    await model.writeAsString('installed weights');
    await controller.close();
    controller = await DesktopController.open(workspace);
    expect(await model.readAsString(), 'installed weights');
    for (final action in DataReset.values) {
      await DesktopDataReset(workspace).stage(action);
      await controller.close();
      controller = await DesktopController.open(workspace);
      expect(
        await model.readAsString(),
        'installed weights',
        reason: action.name,
      );
    }
  });

  test('recheck C2 marked scratch is purged and mixed legacy folders are left alone', () async {
    final scratch = Directory(
      p.join(
        workspace.path,
        'speech-scratch',
        '12345678-1234-4234-8234-123456789abc',
      ),
    );
    final old = await workspace.createTemp('local-speech-');
    final mixed = await workspace.createTemp('local-speech-');
    await scratch.create(recursive: true);
    await File(p.join(scratch.path, '.agp-speech-run')).writeAsString('local');
    for (final folder in [scratch, old, mixed]) {
      await File(p.join(folder.path, 'words.json'))
          .writeAsString('private words');
    }
    await File(p.join(mixed.path, 'personal.txt')).writeAsString('keep');
    await controller.close();
    controller = await DesktopController.open(workspace);
    expect(await scratch.exists(), isFalse);
    expect(await old.exists(), isFalse);
    expect(await mixed.exists(), isTrue);
  });

  test(
    'recheck D1 linked notes do not block or get touched by chat reset',
    () async {
      if (Platform.isWindows) return;
      await controller.close();
      final path = p.join(workspace.path, 'meeting-notes.sqlite');
      final original = await File(path).rename('$path.original');
      final link = await Link(path).create(original.path);
      final reset = DesktopDataReset(workspace);
      await reset.stage(DataReset.chat);
      await reset.recover(const DesktopProviderKeyring());
      expect(await link.exists(), isTrue);
      expect(await original.exists(), isTrue);
    },
  );

  test(
    'recheck D2 a linked inventory blocks erase before any change',
    () async {
      if (Platform.isWindows) return;
      final target = await File(p.join(workspace.path, 'inventory.txt'))
          .writeAsString('private');
      final link = await Link(
        p.join(workspace.path, 'provider-profiles-v1.json'),
      ).create(target.path);
      await expectLater(
        DesktopDataReset(workspace).stage(DataReset.everything),
        throwsA(isA<UnsafeWorkspacePath>()),
      );
      expect(await link.exists(), isTrue);
      expect(await target.readAsString(), 'private');
      expect(
        await File(p.join(workspace.path, '.pending-data-reset')).exists(),
        isFalse,
      );
    },
  );

  test(
    'recheck E1 locked keyring leaves erase pending and retry resumes it',
    () async {
      await controller.close();
      const slot = '0123456789abcdef0123456789abcdef';
      await File(
        p.join(workspace.path, 'provider-profiles-v1.json'),
      ).writeAsString(
        '{"version":2,"profiles":[],"retiredKeyringIds":["$slot"],"roles":{}}',
      );
      final lock = _ResetKeyring();
      final marker = File(p.join(workspace.path, '.pending-data-reset'));
      final reset = DesktopDataReset(workspace);
      await reset.stage(DataReset.everything);
      await expectLater(reset.recover(lock), throwsA(isA<PendingErase>()));
      expect(await marker.exists(), isTrue);
      lock.locked = false;
      controller = await DesktopController.open(
        workspace,
        providerKeyring: lock,
      );
      expect(await marker.exists(), isFalse);
      expect(lock.removed, [slot]);
    },
  );

  test('recheck E2 one legacy connection with no key permits settings reset and erase', () async {
    for (final action in [DataReset.settings, DataReset.everything]) {
      await controller.close();
      await File(p.join(workspace.path, 'provider-profiles-v1.json'))
          .writeAsString(
            '{"version":1,"profiles":[{"id":"0123456789abcdef0123456789abcdef","name":"Session only","provider":"local","model":"","keyringId":null}],"retiredKeyringIds":[]}',
          );
      await DesktopDataReset(workspace).stage(action);
      controller = await DesktopController.open(workspace);
      expect(
        await File(p.join(workspace.path, '.pending-data-reset')).exists(),
        isFalse,
      );
    }
  });

  testWidgets('pending erase keeps its banner and offers retry', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: EraseRecoveryPage(
          retry: () async {
            attempts++;
          },
        ),
      ),
    );
    expect(find.text(PendingErase.message), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 1);
    expect(find.text(PendingErase.message), findsOneWidget);
  });

  test('recheck F1 missing audio stays listed and becomes final on the third failed retry', () async {
    final (id, wav) = await oldRecording();
    await wav.delete();
    final retention = await _service(controller);
    final picker = DesktopSavedRecordings(
      memory: controller.memory,
      inspectMedia: retention.capture!.inspectMedia,
      notes: controller.notes,
    );
    expect((await picker.recordings()).single.available, 0);
    for (var attempt = 0; attempt < 3; attempt++) {
      await expectLater(
        finishBatch(retention, id),
        throwsA(isA<SpeechFailure>()),
      );
    }
    expect(controller.notes.transcriptionState(id)?.name, 'incompleteDamaged');
    await retention.apply(monthOnly, await retention.preview(monthOnly));
    expect(await controller.memory.isMeetingDeleted(id), isTrue);
    expect(
      (await picker.recordings()).single.status,
      RecordingTranscription.incompleteDamaged,
    );
  });

  test('recheck F2 a missing WAV can be restored and transcribed', () async {
    final (id, wav) = await oldRecording();
    final bytes = await wav.readAsBytes();
    await wav.delete();
    final retention = await _service(controller);
    final picker = DesktopSavedRecordings(
      memory: controller.memory,
      inspectMedia: retention.capture!.inspectMedia,
      notes: controller.notes,
    );
    expect((await picker.recordings()).single.id, id);
    await wav.writeAsBytes(bytes);
    expect((await picker.recordings()).single.available, 1);
    await finishBatch(retention, id);
    expect(
      controller.notes.transcriptionState(id),
      RecordingTranscription.complete,
    );
  });

  test(
    'recheck F3 missing audio stops deferring expiry after thirty days',
    () async {
      final (id, wav) = await oldRecording();
      await wav.delete();
      var wall = _now;
      var elapsed = Duration.zero;
      final retention = await _service(
        controller,
        now: () => wall,
        elapsed: () => elapsed,
      );
      await retention.apply(monthOnly, await retention.preview(monthOnly));
      expect(await controller.memory.isMeetingDeleted(id), isFalse);
      elapsed = const Duration(days: 30);
      wall = _now.add(elapsed);
      await retention.sweep();
      expect(await controller.memory.isMeetingDeleted(id), isTrue);
    },
  );

  test(
    'recheck F4 proofless completed audio cannot defer meeting expiry',
    () async {
      final (id, wav) = await oldRecording();
      controller.notes.setTranscriptionState(
        id,
        RecordingTranscription.complete,
      );
      final retention = await _service(controller);
      await retention.apply(
        monthAndAudio,
        await retention.preview(monthAndAudio),
      );
      expect(await controller.memory.isMeetingDeleted(id), isTrue);
      expect(await wav.exists(), isTrue);
    },
  );

  test(
    'recheck G1 forward clock protection survives recreating the service',
    () async {
      var wall = _now;
      await _meeting(controller, 'clock-reopen', wall);
      await controller.refresh();
      final clock = RetentionClock(
        now: () => wall,
        elapsed: () => Duration.zero,
      );
      final first = await _service(controller, clock: clock);
      await first.apply(monthOnly, await first.preview(monthOnly));
      await first.stop();
      await first.capture!.close();
      wall = wall.add(const Duration(days: 31));
      final next = await _service(controller, clock: clock);
      await next.start();
      expect(await controller.memory.isMeetingDeleted('clock-reopen'), isFalse);
    },
  );

  test('recheck G2 expiry resumes after the clock agrees with the corrected anchor', () async {
    var wall = _now;
    var elapsed = Duration.zero;
    await _meeting(controller, 'clock-correction', wall);
    await controller.refresh();
    final retention = await _service(
      controller,
      now: () => wall,
      elapsed: () => elapsed,
    );
    await retention.apply(monthOnly, await retention.preview(monthOnly));
    final corrected = wall.subtract(const Duration(days: 365));
    wall = corrected;
    await retention.sweep();
    elapsed = const Duration(days: 396);
    wall = corrected.add(elapsed);
    await retention.sweep();
    expect(
      await controller.memory.isMeetingDeleted('clock-correction'),
      isTrue,
    );
  });

  test(
    'a permanent capture gap expires under the 30-day meeting policy',
    () async {
      final (id, _) = await oldRecording(
        gaps: [MediaGap(beforeFrame: 1200, reason: 'fixture gap')],
      );
      final retention = await _service(controller);
      await finishBatch(retention, id);
      expect(
        controller.notes.transcriptionState(id),
        RecordingTranscription.completeWithGaps,
      );

      await retention.apply(monthOnly, await retention.preview(monthOnly));
      expect(await controller.memory.isMeetingDeleted(id), isTrue);
    },
  );

  test('journal replay drops audio newly queued for retry', () async {
    final (id, wav) = await oldRecording();
    controller.notes.setTranscriptionState(id, RecordingTranscription.retry);
    await File(p.join(workspace.path, 'retention.json'))
        .writeAsString('{"audio":"afterTranscription","meetings":"month"}');
    final journal = File(p.join(workspace.path, 'retention-pending.json'));
    await journal.writeAsString('["$id"]');
    final retention = await _service(controller);
    await retention.start();
    expect(await wav.exists(), isTrue);
    expect(await journal.exists(), isFalse);
    expect((await retention.preview(monthAndAudio)).audio, isEmpty);
  });

  test('a damaged WAV defers expiry until final and is never deleted without proof', () async {
    final (id, wav) = await oldRecording();
    await wav.writeAsString('damaged WAV');
    final retention = await _service(controller, now: DateTime.now);
    await expectLater(
      finishBatch(retention, id),
      throwsA(isA<SpeechFailure>()),
    );
    expect(
      controller.notes.transcriptionState(id),
      RecordingTranscription.damaged,
    );
    await retention.apply(
      monthAndAudio,
      await retention.preview(monthAndAudio),
    );
    expect(await controller.memory.isMeetingDeleted(id), isFalse);
    expect(await wav.exists(), isTrue);
  });

  test(
    'expiry preserves a user note and audio reset gives its meeting grace',
    () async {
      final (id, _) = await oldRecording();
      controller.notes.addUser(id, 'grace-note', 'Keep my note');
      await controller.memory.ingest(source('grace-transcript', meeting: id));
      controller.notes.setTranscriptionState(id, RecordingTranscription.retry);
      final first = await _service(controller);
      await first.apply(monthOnly, await first.preview(monthOnly));
      await first.stop();
      await first.capture!.close();
      await DesktopDataReset(workspace).stage(DataReset.audio);
      await controller.close();
      controller = await DesktopController.open(workspace);
      final launch = DateTime.now();
      final next = await _service(controller, now: () => launch);
      await next.start();
      expect(await controller.memory.readSource('grace-transcript'), isNotNull);
      expect(controller.notes.list(id).single.text, 'Keep my note');
      await next.stop();
      await next.capture!.close();
      final later = await _service(
        controller,
        now: () => launch.add(const Duration(days: 8)),
      );
      await later.start();
      expect(await controller.memory.isMeetingDeleted(id), isTrue);
      expect(controller.notes.list(id).single.text, 'Keep my note');
      expect(
        controller.notes.standaloneNoteTitles[id],
        contains(_old.toIso8601String().split('T').first),
      );
    },
  );

  test(
    'an upgraded session without per-WAV proof keeps healthy audio',
    () async {
      final (id, healthy) = await oldRecording();
      final library = await MediaLibrary.open(
        libraryRoot: healthy.parent.parent,
      );
      final bad = await _writeAudio(library, id, part: 'damaged');
      await library.close();
      await File(p.join(healthy.parent.parent.path, bad))
          .writeAsBytes([0], mode: FileMode.append);
      controller.notes.setTranscriptionState(
        id,
        RecordingTranscription.complete,
      );
      final retention = await _service(controller);
      await retention.apply(
        monthAndAudio,
        await retention.preview(monthAndAudio),
      );
      expect(await healthy.exists(), isTrue);
      await finishBatch(retention, id);
      await retention.sweep();
      expect(await healthy.exists(), isFalse);
      expect(
        await File(p.join(healthy.parent.parent.path, bad)).exists(),
        isTrue,
      );
    },
  );

  test('legacy v1 provider inventory permits two launches after settings reset and erase', () async {
    for (final action in [DataReset.settings, DataReset.everything]) {
      await File(p.join(workspace.path, 'provider-profiles-v1.json'))
          .writeAsString('{"version":1,"profiles":[],"retiredKeyringIds":[]}');
      await DesktopDataReset(workspace).stage(action);
      for (var launch = 0; launch < 2; launch++) {
        await controller.close();
        controller = await DesktopController.open(workspace);
        expect(
          await File(p.join(workspace.path, '.pending-data-reset')).exists(),
          isFalse,
        );
      }
    }
  });

  test(
    'reset unlinks symlinks and refuses a symlinked workspace root',
    () async {
      if (Platform.isWindows) return;
      final outside = await Directory.systemTemp.createTemp('agp-outside-');
      addTearDown(() => outside.delete(recursive: true));
      final target = File(p.join(outside.path, 'sentinel'));
      await target.writeAsString('unchanged');
      final link = await Link(p.join(workspace.path, 'workspace-v1'))
          .create(outside.path);
      await expectLater(
        DesktopDataReset(Directory(link.path)).stage(DataReset.everything),
        throwsA(isA<UnsafeWorkspacePath>()),
      );
      await expectLater(
        DesktopController.open(Directory(link.path)),
        throwsA(isA<UnsafeWorkspacePath>()),
      );
      expect(await target.readAsString(), 'unchanged');
    },
  );

  test(
    'erase unlinks nested and marker symlinks without touching their targets',
    () async {
      if (Platform.isWindows) return;
      final outside = await Directory.systemTemp.createTemp('agp-outside-');
      addTearDown(() => outside.delete(recursive: true));
      final target = File(p.join(outside.path, 'sentinel'));
      await target.writeAsString('unchanged');
      await Link(p.join(workspace.path, '.pending-data-reset'))
          .create(target.path);
      final nested = Directory(p.join(workspace.path, 'extra'));
      await nested.create();
      await Link(p.join(nested.path, 'outside')).create(outside.path);
      final tempLink = await Link(
        p.join(workspace.path, '.pending-data-reset.tmp'),
      ).create(target.path);
      final reset = DesktopDataReset(workspace);
      await reset.stage(DataReset.everything);
      expect(await target.readAsString(), 'unchanged');
      await controller.close();
      controller = await DesktopController.open(workspace);
      expect(await tempLink.exists(), isFalse);
      expect(await target.readAsString(), 'unchanged');
    },
  );

  test('reset and startup purge orphaned local speech words', () async {
    for (final action in [null, DataReset.meetings, DataReset.everything]) {
      final scratch = await workspace.createTemp('local-speech-');
      await File(p.join(scratch.path, 'words.json'))
          .writeAsString('private words');
      if (action != null) {
        final reset = DesktopDataReset(workspace);
        await reset.stage(action);
        await controller.close();
        await reset.recover(const DesktopProviderKeyring());
        expect(await scratch.exists(), isFalse);
      }
      await controller.close();
      controller = await DesktopController.open(workspace);
      expect(await scratch.exists(), isFalse);
    }
  });

  test(
    'cleanup recognizes Windows SDK temp suffixes and preserves mixed folders',
    () async {
      final orphanNames = [
        'local-speech-a',
        'local-speech-8a3f21bc',
        'local-speech-12345678-1234-1234-8234-123456789abc',
      ];
      const mixedName = 'local-speech-7654ab10';
      for (final name in [...orphanNames, mixedName]) {
        final folder = await Directory(p.join(workspace.path, name)).create();
        await File(p.join(folder.path, 'words.json'))
            .writeAsString('private words');
      }
      final personal = File(p.join(workspace.path, mixedName, 'personal.txt'));
      await personal.writeAsString('keep');
      await DesktopDataReset(workspace).cleanOrphanedSpeech();
      for (final name in orphanNames) {
        expect(
          await Directory(p.join(workspace.path, name)).exists(),
          isFalse,
          reason: name,
        );
      }
      expect(await personal.readAsString(), 'keep');
    },
  );

  test('a 31-day wall clock jump cannot expire a recent meeting', () async {
    var wall = _now;
    await _meeting(controller, 'recent', wall);
    await controller.refresh();
    final retention = await _service(controller, now: () => wall);
    await retention.apply(monthOnly, await retention.preview(monthOnly));
    wall = wall.add(const Duration(days: 31));
    await retention.sweep();
    expect(await controller.memory.isMeetingDeleted('recent'), isFalse);
    await retention.sweep();
    expect(await controller.memory.isMeetingDeleted('recent'), isFalse);
  });

  test('meetings reset keeps audio listed and batch retry archives it under a fresh meeting', () async {
    final (id, _) = await oldRecording();
    await controller.memory.ingest(source('before-reset', meeting: id));
    await DesktopDataReset(workspace).stage(DataReset.meetings);
    await controller.close();
    controller = await DesktopController.open(workspace);
    final retention = await _service(controller);
    final picker = DesktopSavedRecordings(
      memory: controller.memory,
      inspectMedia: retention.capture!.inspectMedia,
      notes: controller.notes,
    );
    expect((await picker.recordings()).map((entry) => entry.id), [id]);
    await finishBatch(retention, id);
    expect(await controller.memory.isMeetingDeleted(id), isTrue);
    expect(await controller.memory.readSource('before-reset'), isNull);
    final sources = await controller.memory.listSources(
      meetingId: (await controller.memory.rebuiltMeetingForRecording(id))!.id,
    );
    expect(sources.single.input.language, 'en-US');
    expect(await controller.memory.archiveLanguages(), [
      (language: 'en', passages: 1),
    ]);
  });

  test(
    'rebuilt transcript keeps its seven-day grace across startup replay',
    () async {
      final (id, _) = await oldRecording();
      await DesktopDataReset(workspace).stage(DataReset.meetings);
      await controller.close();
      controller = await DesktopController.open(workspace);

      var wall = DateTime.now();
      final before = await _service(controller, now: () => wall);
      await finishBatch(before, id);
      final rebuilt = (await controller.memory.rebuiltMeetingForRecording(id))!;
      final deadline = controller.notes.retentionGrace(id)!;
      await before.apply(monthOnly, await before.preview(monthOnly));
      expect(
        await controller.memory.listSources(meetingId: rebuilt.id),
        isNotEmpty,
      );
      await before.stop();
      await before.capture!.close();
      await controller.close();

      controller = await DesktopController.open(workspace);
      final reopenedAt = wall;
      final after = await _service(
        controller,
        now: () => wall,
        elapsed: () => wall.difference(reopenedAt),
      );
      await after.start();
      expect(after.policy, monthOnly);
      expect(
        await controller.memory.listSources(meetingId: rebuilt.id),
        isNotEmpty,
      );

      wall = deadline.subtract(const Duration(milliseconds: 1));
      await after.sweep();
      expect(
        await controller.memory.listSources(meetingId: rebuilt.id),
        isNotEmpty,
      );

      wall = deadline;
      await after.sweep();
      expect(await controller.memory.isMeetingDeleted(rebuilt.id), isTrue);
      expect(
        await controller.memory.listSources(meetingId: rebuilt.id),
        isEmpty,
      );
    },
  );

  test(
    'expiry of an unrelated meeting lets the streaming answer finish',
    () async {
      final (id, _) = await oldRecording();
      controller.configure(offlineProvider());
      final entered = Completer<void>();
      final release = Completer<void>();
      final ask = controller.ask(
        'Say hello',
        client: MockClient((_) async {
          if (!entered.isCompleted) entered.complete();
          await release.future;
          return reply('Hello.');
        }),
      );
      try {
        await entered.future.timeout(const Duration(seconds: 10));
        await controller
            .deleteMeeting(id, byRetention: true)
            .timeout(const Duration(seconds: 3));
      } finally {
        release.complete();
        await ask;
      }
      expect(controller.turns.single.status.name, 'succeeded');
      expect(await controller.memory.isMeetingDeleted(id), isTrue);
    },
  );

  test(
    'a late retention citation keeps only an unavailable source marker',
    () async {
      const meeting = 'late-retention';
      await _meeting(controller, meeting, _old);
      await controller.memory.ingest(source('late-passage', meeting: meeting));
      final run = await AnswerRun.start(controller.memory, runId: 'late');
      run.allowLateRetentionCitation(meeting);
      final ref = SourceRef(
        sourceId: 'late-passage',
        revision: 1,
        startUtf16: 0,
        endUtf16: 4,
      );
      run.recordShown([ref]);
      await controller.deleteMeeting(meeting, byRetention: true);
      final report = await run.release([ref]);
      expect(report.current, isEmpty);
      expect(report.retained.single.sourceId, ref.sourceId);
      expect(await controller.memory.readSource(ref.sourceId), isNull);
      expect(
        await controller.memory.sourceDeletedByRetention(ref.sourceId),
        isTrue,
      );
      final published = await controller.memory.publishWithCitations(
        [ref],
        (latest) async => latest.retained.single.sourceId,
        delivered: run.deliveredRevisions,
        expectedPolicy: run.policyVersion,
        allowRetentionTombstones: run.lateRetentionMeetings,
      );
      expect(published, ref.sourceId);
    },
  );

  test('confirmed policy is loaded and applied on next startup', () async {
    final retention = await _service(controller);
    const policy = (
      audio: AudioRetention.forever,
      meetings: MeetingRetention.month,
    );
    await retention.apply(policy, await retention.preview(policy));
    await _meeting(controller, 'old-meeting', _old);
    await controller.memory.ingest(
      _localizedSource('old-transcript', 'ar-LB', meeting: 'old-meeting'),
    );
    await controller.refresh();
    expect(await controller.memory.archiveLanguages(), [
      (language: 'ar', passages: 1),
    ]);
    await retention.start();
    expect(retention.policy, policy);
    expect(await controller.memory.isMeetingDeleted('old-meeting'), true);
    expect(await controller.memory.archiveLanguages(), isEmpty);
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
          _localizedSource('reset-passage', 'ar-LB', meeting: meeting),
        );
        await controller.memory.ingest(
          _localizedSource('reset-unassigned-transcript', 'es'),
        );
        await controller.memory.ingest(
          _localizedSource(
            'reset-document',
            'en-US',
            kind: SourceKind.importedDocument,
          ),
        );
        controller.configure(offlineProvider());
        await controller.ask(
          'Reset scope fixture',
          client: MockClient((_) async => reply('Saved chat answer.')),
        );
        expect(controller.turns.single.status.name, 'succeeded');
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
          'compaction-fixture.jsonl': {DataReset.chat},
          'note-suggestion-fixture.jsonl': {
            DataReset.assistant,
            DataReset.meetings,
          },
          'personal-learning-fixture.jsonl': {
            DataReset.chat,
            DataReset.assistant,
          },
          'personal-memory-learning.json': {DataReset.settings},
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
          action == DataReset.everything
              ? throwsA(isA<PendingErase>())
              : throwsStateError,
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
        final removedMeetings = all || action == DataReset.meetings;
        final removedChat = all || action == DataReset.chat;
        for (final entry in fixtures.entries) {
          expect(
            File(p.join(workspace.path, entry.key)).existsSync(),
            !all && !entry.value.contains(action),
            reason: entry.key,
          );
        }
        expect(
          await controller.memory.readSource('reset-passage') != null,
          !removedMeetings,
        );
        expect(
          await controller.memory.readSource('reset-unassigned-transcript') !=
              null,
          !removedMeetings,
        );
        expect(
          await controller.memory.readSource('reset-document') != null,
          !all,
        );
        expect(controller.turns, hasLength(removedChat ? 0 : 1));
        expect(
          controller.personalMemory.entries().isNotEmpty,
          !all && action != DataReset.assistant,
        );
        expect(
          controller.notes.list(meeting).map((note) => note.author).toSet(),
          removedMeetings
              ? <String>{}
              : action == DataReset.assistant
              ? {'user'}
              : {'user', 'assistant'},
        );
        await controller.close();
        final archive = sqlite3.open(
          p.join(workspace.path, 'memory.sqlite'),
          mode: OpenMode.readOnly,
        );
        try {
          expect(
            archive.select('PRAGMA user_version').single['user_version'],
            6,
          );
          expect(
            {
              for (final row in archive.select(
                'SELECT source_id, languages FROM retrieval_chunks',
              ))
                row['source_id']: row['languages'],
            },
            {
              if (!all) 'reset-document': '|en|',
              if (!removedMeetings) 'reset-passage': '|ar|',
              if (!removedMeetings) 'reset-unassigned-transcript': '|es|',
            },
          );
        } finally {
          archive.close();
        }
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
        final clock = Stopwatch()..start();
        while (clock.elapsed < const Duration(seconds: 20)) {
          await tester.pump(const Duration(milliseconds: 100));
          if (finder.evaluate().isNotEmpty) return;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        fail(
          'Timed out after 20 seconds waiting for ${finder.describeMatch(Plurality.many)}.',
        );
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
      await tester.pumpAndSettle();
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
          "You'll be signed out of connected accounts, and Duo will restart with an empty workspace.",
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
  test('round 3 P1-1 chat reset never replays into linked notes', () async {
    if (Platform.isWindows) return;
    const meeting = 'foreign-note';
    await _meeting(controller, meeting, _old);
    await controller.memory.deleteMeeting(meeting);
    await controller.close();
    final outside = await Directory.systemTemp.createTemp('agp-foreign-notes-');
    addTearDown(() => outside.delete(recursive: true));
    final foreign = DesktopNotes.open(outside);
    foreign.addUser(meeting, 'preserve', 'Other workspace');
    foreign.close();
    final path = p.join(workspace.path, 'meeting-notes.sqlite');
    await File(path).delete();
    await Link(path).create(p.join(outside.path, 'meeting-notes.sqlite'));
    await DesktopDataReset(workspace).stage(DataReset.chat);
    Object? failure;
    try {
      controller = await DesktopController.open(workspace);
      await controller.close();
    } catch (error) {
      failure = error;
    }
    final verify = DesktopNotes.open(outside);
    try {
      expect(verify.list(meeting).map((note) => note.text), [
        'Other workspace',
      ]);
    } finally {
      verify.close();
    }
    expect(failure, isA<UnsafeWorkspacePath>());
    expect(
      await File(p.join(workspace.path, '.pending-data-reset')).exists(),
      isFalse,
    );
  });

  Future<void> waitUi(
    WidgetTester tester,
    Finder finder, {
    bool gone = false,
  }) async {
    final clock = Stopwatch()..start();
    while (finder.evaluate().isEmpty != gone &&
        clock.elapsed < const Duration(seconds: 5)) {
      await tester.pump(const Duration(milliseconds: 100));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(finder, gone ? findsNothing : findsWidgets);
  }

  testWidgets(
    'fresh transcription after Meetings reset warns about deleted audio',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final (id, run, picker) = (await tester.runAsync(() async {
        final (id, _) = await oldRecording();
        await DesktopDataReset(workspace).stage(DataReset.meetings);
        await controller.close();
        controller = await DesktopController.open(workspace);
        final capture = (await _service(controller)).capture!;
        final profiles = DesktopSpeechProfiles(
          workspace,
          cloud: _RetrySpeechCloud(),
        );
        await profiles.validateAndSave(
          profiles.profile(SpeechProvider.deepgram),
          'fixture-key',
        );
        final run = DesktopSpeechRun(
          profiles: profiles,
          memory: controller.memory,
          mediaRoot: capture.mediaRoot,
          inspectMedia: capture.inspectMedia,
          save: controller.withFinalizedSourceBatch,
          onSaved: (_, _, _) async {},
        );
        addTearDown(() {
          run.dispose();
          profiles.dispose();
        });
        final picker = DesktopSavedRecordings(
          memory: controller.memory,
          inspectMedia: capture.inspectMedia,
        );
        return (id, run, picker);
      }))!;
      late BuildContext page;
      await tester.pumpWidget(
        MaterialApp(
          theme: UiPreferences.defaults.themeDataFor(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                page = context;
                return const SizedBox();
              },
            ),
          ),
        ),
      );

      final action = find.widgetWithText(
        FilledButton,
        'Transcribe with speaker labels',
      );
      await tester.runAsync(() async {
        unawaited(showSpeechBatch(page, run, picker, captureId: id));
        await waitUi(tester, action);
        await tester.tap(action);
        await waitUi(tester, find.text('Send saved audio to Deepgram?'));
      });
      expect(
        find.text(
          'This transcribes the saved audio again from the start, including any parts you deleted earlier.',
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'round 3 P1-2 reset preview never creates schema in an integration store',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final path = await tester.runAsync(() async {
        final outside = await Directory.systemTemp.createTemp(
          'agp-foreign-integrations-',
        );
        addTearDown(() => outside.delete(recursive: true));
        final file = p.join(workspace.path, 'integrations-v1.sqlite3');
        final target = Platform.isWindows
            ? file
            : p.join(outside.path, 'empty.sqlite');
        sqlite3.open(target).close();
        if (!Platform.isWindows) await Link(file).create(target);
        return (target, await _service(controller));
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: UiPreferences.defaults.themeDataFor(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: PrivacyDataSection(
                retention: path!.$2,
                resetWorkspace: (_) async {},
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await waitUi(tester, find.text('Reset and delete data'));
        await tester.ensureVisible(find.text('Reset and delete data'));
        await tester.tap(find.text('Reset and delete data'));
        await waitUi(tester, find.text('Empty'));
      });
      final db = sqlite3.open(path.$1, mode: OpenMode.readOnly);
      try {
        expect(db.select('SELECT name FROM sqlite_schema'), isEmpty);
      } finally {
        db.close();
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('round 3 E linked store after staging shows the Retry banner', (
    tester,
  ) async {
    if (Platform.isWindows) return;
    final support = Directory.systemTemp.createTempSync('agp-linked-recovery-');
    addTearDown(() => support.deleteSync(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => support.path,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.runAsync(() async {
      final dir = await Directory(p.join(support.path, 'workspace-v1'))
          .create();
      final target = await File(p.join(support.path, 'outside.sqlite'))
          .create();
      await DesktopDataReset(dir).stage(DataReset.chat);
      await Link(p.join(dir.path, 'chat.sqlite')).create(target.path);
      await launchDesktop();
      expect(
        await File(p.join(dir.path, '.pending-data-reset')).exists(),
        isTrue,
      );
    });
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        "chat.sqlite is stored outside Duo's folder through a link.",
      ),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
  });

  for (final (transcript, shortNote) in [
    ('No visitors are permitted.', 'No.'),
    ('请不要进门。带上文件。', '带上文件。'),
  ]) {
    test('round 4 stays byte-for-byte unchanged: $shortNote', () async {
      await _meeting(controller, 'round4-old', _old);
      await _meeting(controller, 'round4-new', _now);
      final passage = SourceInput(
        eventId: 'round4-note-passage',
        sourceId: 'round4-note-passage',
        revision: 1,
        kind: SourceKind.transcript,
        content: transcript,
        recordedAt: _old,
        ingestedAt: _old,
        finalized: true,
        meetingId: 'round4-old',
      );
      await controller.memory.ingest(passage);
      final ref = SourceRef(sourceId: passage.sourceId, revision: 1);
      controller.notes.addUser('round4-new', 'short', shortNote);
      controller.notes.addUser(
        'round4-old',
        'quoted',
        '$transcript My comment.',
        passage: ref,
      );
      final before = controller.notes.list('round4-old').single;
      await controller.refresh();
      final retention = await _service(controller);
      await retention.apply(monthOnly, await retention.preview(monthOnly));
      final after = controller.notes.list('round4-old').single;
      expect(
        (after.text, after.revision, after.citation?.sourceId),
        (before.text, before.revision, ref.sourceId),
      );
      expect(controller.notes.list('round4-new').single.text, shortNote);
      expect(
        await controller.memory.sourceDeletedByRetention(ref.sourceId),
        isTrue,
      );
      await retention.stop();
      await controller.close();
      controller = await DesktopController.open(workspace);
      final reopened = controller.notes.list('round4-old').single;
      expect(
        (reopened.text, reopened.revision, reopened.citation?.sourceId),
        (before.text, before.revision, ref.sourceId),
      );
    });
  }

  test('round 4 legacy chat receipts and IDs identify assistant notes', () async {
    const meeting = 'legacy-authorship';
    controller.notes.addUser(meeting, 'regular', 'User wording');
    final chat = controller.notes.applyCorrection(
      runId: 'legacy-chat',
      meetingId: meeting,
      text: 'Chat wording',
    );
    final chatId = chat.noteId;
    controller.notes.addUser(
      meeting,
      'correction-${'a' * 64}',
      'Historical chat wording',
    );
    await controller.close();
    final db = sqlite3.open(p.join(workspace.path, 'meeting-notes.sqlite'));
    db.execute(
      "UPDATE notes SET id='legacy-chat-note',author='user' WHERE id=?",
      [chatId],
    );
    db.execute(
      "UPDATE note_corrections SET note_id='legacy-chat-note' WHERE note_id=?",
      [chatId],
    );
    db.execute('ALTER TABLE notes DROP COLUMN user_written');
    db.userVersion = 0;
    db.close();
    await DesktopDataReset(workspace).stage(DataReset.assistant);
    controller = await DesktopController.open(workspace);
    expect(controller.notes.list(meeting).map((note) => note.id), ['regular']);
  });

  test(
    'round 4 previews do not classify recordings or create a catalog',
    () async {
      final root = Directory(p.join(workspace.path, 'media'));
      await root.create();
      final retention = await _service(controller);
      await DesktopDataReset(workspace).storage();
      expect(await root.list().toList(), isEmpty);
      await retention.preview(monthOnly);
      expect(await root.list().toList(), isEmpty);
    },
  );

  test(
    'round 4 two previews leave an eligible recording unclassified',
    () async {
      var elapsed = Duration.zero;
      final retention = await _service(
        controller,
        now: () => _now.add(elapsed),
        elapsed: () => elapsed,
      );
      final (id, _) = await oldRecording();
      await retention.preview(monthOnly);
      elapsed = const Duration(days: 31);
      await retention.preview(monthOnly);
      expect(controller.notes.transcriptionState(id), isNull);
      expect(await controller.memory.isMeetingDeleted(id), isFalse);
    },
  );

  test('round 4 three partial manual repairs count and incomplete can succeed', () async {
    final (id, _) = await oldRecording();
    final library = await MediaLibrary.open(
      libraryRoot: Directory(p.join(workspace.path, 'media')),
    );
    final missing = await _writeAudio(
      library,
      id,
      part: 'missing',
      frames: 4800,
      startFrame: 4800,
    );
    await library.close();
    final file = File(p.join(workspace.path, 'media', missing));
    final audio = await file.readAsBytes();
    await file.delete();
    final retention = await _service(controller);
    for (var run = 0; run < 3; run++) {
      try {
        await finishBatch(retention, id);
      } on SpeechFailure {
        // Once the healthy part is saved, attempts with no more audio may fail.
      }
    }
    expect(
      controller.notes.transcriptionState(id),
      RecordingTranscription.incompleteDamaged,
    );
    await file.writeAsBytes(audio);
    await finishBatch(retention, id);
    expect(
      controller.notes.transcriptionState(id),
      RecordingTranscription.complete,
    );
  });

  test('round 4 an incomplete recording accepts a manual retry', () async {
    final (id, _) = await oldRecording();
    controller.notes.setTranscriptionState(
      id,
      RecordingTranscription.incompleteDamaged,
    );
    await finishBatch(await _service(controller), id);
    expect(
      controller.notes.transcriptionState(id),
      RecordingTranscription.complete,
    );
  });

  test('round 4 linked UI preferences do not block chat reset', () async {
    if (Platform.isWindows) return;
    controller.configure(offlineProvider());
    await controller.ask(
      'Remove this chat',
      client: MockClient((_) async => reply('Old chat')),
    );
    expect(controller.turns, isNotEmpty);
    await controller.close();
    final target = await File(p.join(workspace.path, 'keep-preferences'))
        .writeAsString('keep');
    await Link(p.join(workspace.path, 'ui-preferences.json'))
        .create(target.path);
    await DesktopDataReset(workspace).stage(DataReset.chat);
    controller = await DesktopController.open(workspace);
    expect(controller.turns, isEmpty);
    expect(await target.readAsString(), 'keep');
  });

  test(
    'round 4 Retry stays visible until a sweep reloads the saved policy',
    () async {
      if (Platform.isWindows) return;
      await _meeting(controller, 'round4-expire', _old);
      await controller.refresh();
      final settings = File(p.join(workspace.path, 'retention.json'));
      final saved = await File(p.join(workspace.path, 'retention-saved'))
          .writeAsString(jsonEncode({'audio': 'forever', 'meetings': 'month'}));
      final link = await Link(settings.path).create(saved.path);
      final retention = await _service(controller);
      await retention.start();
      expect(retention.blockedStore, isNotNull);
      await retention.sweep();
      expect(retention.blockedStore, isNotNull);
      expect(
        await controller.memory.isMeetingDeleted('round4-expire'),
        isFalse,
      );
      await link.delete();
      await saved.rename(settings.path);
      await retention.sweep();
      expect(retention.blockedStore, isNull);
      expect(retention.policy, monthOnly);
      expect(await controller.memory.isMeetingDeleted('round4-expire'), isTrue);
      await retention.sweep();
      expect(retention.blockedStore, isNull);
    },
  );

  for (final scenario in [
    'deleted',
    'excluded',
    'separate routes',
    'correction',
    'restored WAV',
  ]) {
    test('per WAV durable binding preserves $scenario', () async {
      final id = _id(_old, 1);
      final root = Directory(p.join(workspace.path, 'media'));
      final library = await MediaLibrary.open(libraryRoot: root);
      final originalPath = await _writeAudio(
        library,
        id,
        frames: 14400,
        sample: 1,
      );
      if (scenario == 'separate routes') {
        await _writeAudio(
          library,
          id,
          part: 'system',
          track: 'system',
          frames: 14400,
          sample: 2,
        );
      }
      if (scenario == 'restored WAV') {
        await _writeAudio(
          library,
          id,
          part: 'restored',
          startFrame: 14400,
          frames: 14400,
          sample: 2,
        );
      }
      await library.close();
      await _meeting(controller, id, _old);
      await controller.refresh();
      final sourceId = 'asr/$id/microphone/initial/live/mono/1-0';
      final original = scenario == 'restored WAV' || scenario == 'correction'
          ? 'Fifteen'
          : 'Violet';
      SourceInput passage(int revision, String text) => SourceInput(
        eventId: '$sourceId-$revision',
        sourceId: sourceId,
        revision: revision,
        reason: revision > 1 ? 'Corrected wording' : null,
        kind: SourceKind.transcript,
        content: text,
        recordedAt: _old,
        ingestedAt: _old,
        finalized: true,
        meetingId: id,
        startMs: 0,
        endMs: 300,
      );
      await controller.memory.commitCaptureWindow(
        meeting: controller.meetings.single,
        decoder: 'diarized-live-v1',
        windowId: '$id/live-wavs',
        fingerprint: 'live',
        segments: [passage(1, original)],
        processedWavs: {'$id/microphone/initial/part'},
        sourceWavs: {sourceId: '$id/microphone/initial/part'},
      );
      controller.notes.setTranscriptionState(
        id,
        RecordingTranscription.complete,
      );
      switch (scenario) {
        case 'deleted':
          await controller.changeTranscript(passage(1, original));
        case 'excluded' || 'separate routes':
          await controller.memory.excludeSource(
            sourceId,
            operationId: 'gap-exclude',
          );
        case 'correction':
          await controller.memory.ingest(passage(2, 'Fifty'));
      }
      expect(
        await controller.memory.captureWavForSource(sourceId),
        '$id/microphone/initial/part',
      );
      final damaged = File(
        p.join(
          root.path,
          scenario == 'restored WAV' ? '$id/restored.wav' : originalPath,
        ),
      );
      final bytes = await damaged.readAsBytes();
      await damaged.delete();
      final retention = await _service(controller);
      final picker = DesktopSavedRecordings(
        memory: controller.memory,
        inspectMedia: retention.capture!.inspectMedia,
        notes: controller.notes,
      );
      expect(
        (await picker.recordings()).single.status,
        RecordingTranscription.damaged,
      );
      await damaged.writeAsBytes(bytes);
      final sent = <List<int>>[];
      await finishBatch(
        retention,
        id,
        decode: (wav) {
          final pcm = wav.sublist(44);
          sent.add(pcm);
          return [
            for (final (sample, text) in [(1, 'Violet'), (2, 'Gap')])
              if (pcm.indexOf(sample) case final offset when offset >= 0)
                (
                  start: offset / 96000 + 0.13,
                  end: offset / 96000 + 0.18,
                  text: text,
                  speaker: null,
                  overlap: false,
                  language: 'en-US',
                ),
          ];
        },
      );
      final rows = (await controller.memory.listSources(meetingId: id)).toList()
        ..sort((a, b) => a.input.startMs!.compareTo(b.input.startMs!));
      expect(sent.expand((pcm) => pcm), isNot(contains(1)));
      if (scenario == 'restored WAV') {
        expect(rows.map((row) => row.input.startMs), [0, 430]);
        expect(controller.notes.retentionGrace(id), isNotNull);
      }
      expect(rows.map((row) => row.input.content), switch (scenario) {
        'correction' => ['Fifty'],
        'restored WAV' => ['Fifteen', 'Gap'],
        'separate routes' => ['Gap'],
        _ => isEmpty,
      });
    });
  }

  test(
    'round 3 P1-3 legacy note ownership is recovered from the digest',
    () async {
      controller.notes.addUser('legacy', 'unchanged', 'Original body');
      final ref = SourceRef(
        sourceId: 'anchor',
        revision: 1,
        startUtf16: 0,
        endUtf16: 5,
      );
      controller.notes.addAssistant(
        'legacy',
        'assistant',
        'Copied passage',
        passage: ref,
      );
      controller.notes.addAssistant(
        'legacy',
        'untouched-assistant',
        'Assistant wording was untouched.',
        passage: ref,
      );
      final untouched = controller.notes.findAssistant(
        'legacy',
        'untouched-assistant',
        passage: ref,
      )!;
      final edited = controller.notes.findAssistant(
        'legacy',
        'assistant',
        passage: ref,
      )!;
      controller.notes.edit('legacy', edited.id, 'Replaced by the user');
      controller.notes.addUser('legacy', 'unknown', 'No digest remains');
      await controller.close();
      final db = sqlite3.open(p.join(workspace.path, 'meeting-notes.sqlite'));
      db.execute("UPDATE notes SET author='unknown' WHERE id='unknown'");
      db.execute('ALTER TABLE notes DROP COLUMN user_written');
      db.close();
      controller = await DesktopController.open(workspace);
      expect(
        {
          for (final note in controller.notes.list('legacy'))
            note.id: note.userWritten,
        },
        {
          'unchanged': true,
          edited.id: true,
          untouched.id: false,
          'unknown': true,
        },
      );
    },
  );

  test(
    'unedited legacy user notes survive assistant cleanup and meeting expiry',
    () async {
      const meeting = 'legacy-user-note';
      await _meeting(controller, meeting, _old);
      controller.notes.addUser(meeting, 'unedited', 'Bring a printed agenda.');
      await controller.close();
      final db = sqlite3.open(p.join(workspace.path, 'meeting-notes.sqlite'));
      db.execute('ALTER TABLE notes DROP COLUMN user_written');
      db.close();
      controller = await DesktopController.open(workspace);

      await DesktopDataReset(workspace).stage(DataReset.assistant);
      await controller.close();
      controller = await DesktopController.open(workspace);
      expect(
        controller.notes.list(meeting).single.text,
        'Bring a printed agenda.',
      );

      final retention = await _service(controller);
      await retention.apply(monthOnly, await retention.preview(monthOnly));
      expect(await controller.memory.isMeetingDeleted(meeting), isTrue);
      expect(
        controller.notes.list(meeting).single.text,
        'Bring a printed agenda.',
      );
      expect(controller.notes.standaloneNoteTitles, contains(meeting));
    },
  );

  test(
    'round 4 chat-created notes stay assistant-owned and survive expiry',
    () async {
      const meeting = 'assistant-quote';
      await _meeting(controller, meeting, _old);
      await controller.memory.ingest(
        source('assistant-quote-source', meeting: meeting),
      );
      await controller.refresh();
      controller.configure(offlineProvider());
      var calls = 0;
      await controller.ask(
        'Save that phrase as a note',
        client: MockClient((_) async {
          if (calls++ == 0) {
            return openAiResponse(
              call('agp_note_add', {
                'meeting_id': meeting,
                'text': _spoken,
              }, 'add'),
            );
          }
          return reply('Saved.');
        }),
      );
      final note = controller.notes.list(meeting).single;
      final retention = await _service(controller);
      await retention.apply(monthOnly, await retention.preview(monthOnly));
      expect(
        (note.author, note.userWritten, controller.notes.list(meeting).length),
        ('assistant', false, 1),
      );
    },
  );

  test('excluding a bound passage leaves its WAV bound', () async {
    final (id, _) = await oldRecording();
    final retention = await _service(controller);
    await finishBatch(retention, id);
    final original = (await controller.memory.listSources(meetingId: id))
        .single;
    await controller.memory.excludeSource(
      original.input.sourceId,
      operationId: 'exclude-original',
    );
    controller.notes.resetRecordingTranscription(id);
    controller.notes.recordAudioDamage(id, DateTime.now());
    await finishBatch(retention, id);
    expect(await controller.memory.listSources(meetingId: id), isEmpty);
  });

  for (final resetMeetings in [false, true]) {
    test(
      resetMeetings
          ? 'Meetings reset permits a fresh transcript of previously deleted live audio'
          : 'deleted live passage stays unavailable after restoring the WAV and repairing',
      () async {
        final (id, wav) = await oldRecording();
        final bytes = await wav.readAsBytes();
        final passage = SourceInput(
          eventId: 'live-passage',
          sourceId: 'asr/$id/microphone/initial/live/mono/1-0',
          revision: 1,
          kind: SourceKind.transcript,
          content: _spoken,
          recordedAt: _old,
          ingestedAt: _old,
          finalized: true,
          meetingId: id,
          startMs: 0,
          endMs: 100,
        );
        await controller.memory.commitCaptureWindow(
          meeting: controller.meetings.single,
          decoder: 'diarized-live-v1',
          windowId: '$id/diarized',
          fingerprint: 'live-completed',
          segments: [passage],
        );
        controller.notes.setTranscriptionState(
          id,
          RecordingTranscription.complete,
        );
        await controller.changeTranscript(passage);
        expect(await controller.memory.readSource(passage.sourceId), isNull);

        await wav.delete();
        var retention = await _service(controller, now: DateTime.now);
        final picker = DesktopSavedRecordings(
          memory: controller.memory,
          inspectMedia: retention.capture!.inspectMedia,
          notes: controller.notes,
        );
        expect(
          (await picker.recordings()).single.status,
          RecordingTranscription.damaged,
        );
        await wav.writeAsBytes(bytes);

        if (resetMeetings) {
          await retention.stop();
          await retention.capture!.close();
          await DesktopDataReset(workspace).stage(DataReset.meetings);
          await controller.close();
          controller = await DesktopController.open(workspace);
          retention = await _service(controller, now: DateTime.now);
        }

        await finishBatch(retention, id);
        final meetingId = resetMeetings
            ? (await controller.memory.rebuiltMeetingForRecording(id))!.id
            : id;
        expect(
          controller.notes.transcriptionState(id),
          RecordingTranscription.complete,
        );
        expect(
          await controller.memory.listSources(meetingId: meetingId),
          resetMeetings ? hasLength(1) : isEmpty,
        );
      },
    );
  }

  test(
    'round 3 P1-7 a restored live WAV can transcribe with a batch binding',
    () async {
      final (id, wav) = await oldRecording();
      final audio = await wav.readAsBytes();
      await controller.memory.commitCaptureWindow(
        meeting: controller.meetings.single,
        decoder: 'diarized-live-v1',
        windowId: '$id/live-wavs',
        fingerprint: 'interrupted-without-a-completed-WAV',
        segments: [],
      );
      controller.notes.setTranscriptionState(
        id,
        RecordingTranscription.complete,
      );
      await wav.delete();
      final retention = await _service(controller, now: DateTime.now);
      final picker = DesktopSavedRecordings(
        memory: controller.memory,
        inspectMedia: retention.capture!.inspectMedia,
        notes: controller.notes,
      );
      expect(
        (await picker.recordings()).single.status,
        RecordingTranscription.damaged,
      );
      await wav.writeAsBytes(audio);
      await finishBatch(retention, id);
      expect(
        controller.notes.transcriptionState(id),
        RecordingTranscription.complete,
      );
      expect(await controller.memory.listSources(meetingId: id), isNotEmpty);
    },
  );

  test(
    'round 3 P1-7 healthy audio in retry cannot defer expiry past thirty days',
    () async {
      final (id, _) = await oldRecording();
      controller.notes.setTranscriptionState(id, RecordingTranscription.retry);
      var elapsed = Duration.zero;
      final retention = await _service(
        controller,
        now: () => _now.add(elapsed),
        elapsed: () => elapsed,
      );
      await retention.apply(monthOnly, await retention.preview(monthOnly));
      expect(await controller.memory.isMeetingDeleted(id), isFalse);
      elapsed = const Duration(days: 40);
      await retention.sweep();
      expect(await controller.memory.isMeetingDeleted(id), isTrue);
    },
  );

  test(
    'round 3 P1-7 three provider retry failures mark healthy audio incomplete',
    () async {
      final (id, _) = await oldRecording();
      controller.notes.setTranscriptionState(id, RecordingTranscription.retry);
      final retention = await _service(controller, now: DateTime.now);
      for (var i = 0; i < 3; i++) {
        await expectLater(
          finishBatch(retention, id, failing: true),
          throwsA(isA<SpeechFailure>()),
        );
      }
      expect(controller.notes.transcriptionState(id)?.name, 'incomplete');
      await retention.apply(monthOnly, await retention.preview(monthOnly));
      expect(await controller.memory.isMeetingDeleted(id), isTrue);
    },
  );

  test(
    'explicit Meetings reset clears excluded WAV bindings for a fresh rebuild',
    () async {
      final (id, _) = await oldRecording();
      final first = await _service(controller);
      await finishBatch(first, id);
      final original = (await controller.memory.listSources(meetingId: id))
          .single;
      await controller.memory.excludeSource(
        original.input.sourceId,
        operationId: 'exclude-before-reset',
      );
      await first.stop();
      await first.capture!.close();
      await DesktopDataReset(workspace).stage(DataReset.meetings);
      await controller.close();
      controller = await DesktopController.open(workspace);
      final second = await _service(controller);
      await finishBatch(second, id);
      final rebuilt = (await controller.memory.rebuiltMeetingForRecording(id))!;
      expect(
        await controller.memory.listSources(meetingId: rebuilt.id),
        hasLength(1),
      );
    },
  );

  for (final sequence in [
    (
      'Astra',
      [DateTime.utc(2026, 12), DateTime.utc(2026, 10), DateTime.utc(2026, 11)],
    ),
    (
      'forward-back-forward',
      [
        DateTime.utc(2026, 10),
        DateTime.utc(2026, 12),
        DateTime.utc(2026, 11),
        DateTime.utc(2026, 12),
      ],
    ),
    (
      'back-forward',
      [DateTime.utc(2026, 3), DateTime.utc(2026, 1), DateTime.utc(2026, 2)],
    ),
  ]) {
    test('round 3 P1-8 clock detects ${sequence.$1} sequence', () {
      var index = 0;
      final clock = RetentionClock(
        now: () => sequence.$2[index],
        elapsed: () => Duration(minutes: index),
      );
      for (; index < sequence.$2.length - 1; index++) {
        clock.sample();
      }
      expect(clock.sample().jumped, isTrue);
    });
  }

  testWidgets(
    'round 3 attach import keeps the rebuilt meeting recording link',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final meeting = await tester.runAsync(() async {
        final (id, _) = await oldRecording();
        await controller.memory.deleteMeeting(id, keepAudio: true);
        await finishBatch(await _service(controller), id);
        final rebuilt = controller.meetings.single;
        await controller.selectMeeting(rebuilt);
        return rebuilt;
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: UiPreferences.defaults.themeDataFor(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showMeetingImportDialog(context, controller),
                child: const Text('Open import'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open import'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to current meeting'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Transcript text'),
        'A separate imported passage.',
      );
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Import'));
        final clock = Stopwatch()..start();
        Future<List<SourceSnapshot>> sources() =>
            controller.memory.listSources(meetingId: meeting!.id);
        while ((await sources()).length < 2 &&
            clock.elapsed < const Duration(seconds: 2)) {
          await tester.pump(const Duration(milliseconds: 100));
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(await sources(), hasLength(2));
      });
      expect(controller.meetings.single.recordingId, meeting!.recordingId);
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

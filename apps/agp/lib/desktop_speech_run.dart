import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart' show BeginProviderUsage;
import 'package:agp_capture/agp_capture.dart' show captureClock;
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'desktop_openrouter.dart';
import 'desktop_notes.dart' show DesktopNotes, RecordingTranscription;
import 'desktop_saved_recordings.dart'
    show captureWavBindings, damagedTranscriptionWav, playableTranscriptionWav;
import 'desktop_provider_profiles.dart';
import 'desktop_retention_clock.dart';
import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart';
import 'desktop_speech_scratch.dart';
import 'desktop_transcription_vocabulary.dart';
import 'desktop_transcription_identity.dart'
    show TranscriptionFileIdentity, transcriptionDigest;

/// A provider-final, attributed span on the capture clock. Speaker labels are
/// scoped to a route, recording epoch and ASR connection.
typedef FinalizedSpeechTurn = ({
  String meetingId,
  String track,
  String epoch,
  int connection,
  String speaker,
  int startMs,
  int endMs,
  String text,
});

const maxLiveSpeechTurnBytes = 1400;

// Heads Up serializes the text into JSON inside a JSON request and reserves
// bytes for envelope fields.
int liveSpeechTurnBytes(String text) =>
    utf8.encode(jsonEncode(jsonEncode(text))).length + 150;

typedef _LiveSpeechSpan = ({
  String text,
  String? speaker,
  bool overlap,
  int startMs,
  int endMs,
});

typedef SpeechRun = ({SpeechProfile profile, String? key, SpeechDispatch mode});
typedef SpeechTrack = ({String track, String epoch, PcmFormat format});
typedef SpeechSource = ({
  String clock,
  String route,
  String time,
  String speaker,
});

const _legacyBatchRepairModePrefix = 'batch-repair-';

/// The name of a capture route, as the user sees it.
String speechRouteName(String track) => switch (track) {
  'microphone' => 'Microphone',
  'imported' => 'Imported file',
  'playbackStream' =>
    defaultTargetPlatform == TargetPlatform.windows
        ? 'System audio'
        : 'App playback',
  _ => track,
};

/// The name of a recording epoch: the start, or the Nth resume.
String speechEpochName(String epoch) => epoch == 'initial'
    ? 'Start'
    : 'Resume ${int.tryParse(epoch.split('-').last) ?? epoch}';

/// One line of the live transcript. Interim lines may still change.
///
/// [at] is the start of its first word on one monotonic clock that runs from
/// the start of the recording. Each route is anchored on it when its first
/// audio arrives after a start or resume, so lines from the microphone and
/// system audio interleave in the order they were spoken, however long each
/// route took to set up. Wall-clock changes do not move them.
typedef LiveCaptionLine = ({
  FinalizedSpeechTurn turn,
  Duration at,
  bool interim,
});

const maxLiveCaptionLines = 120;

/// The live transcript of one recording in one bounded list.
///
/// Final lines from every route are ordered by [LiveCaptionLine.at]. Each
/// route's newest interim lines follow them and are replaced on every update.
class LiveCaptions {
  final _lines = <LiveCaptionLine>[];

  List<LiveCaptionLine> get lines => List.unmodifiable(_lines);

  /// The final line that arrived last, which may sort before older lines.
  LiveCaptionLine? newestFinal;

  /// How many final lines have arrived. It never decreases.
  int finalCount = 0;

  /// Replaces the interim lines of [track] and [epoch] with the interim
  /// [lines], and adds the final ones.
  void put(String track, String epoch, Iterable<LiveCaptionLine> lines) {
    clearInterim(track: track, epoch: epoch);
    for (final line in lines) {
      if (!line.interim) {
        newestFinal = line;
        finalCount++;
      }
      var i = _lines.length;
      while (i > 0 && _before(line, _lines[i - 1])) {
        i--;
      }
      _lines.insert(i, line);
    }
    if (_lines.length > maxLiveCaptionLines) {
      _lines.removeRange(0, _lines.length - maxLiveCaptionLines);
    }
  }

  static bool _before(LiveCaptionLine a, LiveCaptionLine b) {
    if (a.interim != b.interim) return b.interim;
    if (a.at != b.at || !a.interim) return a.at < b.at;
    // Interim lines are replaced on every update. Keep ties in a fixed order.
    final route = '${a.turn.track}/${a.turn.epoch}';
    return route.compareTo('${b.turn.track}/${b.turn.epoch}') < 0;
  }

  void clearInterim({String? track, String? epoch}) => _lines.removeWhere(
    (line) =>
        line.interim &&
        (track == null || line.turn.track == track) &&
        (epoch == null || line.turn.epoch == epoch),
  );

  void clear() {
    _lines.clear();
    newestFinal = null;
  }
}

/// Exposes the route clock and anonymous attribution from an archived source.
SpeechSource? speechSource(SourceInput input) {
  final parts = input.sourceId.split('/');
  if (input.startMs == null ||
      input.endMs == null ||
      parts.length != 7 ||
      parts.first != 'asr') {
    return null;
  }
  final mode = parts[4];
  final repaired =
      mode.startsWith(_legacyBatchRepairModePrefix) &&
      mode.length > _legacyBatchRepairModePrefix.length;
  if (mode != 'batch' && mode != 'live' && !repaired) {
    return null;
  }
  return (
    clock: parts.take(4).join('/'),
    route:
        '${speechRouteName(parts[2])} · ${speechEpochName(parts[3])}'
        ' · ${parts[5] == 'stereo-mix' ? 'Stereo mix' : 'Mono'}',
    time: '${input.startMs! / 1000}–${input.endMs! / 1000} s',
    speaker: input.speakerLabel ?? 'Unknown speaker',
  );
}

class DesktopSpeechRun extends ChangeNotifier {
  DesktopSpeechRun({
    required this.profiles,
    required this.memory,
    required this.mediaRoot,
    required this.inspectMedia,
    required this.save,
    required this.onSaved,
    this.onFinalizedTurns,
    this.routerClient,
    this.beginUsage,
    this.onRecordingState,
    this.recordingNotes,
    this.canStartJob,
  }) {
    profiles.addListener(_profilesChanged);
  }

  final void Function(
    List<FinalizedSpeechTurn>, {
    required DateTime frameZeroAt,
  })?
  onFinalizedTurns;
  final DesktopSpeechProfiles profiles;
  final http.Client? routerClient;
  final BeginProviderUsage? beginUsage;
  final bool Function()? canStartJob;
  final MemoryStore memory;
  final Directory mediaRoot;
  final Future<MediaCatalog?> Function() inspectMedia;
  final Future<void> Function(Future<void> Function()) save;
  final Future<void> Function(String captureId, String? sourceId, bool focus)
  onSaved;
  final _connections = <(String, String, String?), _LiveTrack>{};
  final _captions = LiveCaptions();
  int _liveConnectionId = 0;
  final _liveSpeakers = <String, Map<String, int>>{};
  Duration _start = Duration.zero;
  SpeechRun? _config;
  String? _recording;
  Future<void>? _job;
  bool get busy => _job != null;
  bool _disposed = false;
  String? status;
  String? _jobRecording;
  final void Function(String id, RecordingTranscription state)?
  onRecordingState;
  String? get jobRecording => _jobRecording;
  final DesktopNotes? recordingNotes;
  bool _jobHasGaps = false;
  bool _jobNeedsRetry = false;
  bool _jobCancelled = false;
  void stopMeeting(String id) {
    if (_jobRecording == id) _jobCancelled = true;
  }

  void _checkJob() {
    if (_jobCancelled) throw const SpeechFailure('Transcription stopped.');
  }

  List<String> get liveText => liveTextWithNames(const SpeakerNames.empty());

  List<String> liveTextWithNames(SpeakerNames names) => [
    for (final track in _connections.values)
      if (track.latestFinal.isNotEmpty || track.interim.isNotEmpty)
        '${speechRouteName(track.route.track)}'
            '${track._scope > 1 ? ' · Connection ${track._scope}' : ''} · '
            '${track.finalPreview(names.forTrack(track.route.track))}'
            '${track.latestFinal.isNotEmpty && track.interim.isNotEmpty ? '\n' : ''}'
            '${track.interimPreview(names.forTrack(track.route.track))}',
  ];

  /// Whether this recording is transcribed live.
  bool get liveCaptioning => liveCaptionMeetingId != null;

  String? get liveCaptionMeetingId =>
      _config?.mode == SpeechDispatch.live ? _recording : null;

  /// The live transcript of the current recording.
  LiveCaptions get liveCaptions => _captions;

  /// Live transcription gaps remain relevant after capture pauses.
  String? get pausedCaptionStatus =>
      _connections.values.any((track) => track.gap)
      ? 'Live transcription had gaps. You can use saved audio after stopping.'
      : null;

  void startCapture(String captureId) {
    _recording = captureId;
    _liveSpeakers.clear();
    if (!busy) _jobCancelled = false;
    _captions.clear();
    _start = captureClock.elapsed;
    _config = profiles.automatic;
    if (_config != null && busy) {
      _config = null;
      _report(
        'Another transcription is running. This recording can be transcribed manually.',
      );
      return;
    }
    _report(switch (_config?.mode) {
      SpeechDispatch.live =>
        'Live transcription connecting. Audio is also saved locally.',
      SpeechDispatch.automatic => 'Transcription will start after recording.',
      _ => null,
    });
  }

  void addPcm(
    String track,
    String epoch,
    PcmFormat format,
    int startFrame,
    Uint8List pcm,
    Duration receivedAt, {
    String? wavId,
  }) {
    final config = _config;
    if (config?.mode != SpeechDispatch.live) return;
    final captureId = _recording!;
    final route = (track: track, epoch: epoch, format: format);
    final key = (track, epoch, wavId);
    final connection = _connections.putIfAbsent(key, () {
      for (final prior in _connections.values.where(
        (prior) => prior.route.track == track && prior.route.epoch == epoch,
      )) {
        if (prior.wavId != null) {
          _publishLiveWav(captureId, prior, rolling: true).ignore();
        } else {
          unawaited(prior.finish());
        }
      }
      // Each route begins receiving audio again on resume. Map its
      // cumulative frame clock from the first observed PCM: to wall time for
      // Heads Up, and to the shared clock for the live transcript. A route
      // that takes longer to set up is anchored when its audio arrives.
      // [receivedAt] is on the capture clock, read before any disk write.
      final afterFirstChunk = Duration(
        microseconds:
            (startFrame + pcm.length ~/ format.bytesPerFrame) *
            Duration.microsecondsPerSecond ~/
            format.sampleRate,
      );
      final routeZero = receivedAt - _start - afterFirstChunk;
      final frameZeroAt = DateTime.now().toUtc().subtract(afterFirstChunk);
      final speakerScopes = <int, int>{};
      return _LiveTrack(
        route,
        wavId,
        config!,
        profiles.cloud,
        vocabulary: () => profiles.vocabulary.terms,
        beginUsage,
        wavId == null ? null : _liveSpeakers.putIfAbsent(track, () => {}),
        (gap) {
          if (gap) _captions.clearInterim(track: track, epoch: epoch);
          if (_connections[key]?.reconnecting != true && gap) {
            // A closing epoch keeps its gap for the archive but does not
            // change the status of the routes that are recording now.
            _notify();
          } else if (gap) {
            _report(
              'Live gap detected. Reconnecting while recording locally. Use saved audio after stop.',
            );
          } else if (!_connections.values.any((track) => track.reconnecting)) {
            _report('Live transcription · provider results may be revised.');
          } else {
            _notify();
          }
        },
        (finals, interims, scope, speakers, finalResult) {
          if (_disposed) return;
          FinalizedSpeechTurn turn(_LiveSpeechSpan span, String speaker) => (
            meetingId: captureId,
            track: track,
            epoch: epoch,
            connection: wavId == null
                ? scope
                : speakerScopes.putIfAbsent(scope, () => ++_liveConnectionId),
            speaker: speaker,
            startMs: span.startMs,
            endMs: span.endMs,
            text: span.text,
          );
          LiveCaptionLine caption(_LiveSpeechSpan span, bool interim) => (
            turn: turn(span, switch (speakers[span.speaker]) {
              final number? => 'Speaker $number',
              null => 'Unknown speaker',
            }),
            at: routeZero + Duration(milliseconds: span.startMs),
            interim: interim,
          );
          if (_recording == captureId) {
            _captions.put(track, epoch, [
              for (final span in finals) caption(span, false),
              for (final span in interims) caption(span, true),
            ]);
          }
          if (!finalResult ||
              onFinalizedTurns == null ||
              (_recording != null && _recording != captureId)) {
            return;
          }
          onFinalizedTurns!([
            for (final span in finals)
              if (!span.overlap)
                if (speakers[span.speaker] case final speaker?)
                  turn(span, 'Speaker $speaker'),
          ], frameZeroAt: frameZeroAt);
        },
      );
    });
    connection.add(startFrame, pcm);
  }

  void pauseEpoch(String epoch) {
    _captions.clearInterim(epoch: epoch);
    _notify();
    for (final track in _connections.values.where(
      (track) => track.route.epoch == epoch,
    )) {
      final recording = _recording;
      if (recording != null && track.wavId != null) {
        _publishLiveWav(recording, track, rolling: true).ignore();
      } else {
        unawaited(track.finish());
      }
    }
  }

  void _profilesChanged() {
    if (_config == null || profiles.automatic == _config) return;
    for (final track in _connections.values) {
      track.abort();
    }
    _connections.clear();
    _captions.clear();
    _config = null;
    _report(
      'Automatic transcription stopped for this recording. Audio is still saved locally.',
    );
  }

  void abortCapture() {
    _recording = null;
    _config = null;
    for (final track in _connections.values) {
      track.abort();
    }
    _connections.clear();
    _captions.clear();
    _report(null);
  }

  void endCapture(String id, bool captureInterrupted) {
    if (_recording != id) return;
    final config = _config;
    final tracks = _connections.values.toList();
    _connections.clear();
    _captions.clear();
    _notify();
    _config = null;
    _recording = null;
    if (config == null) return;
    if (config.mode == SpeechDispatch.automatic) {
      if (captureInterrupted) {
        _recordRetry(id);
        _report(
          'Recording was interrupted. Review the saved audio before transcribing manually.',
        );
      } else {
        _background(
          () => batch(id, config.profile, key: config.key, automatic: true),
        );
      }
      return;
    }
    _background(
      () => _startJob(id, () async {
        _report('Finalizing live transcription…');
        if (tracks.any((track) => track.wavId != null)) {
          final completed = await Future.wait(
            tracks.map((track) async {
              if (track.wavId == null) return false;
              if (captureInterrupted && track._publication == null) {
                await track.finish();
                return false;
              }
              try {
                return await _publishLiveWav(id, track);
              } catch (_) {
                return false;
              }
            }),
          );
          final catalog = await inspectMedia();
          final bound = await memory.boundCaptureWavs(id);
          final saved = catalog?.segments.where(
            (asset) => asset.spec.sessionId == id,
          );
          _jobDamaged =
              saved?.any(
                (asset) =>
                    damagedTranscriptionWav(asset) &&
                    !bound.contains(asset.spec.identity),
              ) ??
              false;
          _jobNeedsRetry =
              captureInterrupted ||
              completed.any((value) => !value) ||
              (saved?.any(
                    (asset) =>
                        playableTranscriptionWav(asset) &&
                        !bound.contains(asset.spec.identity),
                  ) ??
                  false);
          _jobHasGaps =
              tracks.any((track) => track.savedWithGaps) ||
              (catalog?.tracks.any((t) => t.sessionId == id && t.gap != null) ??
                  false);
          _report(
            _jobNeedsRetry
                ? 'Live transcription is incomplete. Retry the remaining saved WAVs.'
                : 'Live transcription saved.',
          );
          return;
        }
        await Future.wait(tracks.map((track) => track.finish()));
        if (captureInterrupted ||
            tracks.isEmpty ||
            tracks.any((track) => track.gap)) {
          _jobNeedsRetry = true;
          _report(
            'Live transcription is incomplete. Saved WAVs are available in Meetings → Transcribe.',
          );
          return;
        }
        final sources = <SourceInput>[];
        final wavs = <String>{};
        final bindings = <String, String>{};
        for (final track in tracks) {
          final wavId = track.wavId;
          final rows = _sourceRows(
            id,
            track.route,
            'live',
            track.completed,
            configuredLanguages: config.profile.language.languages,
            sourceTag: wavId == null ? null : transcriptionDigest([wavId]),
          );
          sources.addAll(rows);
          if (wavId != null) {
            wavs.add(wavId);
            for (final row in rows) {
              bindings[row.sourceId] = wavId;
            }
          }
        }
        final verified = <String, String>{};
        final wavDigests = <String, String>{};
        if (recordingNotes != null || wavs.isNotEmpty) {
          final catalog = await inspectMedia();
          final entries =
              catalog?.segments
                  .where((entry) => entry.spec.sessionId == id)
                  .toList() ??
              <RecoveryEntry>[];
          _jobDamaged = entries.any(damagedTranscriptionWav);
          for (final entry in entries) {
            final spec = entry.spec;
            final covered = tracks.any(
              (track) =>
                  (track.wavId == spec.identity ||
                      (track.wavId == null &&
                          track.route.track == spec.trackId &&
                          track.route.epoch == spec.epochId)) &&
                  track._base <= spec.startFrame &&
                  track._after >= spec.startFrame + (entry.frames ?? 0),
            );
            if (covered && entry.isPlayable && entry.sha256 != null) {
              verified[spec.relativePath] = entry.sha256!;
              if (wavs.contains(spec.identity)) {
                wavDigests[spec.identity] = entry.sha256!;
              }
            }
            if (spec.gaps.isNotEmpty || !covered || !entry.isPlayable) {
              _jobHasGaps = true;
            }
          }
          _jobHasGaps |=
              catalog?.tracks.any(
                (track) => track.sessionId == id && track.gap != null,
              ) ??
              false;
        }
        await _commit(
          id,
          'diarized-live-v1',
          transcriptionDigest([config.profile.toString(), id]),
          sources,
          window: wavs.isEmpty ? null : '$id/live-wavs',
          processedWavs: wavs,
          sourceWavs: bindings,
          wavDigests: wavDigests,
        );
        recordingNotes?.markTranscribedWavs(id, verified);
        _report(
          sources.isEmpty
              ? 'Live transcription finished. No speech detected.'
              : 'Saved ${sources.length} live transcript passages.',
        );
      }),
    );
  }

  Future<bool> _publishLiveWav(
    String id,
    _LiveTrack track, {
    bool rolling = false,
  }) => track._publication ??= _commitLiveWav(id, track, rolling: rolling);

  Future<bool> _commitLiveWav(
    String id,
    _LiveTrack track, {
    required bool rolling,
  }) async {
    await track.finish();
    if (track.gap || track._aborted) return false;
    final wav = track.wavId!;
    final entries = rolling
        ? (await MediaLibrary.inspectInventory(mediaRoot, wavId: wav)).segments
        : (await inspectMedia())?.segments ?? const <RecoveryEntry>[];
    final asset = entries
        .where((entry) => entry.spec.identity == wav)
        .firstOrNull;
    final rate = track.route.format.sampleRate;
    final start = asset?.spec.startFrame ?? track._base;
    final end = asset?.frames == null ? track._after : start + asset!.frames!;
    final tolerance = rate ~/ 2;
    final complete =
        track._base <= start &&
        track._after >= end - tolerance &&
        track.processedAfter >= end - tolerance;
    final verified =
        complete &&
        asset != null &&
        playableTranscriptionWav(asset) &&
        track._after >= end;
    track.savedWithGaps = asset?.spec.gaps.isNotEmpty ?? false;
    final tag = transcriptionDigest([wav]);
    final rows = _sourceRows(
      id,
      track.route,
      'live',
      track.completed,
      configuredLanguages: track.config.profile.language.languages,
      sourceTag: tag,
      speakerNumber: track.numberSpeaker,
    );
    await _commit(
      id,
      'diarized-live-v1',
      transcriptionDigest([wav, asset?.sha256, track.processedAfter]),
      rows,
      window: '$id/live-wav/$tag',
      processedWavs: {wav},
      sourceWavs: {for (final row in rows) row.sourceId: wav},
      partialWavs: complete ? const {} : {wav},
      wavDigests: verified ? {wav: asset.sha256!} : const {},
    );
    if (verified) {
      recordingNotes?.markTranscribedWavs(id, {
        asset.spec.relativePath: asset.sha256!,
      });
    }
    return complete;
  }

  void _background(Future<void> Function() work) => unawaited(
    Future<void>.sync(work)
        .catchError((Object error) => _report(_error(error))),
  );

  Future<void> wait() async {
    try {
      await _job;
    } catch (_) {
      // The action that dispatched the job already reports its error.
    }
  }

  Future<void> _startJob(
    String id,
    Future<void> Function() work, {
    bool manualRetry = false,
  }) {
    if (busy) throw const SpeechFailure('A transcription is already running.');
    if (canStartJob?.call() == false) {
      throw const SpeechFailure('Wait for workspace cleanup to finish.');
    }
    final before = recordingNotes?.transcriptionState(id);
    if (!manualRetry && before?.isIncomplete == true) {
      throw SpeechFailure(
        before == RecordingTranscription.incompleteDamaged
            ? 'Incomplete — audio damaged'
            : 'Incomplete',
      );
    }
    _jobRecording = id;
    _jobCancelled = false;
    _jobNeedsRetry = false;
    _jobHasGaps = false;
    _jobDamaged = false;
    _jobRepair = false;
    _jobNoOp = false;
    _jobTitle = null;
    final run = Future<void>.microtask(() async {
      try {
        onRecordingState?.call(id, RecordingTranscription.running);
        await work();
        if (_jobNoOp &&
            (before == RecordingTranscription.complete ||
                before == RecordingTranscription.completeWithGaps)) {
          onRecordingState?.call(id, before!);
          return;
        }
        if (_jobDamaged) {
          _recordRetry(
            id,
            damaged: true,
            failedRetry: manualRetry && !_jobCancelled,
            alreadyIncomplete: before?.isIncomplete == true,
          );
          return;
        }
        if (_jobNeedsRetry) {
          _recordRetry(
            id,
            failedRetry: manualRetry && !_jobCancelled,
            alreadyIncomplete: before?.isIncomplete == true,
          );
        } else {
          if (_jobNoOp ||
              _jobRepair ||
              (manualRetry &&
                  (before?.isIncomplete == true ||
                      before == RecordingTranscription.retry ||
                      before == RecordingTranscription.damaged ||
                      before == RecordingTranscription.running ||
                      await memory.audioKeptByMeetingReset(id)))) {
            recordingNotes?.giveRetentionGrace(
              [id],
              processRetentionClock
                  .sample(preview: true)
                  .time
                  .add(const Duration(days: 7)),
            );
          }
          onRecordingState?.call(
            id,
            _jobHasGaps
                ? RecordingTranscription.completeWithGaps
                : RecordingTranscription.complete,
          );
        }
      } catch (_) {
        _recordRetry(
          id,
          damaged: _jobDamaged,
          failedRetry: manualRetry && !_jobCancelled,
          alreadyIncomplete: before?.isIncomplete == true,
        );
        rethrow;
      } finally {
        _job = null;
        _jobRecording = null;
        _jobTitle = null;
        _notify();
      }
    });
    _job = run;
    _notify();
    return run;
  }

  bool _jobDamaged = false;
  bool _jobRepair = false;
  bool _jobNoOp = false;

  /// The meeting title for an imported file; null keeps the generated one.
  ///
  /// Scoped to the job's recording: commits for any other recording (a live
  /// capture that starts later) never use it, and it is cleared when the job
  /// ends.
  ({String recording, String title})? _jobTitle;

  /// The imported title for commits of [recording], or null.
  @visibleForTesting
  String? importedTitleFor(String recording) =>
      _jobTitle?.recording == recording ? _jobTitle?.title : null;

  @visibleForTesting
  String? get jobRecordingForTest => _jobRecording;

  void _recordRetry(
    String id, {
    bool damaged = false,
    bool failedRetry = false,
    bool alreadyIncomplete = false,
  }) {
    final state =
        recordingNotes?.recordRetry(
          id,
          processRetentionClock.sample(preview: true).time,
          failedRetry: failedRetry,
          damaged: damaged,
          alreadyIncomplete: alreadyIncomplete,
        ) ??
        (damaged
            ? RecordingTranscription.damaged
            : RecordingTranscription.retry);
    onRecordingState?.call(id, state);
  }

  Future<void> batch(
    String id,
    SpeechProfile profile, {
    String? key,
    SessionProvider? approvedRouter,
    bool automatic = false,
    String? title,
  }) => _startJob(id, () async {
    _jobTitle = title == null ? null : (recording: id, title: title);
    if (_config?.mode == SpeechDispatch.live) {
      throw const SpeechFailure(
        'Stop the live transcription before starting a batch.',
      );
    }
    var meetingId = id;
    final expired = !automatic && await memory.meetingDeletedByRetention(id);
    if (await memory.audioKeptByMeetingReset(id) || expired) {
      final rebuilt = await memory.rebuiltMeetingForRecording(id);
      if (rebuilt != null) {
        meetingId = rebuilt.id;
      } else {
        _jobRepair = true;
        final random = Random.secure();
        do {
          meetingId =
              'retry-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
        } while (await memory.hasMeetingId(meetingId));
      }
    }
    final decoder = 'diarized-batch-v1/${profile.provider.name}';
    _report(
      automatic ? 'Automatic transcription started.' : 'Preparing saved audio…',
    );
    final catalog = await inspectMedia();
    final captured = [
      for (final entry in catalog?.segments ?? <RecoveryEntry>[])
        if (entry.spec.sessionId == id) entry,
    ];
    final playable = captured.where(playableTranscriptionWav).toList();
    final legacyMeeting =
        _jobRepair && expired && !await memory.recordingWasReset(id)
        ? id
        : meetingId;
    final coverage = await captureWavBindings(
      memory,
      id,
      legacyMeeting,
      captured,
      notesProofs: recordingNotes?.transcribedWavs(id) ?? const {},
    );
    _jobDamaged = captured.any(
      (entry) =>
          damagedTranscriptionWav(entry) &&
          !coverage.wavs.contains(entry.spec.identity),
    );
    if (coverage.legacy && coverage.wavs.isNotEmpty) {
      await memory.bindLegacyCaptureWavs(
        id,
        coverage.wavs,
        coverage.sources,
        wavDigests: {
          for (final entry in playable)
            if (coverage.trustedProofs.contains(entry.spec.identity))
              entry.spec.identity: entry.sha256!,
        },
      );
    }
    _jobHasGaps =
        captured.any((entry) => entry.spec.gaps.isNotEmpty) ||
        (catalog?.tracks.any(
              (track) => track.sessionId == id && track.gap != null,
            ) ??
            false);
    final entries = playable
        .where((entry) => !coverage.wavs.contains(entry.spec.identity))
        .toList();
    if (entries.isEmpty) {
      if (!_jobDamaged &&
          captured.isNotEmpty &&
          captured.every(
            (entry) => coverage.wavs.contains(entry.spec.identity),
          )) {
        await _recoverWavProofs(id, legacyMeeting, playable);
        _jobNoOp = true;
        _report('This recording already has a saved transcript.');
        return;
      }
      if (!_jobDamaged && captured.isNotEmpty) {
        _jobHasGaps = true;
        _report('Transcription finished. No audio was captured.');
        return;
      }
      throw const SpeechFailure(
        'No finalized audio is available for this recording.',
      );
    }
    final routed = profile.provider == SpeechProvider.openrouter;
    if (routed &&
        (automatic ||
            approvedRouter == null ||
            !identical(approvedRouter, profiles.routerSession) ||
            profile != profiles.profile(SpeechProvider.openrouter))) {
      throw const SpeechFailure(
        'Review the current OpenRouter route before sending audio.',
      );
    }
    final credential = routed
        ? null
        : automatic
        ? key
        : profiles.keyFor(profile);
    if (profile.provider.cloud && !routed && credential == null) {
      throw const SpeechFailure(
        'Validate a transcription API key before sending audio.',
      );
    }
    _jobRepair |=
        _jobDamaged ||
        coverage.wavs.isNotEmpty ||
        (recordingNotes?.hasAudioDamage(id) ?? false);
    entries.sort((a, b) {
      int epoch(SegmentSpec spec) =>
          int.tryParse(spec.epochId.split('-').last) ?? 0;
      final byEpoch = epoch(a.spec).compareTo(epoch(b.spec));
      if (byEpoch != 0) return byEpoch;
      final byFrame = a.spec.startFrame.compareTo(b.spec.startFrame);
      return byFrame == 0
          ? a.spec.identity.compareTo(b.spec.identity)
          : byFrame;
    });
    final root = await mediaRoot.resolveSymbolicLinks();
    final scratch = await createSpeechScratch(
      profiles.workspace,
      SpeechScratchKind.batch,
    );
    var passageCount = 0;
    var speakerCount = await memory.highestCaptureSpeaker(id);
    try {
      for (final (index, entry) in entries.indexed) {
        _checkJob();
        final spec = entry.spec;
        final route = (
          track: spec.trackId,
          epoch: spec.epochId,
          format: spec.format,
        );
        _report(
          'Transcribing recording file ${index + 1} of ${entries.length} with ${profile.provider.label}…',
        );
        final wav = File(p.join(scratch.path, 'track.wav'));
        await _copyWavForSpeech(wav, entry, root);
        final rate = spec.format.sampleRate;
        final captureBreaks = [
          for (final gap in spec.gaps)
            if (gap.beforeFrame > spec.startFrame &&
                gap.beforeFrame < spec.startFrame + entry.frames!)
              (gap.beforeFrame - spec.startFrame) / rate,
        ];
        _checkJob();
        void checkRoute() {
          _checkJob();
          if (!identical(approvedRouter, profiles.routerSession)) {
            throw const SpeechFailure(
              'The OpenRouter route changed. Review it before trying again.',
            );
          }
        }

        if ((await memory.boundCaptureWavs(id)).contains(spec.identity)) {
          await wav.delete();
          continue;
        }
        if (routed) checkRoute();
        final vocabulary = profiles.vocabulary.terms;
        final words = routed
            ? await transcribeOpenRouter(
                approvedRouter!,
                wav,
                client: routerClient,
                beginUsage: beginUsage,
                audioSeconds: entry.frames! / rate,
                beforeDispatch: checkRoute,
                vocabulary: vocabulary,
              )
            : profile.provider.cloud
            ? await profiles.cloud.batch(
                profile,
                credential!,
                wav,
                beginUsage: beginUsage,
                sampleRate: route.format.sampleRate,
                vocabulary: vocabulary,
              )
            : await localSpeech(
                profiles.workspace,
                profile,
                wav: wav,
                captureBreaks: captureBreaks,
                vocabulary: vocabulary,
              );
        final offset = spec.startFrame / rate;
        final duration = entry.frames! / rate;
        if (words.any(
          (word) => word.start > duration || word.end > duration + 0.1,
        )) {
          throw const SpeechFailure(
            'The engine returned a timestamp outside the saved WAV.',
          );
        }
        final sortedWords = [...words]
          ..sort((a, b) => a.start.compareTo(b.start));
        final sourceTag = transcriptionDigest([spec.identity]);
        final requestSpeakers = <String, int>{};
        final sources = _sourceRows(
          meetingId,
          route,
          'batch',
          [
            (
              scope: 1,
              words: [
                for (final word in sortedWords)
                  (
                    start: offset + word.start,
                    end: offset + min(word.end, duration),
                    text: word.text,
                    speaker: word.speaker,
                    overlap: word.overlap,
                    language: word.language,
                  ),
              ],
              breaks: [for (final boundary in captureBreaks) offset + boundary],
            ),
          ],
          configuredLanguages: routed ? const [] : profile.language.languages,
          recordingId: id,
          sourceTag: sourceTag,
          speakerNumber: (raw) =>
              requestSpeakers.putIfAbsent(raw, () => ++speakerCount),
        );
        await _commit(
          meetingId,
          decoder,
          _batchWavFingerprint(entry),
          sources,
          focus: !automatic && index == 0,
          recordingId: id,
          window: _batchWavWindow(meetingId, entry),
          processedWavs: {spec.identity},
          wavDigests: {spec.identity: entry.sha256!},
          sourceWavs: {
            for (final source in sources) source.sourceId: spec.identity,
          },
        );
        recordingNotes?.markTranscribedWavs(id, {
          spec.relativePath: entry.sha256!,
        });
        passageCount += sources.length;
        await wav.delete();
      }
      _report(
        passageCount == 0
            ? 'Transcription finished. No speech detected.'
            : 'Saved $passageCount transcript passages.',
      );
    } catch (error) {
      _report(_error(error));
      rethrow;
    } finally {
      await releaseSpeechScratch(scratch, SpeechScratchKind.batch);
    }
  }, manualRetry: !automatic);

  Future<void> _recoverWavProofs(
    String recordingId,
    String meetingId,
    List<RecoveryEntry> playable,
  ) async {
    final notes = recordingNotes;
    if (notes == null) return;
    final boundDigests = await memory.boundCaptureWavDigests(recordingId);
    final partial = await memory.recordedPartialWavs(recordingId);
    final verified = <String, String>{};
    for (final entry in playable) {
      if (partial.contains(entry.spec.identity)) continue;
      final digest = entry.sha256!;
      final bound = boundDigests[entry.spec.identity];
      if (bound == digest ||
          (bound == null &&
              await memory.matchesCaptureWindow(
                _batchWavWindow(meetingId, entry),
                _batchWavFingerprint(entry),
              ))) {
        verified[entry.spec.relativePath] = digest;
      }
    }
    notes.markTranscribedWavs(recordingId, verified);
  }

  Future<void> _commit(
    String id,
    String decoder,
    String fingerprint,
    List<SourceInput> sources, {
    bool focus = false,
    String? recordingId,
    String? window,
    Set<String> processedWavs = const {},
    Map<String, String> sourceWavs = const {},
    Map<String, String> wavDigests = const {},
    Set<String> partialWavs = const {},
  }) async {
    _checkJob();
    final started = _recordedAt(recordingId ?? id);
    sources.sort((a, b) => a.startMs!.compareTo(b.startMs!));
    String? first;
    // An imported file keeps its title when it is transcribed again.
    final title =
        importedTitleFor(recordingId ?? id) ??
        switch (await memory.readMeeting(id)) {
          final stored? when stored.startedAt == started => stored.title,
          _ => null,
        };
    await save(() async {
      _checkJob();
      final receipt = await memory.commitCaptureWindow(
        meeting: Meeting(
          id: id,
          title: title ?? 'Recording • ${started.toIso8601String()}',
          startedAt: started,
          timezone: 'UTC',
          recordingId: recordingId == id ? null : recordingId,
        ),
        decoder: decoder,
        windowId: window ?? '$id/diarized',
        fingerprint: fingerprint,
        segments: sources,
        processedWavs: processedWavs,
        sourceWavs: sourceWavs,
        wavDigests: wavDigests,
        partialWavs: partialWavs,
      );
      first = receipt.changedRevisions.keys.firstOrNull;
    });
    await onSaved(id, first, focus);
  }

  String _error(Object error) => error is SpeechFailure
      ? error.message
      : 'Transcription could not finish. Check the saved WAVs, provider settings and available disk space.';

  void _report(String? message) {
    status = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    profiles.removeListener(_profilesChanged);
    abortCapture();
    super.dispose();
  }
}

typedef _ScopedWords = ({
  int scope,
  List<SpeechWord> words,
  List<double> breaks,
});

class _LiveTrack {
  _LiveTrack(
    this.route,
    this.wavId,
    this.config,
    this.cloud,
    this.beginUsage,
    this.sessionSpeakers,
    this.changed,
    this.spoken, {
    this.vocabulary,
  });
  final String? wavId;

  /// The current vocabulary, read again on every reconnect.
  final List<VocabularyTerm> Function()? vocabulary;
  final SpeechTrack route;
  final SpeechRun config;
  final SpeechCloud cloud;
  final BeginProviderUsage? beginUsage;
  final void Function(bool gap) changed;
  final void Function(
    List<_LiveSpeechSpan> finals,
    List<_LiveSpeechSpan> interims,
    int scope,
    Map<String, int> speakers,
    bool finalResult,
  )
  spoken;
  final completed = <_ScopedWords>[];
  final _buffer = <(int, Uint8List)>[];
  List<SpeechWord> _current = [];
  final Map<String, int>? sessionSpeakers;
  final _speakerNames = <String, int>{};
  Map<String, int> get _numbers => sessionSpeakers ?? _speakerNames;
  int numberSpeaker(String raw) =>
      _numbers.putIfAbsent(raw, () => _numbers.length + 1);
  Future<bool>? _publication;
  bool savedWithGaps = false;
  double? _finalUntil, _processedDuration;
  double _lastWordEnd = 0;
  int get processedAfter =>
      _base + ((_processedDuration ?? 0) * route.format.sampleRate).round();
  SpeechSocket? _socket;
  Future<void>? _opening, _closing;
  Timer? _retry;
  int _scope = 0, _base = 0, _after = 0, _bufferBytes = 0, _retrySeconds = 2;
  bool gap = false, _stopping = false, _aborted = false;

  /// Whether the connection is lost now. [gap] stays set for the archive.
  bool get reconnecting => _down && !_stopping;
  bool _down = false;
  List<({String? speaker, String text})> interim = const [];
  List<({String? speaker, String text})> latestFinal = const [];
  List<SpeechWord> _interimWords = const [];

  void add(int frame, Uint8List data) {
    if (_stopping) return;
    final pcm = _mono(data, route.format);
    if (_socket case final socket?) {
      if (frame != _after || !socket.add(pcm)) {
        _lost();
        socket.close();
        return;
      }
      _after += pcm.length ~/ 2;
      return;
    }
    if (_retry != null) return;
    // Queue up to three seconds while opening a connection. Local capture
    // proceeds even if handshakes, server backpressure, or reconnects lag.
    _buffer.add((frame, pcm));
    _bufferBytes += pcm.length;
    if (_bufferBytes > route.format.sampleRate * 2 * 3) {
      _bufferBytes -= _buffer.removeAt(0).$2.length;
      _gap();
    }
    _opening ??= _connect().whenComplete(() => _opening = null);
  }

  Future<void> _connect() async {
    final scope = ++_scope;
    _speakerNames.clear();
    _finalUntil = null;
    _lastWordEnd = 0;
    try {
      final socket = await cloud.connect(
        config.profile,
        config.key!,
        route.format.sampleRate,
        vocabulary: vocabulary?.call() ?? const [],
        (words, finalResult, until) {
          if (_aborted || _scope != scope || _socket == null) return;
          final rate = route.format.sampleRate;
          final length = (_after - _base) / rate;
          if (finalResult && words.any((word) => word.end > length + 0.1)) {
            throw const SpeechFailure(
              'Live transcript timestamp exceeded sent audio.',
            );
          }
          if (finalResult) {
            if (until != null) _finalUntil = max(_finalUntil ?? 0, until);
            for (final word in words) {
              _lastWordEnd = max(_lastWordEnd, word.end);
              if (word.speaker case final speaker?) numberSpeaker(speaker);
            }
          }
          // A paused or stopping route only delivers its last final words.
          if (!finalResult && _stopping) return;
          if (finalResult && _current.length + words.length > 250000) {
            throw const SpeechFailure(
              'Live transcript exceeded the in-memory limit.',
            );
          }
          final offset = _base / rate;
          final clocked = <SpeechWord>[
            for (final word in words)
              (
                start: offset + min(word.start, length),
                end: offset + min(word.end, length),
                text: word.text,
                speaker: word.speaker,
                overlap: word.overlap,
                language: word.language,
              ),
          ];
          final spans = _liveSpeechSpans(clocked).toList();
          if (finalResult) {
            interim = const [];
            // A final can cover less or more audio than the interim before
            // it. Clear the drafts in the span the provider reports, or else
            // up to its last word, and keep the provisional words after it.
            final end = _stopping
                ? double.infinity
                : until == null
                ? clocked.fold(offset, (end, word) => max(end, word.end))
                : offset + min(until, length);
            _interimWords = [
              for (final word in _interimWords)
                if (word.start >= end) word,
            ];
            _current.addAll(clocked);
            if (spans.isNotEmpty) {
              latestFinal = [
                for (final span in spans)
                  (speaker: span.speaker, text: span.text),
              ];
            }
          } else {
            interim = [
              for (final word in words.take(36))
                (speaker: word.speaker, text: word.text),
            ];
            _interimWords = clocked;
          }
          // Interim words may name a speaker before any final does. Number
          // them provisionally, in the order a final would.
          final speakers = {..._numbers};
          for (final word in _interimWords) {
            if (word.speaker case final speaker?) {
              speakers.putIfAbsent(speaker, () => speakers.length + 1);
            }
          }
          spoken(
            finalResult ? spans : const [],
            finalResult ? _liveSpeechSpans(_interimWords).toList() : spans,
            scope,
            speakers,
            finalResult,
          );
          changed(false);
        },
        beginUsage: beginUsage,
      );
      if (_aborted) {
        socket.close();
        return;
      }
      _socket = socket;
      _down = false;
      if (_buffer.isNotEmpty) {
        _base = _after = _buffer.first.$1;
        for (final (frame, pcm) in _buffer) {
          if (frame != _after || !socket.add(pcm)) {
            throw const SpeechFailure('Live audio buffer was interrupted.');
          }
          _after += pcm.length ~/ 2;
        }
        _buffer.clear();
        _bufferBytes = 0;
      }
      changed(false);
      unawaited(
        socket.done.then<void>(
          (_) {},
          onError: (Object _) {
            if (identical(_socket, socket)) _lost();
          },
        ),
      );
    } catch (_) {
      _lost();
    }
  }

  String finalPreview(SpeakerLabels names) {
    if (latestFinal.isEmpty) return '';
    return 'Final · ${[for (final span in latestFinal) '${names.label(_speakerLabel(span.speaker))} — ${span.text}'].join('\n')}';
  }

  String interimPreview(SpeakerLabels names) {
    if (interim.isEmpty) return '';
    final preview = <String>[];
    String? last;
    for (final word in interim) {
      final speaker = _speakerLabel(word.speaker);
      if (speaker != last) preview.add('${names.label(speaker)} —');
      last = speaker;
      preview.add(word.text);
    }
    return 'Interim · ${preview.join(' ')}';
  }

  String _speakerLabel(String? speaker) {
    final number = _numbers[speaker];
    return number == null ? 'Unknown speaker' : 'Speaker $number';
  }

  void _gap() {
    if (_aborted) return;
    gap = _down = true;
    interim = const [];
    latestFinal = const [];
    _interimWords = const [];
    changed(true);
  }

  void _lost() {
    _socket?.close();
    _socket = null;
    _buffer.clear();
    _bufferBytes = 0;
    _current.clear();
    _gap();
    if (!_stopping && _retry == null) {
      _retry = Timer(Duration(seconds: _retrySeconds), () => _retry = null);
      _retrySeconds = min(30, _retrySeconds * 2);
    }
  }

  Future<void> finish() => _closing ??= _finish();

  Future<void> _finish() async {
    _stopping = true;
    _retry?.cancel();
    await _opening;
    final socket = _socket;
    if (socket == null) {
      _gap();
      return;
    }
    try {
      await socket.finish();
      final metadata = socket.processedDuration;
      final coverage = _finalUntil;
      _processedDuration = coverage == null
          ? metadata ?? _lastWordEnd
          : min(coverage, metadata ?? coverage);
      completed.add((scope: _scope, words: _current, breaks: const []));
      _current = [];
    } catch (_) {
      _gap();
    } finally {
      _socket = null;
    }
  }

  void abort() {
    _aborted = _stopping = true;
    _retry?.cancel();
    _socket?.close();
    _socket = null;
    _buffer.clear();
  }
}

DateTime _recordedAt(String id) {
  final micros = _captureMicros(id);
  if (micros == null) {
    throw const SpeechFailure('This recording has an invalid capture ID.');
  }
  return DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);
}

const _softTurnSeconds = 45.0;
const _maxTurnSeconds = 90.0;
const _capLookbackSeconds = 5.0;
const speechTurnPause = Duration(milliseconds: 1200);
const _shortPause = 0.25;

bool _speechBoundary(SpeechWord previous, SpeechWord next) =>
    next.speaker != previous.speaker ||
    next.overlap != previous.overlap ||
    next.start < previous.start ||
    next.start - previous.end > speechTurnPause.inMilliseconds / 1000;

/// Returns the exclusive end of an archive turn. Only a long monologue needs
/// a length limit, since retrieval chunks the stored text separately.
int _storedTurnEnd(List<SpeechWord> words, int first, {double? nextBreak}) {
  final start = words[first].start;
  int? nearCap;
  var after = first + 1;
  while (after < words.length) {
    final next = words[after];
    final previous = words[after - 1];
    if ((nextBreak != null && next.start >= nextBreak) ||
        _speechBoundary(previous, next)) {
      break;
    }
    final elapsed = previous.end - start;
    final text = previous.text;
    if (elapsed >= _softTurnSeconds &&
        isSentenceEnd(text, 0, text.length, text.length)) {
      break;
    }
    if (elapsed >= _maxTurnSeconds - _capLookbackSeconds &&
        (next.start - previous.end >= _shortPause ||
            endsWithClauseBreak(text))) {
      nearCap = after;
    }
    if (next.end - start > _maxTurnSeconds) return nearCap ?? after;
    after++;
  }
  return after;
}

({String text, List<TranscriptWordTiming> timings}) _speechText(
  List<SpeechWord> words,
  int first,
  int after,
) {
  final text = StringBuffer();
  final timings = <TranscriptWordTiming>[];
  for (var i = first; i < after; i++) {
    if (i > first) text.write(' ');
    final word = words[i];
    final startChar = text.length;
    text.write(word.text);
    timings.add((
      startChar: startChar,
      endChar: text.length,
      startMs: (word.start * 1000).floor(),
      endMs: (word.end * 1000).ceil(),
    ));
  }
  return (text: text.toString(), timings: timings);
}

Iterable<_LiveSpeechSpan> _liveSpeechSpans(List<SpeechWord> words) sync* {
  var first = 0;
  while (first < words.length) {
    var after = first + 1;
    while (after < words.length &&
        !_speechBoundary(words[after - 1], words[after])) {
      after++;
    }
    final (:text, :timings) = _speechText(words, first, after);
    final pauses = {
      for (var i = first + 1; i < after; i++)
        if (words[i].start - words[i - 1].end >= _shortPause)
          timings[i - first - 1].endChar,
    };
    var start = 0, wordIndex = 0;
    while (start < text.length) {
      final end = liveSpeechTextCut(text, start, pauses: pauses);
      while (timings[wordIndex].endChar <= start) {
        wordIndex++;
      }
      final startMs = timings[wordIndex].startMs;
      var endMs = timings[wordIndex].endMs;
      while (wordIndex + 1 < timings.length &&
          timings[wordIndex + 1].startChar < end) {
        endMs = max(endMs, timings[++wordIndex].endMs);
      }
      yield (
        text: text.substring(start, end),
        speaker: words[first].speaker,
        overlap: words[first].overlap,
        startMs: startMs,
        endMs: endMs,
      );
      start = end;
      while (start < text.length &&
          isEmbeddingSplitSpace(text.codeUnitAt(start))) {
        start++;
      }
    }
    first = after;
  }
}

/// Finds a sentence, pause, or word boundary within the live turn byte limit.
/// Falls back to a Unicode scalar boundary for an oversized word.
int liveSpeechTextCut(String text, int start, {Set<int> pauses = const {}}) {
  var low = start;
  var high = min(text.length, start + maxLiveSpeechTurnBytes);
  while (low < high) {
    final mid = (low + high + 1) ~/ 2;
    final end = isScalarBoundary(text, mid) ? mid : mid - 1;
    if (liveSpeechTurnBytes(text.substring(start, end)) <=
        maxLiveSpeechTurnBytes) {
      low = mid;
    } else {
      high = mid - 1;
    }
  }
  final maxEnd = isScalarBoundary(text, low) ? low : low - 1;
  if (maxEnd == text.length) return maxEnd;
  int? pause, space;
  for (var i = maxEnd; i > start; i--) {
    final beforeSpace = isEmbeddingSplitSpace(text.codeUnitAt(i));
    if (isSentenceEnd(text, start, i, beforeSpace ? i : text.length)) {
      return i;
    }
    if (pauses.contains(i)) pause ??= i;
    if (beforeSpace && !isEmbeddingSplitSpace(text.codeUnitAt(i - 1))) {
      space ??= i;
    }
  }
  return pause ?? space ?? maxEnd;
}

/// Each stored turn keeps the language its provider reported for most of its
/// words, and the recording's [configuredLanguages].
List<SourceInput> _sourceRows(
  String id,
  SpeechTrack route,
  String mode,
  List<_ScopedWords> scopes, {
  List<String> configuredLanguages = const [],
  String? recordingId,
  String? sourceTag,
  int Function(String)? speakerNumber,
}) {
  final sources = <SourceInput>[];
  final recorded = _recordedAt(recordingId ?? id);
  final now = DateTime.now().toUtc();
  for (final scope in scopes) {
    final numbers = <String, int>{};
    final words = scope.words;
    var ordinal = 0, boundary = 0;
    int first = 0;
    while (first < words.length) {
      final word = words[first];
      while (boundary < scope.breaks.length &&
          scope.breaks[boundary] <= word.start) {
        boundary++;
      }
      final after = _storedTurnEnd(
        words,
        first,
        nextBreak: boundary < scope.breaks.length
            ? scope.breaks[boundary]
            : null,
      );
      final label = word.overlap
          ? 'Overlapping speakers'
          : word.speaker == null
          ? null
          : 'Speaker ${(speakerNumber ?? (raw) => numbers.putIfAbsent(raw, () => numbers.length + 1))(word.speaker!)}';
      final (:text, :timings) = _speechText(words, first, after);
      final start = timings.first.startMs;
      final end = timings.fold(start, (end, word) => max(end, word.endMs));
      if (end > start) {
        final channels = route.format.channels == 1 ? 'mono' : 'stereo-mix';
        final ordinalKey = '${scope.scope}-${ordinal++}';
        final source =
            'asr/$id/${route.track}/${route.epoch}/$mode/$channels/'
            '${sourceTag == null ? ordinalKey : '$sourceTag-$ordinalKey'}';
        sources.add(
          SourceInput(
            sourceId: source,
            eventId: 'ingest/$source',
            revision: 1,
            kind: SourceKind.transcript,
            finalized: true,
            meetingId: id,
            recordedAt: recorded,
            ingestedAt: now,
            startMs: start,
            endMs: end,
            content: text,
            wordTimings: timings,
            speakerLabel: label,
            attribution: label == null ? 'unknown' : 'provider_attributed',
            language: _reportedLanguage(words.sublist(first, after)),
            configuredLanguages: configuredLanguages,
          ),
        );
      }
      first = after;
    }
  }
  return sources;
}

/// The language more than half of [words] were reported in. On a tie, a
/// plurality or no report, null: the turn then falls back to the
/// recording's configured languages.
String? _reportedLanguage(List<SpeechWord> words) {
  final counts = <String, int>{};
  for (final word in words) {
    if (word.language case final language?) {
      counts[language] = (counts[language] ?? 0) + 1;
    }
  }
  for (final MapEntry(:key, :value) in counts.entries) {
    if (value * 2 > words.length) return key;
  }
  return null;
}

String _batchWavWindow(String meetingId, RecoveryEntry entry) =>
    '$meetingId/wav/${transcriptionDigest([entry.spec.identity])}';

String _batchWavFingerprint(RecoveryEntry entry) =>
    transcriptionDigest([entry.spec.toJson(), entry.sha256, entry.frames]);

Future<void> _copyWavForSpeech(
  File wav,
  RecoveryEntry entry,
  String root,
) async {
  final spec = entry.spec;
  final format = spec.format;
  final file = File(p.joinAll([root, ...p.posix.split(spec.relativePath)]));
  if (file.path != await file.resolveSymbolicLinks()) {
    throw const SpeechFailure(
      'A saved WAV points outside its expected location.',
    );
  }
  final identity = await TranscriptionFileIdentity.read(file);
  final frames = entry.frames!;
  final bytes = frames * format.bytesPerFrame;
  if (identity.digest != entry.sha256 || await file.length() != 44 + bytes) {
    throw const SpeechFailure(
      'A saved WAV changed. Inspect saved media before retrying.',
    );
  }
  final reader = await file.open();
  try {
    final writer = await wav.open(mode: FileMode.write);
    try {
      await writer.writeFrom(_header(format.sampleRate, frames));
      await reader.setPosition(44);
      var remaining = bytes;
      while (remaining > 0) {
        final chunk = await reader.read(min(remaining, 65536));
        if (chunk.isEmpty || chunk.length % format.bytesPerFrame != 0) {
          throw const SpeechFailure('A saved WAV ended unexpectedly.');
        }
        await writer.writeFrom(_mono(chunk, format));
        remaining -= chunk.length;
      }
    } finally {
      await writer.close();
    }
  } finally {
    await reader.close();
  }
  await identity.check();
}

Uint8List _mono(Uint8List pcm, PcmFormat format) {
  if (format.channels == 1) return pcm;
  final source = ByteData.sublistView(pcm);
  final mono = ByteData(pcm.length ~/ 2);
  for (var i = 0; i < pcm.length; i += 4) {
    mono.setInt16(
      i ~/ 2,
      (source.getInt16(i, Endian.little) +
              source.getInt16(i + 2, Endian.little)) ~/
          2,
      Endian.little,
    );
  }
  return mono.buffer.asUint8List();
}

Uint8List _header(int rate, int frames) {
  final bytes = Uint8List(44);
  final header = ByteData.sublistView(bytes);
  bytes.setAll(0, 'RIFF'.codeUnits);
  header.setUint32(4, 36 + frames * 2, Endian.little);
  bytes.setAll(8, 'WAVEfmt '.codeUnits);
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, rate, Endian.little);
  header.setUint32(28, rate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  bytes.setAll(36, 'data'.codeUnits);
  header.setUint32(40, frames * 2, Endian.little);
  return bytes;
}

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isLowerHexDigit(int code) =>
    (code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x66);

int? _captureMicros(String id) {
  const prefix = 'capture-';
  if (!id.startsWith(prefix)) return null;
  final separator = id.indexOf('-', prefix.length);
  if (separator <= prefix.length || separator == id.length - 1) return null;
  final micros = id.substring(prefix.length, separator);
  if (!micros.codeUnits.every(_isAsciiDigit) ||
      !id.codeUnits.skip(separator + 1).every(_isLowerHexDigit)) {
    return null;
  }
  return int.tryParse(micros);
}

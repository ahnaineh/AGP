import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_capture/agp_capture.dart' show captureClock;
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'desktop_openrouter.dart';
import 'desktop_notes.dart' show DesktopNotes, RecordingTranscription;
import 'desktop_saved_recordings.dart'
    show damagedTranscriptionWav, playableTranscriptionWav;
import 'desktop_provider_profiles.dart';
import 'desktop_retention_clock.dart';
import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart';
import 'desktop_speech_scratch.dart';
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
typedef SpeechRange = ({int first, int after});
typedef SpeechSource = ({
  String clock,
  String route,
  String time,
  String speaker,
});

const _batchRepairModePrefix = 'batch-repair-';

/// The name of a capture route, as the user sees it.
String speechRouteName(String track) => switch (track) {
  'microphone' => 'Microphone',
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
      mode.startsWith(_batchRepairModePrefix) &&
      mode.length > _batchRepairModePrefix.length;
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
  final bool Function()? canStartJob;
  final MemoryStore memory;
  final Directory mediaRoot;
  final Future<MediaCatalog?> Function() inspectMedia;
  final Future<void> Function(Future<void> Function()) save;
  final Future<void> Function(String captureId, String? sourceId, bool focus)
  onSaved;
  final _connections = <(String, String), _LiveTrack>{};
  final _captions = LiveCaptions();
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

  List<String> get liveText => [
    for (final track in _connections.values)
      if (track.latestFinal != null || track.interim != null)
        '${speechRouteName(track.route.track)}'
            '${track._scope > 1 ? ' · Connection ${track._scope}' : ''} · ${track.latestFinal ?? ''}'
            '${track.latestFinal != null && track.interim != null ? '\n' : ''}'
            '${track.interim ?? ''}',
  ];

  /// Whether this recording is transcribed live.
  bool get liveCaptioning =>
      _recording != null && _config?.mode == SpeechDispatch.live;

  /// The live transcript of the current recording.
  LiveCaptions get liveCaptions => _captions;

  void startCapture(String captureId) {
    _recording = captureId;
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
    Duration receivedAt,
  ) {
    final config = _config;
    if (config?.mode != SpeechDispatch.live) return;
    final captureId = _recording!;
    final route = (track: track, epoch: epoch, format: format);
    final connection = _connections.putIfAbsent((track, epoch), () {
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
      return _LiveTrack(
        route,
        config!,
        profiles.cloud,
        (gap) {
          if (gap) _captions.clearInterim(track: track, epoch: epoch);
          if (_connections[(track, epoch)]?.reconnecting != true && gap) {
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
            connection: scope,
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
      unawaited(track.finish());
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
        for (final track in tracks) {
          sources.addAll(
            _sourceRows(
              id,
              track.route,
              'live',
              track.completed,
              configuredLanguages: config.profile.language.languages,
            ),
          );
        }
        await _commit(
          id,
          'diarized-live-v1',
          transcriptionDigest([config.profile.toString(), id]),
          sources,
        );
        if (recordingNotes != null) {
          final catalog = await inspectMedia();
          final entries =
              catalog?.segments
                  .where((entry) => entry.spec.sessionId == id)
                  .toList() ??
              <RecoveryEntry>[];
          final verified = <String, String>{};
          _jobDamaged = entries.any(damagedTranscriptionWav);
          for (final entry in entries) {
            final spec = entry.spec;
            final covered = tracks.any(
              (track) =>
                  track.route.track == spec.trackId &&
                  track.route.epoch == spec.epochId &&
                  track._base <= spec.startFrame &&
                  track._after >= spec.startFrame + (entry.frames ?? 0),
            );
            if (covered && entry.isPlayable && entry.sha256 != null) {
              verified[spec.relativePath] = entry.sha256!;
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
          recordingNotes!.markTranscribedWavs(id, verified);
        }
        _report(
          sources.isEmpty
              ? 'Live transcription finished. No speech detected.'
              : 'Saved ${sources.length} live transcript passages.',
        );
      }),
    );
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
    final run = Future<void>.microtask(() async {
      try {
        onRecordingState?.call(id, RecordingTranscription.running);
        await work();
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
          if (_jobRepair ||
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
        _notify();
      }
    });
    _job = run;
    _notify();
    return run;
  }

  bool _jobDamaged = false;
  bool _jobRepair = false;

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
  }) => _startJob(id, () async {
    if (_config?.mode == SpeechDispatch.live) {
      throw const SpeechFailure(
        'Stop the live transcription before starting a batch.',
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
    var meetingId = id;
    if (await memory.audioKeptByMeetingReset(id) ||
        (!automatic && await memory.meetingDeletedByRetention(id))) {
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
    _jobDamaged = captured.any(damagedTranscriptionWav);
    final repairingDamage =
        _jobDamaged || (recordingNotes?.hasAudioDamage(id) ?? false);
    var repairLive = false;
    try {
      await memory.checkCaptureTranscription(meetingId, decoder);
    } on MemoryException catch (error) {
      if (error.code != 'idempotency_conflict') rethrow;
      if (!automatic) {
        try {
          repairLive = await memory.checkCaptureTranscription(
            meetingId,
            'diarized-live-v1',
          );
        } on MemoryException catch (mismatch) {
          if (mismatch.code != 'idempotency_conflict') rethrow;
        }
      }
      if (!repairLive) {
        throw const SpeechFailure(
          'A transcript already exists for this recording under a different provider or mode.',
        );
      }
      await memory.checkCaptureTranscription(
        meetingId,
        decoder,
        repairLive: true,
      );
    }
    final rebuilding = _jobRepair;
    final repair = repairingDamage || repairLive || rebuilding;
    _jobRepair = repair;
    final coverage = repair
        ? await memory.captureCoverage(meetingId, id)
        : const <({String track, int startMs, int endMs})>{};
    final proofs = repair && !repairLive && !rebuilding && coverage.isNotEmpty
        ? recordingNotes?.transcribedWavs(id) ?? const <String, String>{}
        : const <String, String>{};
    final playable = captured.where(playableTranscriptionWav).toList();
    final entries = [
      for (final entry in playable)
        if (proofs[entry.spec.relativePath] != entry.sha256) entry,
    ];
    if (entries.isEmpty) {
      if (!_jobDamaged && playable.isNotEmpty) {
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
    final missing = captured.length != playable.length;
    final gaps =
        entries.any((entry) => entry.spec.gaps.isNotEmpty) ||
        catalog!.tracks.any(
          (track) => track.sessionId == id && track.gap != null,
        );
    _jobHasGaps = missing || gaps;
    entries.sort((a, b) => a.spec.identity.compareTo(b.spec.identity));
    final fingerprint = transcriptionDigest([
      for (final entry in entries)
        [entry.spec.toJson(), entry.sha256, entry.frames],
      if (coverage.isNotEmpty)
        (coverage
            .map((range) => [range.track, range.startMs, range.endMs])
            .toList()
          ..sort((a, b) => a.toString().compareTo(b.toString()))),
    ]);
    final window = repair
        ? '$meetingId/diarized-repair/$fingerprint'
        : '$meetingId/diarized';
    final prior = await memory.readCaptureWindow(window, fingerprint);
    if (prior != null) {
      // The receipt's exact fingerprint binds the independently revalidated WAVs
      // to a successful batch through the same decoder and bounds.
      recordingNotes?.markTranscribedWavs(id, {
        for (final entry in entries) entry.spec.relativePath: entry.sha256!,
      });
      await onSaved(meetingId, null, !automatic);
      _report('This recording already has a saved transcript.');
      return;
    }
    final groups = <(String, String), List<RecoveryEntry>>{};
    for (final entry in entries) {
      final spec = entry.spec;
      groups.putIfAbsent((spec.trackId, spec.epochId), () => []).add(entry);
    }

    final root = await mediaRoot.resolveSymbolicLinks();
    final scratch = await createSpeechScratch(
      profiles.workspace,
      SpeechScratchKind.batch,
    );
    final sources = <SourceInput>[];
    try {
      var index = 0;
      for (final group in groups.values) {
        _checkJob();
        group.sort((a, b) => a.spec.startFrame.compareTo(b.spec.startFrame));
        final spec = group.first.spec;
        final route = (
          track: spec.trackId,
          epoch: spec.epochId,
          format: spec.format,
        );
        _report(
          'Transcribing track ${++index} of ${groups.length} with ${profile.provider.label}…',
        );
        final wav = File(p.join(scratch.path, 'track.wav'));
        final rate = route.format.sampleRate;
        final covered = [
          for (final range in coverage)
            if (range.track == route.track)
              (
                first: range.startMs * rate ~/ 1000,
                after: (range.endMs * rate + 999) ~/ 1000,
              ),
        ]..sort((a, b) => a.first.compareTo(b.first));
        final audio = await _joinTrack(wav, group, root, covered);
        if (audio.ranges.isEmpty) {
          await wav.delete();
          continue;
        }
        var packedFrames = 0;
        final captureBreaks = <double>[];
        for (
          var rangeIndex = 0;
          rangeIndex + 1 < audio.ranges.length;
          rangeIndex++
        ) {
          final range = audio.ranges[rangeIndex];
          packedFrames += range.after - range.first;
          captureBreaks.add(packedFrames / route.format.sampleRate);
        }
        _checkJob();
        if (routed && !identical(approvedRouter, profiles.routerSession)) {
          throw const SpeechFailure(
            'The OpenRouter route changed. Review it before trying again.',
          );
        }
        final words = routed
            ? await transcribeOpenRouter(
                approvedRouter!,
                wav,
                client: routerClient,
                beforeDispatch: () {
                  _checkJob();
                  if (!identical(approvedRouter, profiles.routerSession)) {
                    throw const SpeechFailure(
                      'The OpenRouter route changed. Review it before trying again.',
                    );
                  }
                },
              )
            : profile.provider.cloud
            ? await profiles.cloud.batch(profile, credential!, wav)
            : await localSpeech(
                profiles.workspace,
                profile,
                wav: wav,
                captureBreaks: captureBreaks,
              );
        final mapped = _mapWords(words, audio.ranges, route.format.sampleRate);
        sources.addAll(
          _sourceRows(
            meetingId,
            route,
            repair ? '$_batchRepairModePrefix$fingerprint' : 'batch',
            [
              (
                scope: 1,
                words: mapped,
                breaks: [
                  for (final range in audio.ranges.skip(1))
                    range.first / route.format.sampleRate,
                ],
              ),
            ],
            configuredLanguages: routed ? const [] : profile.language.languages,
            recordingId: id,
          ),
        );
        await wav.delete();
      }
      await _commit(
        meetingId,
        decoder,
        fingerprint,
        sources,
        focus: !automatic,
        recordingId: id,
        window: window,
        repairLive: repairLive,
      );
      recordingNotes?.markTranscribedWavs(id, {
        for (final entry in entries) entry.spec.relativePath: entry.sha256!,
      });
      _report(
        sources.isEmpty
            ? 'Transcription finished. No speech detected.'
            : 'Saved ${sources.length} transcript passages.${missing ? ' Some WAVs were unavailable.' : ''}',
      );
    } catch (error) {
      _report(_error(error));
      rethrow;
    } finally {
      await releaseSpeechScratch(scratch, SpeechScratchKind.batch);
    }
  }, manualRetry: !automatic);

  Future<void> _commit(
    String id,
    String decoder,
    String fingerprint,
    List<SourceInput> sources, {
    bool focus = false,
    String? recordingId,
    String? window,
    bool repairLive = false,
  }) async {
    _checkJob();
    final started = _recordedAt(recordingId ?? id);
    sources.sort((a, b) => a.startMs!.compareTo(b.startMs!));
    String? first;
    await save(() async {
      _checkJob();
      final receipt = await memory.commitCaptureWindow(
        meeting: Meeting(
          id: id,
          title: 'Recording • ${started.toIso8601String()}',
          startedAt: started,
          timezone: 'UTC',
          recordingId: recordingId == id ? null : recordingId,
        ),
        decoder: decoder,
        windowId: window ?? '$id/diarized',
        fingerprint: fingerprint,
        segments: sources,
        repairLive: repairLive,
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
  _LiveTrack(this.route, this.config, this.cloud, this.changed, this.spoken);
  final SpeechTrack route;
  final SpeechRun config;
  final SpeechCloud cloud;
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
  final _speakerNames = <String, int>{};
  SpeechSocket? _socket;
  Future<void>? _opening, _closing;
  Timer? _retry;
  int _scope = 0, _base = 0, _after = 0, _bufferBytes = 0, _retrySeconds = 2;
  bool gap = false, _stopping = false, _aborted = false;

  /// Whether the connection is lost now. [gap] stays set for the archive.
  bool get reconnecting => _down && !_stopping;
  bool _down = false;
  String? interim, latestFinal;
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
    try {
      final socket = await cloud.connect(
        config.profile,
        config.key!,
        route.format.sampleRate,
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
            for (final word in words) {
              if (word.speaker case final speaker?) {
                _speakerNames.putIfAbsent(
                  speaker,
                  () => _speakerNames.length + 1,
                );
              }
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
            interim = null;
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
              latestFinal =
                  'Final · ${[for (final span in spans) '${_speakerLabel(span.speaker)} — ${span.text}'].join('\n')}';
            }
          } else {
            interim = words.isEmpty ? null : 'Interim · ${_preview(words)}';
            _interimWords = clocked;
          }
          // Interim words may name a speaker before any final does. Number
          // them provisionally, in the order a final would.
          final speakers = {..._speakerNames};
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

  String _preview(List<SpeechWord> words) {
    final preview = <String>[];
    String? last;
    for (final word in words.take(36)) {
      final speaker = _speakerLabel(word.speaker);
      if (speaker != last) preview.add('$speaker —');
      last = speaker;
      preview.add(word.text);
    }
    return preview.join(' ');
  }

  String _speakerLabel(String? speaker) {
    final number = _speakerNames[speaker];
    return number == null ? 'Unknown speaker' : 'Speaker $number';
  }

  void _gap() {
    if (_aborted) return;
    gap = _down = true;
    interim = null;
    latestFinal = null;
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
const _turnPause = 1.2;
const _shortPause = 0.25;

bool _speechBoundary(SpeechWord previous, SpeechWord next) =>
    next.speaker != previous.speaker ||
    next.overlap != previous.overlap ||
    next.start < previous.start ||
    next.start - previous.end > _turnPause;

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
      final end = _liveTextCut(text, start, pauses);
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

int _liveTextCut(String text, int start, Set<int> pauses) {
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
          : 'Speaker ${numbers.putIfAbsent(word.speaker!, () => numbers.length + 1)}';
      final (:text, :timings) = _speechText(words, first, after);
      final start = timings.first.startMs;
      final end = timings.fold(start, (end, word) => max(end, word.endMs));
      if (end > start) {
        final channels = route.format.channels == 1 ? 'mono' : 'stereo-mix';
        final source =
            'asr/$id/${route.track}/${route.epoch}/$mode/$channels/${scope.scope}-${ordinal++}';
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

Future<({List<SpeechRange> ranges})> _joinTrack(
  File wav,
  List<RecoveryEntry> entries,
  String root,
  List<SpeechRange> covered,
) async {
  final format = entries.first.spec.format;
  final ranges = <SpeechRange>[];
  var frames = 0;
  final writer = await wav.open(mode: FileMode.write);
  try {
    await writer.writeFrom(Uint8List(44));
    int? previousEnd;
    for (final entry in entries) {
      final spec = entry.spec;
      final end = spec.startFrame + entry.frames!;
      if (spec.format.sampleRate != format.sampleRate ||
          spec.format.channels != format.channels ||
          (previousEnd != null && spec.startFrame < previousEnd)) {
        throw const SpeechFailure(
          'The saved track has inconsistent audio format or frame bounds.',
        );
      }
      previousEnd = end;
      final file = File(p.joinAll([root, ...p.posix.split(spec.relativePath)]));
      if (file.path != await file.resolveSymbolicLinks()) {
        throw const SpeechFailure(
          'A saved WAV points outside its expected location.',
        );
      }
      final identity = await TranscriptionFileIdentity.read(file);
      final expectedLength = 44 + entry.frames! * format.bytesPerFrame;
      if (identity.digest != entry.sha256 ||
          await file.length() != expectedLength) {
        throw const SpeechFailure(
          'A saved WAV changed. Inspect saved media before retrying.',
        );
      }
      final captureBreaks = {
        for (final gap in spec.gaps)
          if (gap.beforeFrame >= spec.startFrame && gap.beforeFrame < end)
            gap.beforeFrame,
        end,
      }.toList()..sort();
      final reader = await file.open();
      try {
        var first = spec.startFrame;
        for (final after in captureBreaks) {
          for (final gap in _uncovered(first, after, covered)) {
            frames += gap.after - gap.first;
            if (frames * 2 > 1024 * 1024 * 1024 - 44) {
              throw const SpeechFailure(
                'The saved track exceeds the 1 GiB processing limit.',
              );
            }
            await reader.setPosition(
              44 + (gap.first - spec.startFrame) * format.bytesPerFrame,
            );
            var remaining = (gap.after - gap.first) * format.bytesPerFrame;
            while (remaining > 0) {
              final chunk = await reader.read(min(remaining, 65536));
              if (chunk.isEmpty || chunk.length % format.bytesPerFrame != 0) {
                throw const SpeechFailure('A saved WAV ended unexpectedly.');
              }
              await writer.writeFrom(_mono(chunk, format));
              remaining -= chunk.length;
            }
            if (ranges.isNotEmpty &&
                ranges.last.after == gap.first &&
                !captureBreaks.contains(gap.first)) {
              ranges.add((first: ranges.removeLast().first, after: gap.after));
            } else {
              ranges.add(gap);
            }
          }
          first = after;
        }
      } finally {
        await reader.close();
      }
      await identity.check();
    }
    await writer.setPosition(0);
    await writer.writeFrom(_header(format.sampleRate, frames));
  } finally {
    await writer.close();
  }
  return (ranges: ranges);
}

Iterable<SpeechRange> _uncovered(
  int first,
  int after,
  List<SpeechRange> covered,
) sync* {
  for (final range in covered) {
    if (range.after <= first) continue;
    if (range.first >= after) break;
    if (range.first > first) yield (first: first, after: range.first);
    first = range.after;
    if (first >= after) return;
  }
  if (first < after) yield (first: first, after: after);
}

List<SpeechWord> _mapWords(
  List<SpeechWord> words,
  List<SpeechRange> ranges,
  int rate,
) {
  final mapped = <SpeechWord>[];
  final sorted = [...words]..sort((a, b) => a.start.compareTo(b.start));
  final total = ranges.fold(0, (sum, range) => sum + range.after - range.first);
  var cursor = 0, packedStart = 0;
  for (final word in sorted) {
    final start = (word.start * rate).round(), end = (word.end * rate).round();
    if (end > total + rate ~/ 10 || start > total) {
      throw const SpeechFailure(
        'The engine returned a timestamp outside the saved track.',
      );
    }
    while (cursor < ranges.length) {
      final range = ranges[cursor];
      final packedEnd = packedStart + range.after - range.first;
      if (start >= packedEnd) {
        packedStart = packedEnd;
        cursor++;
        continue;
      }
      // Preserve real offsets on either side of a discontinuity. A word
      // spanning the splice has uncertain attribution and is clipped.
      final offset = range.first - packedStart;
      mapped.add((
        start: (start + offset) / rate,
        end: (min(end, packedEnd) + offset) / rate,
        text: word.text,
        speaker: end > packedEnd ? null : word.speaker,
        overlap: word.overlap,
        language: word.language,
      ));
      break;
    }
  }
  return mapped;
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

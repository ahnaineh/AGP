import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'desktop_openrouter.dart';
import 'desktop_notes.dart' show RecordingTranscription;
import 'desktop_provider_profiles.dart';
import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart';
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

typedef SpeechRun = ({SpeechProfile profile, String? key, SpeechDispatch mode});
typedef SpeechTrack = ({String track, String epoch, PcmFormat format});
typedef SpeechRange = ({int first, int after});
typedef SpeechSource = ({String route, String time, String speaker});

/// Exposes the route clock and anonymous attribution from an archived source.
SpeechSource? speechSource(SourceInput input) {
  final parts = input.sourceId.split('/');
  if (input.startMs == null ||
      input.endMs == null ||
      parts.length != 7 ||
      parts.first != 'asr' ||
      !const ['batch', 'live'].contains(parts[4])) {
    return null;
  }
  return (
    route:
        '${parts[2] == 'playbackStream'
            ? 'App playback'
            : parts[2] == 'microphone'
            ? 'Microphone'
            : parts[2]}'
        ' · ${parts[3] == 'initial' ? 'Start' : 'Resume ${int.tryParse(parts[3].split('-').last) ?? parts[3]}'}'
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
  }) {
    profiles.addListener(_profilesChanged);
  }

  final void Function(List<FinalizedSpeechTurn>)? onFinalizedTurns;
  final DesktopSpeechProfiles profiles;
  final http.Client? routerClient;
  final MemoryStore memory;
  final Directory mediaRoot;
  final Future<MediaCatalog?> Function() inspectMedia;
  final Future<void> Function(Future<void> Function()) save;
  final Future<void> Function(String captureId, String? sourceId, bool focus)
  onSaved;
  final _connections = <(String, String), _LiveTrack>{};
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
        '${track.route.track == 'playbackStream' ? 'App playback' : track.route.track}'
            '${track._scope > 1 ? ' · Connection ${track._scope}' : ''} · ${track.latestFinal ?? ''}'
            '${track.latestFinal != null && track.interim != null ? '\n' : ''}'
            '${track.interim ?? ''}',
  ];

  void startCapture(String captureId) {
    _recording = captureId;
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
  ) {
    final config = _config;
    if (config?.mode != SpeechDispatch.live) return;
    final captureId = _recording!;
    final route = (track: track, epoch: epoch, format: format);
    final connection = _connections.putIfAbsent(
      (track, epoch),
      () => _LiveTrack(
        route,
        config!,
        profiles.cloud,
        (gap) {
          if (gap) {
            _report(
              'Live gap detected. Reconnecting while recording locally. Use saved audio after stop.',
            );
          } else if (!_connections.values.any((track) => track.gap)) {
            _report('Live transcription · provider results may be revised.');
          } else {
            _notify();
          }
        },
        onFinalizedTurns == null
            ? null
            : (words, scope, speakers) {
                if (_disposed ||
                    (_recording != null && _recording != captureId)) {
                  return;
                }
                final turns = <FinalizedSpeechTurn>[];
                var first = 0;
                while (first < words.length) {
                  final word = words[first];
                  final speaker = speakers[word.speaker];
                  final after = _turnAfter(words, first);
                  if (speaker != null && !word.overlap) {
                    final span = words.getRange(first, after);
                    turns.add((
                      meetingId: captureId,
                      track: track,
                      epoch: epoch,
                      connection: scope,
                      speaker: 'Speaker $speaker',
                      startMs: (word.start * 1000).floor(),
                      endMs:
                          (span.fold(
                                    word.end,
                                    (end, token) => max(end, token.end),
                                  ) *
                                  1000)
                              .ceil(),
                      text: span.map((token) => token.text).join(' '),
                    ));
                  }
                  first = after;
                }
                onFinalizedTurns!(turns);
              },
      ),
    );
    connection.add(startFrame, pcm);
  }

  void pauseEpoch(String epoch) {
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
    _report(null);
  }

  void endCapture(String id, bool captureInterrupted) {
    if (_recording != id) return;
    final config = _config;
    final tracks = _connections.values.toList();
    _connections.clear();
    _config = null;
    _recording = null;
    if (config == null) return;
    if (config.mode == SpeechDispatch.automatic) {
      if (captureInterrupted) {
        onRecordingState?.call(id, RecordingTranscription.retry);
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
          sources.addAll(_sourceRows(id, track.route, 'live', track.completed));
        }
        await _commit(
          id,
          'diarized-live-v1',
          transcriptionDigest([config.profile.toString(), id]),
          sources,
        );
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

  Future<void> _startJob(String id, Future<void> Function() work) {
    if (busy) throw const SpeechFailure('A transcription is already running.');
    _jobRecording = id;
    _jobCancelled = false;
    _jobNeedsRetry = false;
    final run = Future<void>.microtask(() async {
      try {
        onRecordingState?.call(id, RecordingTranscription.running);
        await work();
        onRecordingState?.call(
          id,
          _jobNeedsRetry
              ? RecordingTranscription.retry
              : RecordingTranscription.complete,
        );
      } catch (_) {
        onRecordingState?.call(id, RecordingTranscription.retry);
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
    final decoder = 'diarized-batch-v1/${profile.provider.name}';
    _report(
      automatic ? 'Automatic transcription started.' : 'Preparing saved audio…',
    );
    try {
      await memory.checkCaptureTranscription(id, decoder);
    } on MemoryException catch (error) {
      if (error.code != 'idempotency_conflict') rethrow;
      throw const SpeechFailure(
        'A transcript already exists for this recording under a different provider or mode.',
      );
    }
    final catalog = await inspectMedia();
    final entries = [
      for (final entry in catalog?.segments ?? <RecoveryEntry>[])
        if (entry.spec.sessionId == id &&
            entry.isPlayable &&
            (entry.frames ?? 0) > 0 &&
            entry.sha256 != null)
          entry,
    ];
    if (entries.isEmpty) {
      throw const SpeechFailure(
        'No finalized audio is available for this recording.',
      );
    }
    entries.sort((a, b) => a.spec.identity.compareTo(b.spec.identity));
    final fingerprint = transcriptionDigest([
      for (final entry in entries)
        [entry.spec.toJson(), entry.sha256, entry.frames],
    ]);
    final prior = await memory.readCaptureWindow('$id/diarized', fingerprint);
    if (prior != null) {
      await onSaved(id, null, !automatic);
      _report('This recording already has a saved transcript.');
      return;
    }
    final groups = <(String, String), List<RecoveryEntry>>{};
    for (final entry in entries) {
      final spec = entry.spec;
      groups.putIfAbsent((spec.trackId, spec.epochId), () => []).add(entry);
    }

    final root = await mediaRoot.resolveSymbolicLinks();
    final scratch = await profiles.workspace.createTemp('speech-batch-');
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
        final audio = await _joinTrack(wav, group, root);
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
          _sourceRows(id, route, 'batch', [
            (
              scope: 1,
              words: mapped,
              breaks: [
                for (final range in audio.ranges.skip(1))
                  range.first / route.format.sampleRate,
              ],
            ),
          ]),
        );
        await wav.delete();
      }
      await _commit(id, decoder, fingerprint, sources, focus: !automatic);
      final missing = (catalog?.segments ?? []).any(
        (e) => e.spec.sessionId == id && !entries.contains(e),
      );
      _report(
        sources.isEmpty
            ? 'Transcription finished. No speech detected.'
            : 'Saved ${sources.length} transcript passages.${missing ? ' Some WAVs were unavailable.' : ''}',
      );
    } catch (error) {
      _report(_error(error));
      rethrow;
    } finally {
      await scratch.delete(recursive: true);
    }
  });

  Future<void> _commit(
    String id,
    String decoder,
    String fingerprint,
    List<SourceInput> sources, {
    bool focus = false,
  }) async {
    _checkJob();
    final started = _recordedAt(id);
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
        ),
        decoder: decoder,
        windowId: '$id/diarized',
        fingerprint: fingerprint,
        segments: sources,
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
  _LiveTrack(this.route, this.config, this.cloud, this.changed, this.finalized);
  final SpeechTrack route;
  final SpeechRun config;
  final SpeechCloud cloud;
  final void Function(bool gap) changed;
  final void Function(List<SpeechWord>, int, Map<String, int>)? finalized;
  final completed = <_ScopedWords>[];
  final _buffer = <(int, Uint8List)>[];
  List<SpeechWord> _current = [];
  final _speakerNames = <String, int>{};
  SpeechSocket? _socket;
  Future<void>? _opening, _closing;
  Timer? _retry;
  int _scope = 0, _base = 0, _after = 0, _bufferBytes = 0, _retrySeconds = 2;
  bool gap = false, _stopping = false, _aborted = false;
  String? interim, latestFinal;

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
        (words, finalResult) {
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
          final display = words.isEmpty
              ? null
              : '${finalResult ? 'Final' : 'Interim'} · ${_preview(words)}';
          if (finalResult) {
            if (words.isNotEmpty) latestFinal = display;
            interim = null;
            if (_current.length + words.length > 250000) {
              throw const SpeechFailure(
                'Live transcript exceeded the in-memory limit.',
              );
            }
            final offset = _base / rate;
            final finalizedWords = <SpeechWord>[
              for (final word in words)
                (
                  start: offset + min(word.start, length),
                  end: offset + min(word.end, length),
                  text: word.text,
                  speaker: word.speaker,
                  overlap: word.overlap,
                ),
            ];
            _current.addAll(finalizedWords);
            finalized?.call(finalizedWords, scope, _speakerNames);
          } else {
            interim = display;
          }
          changed(false);
        },
      );
      if (_aborted) {
        socket.close();
        return;
      }
      _socket = socket;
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
      final number = _speakerNames[word.speaker];
      final speaker = number == null ? 'Unknown speaker' : 'Speaker $number';
      if (speaker != last) preview.add('$speaker —');
      last = speaker;
      preview.add(word.text);
    }
    return preview.join(' ');
  }

  void _gap() {
    if (_aborted) return;
    gap = true;
    interim = null;
    latestFinal = null;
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

/// Hard limits on one transcript passage.
const _maxTurnWords = 64;
const _maxTurnSeconds = 24.0;

/// A passage longer than this ends at the next sentence end or pause.
const _softTurnSeconds = 12.0;

/// A pause this long ends a passage after a sentence end.
const _turnPause = 1.2;

/// A pause this long ends a passage anywhere.
const _longTurnPause = 3.0;

const _sentenceEnds = {'.', '?', '!', '\u061F', '\u2026', '\u3002'};
const _closers = {'"', "'", ')', ']', '}', '\u201D', '\u2019', '\u00BB'};

bool _endsSentence(String text) {
  var end = text.length;
  while (end > 0 && _closers.contains(text[end - 1])) {
    end--;
  }
  return end > 0 && _sentenceEnds.contains(text[end - 1]);
}

/// Returns the index after the last word of the passage that starts at
/// [first].
///
/// A passage never spans a capture break, a change of speaker or overlap, or
/// out-of-order words. Otherwise it prefers to end at a sentence end, so a
/// number or a negation is not split from the rest of its sentence. Past
/// [_softTurnSeconds] it ends at the next sentence end or pause. At the hard
/// limits it ends after its last sentence end, or where the limit falls when
/// there is none.
@visibleForTesting
int speechTurnEnd(List<SpeechWord> words, int first, {double? nextBreak}) {
  final word = words[first];
  int? sentence = _endsSentence(word.text) ? first + 1 : null;
  var after = first + 1;
  while (after < words.length) {
    final next = words[after];
    final previous = words[after - 1];
    if ((nextBreak != null && next.start >= nextBreak) ||
        next.speaker != word.speaker ||
        next.overlap != word.overlap ||
        next.start < previous.start) {
      break;
    }
    final pause = next.start - previous.end;
    final ended = _endsSentence(previous.text);
    final long = next.end - word.start > _softTurnSeconds;
    if (pause > _longTurnPause ||
        (pause > _turnPause && (ended || long)) ||
        (ended && long)) {
      break;
    }
    if (after - first >= _maxTurnWords ||
        next.end - word.start > _maxTurnSeconds) {
      return sentence ?? after;
    }
    after++;
    if (_endsSentence(next.text)) sentence = after;
  }
  return after;
}

int _turnAfter(List<SpeechWord> words, int first, {double? nextBreak}) =>
    speechTurnEnd(words, first, nextBreak: nextBreak);

List<SourceInput> _sourceRows(
  String id,
  SpeechTrack route,
  String mode,
  List<_ScopedWords> scopes,
) {
  final sources = <SourceInput>[];
  final recorded = _recordedAt(id);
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
      final after = _turnAfter(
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
      final start = (word.start * 1000).floor();
      final end =
          (words
                      .getRange(first, after)
                      .fold(word.end, (end, word) => max(end, word.end)) *
                  1000)
              .ceil();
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
            content: words
                .getRange(first, after)
                .map((word) => word.text)
                .join(' '),
            speakerLabel: label,
            attribution: label == null ? 'unknown' : 'provider_attributed',
          ),
        );
      }
      first = after;
    }
  }
  return sources;
}

Future<({List<SpeechRange> ranges})> _joinTrack(
  File wav,
  List<RecoveryEntry> entries,
  String root,
) async {
  final format = entries.first.spec.format;
  final ranges = <SpeechRange>[];
  var frames = 0;
  final writer = await wav.open(mode: FileMode.write);
  try {
    await writer.writeFrom(Uint8List(44));
    for (final entry in entries) {
      final spec = entry.spec;
      if (spec.format.sampleRate != format.sampleRate ||
          spec.format.channels != format.channels ||
          (ranges.isNotEmpty && spec.startFrame < ranges.last.after)) {
        throw const SpeechFailure(
          'The saved track has inconsistent audio format or frame bounds.',
        );
      }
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
      frames += entry.frames!;
      if (frames * 2 > 1024 * 1024 * 1024 - 44) {
        throw const SpeechFailure(
          'The saved track exceeds the 1 GiB processing limit.',
        );
      }
      final reader = await file.open();
      try {
        await reader.setPosition(44);
        var remaining = expectedLength - 44;
        while (remaining > 0) {
          final chunk = await reader.read(min(remaining, 65536));
          if (chunk.isEmpty || chunk.length % format.bytesPerFrame != 0) {
            throw const SpeechFailure('A saved WAV ended unexpectedly.');
          }
          await writer.writeFrom(_mono(chunk, format));
          remaining -= chunk.length;
        }
      } finally {
        await reader.close();
      }
      await identity.check();
      final bounds = {
        ...spec.gaps
            .map((gap) => gap.beforeFrame)
            .where(
              (frame) =>
                  frame >= spec.startFrame &&
                  frame < spec.startFrame + entry.frames!,
            ),
        spec.startFrame + entry.frames!,
      }.toList()..sort();
      var first = spec.startFrame;
      for (final after in bounds) {
        if (after == first) continue;
        if (first == spec.startFrame &&
            ranges.isNotEmpty &&
            ranges.last.after == first &&
            !spec.gaps.any((gap) => gap.beforeFrame == first)) {
          first = ranges.removeLast().first;
        }
        ranges.add((first: first, after: after));
        first = after;
      }
    }
    await writer.setPosition(0);
    await writer.writeFrom(_header(format.sampleRate, frames));
  } finally {
    await writer.close();
  }
  return (ranges: ranges);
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

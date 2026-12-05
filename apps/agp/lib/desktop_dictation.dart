import 'dart:io';

import 'package:agp_agent/agp_agent.dart' show LiveProvider;
import 'package:flutter/foundation.dart';

import 'desktop_capture_host.dart';
import 'desktop_controller.dart';
import 'desktop_openrouter.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart';
import 'desktop_speech_scratch.dart';

typedef DictationTranscriber = Future<String?> Function({
  required Future<bool> finish,
  required bool Function() cancelled,
  required VoidCallback onRecording,
  required VoidCallback onTranscribing,
  required ValueChanged<double> onLevel,
});

/// Resolves the composer route independently of saved-meeting transcription.
Future<String?> transcribeDictation(
  DesktopController controller,
  DesktopCaptureHost capture,
  DesktopSpeechProfiles profiles, {
  required Future<bool> finish,
  required bool Function() cancelled,
  required VoidCallback onRecording,
  required VoidCallback onTranscribing,
  required ValueChanged<double> onLevel,
}) async {
  const role = ProviderRole.dictation;
  final route = controller.providerRoute(role);
  final session = controller.providerForRole(role);
  if (route != null && session == null) {
    throw const SpeechFailure(
      'Connect your dictation provider in Settings before recording.',
    );
  }
  if (route == null && !profiles.ready(SpeechProvider.local)) {
    throw const SpeechFailure(
      'Choose a composer dictation model in Settings → Speech & transcription.',
    );
  }
  final local = profiles.profile(SpeechProvider.local);
  final provider = switch (session?.provider) {
    null => SpeechProvider.local,
    LiveProvider.deepgram => SpeechProvider.deepgram,
    LiveProvider.speechmatics => SpeechProvider.speechmatics,
    LiveProvider.openrouter => SpeechProvider.openrouter,
    _ => throw const SpeechFailure('Choose a speech model for dictation.'),
  };
  final model = session?.modelId ?? local.model;
  final profile = (
    provider: provider,
    model: model,
    language: defaultSpeechOption(speechOptions(provider, model)),
    python: local.python,
    whisper: local.whisper,
    diarizer: local.diarizer,
  );
  void checkRoute() {
    if (cancelled() ||
        route != controller.providerRoute(role) ||
        !identical(session, controller.providerForRole(role)) ||
        (route == null &&
            (!profiles.ready(SpeechProvider.local) ||
                local != profiles.profile(SpeechProvider.local)))) {
      throw const SpeechFailure(
        'Dictation was cancelled or its transcription route changed.',
      );
    }
  }

  const kind = SpeechScratchKind.dictation;
  final Directory scratch = await createSpeechScratch(
    controller.directory,
    kind,
  );
  try {
    final clip = await capture.recordDictation(
      scratch,
      finish: finish,
      cancelled: cancelled,
      onRecording: onRecording,
      onLevel: onLevel,
    );
    if (clip == null || cancelled()) return null;
    onTranscribing();
    checkRoute();
    final vocabulary = profiles.vocabulary.terms;
    final words = switch (provider) {
      SpeechProvider.local => await localSpeech(
        profiles.workspace,
        profile,
        wav: clip.wav,
        vocabulary: vocabulary,
      ),
      SpeechProvider.openrouter => await transcribeOpenRouter(
        session!,
        clip.wav,
        beginUsage: controller.usage.begin,
        audioSeconds: clip.frames / clip.sampleRate,
        beforeDispatch: checkRoute,
        vocabulary: vocabulary,
      ),
      SpeechProvider.deepgram ||
      SpeechProvider.speechmatics => await profiles.cloud.batch(
        profile,
        session!.credential.withSpeechKey((key) => key),
        clip.wav,
        beginUsage: controller.usage.begin,
        sampleRate: clip.sampleRate,
        beforeDispatch: checkRoute,
        vocabulary: vocabulary,
      ),
    };
    checkRoute();
    return words.map((word) => word.text).join(' ').trim();
  } finally {
    await releaseSpeechScratch(scratch, kind);
  }
}

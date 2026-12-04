import 'package:flutter/material.dart';

import 'desktop_notes.dart';
import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart';
import 'desktop_speech_run.dart';
import 'desktop_saved_recordings.dart';
import 'ui/theme/agp_theme_tokens.dart';
import 'ui/duo/duo_loader.dart';

class SpeechSettingsPanel extends StatefulWidget {
  const SpeechSettingsPanel(this.profiles, {super.key});
  final DesktopSpeechProfiles profiles;

  @override
  State<SpeechSettingsPanel> createState() => _SpeechSettingsPanelState();
}

class _SpeechSettingsPanelState extends State<SpeechSettingsPanel> {
  DesktopSpeechProfiles get profiles => widget.profiles;
  late final _python = TextEditingController(text: local.python);
  late final _whisper = TextEditingController(text: local.whisper);
  late final _diarizer = TextEditingController(text: local.diarizer);
  SpeechProfile get local => profiles.profile(SpeechProvider.local);
  SpeechOption? _localLanguage;
  (SpeechProvider?, SpeechOption)? _shownFor;
  String? _error;
  bool _working = false;

  @override
  void dispose() {
    _python.dispose();
    _whisper.dispose();
    _diarizer.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      _error = error is SpeechFailure
          ? error.message
          : 'Could not update transcription preferences.';
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _setDispatch(SpeechDispatch mode) async {
    final provider = profiles.batchProvider;
    if (provider == null) return;
    final profile = profiles.profile(provider);
    final key = profiles.keyFor(profile);
    if (mode != SpeechDispatch.manual && provider.cloud) {
      final use = mode == SpeechDispatch.live
          ? 'Stream new recordings to'
          : 'Send new recordings after they finish to';
      final allowed = await showDialog<bool>(
        context: context,
        builder: (context) {
          final tokens = AgpThemeTokens.of(context);
          return AlertDialog(
            title: Text('$use ${provider.label}?'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Text(
                'This applies to every new recording, including recordings started '
                'automatically. Duo remembers this after restart for this provider, '
                'model, language and key. Switch back to "start manually" here at any time.',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: tokens.textSecondary),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Allow'),
              ),
            ],
          );
        },
      );
      if (allowed != true || !mounted) return;
      if (key != null) await profiles.cloud.validate(profile, key);
      if (profiles.batchProvider != provider ||
          profiles.profile(provider) != profile ||
          profiles.keyFor(profile) != key) {
        throw const SpeechFailure(
          'The transcription route changed. Review it and try again.',
        );
      }
    }
    profiles.setDispatch(mode);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final provider = profiles.batchProvider;
    // When the provider or the language in effect changes, the local editor
    // starts again from the language in effect, not from an earlier pick.
    if (_shownFor != (provider, local.language)) {
      _shownFor = (provider, local.language);
      _localLanguage = null;
    }
    final active = provider == null ? null : profiles.profile(provider);
    final notBusy = !_working;
    final localReady = profiles.ready(SpeechProvider.local);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (profiles.loadError case final error?) _Notice(error),
        if (_error case final error?) _Notice(error),
        if (provider == null ? null : profiles.languageFallback(provider)
            case final fallback?)
          _Notice(fallback),
        if (active != null &&
            provider != SpeechProvider.openrouter &&
            provider != SpeechProvider.local)
          _languages(
            active,
            active.language,
            (value) => _run(() => profiles.saveLanguage(value)),
          ),
        if (active != null && provider != SpeechProvider.openrouter)
          DropdownButtonFormField<SpeechDispatch>(
            key: ValueKey((provider, profiles.dispatch, _working)),
            initialValue: profiles.dispatch,
            decoration: const InputDecoration(labelText: 'When to transcribe'),
            isExpanded: true,
            items: [
              for (final mode in SpeechDispatch.values)
                if (mode != SpeechDispatch.live || profiles.canLive(active))
                  DropdownMenuItem(value: mode, child: Text(mode.label)),
            ],
            onChanged: notBusy && profiles.ready(provider!)
                ? (mode) => _run(() => _setDispatch(mode!))
                : null,
          ),
        if (provider == SpeechProvider.openrouter)
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.infoSoft,
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              border: Border.all(color: tokens.info.withValues(alpha: 0.25)),
            ),
            child: Padding(
              padding: EdgeInsets.all(tokens.spaceMd),
              child: Text(
                'OpenRouter transcribes saved audio after you confirm each batch.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ),
        if (profiles.assignedProvider == null) ...[
          SizedBox(height: tokens.spaceMd),
          Material(
            color: tokens.surfaceSubtle,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              side: BorderSide(color: tokens.borderSubtle),
            ),
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              tilePadding: EdgeInsets.symmetric(
                horizontal: tokens.spaceMd,
                vertical: tokens.spaceXs,
              ),
              childrenPadding: EdgeInsets.fromLTRB(
                tokens.spaceMd,
                0,
                tokens.spaceMd,
                tokens.spaceMd,
              ),
              title: Text(
                'Local speech engine',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
              subtitle: Text(
                localReady
                    ? 'Ready · checked models are remembered'
                    : 'Faster Whisper + Community-1',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: localReady ? tokens.success : tokens.textSecondary,
                ),
              ),
              children: [
                SizedBox(height: tokens.spaceXs),
                _path(_python, 'Python interpreter'),
                _path(_whisper, 'Faster Whisper model directory'),
                _path(_diarizer, 'Community-1 model directory'),
                _languages(
                  local,
                  _localLanguage ?? local.language,
                  (value) => setState(() => _localLanguage = value),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.accentSoft,
                      foregroundColor: tokens.accent,
                    ),
                    onPressed: !notBusy
                        ? null
                        : () => _run(
                            () => profiles.validateAndSave((
                              provider: SpeechProvider.local,
                              model: local.model,
                              language: _localLanguage ?? local.language,
                              python: _python.text.trim(),
                              whisper: _whisper.text.trim(),
                              diarizer: _diarizer.text.trim(),
                            ), ''),
                          ),
                    child: const Text('Check local models and use'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _path(TextEditingController controller, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextField(
      controller: controller,
      enabled: !_working,
      decoration: InputDecoration(labelText: label),
    ),
  );

  Widget _languages(
    SpeechProfile profile,
    SpeechOption selected,
    ValueChanged<SpeechOption> change,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<SpeechOption>(
      key: ValueKey((profile.provider, profile.model, selected)),
      initialValue: selected,
      decoration: const InputDecoration(labelText: 'Spoken language'),
      items: [
        for (final option in speechOptions(profile.provider, profile.model))
          DropdownMenuItem(value: option, child: Text(option.label)),
      ],
      onChanged: _working ? null : (value) => change(value!),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice(this.message);
  final String message;
  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.only(top: tokens.spaceSm, bottom: tokens.spaceSm),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.dangerSoft,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          border: Border.all(color: tokens.danger.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spaceMd,
            vertical: tokens.spaceSm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.error_outline,
                  size: 16,
                  color: tokens.danger,
                ),
              ),
              SizedBox(width: tokens.spaceSm),
              Expanded(
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: tokens.danger),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showSpeechBatch(
  BuildContext context,
  DesktopSpeechRun run,
  DesktopSavedRecordings recordings, {
  String? captureId,
  VoidCallback? onSettings,
}) => showDialog<void>(
  context: context,
  builder: (_) => _SpeechBatch(run, recordings, captureId, onSettings),
);

class _SpeechBatch extends StatefulWidget {
  const _SpeechBatch(
    this.run,
    this.recordings,
    this.captureId,
    this.onSettings,
  );
  final DesktopSpeechRun run;
  final DesktopSavedRecordings recordings;
  final String? captureId;
  final VoidCallback? onSettings;
  @override
  State<_SpeechBatch> createState() => _SpeechBatchState();
}

class _SpeechBatchState extends State<_SpeechBatch> {
  late var _recordings = _loadRecordings();
  // Starts after the current frame: reading recordings pauses capture
  // configuration, which notifies listeners that must not rebuild mid-build.
  Future<List<SavedCapture>> _loadRecordings() =>
      Future.microtask(widget.recordings.recordings).then(
        (items) => items
            .where(
              (item) => widget.captureId == null || item.id == widget.captureId,
            )
            .toList(),
      );
  String? _capture, _error;
  DesktopSpeechRun get run => widget.run;

  Future<void> _transcribe(SpeechProfile profile, String id) async {
    final router = run.profiles.routerSession;
    final rebuild =
        await run.memory.recordingWasReset(id) &&
        await run.memory.rebuiltMeetingForRecording(id) == null;
    if (!mounted) return;
    if (profile.provider.cloud || rebuild) {
      final allowed = await showDialog<bool>(
        context: context,
        builder: (context) {
          final tokens = AgpThemeTokens.of(context);
          return AlertDialog(
            title: Text(
              profile.provider.cloud
                  ? 'Send saved audio to ${router?.routeLabel ?? profile.provider.label}?'
                  : 'Transcribe saved audio again?',
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Text(
                '${rebuild ? "This transcribes the saved audio again from the start, including any parts you deleted earlier." : "Only WAVs without a saved transcription will be sent for transcription and speaker diarization."}'
                '${router == null ? "" : " Each WAV must fit within 24 MiB."}',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: tokens.textSecondary),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  profile.provider.cloud ? 'Send and transcribe' : 'Transcribe',
                ),
              ),
            ],
          );
        },
      );
      if (allowed != true || !mounted) return;
    }
    setState(() => _error = null);
    try {
      await run.batch(id, profile, approvedRouter: router);
    } on SpeechFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not process the saved recording.');
      }
    } finally {
      if (mounted) setState(() => _recordings = _loadRecordings());
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([run, run.profiles]),
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      final selected = run.profiles.batchProvider;
      final profile = selected == null ? null : run.profiles.profile(selected);
      final ready = selected != null && run.profiles.ready(selected);
      return AlertDialog(
        title: const Text('Transcribe a saved recording'),
        scrollable: true,
        content: SizedBox(
          width: 500,
          child: FutureBuilder<List<SavedCapture>>(
            future: _recordings,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text(
                  'Finish capture before opening saved recordings.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                  ),
                );
              }
              final recordings = snapshot.data;
              if (recordings == null) return const DuoLoader.inline();
              if (recordings.isEmpty) {
                return Text(
                  'There are no finalized WAV files to transcribe.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                  ),
                );
              }
              final capture = recordings.firstWhere(
                (item) => item.id == _capture,
                orElse: () => recordings.first,
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.captureId == null) ...[
                    DropdownButtonFormField<String>(
                      initialValue: capture.id,
                      decoration: const InputDecoration(
                        labelText: 'Saved recording',
                      ),
                      isExpanded: true,
                      items: [
                        for (final item in recordings)
                          DropdownMenuItem(
                            value: item.id,
                            child: Text(
                              item.startedAt
                                  .toLocal()
                                  .toString()
                                  .split('.')
                                  .first,
                            ),
                          ),
                      ],
                      onChanged: run.busy
                          ? null
                          : (value) => setState(() {
                              _capture = value;
                              _error = null;
                            }),
                    ),
                    SizedBox(height: tokens.spaceMd),
                  ],
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(tokens.spaceMd),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${capture.available} WAVs · ${capture.gaps} recorded discontinuities'
                            '${capture.unavailable == 0 ? '' : ' · ${capture.unavailable} unavailable'}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                          if (capture.status ==
                              RecordingTranscription.incompleteDamaged)
                            const Text('Incomplete — audio damaged')
                          else if (capture.status ==
                              RecordingTranscription.incomplete)
                            const Text('Incomplete')
                          else if (capture.status ==
                              RecordingTranscription.damaged)
                            const Text(
                              'Missing or damaged audio. Restore the WAVs and retry.',
                            ),
                          SizedBox(height: tokens.spaceXs + 2),
                          Text(
                            run.profiles.routerSession?.routeLabel ??
                                (profile == null
                                    ? 'Choose a transcription provider in Settings.'
                                    : '${profile.provider.label} · ${profile.provider.models[profile.model] ?? profile.model} · ${profile.language.label}'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color:
                                  profile == null &&
                                      run.profiles.routerSession == null
                                  ? tokens.warning
                                  : tokens.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: tokens.spaceMd),
                  Wrap(
                    spacing: tokens.spaceSm,
                    runSpacing: tokens.spaceSm,
                    children: [
                      FilledButton(
                        onPressed: !ready || run.busy
                            ? null
                            : () => _transcribe(profile!, capture.id),
                        child: const Text('Transcribe with speaker labels'),
                      ),
                      if (!ready && widget.onSettings != null)
                        OutlinedButton(
                          onPressed: run.busy
                              ? null
                              : () {
                                  Navigator.pop(context);
                                  widget.onSettings!();
                                },
                          child: const Text('Connection settings'),
                        ),
                    ],
                  ),
                  if (_error case final error?)
                    _Notice(error)
                  else if (run.status case final status?)
                    Padding(
                      padding: EdgeInsets.only(top: tokens.spaceMd),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.infoSoft,
                          borderRadius: BorderRadius.circular(tokens.radiusMd),
                          border: Border.all(
                            color: tokens.info.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(tokens.spaceSm + 2),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              status,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.info,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );
}

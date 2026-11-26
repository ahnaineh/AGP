import 'package:flutter/material.dart';

import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart';
import 'desktop_speech_run.dart';
import 'desktop_transcription_controller.dart';
import 'desktop_transcription_dialog.dart';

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
        builder: (context) => AlertDialog(
          title: Text('$use ${provider.label}?'),
          content: const Text(
            'This applies to every new recording during this session, including '
            'recordings started automatically. You can switch back to manual at any time.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Enable for this session'),
            ),
          ],
        ),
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
    final provider = profiles.batchProvider;
    final active = provider == null ? null : profiles.profile(provider);
    final notBusy = !_working;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (profiles.loadError case final error?) _Notice(error),
        if (_error case final error?) _Notice(error),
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
          const Text(
            'OpenRouter transcribes saved audio after you confirm each batch.',
          ),
        if (profiles.assignedProvider == null)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Local speech engine'),
            subtitle: Text(
              profiles.ready(SpeechProvider.local)
                  ? 'Ready for this session'
                  : 'Faster Whisper + Community-1',
            ),
            children: [
              _path(_python, 'Python interpreter'),
              _path(_whisper, 'Faster Whisper model directory'),
              _path(_diarizer, 'Community-1 model directory'),
              _languages(
                local,
                _localLanguage ?? local.language,
                (value) => setState(() => _localLanguage = value),
              ),
              TextButton(
                onPressed: !notBusy
                    ? null
                    : () => _run(
                        () => profiles.validateAndSave(
                          (
                            provider: SpeechProvider.local,
                            model: local.model,
                            language: _localLanguage ?? local.language,
                            python: _python.text.trim(),
                            whisper: _whisper.text.trim(),
                            diarizer: _diarizer.text.trim(),
                          ),
                          '',
                          remember: false,
                        ),
                      ),
                child: const Text('Check local models and use'),
              ),
            ],
          ),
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}

Future<void> showSpeechBatch(
  BuildContext context,
  DesktopSpeechRun run,
  DesktopTranscriptionController recordings, {
  required Future<void> Function(String) onLegacySaved,
  String? captureId,
  VoidCallback? onSettings,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      _SpeechBatch(run, recordings, onLegacySaved, captureId, onSettings),
);

class _SpeechBatch extends StatefulWidget {
  const _SpeechBatch(
    this.run,
    this.recordings,
    this.onLegacySaved,
    this.captureId,
    this.onSettings,
  );
  final DesktopSpeechRun run;
  final DesktopTranscriptionController recordings;
  final Future<void> Function(String) onLegacySaved;
  final String? captureId;
  final VoidCallback? onSettings;
  @override
  State<_SpeechBatch> createState() => _SpeechBatchState();
}

class _SpeechBatchState extends State<_SpeechBatch> {
  late final _recordings = widget.recordings.recordings().then(
    (items) => items
        .where(
          (item) => widget.captureId == null || item.id == widget.captureId,
        )
        .toList(),
  );
  late final _unfinished = _recordings.then(
    (_) => widget.recordings.recordings(unfinishedWhisper: true),
  );
  String? _capture, _error;
  DesktopSpeechRun get run => widget.run;

  Future<void> _transcribe(SpeechProfile profile, String id) async {
    final router = run.profiles.routerSession;
    if (profile.provider.cloud) {
      final allowed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            'Send saved audio to ${router?.routeLabel ?? profile.provider.label}?',
          ),
          content: Text(
            'The selected recording’s available audio routes will be sent for transcription and speaker diarization.'
            '${router == null ? "" : " Each recording track must fit within 24 MiB."}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send and transcribe'),
            ),
          ],
        ),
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
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([run, run.profiles]),
    builder: (context, _) {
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
                return const Text(
                  'Finish capture before opening saved recordings.',
                );
              }
              final recordings = snapshot.data;
              if (recordings == null) return const LinearProgressIndicator();
              if (recordings.isEmpty) {
                return const Text(
                  'There are no finalized WAV files to transcribe.',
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
                  if (widget.captureId == null)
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
                  const SizedBox(height: 8),
                  Text(
                    '${capture.available} WAVs · ${capture.gaps} recorded discontinuities'
                    '${capture.unavailable == 0 ? '' : ' · ${capture.unavailable} unavailable'}',
                  ),
                  const SizedBox(height: 12),
                  Text(
                    run.profiles.routerSession?.routeLabel ??
                        (profile == null
                            ? 'Choose a transcription provider in Settings.'
                            : '${profile.provider.label} · ${profile.provider.models[profile.model] ?? profile.model} · ${profile.language.label}'),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        onPressed: !ready || run.busy
                            ? null
                            : () => _transcribe(profile!, capture.id),
                        child: const Text('Transcribe with speaker labels'),
                      ),
                      if (!ready && widget.onSettings != null)
                        TextButton(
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
                    Semantics(liveRegion: true, child: Text(status)),
                ],
              );
            },
          ),
        ),
        actions: [
          FutureBuilder<List<SavedCapture>>(
            future: _unfinished,
            builder: (context, snapshot) {
              final target = widget.captureId ?? _capture;
              if (!(snapshot.data?.any(
                    (item) => target == null || item.id == target,
                  ) ??
                  false)) {
                return const SizedBox.shrink();
              }
              return TextButton(
                onPressed: run.busy
                    ? null
                    : () => showLegacyTranscription(
                        context,
                        widget.recordings,
                        captureId: target,
                        onSaved: widget.onLegacySaved,
                      ),
                child: const Text('Continue unfinished Whisper transcript'),
              );
            },
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );
}

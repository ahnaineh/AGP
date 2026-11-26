import 'dart:io';

import 'package:flutter/material.dart';

import 'desktop_settings_form.dart';

import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart';
import 'desktop_speech_run.dart';
import 'desktop_transcription_controller.dart';
import 'desktop_transcription_dialog.dart';

Future<void> showSpeechSettings(
  BuildContext context,
  DesktopSpeechProfiles profiles,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => SpeechSettingsPanel(profiles),
);

class SpeechSettingsPanel extends StatefulWidget {
  const SpeechSettingsPanel(this.profiles, {super.key});
  final DesktopSpeechProfiles profiles;
  @override
  State<SpeechSettingsPanel> createState() => _SpeechSettingsPanelState();
}

class _SpeechSettingsPanelState extends State<SpeechSettingsPanel> {
  DesktopSpeechProfiles get profiles => widget.profiles;
  late SpeechProfile _profile = profiles.profile(
    profiles.selected ?? SpeechProvider.local,
  );
  late bool _remember = profiles.remembered(_profile.provider);
  final _key = TextEditingController();
  bool _working = false;
  int _dispatchMenu = 0;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _action(Future<void> Function() fn) async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await fn();
      _key.clear();
    } on FileSystemException {
      _error = 'Could not save the transcription profile. Check workspace permissions and disk space.';
    } catch (error) {
      _error = error.toString();
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _chooseDispatch(SpeechDispatch mode) async {
    if (mode == profiles.dispatch) return;
    final provider = _profile.provider;
    if (provider.cloud && mode != SpeechDispatch.manual) {
      final live = mode == SpeechDispatch.live;
      final allowed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            live
                ? 'Stream new recordings to ${provider.label}?'
                : 'Send new recordings to ${provider.label} after they finish?',
          ),
          content: const Text(
            'This applies to every new recording, including recordings started automatically, until you switch back to manual or close AGP.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Enable for this session'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (allowed != true) {
        setState(() => _dispatchMenu++);
        return;
      }
    }
    profiles.setDispatch(mode);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final provider = _profile.provider;
    final current = _profile == profiles.profile(provider);
    final ready = current && profiles.ready(provider);
    final active = ready && profiles.selected == provider;
    final modes = [
      SpeechDispatch.manual,
      SpeechDispatch.automatic,
      if (profiles.canLive(_profile)) SpeechDispatch.live,
    ];
    return PopScope(
      canPop: !_working,
      child: SettingsForm(
        scrollable: true,
        title: const Text('Transcription'),
        content: SizedBox(
          width: 520,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (profiles.selected case final selected?
                  when SettingsSurface.contains(context))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '${selected.label} · ${profiles.ready(selected) ? profiles.dispatch.label : "Needs validation"}',
                  ),
                ),
              DropdownButtonFormField<SpeechProvider>(
                initialValue: provider,
                decoration: const InputDecoration(
                  labelText: 'Transcription provider',
                ),
                isExpanded: true,
                items: [
                  for (final item in SpeechProvider.values)
                    if (item != SpeechProvider.openrouter)
                      DropdownMenuItem(value: item, child: Text(item.label)),
                ],
                onChanged: _working
                    ? null
                    : (value) {
                        if (value == null) return;
                        setState(() {
                          _profile = profiles.profile(value);
                          _remember = profiles.remembered(value);
                          _key.clear();
                          _error = null;
                        });
                      },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey(provider),
                initialValue: _profile.model,
                decoration: const InputDecoration(labelText: 'Model'),
                isExpanded: true,
                items: [
                  for (final model in provider.models.entries)
                    DropdownMenuItem(
                      value: model.key,
                      child: Text(model.value),
                    ),
                ],
                onChanged: _working
                    ? null
                    : (value) => setState(() {
                        if (value == null) return;
                        final languages = speechOptions(provider, value);
                        _profile = (
                          provider: provider,
                          model: value,
                          language: languages.contains(_profile.language)
                              ? _profile.language
                              : languages.first,
                          python: _profile.python,
                          whisper: _profile.whisper,
                          diarizer: _profile.diarizer,
                        );
                      }),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<SpeechOption>(
                key: ValueKey((provider, _profile.model)),
                initialValue: _profile.language,
                decoration: const InputDecoration(labelText: 'Spoken language'),
                isExpanded: true,
                items: [
                  for (final item in speechOptions(provider, _profile.model))
                    DropdownMenuItem(value: item, child: Text(item.label)),
                ],
                onChanged: _working
                    ? null
                    : (value) => setState(() {
                        if (value == null) return;
                        _profile = (
                          provider: provider,
                          model: _profile.model,
                          language: value,
                          python: _profile.python,
                          whisper: _profile.whisper,
                          diarizer: _profile.diarizer,
                        );
                      }),
              ),
              const SizedBox(height: 12),
              if (provider.cloud) ...[
                TextField(
                  controller: _key,
                  enabled: !_working,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: '${provider.label} API key',
                    hintText: profiles.remembered(provider)
                        ? 'Leave blank to reuse a key'
                        : null,
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Remember in the Linux keyring'),
                  subtitle: const Text(
                    'Leave unchecked for a session-only key.',
                  ),
                  value: _remember,
                  onChanged: _working
                      ? null
                      : (value) => setState(() => _remember = value ?? false),
                ),
                Text(
                  ready ? 'API key validated for this session.' : 'Validate the transcription key to make this profile available.',
                ),
              ] else ...[
                _path('Python interpreter', _profile.python, 0),
                _path(
                  'Multilingual Faster Whisper model directory',
                  _profile.whisper,
                  1,
                ),
                _path('Community-1 model directory', _profile.diarizer, 2),
                const SizedBox(height: 8),
                const Text(
                  'Saved recordings only. Requires installed faster-whisper and pyannote.audio 4.',
                ),
                if (ready) const Text('Local models loaded successfully.'),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _working
                        ? null
                        : () => _action(
                            () => profiles.validateAndSave(
                              _profile,
                              _key.text,
                              remember: _remember,
                            ),
                          ),
                    child: Text(
                      provider.cloud
                          ? 'Validate key and use'
                          : 'Check local models and use',
                    ),
                  ),
                  if (provider.cloud && profiles.hasKeySlot(provider))
                    TextButton(
                      onPressed: _working
                          ? null
                          : () => _action(() async {
                              await profiles.forget(provider);
                              _remember = false;
                            }),
                      child: const Text('Forget key'),
                    ),
                  if (profiles.ready(provider))
                    TextButton(
                      onPressed: _working
                          ? null
                          : () => _action(() => profiles.disconnect(provider)),
                      child: const Text('Disconnect'),
                    ),
                ],
              ),
              if (_working) const LinearProgressIndicator(),
              if (profiles.loadError case final error?) _Notice(error),
              if (_error case final error?) _Notice(error),
              const Divider(height: 28),
              DropdownButtonFormField<SpeechDispatch>(
                key: ValueKey((
                  active,
                  profiles.dispatch,
                  modes.length,
                  _dispatchMenu,
                )),
                decoration: const InputDecoration(
                  labelText: 'When to transcribe',
                ),
                isExpanded: true,
                initialValue: active
                    ? profiles.dispatch
                    : SpeechDispatch.manual,
                items: [
                  for (final mode in modes)
                    DropdownMenuItem(value: mode, child: Text(mode.label)),
                ],
                onChanged: !active || _working
                    ? null
                    : (mode) async {
                        if (mode != null) await _chooseDispatch(mode);
                      },
              ),
              const SizedBox(height: 8),
              Text(
                provider.cloud
                    ? 'Automatic modes send audio from new recordings to ${provider.label} during this AGP session, including automatically started recordings. Manual runs ask before sending.'
                    : 'Audio stays on this computer. Automatic processing applies to new recordings in this AGP session.',
              ),
            ],
          ),
        ),
        actions: [
          if (!SettingsSurface.contains(context))
            TextButton(
              onPressed: _working ? null : () => Navigator.pop(context),
              child: const Text('Close'),
            ),
        ],
      ),
    );
  }

  Widget _path(String label, String value, int field) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextFormField(
      initialValue: value,
      enabled: !_working,
      decoration: InputDecoration(labelText: label),
      onChanged: (value) => setState(
        () => _profile = (
          provider: _profile.provider,
          model: _profile.model,
          language: _profile.language,
          python: field == 0 ? value.trim() : _profile.python,
          whisper: field == 1 ? value.trim() : _profile.whisper,
          diarizer: field == 2 ? value.trim() : _profile.diarizer,
        ),
      ),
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
}) => showDialog<void>(
  context: context,
  builder: (_) => _SpeechBatch(run, recordings, onLegacySaved),
);

class _SpeechBatch extends StatefulWidget {
  const _SpeechBatch(this.run, this.recordings, this.onLegacySaved);
  final DesktopSpeechRun run;
  final DesktopTranscriptionController recordings;
  final Future<void> Function(String) onLegacySaved;
  @override
  State<_SpeechBatch> createState() => _SpeechBatchState();
}

class _SpeechBatchState extends State<_SpeechBatch> {
  late final _recordings = widget.recordings.recordings();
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
                      if (selected != SpeechProvider.openrouter)
                        TextButton(
                          onPressed: run.busy
                              ? null
                              : () => showSpeechSettings(context, run.profiles),
                          child: const Text('Transcription settings'),
                        ),
                    ],
                  ),
                  if (selected == SpeechProvider.openrouter && !ready)
                    const Text(
                      'Unlock the shared connection in Settings → Transcription.',
                    ),
                  if (run.busy) const LinearProgressIndicator(),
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
          TextButton(
            onPressed: run.busy
                ? null
                : () => showLegacyTranscription(
                    context,
                    widget.recordings,
                    onSaved: widget.onLegacySaved,
                  ),
            child: const Text('Resume legacy Whisper'),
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

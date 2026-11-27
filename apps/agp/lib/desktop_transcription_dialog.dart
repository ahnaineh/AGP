import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:agp_transcription/agp_transcription.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'desktop_transcription_controller.dart';
import 'desktop_transcription_engines.dart';

Future<void> showLegacyTranscription(
  BuildContext context,
  DesktopTranscriptionController controller, {
  required Future<void> Function(String captureId) onSaved,
  String? captureId,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _TranscriptionDialog(
    controller: controller,
    onSaved: onSaved,
    captureId: captureId,
  ),
);

final class _TranscriptionDialog extends StatefulWidget {
  const _TranscriptionDialog({
    required this.controller,
    required this.onSaved,
    this.captureId,
  });

  final DesktopTranscriptionController controller;
  final String? captureId;
  final Future<void> Function(String captureId) onSaved;

  @override
  State<_TranscriptionDialog> createState() => _TranscriptionDialogState();
}

final class _TranscriptionDialogState extends State<_TranscriptionDialog> {
  DesktopTranscriptionController get controller => widget.controller;
  late final _recordings = controller
      .recordings(unfinishedWhisper: true)
      .then(
        (items) => items
            .where(
              (item) => widget.captureId == null || item.id == widget.captureId,
            )
            .toList(),
      );
  String? _captureId;
  DesktopTranscriptionEngine? _engine;
  DesktopSpeechModel? _model;
  SpeechLanguage? _language;
  final _options = <String, String>{};
  String? _error;
  String? _status;
  bool _pending = false;

  Future<void> _pickFile(String fieldId) async {
    setState(() => _pending = true);
    try {
      final file = await openFile();
      if (file != null && mounted) {
        setState(() {
          _setOption(fieldId, file.path);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the file picker.');
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  void _setOption(String fieldId, String value) {
    _options[fieldId] = value;
    _error = null;
    _status = null;
  }

  Future<void> _run(
    String captureId,
    DesktopTranscriptionSelection selection,
  ) async {
    setState(() {
      _error = null;
      _status = null;
      _pending = true;
    });
    try {
      await controller.transcribe(captureId, selection, resumeOnly: true);
      final progress = controller.progress;
      _status = progress == null || progress.completed < progress.total
          ? 'Stopped. Completed windows are saved.'
          : progress.segments == 0
          ? 'Finished. The engine returned no transcript segments.'
          : '${progress.segments} timestamped segments produced for memory search.';
    } on TranscriptionException catch (error) {
      _error = error.message;
    } on MemoryException catch (error) {
      _error = error.code == 'idempotency_conflict'
          ? 'This recording already has a checkpoint. Resume with the original engine, model, settings and language, and unchanged saved media.'
          : 'Could not save the current transcript window.';
    } on FileSystemException {
      _error =
          'Check that the selected files and saved WAVs are still accessible.';
    } on FormatException catch (error) {
      _error = error.message;
    } on ArgumentError catch (error) {
      _error = error.message?.toString() ?? 'Check the selected files.';
    } catch (_) {
      _error = 'Local transcription could not finish. Try again from the last saved window.';
    } finally {
      if (mounted) {
        try {
          if ((controller.progress?.segments ?? 0) > 0) {
            await widget.onSaved(captureId);
          }
        } catch (_) {
          _error ??= 'Transcript windows are saved. Reopen the notebook to refresh memory search.';
        }
        if (mounted) setState(() => _pending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => PopScope(
      canPop: !_pending,
      child: AlertDialog(
        title: const Text('Resume legacy Whisper transcription'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: FutureBuilder<List<SavedCapture>>(
              future: _recordings,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Text(
                    'Stop capture and reopen this dialog to inspect saved recordings.',
                  );
                }
                final recordings = snapshot.data;
                if (recordings == null) return const LinearProgressIndicator();
                if (recordings.isEmpty) {
                  return const Text(
                    'There are no finalized desktop recordings to transcribe.',
                  );
                }
                final capture = recordings.firstWhere(
                  (recording) => recording.id == _captureId,
                  orElse: () => recordings.first,
                );
                final engines = controller.engines.localEngines;
                if (engines.isEmpty) {
                  return const Text(
                    'No local transcription engine is available.',
                  );
                }
                final engine =
                    _engine ?? (engines.length == 1 ? engines.single : null);
                final models = engine?.models ?? [];
                final model =
                    _model ?? (models.length == 1 ? models.single : null);
                final languages = model?.languages ?? [];
                final language =
                    _language ??
                    (languages.contains(SpeechLanguage.autoDetect)
                        ? SpeechLanguage.autoDetect
                        : languages.firstOrNull);
                final selection =
                    engine != null &&
                        model != null &&
                        language != null &&
                        engine.fields.every(
                          (field) =>
                              _options[field.id]?.trim().isNotEmpty == true,
                        )
                    ? (
                        engineId: engine.id,
                        modelId: model.id,
                        language: language,
                        options: _options,
                      )
                    : null;
                final progress = controller.progress;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: capture.id,
                      decoration: const InputDecoration(
                        labelText: 'Saved recording',
                      ),
                      items: [
                        for (final recording in recordings)
                          DropdownMenuItem(
                            value: recording.id,
                            child: Text(
                              recording.startedAt
                                  .toLocal()
                                  .toString()
                                  .split('.')
                                  .first,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: _pending
                          ? null
                          : (id) => setState(() {
                              _captureId = id;
                              _status = null;
                              _error = null;
                            }),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${capture.available} finalized WAVs'
                      '${capture.unavailable == 0 ? '' : ' · ${capture.unavailable} unavailable WAVs'}'
                      '${capture.gaps == 0 ? '' : ' · ${capture.gaps} recorded discontinuities'}',
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<DesktopTranscriptionEngine>(
                      initialValue: engine,
                      decoration: const InputDecoration(
                        labelText: 'Speech engine',
                      ),
                      items: [
                        for (final available in engines)
                          DropdownMenuItem(
                            value: available,
                            child: Text(available.label),
                          ),
                      ],
                      onChanged: _pending || engines.length == 1
                          ? null
                          : (value) => setState(() {
                              _engine = value;
                              _resetModel(null);
                            }),
                    ),
                    if (models.length > 1) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<DesktopSpeechModel>(
                        key: ValueKey(engine!.id),
                        initialValue: model,
                        decoration: const InputDecoration(
                          labelText: 'Speech model',
                        ),
                        items: [
                          for (final available in models)
                            DropdownMenuItem(
                              value: available,
                              child: Text(available.label),
                            ),
                        ],
                        onChanged: _pending
                            ? null
                            : (value) => setState(() => _resetModel(value)),
                      ),
                    ],
                    if (engine != null && model != null) ...[
                      for (final field in engine.fields)
                        Padding(
                          key: ValueKey((engine.id, model.id, field.id)),
                          padding: const EdgeInsets.only(top: 12),
                          child: field.isFile
                              ? _fileRow(field)
                              : TextFormField(
                                  enabled: !_pending,
                                  initialValue: _options[field.id],
                                  decoration: InputDecoration(
                                    labelText: field.label,
                                  ),
                                  onChanged: (value) => setState(
                                    () => _setOption(field.id, value),
                                  ),
                                ),
                        ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<SpeechLanguage>(
                        key: ValueKey((engine.id, model.id)),
                        initialValue: language,
                        decoration: const InputDecoration(
                          labelText: 'Spoken language',
                        ),
                        items: [
                          for (final supported in languages)
                            DropdownMenuItem(
                              value: supported,
                              child: Text(switch (supported) {
                                SpeechLanguage.autoDetect =>
                                  'Detect per window',
                                SpeechLanguage.english => 'English',
                                SpeechLanguage.arabic => 'Arabic',
                              }),
                            ),
                        ],
                        onChanged: _pending
                            ? null
                            : (value) => setState(() {
                                _language = value;
                                _status = null;
                                _error = null;
                              }),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Audio is processed on this computer and the transcript is saved to local memory search.',
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (controller.isRunning)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LinearProgressIndicator(
                            value: progress == null
                                ? null
                                : progress.completed / progress.total,
                          ),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              progress == null
                                  ? 'Preparing local transcription…'
                                  : '${progress.completed} of ${progress.total} windows complete'
                                        '${progress.resumed == 0 ? '' : ' · ${progress.resumed} reused'}',
                            ),
                          ),
                        ],
                      ),
                    if (_error case final error?)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    if (_status case final status?)
                      Semantics(liveRegion: true, child: Text(status)),
                    if (!controller.isRunning)
                      FilledButton(
                        onPressed: _pending || selection == null
                            ? null
                            : () => _run(capture.id, selection),
                        child: const Text('Resume checkpoint'),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
        actions: [
          if (controller.isRunning)
            TextButton(
              onPressed: controller.stopping ? null : controller.requestStop,
              child: Text(
                controller.stopping ? 'Stopping…' : 'Stop after current window',
              ),
            ),
          TextButton(
            onPressed: _pending ? null : () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );

  void _resetModel(DesktopSpeechModel? model) {
    _model = model;
    _language = null;
    _options.clear();
    _error = null;
    _status = null;
  }

  Widget _fileRow(DesktopSpeechField field) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(field.label),
    subtitle: Text(
      _options[field.id] ?? 'Choose an installed file',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: OutlinedButton(
      onPressed: _pending ? null : () => _pickFile(field.id),
      child: const Text('Browse'),
    ),
  );
}

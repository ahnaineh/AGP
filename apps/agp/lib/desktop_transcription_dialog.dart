import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:agp_transcription/agp_transcription.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'desktop_transcription_controller.dart';

Future<void> showDesktopTranscription(
  BuildContext context,
  DesktopTranscriptionController controller, {
  required Future<void> Function(String captureId) onSaved,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      _TranscriptionDialog(controller: controller, onSaved: onSaved),
);

final class _TranscriptionDialog extends StatefulWidget {
  const _TranscriptionDialog({required this.controller, required this.onSaved});

  final DesktopTranscriptionController controller;
  final Future<void> Function(String captureId) onSaved;

  @override
  State<_TranscriptionDialog> createState() => _TranscriptionDialogState();
}

final class _TranscriptionDialogState extends State<_TranscriptionDialog> {
  DesktopTranscriptionController get controller => widget.controller;
  late final _recordings = controller.recordings();
  String? _captureId;
  XFile? _executable;
  XFile? _weights;
  SpeechLanguage _language = SpeechLanguage.autoDetect;
  String? _error;
  String? _status;
  bool _pending = false;

  Future<void> _pickFile({required bool executable}) async {
    setState(() => _pending = true);
    try {
      final file = await openFile();
      if (file != null && mounted) {
        setState(() {
          if (executable) {
            _executable = file;
          } else {
            _weights = file;
          }
          _error = null;
          _status = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the file picker.');
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  Future<void> _run(String captureId) async {
    setState(() {
      _error = null;
      _status = null;
      _pending = true;
    });
    try {
      await controller.transcribe(captureId, (
        executable: _executable!.path,
        weights: _weights!.path,
        language: _language,
      ));
      final progress = controller.progress;
      _status = progress == null || progress.completed < progress.total
          ? 'Stopped. Completed windows are saved.'
          : progress.segments == 0
          ? 'Finished. Whisper returned no transcript segments.'
          : '${progress.segments} timestamped segments produced for memory search.';
    } on TranscriptionException catch (error) {
      _error = error.message;
    } on MemoryException catch (error) {
      _error = error.code == 'idempotency_conflict'
          ? 'This recording already has a checkpoint. Resume with the original executable, weights and language, and unchanged saved media.'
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
        title: const Text('Transcribe a saved recording'),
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
                    _fileRow(
                      'Whisper.cpp executable',
                      _executable,
                      executable: true,
                    ),
                    _fileRow(
                      'Multilingual weights',
                      _weights,
                      executable: false,
                    ),
                    DropdownButtonFormField<SpeechLanguage>(
                      initialValue: _language,
                      decoration: const InputDecoration(
                        labelText: 'Spoken language',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: SpeechLanguage.autoDetect,
                          child: Text('Detect per window'),
                        ),
                        DropdownMenuItem(
                          value: SpeechLanguage.english,
                          child: Text('English'),
                        ),
                        DropdownMenuItem(
                          value: SpeechLanguage.arabic,
                          child: Text('Arabic'),
                        ),
                      ],
                      onChanged: _pending
                          ? null
                          : (value) => setState(() {
                              _language = value!;
                              _status = null;
                              _error = null;
                            }),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'AGP runs the selected executable on this computer and saves the transcript to local memory search.',
                    ),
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
                                  ? 'Checking local files…'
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
                        onPressed:
                            _pending || _executable == null || _weights == null
                            ? null
                            : () => _run(capture.id),
                        child: const Text('Transcribe locally'),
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

  Widget _fileRow(String label, XFile? file, {required bool executable}) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: Text(
          file?.path ?? 'Choose an installed file',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: OutlinedButton(
          onPressed: _pending ? null : () => _pickFile(executable: executable),
          child: const Text('Browse'),
        ),
      );
}

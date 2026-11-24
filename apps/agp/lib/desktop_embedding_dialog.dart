import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'desktop_settings_form.dart';

import 'package:path/path.dart' as p;

import 'desktop_controller.dart';
import 'desktop_embeddings.dart';

Future<void> desktopEmbeddingDialog(
  BuildContext context,
  DesktopController controller,
) => showDialog<void>(
  context: context,
  builder: (context) => EmbeddingSettingsPanel(controller: controller),
);

class EmbeddingSettingsPanel extends StatefulWidget {
  const EmbeddingSettingsPanel({super.key, required this.controller});

  final DesktopController controller;

  @override
  State<EmbeddingSettingsPanel> createState() => _EmbeddingSettingsPanelState();
}

class _EmbeddingSettingsPanelState extends State<EmbeddingSettingsPanel> {
  DesktopController get controller => widget.controller;
  DesktopEmbeddings get embeddings => controller.embeddings;
  late final _path = TextEditingController(text: _savedPath);
  bool _importCache = false;
  bool _browsing = false;
  String? _inputError;

  String get _savedPath =>
      embeddings.savedModelRoot ??
      (embeddings.installed ? p.dirname(embeddings.installedPath) : '');

  bool get _canChangeModel =>
      !controller.providerBusy && !embeddings.opening && !embeddings.testing;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    setState(() {
      _inputError = null;
      _browsing = true;
    });
    try {
      final selected = await getDirectoryPath(confirmButtonText: 'Use folder');
      if (!mounted || selected == null) return;
      _path.text = selected;
    } catch (_) {
      if (!mounted) return;
      _inputError = 'Could not open the folder chooser. Paste the folder path.';
    } finally {
      if (mounted) setState(() => _browsing = false);
    }
  }

  Future<void> _enable() async {
    if (!_canChangeModel) return;
    final path = _path.text.trim();
    if (!p.isAbsolute(path)) {
      setState(() {
        _inputError = 'Paste the full folder path starting with /.';
      });
      return;
    }
    setState(() => _inputError = null);
    final folder = Directory(path);
    await _change(
      () => _importCache
          ? controller.enableEmbeddings(cache: folder)
          : path == _savedPath
          ? controller.enableEmbeddings()
          : controller.enableEmbeddings(installedModels: folder),
    );
  }

  Future<void> _change(Future<void> Function() operation) async {
    try {
      await operation();
    } on StateError {
      if (!mounted) return;
      setState(
        () => _inputError = 'Wait for current AGP work to finish and retry.',
      );
    }
  }

  Future<void> _turnOff() async {
    await _change(controller.disableEmbeddings);
    if (mounted && !embeddings.optedIn) {
      setState(() {
        _importCache = false;
        _inputError = null;
        _path.text = _savedPath;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final active = embeddings.active;
      final target = embeddings.target;
      final staging = target?.state == 'staging' ? target : null;
      final errorStyle = TextStyle(color: Theme.of(context).colorScheme.error);

      return SettingsForm(
        scrollable: true,
        title: const Text('Local semantic retrieval'),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(liveRegion: true, child: Text(embeddings.status)),
              if (embeddings.supported) ...[
                const SizedBox(height: 12),
                const Text(
                  'E5 runs on this computer and indexes your meeting sources. '
                  'Ask uses your connected chat provider.',
                ),
                if (!embeddings.enabled) ...[
                  const SizedBox(height: 12),
                  Text(
                    _importCache
                        ? 'Import the pinned model and tokenizer files with '
                              'onnxruntime.whl into this workspace.'
                        : 'Paste the installed E5 bundle folder or its parent. '
                              'AGP verifies and uses the files in place.',
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _path,
                    enabled: _canChangeModel,
                    autocorrect: false,
                    onChanged: (_) {
                      if (_inputError != null) {
                        setState(() => _inputError = null);
                      }
                    },
                    onSubmitted: (_) => _enable(),
                    decoration: InputDecoration(
                      labelText: _importCache
                          ? 'Offline cache folder'
                          : 'Model folder path',
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: _canChangeModel && !_browsing
                            ? _browse
                            : null,
                        child: const Text('Browse…'),
                      ),
                      TextButton(
                        onPressed: _canChangeModel && !_browsing
                            ? () => setState(() {
                                _importCache = !_importCache;
                                _inputError = null;
                                _path.text = _importCache ? '' : _savedPath;
                              })
                            : null,
                        child: Text(
                          _importCache
                              ? 'Use installed bundle'
                              : 'Import offline cache',
                        ),
                      ),
                    ],
                  ),
                ],
                if (embeddings.enabled) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'The index updates automatically as sources change.',
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _canChangeModel ? embeddings.testModel : null,
                    child: Text(
                      embeddings.testing
                          ? 'Testing locally…'
                          : 'Test local model',
                    ),
                  ),
                ],
              ],
              if (embeddings.building ||
                  embeddings.opening ||
                  embeddings.testing) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ],
              for (final message in [_inputError, embeddings.message])
                if (message != null) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: SelectableText(message, style: errorStyle),
                  ),
                ],
              if (embeddings.modelTestResult case final result?) ...[
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    result,
                    style: embeddings.modelTestFailed ? errorStyle : null,
                  ),
                ),
              ],
              if (embeddings.supported)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 8),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: const Text('Advanced index controls'),
                  children: [
                    const Text('Bundle directory'),
                    SelectableText(embeddings.installedPath),
                    if (active != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Active index · ${embeddings.activeModel ?? active.profileId}',
                      ),
                      SelectableText(active.generationId),
                      Text(_coverage(active)),
                    ],
                    if (staging != null) ...[
                      const SizedBox(height: 8),
                      const Text('Index in preparation'),
                      SelectableText(staging.generationId),
                      Text(_coverage(staging)),
                    ],
                    if (embeddings.optedIn)
                      Wrap(
                        spacing: 8,
                        children: [
                          if (embeddings.paused)
                            TextButton(
                              onPressed: embeddings.resume,
                              child: const Text('Resume indexing'),
                            )
                          else ...[
                            TextButton(
                              onPressed: embeddings.pause,
                              child: const Text('Pause for this session'),
                            ),
                            TextButton(
                              onPressed:
                                  embeddings.opening || embeddings.building
                                  ? null
                                  : embeddings.resume,
                              child: Text(
                                embeddings.message == null
                                    ? 'Check index now'
                                    : 'Retry local index',
                              ),
                            ),
                          ],
                        ],
                      ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          if (!SettingsSurface.contains(context))
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          if (embeddings.optedIn)
            TextButton(
              onPressed: _canChangeModel ? _turnOff : null,
              child: const Text('Turn off'),
            ),
          if (embeddings.supported && !embeddings.enabled)
            FilledButton(
              onPressed: _canChangeModel ? _enable : null,
              child: Text(
                _importCache ? 'Import and enable' : 'Enable local embeddings',
              ),
            ),
        ],
      );
    },
  );
}

String _coverage(IndexCoverage coverage) {
  final sources = '${coverage.indexed} of ${coverage.eligible} sources indexed';
  if (!coverage.chunkAware) return sources;
  return '$sources · ${coverage.indexedChunks} of ${coverage.plannedChunks} planned chunks';
}

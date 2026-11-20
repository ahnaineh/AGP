import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_embeddings.dart';

Future<void> desktopEmbeddingDialog(
  BuildContext context,
  DesktopController controller,
) => showDialog<void>(
  context: context,
  builder: (context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final embeddings = controller.embeddings;
      final active = embeddings.active;
      final target = embeddings.target;
      final staging = target?.state == 'staging' ? target : null;
      final canChangeModel = !controller.providerBusy && !embeddings.opening;

      Future<void> chooseModel({required bool installed}) async {
        final path = await getDirectoryPath(
          confirmButtonText: installed
              ? 'Use local bundle'
              : 'Import and enable',
        );
        if (!context.mounted || path == null || controller.providerBusy) return;
        final selected = Directory(path);
        await controller.enableEmbeddings(
          installedModels: installed ? selected : null,
          cache: installed ? null : selected,
        );
      }

      return AlertDialog(
        title: const Text('Local semantic retrieval'),
        content: SizedBox(
          width: 500,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(embeddings.status),
                if (embeddings.supported) ...[
                  const SizedBox(height: 12),
                  const Text(
                    '${DesktopEmbeddings.modelName} runs on this computer. '
                    'Ask still uses the connected chat provider for questions '
                    'and selected evidence.',
                  ),
                  if (!embeddings.enabled) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Choose a pinned E5 bundle already installed on this '
                      'computer, or import an offline cache. Enabling E5 '
                      'verifies the local files and starts automatic indexing.',
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton(
                          onPressed: canChangeModel
                              ? () => chooseModel(installed: true)
                              : null,
                          child: const Text('Choose installed bundle'),
                        ),
                        OutlinedButton(
                          onPressed: canChangeModel
                              ? () => chooseModel(installed: false)
                              : null,
                          child: const Text('Import offline cache'),
                        ),
                      ],
                    ),
                  ],
                  if (embeddings.optedIn && embeddings.enabled) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'The index updates automatically when sources change. '
                      'You can Ask or search while updates are pending.',
                    ),
                  ],
                ],
                if (embeddings.building || embeddings.opening) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
                if (embeddings.message case final message?) ...[
                  const SizedBox(height: 12),
                  Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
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
                      if (!embeddings.installed)
                        const Text(
                          'An offline cache needs model.onnx, tokenizer.json, '
                          'config.json, tokenizer_config.json, '
                          'libtokenizers_ffi.so and onnxruntime.whl.',
                        ),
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
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          if (embeddings.optedIn)
            TextButton(
              onPressed: canChangeModel ? controller.disableEmbeddings : null,
              child: const Text('Turn off'),
            ),
          if (embeddings.supported &&
              embeddings.installed &&
              !embeddings.enabled)
            FilledButton(
              onPressed: canChangeModel
                  ? () => controller.enableEmbeddings()
                  : null,
              child: const Text('Enable installed E5'),
            ),
        ],
      );
    },
  ),
);

String _coverage(IndexCoverage coverage) {
  final sources = '${coverage.indexed} of ${coverage.eligible} sources indexed';
  if (!coverage.chunkAware) return sources;
  return '$sources · ${coverage.indexedChunks} of ${coverage.plannedChunks} planned chunks';
}

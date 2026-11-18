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
  barrierDismissible: false,
  builder: (context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final embeddings = controller.embeddings;
      final active = embeddings.active;
      final target = embeddings.target;
      final isStaging = target?.state == 'staging';
      final willSwitch = isStaging && active != null;
      final idle = !controller.busy;
      return PopScope(
        canPop: idle,
        child: AlertDialog(
          title: const Text('Local semantic retrieval'),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(embeddings.status),
                  const SizedBox(height: 12),
                  if (!embeddings.supported)
                    const Text('The pinned E5 CPU bundle requires Linux x64.')
                  else ...[
                    const Text(
                      '${DesktopEmbeddings.modelName} runs on this computer. '
                      'Investigations still use the connected chat provider '
                      'for questions and selected evidence.',
                    ),
                    if (!embeddings.enabled) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Import a pinned offline cache containing model.onnx, '
                        'tokenizer.json, config.json, tokenizer_config.json, '
                        'libtokenizers_ffi.so and onnxruntime.whl. The app '
                        'verifies the files and uses about 155 MiB for the '
                        'installed bundle, plus index storage.',
                      ),
                      const SizedBox(height: 8),
                      const Text('Managed installation directory'),
                      SelectableText(embeddings.installedPath),
                    ],
                  ],
                  if (active != null) ...[
                    const SizedBox(height: 12),
                    const Text('Active index'),
                    Text(embeddings.activeModel ?? active.profileId),
                    Text(_coverage(active)),
                    if (!embeddings.serving)
                      const Text('Investigations are using lexical retrieval.'),
                  ],
                  if (isStaging && target != null) ...[
                    const SizedBox(height: 12),
                    const Text('E5 index awaiting activation'),
                    Text(_coverage(target)),
                  ],
                  if (willSwitch) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Activation retires the current index. Returning to its '
                      'model requires a compatible encoder and a fresh index '
                      'build. Transcripts and saved answers stay in the archive.',
                    ),
                  ],
                  if (embeddings.enabled) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Index coverage counts current source revisions. After '
                      'imports or corrections, build again to cover new material. '
                      'Exact-word and passage search stay available.',
                    ),
                  ],
                  if (!idle) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                    if (embeddings.building)
                      const Text('Pause takes effect after the current batch.'),
                  ],
                  if (embeddings.message case final message?) ...[
                    const SizedBox(height: 12),
                    Text(message),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: idle ? () => Navigator.pop(context) : null,
              child: const Text('Close'),
            ),
            if (embeddings.supported && !embeddings.enabled) ...[
              if (embeddings.installed)
                FilledButton(
                  onPressed: idle ? () => controller.enableEmbeddings() : null,
                  child: const Text('Enable installed E5'),
                )
              else
                FilledButton(
                  onPressed: idle
                      ? () async {
                          final path = await getDirectoryPath(
                            confirmButtonText: 'Import and enable',
                          );
                          if (!context.mounted || path == null) return;
                          await controller.enableEmbeddings(
                            cache: Directory(path),
                          );
                        }
                      : null,
                  child: const Text('Import offline cache'),
                ),
              if (embeddings.optedIn)
                TextButton(
                  onPressed: idle ? controller.disableEmbeddings : null,
                  child: const Text('Turn off'),
                ),
            ],
            if (embeddings.enabled && !embeddings.building)
              TextButton(
                onPressed: idle ? controller.disableEmbeddings : null,
                child: const Text('Turn off'),
              ),
            if (embeddings.building)
              TextButton(
                onPressed: controller.cancel,
                child: const Text('Pause after batch'),
              )
            else if (embeddings.canBuild)
              FilledButton(
                onPressed: idle ? controller.buildEmbeddings : null,
                child: Text(
                  target == null
                      ? 'Build E5 index'
                      : isStaging
                      ? 'Resume E5 build'
                      : 'Update E5 index',
                ),
              ),
            if (embeddings.canActivate)
              FilledButton(
                onPressed: idle ? controller.activateEmbeddings : null,
                child: Text(
                  willSwitch ? 'Switch to E5 index' : 'Activate E5 index',
                ),
              ),
          ],
        ),
      );
    },
  ),
);

String _coverage(IndexCoverage coverage) {
  final sources = '${coverage.indexed} of ${coverage.eligible} sources indexed';
  if (!coverage.chunkAware) return sources;
  return '$sources · ${coverage.indexedChunks} of ${coverage.plannedChunks} planned chunks';
}

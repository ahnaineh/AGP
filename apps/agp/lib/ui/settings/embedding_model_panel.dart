import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:flutter/material.dart';

import '../../desktop_embeddings.dart';
import '../theme/agp_theme_tokens.dart';

String _megabytes(int bytes) => '${(bytes / 1e6).round()} MB';

/// Picks the local embedding model, and downloads or deletes optional ones.
class EmbeddingModelPanel extends StatelessWidget {
  const EmbeddingModelPanel(this.embeddings, {super.key});

  final DesktopEmbeddings embeddings;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final target = embeddings.target;
    final rebuilding =
        embeddings.switching ||
        (target != null &&
            !target.complete &&
            target.generationId != embeddings.active?.generationId);
    final error = embeddings.downloadError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Semantic search runs on this computer. Switching models rebuilds '
          'the search index. Keyword search keeps working meanwhile.',
          style: theme.textTheme.bodySmall?.copyWith(color: tokens.textMuted),
        ),
        SizedBox(height: tokens.spaceSm),
        for (final model in EmbeddingModels.all) _ModelRow(embeddings, model),
        if (error != null) ...[
          SizedBox(height: tokens.spaceSm),
          Text(
            error,
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.danger),
          ),
        ],
        SizedBox(height: tokens.spaceMd),
        Text(
          embeddings.status,
          key: const ValueKey('embedding-index-status'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: tokens.textSecondary,
          ),
        ),
        if (embeddings.activeModel case final built?)
          Text(
            'Current index built with $built',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.textMuted),
          ),
        if (rebuilding) ...[
          SizedBox(height: tokens.spaceXs),
          LinearProgressIndicator(
            key: const ValueKey('embedding-rebuild-progress'),
            value: target == null || target.eligible == 0
                ? null
                : target.indexed / target.eligible,
            color: tokens.accent,
            backgroundColor: tokens.surfaceSubtle,
          ),
        ],
      ],
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow(this.embeddings, this.model);

  final DesktopEmbeddings embeddings;
  final EmbeddingModelProfile model;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final selected = embeddings.model.id == model.id;
    final downloaded = embeddings.isDownloaded(model);
    final downloading = embeddings.downloading?.id == model.id;
    final busy = embeddings.downloading != null;
    final partial = !downloaded && !downloading && embeddings.hasPartial(model);
    final selectable = downloaded && !selected && !embeddings.switching;
    final progress = downloading ? embeddings.downloadProgress : null;
    final state = model.bundled
        ? 'Built in'
        : downloading
        ? 'Downloading'
        : downloaded
        ? 'Downloaded'
        : partial
        ? 'Partly downloaded'
        : 'Not downloaded';
    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spaceXs),
      child: Material(
        color: selected ? tokens.surfaceSelected : tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        child: InkWell(
          key: ValueKey('embedding-model-${model.id}'),
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          hoverColor: tokens.surfaceHover,
          onTap: selectable ? () => embeddings.selectModel(model) : null,
          child: Padding(
            padding: EdgeInsets.all(tokens.spaceSm),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 18,
                  color: selected
                      ? tokens.accent
                      : (downloaded ? tokens.textSecondary : tokens.textMuted),
                ),
                SizedBox(width: tokens.spaceSm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        model.displayName,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${_megabytes(model.downloadBytes)} · $state · '
                        '${model.dimensions} dimensions',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                      if (progress != null) ...[
                        SizedBox(height: tokens.spaceXs),
                        LinearProgressIndicator(
                          value: progress.$2 == 0
                              ? null
                              : progress.$1 / progress.$2,
                          color: tokens.accent,
                          backgroundColor: tokens.surface,
                        ),
                        Text(
                          '${_megabytes(progress.$1)} of '
                          '${_megabytes(progress.$2)}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(width: tokens.spaceSm),
                if (downloading)
                  TextButton(
                    key: ValueKey('embedding-cancel-${model.id}'),
                    onPressed: embeddings.cancelDownload,
                    child: const Text('Cancel'),
                  )
                else if (!downloaded) ...[
                  if (partial)
                    IconButton(
                      key: ValueKey('embedding-discard-${model.id}'),
                      tooltip: 'Delete partial download',
                      onPressed: () => embeddings.deleteModel(model),
                      icon: Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: tokens.danger,
                      ),
                    ),
                  FilledButton.tonalIcon(
                    key: ValueKey('embedding-download-${model.id}'),
                    onPressed: busy
                        ? null
                        : () => embeddings.downloadModel(model),
                    icon: const Icon(Icons.download, size: 16),
                    label: Text(partial ? 'Resume' : 'Download'),
                  ),
                ] else if (!model.bundled)
                  TextButton.icon(
                    key: ValueKey('embedding-delete-${model.id}'),
                    onPressed: selected || embeddings.switching
                        ? null
                        : () => embeddings.deleteModel(model),
                    icon: Icon(
                      Icons.delete_outline,
                      size: 16,
                      color: selected ? null : tokens.danger,
                    ),
                    label: Text(
                      'Delete',
                      style: TextStyle(color: selected ? null : tokens.danger),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';

import 'ui/chat/answer_blocks.dart';

/// Renders a verified [AnswerPresentation] natively using AGP's composable
/// answer block system.
///
/// Host callbacks ([onOpenSource], [onCopy], [onFollowUp]) continue to re-verify
/// quotes and spans through `readSavedExcerpt` before acting.
class DesktopAnswerSurface extends StatelessWidget {
  const DesktopAnswerSurface({
    super.key,
    required this.presentation,
    required this.sourceLabel,
    required this.onOpenSource,
    required this.onCopy,
    required this.onFollowUp,
  });

  final AnswerPresentation presentation;
  final String Function(AnswerPresentationRow) sourceLabel;
  final ValueChanged<AnswerPresentationRow> onOpenSource;
  final ValueChanged<AnswerPresentationRow> onCopy;
  final ValueChanged<AnswerPresentationRow> onFollowUp;

  @override
  Widget build(BuildContext context) {
    final title = switch (presentation.kind) {
      AnswerPresentationKind.timeline => 'Dates mentioned',
      AnswerPresentationKind.table => 'Evidence table',
      AnswerPresentationKind.chart =>
        'Reported ${presentation.metric ?? 'values'}',
    };

    return PresentationBlockCard(
      kind: presentation.kind,
      title: title,
      rows: presentation.rows,
      sourceLabel: sourceLabel,
      onOpenSource: onOpenSource,
      onCopy: onCopy,
      onFollowUp: onFollowUp,
    );
  }
}

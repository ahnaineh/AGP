import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import '../../desktop_controller.dart';
import '../../desktop_evidence.dart';
import '../../desktop_meeting_picker.dart';
import '../theme/agp_theme_tokens.dart';

/// A verified quote ready to show under an answer.
@immutable
class _Quote {
  const _Quote({
    required this.ref,
    required this.text,
    this.speaker,
    this.meetingTitle,
    this.startMs,
    this.newerRevision = false,
  });

  final SourceRef ref;
  final String? text;
  final String? speaker;
  final String? meetingTitle;
  final int? startMs;
  final bool newerRevision;
}

/// A hover preview of one cited passage: who said it, in which meeting, when,
/// and the first lines of the exact words. Clicking the citation still opens
/// the full source.
///
/// The quote is re-read from the pinned source revision through
/// [readSavedExcerpt], the same read-only check the evidence panel uses. A
/// passage that can no longer be verified says so and never shows text.
class CitationQuotePreview extends StatefulWidget {
  const CitationQuotePreview({
    super.key,
    required this.controller,
    required this.source,
    this.number,
    this.width = 360,
  });

  final DesktopController controller;
  final SourceRef source;
  final int? number;
  final double width;

  @override
  State<CitationQuotePreview> createState() => _CitationQuotePreviewState();
}

class _CitationQuotePreviewState extends State<CitationQuotePreview> {
  late final Future<_Quote> _quote = _load();

  Future<_Quote> _load() async {
    final ref = widget.source;
    final memory = widget.controller.memory;
    try {
      final result = await readSavedExcerpt(memory, ref);
      final snapshot = await memory.readSource(
        ref.sourceId,
        revision: ref.revision,
      );
      final input = snapshot?.input;
      final meeting = input == null
          ? null
          : widget.controller.meetings
                .where((m) => m.id == input.meetingId)
                .firstOrNull;
      final names = input?.kind == SourceKind.transcript
          ? await memory.speakerNames(input?.meetingId)
          : const SpeakerNames.empty();
      final original = input?.speakerLabel;
      final text = result.excerpt.text.trim();
      return _Quote(
        ref: ref,
        text: names.transcript(input, text),
        speaker: original == null
            ? null
            : names.forSource(input).label(original),
        meetingTitle: meeting == null || !mounted
            ? null
            : meetingDisplayTitle(context, meeting),
        startMs: input?.startMs,
        newerRevision: result.newerRevision,
      );
    } on StateError {
      return _Quote(ref: ref, text: null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Container(
      width: widget.width,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: FutureBuilder<_Quote>(
        future: _quote,
        builder: (context, snapshot) {
          final quote = snapshot.data;
          if (quote == null) {
            return Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Checking the quote…',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.textMuted),
              ),
            );
          }
          return _QuoteCard(quote: quote, number: widget.number);
        },
      ),
    );
  }
}

class _QuoteCard extends StatelessWidget {
  const _QuoteCard({required this.quote, this.number});

  final _Quote quote;
  final int? number;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final text = quote.text;
    final available = text != null && text.isNotEmpty;
    final meta = [
      if (quote.speaker case final speaker? when speaker.isNotEmpty) speaker,
      ?quote.meetingTitle,
    ].join(' · ');
    final time = quote.startMs == null ? null : formatQuoteTime(quote.startMs!);

    return Container(
      decoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(color: tokens.citationText, width: 3),
        ),
      ),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 9, 10, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (number != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.citationBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$number',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.citationText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  meta.isEmpty ? 'Transcript' : meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (time != null) ...[
                const SizedBox(width: 8),
                Text(
                  time,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.citationText,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (available) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message:
                      'Exact words from the transcript, checked again just now',
                  child: Icon(
                    Icons.verified_outlined,
                    size: 15,
                    color: tokens.success,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          if (available)
            ..._quoteLines(text).map(
              (line) => Text(
                line,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textDirection: quoteDirection(line),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.textPrimary,
                  height: 1.5,
                ),
              ),
            )
          else
            Text(
              'This passage is no longer available.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
                fontStyle: FontStyle.italic,
              ),
            ),
          if (available) ...[
            const SizedBox(height: 6),
            Text(
              'Click to open the full source',
              style: theme.textTheme.labelSmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
          ],
          if (quote.newerRevision) ...[
            const SizedBox(height: 4),
            Text(
              'The transcript changed after this answer.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: tokens.warning,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Splits a quote into at most four lines, so each line can take its own
/// reading direction in mixed Arabic and English transcripts.
List<String> _quoteLines(String text) {
  final lines = [
    for (final line in text.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.length <= 4) return lines;
  return [...lines.take(3), '${lines[3]} …'];
}

/// Formats a transcript offset as `m:ss` or `h:mm:ss`.
String formatQuoteTime(int ms) {
  final total = ms ~/ 1000;
  final h = total ~/ 3600, m = (total % 3600) ~/ 60, s = total % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

final _rtlStrong = RegExp(r'[֐-ࣿיִ-﷿ﹰ-﻿]');
final _ltrStrong = RegExp(r'[A-Za-zÀ-ɏ]');

/// Direction of the first strong character, so Arabic quotes read right to
/// left and English ones left to right.
TextDirection quoteDirection(String text) {
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    if (_rtlStrong.hasMatch(char)) return TextDirection.rtl;
    if (_ltrStrong.hasMatch(char)) return TextDirection.ltr;
  }
  return TextDirection.ltr;
}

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

/// Shows the exact cited words under an answer, so people can check the
/// answer without opening the Sources panel.
///
/// Every quote is re-read from the pinned source revision through
/// [readSavedExcerpt], the same read-only check the evidence panel uses. A
/// passage that can no longer be verified says so and never shows text.
class AnswerQuoteCards extends StatefulWidget {
  const AnswerQuoteCards({
    super.key,
    required this.controller,
    required this.sources,
    required this.onOpen,
    this.citationNumber,
    this.maxCards = 3,
  });

  final DesktopController controller;

  /// Excerpt citations in answer order. Whole-transcript citations are skipped.
  final List<SourceRef> sources;
  final void Function(SourceRef ref) onOpen;
  final int? Function(SourceRef ref)? citationNumber;
  final int maxCards;

  @override
  State<AnswerQuoteCards> createState() => _AnswerQuoteCardsState();
}

class _AnswerQuoteCardsState extends State<AnswerQuoteCards> {
  late Future<List<_Quote>> _quotes;

  List<SourceRef> get _excerpts => widget.sources
      .where((ref) => ref.startUtf16 != null)
      .take(widget.maxCards)
      .toList();

  @override
  void initState() {
    super.initState();
    _quotes = _load();
  }

  @override
  void didUpdateWidget(covariant AnswerQuoteCards oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_sameRefs(oldWidget.sources, widget.sources)) _quotes = _load();
  }

  static bool _sameRefs(List<SourceRef> a, List<SourceRef> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<List<_Quote>> _load() async {
    final memory = widget.controller.memory;
    final out = <_Quote>[];
    for (final ref in _excerpts) {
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
        out.add(
          _Quote(
            ref: ref,
            text: result.excerpt.text.trim(),
            speaker: input?.speakerLabel,
            meetingTitle: meeting == null || !mounted
                ? null
                : meetingDisplayTitle(context, meeting),
            startMs: input?.startMs,
            newerRevision: result.newerRevision,
          ),
        );
      } on StateError {
        out.add(_Quote(ref: ref, text: null));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (_excerpts.isEmpty) return const SizedBox.shrink();
    final extra =
        widget.sources.where((ref) => ref.startUtf16 != null).length -
        _excerpts.length;
    return FutureBuilder<List<_Quote>>(
      future: _quotes,
      builder: (context, snapshot) {
        final quotes = snapshot.data;
        if (quotes == null) return const SizedBox.shrink();
        final reduceMotion =
            MediaQuery.maybeDisableAnimationsOf(context) ?? false;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, quote) in quotes.indexed)
              _Entrance(
                key: ValueKey(quote.ref),
                delay: reduceMotion
                    ? Duration.zero
                    : Duration(milliseconds: 70 * i),
                enabled: !reduceMotion,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _QuoteCard(
                    quote: quote,
                    number: widget.citationNumber?.call(quote.ref),
                    onOpen: () => widget.onOpen(quote.ref),
                  ),
                ),
              ),
            if (extra > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(
                  '+$extra more in Sources',
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: AgpThemeTokens.of(context).textMuted),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _QuoteCard extends StatelessWidget {
  const _QuoteCard({required this.quote, required this.onOpen, this.number});

  final _Quote quote;
  final int? number;
  final VoidCallback onOpen;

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

    return Semantics(
      button: available,
      label: available
          ? 'Quote${number == null ? '' : ' $number'}${meta.isEmpty ? '' : ', $meta'}. Open source'
          : 'Quote no longer available',
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: available ? onOpen : null,
          hoverColor: tokens.surfaceHover,
          child: Container(
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(color: tokens.citationText, width: 3),
              ),
            ),
            padding: const EdgeInsetsDirectional.fromSTEB(12, 9, 10, 10),
            child: Column(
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
                        message: 'Exact words from the transcript, checked again just now',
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
          ),
        ),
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

/// Fades and lifts its child in once, after [delay].
class _Entrance extends StatefulWidget {
  const _Entrance({
    super.key,
    required this.child,
    required this.delay,
    required this.enabled,
  });

  final Widget child;
  final Duration delay;
  final bool enabled;

  @override
  State<_Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<_Entrance>
    with SingleTickerProviderStateMixin {
  static const _run = Duration(milliseconds: 220);

  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.delay + _run,
    value: widget.enabled ? 0 : 1,
  );

  late final Animation<double> _curve = CurvedAnimation(
    parent: _c,
    curve: Interval(
      widget.delay.inMicroseconds / (widget.delay + _run).inMicroseconds,
      1,
      curve: Curves.easeOutCubic,
    ),
  );

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.08),
          end: Offset.zero,
        ).animate(_curve),
        child: widget.child,
      ),
    );
  }
}

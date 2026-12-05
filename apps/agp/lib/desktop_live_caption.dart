import 'dart:async';

import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'desktop_speech_run.dart';
import 'ui/theme/agp_theme_tokens.dart';

final _letter = RegExp(r'\p{L}', unicode: true);
// Tatweel (U+0640) belongs to the Common script but only appears in Arabic.
final _rtlLetter = RegExp(
  r'[\u0640\p{Script=Arabic}\p{Script=Hebrew}\p{Script=Syriac}\p{Script=Thaana}\p{Script=Nko}]',
  unicode: true,
);
final _arabicDigit = RegExp('[٠-٩۰-۹]');

/// The direction of [text], taken from its first letter.
///
/// Arabic lines that contain English words read right to left, and English
/// lines that contain Arabic words read left to right. A line of only
/// Arabic-Indic digits reads right to left.
TextDirection captionDirection(String text) {
  if (_letter.firstMatch(text) case final letter?) {
    return _rtlLetter.hasMatch(letter[0]!)
        ? TextDirection.rtl
        : TextDirection.ltr;
  }
  return _arabicDigit.hasMatch(text) ? TextDirection.rtl : TextDirection.ltr;
}

/// Who spoke [turn]. Speaker numbers restart for each route, resume and
/// provider connection, so the label names all three.
String liveCaptionSpeaker(
  FinalizedSpeechTurn turn, {
  SpeakerNames names = const SpeakerNames.empty(),
}) => [
  speechRouteName(turn.track),
  names.forTrack(turn.track).label(turn.speaker),
  if (turn.epoch != 'initial') speechEpochName(turn.epoch),
  if (turn.connection > 1) 'Connection ${turn.connection}',
].join(' · ');

/// When announcements are on, screen readers hear at most one new final
/// line per interval.
const liveCaptionAnnounceInterval = Duration(seconds: 5);

/// Keeps opt-in announcements running while the user works in another tab.
class LiveCaptionAnnouncements extends StatefulWidget {
  const LiveCaptionAnnouncements({
    super.key,
    required this.captions,
    required this.enabled,
    this.speakerNames,
  });

  final LiveCaptions captions;
  final bool enabled;
  final Future<SpeakerNames> Function(String)? speakerNames;

  @override
  State<LiveCaptionAnnouncements> createState() =>
      _LiveCaptionAnnouncementsState();
}

class _LiveCaptionAnnouncementsState extends State<LiveCaptionAnnouncements> {
  int _heard = 0;
  Timer? _quiet;

  @override
  void initState() {
    super.initState();
    _heard = widget.captions.finalCount;
  }

  @override
  void didUpdateWidget(LiveCaptionAnnouncements oldWidget) {
    super.didUpdateWidget(oldWidget);
    _announce();
  }

  void _announce() {
    final captions = widget.captions;
    if (!widget.enabled) {
      _heard = captions.finalCount;
      return;
    }
    final line = captions.newestFinal;
    if (_quiet != null || line == null || captions.finalCount == _heard) {
      return;
    }
    _heard = captions.finalCount;
    unawaited(_announceLine(line));
    _quiet = Timer(liveCaptionAnnounceInterval, () {
      _quiet = null;
      _announce();
    });
  }

  Future<void> _announceLine(LiveCaptionLine line) async {
    final names =
        await widget.speakerNames?.call(line.turn.meetingId) ??
        const SpeakerNames.empty();
    if (!mounted || !widget.enabled) return;
    await SemanticsService.sendAnnouncement(
      View.of(context),
      '${liveCaptionSpeaker(line.turn, names: names)}: ${line.turn.text}',
      captionDirection(line.turn.text),
    );
  }

  @override
  void dispose() {
    _quiet?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Shows provider results in the recording meeting's Transcript tab.
class LiveTranscriptPanel extends StatefulWidget {
  const LiveTranscriptPanel({
    super.key,
    required this.captions,
    this.speakerNames = const SpeakerNames.empty(),
    this.status,
    this.announce = false,
    this.onAnnounceChanged,
    this.open = true,
    this.onOpenChanged,
  });

  final LiveCaptions captions;
  final String? status;
  final SpeakerNames speakerNames;
  final bool announce;
  final ValueChanged<bool>? onAnnounceChanged;
  final bool open;
  final ValueChanged<bool>? onOpenChanged;

  @override
  State<LiveTranscriptPanel> createState() => _LiveTranscriptPanelState();
}

class _LiveTranscriptPanelState extends State<LiveTranscriptPanel> {
  bool _details = false;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final paragraphs = _captionParagraphs(widget.captions.lines);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Material(
        color: tokens.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            tokens.spaceMd,
            tokens.spaceXs,
            tokens.spaceMd,
            tokens.spaceMd,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.subtitles_outlined,
                    size: 16,
                    color: tokens.accent,
                  ),
                  SizedBox(width: tokens.spaceSm),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        'Live transcript',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  if (widget.open && paragraphs.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() => _details = !_details),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(_details ? 'Hide details' : 'Details'),
                    ),
                  if (widget.onAnnounceChanged case final changed?)
                    IconButton(
                      isSelected: widget.announce,
                      tooltip: widget.announce
                          ? 'Stop reading new lines aloud'
                          : 'Read new lines aloud. Screen-reader speech can be recorded with system audio.',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => changed(!widget.announce),
                      icon: Icon(
                        Icons.voice_over_off_outlined,
                        size: 18,
                        color: tokens.textSecondary,
                      ),
                      selectedIcon: Icon(
                        Icons.record_voice_over_outlined,
                        size: 18,
                        color: tokens.accent,
                      ),
                    ),
                  if (widget.onOpenChanged case final changeOpen?)
                    IconButton(
                      tooltip: widget.open
                          ? 'Hide live transcript'
                          : 'Show live transcript',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => changeOpen(!widget.open),
                      icon: Icon(
                        widget.open
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 18,
                        color: tokens.textSecondary,
                      ),
                    ),
                ],
              ),
              Text(
                widget.status ??
                    'Live results may change before the transcript is saved.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
              if (widget.open) ...[
                SizedBox(height: tokens.spaceSm),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 264),
                  child: paragraphs.isEmpty
                      ? Text(
                          'Waiting for speech…',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        )
                      : ListView.builder(
                          primary: false,
                          reverse: true,
                          shrinkWrap: true,
                          itemCount: paragraphs.length,
                          itemBuilder: (context, index) => _CaptionParagraph(
                            paragraphs[paragraphs.length - 1 - index],
                            showDetails: _details,
                            names: widget.speakerNames,
                          ),
                        ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Group on the capture clock, with the same pause threshold used by the
/// speech pipeline. A resume or reconnect has a new speaker scope.
List<List<LiveCaptionLine>> _captionParagraphs(List<LiveCaptionLine> lines) {
  final paragraphs = <List<LiveCaptionLine>>[];
  LiveCaptionLine? previous;
  for (final line in lines) {
    final turn = line.turn;
    final last = previous?.turn;
    if (last == null ||
        last.meetingId != turn.meetingId ||
        last.track != turn.track ||
        last.epoch != turn.epoch ||
        last.connection != turn.connection ||
        last.speaker != turn.speaker ||
        turn.startMs < last.startMs ||
        turn.startMs - last.endMs > speechTurnPause.inMilliseconds) {
      paragraphs.add([]);
    }
    paragraphs.last.add(line);
    previous = line;
  }
  return paragraphs;
}

class _CaptionParagraph extends StatelessWidget {
  const _CaptionParagraph(
    this.lines, {
    required this.showDetails,
    required this.names,
  });

  final List<LiveCaptionLine> lines;
  final bool showDetails;
  final SpeakerNames names;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final first = lines.first.turn;
    final speaker = showDetails
        ? liveCaptionSpeaker(first, names: names)
        : names.forTrack(first.track).label(first.speaker);
    final text = lines.map((line) => line.turn.text).join(' ');
    final direction = captionDirection(text);
    return Semantics(
      label: '$speaker: $text${lines.last.interim ? ' (not final)' : ''}',
      textDirection: direction,
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.only(bottom: tokens.spaceSm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              speaker,
              style: theme.textTheme.labelSmall?.copyWith(
                color: tokens.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text.rich(
              TextSpan(
                children: [
                  for (final (index, line) in lines.indexed)
                    TextSpan(
                      text: "${index == 0 ? '' : ' '}${line.turn.text}",
                      style: line.interim
                          ? TextStyle(
                              color: tokens.textSecondary,
                              fontStyle: FontStyle.italic,
                            )
                          : null,
                    ),
                ],
              ),
              textDirection: direction,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: tokens.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

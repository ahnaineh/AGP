import 'dart:async';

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
String liveCaptionSpeaker(FinalizedSpeechTurn turn) => [
  speechRouteName(turn.track),
  turn.speaker,
  if (turn.epoch != 'initial') speechEpochName(turn.epoch),
  if (turn.connection > 1) 'Connection ${turn.connection}',
].join(' · ');

/// When announcements are on, screen readers hear at most one new final
/// line per interval.
const liveCaptionAnnounceInterval = Duration(seconds: 5);

/// Shows the live transcript while a meeting is recorded.
class LiveTranscriptPanel extends StatefulWidget {
  const LiveTranscriptPanel({
    super.key,
    required this.captions,
    this.status,
    this.announce = false,
    this.onAnnounceChanged,
  });

  final LiveCaptions captions;

  /// The transcription state, such as connecting or a reconnect gap.
  final String? status;

  /// Whether new final lines are read aloud by the screen reader. It is off
  /// by default: on Windows, system-audio capture records the screen
  /// reader's voice like any other sound on the output device.
  final bool announce;
  final ValueChanged<bool>? onAnnounceChanged;

  @override
  State<LiveTranscriptPanel> createState() => _LiveTranscriptPanelState();
}

class _LiveTranscriptPanelState extends State<LiveTranscriptPanel> {
  bool _open = true;
  int _heard = 0;
  Timer? _quiet;

  bool get _announcing => widget.announce && _open;

  @override
  void initState() {
    super.initState();
    _heard = widget.captions.finalCount;
  }

  @override
  void didUpdateWidget(LiveTranscriptPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _announce();
  }

  void _announce() {
    final captions = widget.captions;
    // Lines that arrive while announcements are off are never read later.
    if (!_announcing) _heard = captions.finalCount;
    final line = captions.newestFinal;
    if (!mounted ||
        _quiet != null ||
        line == null ||
        captions.finalCount == _heard) {
      return;
    }
    _heard = captions.finalCount;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        '${liveCaptionSpeaker(line.turn)}: ${line.turn.text}',
        captionDirection(line.turn.text),
      ),
    );
    _quiet = Timer(liveCaptionAnnounceInterval, () {
      _quiet = null;
      _announce();
    });
  }

  @override
  void dispose() {
    _quiet?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final lines = widget.captions.lines;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Material(
        color: tokens.surfaceElevated,
        shape: Border(bottom: BorderSide(color: tokens.borderSubtle)),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            tokens.spaceLg,
            tokens.spaceXs,
            tokens.spaceSm,
            tokens.spaceSm,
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
                  Semantics(
                    header: true,
                    child: Text(
                      'Live transcript',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SizedBox(width: tokens.spaceSm),
                  Expanded(
                    child: Text(
                      widget.status ?? 'Results may be revised. The saved transcript is the record.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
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
                  IconButton(
                    tooltip: _open
                        ? 'Hide live transcript'
                        : 'Show live transcript',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _open = !_open;
                      _announce();
                    }),
                    icon: Icon(
                      _open
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
              if (_open)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 148),
                  child: lines.isEmpty
                      ? Text(
                          'Waiting for speech…',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        )
                      : ListView.builder(
                          reverse: true,
                          shrinkWrap: true,
                          itemCount: lines.length,
                          itemBuilder: (context, index) {
                            final at = lines.length - 1 - index;
                            final speaker = liveCaptionSpeaker(lines[at].turn);
                            return _CaptionLine(
                              lines[at],
                              speaker: speaker,
                              showSpeaker:
                                  at == 0 ||
                                  liveCaptionSpeaker(lines[at - 1].turn) !=
                                      speaker,
                            );
                          },
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CaptionLine extends StatelessWidget {
  const _CaptionLine(
    this.line, {
    required this.speaker,
    required this.showSpeaker,
  });

  final LiveCaptionLine line;
  final String speaker;
  final bool showSpeaker;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final text = line.turn.text;
    final direction = captionDirection(text);
    return Semantics(
      label: '$speaker: $text${line.interim ? ' (not final)' : ''}',
      textDirection: direction,
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.only(top: showSpeaker ? tokens.spaceSm : 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showSpeaker)
              Text(
                speaker,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            Text(
              text,
              textDirection: direction,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: line.interim ? tokens.textSecondary : tokens.textPrimary,
                fontStyle: line.interim ? FontStyle.italic : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_meeting_picker.dart' show meetingDisplayTitle;
import 'desktop_speech_run.dart' show speechSource;
import 'ui/find/find_palette.dart';

/// Meetings as palette rows, newest first.
List<FindItem> findMeetingItems(
  BuildContext context,
  Iterable<Meeting> meetings, {
  required FutureOr<void> Function(String meetingId) onOpen,
}) {
  final localizations = MaterialLocalizations.of(context);
  final sorted = meetings.toList()
    ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  return [
    for (final meeting in sorted)
      FindItem(
        group: FindGroup.meetings,
        title: meetingDisplayTitle(context, meeting).trim().isEmpty
            ? 'Untitled meeting'
            : meetingDisplayTitle(context, meeting).trim(),
        subtitle: localizations.formatMediumDate(meeting.startedAt.toLocal()),
        icon: Icons.calendar_today_outlined,
        onSelected: () => onOpen(meeting.id),
      ),
  ];
}

/// Transcript matches as palette rows, labelled by meeting and speaker.
List<FindItem> findTranscriptItems(
  BuildContext context,
  List<SourceSnapshot> hits,
  Iterable<Meeting> meetings,
  String query, {
  required FutureOr<void> Function(String meetingId, SourceRef ref) onOpen,
  Map<String, SpeakerNames> speakerNames = const {},
}) {
  final byId = {for (final meeting in meetings) meeting.id: meeting};
  return [
    for (final hit in hits)
      if (hit.input.meetingId case final meetingId?)
        FindItem(
          group: FindGroup.transcripts,
          title: switch (byId[meetingId]) {
            final meeting? => meetingDisplayTitle(context, meeting),
            null => meetingId,
          },
          subtitle: findExcerpt(
            speakerNames[meetingId]?.transcript(hit.input, hit.input.content) ??
                hit.input.content,
            query,
          ),
          detail: switch (speechSource(hit.input)) {
            final speech? =>
              '${speakerNames[meetingId]?.forSource(hit.input).label(speech.speaker) ?? speech.speaker} · ${speech.time}',
            null => switch (hit.input.speakerLabel) {
              final label? =>
                speakerNames[meetingId]?.forSource(hit.input).label(label) ??
                    label,
              _ => null,
            },
          },
          icon: Icons.format_quote_outlined,
          onSelected: () => onOpen(
            meetingId,
            SourceRef(
              sourceId: hit.input.sourceId,
              revision: hit.input.revision,
            ),
          ),
        ),
  ];
}

/// Chat questions as palette rows, newest first. Answers are searchable too.
List<FindItem> findChatItems(
  List<SavedTurn> turns, {
  required FutureOr<void> Function(String runId) onOpen,
}) {
  return [
    for (final turn in turns.reversed)
      if (turn.question.trim().isNotEmpty)
        FindItem(
          group: FindGroup.chats,
          title: turn.question.trim(),
          subtitle: switch (_answerText(turn)) {
            final answer? => findExcerpt(answer, ''),
            null => null,
          },
          icon: Icons.chat_bubble_outline,
          onSelected: () => onOpen(turn.runId),
        ),
  ];
}

String? _answerText(SavedTurn turn) {
  try {
    final text = turn.citationView.text?.trim();
    return text == null || text.isEmpty ? null : text;
  } catch (_) {
    return null;
  }
}

/// App actions and navigation offered by the palette.
///
/// Each callback that is null hides its action.
List<FindItem> findActionItems({
  required TargetPlatform platform,
  VoidCallback? newChat,
  VoidCallback? openChat,
  VoidCallback? openMeetings,
  VoidCallback? openMemory,
  VoidCallback? openSettings,
  VoidCallback? openConnections,
  VoidCallback? showBookmarks,
  ThemeMode themeMode = ThemeMode.system,
  ValueChanged<ThemeMode>? setThemeMode,
  FutureOr<void> Function()? startRecording,
  bool canStartRecording = true,
  FutureOr<void> Function()? stopRecording,
  FutureOr<void> Function()? importText,
  FutureOr<void> Function()? meetingRecords,
  FutureOr<void> Function()? transcribe,
  bool canTranscribe = true,
  FutureOr<void> Function()? headsUp,
}) {
  final mod = platform == TargetPlatform.macOS ? '⌘' : 'Ctrl+';
  final nextTheme = switch (themeMode) {
    ThemeMode.system => ThemeMode.light,
    ThemeMode.light => ThemeMode.dark,
    ThemeMode.dark => ThemeMode.system,
  };
  String themeName(ThemeMode mode) => switch (mode) {
    ThemeMode.system => 'System',
    ThemeMode.light => 'Light',
    ThemeMode.dark => 'Dark',
  };
  return [
    if (newChat != null)
      FindItem(
        group: FindGroup.actions,
        title: 'New chat',
        subtitle: 'Ask Duo a new question',
        icon: Icons.add_comment_outlined,
        keywords: const ['ask', 'question', 'compose'],
        onSelected: newChat,
      ),
    if (startRecording != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Start recording',
        icon: Icons.fiber_manual_record_outlined,
        keywords: const ['record', 'capture', 'meeting', 'audio'],
        enabled: canStartRecording,
        onSelected: startRecording,
      ),
    if (stopRecording != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Stop recording',
        icon: Icons.stop_circle_outlined,
        keywords: const ['record', 'end', 'finish'],
        onSelected: stopRecording,
      ),
    if (openChat != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Go to Ask',
        icon: Icons.chat_bubble_outline_rounded,
        shortcut: '${mod}1',
        keywords: const ['chat', 'conversation'],
        onSelected: openChat,
      ),
    if (openMeetings != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Go to Meetings',
        icon: Icons.calendar_today_outlined,
        shortcut: '${mod}2',
        keywords: const ['library'],
        onSelected: openMeetings,
      ),
    if (openMemory != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Go to Memory',
        icon: Icons.auto_awesome_outlined,
        shortcut: '${mod}3',
        keywords: const ['personal', 'remember'],
        onSelected: openMemory,
      ),
    if (openSettings != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Open Settings',
        icon: Icons.tune_rounded,
        shortcut: '$mod,',
        keywords: const ['preferences', 'appearance', 'theme', 'options'],
        onSelected: openSettings,
      ),
    if (openConnections != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Open Connections',
        subtitle: 'Models, keys and transcription',
        icon: Icons.hub_outlined,
        keywords: const ['api', 'key', 'provider', 'model', 'openrouter'],
        onSelected: openConnections,
      ),
    if (showBookmarks != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Show bookmarked answers',
        icon: Icons.bookmark_border_rounded,
        keywords: const ['saved', 'bookmarks'],
        onSelected: showBookmarks,
      ),
    if (setThemeMode != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Switch theme',
        subtitle:
            'Now ${themeName(themeMode)}. Switches to ${themeName(nextTheme)}.',
        icon: Icons.contrast_rounded,
        keywords: const ['appearance', 'dark', 'light', 'mode', 'colors'],
        onSelected: () => setThemeMode(nextTheme),
      ),
    if (importText != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Import a meeting',
        subtitle: 'Transcript, subtitles, audio or video',
        icon: Icons.upload_file_outlined,
        keywords: const [
          'import',
          'paste',
          'transcript',
          'subtitles',
          'srt',
          'vtt',
          'audio',
          'video',
          'mp3',
          'mp4',
        ],
        onSelected: importText,
      ),
    if (transcribe != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Transcribe a saved recording',
        icon: Icons.subtitles_outlined,
        keywords: const ['speech', 'audio', 'retry', 'transcription'],
        enabled: canTranscribe,
        onSelected: transcribe,
      ),
    if (meetingRecords != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Meeting records',
        subtitle: 'Organize meetings and their recordings',
        icon: Icons.video_library_outlined,
        keywords: const ['recordings', 'media', 'organize', 'files'],
        onSelected: meetingRecords,
      ),
    if (headsUp != null)
      FindItem(
        group: FindGroup.actions,
        title: 'Meeting heads-up',
        icon: Icons.flag_outlined,
        keywords: const ['follow-ups', 'actions', 'decisions'],
        onSelected: headsUp,
      ),
  ];
}

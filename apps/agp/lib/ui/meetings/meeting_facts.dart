import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import '../theme/agp_theme_tokens.dart';

/// Light facts about a meeting, read from transcript sources that are
/// already loaded. Nothing here is persisted.
@immutable
class MeetingFacts {
  const MeetingFacts({
    required this.segments,
    this.durationMs,
    this.speakers = 0,
    this.languages = const [],
  });

  /// Reads duration, speakers and languages from [rows] in one pass.
  factory MeetingFacts.from(Iterable<SourceSnapshot> rows) {
    int? start;
    int? end;
    var segments = 0;
    final speakers = <String>{};
    final codes = <String>{};
    var arabic = false;
    var latin = false;
    for (final row in rows) {
      final input = row.input;
      segments++;
      if (input.startMs case final s? when start == null || s < start) {
        start = s;
      }
      if (input.endMs case final e? when end == null || e > end) end = e;
      if (input.speakerLabel case final label? when label.trim().isNotEmpty) {
        speakers.add(label.trim());
      }
      for (final code in input.passageLanguages) {
        final short = code.split(RegExp('[-_]')).first.toLowerCase();
        if (short.isNotEmpty) codes.add(short);
      }
      // Imported text often names speakers at line starts ("Rana: …").
      // Read a bounded number of lines so long transcripts stay cheap.
      var lines = 0;
      for (final line in input.content.split('\n')) {
        if (++lines > 400) break;
        final turn = splitSpeakerLine(line);
        if (input.speakerLabel == null && turn.speaker != null) {
          speakers.add(turn.speaker!);
        }
        if (!arabic && hasArabicScript(turn.text)) arabic = true;
        if (!latin && _latinWord.hasMatch(turn.text)) latin = true;
      }
    }
    if (codes.isEmpty) {
      if (arabic) codes.add('ar');
      if (latin) codes.add('en');
    }
    final ordered = codes.toList()
      ..sort((a, b) {
        int rank(String c) => c == 'ar' ? 0 : (c == 'en' ? 1 : 2);
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.compareTo(b);
      });
    return MeetingFacts(
      segments: segments,
      durationMs: start != null && end != null && end > start
          ? end - start
          : null,
      speakers: speakers.length,
      languages: List.unmodifiable(ordered),
    );
  }

  final int segments;
  final int? durationMs;
  final int speakers;

  /// Lower-case language codes, Arabic first.
  final List<String> languages;

  /// "32 min", "45 s" or "1 h 5 min"; null when unknown.
  String? get durationLabel {
    final ms = durationMs;
    if (ms == null) return null;
    final seconds = (ms / 1000).round();
    if (seconds < 60) return '$seconds s';
    final minutes = (seconds / 60).round();
    if (minutes < 60) return '$minutes min';
    final rest = minutes % 60;
    return rest == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h $rest min';
  }

  /// "3 speakers" when speakers are known, else "4 segments".
  String? get peopleLabel {
    if (speakers > 0) {
      return '$speakers ${speakers == 1 ? 'speaker' : 'speakers'}';
    }
    if (segments > 0) {
      return '$segments ${segments == 1 ? 'segment' : 'segments'}';
    }
    return null;
  }

  /// "العربية + English".
  String? get languageLabel =>
      languages.isEmpty ? null : languages.map(languageName).join(' + ');
}

final _arabicScript = RegExp(
  '[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
);
final _latinWord = RegExp('[A-Za-z]{2,}');
final _strong = RegExp(
  '[A-Za-z\u00C0-\u024F\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]',
);
final _speakerPrefix = RegExp(r'^\s*([^\s:\d][^:\n]{0,30}?):\s+(?=\S)');

/// Whether [text] contains Arabic letters.
bool hasArabicScript(String text) => _arabicScript.hasMatch(text);

/// Reading direction from the first strong letter, as in the Unicode bidi
/// rules. Text with no letters reads left to right.
TextDirection paragraphDirection(String text) {
  final first = _strong.firstMatch(text)?.group(0);
  if (first == null) return TextDirection.ltr;
  final unit = first.codeUnitAt(0);
  return unit >= 0x0590 ? TextDirection.rtl : TextDirection.ltr;
}

/// Splits "Rana: hello" into a speaker and the spoken text. Lines without a
/// short leading name return the whole line as text.
({String? speaker, String text}) splitSpeakerLine(String line) {
  final match = _speakerPrefix.firstMatch(line);
  if (match == null) return (speaker: null, text: line);
  final name = match.group(1)!.trim();
  if (name.split(RegExp(r'\s+')).length > 3 || name.contains('://')) {
    return (speaker: null, text: line);
  }
  return (speaker: name, text: line.substring(match.end));
}

/// Short badge text for a language code: "AR", "EN".
String languageBadge(String code) => code.toUpperCase();

/// Display name for a language code.
String languageName(String code) => switch (code) {
  'ar' => 'العربية',
  'en' => 'English',
  'fr' => 'Français',
  _ => code.toUpperCase(),
};

/// The library's compact status for a meeting, or null when its transcript
/// is simply ready.
enum MeetingRowStatus {
  recording('Recording'),
  paused('Paused'),
  starting('Starting…'),
  pausing('Pausing…'),
  resuming('Resuming…'),
  stopping('Stopping…'),
  transcribing('Transcribing'),
  needsRetry('Needs retry'),
  notTranscribed('Not transcribed'),
  imported('Imported');

  const MeetingRowStatus(this.label);
  final String label;

  /// Maps the library's detailed recording status text to a chip. A null
  /// [status] means the meeting has no recording, so it was imported.
  static MeetingRowStatus? fromRecordingStatus(String? status) =>
      switch (status) {
        null => MeetingRowStatus.imported,
        'Recording' => MeetingRowStatus.recording,
        'Paused' => MeetingRowStatus.paused,
        'Starting…' => MeetingRowStatus.starting,
        'Pausing…' => MeetingRowStatus.pausing,
        'Resuming…' => MeetingRowStatus.resuming,
        'Stopping…' => MeetingRowStatus.stopping,
        'Transcribing' => MeetingRowStatus.transcribing,
        'Recording saved' => MeetingRowStatus.notTranscribed,
        'Transcript ready' || 'Transcript ready with gaps' => null,
        _ => MeetingRowStatus.needsRetry,
      };

  /// Foreground and background colours for the chip.
  (Color, Color) colors(AgpThemeTokens tokens) => switch (this) {
    MeetingRowStatus.recording => (tokens.recording, tokens.recordingSoft),
    MeetingRowStatus.paused => (tokens.warning, tokens.warningSoft),
    MeetingRowStatus.starting ||
    MeetingRowStatus.pausing ||
    MeetingRowStatus.resuming ||
    MeetingRowStatus.stopping ||
    MeetingRowStatus.transcribing => (tokens.info, tokens.infoSoft),
    MeetingRowStatus.needsRetry => (tokens.warning, tokens.warningSoft),
    MeetingRowStatus.notTranscribed ||
    MeetingRowStatus.imported => (tokens.textSecondary, tokens.surfaceSubtle),
  };
}

/// Library quick filters. They combine with the title search.
enum MeetingFilter {
  all('All'),
  thisWeek('This week'),
  recorded('Recorded'),
  imported('Imported'),
  needsAttention('Needs attention');

  const MeetingFilter(this.label);
  final String label;
}

/// The first day of the week holding [now], at local midnight.
DateTime startOfWeek(DateTime now, MaterialLocalizations localizations) {
  final today = DateTime(now.year, now.month, now.day);
  // DateTime.weekday: Monday = 1 … Sunday = 7. firstDayOfWeekIndex: Sunday = 0.
  final first = localizations.firstDayOfWeekIndex;
  final offset = (today.weekday % 7 - first) % 7;
  return today.subtract(Duration(days: offset));
}

/// Date group header for a meeting started at [startedAt] (local time).
String meetingDateGroup(
  DateTime startedAt,
  DateTime now,
  MaterialLocalizations localizations,
) {
  final local = startedAt.toLocal();
  final day = DateTime(local.year, local.month, local.day);
  final today = DateTime(now.year, now.month, now.day);
  if (day == today) return 'Today';
  if (day == today.subtract(const Duration(days: 1))) return 'Yesterday';
  final weekStart = startOfWeek(now, localizations);
  if (!day.isBefore(weekStart) && day.isBefore(today)) return 'This week';
  return local.year == now.year
      ? _monthName(local.month)
      : '${_monthName(local.month)} ${local.year}';
}

String _monthName(int month) => const [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
][month - 1];

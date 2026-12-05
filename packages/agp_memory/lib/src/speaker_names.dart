import 'models.dart';

const importedTranscriptTrack = 'imported';

/// The track is stable across capture epochs and transcript revisions.
(String, String) transcriptTrack(String sourceId, String? meetingId) {
  final prefix = 'asr/$meetingId/';
  if (meetingId != null && sourceId.startsWith(prefix)) {
    final parts = sourceId.substring(prefix.length).split('/');
    if (parts.length >= 2) return (parts[0], parts[1]);
  }
  return (importedTranscriptTrack, 'initial');
}

/// Legacy timed transcript sources may store the speaker in a line prefix.
bool hasInlineSpeakerLabels(SourceInput source) =>
    source.kind == SourceKind.transcript &&
    source.speakerLabel == null &&
    source.startMs != null &&
    source.wordTimings.isEmpty &&
    transcriptTrack(source.sourceId, source.meetingId).$1 ==
        importedTranscriptTrack;

/// Display names for one meeting, scoped to the track that assigned the label.
class SpeakerNames {
  SpeakerNames(Map<String, Map<String, String>> tracks)
    : _tracks = Map.unmodifiable({
        for (final entry in tracks.entries)
          entry.key: SpeakerLabels._(Map.unmodifiable(entry.value)),
      });
  const SpeakerNames.empty() : _tracks = const {};

  final Map<String, SpeakerLabels> _tracks;

  bool get isEmpty => _tracks.isEmpty;

  SpeakerLabels forTrack(String track) =>
      _tracks[track] ?? const SpeakerLabels.empty();

  SpeakerLabels forSource(SourceInput? source) =>
      source != null &&
          source.kind == SourceKind.transcript &&
          (source.speakerLabel != null || hasInlineSpeakerLabels(source))
      ? forTrack(transcriptTrack(source.sourceId, source.meetingId).$1)
      : const SpeakerLabels.empty();

  String transcript(SourceInput? source, String text) =>
      source != null && hasInlineSpeakerLabels(source)
      ? forSource(source).transcript(text)
      : text;

  static String key(String label) => label.trim().toLowerCase();

  static String validate(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed.runes.length > 80 ||
        name.runes.any((r) => r < 32 || (r >= 127 && r <= 159))) {
      throw ArgumentError(
        'Enter a name from 1 to 80 characters without control characters.',
      );
    }
    return trimmed;
  }
}

class SpeakerLabels {
  const SpeakerLabels._(this._names);
  const SpeakerLabels.empty() : _names = const {};

  final Map<String, String> _names;

  bool get isEmpty => _names.isEmpty;

  String? nameFor(String? original) =>
      original == null ? null : _names[SpeakerNames.key(original)];

  String label(String original, {bool includeOriginal = true}) {
    final name = nameFor(original);
    if (name == null) return original;
    return includeOriginal && name != original.trim()
        ? '$name (${original.trim()})'
        : name;
  }

  // Match only existing speaker prefixes. Quoted speech and ordinary mentions
  // elsewhere in the passage remain verbatim.
  static final _linePrefix = RegExp(
    r'^([ \t]*(?:(?:\[?[0-9]+:[0-9:.]+\]?)[ \t]+(?:[-–—][ \t]*)?)?)'
    r'([^\s:\d][^:\n]{0,39}?)(?=\s*(?:[\[(][0-9]+:[0-9:.]+[\])])?:(?:\s|$))',
    multiLine: true,
  );

  Iterable<String> renamedLabelsIn(String text) sync* {
    if (isEmpty) return;
    for (final match in _linePrefix.allMatches(text)) {
      final original = match[2]!;
      if (nameFor(original) != null) yield original;
    }
  }

  String transcript(String text, {bool includeOriginal = true}) {
    if (isEmpty) return text;
    return text.replaceAllMapped(_linePrefix, (match) {
      final original = match[2]!;
      return '${match[1]}${label(original, includeOriginal: includeOriginal)}';
    });
  }
}

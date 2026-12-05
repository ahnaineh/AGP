import 'dart:convert';
import 'dart:math' as math;

import 'memory_store.dart';
import 'models.dart';
import 'speaker_names.dart';

/// A half-open UTF-16 interval in an exact source revision.
class SynthesisSpan {
  SynthesisSpan._(
    this.number,
    this.sourceNumber,
    this.source,
    this.start,
    this.end,
  );

  final int number, sourceNumber, start, end;
  final SourceInput source;

  String get text => source.content.substring(start, end);

  SourceRef get reference => SourceRef(
    sourceId: source.sourceId,
    revision: source.revision,
    startUtf16: start,
    endUtf16: end,
  );

  Map<String, Object> toJson({
    SpeakerNames names = const SpeakerNames.empty(),
  }) => {
    'number': number,
    'source': sourceNumber,
    'start_utf16': start,
    'end_utf16': end,
    'text': source.kind == SourceKind.transcript && source.speakerLabel == null
        ? names.transcript(text)
        : text,
  };

  Map<String, Object> sourceMetadata([
    SpeakerNames names = const SpeakerNames.empty(),
  ]) => {
    'number': sourceNumber,
    'source_id': source.sourceId,
    'revision': source.revision,
    'recorded_at': source.recordedAt.toUtc().toIso8601String(),
    'kind': source.kind.name,
    if (source.speakerLabel case final label?)
      'speaker_label': source.kind == SourceKind.transcript
          ? names.label(label)
          : label,
    if (source.speakerLabel != null) 'attribution': source.attribution,
    'start_ms': ?source.startMs,
    'end_ms': ?source.endMs,
    if (source.revision > 1) 'correction_reason': ?source.reason,
  };
}

class SynthesisWindow {
  SynthesisWindow._(this.number, List<SynthesisSpan> spans)
    : spans = List.unmodifiable(spans);

  final int number;
  final List<SynthesisSpan> spans;

  Map<String, Object> toJson({
    SpeakerNames names = const SpeakerNames.empty(),
  }) => {
    'window': number,
    'sources': spanSourceMetadata(spans, names: names),
    'spans': [for (final span in spans) span.toJson(names: names)],
  };

  void validateNotes(List<SynthesisTimelineNote> notes) {
    final available = spans.map((span) => span.number).toSet();
    if (notes.isEmpty ||
        notes.length > SynthesisTimelineNote.maxNotes ||
        notes.map((note) => note.spanNumber).toSet().length != notes.length ||
        notes.any(
          (note) =>
              !available.contains(note.spanNumber) ||
              note.summary.trim().isEmpty,
        )) {
      throw MemoryException(
        code: 'invalid_proposal',
        message: 'Invalid timeline notes for this window',
      );
    }
    for (final note in notes) {
      final bytes = utf8.encode(note.summary).length;
      if (bytes > SynthesisTimelineNote.maxSummaryBytes) {
        throw MemoryException(
          code: 'window_note_too_large',
          message:
              'Timeline note is $bytes UTF-8 bytes. '
              'Limit is ${SynthesisTimelineNote.maxSummaryBytes} bytes.',
        );
      }
    }
  }
}

/// Sources and spans are numbered in recorded order. Adjacent windows share
/// their boundary span. Every code unit of each eligible original is covered.
class SynthesisWindowPlan {
  SynthesisWindowPlan._(List<SynthesisWindow> windows)
    : windows = List.unmodifiable(windows);

  static const version = 'meeting-windows-v1';
  static const maxWindows = 12;
  static const maxSources = 512;
  static const maxSourceBytes = 256000;
  static const _preferredWindowBytes = 6500;
  static const _maxWindowBytes = 21000;
  static const _spanBytes = 420;

  final List<SynthesisWindow> windows;

  factory SynthesisWindowPlan(MeetingManifest manifest) =>
      _build(manifest, _preferredWindowBytes) ??
      _build(manifest, _maxWindowBytes) ??
      _oversized();

  static SynthesisWindowPlan? _build(
    MeetingManifest manifest,
    int windowBytes,
  ) {
    var spanNumber = 0;
    var sourceNumber = 0;
    final windows = <SynthesisWindow>[];
    var pending = <SynthesisSpan>[];

    void saveWindow() {
      windows.add(SynthesisWindow._(windows.length + 1, pending));
    }

    for (final snapshot in manifest.sources) {
      final source = snapshot.input;
      sourceNumber++;
      for (var start = 0; start < source.content.length;) {
        final end = _spanEnd(source.content, start);
        final span = SynthesisSpan._(
          ++spanNumber,
          sourceNumber,
          source,
          start,
          end,
        );
        int size(List<SynthesisSpan> spans) => utf8
            .encode(
              jsonEncode(
                jsonEncode(
                  SynthesisWindow._(windows.length + 1, spans).toJson(),
                ),
              ),
            )
            .length;
        if (size([...pending, span]) > windowBytes) {
          if (pending.isEmpty || windows.length == maxWindows - 1) return null;
          saveWindow();
          pending = [pending.last];
          if (size([...pending, span]) > windowBytes) return null;
        }
        pending.add(span);
        start = end;
      }
    }
    if (pending.isEmpty) return null;
    saveWindow();
    return SynthesisWindowPlan._(windows);
  }

  List<Object> coverageJson() => [
    for (final window in windows)
      [
        for (final span in window.spans)
          [span.number, span.sourceNumber, span.start, span.end],
      ],
  ];

  List<SynthesisWindowEvidence> reopen(
    List<List<SynthesisTimelineNote>> results,
  ) {
    if (results.length != windows.length) {
      throw StateError('Reconciliation requires every window');
    }
    return List.unmodifiable([
      for (final (index, notes) in results.indexed)
        for (final note
            in notes.toList()
              ..sort((a, b) => a.spanNumber.compareTo(b.spanNumber)))
          SynthesisWindowEvidence(
            windows[index].number,
            windows[index].spans.singleWhere(
              (span) => span.number == note.spanNumber,
            ),
            note.summary,
          ),
    ]);
  }

  static int _spanEnd(String text, int start) {
    // A code point contributes at least one serialized byte per UTF-16 unit.
    var end = math.min(start + _spanBytes, text.length);
    while (true) {
      if (end < text.length &&
          (text.codeUnitAt(end) & 0xfc00) == 0xdc00 &&
          (text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) {
        end--;
      }
      if (utf8.encode(jsonEncode(text.substring(start, end))).length <=
          _spanBytes) {
        break;
      }
      end -= math.max(1, (end - start) ~/ 8);
    }
    if (end == text.length) return end;
    final earliest = start + (end - start) * 2 ~/ 3;
    for (final delimiter in ['\n', '. ', ' ']) {
      final boundary = text.lastIndexOf(delimiter, end - delimiter.length);
      if (boundary >= earliest) return boundary + delimiter.length;
    }
    return end;
  }

  static Never _oversized() => throw MemoryException(
    code: 'long_scope_limit',
    message: 'Meeting exceeds the bounded window plan',
  );
}

List<Map<String, Object>> spanSourceMetadata(
  Iterable<SynthesisSpan> spans, {
  SpeakerNames names = const SpeakerNames.empty(),
}) => [
  ...{
    for (final span in spans) span.sourceNumber: span.sourceMetadata(names),
  }.values,
];

class SynthesisTimelineNote {
  const SynthesisTimelineNote(this.spanNumber, this.summary);
  final int spanNumber;
  final String summary;

  Map<String, Object> toJson() => {'span': spanNumber, 'summary': summary};

  factory SynthesisTimelineNote.fromJson(Map<String, dynamic> json) =>
      SynthesisTimelineNote(json['span'] as int, json['summary'] as String);

  static const maxNotes = 4;

  // Accept modest overflow from the prompt's 220-byte target so material
  // qualifiers survive. Reconciliation checks the complete serialized request.
  static const maxSummaryBytes = 420;
}

/// Progress contains untrusted, unpublished executor output.
class SynthesisCheckpoint {
  SynthesisCheckpoint(List<List<SynthesisTimelineNote>> results, this.proposal)
    : results = List.unmodifiable(
        results.map(List<SynthesisTimelineNote>.unmodifiable),
      );

  final List<List<SynthesisTimelineNote>> results;
  final PageDraft? proposal;
}

typedef SynthesisWindowExecutor =
    Future<List<SynthesisTimelineNote>> Function(SynthesisWindow window);

typedef SynthesisReconciler =
    Future<PageDraft> Function(
      String meetingId,
      List<SynthesisWindowEvidence> evidence,
    );

/// Reopened evidence for one validated timeline note.
class SynthesisWindowEvidence {
  const SynthesisWindowEvidence(this.window, this.span, this.summary);
  final int window;
  final SynthesisSpan span;
  final String summary;
}

class LongSynthesis {
  LongSynthesis({
    required this.executorId,
    required this.maxRequests,
    required this.executeWindow,
    required this.reconcile,
  }) {
    if (executorId.trim().isEmpty ||
        maxRequests < 1 ||
        maxRequests > SynthesisWindowPlan.maxWindows + 1) {
      throw ArgumentError(
        'A versioned executor and a bounded request allowance are required',
      );
    }
  }

  final String executorId;
  final int maxRequests;
  final SynthesisWindowExecutor executeWindow;
  final SynthesisReconciler reconcile;
}

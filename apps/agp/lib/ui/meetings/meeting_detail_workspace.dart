import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;

import '../../desktop_capture_host.dart';
import '../../desktop_controller.dart';
import '../../desktop_evidence.dart';
import '../../desktop_heads_up.dart';
import '../../desktop_heads_up_actions.dart';
import '../../desktop_heads_up_calendar.dart';
import '../../desktop_integration_review.dart';
import '../../desktop_integrations.dart';
import '../../desktop_meeting_picker.dart';
import '../../desktop_note_suggestion_dialog.dart';
import '../../desktop_notes.dart';
import '../../desktop_notes_dialog.dart' show formatRecordingTime;
import '../../desktop_provider_profiles.dart';
import '../../desktop_saved_recordings.dart';
import '../../desktop_speech_dialog.dart';
import '../../desktop_speech_run.dart';
import '../../export/desktop_export.dart';
import '../../export/export_wav.dart';
import '../../iana_time_zones.dart';
import '../export/export_file.dart';
import '../export/export_menu.dart';
import '../theme/agp_theme_tokens.dart';
import 'meeting_import_sheet.dart';
import '../duo/duo_loader.dart';
import '../duo/duo_mark.dart';

/// Active primary view inside [MeetingDetailWorkspace].
enum MeetingDetailTab { transcript, summary, notes, headsUp }

/// Active section in the right-hand margin pane on wide viewports.
enum _MarginTab { notes, headsUp }

/// Compares transcript sources in chronological and clock-consistent order.
int compareMeetingTranscriptSources(SourceSnapshot a, SourceSnapshot b) =>
    compareTranscriptSources(a.input, b.input);

/// Unified editorial detail workspace for a single [Meeting].
///
/// Consolidates the transcript reader, evidence-linked Meeting Account /
/// Summary, inline audio playback & transcription strip, section-linked Notes,
/// and Follow-ups / Heads-up review into one cohesive non-modal surface.
class MeetingDetailWorkspace extends StatefulWidget {
  const MeetingDetailWorkspace({
    super.key,
    required this.controller,
    required this.meeting,
    this.capture,
    this.speech,
    this.recordings,
    this.headsUp,
    this.onCalendarDraft,
    this.onScopeInChat,
    this.onOpenConnections,
    this.onDeleteMeeting,
    this.onAct,
    this.recordingStatus,
    this.highlightedSourceId,
    this.highlightedRevision,
    this.highlightNonce = 0,
    this.initialTab = MeetingDetailTab.transcript,
    @visibleForTesting this.savedAudioLoader,
    @visibleForTesting this.maxExportWavBytes = maxMeetingWavBytes,
  });

  final DesktopController controller;
  final Meeting meeting;
  final DesktopCaptureHost? capture;
  final DesktopSpeechRun? speech;
  final DesktopSavedRecordings? recordings;
  final DesktopHeadsUp? headsUp;
  final CalendarDraftHandoff? onCalendarDraft;
  final ValueChanged<String>? onScopeInChat;
  final VoidCallback? onOpenConnections;
  final Future<void> Function(Meeting meeting)? onDeleteMeeting;
  final Future<void> Function(Future<void> Function() action)? onAct;
  final String? recordingStatus;
  final String? highlightedSourceId;
  final int? highlightedRevision;
  final int highlightNonce;
  final MeetingDetailTab initialTab;

  /// Optional test hook returning playable [RecoveryEntry] items for the inline
  /// saved-audio strip without touching disk-backed media libraries.
  @visibleForTesting
  final Future<List<RecoveryEntry>> Function()? savedAudioLoader;
  final int maxExportWavBytes;

  @override
  State<MeetingDetailWorkspace> createState() => _MeetingDetailWorkspaceState();
}

class _MeetingDetailWorkspaceState extends State<MeetingDetailWorkspace> {
  static const double _wideMarginBreakpoint = 740;

  late MeetingDetailTab _activeTab = widget.initialTab;
  _MarginTab _marginTab = _MarginTab.notes;
  bool _marginVisible = true;

  // Transcript scrolling & turn-to-margin synchronization.
  static const int _maxScrollJumpSteps = 8;
  final ScrollController _transcriptScroll = ScrollController();
  final Map<String, GlobalKey> _turnKeys = <String, GlobalKey>{};
  String? _highlightedSourceId;
  int? _highlightedRevision;
  int _visibleTurnIndex = 0;
  int _scrollJumpGeneration = 0;
  bool _scrollJumpActive = false;
  bool _visibleTurnSyncScheduled = false;

  // Inline audio catalog lookup.
  Future<List<RecoveryEntry>>? _recordedAudio;
  String? _recordedAudioFor;

  // Inline Meeting Account / Summary state.
  Future<(PageSnapshot?, List<MeetingSynthesisJob>)>? _accountData;
  int _lastSynthesisRevision = 0;
  bool _synthesizing = false;
  bool _openingCitation = false;
  String? _synthesisOutcome;

  /// Whether [_synthesisOutcome] reports a failure (Duo shows the error pose).
  bool _synthesisFailed = false;

  // Inline Notes composer state.
  final TextEditingController _noteEditor = TextEditingController();
  final FocusNode _noteFocus = FocusNode();
  String? _editingNoteId;
  String? _noteError;
  RecordingNoteAnchor? _draftAnchor;
  bool _draftStarted = false;
  bool _attachPassage = false;
  bool _filterNotesToSection = false;
  String? _focusedNoteId;

  // Inline Heads-up / Follow-ups state.
  bool _showDismissedHeadsUp = false;
  final Map<String, IntegrationReceipt> _calendarReceipts =
      <String, IntegrationReceipt>{};

  DesktopController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _highlightedSourceId = widget.highlightedSourceId;
    _highlightedRevision = widget.highlightedRevision;
    _lastSynthesisRevision = c.backgroundSynthesisRevision;
    c.addListener(_onControllerChanged);
    c.noteSuggestions.addListener(_onSuggestionsChanged);
    _transcriptScroll.addListener(_onTranscriptScroll);
    if (_activeTab == MeetingDetailTab.summary) {
      _accountData = _readAccountData();
    }
    if (_highlightedSourceId != null) {
      _syncVisibleTurnToHighlighted();
      _scheduleScrollToHighlighted();
    }
  }

  @override
  void didUpdateWidget(covariant MeetingDetailWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.noteSuggestions.removeListener(
        _onSuggestionsChanged,
      );
      widget.controller.addListener(_onControllerChanged);
      widget.controller.noteSuggestions.addListener(_onSuggestionsChanged);
      _lastSynthesisRevision = widget.controller.backgroundSynthesisRevision;
    }
    if (oldWidget.meeting.id != widget.meeting.id) {
      _scrollJumpGeneration++;
      _scrollJumpActive = false;
      _turnKeys.clear();
      _visibleTurnIndex = 0;
      _recordedAudioFor = null;
      _recordedAudio = null;
      _accountData = _activeTab == MeetingDetailTab.summary
          ? _readAccountData()
          : null;
      _synthesisOutcome = null;
      _resetNoteDraft();
      _focusedNoteId = null;
      _highlightedSourceId = widget.highlightedSourceId;
      _highlightedRevision = widget.highlightedRevision;
      if (_highlightedSourceId != null) {
        _syncVisibleTurnToHighlighted();
        _scheduleScrollToHighlighted();
      }
    } else if (widget.highlightNonce != oldWidget.highlightNonce ||
        widget.highlightedSourceId != oldWidget.highlightedSourceId ||
        widget.highlightedRevision != oldWidget.highlightedRevision) {
      _highlightedSourceId = widget.highlightedSourceId;
      _highlightedRevision = widget.highlightedRevision;
      if (_highlightedSourceId != null) {
        _activeTab = MeetingDetailTab.transcript;
        _syncVisibleTurnToHighlighted();
        _scheduleScrollToHighlighted();
      }
    }
  }

  @override
  void dispose() {
    _scrollJumpGeneration++;
    _scrollJumpActive = false;
    c.removeListener(_onControllerChanged);
    c.noteSuggestions.removeListener(_onSuggestionsChanged);
    _transcriptScroll.removeListener(_onTranscriptScroll);
    _transcriptScroll.dispose();
    _noteEditor.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final rev = c.backgroundSynthesisRevision;
    if (rev != _lastSynthesisRevision) {
      _lastSynthesisRevision = rev;
      if (_activeTab == MeetingDetailTab.summary) {
        _accountData = _readAccountData();
      }
    }
    setState(() {});
  }

  void _onSuggestionsChanged() {
    if (mounted) setState(() {});
  }

  void _resetNoteDraft() {
    _noteEditor.clear();
    _editingNoteId = null;
    _noteError = null;
    _draftAnchor = null;
    _draftStarted = false;
    _attachPassage = false;
  }

  Future<void> _act(Future<void> Function() action) async {
    if (widget.onAct case final custom?) {
      await custom(action);
      return;
    }
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      final message = e is ArgumentError
          ? e.message.toString()
          : e is MemoryException
          ? 'Transcript action rejected (${e.code}). Reopen the current transcript.'
          : 'Could not complete the action. Check local data and try again.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  List<SourceSnapshot> _sortedSources() {
    final rows =
        c.sources
            .where((row) => row.input.meetingId == widget.meeting.id)
            .toList()
          ..sort(compareMeetingTranscriptSources);
    return rows;
  }

  ({SourceInput pinned, SourceInput latest})? _historicalSelection(
    List<SourceSnapshot> rows,
  ) {
    final pinned = c.selectedSource?.input;
    if (pinned == null || pinned.meetingId != widget.meeting.id) return null;
    for (final row in rows) {
      final latest = row.input;
      if (latest.sourceId == pinned.sourceId &&
          latest.revision > pinned.revision) {
        return (pinned: pinned, latest: latest);
      }
    }
    return null;
  }

  bool _isHighlighted(SourceInput source) =>
      _highlightedSourceId == source.sourceId &&
      (_highlightedRevision == null || _highlightedRevision == source.revision);

  GlobalKey _turnKeyFor(SourceInput source) => _turnKeys.putIfAbsent(
    '${source.sourceId}#${source.revision}',
    GlobalKey.new,
  );

  void _syncVisibleTurnToHighlighted() {
    final index = _sortedSources().indexWhere((r) => _isHighlighted(r.input));
    if (index >= 0) {
      _visibleTurnIndex = index;
    }
  }

  RenderBox? _transcriptViewportBox() {
    if (!_transcriptScroll.hasClients) return null;
    final storageContext = _transcriptScroll.position.context.storageContext;
    if (!storageContext.mounted) return null;
    final renderObj = storageContext.findRenderObject();
    return renderObj is RenderBox && renderObj.hasSize ? renderObj : null;
  }

  void _onTranscriptScroll() {
    if (!mounted || _scrollJumpActive || _visibleTurnSyncScheduled) return;
    _visibleTurnSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibleTurnSyncScheduled = false;
      _syncVisibleTurnFromScroll();
    });
  }

  void _syncVisibleTurnFromScroll() {
    if (!mounted || _scrollJumpActive || !_transcriptScroll.hasClients) return;
    final rows = _sortedSources();
    if (rows.isEmpty) return;
    final position = _transcriptScroll.position;
    if (!position.hasContentDimensions) return;

    int? nextIndex;
    final viewportObj = _transcriptViewportBox();
    if (viewportObj != null) {
      final viewportHeight = viewportObj.size.height;
      final anchorY = math.min(viewportHeight * 0.2, 120.0);
      var bestDistance = double.infinity;

      for (var i = 0; i < rows.length; i++) {
        final source = rows[i].input;
        final key = _turnKeys['${source.sourceId}#${source.revision}'];
        final renderObj = key?.currentContext?.findRenderObject();
        if (renderObj is! RenderBox ||
            !renderObj.attached ||
            !renderObj.hasSize) {
          continue;
        }
        final top = renderObj
            .localToGlobal(Offset.zero, ancestor: viewportObj)
            .dy;
        final bottom = top + renderObj.size.height;
        if (bottom <= 0 || top >= viewportHeight) continue;

        final double distance;
        if (top <= anchorY && bottom >= anchorY) {
          distance = 0;
        } else if (top > anchorY) {
          distance = top - anchorY;
        } else {
          distance = anchorY - bottom;
        }
        if (distance < bestDistance) {
          bestDistance = distance;
          nextIndex = i;
          if (distance == 0) break;
        }
      }
    }

    if (nextIndex == null && position.maxScrollExtent > 0) {
      final fraction = (position.pixels / position.maxScrollExtent).clamp(
        0.0,
        1.0,
      );
      nextIndex = (fraction * (rows.length - 1)).round().clamp(
        0,
        rows.length - 1,
      );
    }

    if (nextIndex != null && nextIndex != _visibleTurnIndex) {
      setState(() => _visibleTurnIndex = nextIndex!);
    }
  }

  void _scheduleScrollToHighlighted() {
    final generation = ++_scrollJumpGeneration;
    _scrollJumpActive = true;
    _runScrollToHighlightedStep(generation: generation, step: 0);
  }

  void _runScrollToHighlightedStep({
    required int generation,
    required int step,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || generation != _scrollJumpGeneration) return;
      final rows = _sortedSources();
      final index = rows.indexWhere((r) => _isHighlighted(r.input));
      final target = index >= 0
          ? rows[index].input
          : _historicalSelection(rows)?.pinned;
      if (target == null || !_isHighlighted(target)) {
        _scrollJumpActive = false;
        return;
      }
      if (index >= 0 && _visibleTurnIndex != index) {
        setState(() => _visibleTurnIndex = index);
      }

      final key = _turnKeyFor(target);
      final targetContext = key.currentContext;
      if (targetContext != null && targetContext.mounted) {
        await Scrollable.ensureVisible(
          targetContext,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: 0.18,
        );
        if (!mounted || generation != _scrollJumpGeneration) return;
        final postContext = key.currentContext;
        final postObj = postContext != null && postContext.mounted
            ? postContext.findRenderObject()
            : null;
        final viewportObj = _transcriptViewportBox();
        var visible = true;
        if (postObj is RenderBox &&
            postObj.attached &&
            postObj.hasSize &&
            viewportObj != null) {
          final top = postObj
              .localToGlobal(Offset.zero, ancestor: viewportObj)
              .dy;
          final bottom = top + postObj.size.height;
          visible = bottom > 0 && top < viewportObj.size.height;
        }
        if (!visible && step + 1 < _maxScrollJumpSteps) {
          _runScrollToHighlightedStep(generation: generation, step: step + 1);
          return;
        }
        _scrollJumpActive = false;
        if (index < 0) _onTranscriptScroll();
        return;
      }

      if (step >= _maxScrollJumpSteps) {
        _scrollJumpActive = false;
        return;
      }
      if (!_transcriptScroll.hasClients) {
        _runScrollToHighlightedStep(generation: generation, step: step + 1);
        return;
      }
      final position = _transcriptScroll.position;
      if (!position.hasContentDimensions || position.maxScrollExtent <= 0) {
        _scrollJumpActive = false;
        return;
      }
      if (index < 0) {
        // Historical revisions are shown before the transcript's head turns.
        _transcriptScroll.jumpTo(position.minScrollExtent);
        _runScrollToHighlightedStep(generation: generation, step: step + 1);
        return;
      }

      final viewportObj = _transcriptViewportBox();
      final viewportHeight = viewportObj != null
          ? viewportObj.size.height
          : position.viewportDimension;
      final currentPixels = position.pixels;
      final maxExtent = position.maxScrollExtent;

      int? firstMounted;
      int? lastMounted;
      var firstTop = 0.0;
      var lastTop = 0.0;
      var mountedHeightSum = 0.0;
      var mountedCount = 0;

      if (viewportObj != null) {
        for (var i = 0; i < rows.length; i++) {
          final s = rows[i].input;
          final k = _turnKeys['${s.sourceId}#${s.revision}'];
          final obj = k?.currentContext?.findRenderObject();
          if (obj is! RenderBox || !obj.attached || !obj.hasSize) continue;
          final top = obj.localToGlobal(Offset.zero, ancestor: viewportObj).dy;
          firstMounted ??= i;
          if (mountedCount == 0) firstTop = top;
          lastMounted = i;
          lastTop = top;
          mountedHeightSum += obj.size.height;
          mountedCount++;
        }
      }

      final double candidate;
      if (mountedCount > 0 && firstMounted != null && lastMounted != null) {
        final avgExtent = math.max(48.0, mountedHeightSum / mountedCount);
        final targetAnchor = viewportHeight * 0.18;
        if (index > lastMounted) {
          final estimatedDelta =
              lastTop + (index - lastMounted) * avgExtent - targetAnchor;
          final minForward = math.max(viewportHeight * 0.75, avgExtent);
          final delta = math.max(estimatedDelta, minForward);
          candidate = (currentPixels + delta).clamp(0.0, maxExtent);
        } else if (index < firstMounted) {
          final estimatedDelta =
              firstTop - (firstMounted - index) * avgExtent - targetAnchor;
          final minBackward = -math.max(viewportHeight * 0.75, avgExtent);
          final delta = math.min(estimatedDelta, minBackward);
          candidate = (currentPixels + delta).clamp(0.0, maxExtent);
        } else {
          candidate = rows.length > 1
              ? ((index / (rows.length - 1)) * maxExtent).clamp(0.0, maxExtent)
              : 0.0;
        }
      } else if (rows.length > 1) {
        candidate = ((index / (rows.length - 1)) * maxExtent).clamp(
          0.0,
          maxExtent,
        );
      } else {
        candidate = maxExtent;
      }

      if ((candidate - currentPixels).abs() < 0.5) {
        _scrollJumpActive = false;
        return;
      }
      _transcriptScroll.jumpTo(candidate);
      _runScrollToHighlightedStep(generation: generation, step: step + 1);
    });
  }

  SourceSnapshot? _sectionTurn(List<SourceSnapshot> rows) {
    if (rows.isEmpty) return null;
    final idx = _visibleTurnIndex.clamp(0, rows.length - 1);
    return rows[idx];
  }

  bool _noteLinkedToTurn(MeetingNote note, SourceInput source) {
    if (note.citation?.sourceId == source.sourceId) return true;
    final noteMs = note.milliseconds;
    final startMs = source.startMs;
    final endMs = source.endMs;
    if (noteMs != null && startMs != null && endMs != null) {
      return noteMs >= startMs - 15000 && noteMs <= endMs + 15000;
    }
    return false;
  }

  SourceRef? _selectedPassageRef() {
    final source = c.selectedSource?.input;
    if (source == null ||
        source.meetingId != widget.meeting.id ||
        source.kind != SourceKind.transcript ||
        !source.finalized ||
        source.content.length > 720) {
      return null;
    }
    return SourceRef(
      sourceId: source.sourceId,
      revision: source.revision,
      startUtf16: 0,
      endUtf16: source.content.length,
    );
  }

  // ---------------------------------------------------------------------------
  // Meeting Account / Summary actions
  // ---------------------------------------------------------------------------

  Future<(PageSnapshot?, List<MeetingSynthesisJob>)> _readAccountData() async {
    final store = c.memory;
    final meetingId = widget.meeting.id;
    return (
      await store.readPage(SynthesisWorker.accountId(meetingId)),
      await store.recentMeetingSynthesis(meetingId),
    );
  }

  void _openSummaryTab() {
    setState(() {
      _activeTab = MeetingDetailTab.summary;
      _accountData = null;
    });
  }

  Future<void> _synthesize({bool windowed = false}) async {
    setState(() {
      _synthesizing = true;
      _synthesisOutcome = null;
    });
    String result;
    var failed = false;
    try {
      final attempt = await c.synthesizeMeeting(
        widget.meeting.id,
        windowed: windowed,
      );
      result = switch (attempt.status) {
        'committed' =>
          attempt.receipt!.changedRevisions.isEmpty
              ? 'Account unchanged. The review was recorded.'
              : 'Meeting account saved.',
        'idle' => 'This meeting has no available synthesis job.',
        'in_progress' => 'Window saved. Use Run next window step to continue.',
        'cancelled' => 'Synthesis cancelled.',
        _ => '${attempt.status}: ${_synthesisReason(attempt.reason)}',
      };
      failed =
          const {
            'committed',
            'idle',
            'in_progress',
            'cancelled',
          }.contains(attempt.status) ==
          false;
    } catch (_) {
      result = 'Synthesis could not finish. Check local storage and provider settings.';
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _synthesizing = false;
      _synthesisOutcome = result;
      _synthesisFailed = failed;
      _accountData = _readAccountData();
    });
  }

  Future<void> _jumpToCitation(SourceRef ref) async {
    setState(() {
      _openingCitation = true;
      _synthesisOutcome = null;
    });
    try {
      await c.inspectCitation(ref);
      if (!mounted) return;
      setState(() {
        _openingCitation = false;
        _highlightedSourceId = ref.sourceId;
        _highlightedRevision = ref.revision;
        _activeTab = MeetingDetailTab.transcript;
        _syncVisibleTurnToHighlighted();
      });
      _scheduleScrollToHighlighted();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _openingCitation = false;
        _synthesisOutcome = 'This source revision is unavailable.';
        _synthesisFailed = true;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Transcript edit / delete actions
  // ---------------------------------------------------------------------------

  Future<void> _editTranscript(SourceInput source) async {
    final result = await showMeetingEditDialog(context, source);
    if (result == null || !mounted) return;
    await _act(
      () =>
          c.changeTranscript(source, text: result.text, reason: result.reason),
    );
  }

  Future<void> _deleteTranscript(SourceInput source) async {
    final confirmed = await showDeleteTranscriptDialog(context);
    if (confirmed != true || !mounted) return;
    await _act(() => c.changeTranscript(source));
  }

  Future<void> _handleDeleteMeeting() async {
    if (widget.onDeleteMeeting case final custom?) {
      await custom(widget.meeting);
      return;
    }
    final confirmed = await showDeleteMeetingDialog(
      context,
      meetingTitle: meetingDisplayTitle(context, widget.meeting),
    );
    if (confirmed != true || !mounted) return;
    final capture = widget.capture;
    if (capture != null && !capture.canConfigure) return;
    final recordingId = recordingIdForMeeting(widget.meeting);
    widget.speech?.stopMeeting(recordingId);
    await _act(
      () => c.deleteMeeting(
        widget.meeting.id,
        cleanUp: () async {
          widget.headsUp?.deleteMeeting(widget.meeting.id);
          if (widget.speech?.jobRecording == recordingId) {
            await widget.speech?.wait();
          }
          await capture?.deleteMeetingAudio(recordingId);
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Inline audio playback & transcription actions
  // ---------------------------------------------------------------------------

  Future<File> _retainedWav(
    DesktopCaptureHost capture,
    RecoveryEntry entry,
  ) async {
    final root = await capture.mediaRoot.resolveSymbolicLinks();
    final file = await File(p.join(root, entry.spec.relativePath))
        .resolveSymbolicLinks();
    if (!p.isWithin(root, file)) throw StateError('Audio unavailable');
    return File(file);
  }

  Future<void> _playSavedAudio(
    DesktopCaptureHost capture,
    RecoveryEntry entry,
  ) => _act(() async {
    final audio = await _retainedWav(capture, entry);
    await verifyExportAudio(audio, entry);
    final file = audio.path;
    // rundll32's FileProtocolHandler exits 0 even when the open fails; a
    // shell-executed Process.Start throws, so PowerShell exits nonzero.
    final quoted = file.replaceAll("'", "''");
    final result = Platform.isWindows
        ? await Process.run('powershell.exe', [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            "[Diagnostics.Process]::Start([Diagnostics.ProcessStartInfo]@{FileName='$quoted';UseShellExecute=\$true}) | Out-Null",
          ])
        : await Process.run('xdg-open', [Uri.file(file).toString()]);
    if (result.exitCode != 0) {
      throw ArgumentError('Could not open this WAV in your audio player.');
    }
  });

  Future<void> _exportAudio(
    DesktopCaptureHost capture,
    List<RecoveryEntry> entries, {
    required bool clips,
  }) async {
    final meeting = widget.meeting;
    final title = meetingDisplayTitle(context, meeting);
    if (clips) {
      Future<void> save(RecoveryEntry entry, int index) => saveExportFile(
        context,
        title: entries.length == 1 ? title : '$title – WAV ${index + 1}',
        date: meeting.startedAt,
        format: ExportFormat.wav,
        write: (file) async {
          final source = await _retainedWav(capture, entry);
          await verifyExportAudio(source, entry);
          await source.copy(file.path);
        },
      );
      if (entries.length == 1) {
        await save(entries.single, 0);
      } else {
        await _showSavedAudioPicker(context, capture, entries, onExport: save);
      }
      return;
    }
    final export = MeetingWavExport(
      entries,
      maxBytes: widget.maxExportWavBytes,
    );
    await saveExportParts(
      context,
      title: title,
      date: meeting.startedAt,
      format: ExportFormat.wav,
      count: export.partCount,
      write: (file, part) =>
          export.writePart(file, part, (entry) => _retainedWav(capture, entry)),
    );
  }

  Future<void> _showSavedAudioPicker(
    BuildContext context,
    DesktopCaptureHost capture,
    List<RecoveryEntry> entries, {
    Future<void> Function(RecoveryEntry, int)? onExport,
  }) async {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final maxDialogHeight = math.min(
          420.0,
          math.max(120.0, entries.length * 60.0 + 8.0),
        );
        return AlertDialog(
          title: Text(
            '${onExport == null ? 'Saved audio' : 'Choose audio to export'} '
            '(${entries.length} ${entries.length == 1 ? 'clip' : 'clips'})',
          ),
          content: SizedBox(
            width: 460,
            height: maxDialogHeight,
            child: ListView.separated(
              itemCount: entries.length,
              separatorBuilder: (context, _) =>
                  Divider(height: 1, color: tokens.borderSubtle),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final track = _audioTrackLabel(entry.spec.trackId);
                final frames = entry.frames ?? 0;
                final seconds = frames > 0
                    ? frames / entry.spec.format.sampleRate
                    : null;
                final subtitleParts = <String>[
                  p.basename(entry.spec.relativePath),
                  if (seconds != null) '${seconds.toStringAsFixed(1)} s',
                ];
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: tokens.spaceXs,
                  ),
                  leading: Icon(
                    entry.spec.trackId == 'playbackStream'
                        ? Icons.volume_up_outlined
                        : Icons.mic_none_outlined,
                    size: 18,
                    color: tokens.textSecondary,
                  ),
                  title: Text(
                    '$track · WAV ${index + 1}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    subtitleParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                  trailing: Icon(
                    onExport == null
                        ? Icons.play_arrow_rounded
                        : Icons.file_download_outlined,
                    size: 20,
                  ),
                  onTap: onExport == null
                      ? () => _playSavedAudio(capture, entry)
                      : () {
                          Navigator.pop(dialogContext);
                          unawaited(onExport(entry, index));
                        },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  String _audioTrackLabel(String trackId) => switch (trackId) {
    'playbackStream' => 'App playback',
    'microphone' => 'Microphone',
    _ => trackId,
  };

  void _openTranscription() {
    final speech = widget.speech;
    final recordings = widget.recordings;
    if (speech == null || recordings == null) return;
    showSpeechBatch(
      context,
      speech,
      recordings,
      captureId: recordingIdForMeeting(widget.meeting),
      onSettings: widget.onOpenConnections,
    );
  }

  // ---------------------------------------------------------------------------
  // Inline Notes actions
  // ---------------------------------------------------------------------------

  void _saveNote() {
    final meetingId = widget.meeting.id;
    NoteLink? submitted;
    setState(() {
      try {
        final id = _editingNoteId ?? DesktopNotes.newUserId();
        if (_editingNoteId != null) {
          c.notes.edit(meetingId, id, _noteEditor.text);
        } else {
          c.notes.addUser(
            meetingId,
            id,
            _noteEditor.text,
            anchor: _draftAnchor,
            passage: _draftAnchor == null && _attachPassage
                ? _selectedPassageRef()
                : null,
          );
        }
        submitted = (meetingId: meetingId, noteId: id);
        _resetNoteDraft();
      } on ArgumentError {
        _noteError = 'Enter a note of 1–$maxMeetingNoteLength characters.';
      } catch (_) {
        _noteError = 'Could not save the note. Check local storage and retry.';
      }
    });
    if (submitted case final link?) {
      c.noteSuggestions.submitted(link);
    }
  }

  Future<void> _deleteNote(MeetingNote note) async {
    final tokens = AgpThemeTokens.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete note?'),
        content: const Text(
          'This note will be permanently removed from this meeting.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: tokens.danger,
              foregroundColor: AgpThemeTokens.contrastingForeground(
                tokens.danger,
              ),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete note'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      c.notes.delete(note.meetingId, note.id);
      if (_editingNoteId == note.id) _resetNoteDraft();
    });
  }

  Future<void> _openNotePassage(SourceRef ref) async {
    final text = await readNotePassage(c.memory, ref);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cited transcript passage'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(child: SelectableText(text)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Inline Heads-up / Follow-ups actions
  // ---------------------------------------------------------------------------

  Future<void> _editHeadsUpTitle(HeadsUpItem item) async {
    final detector = widget.headsUp;
    if (detector == null) return;
    final title = await showDialog<String>(
      context: context,
      builder: (_) => _EditHeadsUpTitleDialog(initial: headsUpTitle(item)),
    );
    if (title == null || !mounted) return;
    try {
      detector.edit(item, title);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the heads-up change.')),
        );
      }
    }
  }

  void _toggleHeadsUpDismissed(HeadsUpItem item) {
    final detector = widget.headsUp;
    if (detector == null) return;
    try {
      detector.dismiss(item, !item.dismissed);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the heads-up change.')),
        );
      }
    }
  }

  Future<void> _openCalendarDraft(
    HeadsUpItem item,
    HeadsUpCalendarFields prefill,
  ) async {
    final detector = widget.headsUp;
    if (detector == null) return;
    final handoff = widget.onCalendarDraft;

    void checkCurrent() {
      final current = detector
          .items(item.meetingId)
          .where((candidate) => candidate.id == item.id)
          .firstOrNull;
      if (current == null ||
          current.dismissed ||
          current.history.length != item.history.length ||
          current.editedTitle != item.editedTitle) {
        throw const IntegrationFailure(
          'The follow-up changed. Reopen the draft to see the latest evidence.',
        );
      }
    }

    final receipt = await showDialog<IntegrationReceipt>(
      context: context,
      builder: (draftContext) => _InlineCalendarDraftDialog(
        item: item,
        prefill: prefill,
        onHandoff: (draft) async {
          checkCurrent();
          if (handoff != null) {
            await handoff(draft);
            return const IntegrationReceipt(outcome: IntegrationOutcome.sent);
          }
          return reviewAndExecuteIntegrationAction(
            draftContext,
            c.integrations,
            operationId: 'heads-up/${draft.itemId}',
            action: CalendarEventAction(
              title: draft.title,
              start: draft.start,
              end: draft.end,
              timezone: draft.timezone,
              attendees: draft.attendees,
            ),
            checkCurrent: checkCurrent,
          );
        },
      ),
    );
    if (mounted &&
        receipt?.outcome == IntegrationOutcome.sent &&
        handoff == null) {
      setState(() => _calendarReceipts[item.id] = receipt!);
    }
  }

  Future<void> _editHeadsUpTimeZone(String initial) async {
    final detector = widget.headsUp;
    if (detector == null) return;
    var value = initial;
    final form = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Your time zone'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: initial,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Asia/Beirut'),
            onChanged: (text) => value = text.trim(),
            validator: (_) => value.isEmpty || validIanaTimeZone(value)
                ? null
                : 'Enter a valid time zone such as Asia/Beirut.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(dialog, value);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (mounted && result != null) {
      try {
        detector.setTimeZone(result);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not save the heads-up change.'),
            ),
          );
        }
      }
    }
  }

  void _jumpToEvidenceTurn(FinalizedSpeechTurn turn) {
    if (turn.meetingId != widget.meeting.id) return;
    final rows = _sortedSources().where((row) => row.input.startMs != null);
    final routePrefix = 'asr/${turn.meetingId}/${turn.track}/${turn.epoch}/';
    final routeRows = rows
        .where((row) => row.input.sourceId.startsWith(routePrefix))
        .toList();
    SourceSnapshot? best;
    int? bestDiff;
    for (final row in routeRows.isEmpty ? rows : routeRows) {
      final diff = (row.input.startMs! - turn.startMs).abs();
      if (bestDiff == null ||
          diff < bestDiff ||
          (routeRows.isEmpty &&
              diff == bestDiff &&
              (speechSource(row.input)?.clock ?? '').compareTo(
                    speechSource(best!.input)?.clock ?? '',
                  ) <
                  0)) {
        bestDiff = diff;
        best = row;
      }
    }
    if (best == null) return;
    setState(() {
      _highlightedSourceId = best!.input.sourceId;
      _highlightedRevision = best.input.revision;
      _activeTab = MeetingDetailTab.transcript;
    });
    _scheduleScrollToHighlighted();
  }

  // ---------------------------------------------------------------------------
  // Formatting helpers
  // ---------------------------------------------------------------------------

  String? _durationBadge(List<SourceSnapshot> rows) {
    int? minStart;
    int? maxEnd;
    for (final row in rows) {
      final s = row.input.startMs;
      final e = row.input.endMs;
      if (s != null && (minStart == null || s < minStart)) minStart = s;
      if (e != null && (maxEnd == null || e > maxEnd)) maxEnd = e;
    }
    if (minStart == null || maxEnd == null || maxEnd <= minStart) return null;
    final totalSec = ((maxEnd - minStart) / 1000).round();
    if (totalSec < 60) return '${totalSec}s';
    final minutes = totalSec ~/ 60;
    final seconds = totalSec % 60;
    return seconds == 0 ? '${minutes}m' : '${minutes}m ${seconds}s';
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final rows = _sortedSources();
    final notes = c.notes.list(widget.meeting.id);
    final headsUpCount = widget.headsUp?.count(widget.meeting.id) ?? 0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wideMargin = constraints.maxWidth >= _wideMarginBreakpoint;
        // On wide screens, notes/heads-up live in the right margin beside the
        // transcript so switching from narrow -> wide restores Transcript.
        final effectiveTab =
            wideMargin &&
                (_activeTab == MeetingDetailTab.notes ||
                    _activeTab == MeetingDetailTab.headsUp)
            ? MeetingDetailTab.transcript
            : _activeTab;

        final compactHeight = constraints.maxHeight < 460;
        final headerWidgets = <Widget>[
          _buildHeader(
            context,
            rows: rows,
            notesCount: notes.length,
            headsUpCount: headsUpCount,
            wideMargin: wideMargin,
            effectiveTab: effectiveTab,
          ),
          if (c.meetingDeletionError case final message?)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: AgpThemeTokens.of(context).danger),
                ),
              ),
            ),
          if (c.deletingMeeting)
            const DuoLoader.inline(semanticLabel: 'Deleting meeting'),
          _buildInlineAudioStrip(context),
        ];

        // On compact viewports (e.g. 360x540), fold the meeting header into
        // the transcript CustomScrollView so the transcript remains scrollable
        // with zero vertical overflow.
        if (compactHeight &&
            effectiveTab == MeetingDetailTab.transcript &&
            !(wideMargin && _marginVisible)) {
          return _buildTranscriptReader(
            context,
            rows,
            notes,
            leadingSlivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: headerWidgets,
                ),
              ),
            ],
          );
        }

        final headerBlock = compactHeight
            ? ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * 0.55,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: headerWidgets,
                  ),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: headerWidgets,
              );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            headerBlock,
            Expanded(
              child: switch (effectiveTab) {
                MeetingDetailTab.summary => _buildSummaryView(context),
                MeetingDetailTab.notes => _buildNotesPane(
                  context,
                  rows: rows,
                  notes: notes,
                  inlineTab: true,
                ),
                MeetingDetailTab.headsUp => _buildHeadsUpPane(
                  context,
                  inlineTab: true,
                ),
                MeetingDetailTab.transcript =>
                  wideMargin && _marginVisible
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: _buildTranscriptReader(
                                context,
                                rows,
                                notes,
                              ),
                            ),
                            VerticalDivider(
                              width: 1,
                              color: AgpThemeTokens.of(context).borderSubtle,
                            ),
                            SizedBox(
                              width: 312,
                              child: _buildMarginColumn(
                                context,
                                rows: rows,
                                notes: notes,
                                headsUpCount: headsUpCount,
                              ),
                            ),
                          ],
                        )
                      : _buildTranscriptReader(context, rows, notes),
              },
            ),
          ],
        );
      },
    );
  }

  Widget _meetingExportMenu() {
    final meeting = widget.meeting;
    final capture = widget.capture;
    final available =
        capture != null &&
        widget.recordingStatus != null &&
        capture.canConfigure &&
        capture.activeMeetingId == null;

    Future<void> export(ExportFormat format) => downloadDocument(
      context,
      title: meetingDisplayTitle(context, meeting),
      date: meeting.startedAt,
      format: format,
      load: () => format == ExportFormat.markdown
          ? loadTranscript(c, meeting)
          : loadMeetingNotes(c, meeting, headsUp: widget.headsUp),
    );

    return FutureBuilder<List<RecoveryEntry>>(
      future: available ? _savedAudio(capture) : null,
      builder: (context, snapshot) {
        final entries = snapshot.data ?? const <RecoveryEntry>[];
        return ExportMenu(
          onOpen: available && snapshot.connectionState == ConnectionState.done
              ? () => setState(() => _loadAudioFor(capture))
              : null,
          builder: (context, menu, _) => OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.file_download_outlined, size: 16),
            label: const Text('Export'),
            onPressed: menu.isOpen ? menu.close : menu.open,
          ),
          items: [
            ExportMenuItem(
              icon: Icons.description_outlined,
              label: 'Transcript (Markdown)',
              onPressed: () => export(ExportFormat.markdown),
            ),
            ExportMenuItem(
              icon: Icons.picture_as_pdf_outlined,
              label: 'Summary report (PDF)',
              onPressed: () => export(ExportFormat.pdf),
            ),
            ExportMenuItem(
              icon: Icons.description_outlined,
              label: 'Summary report (Word)',
              onPressed: () => export(ExportFormat.docx),
            ),
            for (final (label, clips) in [
              ('Audio (WAV): whole meeting', false),
              ('Audio clips (WAV)…', true),
            ])
              ExportMenuItem(
                icon: Icons.audio_file_outlined,
                label: label,
                disabledReason: 'No audio saved for this meeting',
                onPressed: available && entries.isNotEmpty
                    ? () async {
                        final current = await _loadSavedAudio(capture)
                            .catchError((Object _) => <RecoveryEntry>[]);
                        if (!mounted || widget.meeting.id != meeting.id) return;
                        if (current.isEmpty) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              content: Text('No audio saved for this meeting'),
                            ),
                          );
                          return;
                        }
                        await _act(
                          () => _exportAudio(capture, current, clips: clips),
                        );
                      }
                    : null,
              ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required List<SourceSnapshot> rows,
    required int notesCount,
    required int headsUpCount,
    required bool wideMargin,
    required MeetingDetailTab effectiveTab,
  }) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final localizations = MaterialLocalizations.of(context);
    final dateText = localizations.formatFullDate(
      widget.meeting.startedAt.toLocal(),
    );
    final duration = _durationBadge(rows);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          tokens.spaceLg,
          tokens.spaceMd,
          tokens.spaceLg,
          tokens.spaceMd,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        meetingDisplayTitle(context, widget.meeting),
                        style: theme.textTheme.titleLarge,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      SizedBox(height: tokens.spaceXs),
                      Wrap(
                        spacing: tokens.spaceSm,
                        runSpacing: tokens.spaceXs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _MetaBadge(
                            icon: Icons.calendar_today_outlined,
                            label: '$dateText · ${widget.meeting.timezone}',
                          ),
                          if (duration != null)
                            _MetaBadge(
                              icon: Icons.schedule_outlined,
                              label: duration,
                            ),
                          if (rows.isNotEmpty)
                            _MetaBadge(
                              icon: Icons.segment_outlined,
                              label:
                                  '${rows.length} ${rows.length == 1 ? 'segment' : 'segments'}',
                            ),
                          if (widget.recordingStatus case final status?)
                            _MetaBadge(
                              icon: status == 'Recording'
                                  ? Icons.fiber_manual_record
                                  : Icons.mic_none_outlined,
                              label: status,
                              highlighted: status == 'Recording',
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (widget.onScopeInChat != null) ...[
                  SizedBox(width: tokens.spaceSm),
                  FilledButton.tonalIcon(
                    onPressed: () => widget.onScopeInChat!(widget.meeting.id),
                    icon: const Icon(Icons.chat_bubble_outline, size: 16),
                    label: const Text('Ask in Chat'),
                  ),
                ],
              ],
            ),
            SizedBox(height: tokens.spaceMd),
            Wrap(
              spacing: tokens.spaceXs,
              runSpacing: tokens.spaceXs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _meetingExportMenu(),
                _WorkspaceTabButton(
                  icon: Icons.subject_outlined,
                  label: 'Transcript',
                  selected: effectiveTab == MeetingDetailTab.transcript,
                  onPressed: () =>
                      setState(() => _activeTab = MeetingDetailTab.transcript),
                ),
                _WorkspaceTabButton(
                  icon: Icons.fact_check_outlined,
                  label: 'Meeting account',
                  selected: effectiveTab == MeetingDetailTab.summary,
                  onPressed: c.busy ? null : _openSummaryTab,
                ),
                _WorkspaceTabButton(
                  icon: Icons.notes_outlined,
                  label: 'Meeting notes',
                  badgeCount: notesCount,
                  selected: wideMargin
                      ? effectiveTab == MeetingDetailTab.transcript &&
                            _marginVisible &&
                            _marginTab == _MarginTab.notes
                      : effectiveTab == MeetingDetailTab.notes,
                  onPressed: () {
                    setState(() {
                      if (wideMargin) {
                        _activeTab = MeetingDetailTab.transcript;
                        _marginVisible = true;
                        _marginTab = _MarginTab.notes;
                      } else {
                        _activeTab = MeetingDetailTab.notes;
                      }
                    });
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _noteFocus.requestFocus();
                    });
                  },
                ),
                _WorkspaceTabButton(
                  icon: Icons.flag_outlined,
                  label: 'Meeting heads-up',
                  badgeCount: headsUpCount,
                  selected: wideMargin
                      ? effectiveTab == MeetingDetailTab.transcript &&
                            _marginVisible &&
                            _marginTab == _MarginTab.headsUp
                      : effectiveTab == MeetingDetailTab.headsUp,
                  onPressed: () {
                    setState(() {
                      if (wideMargin) {
                        _activeTab = MeetingDetailTab.transcript;
                        _marginVisible = true;
                        _marginTab = _MarginTab.headsUp;
                      } else {
                        _activeTab = MeetingDetailTab.headsUp;
                      }
                    });
                  },
                ),
                if (wideMargin && effectiveTab == MeetingDetailTab.transcript)
                  IconButton(
                    tooltip: _marginVisible
                        ? 'Hide notes & follow-ups margin'
                        : 'Show notes & follow-ups margin',
                    icon: Icon(
                      _marginVisible
                          ? Icons.view_sidebar
                          : Icons.view_sidebar_outlined,
                      size: 18,
                    ),
                    onPressed: () =>
                        setState(() => _marginVisible = !_marginVisible),
                  ),
                ListenableBuilder(
                  listenable: Listenable.merge([
                    widget.capture?.controls,
                    widget.capture,
                  ]),
                  builder: (context, _) {
                    final disabled =
                        c.deletingMeeting ||
                        c.changingProvider ||
                        widget.capture?.canConfigure == false;
                    return TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: tokens.danger,
                      ),
                      onPressed: disabled ? null : _handleDeleteMeeting,
                      icon: const Icon(Icons.delete_outline, size: 17),
                      label: const Text('Delete meeting'),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<List<RecoveryEntry>> _loadSavedAudio(
    DesktopCaptureHost capture,
  ) async {
    if (widget.savedAudioLoader case final loader?) {
      return loader();
    }
    return capture.savedAudio(recordingIdForMeeting(widget.meeting));
  }

  Future<List<RecoveryEntry>> _savedAudio(DesktopCaptureHost capture) {
    if (_recordedAudioFor != widget.meeting.id) _loadAudioFor(capture);
    return _recordedAudio!;
  }

  void _loadAudioFor(DesktopCaptureHost capture) {
    _recordedAudioFor = widget.meeting.id;
    _recordedAudio = Future<List<RecoveryEntry>>.microtask(
      () => _loadSavedAudio(capture),
    );
  }

  Widget _buildInlineAudioStrip(BuildContext context) {
    final capture = widget.capture;
    final status = widget.recordingStatus;
    if (capture == null || status == null) return const SizedBox.shrink();
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    return ListenableBuilder(
      listenable: Listenable.merge([capture.controls, widget.speech]),
      builder: (context, _) {
        final active = capture.activeMeetingId != null;
        if (!active &&
            _recordedAudioFor != widget.meeting.id &&
            capture.canConfigure) {
          _loadAudioFor(capture);
        }
        return DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: tokens.spaceLg,
              vertical: tokens.spaceSm,
            ),
            child: active
                ? Row(
                    children: [
                      Icon(Icons.graphic_eq, size: 18, color: tokens.recording),
                      SizedBox(width: tokens.spaceSm),
                      Expanded(
                        child: Text(
                          recordingIdForMeeting(widget.meeting) ==
                                  capture.activeMeetingId
                              ? 'Recording in progress · Audio will be available after the recording ends.'
                              : 'Finish the current recording to open saved audio.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  )
                : _recordedAudioFor != widget.meeting.id
                ? const SizedBox.shrink()
                : FutureBuilder<List<RecoveryEntry>>(
                    future: _recordedAudio,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return Text(
                          'Checking saved audio…',
                          style: theme.textTheme.bodySmall,
                        );
                      }
                      if (snapshot.hasError) {
                        return Wrap(
                          spacing: tokens.spaceSm,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Could not read saved audio.',
                              style: theme.textTheme.bodySmall,
                            ),
                            TextButton(
                              onPressed: () =>
                                  setState(() => _recordedAudioFor = null),
                              child: const Text('Retry audio lookup'),
                            ),
                          ],
                        );
                      }
                      final entries = snapshot.data ?? const <RecoveryEntry>[];
                      final transcription = c.notes.transcriptionState(
                        recordingIdForMeeting(widget.meeting),
                      );
                      final damaged =
                          transcription == RecordingTranscription.damaged;
                      final finalDamage = transcription?.isIncomplete == true;
                      final busy = widget.speech?.busy ?? false;
                      if (entries.isEmpty) {
                        return Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(switch (transcription) {
                              RecordingTranscription.incompleteDamaged =>
                                'Incomplete — audio damaged',
                              RecordingTranscription.incomplete => 'Incomplete',
                              _ => 'No saved audio is available.',
                            }, style: theme.textTheme.bodySmall),
                            if ((damaged || finalDamage) &&
                                widget.speech != null &&
                                widget.recordings != null)
                              TextButton(
                                onPressed: busy ? null : _openTranscription,
                                child: const Text('Retry transcription'),
                              ),
                          ],
                        );
                      }
                      final needsRetry =
                          damaged ||
                          finalDamage ||
                          transcription == RecordingTranscription.retry;
                      final clipCount = entries.length;
                      final openAudioLabel = clipCount == 1
                          ? 'Open audio'
                          : 'Open audio ($clipCount clips)';
                      return Wrap(
                        spacing: tokens.spaceSm,
                        runSpacing: tokens.spaceXs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.headphones_outlined,
                                size: 17,
                                color: tokens.textSecondary,
                              ),
                              SizedBox(width: tokens.spaceXs),
                              Text(
                                'Saved audio ($clipCount)',
                                style: theme.textTheme.labelMedium,
                              ),
                            ],
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () => clipCount == 1
                                ? _playSavedAudio(capture, entries.single)
                                : _showSavedAudioPicker(
                                    context,
                                    capture,
                                    entries,
                                  ),
                            icon: Icon(
                              clipCount == 1
                                  ? Icons.play_arrow_rounded
                                  : Icons.library_music_outlined,
                              size: 16,
                            ),
                            label: Text(openAudioLabel),
                          ),
                          if (widget.speech != null &&
                              widget.recordings != null)
                            FilledButton.tonalIcon(
                              onPressed: busy ? null : _openTranscription,
                              icon: const Icon(
                                Icons.subtitles_outlined,
                                size: 16,
                              ),
                              label: Text(
                                needsRetry
                                    ? 'Retry transcription'
                                    : 'Transcribe',
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Transcript Reader (CustomScrollView required by #5)
  // ---------------------------------------------------------------------------

  Widget _buildTranscriptReader(
    BuildContext context,
    List<SourceSnapshot> rows,
    List<MeetingNote> notes, {
    List<Widget> leadingSlivers = const <Widget>[],
  }) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final selected = c.selectedSource;
    final historical = _historicalSelection(rows);

    bool isSelected(SourceSnapshot row) =>
        selected?.input.sourceId == row.input.sourceId &&
        selected?.input.revision == row.input.revision;

    if (rows.isEmpty) {
      return CustomScrollView(
        key: ValueKey(('meeting-transcript', widget.meeting.id)),
        controller: _transcriptScroll,
        slivers: [
          ...leadingSlivers,
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: tokens.pagePadding,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.article_outlined,
                        size: 36,
                        color: tokens.textMuted,
                      ),
                      SizedBox(height: tokens.spaceMd),
                      Text(
                        'No transcript segments yet',
                        style: theme.textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                      SizedBox(height: tokens.spaceXs),
                      Text(
                        'Record audio and transcribe, or import transcript text to read and annotate this meeting.',
                        style: theme.textTheme.bodySmall,
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    return NotificationListener<UserScrollNotification>(
      onNotification: (notification) {
        if (notification.direction != ScrollDirection.idle &&
            _scrollJumpActive) {
          _scrollJumpGeneration++;
          _scrollJumpActive = false;
        }
        return false;
      },
      child: CustomScrollView(
        key: ValueKey(('meeting-transcript', widget.meeting.id)),
        controller: _transcriptScroll,
        slivers: [
          ...leadingSlivers,
          if (historical != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  tokens.spaceLg,
                  tokens.spaceMd,
                  tokens.spaceLg,
                  0,
                ),
                child: _buildHistoricalRevision(context, historical),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              tokens.spaceLg,
              tokens.spaceMd,
              tokens.spaceLg,
              tokens.spaceXl,
            ),
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                final source = row.input;
                final active = isSelected(row);
                final highlighted = _isHighlighted(source);
                final linkedNotes = notes
                    .where((n) => _noteLinkedToTurn(n, source))
                    .toList();
                final alwaysShowActions =
                    active || highlighted || rows.length == 1;

                return Padding(
                  key: _turnKeyFor(source),
                  padding: EdgeInsets.only(bottom: tokens.spaceMd),
                  child: _TranscriptTurnCard(
                    source: source,
                    meetingTimezone: widget.meeting.timezone,
                    active: active,
                    highlighted: highlighted,
                    alwaysShowActions: alwaysShowActions,
                    busy: c.busy,
                    linkedNoteCount: linkedNotes.length,
                    onSelect: () => _act(() async {
                      await c.inspectCitation(
                        SourceRef(
                          sourceId: source.sourceId,
                          revision: source.revision,
                        ),
                      );
                      if (mounted) {
                        setState(() {
                          _visibleTurnIndex = index;
                          _highlightedSourceId = source.sourceId;
                          _highlightedRevision = source.revision;
                        });
                      }
                    }),
                    onEdit: () => _editTranscript(source),
                    onDelete: () => _deleteTranscript(source),
                    onTapNotes: linkedNotes.isEmpty
                        ? null
                        : () {
                            setState(() {
                              _focusedNoteId = linkedNotes.first.id;
                              _marginVisible = true;
                              _marginTab = _MarginTab.notes;
                              final wide =
                                  MediaQuery.sizeOf(context).width >=
                                  _wideMarginBreakpoint;
                              if (!wide) _activeTab = MeetingDetailTab.notes;
                            });
                          },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoricalRevision(
    BuildContext context,
    ({SourceInput pinned, SourceInput latest}) historical,
  ) {
    final (:pinned, :latest) = historical;
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final highlighted =
        _highlightedRevision == pinned.revision && _isHighlighted(pinned);
    return Material(
      key: _turnKeyFor(pinned),
      color: highlighted
          ? tokens.accentSoft.withValues(alpha: tokens.isDark ? 0.45 : 0.55)
          : tokens.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        side: BorderSide(
          color: highlighted ? tokens.accent : tokens.borderStrong,
          width: highlighted ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(tokens.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Historical revision (rev ${pinned.revision})',
              style: theme.textTheme.titleSmall,
            ),
            SizedBox(height: tokens.spaceSm),
            SelectionArea(
              child: Text(pinned.content, style: theme.textTheme.bodyLarge),
            ),
            SizedBox(height: tokens.spaceSm),
            TextButton(
              onPressed: c.busy || _openingCitation
                  ? null
                  : () => _jumpToCitation(
                      SourceRef(
                        sourceId: latest.sourceId,
                        revision: latest.revision,
                      ),
                    ),
              child: const Text('Return to latest revision'),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Summary / Meeting Account Tab
  // ---------------------------------------------------------------------------

  Widget _buildSummaryView(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final config = c.providerForRole(ProviderRole.memory);
    final canSynthesize =
        !_synthesizing &&
        !_openingCitation &&
        !c.providerBusy &&
        config != null;
    final accountFuture = _accountData ??= _readAccountData();

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        tokens.spaceLg,
        tokens.spaceLg,
        tokens.spaceLg,
        tokens.spaceXl,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Summary & evidence',
                          style: theme.textTheme.titleLarge,
                        ),
                        SizedBox(height: tokens.spaceXs),
                        Text(
                          'Evidence-linked meeting account. Click any citation to jump directly to that transcript turn.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _synthesizing || _openingCitation
                        ? null
                        : () => setState(
                            () => _activeTab = MeetingDetailTab.transcript,
                          ),
                    child: const Text('Close'),
                  ),
                ],
              ),
              SizedBox(height: tokens.spaceMd),
              // Provider gating & cost disclosure card
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(tokens.radiusLg),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Padding(
                  padding: tokens.cardPadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        config == null
                            ? 'Connect a provider to synthesize this meeting.'
                            : 'Synthesize once may send this meeting’s eligible sources '
                                  'and existing account to ${config.routeLabel}. '
                                  'Run next window step sends a window or selected original spans '
                                  'and notes for reconciliation. Each action can incur charges and '
                                  'makes at most one request.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                      SizedBox(height: tokens.spaceMd),
                      Wrap(
                        spacing: tokens.spaceSm,
                        runSpacing: tokens.spaceSm,
                        children: [
                          FilledButton(
                            onPressed: canSynthesize
                                ? () => _synthesize()
                                : null,
                            child: const Text('Synthesize once'),
                          ),
                          FilledButton.tonal(
                            onPressed: canSynthesize
                                ? () => _synthesize(windowed: true)
                                : null,
                            child: const Text('Run next window step'),
                          ),
                          if (_synthesizing)
                            TextButton(
                              onPressed: c.cancel,
                              child: const Text('Cancel synthesis'),
                            ),
                          if (config == null &&
                              widget.onOpenConnections != null)
                            TextButton.icon(
                              onPressed: widget.onOpenConnections,
                              icon: const Icon(Icons.hub_outlined, size: 16),
                              label: const Text('Connection settings'),
                            ),
                        ],
                      ),
                      if (_synthesizing) ...[
                        SizedBox(height: tokens.spaceMd),
                        const DuoLoader.inline(
                          semanticLabel: 'Preparing the summary',
                        ),
                      ],
                      if (c.backgroundSynthesisRunning) ...[
                        SizedBox(height: tokens.spaceSm),
                        Text(
                          'Background synthesis is running.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.info,
                          ),
                        ),
                      ],
                      if (_synthesisOutcome case final message?) ...[
                        SizedBox(height: tokens.spaceSm),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_synthesisFailed) ...[
                              const DuoMark(
                                key: ValueKey('duo-synthesis-error'),
                                size: 24,
                                pose: DuoPose.error,
                              ),
                              SizedBox(width: tokens.spaceSm),
                            ],
                            Expanded(
                              child: Text(
                                message,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              SizedBox(height: tokens.spaceLg),
              FutureBuilder<(PageSnapshot?, List<MeetingSynthesisJob>)>(
                future: accountFuture,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Text(
                      'Could not read the local meeting account.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: tokens.danger,
                      ),
                    );
                  }
                  if (snapshot.data case (final page, final jobs)) {
                    return _buildAccountDetails(context, page, jobs);
                  }
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('Loading meeting account…'),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAccountDetails(
    BuildContext context,
    PageSnapshot? snapshot,
    List<MeetingSynthesisJob> jobs,
  ) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (snapshot == null)
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surfaceSubtle,
              borderRadius: BorderRadius.circular(tokens.radiusLg),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Padding(
              padding: tokens.cardPadding,
              child: const Text('No meeting account yet.'),
            ),
          )
        else if (snapshot.health != EvidenceHealth.supported)
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.warningSoft,
              borderRadius: BorderRadius.circular(tokens.radiusLg),
              border: Border.all(color: tokens.warning.withValues(alpha: 0.4)),
            ),
            child: Padding(
              padding: tokens.cardPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    snapshot.health == EvidenceHealth.sourceRemoved
                        ? 'The account was removed because its source was deleted.'
                        : 'This account is stale because its transcript changed.',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: tokens.warning,
                    ),
                  ),
                  SizedBox(height: tokens.spaceXs),
                  if (c.sources.isEmpty)
                    const Text(
                      'Add a finalized transcript before rebuilding this account.',
                    )
                  else
                    Text(
                      c.backgroundSynthesisEnabled &&
                              !c.backgroundSynthesisWaiting &&
                              !c.backgroundSynthesisPaused
                          ? 'Background synthesis can rebuild it from the current transcript.'
                          : 'Select Synthesize once to repair it from the current transcript.',
                    ),
                ],
              ),
            ),
          )
        else if (snapshot.page case final page?) ...[
          Row(
            children: [
              Icon(Icons.verified_outlined, size: 17, color: tokens.success),
              SizedBox(width: tokens.spaceXs),
              Text(
                'Account revision ${snapshot.revision} · Evidence linked',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: tokens.success,
                ),
              ),
            ],
          ),
          SizedBox(height: tokens.spaceMd),
          for (final block in page.blocks)
            Padding(
              padding: EdgeInsets.only(bottom: tokens.spaceMd),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(tokens.radiusLg),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Padding(
                  padding: tokens.cardPadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(block.heading, style: theme.textTheme.titleMedium),
                      SizedBox(height: tokens.spaceSm),
                      SelectableText(
                        block.body,
                        style: theme.textTheme.bodyLarge,
                      ),
                      if (block.evidence.isNotEmpty) ...[
                        SizedBox(height: tokens.spaceMd),
                        Wrap(
                          spacing: tokens.spaceSm,
                          runSpacing: tokens.spaceXs,
                          children: [
                            for (final (i, ref) in block.evidence.indexed)
                              ActionChip(
                                backgroundColor: tokens.citationBg,
                                side: BorderSide(color: tokens.citationBorder),
                                avatar: Icon(
                                  Icons.subdirectory_arrow_right,
                                  size: 15,
                                  color: tokens.citationText,
                                ),
                                label: Text(
                                  'Source ${i + 1} · r${ref.revision}'
                                  '${ref.startUtf16 == null ? '' : ' · ${ref.startUtf16}–${ref.endUtf16}'}',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: tokens.citationText,
                                  ),
                                ),
                                onPressed: _synthesizing || _openingCitation
                                    ? null
                                    : () => _jumpToCitation(ref),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ] else
          const Text(
            'This account is unavailable because its evidence is unavailable.',
          ),
        if (jobs.isNotEmpty) ...[
          SizedBox(height: tokens.spaceMd),
          Divider(color: tokens.borderSubtle),
          SizedBox(height: tokens.spaceSm),
          Text('Recent synthesis jobs', style: theme.textTheme.titleSmall),
          SizedBox(height: tokens.spaceSm),
          for (final job in jobs)
            Padding(
              padding: EdgeInsets.only(bottom: tokens.spaceXs),
              child: Material(
                color: tokens.surface,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  side: BorderSide(color: tokens.borderSubtle),
                ),
                child: ExpansionTile(
                  key: ValueKey(job.id),
                  tilePadding: EdgeInsets.symmetric(horizontal: tokens.spaceMd),
                  childrenPadding: EdgeInsets.fromLTRB(
                    tokens.spaceMd,
                    0,
                    tokens.spaceMd,
                    tokens.spaceMd,
                  ),
                  title: Text(
                    '${job.sourceId} / r${job.sourceRevision}',
                    style: theme.textTheme.labelLarge,
                  ),
                  subtitle: Text(_jobSummary(job)),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  expandedAlignment: Alignment.centerLeft,
                  children: [
                    SelectableText('Job ${job.id} · ${job.attempts} claim(s)'),
                    if (job.totalWindows case final total?) ...[
                      Text(
                        '${job.completedWindows ?? total} of $total windows reviewed',
                      ),
                      if (job.receipt == null &&
                          job.status != 'cancelled' &&
                          job.reason != 'long_scope_limit')
                        Text(switch (job.completedWindows ?? 0) {
                          final done when done < total =>
                            '${total - done} windows and reconciliation remaining.',
                          _ when job.reconciliationSaved =>
                            'Publication remaining.',
                          _ => 'Reconciliation and publication remaining.',
                        }),
                    ],
                    if (job.hasUncheckpointedAttempt &&
                        job.status != 'cancelled' &&
                        job.reason != 'long_scope_limit')
                      const Text(
                        'This stage was admitted and has no saved result. It may have '
                        'incurred a charge. If interrupted, use Run next window step to retry.',
                      ),
                    if (job.receipt case final receipt?) ...[
                      SelectableText(
                        'Receipt ${receipt.operationId} · sequence ${receipt.sequence}',
                      ),
                      SelectableText(
                        'Covered revisions\n${job.coverage.map((ref) => '${ref.sourceId} / r${ref.revision}').join('\n')}',
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  String _jobSummary(MeetingSynthesisJob job) => switch (job.status) {
    'completed' =>
      job.receipt!.changedRevisions.isEmpty
          ? 'Completed · account unchanged'
          : 'Completed · account revision ${job.receipt!.changedRevisions.values.single}',
    'blocked' => 'Blocked · ${_synthesisReason(job.reason)}',
    'deferred' => 'Deferred · ${_synthesisReason(job.reason)}',
    'in_progress' =>
      '${job.completedWindows} of ${job.totalWindows} windows reviewed',
    'cancelled' => 'Superseded or cancelled',
    'leased' => 'Claimed',
    'pending' => 'Pending',
    _ => job.status,
  };

  // ---------------------------------------------------------------------------
  // Right Margin (Wide) & Inline Notes / Follow-ups Panes
  // ---------------------------------------------------------------------------

  Widget _buildMarginColumn(
    BuildContext context, {
    required List<SourceSnapshot> rows,
    required List<MeetingNote> notes,
    required int headsUpCount,
  }) {
    final tokens = AgpThemeTokens.of(context);
    return Material(
      color: tokens.sidebarSurface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.spaceMd,
              tokens.spaceSm,
              tokens.spaceMd,
              tokens.spaceSm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: SegmentedButton<_MarginTab>(
                    showSelectedIcon: false,
                    style: ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      ),
                    ),
                    segments: [
                      ButtonSegment<_MarginTab>(
                        value: _MarginTab.notes,
                        label: Text(
                          notes.isEmpty ? 'Notes' : 'Notes (${notes.length})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ButtonSegment<_MarginTab>(
                        value: _MarginTab.headsUp,
                        label: Text(
                          headsUpCount == 0
                              ? 'Follow-ups'
                              : 'Follow-ups ($headsUpCount)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    selected: {_marginTab},
                    onSelectionChanged: (values) =>
                        setState(() => _marginTab = values.first),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.borderSubtle),
          Expanded(
            child: _marginTab == _MarginTab.notes
                ? _buildNotesPane(
                    context,
                    rows: rows,
                    notes: notes,
                    inlineTab: false,
                  )
                : _buildHeadsUpPane(context, inlineTab: false),
          ),
        ],
      ),
    );
  }

  Widget _buildNotesPane(
    BuildContext context, {
    required List<SourceSnapshot> rows,
    required List<MeetingNote> notes,
    required bool inlineTab,
  }) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final sectionTurn = _sectionTurn(rows);
    final sectionIndex = rows.isEmpty
        ? 0
        : _visibleTurnIndex.clamp(0, rows.length - 1);
    final sectionSpeech = sectionTurn == null
        ? null
        : speechSource(sectionTurn.input);
    final passageRef = _selectedPassageRef();
    final filteredNotes = _filterNotesToSection && sectionTurn != null
        ? notes.where((n) => _noteLinkedToTurn(n, sectionTurn.input)).toList()
        : notes;

    return ListView(
      padding: EdgeInsets.all(tokens.spaceMd),
      children: [
        if (inlineTab) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  'Meeting notes',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              TextButton.icon(
                onPressed: () =>
                    setState(() => _activeTab = MeetingDetailTab.transcript),
                icon: const Icon(Icons.arrow_back, size: 16),
                label: const Text('Transcript'),
              ),
            ],
          ),
          SizedBox(height: tokens.spaceSm),
        ],
        if (sectionTurn != null) ...[
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: tokens.spaceSm,
                vertical: tokens.spaceXs + 2,
              ),
              child: Row(
                children: [
                  Icon(Icons.link, size: 14, color: tokens.accent),
                  SizedBox(width: tokens.spaceXs),
                  Expanded(
                    child: Text(
                      sectionSpeech != null
                          ? 'In view · ${sectionSpeech.time}'
                          : 'In view · Segment ${sectionIndex + 1}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (notes.isNotEmpty)
                    InkWell(
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      onTap: () => setState(
                        () => _filterNotesToSection = !_filterNotesToSection,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          _filterNotesToSection ? 'Show all' : 'This section',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.accent,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(height: tokens.spaceSm),
        ],
        // Inline note composer
        Material(
          color: tokens.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            side: BorderSide(color: tokens.borderSubtle),
          ),
          child: Padding(
            padding: EdgeInsets.all(tokens.spaceMd),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _noteEditor,
                  focusNode: _noteFocus,
                  onChanged: (text) {
                    if (_editingNoteId != null ||
                        _draftStarted ||
                        text.isEmpty) {
                      return;
                    }
                    setState(() {
                      _draftStarted = true;
                      _draftAnchor = widget.capture?.markNow(widget.meeting.id);
                    });
                  },
                  decoration: InputDecoration(
                    labelText: _editingNoteId == null
                        ? 'Add a meeting note'
                        : 'Edit meeting note',
                    errorText: _noteError,
                  ),
                  minLines: 2,
                  maxLines: 5,
                  maxLength: maxMeetingNoteLength,
                ),
                if (_editingNoteId == null && _draftAnchor != null)
                  Padding(
                    padding: EdgeInsets.only(bottom: tokens.spaceXs),
                    child: Text(
                      'Recording time attached.',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.info,
                      ),
                    ),
                  ),
                if (_editingNoteId == null &&
                    _draftAnchor == null &&
                    passageRef != null)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Attach selected transcript segment'),
                    value: _attachPassage,
                    onChanged: (value) =>
                        setState(() => _attachPassage = value ?? false),
                  ),
                SizedBox(height: tokens.spaceXs),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: tokens.spaceSm,
                  children: [
                    if (_editingNoteId != null)
                      TextButton(
                        onPressed: () => setState(_resetNoteDraft),
                        child: const Text('Cancel edit'),
                      ),
                    FilledButton(
                      onPressed: _saveNote,
                      child: Text(
                        _editingNoteId == null ? 'Save note' : 'Save edit',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: tokens.spaceMd),
        if (filteredNotes.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: tokens.spaceMd),
            child: Text(
              _filterNotesToSection
                  ? 'No notes linked to this transcript section.'
                  : 'No notes yet. Notes always save locally first.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
              textAlign: TextAlign.center,
            ),
          )
        else
          for (final note in filteredNotes)
            Padding(
              padding: EdgeInsets.only(bottom: tokens.spaceSm),
              child: _NoteMarginCard(
                note: note,
                highlighted:
                    note.id == _focusedNoteId ||
                    (sectionTurn != null &&
                        _noteLinkedToTurn(note, sectionTurn.input)),
                suggestionStatus: c.noteSuggestions.status(note.link),
                hasReadySuggestion: c.noteSuggestions.ready(note.link) != null,
                suggestionContext: c.notes.suggestionContext(note),
                onOpenPassage: _openNotePassage,
                onReviewSuggestion: note.author == 'user'
                    ? () async {
                        await showNoteSuggestion(
                          context,
                          c.noteSuggestions,
                          note.link,
                        );
                        if (mounted) setState(() {});
                      }
                    : null,
                onEdit: () {
                  setState(() {
                    _editingNoteId = note.id;
                    _noteEditor.text = note.text;
                    _draftStarted = false;
                    _draftAnchor = null;
                    _attachPassage = false;
                    _noteError = null;
                  });
                  _noteFocus.requestFocus();
                },
                onDelete: () => _deleteNote(note),
              ),
            ),
      ],
    );
  }

  Widget _buildHeadsUpPane(BuildContext context, {required bool inlineTab}) {
    final detector = widget.headsUp;
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);

    if (detector == null) {
      return ListView(
        padding: EdgeInsets.all(tokens.spaceMd),
        children: [
          if (inlineTab)
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Follow-ups & heads-up',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _activeTab = MeetingDetailTab.transcript),
                  icon: const Icon(Icons.arrow_back, size: 16),
                  label: const Text('Transcript'),
                ),
              ],
            ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: tokens.spaceLg),
            child: Text(
              'No follow-ups to review yet.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      );
    }

    return ListenableBuilder(
      listenable: detector,
      builder: (context, _) {
        final items = detector.items(widget.meeting.id);
        final visible = items
            .where((item) => _showDismissedHeadsUp || !item.dismissed)
            .toList();
        final zone = detector.timeZone;
        final drafts = {
          for (final item in visible) item.id: headsUpCalendarFields(item),
        };
        return ListView(
          padding: EdgeInsets.all(tokens.spaceMd),
          children: [
            if (inlineTab) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Follow-ups & heads-up',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(
                      () => _activeTab = MeetingDetailTab.transcript,
                    ),
                    icon: const Icon(Icons.arrow_back, size: 16),
                    label: const Text('Transcript'),
                  ),
                ],
              ),
              SizedBox(height: tokens.spaceSm),
            ],
            if (detector.issue case final issue?) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.warningSoft,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                ),
                child: Padding(
                  padding: EdgeInsets.all(tokens.spaceSm),
                  child: Text(
                    issue,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.warning,
                    ),
                  ),
                ),
              ),
              SizedBox(height: tokens.spaceSm),
            ],
            Padding(
              padding: EdgeInsets.only(bottom: tokens.spaceSm),
              child: Material(
                color: tokens.surfaceSubtle,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  side: BorderSide(color: tokens.borderSubtle),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: tokens.spaceSm + 2,
                  ),
                  title: Text(
                    'Your time zone',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    zone.isEmpty
                        ? 'Set it so meeting dates can become calendar events'
                        : zone,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  trailing: Icon(
                    Icons.edit_outlined,
                    size: 16,
                    color: tokens.textSecondary,
                  ),
                  onTap: () => _editHeadsUpTimeZone(zone),
                ),
              ),
            ),
            if (visible.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: tokens.spaceLg),
                child: Column(
                  children: [
                    const DuoMark(size: 40, pose: DuoPose.waving),
                    SizedBox(height: tokens.spaceSm),
                    Text(
                      'No follow-ups to review yet.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            for (final item in visible)
              Padding(
                padding: EdgeInsets.only(bottom: tokens.spaceSm),
                child: _HeadsUpMarginCard(
                  item: item,
                  draft: drafts[item.id]!,
                  calendarReceipt: _calendarReceipts[item.id],
                  onEditTitle: () => _editHeadsUpTitle(item),
                  onToggleDismiss: () => _toggleHeadsUpDismissed(item),
                  onCalendarDraft: () =>
                      _openCalendarDraft(item, drafts[item.id]!),
                  onJumpToTurn: _jumpToEvidenceTurn,
                  onOpenReceiptUrl: (Uri url) async {
                    try {
                      await c.integrations.openUrl(url);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Could not open the event.'),
                          ),
                        );
                      }
                    }
                  },
                ),
              ),
            if (items.any((item) => item.dismissed))
              CheckboxListTile(
                dense: true,
                value: _showDismissedHeadsUp,
                onChanged: (value) =>
                    setState(() => _showDismissedHeadsUp = value ?? false),
                title: const Text('Show dismissed'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
              ),
          ],
        );
      },
    );
  }
}

// =============================================================================
// Sub-widgets
// =============================================================================

class _MetaBadge extends StatelessWidget {
  const _MetaBadge({
    required this.icon,
    required this.label,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final fg = highlighted ? tokens.recording : tokens.textSecondary;
    final bg = highlighted ? tokens.recordingSoft : tokens.surfaceSubtle;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkspaceTabButton extends StatelessWidget {
  const _WorkspaceTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onPressed;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: selected ? tokens.accentSoft : Colors.transparent,
        foregroundColor: selected ? tokens.accent : tokens.textSecondary,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(
            color: selected
                ? tokens.accent.withValues(alpha: 0.35)
                : Colors.transparent,
          ),
        ),
      ),
      icon: Icon(icon, size: 16),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          if (badgeCount > 0) ...[
            const SizedBox(width: 6),
            DecoratedBox(
              decoration: BoxDecoration(
                color: selected ? tokens.accent : tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                child: Text(
                  '$badgeCount',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected
                        ? tokens.accentForeground
                        : tokens.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TranscriptTurnCard extends StatefulWidget {
  const _TranscriptTurnCard({
    required this.source,
    required this.meetingTimezone,
    required this.active,
    required this.highlighted,
    required this.alwaysShowActions,
    required this.busy,
    required this.linkedNoteCount,
    required this.onSelect,
    required this.onEdit,
    required this.onDelete,
    this.onTapNotes,
  });

  final SourceInput source;
  final String meetingTimezone;
  final bool active;
  final bool highlighted;
  final bool alwaysShowActions;
  final bool busy;
  final int linkedNoteCount;
  final VoidCallback onSelect;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onTapNotes;

  @override
  State<_TranscriptTurnCard> createState() => _TranscriptTurnCardState();
}

class _TranscriptTurnCardState extends State<_TranscriptTurnCard> {
  bool _hovered = false;

  Color _speakerTint(AgpThemeTokens tokens, String speaker) {
    final palette = <Color>[
      tokens.accent,
      tokens.info,
      tokens.success,
      tokens.warning,
    ];
    final hash = speaker.codeUnits.fold<int>(0, (acc, c) => acc + c);
    return palette[hash % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final source = widget.source;
    final speech = speechSource(source);
    final timeLabel =
        speech?.time ??
        MaterialLocalizations.of(context)
            .formatMediumDate(source.recordedAt.toLocal());
    final speakerLabel =
        speech?.speaker ??
        (isGeneratedTranscript(source)
            ? 'Generated transcript'
            : 'Imported transcript');
    final speakerColor = _speakerTint(tokens, speakerLabel);
    final showInlineActions = widget.alwaysShowActions || _hovered;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: widget.highlighted
            ? tokens.accentSoft.withValues(alpha: tokens.isDark ? 0.45 : 0.55)
            : widget.active
            ? tokens.surfaceElevated
            : _hovered
            ? tokens.surfaceHover.withValues(alpha: 0.45)
            : tokens.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusLg),
          side: BorderSide(
            color: widget.highlighted
                ? tokens.accent
                : widget.active
                ? tokens.borderStrong
                : tokens.borderSubtle,
            width: widget.highlighted ? 1.5 : 1.0,
          ),
        ),
        child: Padding(
          padding: EdgeInsets.all(tokens.spaceMd),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Turn header: speaker badge + timestamp + linked notes / menu
              InkWell(
                borderRadius: BorderRadius.circular(tokens.radiusSm),
                onTap: widget.onSelect,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: tokens.spaceSm,
                          runSpacing: tokens.spaceXs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: speakerColor.withValues(
                                  alpha: tokens.isDark ? 0.22 : 0.12,
                                ),
                                borderRadius: BorderRadius.circular(
                                  tokens.radiusSm,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                child: Text(
                                  speakerLabel,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: speakerColor,
                                  ),
                                ),
                              ),
                            ),
                            Text(
                              timeLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.textMuted,
                              ),
                            ),
                            if (speech != null)
                              Text(
                                speech.route,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: tokens.textMuted,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                      if (widget.linkedNoteCount > 0 &&
                          widget.onTapNotes != null)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            foregroundColor: tokens.accent,
                          ),
                          onPressed: widget.onTapNotes,
                          icon: const Icon(
                            Icons.sticky_note_2_outlined,
                            size: 14,
                          ),
                          label: Text(
                            '${widget.linkedNoteCount} ${widget.linkedNoteCount == 1 ? 'note' : 'notes'}',
                          ),
                        ),
                      if (!showInlineActions)
                        PopupMenuButton<String>(
                          tooltip: 'Transcript segment actions',
                          icon: Icon(
                            Icons.more_horiz,
                            size: 18,
                            color: tokens.textMuted,
                          ),
                          onSelected: (value) {
                            if (value == 'edit') widget.onEdit();
                            if (value == 'delete') widget.onDelete();
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'edit',
                              enabled: !widget.busy,
                              child: const Text('Edit text'),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              enabled: !widget.busy,
                              child: const Text('Delete text'),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: tokens.spaceSm),
              // Transcript text body
              SelectionArea(
                child: Text(
                  source.content,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    height: 1.6,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              // Contextual action bar (shown on active/hovered/single turn)
              if (showInlineActions) ...[
                SizedBox(height: tokens.spaceSm),
                Wrap(
                  spacing: tokens.spaceSm,
                  runSpacing: tokens.spaceXs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: tokens.textSecondary,
                      ),
                      onPressed: widget.busy ? null : widget.onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 15),
                      label: const Text('Edit text'),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: tokens.danger,
                      ),
                      onPressed: widget.busy ? null : widget.onDelete,
                      icon: const Icon(Icons.delete_outline, size: 15),
                      label: const Text('Delete text'),
                    ),
                  ],
                ),
              ],
              if (widget.active) ...[
                Theme(
                  data: theme.copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: EdgeInsets.only(bottom: tokens.spaceXs),
                    title: Text(
                      'Transcript details',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: tokens.textMuted,
                      ),
                    ),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        '${source.sourceId} / revision ${source.revision}\n'
                        'Meeting: ${source.meetingId}\n'
                        'Recorded: ${formatRecordingTime(context, source.recordedAt, offset: true)}\n'
                        'Speaker identity: ${source.speakerPersonId ?? 'unassigned'}',
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        'Meeting timezone: ${widget.meetingTimezone}',
                        style: theme.textTheme.bodySmall,
                      ),
                      if (source case SourceInput(
                        :final startMs?,
                        :final endMs?,
                      ))
                        Text(
                          '${startMs / 1000}–${endMs / 1000} s'
                          '${source.sourceId.startsWith('asr/') ? ' on the saved track epoch' : ''}',
                          style: theme.textTheme.bodySmall,
                        ),
                      if (source.reason case final reason?)
                        Text(
                          'Correction: $reason',
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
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

class _NoteMarginCard extends StatelessWidget {
  const _NoteMarginCard({
    required this.note,
    required this.highlighted,
    required this.suggestionStatus,
    required this.hasReadySuggestion,
    required this.suggestionContext,
    required this.onOpenPassage,
    required this.onReviewSuggestion,
    required this.onEdit,
    required this.onDelete,
  });

  final MeetingNote note;
  final bool highlighted;
  final String? suggestionStatus;
  final bool hasReadySuggestion;
  final List<SourceRef> suggestionContext;
  final ValueChanged<SourceRef> onOpenPassage;
  final VoidCallback? onReviewSuggestion;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(
          color: highlighted ? tokens.accent : tokens.borderSubtle,
          width: highlighted ? 1.3 : 1.0,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(tokens.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SelectableText(
                    note.text,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Edit note',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: onEdit,
                ),
                IconButton(
                  tooltip: 'Delete note',
                  visualDensity: VisualDensity.compact,
                  iconSize: 17,
                  color: tokens.danger,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: onDelete,
                ),
              ],
            ),
            SizedBox(height: tokens.spaceXs),
            Text(
              note.label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
            if (suggestionStatus case final status?) ...[
              SizedBox(height: tokens.spaceXs),
              Text(
                status,
                style: theme.textTheme.labelSmall?.copyWith(color: tokens.info),
              ),
            ],
            if (note.correctedAt case final correctedAt?) ...[
              SizedBox(height: tokens.spaceXs),
              Text(
                'Corrected by you in chat · ${formatRecordingTime(context, correctedAt)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ],
            if (note.citation != null ||
                suggestionContext.isNotEmpty ||
                onReviewSuggestion != null) ...[
              SizedBox(height: tokens.spaceXs),
              Wrap(
                spacing: tokens.spaceXs,
                runSpacing: 2,
                children: [
                  if (note.citation case final ref?)
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      onPressed: () => onOpenPassage(ref),
                      child: const Text('Open cited passage'),
                    ),
                  for (final ref in suggestionContext)
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      onPressed: () => onOpenPassage(ref),
                      child: const Text('Open accepted transcript context'),
                    ),
                  if (onReviewSuggestion != null)
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      onPressed: onReviewSuggestion,
                      child: Text(
                        hasReadySuggestion
                            ? 'Review suggestion…'
                            : 'Review wording…',
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HeadsUpMarginCard extends StatelessWidget {
  const _HeadsUpMarginCard({
    required this.item,
    required this.draft,
    required this.calendarReceipt,
    required this.onEditTitle,
    required this.onToggleDismiss,
    required this.onCalendarDraft,
    required this.onJumpToTurn,
    required this.onOpenReceiptUrl,
  });

  final HeadsUpItem item;
  final HeadsUpCalendarFields draft;
  final IntegrationReceipt? calendarReceipt;
  final VoidCallback onEditTitle;
  final VoidCallback onToggleDismiss;
  final VoidCallback onCalendarDraft;
  final ValueChanged<FinalizedSpeechTurn> onJumpToTurn;
  final ValueChanged<Uri> onOpenReceiptUrl;

  String _kindLabel(HeadsUpRevision revision, [HeadsUpCalendarFields? fields]) {
    if (revision.action case final action?) {
      if (headsUpAction(action.name) case final type?) {
        return [
          type.label,
          if (action.args case final args?
              when fields == null || (fields.event?.date.isNotEmpty ?? false))
            type.describe(args)
          else
            'Date and time need review',
        ].join(' · ');
      }
    }
    return switch (revision.kind) {
      HeadsUpKind.proposal => 'Proposal',
      HeadsUpKind.agreed => 'Agreement',
      HeadsUpKind.corrected => 'Correction',
      HeadsUpKind.conflict => 'Conflicting accounts',
      HeadsUpKind.action => 'Action',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final latest = item.history.last;
    final canCalendar =
        !item.dismissed &&
        const {
          HeadsUpKind.agreed,
          HeadsUpKind.corrected,
          HeadsUpKind.action,
        }.contains(latest.kind);
    final showFullTurns = draft.event != null;

    return Material(
      color: tokens.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: ExpansionTile(
        key: ValueKey(item.id),
        initiallyExpanded: !item.dismissed || draft.event != null,
        tilePadding: EdgeInsets.symmetric(horizontal: tokens.spaceMd),
        childrenPadding: EdgeInsets.fromLTRB(
          tokens.spaceMd,
          0,
          tokens.spaceMd,
          tokens.spaceMd,
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        leading: item.dismissed
            ? null
            : const DuoMark(size: 30, pose: DuoPose.headsUp, animate: false),
        title: Text(headsUpTitle(item), style: theme.textTheme.titleSmall),
        subtitle: Text(
          [
            _kindLabel(latest, draft),
            if (item.editedTitle != null) 'Edited',
            if (item.dismissed) 'Dismissed',
          ].join(' · '),
          style: theme.textTheme.labelSmall,
        ),
        children: [
          for (final evidence in latest.evidence)
            Padding(
              padding: EdgeInsets.only(bottom: tokens.spaceSm),
              child: InkWell(
                borderRadius: BorderRadius.circular(tokens.radiusSm),
                onTap: () => onJumpToTurn(evidence.turn),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${evidence.turn.speaker} · '
                        '${(evidence.turn.startMs / 1000).toStringAsFixed(1)}–'
                        '${(evidence.turn.endMs / 1000).toStringAsFixed(1)} s',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.accent,
                        ),
                      ),
                      SelectableText(
                        '“${evidence.quote}”',
                        style: theme.textTheme.bodySmall,
                      ),
                      if (showFullTurns && evidence.quote != evidence.turn.text)
                        SelectableText(
                          'Full turn: “${evidence.turn.text}”',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          if (item.history.length > 1)
            ExpansionTile(
              key: ValueKey('${item.id}-history'),
              tilePadding: EdgeInsets.zero,
              title: Text(
                'Earlier versions (${item.history.length - 1})',
                style: theme.textTheme.labelMedium,
              ),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final rev in item.history.reversed.skip(1))
                  Padding(
                    padding: EdgeInsets.only(bottom: tokens.spaceXs),
                    child: Text(
                      '${_kindLabel(rev)} · ${rev.title}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          if (calendarReceipt case final receipt?) ...[
            SizedBox(height: tokens.spaceXs),
            Wrap(
              spacing: tokens.spaceXs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 15,
                  color: tokens.success,
                ),
                Text(
                  'Calendar event confirmed',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.success,
                  ),
                ),
                if (receipt.sourceUrl case final url?)
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => onOpenReceiptUrl(url),
                    child: const Text('Open event'),
                  ),
              ],
            ),
          ],
          SizedBox(height: tokens.spaceXs),
          Wrap(
            spacing: tokens.spaceXs,
            runSpacing: tokens.spaceXs,
            children: [
              if (!item.dismissed)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: onEditTitle,
                  child: const Text('Edit title'),
                ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: onToggleDismiss,
                child: Text(item.dismissed ? 'Restore' : 'Dismiss'),
              ),
              if (canCalendar)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: onCalendarDraft,
                  icon: const Icon(Icons.event_outlined, size: 15),
                  label: Text(
                    draft.start.isNotEmpty && draft.event != null
                        ? 'Approve event'
                        : 'Calendar draft',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EditHeadsUpTitleDialog extends StatelessWidget {
  const _EditHeadsUpTitleDialog({required this.initial});

  final String initial;

  @override
  Widget build(BuildContext context) {
    final form = GlobalKey<FormState>();
    var value = initial;
    void save() {
      if (form.currentState!.validate()) Navigator.pop(context, value);
    }

    return AlertDialog(
      title: const Text('Edit follow-up title'),
      content: Form(
        key: form,
        child: TextFormField(
          autofocus: true,
          initialValue: initial,
          decoration: const InputDecoration(labelText: 'Title'),
          maxLength: 140,
          onChanged: (text) => value = text,
          validator: (text) => text!.trim().isEmpty ? 'Enter a title.' : null,
          onFieldSubmitted: (_) => save(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: save, child: const Text('Save title')),
      ],
    );
  }
}

class _InlineCalendarDraftDialog extends StatefulWidget {
  const _InlineCalendarDraftDialog({
    required this.item,
    required this.prefill,
    required this.onHandoff,
  });

  final HeadsUpItem item;
  final HeadsUpCalendarFields prefill;
  final Future<IntegrationReceipt?> Function(HeadsUpCalendarDraft) onHandoff;

  @override
  State<_InlineCalendarDraftDialog> createState() =>
      _InlineCalendarDraftDialogState();
}

class _InlineCalendarDraftDialogState
    extends State<_InlineCalendarDraftDialog> {
  final _form = GlobalKey<FormState>();
  late final _prefill = widget.prefill;
  late String _title = switch (_prefill.event?.title) {
    final title? when title.isNotEmpty && widget.item.editedTitle == null =>
      title,
    _ => headsUpTitle(widget.item),
  };
  late String _start = _prefill.start;
  late String _end = _prefill.end;
  late String _zone = _prefill.timezone;
  late String _attendees = _prefill.attendees.join(', ');
  String? _error;
  bool _busy = false;

  List<String> get _emails => _attendees
      .split(',')
      .map((email) => email.trim())
      .where((email) => email.isNotEmpty)
      .toSet()
      .toList();

  Future<void> _send() async {
    if (_busy || !_form.currentState!.validate()) return;
    if (!parseHeadsUpInstant(_end.trim())!
        .isAfter(parseHeadsUpInstant(_start.trim())!)) {
      setState(() => _error = 'End must be after start.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final activeDraft = ModalRoute.of(context)!;
    final navigator = Navigator.of(context);
    try {
      final receipt = await widget.onHandoff((
        itemId: widget.item.id,
        title: _title.trim(),
        start: _start.trim(),
        end: _end.trim(),
        timezone: canonicalTimeZone(_zone.trim())!,
        attendees: List.unmodifiable(_emails),
      ));
      if (!mounted) return;
      if (receipt?.outcome == IntegrationOutcome.sent && activeDraft.isActive) {
        navigator.removeRoute(activeDraft, receipt);
        return;
      }
      setState(() {
        _busy = false;
        if (receipt != null) {
          _error = 'Calendar did not confirm the result. Review the same details to check the event without sending it again.';
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error is IntegrationFailure ? error.message : 'Could not open calendar review. Check the item and calendar connection.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Review calendar draft'),
        content: SizedBox(
          width: 480,
          child: Form(
            key: _form,
            child: ListView(
              shrinkWrap: true,
              children: [
                TextFormField(
                  initialValue: _title,
                  enabled: !_busy,
                  decoration: const InputDecoration(labelText: 'Title'),
                  onChanged: (value) => _title = value,
                  validator: (text) =>
                      text!.trim().isEmpty ? 'Enter a title.' : null,
                  maxLength: 140,
                ),
                if (_prefill.event case final event?
                    when _prefill.start.isEmpty) ...[
                  Padding(
                    padding: EdgeInsets.only(bottom: tokens.spaceSm),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.surfaceSubtle,
                        borderRadius: BorderRadius.circular(tokens.radiusMd),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(tokens.spaceSm + 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              event.date.isEmpty
                                  ? 'Enter the date and time from the quotes.'
                                  : 'Date: ${event.date}. Enter the time.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            for (final source
                                in widget.item.history.last.evidence) ...[
                              const SizedBox(height: 4),
                              SelectableText(
                                '“${source.quote}”',
                                style: theme.textTheme.bodySmall,
                              ),
                              if (source.quote != source.turn.text)
                                SelectableText(
                                  'Full turn: “${source.turn.text}”',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                SizedBox(height: tokens.spaceSm),
                _timeField('Start', _start, (value) => _start = value),
                if (_prefill.event != null && _prefill.start.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: tokens.spaceXs),
                    child: Text(
                      'Check the times against the quotes before you continue.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                SizedBox(height: tokens.spaceSm),
                _timeField('End', _end, (value) => _end = value),
                SizedBox(height: tokens.spaceSm),
                TextFormField(
                  enabled: !_busy,
                  initialValue: _zone,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: 'Timezone',
                    hintText: 'Asia/Beirut',
                  ),
                  onChanged: (value) => _zone = value,
                  validator: (value) => validHeadsUpTimezone(value!.trim())
                      ? null
                      : 'Enter a timezone such as Asia/Beirut.',
                ),
                SizedBox(height: tokens.spaceSm),
                TextFormField(
                  enabled: !_busy,
                  initialValue: _attendees,
                  maxLength: 1000,
                  decoration: const InputDecoration(
                    labelText: 'Attendee emails, separated by commas',
                    helperText:
                        'Verify each address. Add missing invitees by email.',
                  ),
                  onChanged: (value) => _attendees = value,
                  validator: (_) => _emails.every(validHeadsUpEmail)
                      ? null
                      : 'Enter valid attendee emails.',
                ),
                if (_error case final error?) ...[
                  SizedBox(height: tokens.spaceSm),
                  Text(
                    error,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: tokens.danger),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _busy ? null : _send,
            child: Text(_busy ? 'Opening…' : 'Open in calendar review'),
          ),
        ],
      ),
    );
  }

  Widget _timeField(
    String label,
    String initial,
    ValueChanged<String> change,
  ) => TextFormField(
    initialValue: initial,
    enabled: !_busy,
    decoration: InputDecoration(
      labelText: label,
      hintText: '2026-12-03T10:00+02:00',
    ),
    onChanged: change,
    validator: (text) => parseHeadsUpInstant(text!.trim()) != null
        ? null
        : 'Enter a date and time with a UTC offset.',
  );
}

String _synthesisReason(String? code) => switch (code) {
  'oversized_scope' =>
    'This meeting exceeds the full-meeting limit. Use Run next window step.',
  'long_scope_limit' =>
    'The complete evidence exceeds the window or reconciliation limit. '
        'A complete account could not be saved. The transcript remains available.',
  'executor_mismatch' =>
    'Reconnect the provider and model that started this window plan.',
  'context_conflict' ||
  'policy_denied' => 'The archive changed during synthesis.',
  'unfinished_scope' => 'This meeting contains unfinished evidence.',
  'unavailable_account' => 'The existing account requires repair.',
  'invalid_proposal' =>
    'The model did not return a valid evidence-linked account.',
  'attempts_exhausted' => 'The job reached its attempt limit.',
  'background_stage_already_attempted' =>
    'This stage requires an explicit manual retry.',
  'background_already_attempted' => 'This evidence already had a synthesis attempt. A manual retry may incur charges.',
  'executor_failed' =>
    'Synthesis could not finish. Check provider settings and the network.',
  'cancelled' => 'Synthesis cancelled.',
  'provider_timeout' || 'execution_timeout' =>
    'The request timed out. Provider charges may still apply.',
  null => 'No details available.',
  _ => 'Synthesis stopped ($code).',
};

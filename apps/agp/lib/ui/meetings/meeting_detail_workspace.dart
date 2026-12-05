import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:agp_agent/agp_agent.dart' show SummarySection, SummaryTemplate;
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../desktop_capture.dart';
import '../../desktop_capture_host.dart';
import '../../desktop_live_caption.dart';
import '../../desktop_controller.dart';
import '../../desktop_evidence.dart';
import '../../desktop_heads_up.dart';
import '../../desktop_heads_up_calendar.dart';
import '../../desktop_integration_review.dart';
import '../../desktop_integrations.dart';
import '../../desktop_meeting_records.dart';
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
import '../../transcript_limits.dart';
import '../export/export_file.dart';
import '../export/export_menu.dart';
import '../preferences/ui_preferences.dart';
import '../recording/audio_popover.dart'
    show AgpLiveRecordingDot, formatRecordingDuration;
import '../preferences/ui_preferences_store.dart';
import '../theme/agp_theme_tokens.dart';
import 'meeting_facts.dart';
import 'meeting_import_sheet.dart';
import 'meeting_overflow_menu.dart';
import 'summary_template_picker.dart';
import '../duo/duo_loader.dart';
import '../duo/duo_mark.dart';
import '../heads_up/heads_up_card.dart';
import '../heads_up/heads_up_follow_up.dart';
import '../heads_up/heads_up_style.dart';

part 'transcript_editors.dart';

/// A view inside [MeetingDetailWorkspace].
///
/// Summary and Transcript are the main tabs. Notes and Heads Up open in the
/// side panel, which stays beside whichever main tab is showing.
enum MeetingDetailTab { transcript, summary, notes, headsUp }

/// Active section of the Notes and Heads Up panel.
enum _MarginTab { notes, headsUp }

/// Compares transcript sources in chronological and clock-consistent order.
int compareMeetingTranscriptSources(SourceSnapshot a, SourceSnapshot b) =>
    compareTranscriptSources(a.input, b.input);

/// Unified editorial detail workspace for a single [Meeting].
///
/// One header (title, facts, Ask, Export, More actions) above two main tabs:
/// Summary (the evidence-linked meeting account) and Transcript. A Notes and
/// Heads Up panel sits beside them, open by default. The reader can resize or
/// hide it and the app remembers that. Where it cannot fit, it slides over.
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
    this.initialTab,
    this.uiPreferences,
    this.announceCaptions = false,
    this.onAnnounceCaptionsChanged,
    this.liveTranscriptOpen = true,
    this.onLiveTranscriptOpenChanged,
    this.pageWidth,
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

  /// The tab to open. When null, Summary opens if the meeting already has an
  /// account, otherwise Transcript.
  final MeetingDetailTab? initialTab;

  /// Remembers whether the Notes and Heads Up panel is open and its width.
  /// Without it the panel starts open at the default width each time.
  final UiPreferencesStore? uiPreferences;
  final bool announceCaptions;
  final ValueChanged<bool>? onAnnounceCaptionsChanged;
  final bool liveTranscriptOpen;
  final ValueChanged<bool>? onLiveTranscriptOpenChanged;

  /// The width of the page this meeting sits in: everything right of the
  /// sidebar. Notes and Heads Up dock beside the meeting only when it is at
  /// least [MeetingDetailWorkspace.dockedPanelPageWidth]; below that they
  /// slide over. When null, the meeting's own width is used.
  final double? pageWidth;

  /// The narrowest page that keeps Notes and Heads Up docked.
  static const double dockedPanelPageWidth = 900;

  /// Optional test hook returning playable [RecoveryEntry] items for the inline
  /// saved-audio strip without touching disk-backed media libraries.
  @visibleForTesting
  final Future<List<RecoveryEntry>> Function()? savedAudioLoader;
  final int maxExportWavBytes;

  @override
  State<MeetingDetailWorkspace> createState() => _MeetingDetailWorkspaceState();
}

class _MeetingDetailWorkspaceState extends State<MeetingDetailWorkspace> {
  /// The narrowest main column the side panel leaves beside it.
  static const double _minMainWidth = 380;

  /// The transcript's maximum reading width.
  static const double _readingWidth = 860;

  _TranscriptDraft? _transcriptDraft;
  bool _confirmingTranscriptSwitch = false;
  SpeakerNames get _speakerNames => c.selectedSpeakerNames(widget.meeting.id);

  late MeetingDetailTab _activeTab = _mainTab(widget.initialTab);

  /// The main tab for [requested]: Notes and Heads Up open in the panel, so
  /// the main view stays on Transcript.
  static MeetingDetailTab _mainTab(MeetingDetailTab? requested) =>
      switch (requested) {
        MeetingDetailTab.summary => MeetingDetailTab.summary,
        _ => MeetingDetailTab.transcript,
      };

  /// Whether the user (or a citation jump) picked the tab, so the default
  /// must not change it any more.
  bool _tabChosen = false;

  /// The meeting whose default tab was already decided.
  String? _defaultTabFor;
  _MarginTab _marginTab = _MarginTab.notes;

  /// Panel state used when no [MeetingDetailWorkspace.uiPreferences] store
  /// is given, and the width while the reader drags the resize handle.
  bool _localPanelOpen = true;
  double? _draggingPanelWidth;
  double _localPanelWidth = UiPreferences.defaultMeetingPanelWidth;

  /// Whether the last layout had room for the panel beside the main view.
  bool _marginAvailable = true;

  /// Whether the panel is shown over the main view on a narrow layout.
  bool _slideOverOpen = false;

  bool get _marginVisible =>
      widget.uiPreferences?.preferences.meetingPanelOpen ?? _localPanelOpen;

  double get _panelWidth =>
      _draggingPanelWidth ??
      widget.uiPreferences?.preferences.meetingPanelWidth ??
      _localPanelWidth;

  void _setPanelOpen(bool open) {
    setState(() => _localPanelOpen = open);
    unawaited(widget.uiPreferences?.update(meetingPanelOpen: open));
  }

  void _commitPanelWidth(double width) {
    final next = UiPreferences.clampMeetingPanelWidth(width);
    setState(() {
      _draggingPanelWidth = null;
      _localPanelWidth = next;
    });
    unawaited(widget.uiPreferences?.update(meetingPanelWidth: next));
  }

  /// Shows [section] in the panel: docked beside the main view when it fits,
  /// otherwise sliding over it.
  void _showPanel(_MarginTab section) {
    setState(() {
      _marginTab = section;
      if (!_marginAvailable) _slideOverOpen = true;
    });
    if (_marginAvailable && !_marginVisible) _setPanelOpen(true);
  }

  List<SourceSnapshot>? _factsSources;
  MeetingFacts _facts = const MeetingFacts(segments: 0);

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
  bool _synthesisNeedsMore = false;
  bool _openingCitation = false;
  String? _synthesisOutcome;

  /// Whether [_synthesisOutcome] reports a failure (Duo shows the error pose).
  bool _synthesisFailed = false;

  /// The template picked next to "Build summary"; null means the one this
  /// meeting last used, or the default.
  String? _templateId;
  String get _pickedTemplateId =>
      _templateId ?? c.summaryTemplates.templateFor(widget.meeting.id).id;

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
  HeadsUpGrouping _headsUpGrouping = HeadsUpGrouping.kind;
  final Map<String, IntegrationReceipt> _calendarReceipts =
      <String, IntegrationReceipt>{};

  DesktopController get c => widget.controller;

  String get _recordingId => recordingIdForMeeting(widget.meeting);

  bool get _isActiveRecording =>
      widget.capture?.activeMeetingId == _recordingId;

  @override
  void initState() {
    super.initState();
    _highlightedSourceId = widget.highlightedSourceId;
    _highlightedRevision = widget.highlightedRevision;
    _lastSynthesisRevision = c.backgroundSynthesisRevision;
    c.transcriptNavigationGuard = _confirmDiscardTranscript;
    c.addListener(_onControllerChanged);
    c.noteSuggestions.addListener(_onSuggestionsChanged);
    widget.uiPreferences?.addListener(_onPreferencesChanged);
    _transcriptScroll.addListener(_onTranscriptScroll);
    _openInitialPanel();
    if (_highlightedSourceId != null) {
      _tabChosen = true;
      _syncVisibleTurnToHighlighted();
      _scheduleScrollToHighlighted();
    }
    _resolveDefaultTab();
  }

  /// Opens Summary when the controller's read of this meeting shows it
  /// already has an account, until the user picks a tab.
  ///
  /// It decides once per meeting, when that meeting's sources first arrive,
  /// so later reloads (after an edit, say) never move the reader.
  void _resolveDefaultTab() {
    if (widget.initialTab != null || _tabChosen) return;
    if (_defaultTabFor == widget.meeting.id) return;
    if (_isActiveRecording) {
      _defaultTabFor = widget.meeting.id;
      return;
    }
    if (c.sourcesMeetingId != widget.meeting.id) return;
    _defaultTabFor = widget.meeting.id;
    if (c.sourcesMeetingHasAccount) _activeTab = MeetingDetailTab.summary;
  }

  /// Opens the panel on Notes or Heads Up when [initialTab] asks for it.
  void _openInitialPanel() {
    final section = switch (widget.initialTab) {
      MeetingDetailTab.notes => _MarginTab.notes,
      MeetingDetailTab.headsUp => _MarginTab.headsUp,
      _ => null,
    };
    if (section == null) return;
    _marginTab = section;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showPanel(section);
    });
  }

  void _onPreferencesChanged() {
    if (mounted) setState(() {});
  }

  void _selectTab(MeetingDetailTab tab) {
    switch (tab) {
      case MeetingDetailTab.notes:
        _showPanel(_MarginTab.notes);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _noteFocus.requestFocus();
        });
      case MeetingDetailTab.headsUp:
        _showPanel(_MarginTab.headsUp);
      case MeetingDetailTab.summary || MeetingDetailTab.transcript:
        setState(() {
          _tabChosen = true;
          if (tab == MeetingDetailTab.summary && _activeTab != tab) {
            _accountData = null;
          }
          _activeTab = tab;
        });
    }
  }

  @override
  void didUpdateWidget(covariant MeetingDetailWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uiPreferences != widget.uiPreferences) {
      oldWidget.uiPreferences?.removeListener(_onPreferencesChanged);
      widget.uiPreferences?.addListener(_onPreferencesChanged);
    }
    if (oldWidget.controller != widget.controller) {
      _removeTranscriptNavigationGuard(oldWidget.controller);
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.noteSuggestions.removeListener(
        _onSuggestionsChanged,
      );
      c.transcriptNavigationGuard = _confirmDiscardTranscript;
      widget.controller.addListener(_onControllerChanged);
      widget.controller.noteSuggestions.addListener(_onSuggestionsChanged);
      _lastSynthesisRevision = widget.controller.backgroundSynthesisRevision;
    }
    if (oldWidget.meeting.id != widget.meeting.id) {
      _scrollJumpGeneration++;
      _scrollJumpActive = false;
      _turnKeys.clear();
      _transcriptDraft = null;
      _visibleTurnIndex = 0;
      _recordedAudioFor = null;
      _recordedAudio = null;
      _factsSources = null;
      _accountData = null;
      _synthesizing = false;
      _synthesisNeedsMore = false;
      _synthesisOutcome = null;
      _templateId = null;
      _resetNoteDraft();
      _focusedNoteId = null;
      _highlightedSourceId = widget.highlightedSourceId;
      _highlightedRevision = widget.highlightedRevision;
      _tabChosen = widget.initialTab != null;
      _defaultTabFor = null;
      _slideOverOpen = false;
      _activeTab = _mainTab(widget.initialTab);
      _openInitialPanel();
      if (_highlightedSourceId != null) {
        _tabChosen = true;
        _activeTab = MeetingDetailTab.transcript;
        _syncVisibleTurnToHighlighted();
        _scheduleScrollToHighlighted();
      }
      _resolveDefaultTab();
    } else if (widget.highlightNonce != oldWidget.highlightNonce ||
        widget.highlightedSourceId != oldWidget.highlightedSourceId ||
        widget.highlightedRevision != oldWidget.highlightedRevision) {
      _highlightedSourceId = widget.highlightedSourceId;
      _highlightedRevision = widget.highlightedRevision;
      if (_highlightedSourceId != null) {
        _tabChosen = true;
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
    _removeTranscriptNavigationGuard(c);
    c.removeListener(_onControllerChanged);
    c.noteSuggestions.removeListener(_onSuggestionsChanged);
    widget.uiPreferences?.removeListener(_onPreferencesChanged);
    _transcriptScroll.removeListener(_onTranscriptScroll);
    _transcriptScroll.dispose();
    _noteEditor.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _resolveDefaultTab();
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

  bool get _sourcesLoading =>
      c.selectedMeeting?.id == widget.meeting.id &&
      c.sourcesMeetingId != widget.meeting.id;

  MeetingFacts _meetingFacts(List<SourceSnapshot> rows) {
    if (!identical(_factsSources, c.sources)) {
      _factsSources = c.sources;
      _facts = MeetingFacts.from(rows);
    }
    return _facts;
  }

  Future<void> _synthesize({bool windowed = false}) async {
    final meetingId = widget.meeting.id;
    setState(() {
      _synthesizing = true;
      _synthesisOutcome = null;
    });
    String result;
    var failed = false;
    var needsMore = false;
    try {
      final attempt = await c.synthesizeMeeting(
        meetingId,
        windowed: windowed,
        templateId: _pickedTemplateId,
      );
      needsMore = attempt.status == 'in_progress';
      result = switch (attempt.status) {
        'committed' =>
          attempt.receipt!.changedRevisions.isEmpty
              ? 'Account unchanged. The review was recorded.'
              : 'Meeting account saved.',
        'idle' => 'This meeting has no available synthesis job.',
        'in_progress' => 'Part saved. Select Add next part to continue.',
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
    if (!mounted || widget.meeting.id != meetingId) return;
    setState(() {
      _synthesizing = false;
      _synthesisNeedsMore = needsMore;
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
        _tabChosen = true;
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

  bool _canEditTranscript(SourceInput source) =>
      source.finalized && !_isActiveRecording && !c.transcriptMutationBusy;

  Future<void> _renameSpeaker(
    SourceInput source,
    String original,
    String? name,
  ) => c.renameSpeaker(
    widget.meeting.id,
    transcriptTrack(source.sourceId, source.meetingId).$1,
    original,
    name,
  );

  void _removeTranscriptNavigationGuard(DesktopController controller) {
    if (controller.transcriptNavigationGuard == _confirmDiscardTranscript) {
      controller.transcriptNavigationGuard = null;
    }
  }

  Future<bool> _confirmDiscardTranscript() async {
    final draft = _transcriptDraft;
    if (_confirmingTranscriptSwitch || draft?.saving == true) return false;
    if (draft?.dirty != true) return true;

    _confirmingTranscriptSwitch = true;
    try {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard transcript changes?'),
          content: const Text('You have unsaved changes to the transcript.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Discard changes'),
            ),
          ],
        ),
      );
      if (!mounted || discard != true || !identical(draft, _transcriptDraft)) {
        return false;
      }
      setState(() => _transcriptDraft = null);
      return true;
    } finally {
      _confirmingTranscriptSwitch = false;
    }
  }

  Future<void> _editTranscript(SourceInput source) async {
    if (!_canEditTranscript(source) ||
        _transcriptDraft?.source.sourceId == source.sourceId ||
        !await _confirmDiscardTranscript() ||
        !mounted ||
        !_canEditTranscript(source)) {
      return;
    }
    setState(() => _transcriptDraft = _TranscriptDraft(source));
  }

  Future<void> _saveTranscript(_TranscriptDraft draft) async {
    if (!draft.canSave || !_canEditTranscript(draft.source)) return;
    setState(() {
      draft.saving = true;
      draft.error = null;
    });
    try {
      await c.changeTranscript(
        draft.source,
        text: draft.text,
        reason: draft.reason.trim().isEmpty
            ? 'Edited in transcript'
            : draft.reason.trim(),
      );
      if (mounted && identical(_transcriptDraft, draft)) {
        setState(() => _transcriptDraft = null);
      }
    } catch (error) {
      if (!mounted || !identical(_transcriptDraft, draft)) return;
      setState(() {
        draft.saving = false;
        draft.error = switch (error) {
          ArgumentError(:final message) => message.toString(),
          MemoryException(code: 'version_conflict') =>
            'This transcript changed. Reopen the current revision.',
          _ => 'Could not save the transcript. Try again.',
        };
      });
    }
  }

  Future<void> _deleteTranscript(SourceInput source) async {
    final confirmed = await showDeleteTranscriptDialog(context);
    if (confirmed != true || !mounted) return;
    await _act(() async {
      await c.changeTranscript(source);
      if (mounted && _transcriptDraft?.source.sourceId == source.sourceId) {
        setState(() => _transcriptDraft = null);
      }
    });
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
    'imported' => 'Imported file',
    _ => trackId,
  };

  /// Less frequent actions for this meeting, shown in the "⋯" menu.
  List<MeetingMenuAction> meetingMenuActions() {
    final capture = widget.capture;
    return [
      if (widget.speech != null && widget.recordings != null)
        MeetingMenuAction(
          label: 'Transcribe this recording',
          icon: Icons.subtitles_outlined,
          enabled:
              !(widget.speech?.busy ?? false) &&
              widget.recordingStatus != null &&
              capture?.activeMeetingId == null,
          onSelected: _openTranscription,
        ),
      if (capture != null)
        MeetingMenuAction(
          label: 'Meeting records',
          icon: Icons.video_library_outlined,
          onSelected: () => openMeetingRecords(
            context,
            workspace: c.directory,
            inspectMedia: capture.inspectMedia,
          ),
        ),
    ];
  }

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

  /// Starts a new note with [template]'s section headings, cursor after the
  /// first heading. Text already typed is kept below the headings.
  void _startNoteFromTemplate(SummaryTemplate template) {
    final scaffold = template.noteScaffold;
    if (scaffold.isEmpty) return;
    final typed = _noteEditor.text;
    final text = typed.trim().isEmpty ? scaffold : '$scaffold\n$typed';
    if (text.length > maxMeetingNoteLength) {
      // Never trim the draft to make room: leave it exactly as typed.
      setState(
        () => _noteError =
            'No room for the “${template.name}” headings. Notes can be up to '
            '$maxMeetingNoteLength characters.',
      );
      return;
    }
    final firstLineEnd = text.indexOf('\n');
    setState(() {
      _noteEditor.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(
          offset: firstLineEnd < 0 ? text.length : firstLineEnd + 1,
        ),
      );
      _noteError = null;
      if (!_draftStarted) {
        _draftStarted = true;
        _draftAnchor = widget.capture?.markNow(widget.meeting.id);
      }
    });
    _noteFocus.requestFocus();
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

  void _markHeadsUpSeen(Iterable<HeadsUpItem> items) {
    try {
      widget.headsUp?.markSeen(items);
    } catch (_) {
      // Seen state is a convenience; the items stay reviewable.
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
      // On narrow windows the slide-over would cover the destination. The
      // docked panel on wide windows is unaffected by this flag.
      _slideOverOpen = false;
    });
    _scheduleScrollToHighlighted();
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final rows = _sortedSources();
    final notes = c.notes.list(widget.meeting.id);
    final headsUpCount = widget.headsUp?.count(widget.meeting.id) ?? 0;
    final tokens = AgpThemeTokens.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        // The panel docks when the main view keeps at least [_minMainWidth];
        // it narrows down to its minimum before it stops fitting.
        final panelWidth = math.min(
          _panelWidth,
          math.max(
            UiPreferences.minMeetingPanelWidth,
            constraints.maxWidth - _minMainWidth,
          ),
        );
        final pageWidth = widget.pageWidth ?? constraints.maxWidth;
        final wideMargin =
            pageWidth >= MeetingDetailWorkspace.dockedPanelPageWidth &&
            constraints.maxWidth - UiPreferences.minMeetingPanelWidth >=
                _minMainWidth;
        _marginAvailable = wideMargin;
        final tab = _activeTab;
        final showMargin = wideMargin && _marginVisible;
        final slideOver = !wideMargin && _slideOverOpen;

        final compactHeight = constraints.maxHeight < 460;
        final headerWidgets = <Widget>[
          _buildHeader(context, rows: rows),
          if (c.meetingDeletionError case final message?)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: tokens.danger),
                ),
              ),
            ),
          if (c.deletingMeeting)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: DuoLoader.inline(semanticLabel: 'Deleting meeting'),
            ),
          _buildInlineAudioStrip(context),
          _buildTabRow(
            context,
            notesCount: notes.length,
            headsUpCount: headsUpCount,
            wideMargin: wideMargin,
          ),
        ];

        // On compact viewports (e.g. 360x540), fold the meeting header into
        // the transcript CustomScrollView so the transcript remains scrollable
        // with zero vertical overflow.
        if (compactHeight &&
            tab == MeetingDetailTab.transcript &&
            !showMargin &&
            !slideOver) {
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

        final main = tab == MeetingDetailTab.summary
            ? _buildSummaryView(context)
            : _buildTranscriptReader(context, rows, notes);
        Widget panel({required bool docked}) => _buildMarginColumn(
          context,
          rows: rows,
          notes: notes,
          headsUpCount: headsUpCount,
          docked: docked,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            headerBlock,
            Expanded(
              child: showMargin
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: main),
                        _PanelResizeHandle(
                          width: panelWidth,
                          onChanged: (width) =>
                              setState(() => _draggingPanelWidth = width),
                          onCommitted: _commitPanelWidth,
                        ),
                        SizedBox(
                          key: const ValueKey('meeting-side-panel'),
                          width: panelWidth,
                          child: panel(docked: true),
                        ),
                      ],
                    )
                  : Stack(
                      children: [
                        Positioned.fill(child: main),
                        if (slideOver) ...[
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () =>
                                  setState(() => _slideOverOpen = false),
                              child: ColoredBox(
                                color: Colors.black.withValues(alpha: 0.18),
                              ),
                            ),
                          ),
                          PositionedDirectional(
                            top: 0,
                            bottom: 0,
                            end: 0,
                            width: math.min(
                              UiPreferences.defaultMeetingPanelWidth + 48,
                              constraints.maxWidth - 24,
                            ),
                            child: _SlideIn(
                              key: const ValueKey('meeting-slide-over'),
                              child: Material(
                                elevation: 8,
                                child: panel(docked: false),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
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
  }) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final localizations = MaterialLocalizations.of(context);
    final started = widget.meeting.startedAt.toLocal();
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(started),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final facts = _meetingFacts(rows);

    final title = Text(
      meetingDisplayTitle(context, widget.meeting),
      style: theme.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );

    // One muted line instead of five chips. Language and storage sit in
    // its tooltip; a live or paused recording leads the line in its colour.
    final status = widget.recordingStatus;
    final captureStatus = status == null
        ? null
        : MeetingRowStatus.fromRecordingStatus(status);
    final statusColor = switch (captureStatus) {
      MeetingRowStatus.recording ||
      MeetingRowStatus.paused => captureStatus!.colors(tokens).$1,
      _ => tokens.textSecondary,
    };
    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens.textSecondary,
    );
    final meta = [
      '${localizations.formatMediumDate(started)} · $time',
      ?facts.durationLabel,
      ?(_speakerSummary(rows) ?? facts.peopleLabel),
    ].join(' · ');
    final tooltip = [
      if (facts.languageLabel case final languages?) 'Language: $languages',
      'Stored on this device',
    ].join('\n');
    final metaLine = Tooltip(
      message: tooltip,
      child: Row(
        key: const ValueKey('meeting-meta-line'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (status != null) ...[
            Icon(
              status == 'Paused'
                  ? Icons.pause_rounded
                  : Icons.fiber_manual_record,
              size: 10,
              color: statusColor,
            ),
            const SizedBox(width: 4),
            Text(
              status == 'Recording' ? 'Live' : status,
              style: metaStyle?.copyWith(
                color: statusColor,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(' · ', style: metaStyle),
          ],
          Flexible(
            child: Text(
              meta,
              style: metaStyle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );

    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onScopeInChat != null) ...[
          FilledButton.icon(
            style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: () => widget.onScopeInChat!(widget.meeting.id),
            icon: const Icon(Icons.auto_awesome_outlined, size: 16),
            label: const Text('Ask about this meeting'),
          ),
          SizedBox(width: tokens.spaceSm),
        ],
        _meetingExportMenu(),
        SizedBox(width: tokens.spaceXs),
        _buildMoreActions(context),
      ],
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        tokens.spaceLg,
        tokens.spaceMd,
        tokens.spaceMd,
        tokens.spaceSm + 2,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked = constraints.maxWidth < 640;
          final heading = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [title, const SizedBox(height: 2), metaLine],
          );
          if (!stacked) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: heading),
                SizedBox(width: tokens.spaceMd),
                actions,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              SizedBox(height: tokens.spaceSm),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: actions,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// "Maya, Omar, Lina" or "Maya, Omar, Lina +2", using renamed speakers.
  /// Null when the transcript names nobody.
  String? _speakerSummary(List<SourceSnapshot> rows) {
    final names = _speakerDisplayNames(rows);
    if (names.isEmpty) return null;
    const shown = 3;
    final head = names.take(shown).join(', ');
    return names.length > shown ? '$head +${names.length - shown}' : head;
  }

  Object? _speakerNamesFor;
  SpeakerNames? _speakerNamesKey;
  List<String> _speakerNamesCache = const [];

  /// Speakers in the order they first speak, as the reader named them.
  List<String> _speakerDisplayNames(List<SourceSnapshot> rows) {
    final names = _speakerNames;
    if (identical(_speakerNamesFor, c.sources) &&
        identical(_speakerNamesKey, names)) {
      return _speakerNamesCache;
    }
    final seen = <String>{};
    final ordered = <String>[];
    void add(SourceInput source, String original) {
      final label = names
          .forSource(source)
          .label(original, includeOriginal: false)
          .trim();
      if (label.isNotEmpty && seen.add(label.toLowerCase())) {
        ordered.add(label);
      }
    }

    for (final row in rows) {
      final source = row.input;
      if (source.speakerLabel case final label? when label.trim().isNotEmpty) {
        add(source, label.trim());
        continue;
      }
      // Imported text names speakers at line starts; read a bounded number
      // of lines so long transcripts stay cheap.
      var lines = 0;
      for (final line in source.content.split('\n')) {
        if (++lines > 400) break;
        if (splitSpeakerLine(line).speaker case final speaker?) {
          add(source, speaker);
        }
      }
    }
    _speakerNamesFor = c.sources;
    _speakerNamesKey = names;
    return _speakerNamesCache = List.unmodifiable(ordered);
  }

  Widget _buildMoreActions(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([widget.capture?.controls, widget.capture]),
      builder: (context, _) {
        final disabled =
            c.deletingMeeting ||
            c.changingProvider ||
            widget.capture?.canConfigure == false;
        final actions = meetingMenuActions();
        return PopupMenuButton<String>(
          key: const ValueKey('meeting-overflow-menu'),
          tooltip: 'More actions',
          icon: const Icon(Icons.more_horiz, size: 20),
          style: IconButton.styleFrom(
            visualDensity: VisualDensity.compact,
            side: BorderSide(color: tokens.borderSubtle),
          ),
          onSelected: (value) {
            if (value == 'delete') {
              _handleDeleteMeeting();
              return;
            }
            final index = int.tryParse(value.replaceFirst('action-', ''));
            if (index != null && index < actions.length) {
              actions[index].onSelected();
            }
          },
          itemBuilder: (_) => [
            for (final (i, action) in actions.indexed)
              PopupMenuItem(
                value: 'action-$i',
                enabled: action.enabled,
                child: Row(
                  children: [
                    Icon(action.icon, size: 18),
                    SizedBox(width: tokens.spaceSm),
                    Flexible(
                      child: Text(
                        action.label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            if (actions.isNotEmpty) const PopupMenuDivider(),
            PopupMenuItem(
              value: 'delete',
              enabled: !disabled,
              child: Row(
                children: [
                  Icon(Icons.delete_outline, size: 18, color: tokens.danger),
                  SizedBox(width: tokens.spaceSm),
                  Text(
                    'Delete meeting',
                    style: TextStyle(color: tokens.danger),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTabRow(
    BuildContext context, {
    required int notesCount,
    required int headsUpCount,
    required bool wideMargin,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final panelShown = wideMargin ? _marginVisible : _slideOverOpen;
    final counts = [
      if (notesCount > 0) '$notesCount notes',
      if (headsUpCount > 0) '$headsUpCount heads-up',
    ].join(', ');
    final label = panelShown
        ? 'Hide Notes and Heads Up'
        : 'Show Notes and Heads Up';
    return Padding(
      padding: EdgeInsets.fromLTRB(
        tokens.spaceLg,
        tokens.spaceSm,
        tokens.spaceMd,
        tokens.spaceSm,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            // The tabs take the room the panel button leaves, so both stay
            // whole on narrow pages.
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _DetailTabBar(
                    selected: _activeTab,
                    onSelected: _selectTab,
                    tabs: const [
                      (MeetingDetailTab.summary, 'Summary', 0),
                      (MeetingDetailTab.transcript, 'Transcript', 0),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(width: tokens.spaceSm),
            if (!panelShown || !wideMargin)
              Tooltip(
                message: counts.isEmpty ? label : '$label ($counts)',
                child: Semantics(
                  button: true,
                  toggled: panelShown,
                  label: counts.isEmpty ? label : '$label, $counts',
                  onTap: () => _togglePanel(wideMargin),
                  excludeSemantics: true,
                  child: OutlinedButton.icon(
                    key: const ValueKey('meeting-panel-toggle'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () => _togglePanel(wideMargin),
                    icon: Icon(
                      panelShown
                          ? Icons.view_sidebar
                          : Icons.view_sidebar_outlined,
                      size: 16,
                    ),
                    // Narrow pages keep both main tabs whole: the button
                    // shows only the counts, and its tooltip says the rest.
                    label: Text(
                      constraints.maxWidth < 440
                          ? (notesCount + headsUpCount == 0
                                ? 'Notes'
                                : '$notesCount · $headsUpCount')
                          : notesCount + headsUpCount == 0
                          ? 'Notes · Heads Up'
                          : 'Notes $notesCount · Heads Up $headsUpCount',
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _togglePanel(bool wideMargin) {
    if (wideMargin) {
      _setPanelOpen(!_marginVisible);
    } else {
      setState(() => _slideOverOpen = !_slideOverOpen);
    }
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
        final state = capture.controls.state;
        // This meeting is live: "● Live" in the meta line says so, and the
        // pill holds the controls, so no banner here.
        if (active &&
            _isActiveRecording &&
            const {
              DesktopCaptureState.starting,
              DesktopCaptureState.recording,
              DesktopCaptureState.pausing,
              DesktopCaptureState.paused,
              DesktopCaptureState.resuming,
            }.contains(state)) {
          return const SizedBox.shrink();
        }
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
                      Icon(
                        state == DesktopCaptureState.paused
                            ? Icons.pause_rounded
                            : Icons.graphic_eq,
                        size: 18,
                        color: state == DesktopCaptureState.paused
                            ? tokens.warning
                            : tokens.recording,
                      ),
                      SizedBox(width: tokens.spaceSm),
                      Expanded(
                        child: Text(
                          !_isActiveRecording
                              ? 'Finish the current recording to open saved audio.'
                              : switch (state) {
                                  DesktopCaptureState.paused =>
                                    'Recording paused',
                                  DesktopCaptureState.recording => 'Recording in progress · Audio will be available after the recording ends.',
                                  DesktopCaptureState.idle =>
                                    'Saving recording…',
                                  _ => state.label,
                                },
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
                          // A first transcription lives in the "⋯" menu;
                          // a needed retry stays visible here.
                          if (needsRetry &&
                              widget.speech != null &&
                              widget.recordings != null)
                            FilledButton.tonalIcon(
                              onPressed: busy ? null : _openTranscription,
                              icon: const Icon(
                                Icons.subtitles_outlined,
                                size: 16,
                              ),
                              label: const Text('Retry transcription'),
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

    final speech = widget.speech;
    final live =
        _isActiveRecording && speech?.liveCaptionMeetingId == _recordingId
        ? LiveTranscriptPanel(
            key: ValueKey(_recordingId),
            captions: speech!.liveCaptions,
            speakerNames: _speakerNames,
            status: widget.capture?.controls.state == DesktopCaptureState.paused
                ? speech.pausedCaptionStatus
                : speech.status,
            announce: widget.announceCaptions,
            onAnnounceChanged: widget.onAnnounceCaptionsChanged,
            open: widget.liveTranscriptOpen,
            onOpenChanged: widget.onLiveTranscriptOpenChanged,
          )
        : null;
    if (rows.isEmpty && live == null) {
      final loading = _sourcesLoading;
      return CustomScrollView(
        key: ValueKey(('meeting-transcript', widget.meeting.id)),
        controller: _transcriptScroll,
        slivers: [
          ...leadingSlivers,
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: loading
                  ? const DuoLoader(
                      size: 40,
                      semanticLabel: 'Loading transcript',
                    )
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Padding(
                        padding: tokens.pagePadding,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.article_outlined,
                              size: 32,
                              color: tokens.textMuted,
                            ),
                            SizedBox(height: tokens.spaceSm),
                            Text(
                              'No transcript segments yet',
                              style: theme.textTheme.titleMedium,
                              textAlign: TextAlign.center,
                            ),
                            SizedBox(height: tokens.spaceXs),
                            Text(
                              'Record audio and transcribe, or import transcript text to read and annotate this meeting.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.textSecondary,
                              ),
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

    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep lines to a comfortable reading width, centred in wide panes.
        final side = math.max(
          tokens.spaceLg - 12,
          (constraints.maxWidth - _readingWidth) / 2,
        );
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
              if (live != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      side,
                      tokens.spaceSm,
                      side,
                      tokens.spaceSm,
                    ),
                    child: live,
                  ),
                ),
              if (historical != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(side, tokens.spaceSm, side, 0),
                    child: _buildHistoricalRevision(context, historical),
                  ),
                ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  side,
                  tokens.spaceXs,
                  side,
                  tokens.spaceXl,
                ),
                sliver: SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final source = row.input;
                    final active = isSelected(row);
                    final highlighted = _isHighlighted(source);
                    final editable = _canEditTranscript(source);
                    final draft =
                        _transcriptDraft?.source.sourceId == source.sourceId
                        ? _transcriptDraft
                        : null;
                    final meetingId = widget.meeting.id;
                    final linkedNotes = notes
                        .where((n) => _noteLinkedToTurn(n, source))
                        .toList();

                    return Padding(
                      key: _turnKeyFor(source),
                      padding: const EdgeInsets.only(bottom: 4),
                      child: _TranscriptTurnCard(
                        source: source,
                        meetingTimezone: widget.meeting.timezone,
                        active: active,
                        highlighted: highlighted,
                        busy: c.transcriptMutationBusy || draft?.saving == true,
                        speakerNames: _speakerNames,
                        suggestNames: (prefix) =>
                            c.memory.speakerNameSuggestions(meetingId, prefix),
                        onRename: c.transcriptMutationBusy
                            ? null
                            : (label, name) =>
                                  _renameSpeaker(source, label, name),
                        editor: draft == null
                            ? null
                            : _InlineTranscriptEditor(
                                key: ObjectKey(draft),
                                draft: draft,
                                editable: editable,
                                onSave: () => _saveTranscript(draft),
                                onCancel: () =>
                                    setState(() => _transcriptDraft = null),
                              ),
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
                        onEdit: editable && draft?.saving != true
                            ? () => _editTranscript(source)
                            : null,
                        onDelete: () => _deleteTranscript(source),
                        onTapNotes: linkedNotes.isEmpty
                            ? null
                            : () {
                                setState(
                                  () => _focusedNoteId = linkedNotes.first.id,
                                );
                                _showPanel(_MarginTab.notes);
                              },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHistoricalRevision(
    BuildContext context,
    ({SourceInput pinned, SourceInput latest}) historical,
  ) {
    final (:pinned, :latest) = historical;
    final speaker = pinned.speakerLabel;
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
            if (_speakerNames.forSource(pinned).nameFor(speaker) != null)
              Text(
                _speakerNames.forSource(pinned).label(speaker!),
                style: theme.textTheme.labelLarge,
              ),
            SelectionArea(
              child: Text(
                _speakerNames.transcript(pinned, pinned.content),
                style: theme.textTheme.bodyLarge,
              ),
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
    final accountFuture = _accountData ??= _readAccountData();

    return FutureBuilder<(PageSnapshot?, List<MeetingSynthesisJob>)>(
      future: accountFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return SingleChildScrollView(
            padding: EdgeInsets.all(tokens.spaceLg),
            child: Column(
              children: [
                Text(
                  'Could not read the local meeting account.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.danger,
                  ),
                ),
                SizedBox(height: tokens.spaceMd),
                _buildSynthesisControls(context, hasAccount: false),
                _buildSynthesisProgress(context, const []),
                _buildSummaryDetails(context, null, const []),
              ],
            ),
          );
        }
        final data = snapshot.data;
        if (data == null) {
          return Padding(
            padding: EdgeInsets.all(tokens.spaceLg),
            child: Text(
              'Loading summary…',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
          );
        }
        final (page, jobs) = data;
        if (page == null) {
          return LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: EdgeInsets.all(tokens.spaceLg),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: math.max(
                    0,
                    constraints.maxHeight - tokens.spaceLg * 2,
                  ),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DuoMark(
                          key: const ValueKey('duo-summary-empty'),
                          size: 96,
                          pose: _synthesizing
                              ? DuoPose.searching
                              : DuoPose.idle,
                        ),
                        SizedBox(height: tokens.spaceMd),
                        Text(
                          'No summary yet',
                          style: theme.textTheme.titleLarge,
                          textAlign: TextAlign.center,
                        ),
                        SizedBox(height: tokens.spaceXs),
                        Text(
                          'Duo reads the transcript and lists decisions, owners and dates, each linked to where it was said.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.textSecondary,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        SizedBox(height: tokens.spaceLg),
                        _buildSynthesisControls(context, hasAccount: false),
                        _buildSynthesisProgress(context, jobs),
                        _buildSummaryDetails(context, null, jobs),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            tokens.spaceLg,
            tokens.spaceXs,
            tokens.spaceLg,
            tokens.spaceXl,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _readingWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildSynthesisProgress(context, jobs),
                  _buildAccount(context, page),
                  _buildSummaryDetails(context, page, jobs),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  bool get _canSynthesize =>
      !_synthesizing &&
      !_openingCitation &&
      !c.providerBusy &&
      c.providerForRole(ProviderRole.memory) != null;

  Widget _buildSynthesisControls(
    BuildContext context, {
    required bool hasAccount,
  }) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final config = c.providerForRole(ProviderRole.memory);
    final align = hasAccount
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.center;
    final textAlign = hasAccount ? TextAlign.start : TextAlign.center;
    final muted = theme.textTheme.bodySmall?.copyWith(color: tokens.textMuted);

    return Column(
      crossAxisAlignment: align,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: tokens.spaceSm,
          runSpacing: tokens.spaceXs,
          alignment: hasAccount ? WrapAlignment.start : WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SummaryTemplatePicker(
              templates: c.summaryTemplates,
              value: _pickedTemplateId,
              onChanged: _synthesizing
                  ? null
                  : (id) => setState(() => _templateId = id),
            ),
            if (hasAccount)
              FilledButton.tonal(
                onPressed: _canSynthesize ? () => _synthesize() : null,
                child: const Text('Build summary'),
              )
            else
              FilledButton(
                onPressed: _canSynthesize ? () => _synthesize() : null,
                child: const Text('Build summary'),
              ),
            if (config != null)
              Tooltip(
                message:
                    'Build summary may send this meeting’s eligible sources '
                    'and existing account to ${config.routeLabel}. '
                    'This action can incur charges and makes at most one request.',
                child: Icon(
                  Icons.info_outline,
                  size: 17,
                  color: tokens.textMuted,
                ),
              ),
            if (config == null && widget.onOpenConnections != null)
              TextButton.icon(
                onPressed: widget.onOpenConnections,
                icon: const Icon(Icons.hub_outlined, size: 16),
                label: const Text('Connection settings'),
              ),
          ],
        ),
        SizedBox(height: tokens.spaceXs),
        Text(
          config == null
              ? 'Connect a provider to build a summary.'
              : 'Sends this meeting to ${config.routeLabel}. Provider charges may apply.',
          style: muted,
          textAlign: textAlign,
        ),
      ],
    );
  }

  Widget _buildSynthesisProgress(
    BuildContext context,
    List<MeetingSynthesisJob> jobs,
  ) {
    final backgroundBuilding =
        c.backgroundSynthesisRunning &&
        jobs.any((job) => job.status == 'leased');
    final message = _synthesisFailed && _synthesisOutcome != null
        ? 'Could not build the summary. See Details.'
        : _synthesisNeedsMore && _synthesisOutcome != null
        ? 'Summary incomplete. Continue in Details.'
        : null;
    if (!_synthesizing && !backgroundBuilding && message == null) {
      return const SizedBox.shrink();
    }
    final tokens = AgpThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
      child: Semantics(
        liveRegion: true,
        child: Wrap(
          spacing: tokens.spaceSm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_synthesizing || backgroundBuilding) ...[
              const DuoLoader.inline(semanticLabel: 'Preparing the summary'),
              const Text('Building summary…'),
              if (_synthesizing)
                TextButton(
                  onPressed: c.cancel,
                  child: const Text('Cancel synthesis'),
                ),
            ] else if (message != null) ...[
              if (_synthesisFailed)
                const DuoMark(
                  key: ValueKey('duo-synthesis-error'),
                  size: 24,
                  pose: DuoPose.error,
                ),
              Text(message),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryDetails(
    BuildContext context,
    PageSnapshot? snapshot,
    List<MeetingSynthesisJob> jobs,
  ) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final page = snapshot?.health == EvidenceHealth.supported
        ? snapshot?.page
        : null;
    return ExpansionTile(
      key: ValueKey(('summary-details', widget.meeting.id)),
      title: Text('Details', style: theme.textTheme.labelLarge),
      dense: true,
      tilePadding: EdgeInsets.symmetric(horizontal: tokens.spaceSm),
      childrenPadding: EdgeInsets.all(tokens.spaceSm),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      children: [
        if (snapshot != null)
          _buildSynthesisControls(context, hasAccount: true),
        Tooltip(
          message:
              'Sends a transcript window or selected original spans and '
              'notes for reconciliation. Each step can incur charges and '
              'makes at most one request.',
          child: TextButton(
            onPressed: _canSynthesize
                ? () => _synthesize(windowed: true)
                : null,
            child: const Text('Add next part'),
          ),
        ),
        if (c.backgroundSynthesisRunning)
          const Text('Background synthesis is running.'),
        if (_synthesisOutcome case final message?) Text(message),
        if (page != null) ...[
          SizedBox(height: tokens.spaceSm),
          Text(
            'Account revision ${snapshot!.revision} · Evidence linked',
            style: theme.textTheme.labelSmall?.copyWith(color: tokens.success),
          ),
          for (final block in page.blocks)
            if (block.evidence.isNotEmpty) ...[
              SizedBox(height: tokens.spaceSm),
              Text(block.heading, style: theme.textTheme.labelMedium),
              _buildSummarySources(context, block.evidence),
            ],
        ],
        if (jobs.isNotEmpty) ...[
          SizedBox(height: tokens.spaceMd),
          _buildJobs(context, jobs),
        ],
      ],
    );
  }

  Widget _buildSummarySources(BuildContext context, List<SourceRef> refs) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return Wrap(
      spacing: tokens.spaceXs,
      runSpacing: tokens.spaceXs,
      children: [
        for (final (i, ref) in refs.indexed)
          ActionChip(
            visualDensity: VisualDensity.compact,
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
    );
  }

  Widget _buildAccount(BuildContext context, PageSnapshot snapshot) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    if (snapshot.health != EvidenceHealth.supported) {
      return DecoratedBox(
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
                    : 'This account needs a rebuild to reflect the latest transcript and speaker names.',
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
                      : 'Open Details and select Build summary to repair it.',
                ),
            ],
          ),
        ),
      );
    }
    final page = snapshot.page;
    if (page == null) {
      return const Text(
        'This account is unavailable because its evidence is unavailable.',
      );
    }
    final template = _accountTemplate(page);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Padding(
        padding: tokens.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, entry) in _accountEntries(
              page,
              template,
            ).indexed) ...[
              if (index > 0) SizedBox(height: tokens.spaceMd),
              ...switch (entry) {
                final MemoryBlock block => _accountBlock(context, block),
                final SummarySection section => _emptySection(context, section),
                _ => const <Widget>[],
              },
            ],
          ],
        ),
      ),
    );
  }

  /// The template a stored account was built with: the one named in its
  /// reason, else the one remembered for this meeting.
  SummaryTemplate _accountTemplate(PageDraft page) {
    final templates = c.summaryTemplates;
    final named = RegExp(r'template ([a-z0-9-]+)\)$').firstMatch(page.reason);
    if (named != null && templates.contains(named.group(1))) {
      return templates.byId(named.group(1));
    }
    if (named == null && page.reason.startsWith('Model synthesis')) {
      return SummaryTemplate.general;
    }
    return templates.byId(templates.usedFor(widget.meeting.id));
  }

  /// Blocks in template order. A section with no cited block appears as a
  /// [SummarySection] so it can say "Nothing discussed". Blocks that fit no
  /// section follow the sections.
  static List<Object> _accountEntries(
    PageDraft page,
    SummaryTemplate template,
  ) {
    if (template.sections.isEmpty) return page.blocks;
    final bySection = <SummarySection, List<MemoryBlock>>{};
    final other = <MemoryBlock>[];
    for (final block in page.blocks) {
      final section = template.sectionFor(block.heading);
      if (section == null) {
        other.add(block);
      } else {
        (bySection[section] ??= []).add(block);
      }
    }
    return [
      for (final section in template.sections)
        ...(bySection[section] ?? [section]),
      ...other,
    ];
  }

  List<Widget> _emptySection(BuildContext context, SummarySection section) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return [
      Text(
        section.name,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: tokens.textSecondary,
        ),
      ),
      SizedBox(height: tokens.spaceXs),
      Text(
        'Nothing discussed',
        key: ValueKey('summary-nothing-${section.name}'),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: tokens.textMuted,
          fontStyle: FontStyle.italic,
        ),
      ),
    ];
  }

  List<Widget> _accountBlock(BuildContext context, MemoryBlock block) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return [
      Text(
        block.heading,
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      SizedBox(height: tokens.spaceXs),
      SelectableText(
        block.body,
        textDirection: paragraphDirection(block.body),
        style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
      ),
    ];
  }

  Widget _buildJobs(BuildContext context, List<MeetingSynthesisJob> jobs) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
                expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
                    ? AnimationStyle.noAnimation
                    : null,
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
    required bool docked,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final section = _marginTab == _MarginTab.notes
        ? MeetingDetailTab.notes
        : MeetingDetailTab.headsUp;
    return Material(
      color: tokens.sidebarSurface,
      child: Semantics(
        container: true,
        label: 'Notes and Heads Up',
        explicitChildNodes: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                tokens.spaceSm + 2,
                tokens.spaceSm,
                tokens.spaceXs,
                tokens.spaceSm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: _DetailTabBar(
                          selected: section,
                          onSelected: (tab) => setState(
                            () => _marginTab = tab == MeetingDetailTab.notes
                                ? _MarginTab.notes
                                : _MarginTab.headsUp,
                          ),
                          tabs: [
                            (MeetingDetailTab.notes, 'Notes', notes.length),
                            (
                              MeetingDetailTab.headsUp,
                              'Heads Up',
                              headsUpCount,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('meeting-panel-close'),
                    tooltip: docked
                        ? 'Hide Notes and Heads Up'
                        : 'Close Notes and Heads Up',
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    icon: Icon(
                      docked ? Icons.keyboard_double_arrow_right : Icons.close,
                    ),
                    onPressed: () => docked
                        ? _setPanelOpen(false)
                        : setState(() => _slideOverOpen = false),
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
      ),
    );
  }

  String _noteTranscriptTime(int milliseconds) => transcriptClock(milliseconds);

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
    final sectionTime = sectionTurn?.input.startMs;
    final passageRef = _selectedPassageRef();
    final attachmentTime = passageRef == null
        ? null
        : c.selectedSource?.input.startMs;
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
                      sectionTime != null
                          ? 'Transcript at ${_noteTranscriptTime(sectionTime)}'
                          : 'Transcript line ${sectionIndex + 1}',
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
                  buildCounter:
                      (
                        context, {
                        required currentLength,
                        required isFocused,
                        required maxLength,
                      }) => currentLength > maxMeetingNoteLength - 1000
                      ? Text('$currentLength/$maxLength')
                      : null,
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
                    title: Text(
                      attachmentTime == null
                          ? 'Attach selected transcript line'
                          : 'Attach the transcript line at ${_noteTranscriptTime(attachmentTime)}',
                    ),
                    value: _attachPassage,
                    onChanged: (value) =>
                        setState(() => _attachPassage = value ?? false),
                  ),
                SizedBox(height: tokens.spaceXs),
                // One row, so the composer keeps its height in the narrow
                // panel: the template button shrinks to its icon instead of
                // wrapping onto a second line.
                LayoutBuilder(
                  builder: (context, constraints) => Row(
                    children: [
                      if (_editingNoteId == null)
                        NoteTemplateButton(
                          templates: c.summaryTemplates,
                          onSelected: _startNoteFromTemplate,
                          compact: constraints.maxWidth < 320,
                        ),
                      const Spacer(),
                      if (_editingNoteId != null) ...[
                        TextButton(
                          onPressed: () => setState(_resetNoteDraft),
                          child: const Text('Cancel edit'),
                        ),
                        SizedBox(width: tokens.spaceSm),
                      ],
                      FilledButton(
                        onPressed: _saveNote,
                        child: Text(
                          _editingNoteId == null ? 'Save note' : 'Save edit',
                        ),
                      ),
                    ],
                  ),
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

  /// Grouping, Mark all seen and the time zone, behind one "…".
  Widget _headsUpOptions(
    BuildContext context, {
    required String zone,
    required int newCount,
    required VoidCallback onMarkAllSeen,
  }) {
    final tokens = AgpThemeTokens.of(context);
    return PopupMenuButton<String>(
      key: const ValueKey('heads-up-options'),
      tooltip: 'Heads Up options',
      style: IconButton.styleFrom(visualDensity: VisualDensity.compact),
      icon: Icon(Icons.more_horiz, size: 18, color: tokens.textSecondary),
      onSelected: (value) => switch (value) {
        'kind' => setState(() => _headsUpGrouping = HeadsUpGrouping.kind),
        'time' => setState(() => _headsUpGrouping = HeadsUpGrouping.time),
        'seen' => onMarkAllSeen(),
        _ => unawaited(_editHeadsUpTimeZone(zone)),
      },
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: 'kind',
          checked: _headsUpGrouping == HeadsUpGrouping.kind,
          child: const Text('Group by kind'),
        ),
        CheckedPopupMenuItem(
          value: 'time',
          checked: _headsUpGrouping == HeadsUpGrouping.time,
          child: const Text('Group by time'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'seen',
          enabled: newCount > 0,
          child: const Text('Mark all seen'),
        ),
        PopupMenuItem(
          value: 'zone',
          child: Text(
            zone.isEmpty ? 'Set your time zone…' : 'Your time zone: $zone…',
            overflow: TextOverflow.ellipsis,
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
        final newCount = visible
            .where(
              (item) =>
                  !item.dismissed && detector.seen(item) != HeadsUpSeen.seen,
            )
            .length;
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
            // One quiet row: the "n new" badge, a time zone nudge when it
            // is missing, and the rest in "…".
            Padding(
              padding: EdgeInsets.only(bottom: tokens.spaceSm),
              child: Row(
                children: [
                  if (newCount > 0)
                    HeadsUpChip(
                      label: '$newCount new',
                      foreground: tokens.accentForeground,
                      background: tokens.accent,
                    ),
                  if (zone.isEmpty)
                    Flexible(
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          foregroundColor: tokens.warning,
                        ),
                        onPressed: () => _editHeadsUpTimeZone(zone),
                        icon: const Icon(Icons.public, size: 15),
                        label: const Text(
                          'Set your time zone',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  const Spacer(),
                  _headsUpOptions(
                    context,
                    zone: zone,
                    newCount: newCount,
                    onMarkAllSeen: () => _markHeadsUpSeen(
                      visible.where((item) => !item.dismissed),
                    ),
                  ),
                ],
              ),
            ),
            if (visible.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
                child: HeadsUpEmptyState(
                  live: widget.capture?.activeMeetingId == widget.meeting.id,
                ),
              ),
            ...headsUpListChildren(
              context: context,
              items: visible,
              grouping: _headsUpGrouping,
              resting: detector.isResting,
              card: (item) {
                final followUp = headsUpFollowUpActions(
                  context,
                  detector: detector,
                  item: item,
                  integrations: c.integrations,
                  agentActions: c.agentActions,
                );
                return HeadsUpItemCard(
                  speakerNames: detector.evidenceSpeakerNames,
                  meetingNames: _speakerNames,
                  key: ValueKey(item.id),
                  item: item,
                  state: followUp.state,
                  onToggleDone: followUp.onToggleDone,
                  onSnooze: followUp.onSnooze,
                  onRemind: followUp.onRemind,
                  onSlackDraft: followUp.onSlackDraft,
                  onOpenMeeting: (id, _) {
                    final meeting = c.meetings
                        .where((meeting) => meeting.id == id)
                        .firstOrNull;
                    if (meeting != null) unawaited(c.selectMeeting(meeting));
                  },
                  status: headsUpStatus(item, detector.seen(item)),
                  draft: drafts[item.id]!,
                  initiallyExpanded: drafts[item.id]!.event != null,
                  calendarReceipt: _calendarReceipts[item.id],
                  onSeen: () => _markHeadsUpSeen([item]),
                  onEditTitle: () => _editHeadsUpTitle(item),
                  onToggleDismiss: () => _toggleHeadsUpDismissed(item),
                  onCalendarDraft: () {
                    _markHeadsUpSeen([item]);
                    _openCalendarDraft(item, drafts[item.id]!);
                  },
                  onJumpToTurn: (turn) {
                    _markHeadsUpSeen([item]);
                    _jumpToEvidenceTurn(turn);
                  },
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
                );
              },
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

/// A transcript time as "m:ss", or "h:mm:ss" past an hour.
String transcriptClock(int milliseconds) {
  final time = formatRecordingDuration(Duration(milliseconds: milliseconds));
  return time.startsWith('0') ? time.substring(1) : time;
}

/// Segmented tabs: a filled segment plus semibold text marks the one
/// selected tab, so the state is not shown by colour alone.
class _DetailTabBar extends StatelessWidget {
  const _DetailTabBar({
    required this.selected,
    required this.onSelected,
    required this.tabs,
  });

  final MeetingDetailTab selected;
  final ValueChanged<MeetingDetailTab> onSelected;
  final List<(MeetingDetailTab, String, int)> tabs;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final radius = BorderRadius.circular(tokens.radiusMd);
    final inner = BorderRadius.circular(math.max(0, tokens.radiusMd - 3));
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.surfaceSubtle,
          borderRadius: radius,
          border: Border.all(color: tokens.borderSubtle),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (tab, label, count) in tabs)
                Semantics(
                  selected: tab == selected,
                  button: true,
                  label: count > 0 ? '$label, $count' : label,
                  onTap: () => onSelected(tab),
                  excludeSemantics: true,
                  child: Material(
                    color: tab == selected
                        ? tokens.surface
                        : Colors.transparent,
                    elevation: tab == selected ? 1 : 0,
                    shadowColor: tokens.borderStrong.withValues(alpha: 0.4),
                    borderRadius: inner,
                    child: InkWell(
                      borderRadius: inner,
                      onTap: () => onSelected(tab),
                      child: Container(
                        height: 28,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              label,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: tab == selected
                                    ? tokens.textPrimary
                                    : tokens.textSecondary,
                                fontWeight: tab == selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                            if (count > 0) ...[
                              const SizedBox(width: 6),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: tab == selected
                                      ? tokens.accentSoft
                                      : tokens.surface,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  child: Text(
                                    '$count',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: tab == selected
                                          ? tokens.accent
                                          : tokens.textSecondary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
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
    required this.busy,
    required this.linkedNoteCount,
    required this.onSelect,
    required this.onEdit,
    required this.onDelete,
    required this.speakerNames,
    required this.suggestNames,
    this.onRename,
    this.editor,
    this.onTapNotes,
  });

  final SourceInput source;
  final String meetingTimezone;
  final bool active;
  final bool highlighted;
  final bool busy;
  final int linkedNoteCount;
  final VoidCallback onSelect;
  final VoidCallback? onEdit;
  final VoidCallback onDelete;
  final SpeakerNames speakerNames;
  final Future<List<String>> Function(String) suggestNames;
  final Future<void> Function(String, String?)? onRename;
  final Widget? editor;
  final VoidCallback? onTapNotes;

  @override
  State<_TranscriptTurnCard> createState() => _TranscriptTurnCardState();
}

class _TranscriptTurnCardState extends State<_TranscriptTurnCard> {
  bool _hovered = false;

  SpeakerLabels get _labels => widget.speakerNames.forSource(widget.source);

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

  /// One widget per line. Arabic lines read right to left; imported lines
  /// that start with "Name:" show the name in bold.
  List<Widget> _paragraphs(
    ThemeData theme,
    AgpThemeTokens tokens, {
    required bool parseSpeakers,
  }) {
    final style = theme.textTheme.bodyLarge?.copyWith(
      height: 1.55,
      color: tokens.textPrimary,
    );
    final lines = widget.source.content.split('\n');
    return [
      for (final line in lines)
        if (line.trim().isEmpty)
          const SizedBox(height: 6)
        else
          Builder(
            builder: (context) {
              final turn = parseSpeakers
                  ? splitSpeakerLine(line)
                  : (speaker: null, text: line);
              final direction = paragraphDirection(turn.text);
              if (turn.speaker case final speaker?) {
                return _speaker(
                  speaker,
                  _labels.label(speaker),
                  style,
                  line: (
                    text: turn.text,
                    direction: direction,
                    tint: _speakerTint(tokens, speaker),
                  ),
                );
              }
              return Text(line, textDirection: direction, style: style);
            },
          ),
    ];
  }

  Widget _speaker(
    String original,
    String label,
    TextStyle? style, {
    ({String text, TextDirection direction, Color tint})? line,
  }) => _SpeakerNameAnchor(
    label: label,
    original: original,
    name: _labels.nameFor(original),
    suggestions: widget.suggestNames,
    onRename:
        widget.onRename == null ||
            (line != null && !hasInlineSpeakerLabels(widget.source))
        ? null
        : (name) => widget.onRename!(original, name),
    style: style,
    line: line,
  );

  /// Track, channel, time range and ids: kept out of the row, one click
  /// away in the row's menu.
  Future<void> _showDetails(BuildContext context) {
    final source = widget.source;
    final speech = speechSource(source);
    final rows = <(String, String)>[
      if (speech != null) ('Audio', speech.route),
      if (source case SourceInput(:final startMs?, :final endMs?))
        (
          'Time',
          '${startMs / 1000}–${endMs / 1000} s'
              '${source.sourceId.startsWith('asr/') ? ' on the saved track epoch' : ''}',
        ),
      (
        'Recorded',
        formatRecordingTime(context, source.recordedAt, offset: true),
      ),
      ('Meeting time zone', widget.meetingTimezone),
      ('Speaker identity', source.speakerPersonId ?? 'unassigned'),
      if (source.reason case final reason?) ('Correction', reason),
      ('Source', '${source.sourceId} / revision ${source.revision}'),
      ('Meeting', source.meetingId ?? ''),
    ];
    return showDialog<void>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        final tokens = AgpThemeTokens.of(context);
        return AlertDialog(
          title: const Text('Transcript details'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: SelectionArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (label, value) in rows)
                      Padding(
                        padding: EdgeInsets.only(bottom: tokens.spaceSm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.textMuted,
                              ),
                            ),
                            Text(value, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final source = widget.source;
    final speech = speechSource(source);
    // Speaker and m:ss only; track, channel and range live in Details.
    final timeLabel = switch (source.startMs) {
      final start? => transcriptClock(start),
      null => null,
    };
    final speakerLabel =
        speech?.speaker ??
        source.speakerLabel ??
        (isGeneratedTranscript(source)
            ? 'Generated transcript'
            : 'Imported transcript');
    final speakerStyle = theme.textTheme.labelLarge?.copyWith(
      color: tokens.textPrimary,
      fontWeight: FontWeight.w700,
    );
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: tokens.textMuted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final original = source.speakerLabel?.trim();
    final speaker = original != null && original.isNotEmpty
        ? _speaker(
            source.speakerLabel!,
            _labels.label(source.speakerLabel!),
            speakerStyle,
          )
        : Text(
            speakerLabel,
            style: speakerStyle?.copyWith(color: tokens.textSecondary),
          );
    final facts = <Widget>[
      if (timeLabel != null) Text(timeLabel, style: muted),
      if (source.revision > 1 && source.reason != null)
        Text('Edited', style: muted),
    ];

    final trailing = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.linkedNoteCount > 0 && widget.onTapNotes != null)
          TextButton.icon(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              foregroundColor: tokens.accent,
            ),
            onPressed: widget.onTapNotes,
            icon: const Icon(Icons.sticky_note_2_outlined, size: 14),
            label: Text(
              '${widget.linkedNoteCount} ${widget.linkedNoteCount == 1 ? 'note' : 'notes'}',
            ),
          ),
        PopupMenuButton<String>(
          tooltip: 'Transcript segment actions',
          style: IconButton.styleFrom(visualDensity: VisualDensity.compact),
          icon: Icon(
            Icons.more_horiz,
            size: 18,
            color: _hovered || widget.active
                ? tokens.textSecondary
                : tokens.textMuted,
          ),
          onSelected: (value) {
            if (value == 'edit') widget.onEdit?.call();
            if (value == 'delete') widget.onDelete();
            if (value == 'details') unawaited(_showDetails(context));
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'edit',
              enabled: widget.onEdit != null,
              child: const Row(
                children: [
                  Icon(Icons.edit_outlined, size: 17),
                  SizedBox(width: 10),
                  Text('Edit text'),
                ],
              ),
            ),
            const PopupMenuItem(
              value: 'details',
              child: Row(
                children: [
                  Icon(Icons.info_outline, size: 17),
                  SizedBox(width: 10),
                  Text('Details'),
                ],
              ),
            ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: 'delete',
              enabled: !widget.busy,
              child: Row(
                children: [
                  Icon(Icons.delete_outline, size: 17, color: tokens.danger),
                  const SizedBox(width: 10),
                  Text('Delete text', style: TextStyle(color: tokens.danger)),
                ],
              ),
            ),
          ],
        ),
      ],
    );

    final body =
        widget.editor ??
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onDoubleTap: widget.onEdit,
          child: SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _paragraphs(
                theme,
                tokens,
                parseSpeakers: speech == null && source.speakerLabel == null,
              ),
            ),
          ),
        );

    Widget selectable(Widget child) => InkWell(
      borderRadius: BorderRadius.circular(tokens.radiusSm),
      onTap: widget.onSelect,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: child,
      ),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: widget.highlighted
            ? tokens.accentSoft.withValues(alpha: tokens.isDark ? 0.45 : 0.55)
            : _hovered
            ? tokens.surfaceHover.withValues(alpha: 0.35)
            : Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: widget.highlighted
              ? BorderSide(color: tokens.accent, width: 1.5)
              : BorderSide.none,
        ),
        child: Container(
          // The selected segment gets a quiet leading bar, not a card.
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(
                color: widget.active && !widget.highlighted
                    ? tokens.borderStrong
                    : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 4, 6),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Wide rows put the speaker and time in a gutter beside the
              // words; narrow rows stack them on one line above.
              if (constraints.maxWidth >= 520) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 112,
                      child: selectable(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            speaker,
                            if (facts.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Wrap(spacing: tokens.spaceXs, children: facts),
                            ],
                          ],
                        ),
                      ),
                    ),
                    SizedBox(width: tokens.spaceMd),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: body,
                      ),
                    ),
                    SizedBox(width: tokens.spaceXs),
                    trailing,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: selectable(
                          Wrap(
                            spacing: tokens.spaceSm,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [speaker, ...facts],
                          ),
                        ),
                      ),
                      trailing,
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: body,
                  ),
                ],
              );
            },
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

/// The edge between the main view and the side panel. Drag it to resize the
/// panel; screen readers and the keyboard can nudge it too.
class _PanelResizeHandle extends StatefulWidget {
  const _PanelResizeHandle({
    required this.width,
    required this.onChanged,
    required this.onCommitted,
  });

  final double width;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onCommitted;

  @override
  State<_PanelResizeHandle> createState() => _PanelResizeHandleState();
}

class _PanelResizeHandleState extends State<_PanelResizeHandle> {
  static const double _step = 24;
  bool _hovered = false;
  double? _dragWidth;

  double _clamp(double width) => width
      .clamp(
        UiPreferences.minMeetingPanelWidth,
        UiPreferences.maxMeetingPanelWidth,
      )
      .toDouble();

  void _nudge(double delta) => widget.onCommitted(_clamp(widget.width + delta));

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final active = _hovered || _dragWidth != null;
    return Semantics(
      label: 'Resize Notes and Heads Up panel',
      value: '${widget.width.round()} pixels',
      increasedValue: '${_clamp(widget.width + _step).round()} pixels',
      decreasedValue: '${_clamp(widget.width - _step).round()} pixels',
      onIncrease: () => _nudge(_step),
      onDecrease: () => _nudge(-_step),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          key: const ValueKey('meeting-panel-resize'),
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) =>
              setState(() => _dragWidth = widget.width),
          onHorizontalDragUpdate: (details) {
            // The panel sits at the end edge, so dragging toward the start
            // makes it wider.
            final delta = rtl ? details.delta.dx : -details.delta.dx;
            final next = _clamp((_dragWidth ?? widget.width) + delta);
            setState(() => _dragWidth = next);
            widget.onChanged(next);
          },
          onHorizontalDragEnd: (_) {
            final width = _dragWidth ?? widget.width;
            setState(() => _dragWidth = null);
            widget.onCommitted(width);
          },
          onDoubleTap: () =>
              widget.onCommitted(UiPreferences.defaultMeetingPanelWidth),
          child: SizedBox(
            width: 7,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: active ? 3 : 1,
                color: active ? tokens.accent : tokens.borderSubtle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Slides the narrow-layout panel in from the end edge.
class _SlideIn extends StatelessWidget {
  const _SlideIn({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 1, end: 0),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => FractionalTranslation(
        translation: Offset(rtl ? -t : t, 0),
        child: child,
      ),
      child: child,
    );
  }
}

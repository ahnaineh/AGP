import 'dart:async';
import 'dart:math' as math;

import 'package:agp_agent/agp_agent.dart'
    show AnswerPresentationRow, LiveProvider, NoteCitation, WebSource;
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desktop_answer_surface.dart';
import '../../desktop_capture.dart';
import '../../desktop_capture_host.dart';
import '../../desktop_controller.dart';
import '../../desktop_dictation.dart';
import '../../desktop_evidence.dart';
import '../../desktop_meeting_picker.dart' show meetingDisplayTitle;
import '../../desktop_notes.dart';
import '../../desktop_notes_actions.dart';
import '../../desktop_provider_profiles.dart' show providerName;
import '../../desktop_personal_memory.dart' show PersonalEvidence;
import '../../desktop_personal_memory_dialog.dart'
    show showPersonalReplyEvidence;
import '../../desktop_workspace.dart';
import '../../export/desktop_export.dart';
import '../../export/export_document.dart';
import '../export/export_file.dart';
import '../export/export_menu.dart';
import '../export/report_card.dart';
import '../preferences/ui_preferences.dart';
import '../theme/agp_theme_tokens.dart';
import 'answer_blocks.dart';
import 'chat_composer.dart';
import 'citation_quote_preview.dart';
import 'evidence_inspector.dart';
import '../duo/duo_mark.dart';
import '../duo/duo_reaction.dart';
import 'agent_action_card.dart';
import 'web_sources.dart';

/// Callback to open the Notes dialog for a meeting or specific correction note.
typedef OpenNotesCallback = Future<void> Function({
  String? meetingId,
  String? noteId,
  String? title,
});

/// Single continuous companion chat stream with composable rich answer blocks,
/// elevated composer, and integrated desktop/narrow Evidence Inspector.
class ChatView extends StatefulWidget {
  const ChatView({
    super.key,
    required this.controller,
    required this.questionController,
    required this.questionFocus,
    required this.onAct,
    required this.onOpenConnections,
    this.onConnectModel,
    this.onChooseAudio,
    this.capture,
    this.uiPreferences,
    this.onOpenMeetings,
    this.onOpenMeeting,
    this.onOpenNotes,
    this.onImportTranscript,
    this.onEvidenceOpenChanged,
    this.visualCanvasBuilder,
    this.composerActive = true,
  });

  final DesktopController controller;
  final TextEditingController questionController;
  final FocusNode questionFocus;
  final Future<void> Function(Future<void> Function()) onAct;
  final VoidCallback onOpenConnections;

  /// First-run Connect: opens the connect sheet in place. Falls back to
  /// [onOpenConnections] when null.
  final VoidCallback? onConnectModel;

  /// Opens the Record audio choice when no audio is chosen yet.
  final VoidCallback? onChooseAudio;
  final DesktopCaptureHost? capture;
  final bool composerActive;

  /// Optional explicit UI preferences override. When omitted, reads from
  /// `controller.uiPreferences` if attached, else [UiPreferences.defaults].
  final UiPreferences? uiPreferences;

  /// Switches the shell to the Meetings library.
  final VoidCallback? onOpenMeetings;

  /// Jumps directly to a specific meeting (and optional cited source) in the
  /// Meetings library.
  final OpenEvidenceMeetingCallback? onOpenMeeting;

  /// Opens the meeting notes dialog (used for correction note links).
  final OpenNotesCallback? onOpenNotes;

  /// Triggers the Import transcript dialog from the empty state.
  final VoidCallback? onImportTranscript;

  /// Notifies the host shell when the desktop Evidence Inspector opens/closes.
  final ValueChanged<bool>? onEvidenceOpenChanged;

  /// Optional custom renderer hook for [VisualCanvasBlock]s.
  final VisualCanvasRenderer? visualCanvasBuilder;

  static const ValueKey<String> streamColumnKey = ValueKey<String>(
    'chat-stream-column',
  );

  /// The Ask header's "New question" button.
  static const ValueKey<String> newQuestionKey = ValueKey<String>(
    'chat-new-question',
  );
  static const ValueKey<String> savedAnswersKey = ValueKey<String>(
    'chat-saved-answers',
  );

  @override
  State<ChatView> createState() => ChatViewState();
}

class ChatViewState extends State<ChatView> {
  static const _conversationPage = 40;

  final _chatScroll = ScrollController();
  final _bookmarksScroll = ScrollController();

  bool _bookmarksOnly = false;

  /// Runs seen in progress here; when one succeeds Duo briefly reacts.
  final Set<String> _liveRunIds = {};
  final Set<String> _freshAnswerIds = {};
  int _visibleTurnCount = _conversationPage;
  Set<String>? _readingRunIds;
  String? _scopedMeetingId;
  _InspectorSession? _inspector;
  ({String runId, int index, Future<ExportDocument> document})? _reportPreview;

  DesktopController get c => widget.controller;

  DictationTranscriber? get _transcribe {
    final capture = widget.capture;
    final profiles = capture?.speech?.profiles;
    if (capture == null || profiles == null) return null;
    return ({
      required finish,
      required cancelled,
      required onRecording,
      required onTranscribing,
      required onLevel,
    }) => transcribeDictation(
      c,
      capture,
      profiles,
      finish: finish,
      cancelled: cancelled,
      onRecording: onRecording,
      onTranscribing: onTranscribing,
      onLevel: onLevel,
    );
  }

  /// Whether the desktop Evidence Inspector side panel is currently open.
  bool get hasOpenEvidence => _inspector != null;

  /// Closes the desktop Evidence Inspector side panel if open.
  void closeEvidence() {
    if (_inspector == null) return;
    setState(() => _inspector = null);
    widget.onEvidenceOpenChanged?.call(false);
  }

  /// Moves keyboard focus into the chat composer input.
  VoidCallback? get _startRecording {
    final controls = widget.capture?.controls;
    if (controls == null) return null;
    return () {
      if (controls.canStart) {
        unawaited(controls.startManual());
      } else if (widget.onChooseAudio case final choose?) {
        choose();
      } else {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Right-click Record to choose which audio to record.',
            ),
          ),
        );
      }
    };
  }

  void focusComposer() {
    widget.questionFocus.requestFocus();
  }

  /// Sets the active meeting scope in the composer (e.g. from "Ask in Chat")
  /// and focuses the composer input.
  void scopeMeeting(String? meetingId) {
    setState(() {
      _scopedMeetingId = meetingId;
      _bookmarksOnly = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.questionFocus.requestFocus();
    });
  }

  /// Switches the chat stream to bookmarked answers.
  void showBookmarks() {
    setState(() {
      _bookmarksOnly = true;
    });
  }

  String? _revealRunId;
  final GlobalKey _revealKey = GlobalKey(debugLabel: 'chat-reveal');

  /// Shows the conversation and scrolls [runId]'s turn into view.
  void revealTurn(String runId) {
    final newestFirst = _conversationTurns().reversed.toList();
    final index = newestFirst.indexWhere((turn) => turn.runId == runId);
    if (index < 0) return;
    setState(() {
      _bookmarksOnly = false;
      _readingRunIds = null;
      _reportPreview = null;
      _revealRunId = runId;
      if (_visibleTurnCount <= index) {
        _visibleTurnCount =
            (index ~/ _conversationPage + 1) * _conversationPage;
      }
    });
    _scrollToReveal(0);
  }

  void _scrollToReveal(int attempt) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _revealRunId == null) return;
      final target = _revealKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(target, alignment: 0.3);
        return;
      }
      // The list builds lazily: step towards older turns until it is built.
      if (attempt >= 80 || !_chatScroll.hasClients) return;
      final position = _chatScroll.position;
      // The list is reversed, so stepping forward only reaches older turns.
      // Start from the newest turn so a newer target is not skipped.
      if (attempt == 0 && position.pixels > 0) {
        _chatScroll.jumpTo(0);
        _scrollToReveal(attempt + 1);
        return;
      }
      if (position.pixels >= position.maxScrollExtent) return;
      _chatScroll.jumpTo(
        math.min(
          position.pixels + position.viewportDimension * 0.8,
          position.maxScrollExtent,
        ),
      );
      _scrollToReveal(attempt + 1);
    });
  }

  /// Clears the meeting scope, shows the latest messages and focuses the
  /// composer for a new question.
  void startNewChat() {
    resetToLatest();
    scopeMeeting(null);
  }

  /// Closes a report preview so the composer is visible again.
  void showComposer() {
    if (_reportPreview != null) setState(() => _reportPreview = null);
  }

  /// Exits bookmarks mode and jumps to the latest message.
  void resetToLatest() {
    setState(() {
      _bookmarksOnly = false;
      _readingRunIds = null;
      _reportPreview = null;
    });
    if (_chatScroll.hasClients) {
      _chatScroll.jumpTo(0);
    }
  }

  @override
  void initState() {
    super.initState();
    _chatScroll.addListener(_pageConversation);
  }

  @override
  void dispose() {
    _chatScroll.removeListener(_pageConversation);
    _chatScroll.dispose();
    _bookmarksScroll.dispose();
    super.dispose();
  }

  /// Always reads `controller.turns` and `controller.timeline` directly so
  /// direct fixture mutations in tests are observed immediately. Recording-log
  /// [MeetingActivity] entries are excluded from the conversation stream.
  List<SavedTurn> _conversationTurns() {
    final timelineTurns = c.timeline.whereType<SavedTurn>().toList();
    if (timelineTurns.length > c.turns.length) {
      return timelineTurns;
    }
    return c.turns;
  }

  UiPreferences _effectivePreferences() =>
      widget.uiPreferences ?? c.uiPreferences?.value ?? UiPreferences.defaults;

  Meeting? _resolvedScopedMeeting() {
    final id = _scopedMeetingId;
    if (id == null) return null;
    return c.meetings.where((m) => m.id == id).firstOrNull;
  }

  void _pageConversation() {
    if (!mounted || _bookmarksOnly || !_chatScroll.hasClients) return;
    final position = _chatScroll.position;
    if (!position.hasContentDimensions) return;
    final offset = position.pixels;
    final turns = _conversationTurns();
    if (offset > 64 && _readingRunIds == null) {
      setState(() => _readingRunIds = turns.map((t) => t.runId).toSet());
    } else if (offset <= 16 && _readingRunIds != null) {
      setState(() => _readingRunIds = null);
    }
    if (position.maxScrollExtent - offset < 160 &&
        _visibleTurnCount < turns.length) {
      setState(() => _visibleTurnCount += _conversationPage);
    }
  }

  void _setInspector(_InspectorSession? session) {
    final wasOpen = _inspector != null;
    final isOpen = session != null;
    setState(() => _inspector = session);
    if (wasOpen != isOpen) {
      widget.onEvidenceOpenChanged?.call(isOpen);
    }
  }

  void _send() {
    final text = widget.questionController.text;
    if (!c.canSend(text)) return;
    widget.questionController.clear();
    final wasOpen = _inspector != null;
    setState(() {
      _bookmarksOnly = false;
      _readingRunIds = null;
      _inspector = null;
    });
    if (wasOpen) widget.onEvidenceOpenChanged?.call(false);
    if (_chatScroll.hasClients) _chatScroll.jumpTo(0);
    final scopedMeetingId = _scopedMeetingId;
    unawaited(
      widget.onAct(
        () => c.ask(
          text,
          activeRecordingId: widget.capture?.activeMeetingId,
          scopedMeetingId: scopedMeetingId,
          useExplicitScope: true,
        ),
      ),
    );
  }

  void _populatePrompt(String prompt) {
    widget.questionController.text = prompt;
    widget.questionController.selection = TextSelection.collapsed(
      offset: prompt.length,
    );
    widget.questionFocus.requestFocus();
  }

  void _handleScopeMeetingChanged(Meeting? meeting) {
    setState(() => _scopedMeetingId = meeting?.id);
    if (meeting != null) {
      unawaited(widget.onAct(() => c.selectMeeting(meeting)));
    }
  }

  Future<void> _saveCitedNote(SavedTurn turn, String answer, SourceRef ref) =>
      saveCitedAssistantNote(
        notes: c.notes,
        memory: c.memory,
        runId: turn.runId,
        answer: answer,
        ref: ref,
      );

  Future<String> _reopenPresentationQuote(AnswerPresentationRow row) async {
    final saved = await readSavedExcerpt(c.memory, row.source);
    if (!saved.excerpt.text.contains(row.quote)) {
      throw StateError('The selected statement is unavailable.');
    }
    return row.quote;
  }

  Future<void> _draftPresentationFollowUp(AnswerPresentationRow row) async {
    final quote = await _reopenPresentationQuote(row);
    if (!mounted) return;
    if (widget.questionController.text.trim().isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Send or clear your draft first.')),
      );
      return;
    }
    widget.questionController.text =
        'What does the meeting record say about this excerpt?\n\n“$quote”';
    widget.questionController.selection = TextSelection.collapsed(
      offset: widget.questionController.text.length,
    );
    widget.questionFocus.requestFocus();
  }

  String _presentationSourceLabel(AnswerPresentationRow row) => switch (c
      .meetings
      .where((meeting) => meeting.id == row.meetingId)
      .firstOrNull) {
    final meeting? => meetingDisplayTitle(context, meeting),
    null => row.source.sourceId,
  };

  Future<void> _openVerifiedSource({
    required SavedTurn turn,
    required SourceRef ref,
    required List<SourceRef> allSources,
    required List<NoteCitation> allNotes,
    required bool desk,
    int? activeIndex,
  }) async {
    final meetingText = turn.meetingNoteText;
    final entry = await verifyTranscriptEvidence(
      context,
      controller: c,
      ref: ref,
      citationNumber: activeIndex == null ? null : turn.citationNumber(ref),
      onSaveNote: meetingText == null
          ? null
          : (targetRef) => _saveCitedNote(turn, meetingText, targetRef),
    );
    if (!mounted) return;
    if (desk) {
      _setInspector(
        _InspectorSession(
          turn: turn,
          entry: entry,
          sources: allSources,
          noteCitations: allNotes,
          activeIndex: activeIndex,
        ),
      );
    } else {
      await showEvidenceDialog(context, entry.toEvidencePreview());
    }
  }

  VerifiedEvidenceEntry _visibleEvidence(VerifiedEvidenceEntry entry) {
    if (!c.deletedMeetings.contains(entry.meetingId)) return entry;
    return VerifiedEvidenceEntry(
      label: 'Transcript passage',
      text: c.deletedByRetentionThisSession(entry.meetingId)
          ? deletedByRetention
          : 'This source is no longer available.',
      newerRevision: false,
      citationNumber: entry.citationNumber,
      sourceRef: entry.sourceRef,
    );
  }

  Future<void> _openSourcesAction({
    required SavedTurn turn,
    required List<SourceRef> evidence,
    required List<NoteCitation> notes,
    required bool desk,
  }) async {
    // CRITICAL #5 contract: on viewports < 1100px, tapping 'Sources (N)' MUST
    // open a BottomSheet (ListView + ListTile 'Excerpt N'/'Full transcript N',
    // no raw sourceId), then AlertDialog with SelectableText + 'Close'.
    if (!desk) {
      final selected = await showReplySources(
        context,
        controller: c,
        evidence: evidence,
        notes: notes,
        citationNumber: turn.citationNumber,
      );
      if (!mounted) return;
      switch (selected) {
        case SourceRef ref:
          final index = evidence.indexOf(ref);
          await _openVerifiedSource(
            turn: turn,
            ref: ref,
            allSources: evidence,
            allNotes: notes,
            desk: false,
            activeIndex: index >= 0 ? index : null,
          );
        case NoteCitation citation:
          await showSavedNoteEvidence(
            context,
            c.notes,
            citation,
            memory: c.memory,
          );
      }
      return;
    }

    // Wide desktop (>= 1100px): open the right-hand Evidence Inspector directly
    // after re-verifying the first transcript source (failing closed on error).
    if (evidence.isNotEmpty) {
      await _openVerifiedSource(
        turn: turn,
        ref: evidence.first,
        allSources: evidence,
        allNotes: notes,
        desk: true,
        activeIndex: 0,
      );
    } else if (notes.isNotEmpty) {
      await showSavedNoteEvidence(
        context,
        c.notes,
        notes.first,
        memory: c.memory,
      );
    }
  }

  Future<void> _openMeetingFromInspector(
    String meetingId,
    SourceRef? ref,
  ) async {
    await widget.onAct(() async {
      final meeting = c.meetings.where((m) => m.id == meetingId).firstOrNull;
      if (meeting != null) {
        await c.selectMeeting(meeting);
      }
      if (ref != null) {
        await c.inspectCitation(ref);
      }
      if (widget.onOpenMeeting case final open?) {
        await open(meetingId, ref);
      } else {
        widget.onOpenMeetings?.call();
      }
    });
  }

  void _trackFreshAnswers(List<SavedTurn> turns) {
    for (final turn in turns) {
      if (!turn.status.isTerminal) {
        _liveRunIds.add(turn.runId);
      } else if (_liveRunIds.remove(turn.runId) &&
          turn.status == RunStatus.succeeded &&
          turn.answer?['status'] != 'not_found') {
        _freshAnswerIds.add(turn.runId);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable?>[
      c,
      c.uiPreferences,
      widget.capture?.controls,
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final prefs = _effectivePreferences();
        final allTurns = _conversationTurns();
        _trackFreshAnswers(allTurns);
        final bookmarks = allTurns.where((t) => t.bookmarked).toList();
        final reading = _readingRunIds;
        final visible = reading == null
            ? allTurns
            : allTurns.where((t) => reading.contains(t.runId)).toList();

        final items = _bookmarksOnly
            ? bookmarks.reversed.toList()
            : visible.reversed.take(_visibleTurnCount).toList();

        final preview = _reportPreview;
        final reportTurn = preview == null
            ? null
            : allTurns.where((turn) => turn.runId == preview.runId).firstOrNull;
        final openReport =
            preview != null &&
                reportTurn != null &&
                preview.index < reportTurn.reports.length
            ? reportTurn.reports[preview.index]
            : null;

        return CallbackShortcuts(
          bindings: {
            if (_inspector != null)
              const SingleActivator(LogicalKeyboardKey.escape): closeEvidence,
          },
          child: LayoutBuilder(
            builder: (context, size) {
              final windowWidth = MediaQuery.sizeOf(context).width;
              final desk =
                  windowWidth >= kEvidenceInspectorDesktopWidth &&
                  size.maxWidth >= 820;
              final inspectorWidth = size.maxWidth >= 980 ? 360.0 : 340.0;
              final session = _inspector;

              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (openReport != null)
                    Expanded(
                      child: ReportPreview(
                        title: openReport.draft.title,
                        document: preview!.document,
                        onClose: () => setState(() => _reportPreview = null),
                      ),
                    )
                  else
                    Expanded(
                      child: _buildStreamColumn(
                        context,
                        items: items,
                        totalTurnCount: allTurns.length,
                        bookmarkCount: bookmarks.length,
                        desk: desk,
                        prefs: prefs,
                      ),
                    ),
                  if (openReport == null && desk && session != null)
                    EvidenceInspectorPanel(
                      width: inspectorWidth,
                      entry: _visibleEvidence(session.entry),
                      sources: session.sources,
                      noteCitations: session.noteCitations,
                      citationNumber: session.turn.citationNumber,
                      activeSourceIndex: session.activeIndex,
                      onClose: closeEvidence,
                      onSelectSource: (index) {
                        if (index < 0 || index >= session.sources.length) {
                          return;
                        }
                        unawaited(
                          widget.onAct(
                            () => _openVerifiedSource(
                              turn: session.turn,
                              ref: session.sources[index],
                              allSources: session.sources,
                              allNotes: session.noteCitations,
                              desk: true,
                              activeIndex: index,
                            ),
                          ),
                        );
                      },
                      onSelectNoteCitation: (citation) {
                        unawaited(
                          widget.onAct(
                            () => showSavedNoteEvidence(
                              context,
                              c.notes,
                              citation,
                              memory: c.memory,
                            ),
                          ),
                        );
                      },
                      onOpenInMeeting:
                          widget.onOpenMeeting != null ||
                              widget.onOpenMeetings != null
                          ? _openMeetingFromInspector
                          : null,
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildStreamColumn(
    BuildContext context, {
    required List<SavedTurn> items,
    required int totalTurnCount,
    required int bookmarkCount,
    required bool desk,
    required UiPreferences prefs,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final horizontalPad = MediaQuery.sizeOf(context).width < 480 ? 14.0 : 24.0;
    final hasMorePages = !_bookmarksOnly && totalTurnCount > _visibleTurnCount;
    // New question has something to clear once there is a conversation, a
    // meeting scope or the saved-answers view.
    final canStartOver =
        totalTurnCount > 0 || _scopedMeetingId != null || _bookmarksOnly;

    void toggleSaved() {
      setState(() {
        _bookmarksOnly = !_bookmarksOnly;
        _inspector = null;
      });
      widget.onEvidenceOpenChanged?.call(false);
    }

    return Material(
      color: tokens.canvas,
      child: Center(
        child: ConstrainedBox(
          key: ChatView.streamColumnKey,
          constraints: BoxConstraints(maxWidth: prefs.chatWidth.maxWidth),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Minimal header: only when it has something to show.
                if (canStartOver ||
                    _readingRunIds != null ||
                    (_inspector != null && !desk) ||
                    bookmarkCount > 0) ...[
                  Padding(
                    padding: EdgeInsets.only(
                      top: tokens.spaceMd,
                      bottom: tokens.spaceSm,
                    ),
                    // Below about 480 px the Saved and New question
                    // actions shrink to icon buttons with tooltips, so
                    // Latest, Sources, Saved and New question fit together.
                    child: LayoutBuilder(
                      builder: (context, header) {
                        final compact = header.maxWidth < 480;
                        return Row(
                          children: [
                            Expanded(
                              child: Text(
                                _bookmarksOnly ? 'Saved answers' : '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            if (!_bookmarksOnly && _readingRunIds != null)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: _LatestPillButton(
                                  onPressed: () {
                                    if (_chatScroll.hasClients) {
                                      _chatScroll.jumpTo(0);
                                    }
                                    setState(() => _readingRunIds = null);
                                  },
                                ),
                              ),
                            if (_inspector case final session? when !desk)
                              IconButton(
                                tooltip: 'Transcript evidence',
                                onPressed: () => showEvidenceDialog(
                                  context,
                                  _visibleEvidence(session.entry)
                                      .toEvidencePreview(),
                                ),
                                icon: Icon(
                                  Icons.source_outlined,
                                  size: 17,
                                  color: tokens.accent,
                                ),
                              ),
                            if (bookmarkCount > 0 || _bookmarksOnly)
                              Semantics(
                                selected: _bookmarksOnly,
                                child: compact
                                    ? IconButton(
                                        key: ChatView.savedAnswersKey,
                                        tooltip:
                                            'Saved answers ($bookmarkCount)',
                                        isSelected: _bookmarksOnly,
                                        color: tokens.textSecondary,
                                        selectedIcon: Icon(
                                          Icons.bookmark_rounded,
                                          size: 18,
                                          color: tokens.accent,
                                        ),
                                        style: IconButton.styleFrom(
                                          backgroundColor: _bookmarksOnly
                                              ? tokens.accentSoft
                                              : null,
                                        ),
                                        icon: const Icon(
                                          Icons.bookmark_border_rounded,
                                          size: 18,
                                        ),
                                        onPressed: toggleSaved,
                                      )
                                    : TextButton.icon(
                                        key: ChatView.savedAnswersKey,
                                        style: TextButton.styleFrom(
                                          foregroundColor: _bookmarksOnly
                                              ? tokens.accent
                                              : tokens.textSecondary,
                                          backgroundColor: _bookmarksOnly
                                              ? tokens.accentSoft
                                              : null,
                                        ),
                                        icon: Icon(
                                          _bookmarksOnly
                                              ? Icons.bookmark_rounded
                                              : Icons.bookmark_border_rounded,
                                          size: 16,
                                        ),
                                        label: Text(
                                          'Saved answers ($bookmarkCount)',
                                        ),
                                        onPressed: toggleSaved,
                                      ),
                              ),
                            if (canStartOver)
                              Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: compact
                                    ? IconButton(
                                        key: ChatView.newQuestionKey,
                                        tooltip: 'New question',
                                        color: tokens.textSecondary,
                                        icon: const Icon(
                                          Icons.add_rounded,
                                          size: 18,
                                        ),
                                        onPressed: startNewChat,
                                      )
                                    : TextButton.icon(
                                        key: ChatView.newQuestionKey,
                                        style: TextButton.styleFrom(
                                          foregroundColor: tokens.textSecondary,
                                        ),
                                        icon: const Icon(
                                          Icons.add_rounded,
                                          size: 16,
                                        ),
                                        label: const Text('New question'),
                                        onPressed: startNewChat,
                                      ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                  Divider(height: 1, color: tokens.borderSubtle),
                ],

                // Main stream or welcome state
                Expanded(
                  child: _bookmarksOnly && items.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.bookmark_border_rounded,
                                size: 28,
                                color: tokens.textMuted,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'No bookmarked answers',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: tokens.textMuted,
                                ),
                              ),
                            ],
                          ),
                        )
                      : items.isEmpty
                      ? _EmptyChatWelcome(
                          meetings: c.meetings,
                          selectedMeeting: c.selectedMeeting,
                          desk: desk,
                          busy: c.busy,
                          onSelectPrompt: _populatePrompt,
                          connected: c.configuration != null,
                          onOpenConnections: widget.onOpenConnections,
                          onConnectModel: widget.onConnectModel,
                          onRecord: _startRecording,
                          onOpenMeetings: widget.onOpenMeetings,
                          onImportTranscript: widget.onImportTranscript,
                        )
                      : Align(
                          alignment: Alignment.topCenter,
                          child: ListView.builder(
                            key: PageStorageKey(
                              _bookmarksOnly ? 'bookmarks' : 'conversation',
                            ),
                            controller: _bookmarksOnly
                                ? _bookmarksScroll
                                : _chatScroll,
                            reverse: true,
                            padding: EdgeInsets.only(
                              top: tokens.spaceXl,
                              bottom: tokens.spaceSm,
                            ),
                            findChildIndexCallback: (key) {
                              final index = items.indexWhere(
                                (turn) => ValueKey('turn/${turn.runId}') == key,
                              );
                              return index < 0 ? null : index;
                            },
                            itemCount: items.length + (hasMorePages ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (index == items.length) {
                                return Padding(
                                  padding: EdgeInsets.only(
                                    bottom: tokens.spaceLg,
                                  ),
                                  child: Center(
                                    child: OutlinedButton.icon(
                                      onPressed: () => setState(
                                        () => _visibleTurnCount +=
                                            _conversationPage,
                                      ),
                                      icon: const Icon(
                                        Icons.history_rounded,
                                        size: 16,
                                      ),
                                      label: const Text(
                                        'Load earlier messages',
                                      ),
                                    ),
                                  ),
                                );
                              }
                              final turn = items[index];
                              final built = _buildTurn(
                                context,
                                turn,
                                desk: desk,
                              );
                              return KeyedSubtree(
                                key: ValueKey('turn/${turn.runId}'),
                                child: turn.runId == _revealRunId
                                    ? KeyedSubtree(
                                        key: _revealKey,
                                        child: built,
                                      )
                                    : built,
                              );
                            },
                          ),
                        ),
                ),

                // Inline controller error banner
                if (c.error case final error?)
                  Padding(
                    padding: EdgeInsets.only(top: tokens.spaceSm),
                    child: Semantics(
                      liveRegion: true,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: tokens.spaceMd,
                          vertical: tokens.spaceSm,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.dangerSoft,
                          borderRadius: BorderRadius.circular(tokens.radiusMd),
                          border: Border.all(
                            color: tokens.danger.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const DuoMark(size: 28, pose: DuoPose.error),
                            SizedBox(width: tokens.spaceSm),
                            Expanded(
                              child: Text(
                                error,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.danger,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // Live indicator when controller is busy before turn is created
                if (c.busy && c.turns.every((turn) => turn.status.isTerminal))
                  Padding(
                    padding: EdgeInsets.only(top: tokens.spaceSm),
                    child: const _LiveTurnStatus(),
                  ),

                // Elevated studio composer
                ChatComposer(
                  controller: c,
                  textController: widget.questionController,
                  focusNode: widget.questionFocus,
                  onSend: _send,
                  onStop: c.cancel,
                  onOpenConnections: widget.onOpenConnections,
                  onConnectModel: widget.onConnectModel,
                  onAct: widget.onAct,
                  transcribe: _transcribe,
                  active: widget.composerActive,
                  sendWithEnter: prefs.sendWithEnter,
                  meetings: c.meetings,
                  scopedMeeting: _resolvedScopedMeeting(),
                  onScopeMeetingChanged: _handleScopeMeetingChanged,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTurn(
    BuildContext context,
    SavedTurn turn, {
    required bool desk,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final savedAnswer = turn.answer;
    final citations = turn.citationView;
    final evidence = citations.sources.whereType<SourceRef>().toList();
    final notes = citations.sources.whereType<NoteCitation>().toList();
    final inlineSourceCount = citations.token == null
        ? evidence.length
        : citations.sources.length;

    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spaceXl + 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // User message bubble (warm rounded surface)
          Align(
            alignment: Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: 0.84,
              child: Align(
                alignment: Alignment.centerRight,
                child: Container(
                  decoration: BoxDecoration(
                    color: tokens.userBubble,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(18),
                      topRight: Radius.circular(18),
                      bottomLeft: Radius.circular(18),
                      bottomRight: Radius.circular(5),
                    ),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: tokens.spaceLg,
                    vertical: tokens.spaceMd,
                  ),
                  child: SelectableText(
                    turn.question,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: tokens.userBubbleText,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            ),
          ),

          SizedBox(height: tokens.spaceLg),

          // Writes and sends this turn asked for: approval cards, receipts.
          AgentActionsForTurn(
            actions: c.agentActions,
            runId: turn.runId,
            meetingTitle: (id) =>
                c.meetings.where((m) => m.id == id).firstOrNull?.title,
          ),

          // Assistant editorial response (no clunky outer box)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (savedAnswer case final answer?) ...[
                if (answer['status'] == 'not_found') ...[
                  const DuoNotFoundNote(),
                  SizedBox(height: tokens.spaceSm),
                ],
                AnswerBlocksView(
                  blocks: parseAnswerBlocks(citations.markdown!),
                  citationToken: citations.token,
                  answerId: turn.runId,
                  citationCount: inlineSourceCount,
                  citationLabel: (index) =>
                      switch (citations.sources.elementAtOrNull(index)) {
                        SourceRef ref =>
                          ref.startUtf16 == null
                              ? 'Full transcript ${index + 1}'
                              : 'Excerpt ${index + 1}',
                        NoteCitation _ => 'Note ${index + 1}',
                        PersonalEvidence _ => 'Personal memory ${index + 1}',
                        WebSource web =>
                          'Web: ${web.title.isEmpty ? web.domain : web.title}',
                        _ => null,
                      },
                  citationDomain: (index) =>
                      switch (citations.sources.elementAtOrNull(index)) {
                        WebSource web => web.domain,
                        _ => null,
                      },
                  citationPreview: (index) =>
                      switch (citations.sources.elementAtOrNull(index)) {
                        SourceRef ref when ref.startUtf16 != null =>
                          CitationQuotePreview(
                            key: ValueKey((turn.runId, index)),
                            controller: c,
                            source: ref,
                            number: index + 1,
                          ),
                        _ => null,
                      },
                  onCitationTap: inlineSourceCount == 0
                      ? null
                      : (index) {
                          if (index < 0 || index >= citations.sources.length) {
                            return;
                          }
                          final source = citations.sources[index];
                          unawaited(
                            widget.onAct(() async {
                              switch (source) {
                                case SourceRef ref:
                                  await _openVerifiedSource(
                                    turn: turn,
                                    ref: ref,
                                    allSources: evidence,
                                    allNotes: notes,
                                    desk: desk,
                                    activeIndex: evidence.indexOf(ref),
                                  );
                                case NoteCitation note:
                                  await showSavedNoteEvidence(
                                    context,
                                    c.notes,
                                    note,
                                  );
                                case PersonalEvidence item:
                                  await showPersonalReplyEvidence(
                                    context,
                                    c.personalMemory,
                                    [item],
                                  );
                                case WebSource web:
                                  await openWebSource(context, web);
                              }
                            }),
                          );
                        },
                  visualCanvasBuilder: widget.visualCanvasBuilder,
                ),
                if (turn.webSources case final web when web.isNotEmpty) ...[
                  SizedBox(height: tokens.spaceSm),
                  WebSourcesList(
                    sources: web,
                    onOpen: (source) =>
                        unawaited(openWebSource(context, source)),
                  ),
                ],
                for (final (index, report) in turn.reports.indexed) ...[
                  SizedBox(height: tokens.spaceMd),
                  ReportCard(
                    key: ValueKey((turn.runId, index)),
                    report: report,
                    onDownload: (format) async {
                      await downloadReport(
                        context,
                        title: report.draft.title,
                        createdAt: report.createdAt,
                        format: format,
                        load: () => loadGeneratedReport(c, report),
                      );
                    },
                    onPreview: () => setState(
                      () => _reportPreview = (
                        runId: turn.runId,
                        index: index,
                        document: loadGeneratedReport(c, report),
                      ),
                    ),
                  ),
                ],
                if (turn.limitations.isNotEmpty) ...[
                  SizedBox(height: tokens.spaceSm),
                  for (final note in turn.limitations)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.info_outline_rounded,
                              size: 14,
                              color: tokens.textMuted,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              note,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (turn.presentation case final presentation?) ...[
                  SizedBox(height: tokens.spaceMd),
                  DesktopAnswerSurface(
                    key: ValueKey(turn.runId),
                    presentation: presentation,
                    sourceLabel: _presentationSourceLabel,
                    onOpenSource: (row) => widget.onAct(
                      () => _openVerifiedSource(
                        turn: turn,
                        ref: row.source,
                        allSources: [row.source],
                        allNotes: const [],
                        desk: desk,
                        activeIndex: 0,
                      ),
                    ),
                    onCopy: (row) => widget.onAct(() async {
                      final quote = await _reopenPresentationQuote(row);
                      await Clipboard.setData(ClipboardData(text: quote));
                    }),
                    onFollowUp: (row) =>
                        widget.onAct(() => _draftPresentationFollowUp(row)),
                  ),
                ],
                if (turn.noteLinks.isNotEmpty) ...[
                  SizedBox(height: tokens.spaceSm),
                  _buildCorrectionLinks(
                    context,
                    turn.noteLinks,
                    showText:
                        answer['localNoteAction'] != true ||
                        answer['showNoteText'] == true,
                  ),
                ],
                if (answer['localNoteAction'] != true) ...[
                  if (widget.capture case final capture?)
                    if (turn.meetingNoteText case final meetingText?)
                      _buildMarkAnswerNow(capture, turn, meetingText),
                ],
              ] else ...[
                _buildCorrectionLinks(
                  context,
                  c.notes.correctionsFromTurn(turn.runId),
                  showText: false,
                ),
                if (turn.status.isTerminal)
                  _TurnTerminalNotice(turn: turn)
                else
                  _LiveTurnStatus(
                    cancelling: turn.status == RunStatus.cancelRequested,
                  ),
              ],

              if (c.canRetry(turn.runId)) ...[
                SizedBox(height: tokens.spaceSm),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: c.providerBusy || c.configuration == null
                        ? null
                        : () => widget.onAct(
                            () => c.retry(
                              turn.runId,
                              scopedMeetingId: _scopedMeetingId,
                              useExplicitScope: true,
                            ),
                          ),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Try again'),
                  ),
                ),
              ],

              if (turn.status.isTerminal) ...[
                SizedBox(height: tokens.spaceSm),
                _buildReplyFooter(
                  context,
                  turn: turn,
                  answer: savedAnswer,
                  evidence: evidence,
                  notes: notes,
                  desk: desk,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCorrectionLinks(
    BuildContext context,
    List<NoteLink> links, {
    required bool showText,
  }) {
    final items = links.map(c.notes.readNote).whereType<MeetingNote>().toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showText)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              'Your meeting corrections',
              style: theme.textTheme.labelMedium?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ),
        for (final note in items) ...[
          if (showText)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SelectableText(
                note.text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
            ),
          TextButton.icon(
            onPressed: widget.onOpenNotes == null
                ? null
                : () => widget.onOpenNotes!(
                    meetingId: note.meetingId,
                    noteId: note.id,
                    title: switch (c.meetings
                        .where((item) => item.id == note.meetingId)
                        .firstOrNull) {
                      final meeting? => meetingDisplayTitle(context, meeting),
                      null => 'Recording notes',
                    },
                  ),
            icon: const Icon(Icons.link_rounded, size: 16),
            label: Text(
              note.correctedAt != null ? 'Open correction note' : 'Open note',
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMarkAnswerNow(
    DesktopCaptureHost capture,
    SavedTurn turn,
    String answer,
  ) => ListenableBuilder(
    listenable: capture.controls,
    builder: (context, _) {
      final meetingId = capture.activeMeetingId;
      if (meetingId == null ||
          capture.controls.state != DesktopCaptureState.recording) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () {
              try {
                markAssistantNoteNow(
                  notes: c.notes,
                  capture: capture,
                  meetingId: meetingId,
                  runId: turn.runId,
                  answer: answer,
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Assistant answer saved at the recording mark.',
                    ),
                  ),
                );
              } catch (_) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Could not mark this answer. Check active audio and note length.',
                    ),
                  ),
                );
              }
            },
            icon: const Icon(Icons.bookmark_add_outlined, size: 16),
            label: const Text('Save answer at this recording moment'),
          ),
        ),
      );
    },
  );

  Widget _buildReplyFooter(
    BuildContext context, {
    required SavedTurn turn,
    required Map<String, dynamic>? answer,
    required List<SourceRef> evidence,
    required List<NoteCitation> notes,
    required bool desk,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final text = turn.meetingNoteText;
    final busy = c.providerBusy;
    final sourceCount = evidence.length + notes.length;
    final preferences = turn.personalEvidence;

    Future<void> export(ExportFormat format) => downloadDocument(
      context,
      title: turn.question,
      date: DateTime.now(),
      format: format,
      load: () => loadChatReport(c, [turn], answerOnly: true),
    );

    return Wrap(
      spacing: 2,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: text == null ? 'Copy question' : 'Copy answer',
          icon: const Icon(Icons.content_copy_rounded, size: 18),
          color: tokens.textMuted,
          visualDensity: VisualDensity.compact,
          onPressed: () => widget.onAct(
            () => Clipboard.setData(ClipboardData(text: text ?? turn.question)),
          ),
        ),
        if (turn.status == RunStatus.succeeded)
          IconButton(
            tooltip: turn.bookmarked ? 'Remove bookmark' : 'Bookmark answer',
            isSelected: turn.bookmarked,
            icon: const Icon(Icons.bookmark_border_rounded, size: 18),
            selectedIcon: const Icon(Icons.bookmark_rounded, size: 18),
            color: turn.bookmarked ? tokens.accent : tokens.textMuted,
            visualDensity: VisualDensity.compact,
            onPressed: busy
                ? null
                : () => widget.onAct(
                    () => c.setTurnBookmarked(turn.runId, !turn.bookmarked),
                  ),
          ),
        if (text != null)
          ExportMenu(
            builder: (context, menu, _) => IconButton(
              tooltip: 'Export answer',
              icon: const Icon(Icons.file_download_outlined, size: 18),
              color: tokens.textMuted,
              visualDensity: VisualDensity.compact,
              onPressed: menu.isOpen ? menu.close : menu.open,
            ),
            items: [
              ExportMenuItem(
                icon: Icons.description_outlined,
                label: 'Markdown',
                onPressed: () => export(ExportFormat.markdown),
              ),
              ExportMenuItem(
                icon: Icons.picture_as_pdf_outlined,
                label: 'PDF',
                onPressed: () => export(ExportFormat.pdf),
              ),
              ExportMenuItem(
                icon: Icons.description_outlined,
                label: 'Word',
                onPressed: () => export(ExportFormat.docx),
              ),
            ],
          ),
        if (sourceCount > 0)
          TextButton.icon(
            onPressed: () => widget.onAct(
              () => _openSourcesAction(
                turn: turn,
                evidence: evidence,
                notes: notes,
                desk: desk,
              ),
            ),
            icon: Icon(
              Icons.source_outlined,
              size: 15,
              color: tokens.citationText,
            ),
            label: Text('Sources ($sourceCount)'),
            style: TextButton.styleFrom(
              foregroundColor: tokens.citationText,
              backgroundColor: tokens.citationBg.withValues(alpha: 0.65),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              minimumSize: const Size(0, 32),
            ),
          ),
        if (answer?['status'] == 'partial')
          _PartialAnswerChip(hasSources: sourceCount > 0),
        if (preferences.isNotEmpty)
          TextButton.icon(
            onPressed: () => widget.onAct(
              () => showPersonalReplyEvidence(
                context,
                c.personalMemory,
                preferences,
              ),
            ),
            icon: const Icon(Icons.person_outline_rounded, size: 15),
            label: const Text('Preference evidence'),
            style: TextButton.styleFrom(
              foregroundColor: tokens.textSecondary,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              minimumSize: const Size(0, 32),
            ),
          ),
        if (answer != null && answer['localNoteAction'] != true)
          _ReplyModelButton(answer: answer),
        if (_freshAnswerIds.contains(turn.runId))
          DuoReaction(
            key: ValueKey('duo-found/${turn.runId}'),
            semanticLabel: 'Answer found',
            onFinished: () => _freshAnswerIds.remove(turn.runId),
          ),
      ],
    );
  }
}

class _PartialAnswerChip extends StatelessWidget {
  const _PartialAnswerChip({required this.hasSources});

  final bool hasSources;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final explanation = hasSources
        ? 'Duo could not confirm every part of this question. '
              'Open the sources before relying on it.'
        : 'Duo could not confirm every part of this question, and this answer '
              'has no sources. Ask again or check the meeting yourself.';
    return Semantics(
      label: explanation,
      container: true,
      excludeSemantics: true,
      child: Tooltip(
        message: explanation,
        child: Chip(
          avatar: Icon(
            Icons.info_outline_rounded,
            size: 14,
            color: tokens.warning,
          ),
          label: const Text('Partial answer'),
          labelStyle: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: tokens.warning),
          backgroundColor: tokens.warningSoft,
          side: BorderSide.none,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}

class _InspectorSession {
  const _InspectorSession({
    required this.turn,
    required this.entry,
    required this.sources,
    required this.noteCitations,
    required this.activeIndex,
  });

  final SavedTurn turn;
  final VerifiedEvidenceEntry entry;
  final List<SourceRef> sources;
  final List<NoteCitation> noteCitations;
  final int? activeIndex;
}

class _LatestPillButton extends StatelessWidget {
  const _LatestPillButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: tokens.accent,
        backgroundColor: tokens.accentSoft,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        minimumSize: const Size(0, 32),
      ),
      icon: const Icon(Icons.arrow_downward_rounded, size: 15),
      label: const Text('Latest'),
    );
  }
}

class _TurnTerminalNotice extends StatelessWidget {
  const _TurnTerminalNotice({required this.turn});

  final SavedTurn turn;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final isFailed = turn.status == RunStatus.failed;
    final message = switch (turn.status) {
      RunStatus.failed => turn.failureDescription,
      RunStatus.cancelled when turn.reason == 'evidence_withdrawn' =>
        turn.failureDescription,
      RunStatus.cancelled => 'Answer cancelled.',
      _ => 'The answer was interrupted.',
    };

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: tokens.spaceMd,
        vertical: tokens.spaceSm + 2,
      ),
      decoration: BoxDecoration(
        color: isFailed ? tokens.dangerSoft : tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(
          color: isFailed
              ? tokens.danger.withValues(alpha: 0.3)
              : tokens.borderSubtle,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isFailed)
            const DuoMark(
              key: ValueKey('duo-error'),
              size: 36,
              pose: DuoPose.error,
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                Icons.stop_circle_outlined,
                size: 16,
                color: tokens.textSecondary,
              ),
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isFailed ? tokens.danger : tokens.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyChatWelcome extends StatelessWidget {
  const _EmptyChatWelcome({
    required this.meetings,
    required this.selectedMeeting,
    required this.desk,
    required this.busy,
    required this.onSelectPrompt,
    required this.connected,
    required this.onOpenConnections,
    this.onConnectModel,
    this.onRecord,
    this.onOpenMeetings,
    this.onImportTranscript,
  });

  final bool connected;
  final VoidCallback onOpenConnections;
  final VoidCallback? onConnectModel;
  final VoidCallback? onRecord;
  final List<Meeting> meetings;
  final Meeting? selectedMeeting;
  final bool desk;
  final bool busy;
  final ValueChanged<String> onSelectPrompt;
  final VoidCallback? onOpenMeetings;
  final VoidCallback? onImportTranscript;

  static const _starterPrompts = [
    (
      icon: Icons.fact_check_outlined,
      label: 'Summarize decisions',
      prompt: 'What key decisions were made in my recent meetings?',
    ),
    (
      icon: Icons.task_alt_rounded,
      label: 'Action items & owners',
      prompt: 'List the open action items and who owns each follow-up.',
    ),
    (
      icon: Icons.event_outlined,
      label: 'Dates & deadlines',
      prompt: 'What dates, milestones, or deadlines were mentioned?',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final firstRun = meetings.isEmpty;

    return Align(
      alignment: const Alignment(0, -0.25),
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceLg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              DuoMark(
                key: const ValueKey('duo-welcome'),
                size: firstRun ? 112 : 96,
                pose: DuoPose.waving,
              ),
              SizedBox(height: tokens.spaceMd),
              Text(
                firstRun ? "Hi, I'm Duo" : 'Ask your meetings',
                style: theme.textTheme.headlineMedium?.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
              SizedBox(height: tokens.spaceXs + 2),
              Text(
                firstRun
                    ? 'I listen to your meetings in Arabic and English, then answer with the exact words: who said it and when.'
                    : "Ask me for a decision, a follow-up or what someone said. I'll show you where it was said.",
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
              SizedBox(height: tokens.spaceLg),
              if (firstRun) ...[
                _FirstRunStep(
                  number: 1,
                  title: 'Connect an AI model',
                  subtitle: 'Paste a key once. It stays on this computer.',
                  done: connected,
                  actionLabel: connected ? 'Change' : 'Connect',
                  onAction: connected
                      ? onOpenConnections
                      : onConnectModel ?? onOpenConnections,
                  primary: !connected,
                ),
                const SizedBox(height: 8),
                _FirstRunStep(
                  number: 2,
                  title: 'Record a meeting',
                  subtitle: onRecord == null
                      ? 'Use Record at the top of the sidebar.'
                      : 'Duo transcribes as people speak.',
                  actionLabel: onRecord == null ? null : 'Record',
                  onAction: busy ? null : onRecord,
                  primary: connected,
                ),
                const SizedBox(height: 8),
                _FirstRunStep(
                  number: 3,
                  title: 'Or import a transcript',
                  subtitle: 'Paste meeting text or open a file.',
                  actionLabel: onImportTranscript == null ? null : 'Import',
                  onAction: busy ? null : onImportTranscript,
                ),
                SizedBox(height: tokens.spaceMd),
                Row(
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 14,
                      color: tokens.success,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Meetings are stored on this computer. Text goes to your AI provider only when Duo needs it to answer.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final starter in _starterPrompts)
                      Material(
                        color: tokens.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(tokens.radiusMd),
                          side: BorderSide(color: tokens.borderSubtle),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => onSelectPrompt(starter.prompt),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  starter.icon,
                                  size: 16,
                                  color: tokens.accent,
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  starter.label,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (!desk && onOpenMeetings != null) ...[
                  SizedBox(height: tokens.spaceLg),
                  MeetingShortcut(
                    title: meetingDisplayTitle(
                      context,
                      selectedMeeting ?? meetings.first,
                    ),
                    open: onOpenMeetings,
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FirstRunStep extends StatelessWidget {
  const _FirstRunStep({
    required this.number,
    required this.title,
    required this.subtitle,
    this.done = false,
    this.actionLabel,
    this.onAction,
    this.primary = false,
  });

  final int number;
  final String title;
  final String subtitle;
  final bool done;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done ? tokens.successSoft : tokens.accentSoft,
            ),
            child: done
                ? Icon(Icons.check_rounded, size: 16, color: tokens.success)
                : Text(
                    '$number',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tokens.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (actionLabel case final label?) ...[
            const SizedBox(width: 8),
            primary
                ? FilledButton(onPressed: onAction, child: Text(label))
                : OutlinedButton(onPressed: onAction, child: Text(label)),
          ],
        ],
      ),
    );
  }
}

class _LiveTurnStatus extends StatefulWidget {
  const _LiveTurnStatus({this.cancelling = false});

  final bool cancelling;

  @override
  State<_LiveTurnStatus> createState() => _LiveTurnStatusState();
}

class _LiveTurnStatusState extends State<_LiveTurnStatus> {
  Timer? _timer;
  int _step = 0;
  final Stopwatch _elapsed = Stopwatch()..start();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (animate && _timer == null) {
      _timer = Timer.periodic(const Duration(milliseconds: 480), (_) {
        if (mounted) setState(() => _step = (_step + 1) % 3);
      });
    } else if (!animate) {
      _timer?.cancel();
      _timer = null;
      _step = 0;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final seconds = _elapsed.elapsed.inSeconds;
    final label = widget.cancelling
        ? 'Cancelling'
        : _timer == null
        ? 'Preparing an answer'
        : seconds < 3
        ? 'Searching your meetings'
        : seconds < 12
        ? 'Checking the exact words'
        : 'Still working · ${seconds}s';
    final suffix = _timer == null ? '…' : '.' * (_step + 1);

    return Semantics(
      label: label,
      liveRegion: true,
      excludeSemantics: true,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 4, 14, 4),
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(tokens.radiusXl),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DuoMark(
                key: const ValueKey('duo-searching'),
                size: 32,
                pose: widget.cancelling ? DuoPose.idle : DuoPose.searching,
              ),
              const SizedBox(width: 8),
              Text(
                '$label$suffix',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReplyModelButton extends StatefulWidget {
  const _ReplyModelButton({required this.answer});

  final Map<String, dynamic> answer;

  @override
  State<_ReplyModelButton> createState() => _ReplyModelButtonState();
}

class _ReplyModelButtonState extends State<_ReplyModelButton> {
  final _tooltip = GlobalKey<TooltipState>();

  void _showDetails() => _tooltip.currentState?.ensureTooltipVisible();

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final answer = widget.answer;
    final id = answer['model'] as String;
    final agent = LiveProvider.values
        .where((p) => p.installed && p.name == answer['provider'])
        .firstOrNull;
    final model = agent == null
        ? id
        : id == 'default'
        ? providerName(agent)
        : '${providerName(agent)} · $id';

    String? count(String key, String label) {
      final value = answer[key];
      if (value is! int) return null;
      return '$value $label${value == 1 ? '' : 's'}';
    }

    return Tooltip(
      key: _tooltip,
      message: [
        "${answer['provider']} / $model",
        ?count('modelCalls', 'model call'),
        ?count('toolCalls', 'tool call'),
        ?count('encodingCalls', 'semantic search'),
        ?count('recoveredErrors', 'recovered mistake'),
      ].join('\n'),
      constraints: const BoxConstraints(maxWidth: 320),
      // The raw model id stays out of the footer: it shows on hover, and a
      // click or Enter pins the same details open.
      child: Semantics(
        button: true,
        label: 'Model details: $model',
        // The replacement node keeps the button's tap action, so a screen
        // reader can open the same details.
        onTap: _showDetails,
        excludeSemantics: true,
        child: IconButton(
          onPressed: _showDetails,
          icon: const Icon(Icons.info_outline_rounded, size: 18),
          color: tokens.textMuted,
          visualDensity: VisualDensity.compact,
        ),
      ),
    );
  }
}

/// Duo's note above an answer that found nothing in the meetings.
class DuoNotFoundNote extends StatelessWidget {
  const DuoNotFoundNote({super.key});

  static const String message = "I couldn't find that in your meetings.";

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Row(
      children: [
        const DuoMark(size: 44, pose: DuoPose.notFound),
        SizedBox(width: tokens.spaceSm),
        Flexible(
          child: Text(
            message,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: tokens.textSecondary),
          ),
        ),
      ],
    );
  }
}

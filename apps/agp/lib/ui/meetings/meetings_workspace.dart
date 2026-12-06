import 'dart:async';

import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import '../../desktop_capture.dart';
import '../../desktop_capture_host.dart';
import '../../desktop_controller.dart';
import '../../desktop_heads_up.dart';
import '../../desktop_media_import.dart';
import '../../desktop_heads_up_dialog.dart';
import '../../desktop_meeting_picker.dart';
import '../../desktop_meeting_records.dart';
import '../../desktop_notes.dart';
import '../../desktop_saved_recordings.dart';
import '../../desktop_speech_dialog.dart';
import '../../desktop_speech_run.dart';
import '../preferences/ui_preferences_store.dart';
import '../theme/agp_theme_tokens.dart';
import 'meeting_detail_workspace.dart';
import '../find/find_palette.dart';
import 'meeting_facts.dart';
import 'meeting_import_sheet.dart';
import 'meeting_overflow_menu.dart';
import '../duo/duo_loader.dart';
import '../duo/duo_mark.dart';

/// Unified Meetings library and workspace.
///
/// Combines a compact Meetings header, live cross-meeting transcript search,
/// quick filters, a dense date-grouped meeting list, and
/// [MeetingDetailWorkspace]. Below 760 px the list is full width and opening
/// a meeting shows its detail with a back button.
class MeetingsWorkspace extends StatefulWidget {
  const MeetingsWorkspace({
    super.key,
    required this.controller,
    this.capture,
    this.speech,
    this.recordings,
    this.headsUp,
    this.onCalendarDraft,
    this.onScopeInChat,
    this.onOpenConnections,
    this.onImportTranscript,
    this.onRecordMeeting,
    this.onMeetingDeleted,
    this.onAct,
    this.showImportButton = true,
    this.showList = true,
    this.highlightedSourceId,
    this.highlightedRevision,
    this.highlightNonce = 0,
    this.uiPreferences,
    this.announceCaptions = false,
    this.onAnnounceCaptionsChanged,
    this.liveTranscriptOpen = true,
    this.onLiveTranscriptOpenChanged,
  });

  final DesktopController controller;
  final DesktopCaptureHost? capture;
  final DesktopSpeechRun? speech;
  final DesktopSavedRecordings? recordings;
  final DesktopHeadsUp? headsUp;
  final CalendarDraftHandoff? onCalendarDraft;
  final ValueChanged<String>? onScopeInChat;
  final VoidCallback? onOpenConnections;
  final Future<void> Function()? onImportTranscript;

  /// Starts recording a meeting. The empty library offers it when set.
  final VoidCallback? onRecordMeeting;
  final ValueChanged<String>? onMeetingDeleted;
  final Future<void> Function(Future<void> Function() action)? onAct;

  /// Controls whether the header renders its own `'Import text'` button.
  /// Defaults to `true`; hosts that also render an always-visible `'Import text'`
  /// action in the shell chrome can pass `false` if needed to avoid duplicate
  /// buttons.
  final bool showImportButton;

  /// Whether this page shows its own meeting list, filters and search.
  ///
  /// The shell passes false while the expanded sidebar lists the meetings,
  /// so the open meeting fills the page. An empty library still shows the
  /// full page, with Record, Import and the example meeting.
  final bool showList;

  /// Optional externally requested transcript source highlight (e.g. when
  /// jumping from Chat's Evidence Inspector to a cited turn).
  final String? highlightedSourceId;
  final int? highlightedRevision;
  final int highlightNonce;

  /// Remembers the meeting page's Notes and Heads Up panel state.
  final UiPreferencesStore? uiPreferences;
  final bool announceCaptions;
  final ValueChanged<bool>? onAnnounceCaptionsChanged;
  final bool liveTranscriptOpen;
  final ValueChanged<bool>? onLiveTranscriptOpenChanged;

  @override
  State<MeetingsWorkspace> createState() => _MeetingsWorkspaceState();
}

class _MeetingsWorkspaceState extends State<MeetingsWorkspace> {
  static const double _splitBreakpoint = 760;
  static const double _compactHeaderBreakpoint = 700;
  static const double _listWidth = 300;

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  String _titleQuery = '';
  MeetingFilter _filter = MeetingFilter.all;

  /// On narrow screens, the meeting whose detail the user closed to see the
  /// list. Selecting any meeting opens its detail again.
  String? _narrowListFor;

  /// Facts for meetings opened in this session, keyed by meeting id.
  final Map<String, MeetingFacts> _facts = {};
  List<SourceSnapshot>? _factsSources;
  Timer? _searchDebounce;
  List<SourceSnapshot>? _searchHits;
  Map<String, SpeakerNames> _searchNames = const {};
  bool _searching = false;
  int _searchGeneration = 0;
  StreamSubscription<void>? _archiveChanges;

  String? _highlightedSourceId;
  int? _highlightedRevision;
  int _highlightNonce = 0;

  DesktopController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _highlightedSourceId = widget.highlightedSourceId;
    _highlightedRevision = widget.highlightedRevision;
    _highlightNonce = widget.highlightNonce;
    _watchArchive();
  }

  void _watchArchive() {
    _archiveChanges = c.memory.watchChanges().listen((_) {
      if (_searchHits != null || _searching) {
        _forgetSearchResults();
        _onSearchChanged(_searchController.text);
      }
    }, onError: (Object _) => _forgetSearchResults());
  }

  void _forgetSearchResults() {
    if (!mounted) return;
    _searchDebounce?.cancel();
    _searchGeneration++;
    setState(() {
      _searchHits = null;
      _searchNames = const {};
      _searching = false;
    });
  }

  @override
  void didUpdateWidget(covariant MeetingsWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      unawaited(_archiveChanges?.cancel());
      _forgetSearchResults();
      _watchArchive();
      _onSearchChanged(_searchController.text);
    }
    if (widget.highlightNonce != oldWidget.highlightNonce) {
      _highlightedSourceId = widget.highlightedSourceId;
      _highlightedRevision = widget.highlightedRevision;
      _highlightNonce++;
      _narrowListFor = null;
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    unawaited(_archiveChanges?.cancel());
    _searchController.dispose();
    _titleController.dispose();
    super.dispose();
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

  List<Meeting> _libraryMeetings(Map<String, NotesCapture> captures) {
    final meetings = <String, Meeting>{
      for (final meeting in c.meetings) meeting.id: meeting,
    };
    for (final capture in captures.values) {
      meetings.putIfAbsent(
        capture.id,
        () => recordingMeeting(capture.id, capture.startedAt),
      );
    }
    return meetings.values.toList();
  }

  String? _recordingState(
    Meeting meeting,
    Map<String, NotesCapture> captures,
  ) => meetingRecordingStatus(
    c,
    meeting,
    captures,
    capture: widget.capture,
    speech: widget.speech,
  );

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      _searchGeneration++;
      setState(() {
        _searchHits = null;
        _searching = false;
      });
      return;
    }
    _searchDebounce = Timer(
      const Duration(milliseconds: 200),
      () => unawaited(_runSearch()),
    );
  }

  Future<void> _runSearch() async {
    _searchDebounce?.cancel();
    final text = _searchController.text.trim();
    final generation = ++_searchGeneration;
    if (text.isEmpty) {
      if (mounted) {
        setState(() {
          _searchHits = null;
          _searching = false;
        });
      }
      return;
    }
    setState(() => _searching = true);
    await _act(() async {
      final (found, names) = (await c.memory.observeRun(() async {
        final hits = await c.memory.findSources(text, limit: 100);
        return (
          hits,
          await c.memory.speakerNamesFor(
            hits.map((hit) => hit.input.meetingId),
          ),
        );
      })).value;
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchHits = found;
        _searchNames = names;
        _searching = false;
      });
    });
    if (mounted && generation == _searchGeneration && _searching) {
      setState(() => _searching = false);
    }
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchGeneration++;
    _searchController.clear();
    setState(() {
      _searchHits = null;
      _searching = false;
    });
  }

  Future<void> _selectMeeting(Meeting meeting) => _act(() async {
    // Drop the previous meeting's highlight before the switch is announced,
    // so it never decides the new meeting's opening tab.
    await c.selectMeeting(
      meeting,
      onSelection: () {
        if (!mounted) return;
        setState(() {
          _narrowListFor = null;
          _highlightedSourceId = null;
          _highlightedRevision = null;
        });
      },
    );
  });

  Future<void> _jumpToSearchHit(SourceSnapshot hit) => _act(() async {
    final source = hit.input;
    final targetMeeting = _libraryMeetings({
      for (final capture in c.notes.captures) capture.id: capture,
    }).where((m) => m.id == source.meetingId).firstOrNull;
    if (targetMeeting != null && c.selectedMeeting?.id != targetMeeting.id) {
      final selected = await c.selectMeeting(
        targetMeeting,
        onSelection: () {
          if (!mounted) return;
          setState(() {
            _highlightedSourceId = null;
            _highlightedRevision = null;
          });
        },
      );
      if (!selected || !mounted) return;
    }
    await c.inspectCitation(
      SourceRef(sourceId: source.sourceId, revision: source.revision),
    );
    if (!mounted) return;
    _clearSearch();
    setState(() {
      _narrowListFor = null;
      _highlightedSourceId = source.sourceId;
      _highlightedRevision = source.revision;
      _highlightNonce++;
    });
  });

  Future<void> _handleImport() async {
    if (widget.onImportTranscript case final custom?) {
      await custom();
      return;
    }
    final capture = widget.capture;
    final speech = widget.speech;
    final imported = await showMeetingImportDialog(
      context,
      c,
      onImported: switch (widget.headsUp) {
        final headsUp? => (id) => reviewImportedMeeting(
          headsUp,
          c.memory,
          id,
          recording: capture?.activeMeetingId != null,
        ),
        null => null,
      },
      headsUpRoute: switch (widget.headsUp) {
        final headsUp? => () => headsUpReviewRoute(headsUp),
        null => null,
      },
      media: capture == null || speech == null
          ? null
          : MeetingMediaImport(
              saveAudio: capture.importAudio,
              speech: speech,
              onSettings: widget.onOpenConnections,
            ),
    );
    if (imported == true && mounted) {
      _clearSearch();
    }
  }

  Future<void> _handleDeleteMeeting(Meeting meeting) async {
    final confirmed = await showDeleteMeetingDialog(
      context,
      meetingTitle: meetingDisplayTitle(context, meeting),
    );
    if (confirmed != true || !mounted) return;
    final capture = widget.capture;
    if (capture != null && !capture.canConfigure) return;
    final recordingId = recordingIdForMeeting(meeting);
    widget.speech?.stopMeeting(recordingId);
    await _act(() async {
      await c.deleteMeeting(
        meeting.id,
        cleanUp: () async {
          widget.headsUp?.deleteMeeting(meeting.id);
          if (widget.speech?.jobRecording == recordingId) {
            await widget.speech?.wait();
          }
          await capture?.deleteMeetingAudio(recordingId);
        },
      );
      if (!mounted) return;
      _clearSearch();
      setState(() {
        _highlightedSourceId = null;
        _highlightedRevision = null;
      });
      widget.onMeetingDeleted?.call(meeting.id);
    });
  }

  /// Keeps the open meeting's page, and any unsaved transcript or note edit
  /// in it, when the layout around it changes: toggling the sidebar moves
  /// it between the full page and the list-and-detail split.
  final GlobalKey _detailKey = GlobalKey(debugLabel: 'meeting-detail');

  /// True while an automatic open is scheduled or running, so each empty
  /// selection opens the newest meeting once. It clears when that open ends,
  /// so a later empty selection (say, after deleting another meeting) opens
  /// the newest meeting again.
  bool _autoOpenPending = false;

  /// With the list in the sidebar there is no "choose a meeting" page: the
  /// newest meeting opens instead.
  void _openNewest(List<Meeting> meetings) {
    if (_autoOpenPending) return;
    final newest = meetings.reduce(
      (a, b) => b.startedAt.isAfter(a.startedAt) ? b : a,
    );
    _autoOpenPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted && c.selectedMeeting == null) await _selectMeeting(newest);
      } finally {
        _autoOpenPending = false;
      }
    });
  }

  bool _needsAttention(MeetingRowStatus? status) =>
      status == MeetingRowStatus.needsRetry;

  bool _matchesFilter(
    Meeting meeting,
    MeetingRowStatus? status,
    DateTime weekStart,
  ) => switch (_filter) {
    MeetingFilter.all => true,
    MeetingFilter.thisWeek => !meeting.startedAt.toLocal().isBefore(weekStart),
    MeetingFilter.recorded => status != MeetingRowStatus.imported,
    MeetingFilter.imported => status == MeetingRowStatus.imported,
    MeetingFilter.needsAttention => _needsAttention(status),
  };

  void _clearFilters() {
    _titleController.clear();
    setState(() {
      _filter = MeetingFilter.all;
      _titleQuery = '';
    });
  }

  /// Remembers facts for meetings whose transcript was opened in this
  /// session, so their rows can show duration, speakers and languages.
  void _rememberFacts() {
    final id = c.sourcesMeetingId;
    if (id == null || identical(_factsSources, c.sources)) return;
    _factsSources = c.sources;
    _facts[id] = MeetingFacts.from(c.sources);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        c,
        widget.speech,
        widget.headsUp,
        widget.capture?.controls,
      ]),
      builder: (context, _) {
        final tokens = AgpThemeTokens.of(context);
        final captures = {
          for (final capture in c.notes.captures) capture.id: capture,
        };
        final meetings = _libraryMeetings(captures);
        final selected = c.selectedMeeting;
        _rememberFacts();

        if (!widget.showList && meetings.isNotEmpty) {
          if (selected == null) _openNewest(meetings);
          return Material(
            color: tokens.canvas,
            child: LayoutBuilder(
              builder: (context, constraints) => _buildDetail(
                context,
                selected,
                captures,
                pageWidth: constraints.maxWidth,
              ),
            ),
          );
        }

        return Material(
          color: tokens.canvas,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < _splitBreakpoint;
              final showDetailOnly =
                  narrow && selected != null && _narrowListFor != selected.id;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildWorkspaceHeader(context, meetings),
                  if (_searchHits != null || _searching)
                    _buildCrossMeetingResults(context, meetings),
                  if (meetings.isNotEmpty && !showDetailOnly)
                    _buildFilterChips(context),
                  Divider(height: 1, color: tokens.borderSubtle),
                  Expanded(
                    child: meetings.isEmpty
                        ? _buildEmptyLibrary(context)
                        : _buildBody(
                            context,
                            meetings: meetings,
                            captures: captures,
                            selected: selected,
                            narrow: narrow,
                            showDetailOnly: showDetailOnly,
                            pageWidth: constraints.maxWidth,
                          ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required List<Meeting> meetings,
    required Map<String, NotesCapture> captures,
    required Meeting? selected,
    required bool narrow,
    required bool showDetailOnly,
    required double pageWidth,
  }) {
    final tokens = AgpThemeTokens.of(context);
    Widget detail() =>
        _buildDetail(context, selected, captures, pageWidth: pageWidth);

    if (showDetailOnly) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.spaceXs,
              tokens.spaceXs,
              tokens.spaceSm,
              0,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: tokens.textSecondary,
                ),
                onPressed: () async {
                  if (await c.confirmTranscriptNavigation() && mounted) {
                    setState(() => _narrowListFor = selected!.id);
                  }
                },
                icon: const Icon(Icons.arrow_back, size: 16),
                label: const Text('All meetings'),
              ),
            ),
          ),
          Expanded(child: detail()),
        ],
      );
    }

    final list = _buildMeetingList(context, meetings, captures, selected);
    if (narrow) return list;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: _listWidth, child: list),
        VerticalDivider(width: 1, color: tokens.borderSubtle),
        Expanded(child: detail()),
      ],
    );
  }

  Widget _buildDetail(
    BuildContext context,
    Meeting? selected,
    Map<String, NotesCapture> captures, {
    required double pageWidth,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return selected == null
        ? Center(
            child: Padding(
              padding: EdgeInsets.all(tokens.spaceLg),
              child: Text(
                'Choose a meeting to read its summary, transcript and notes.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ),
          )
        : MeetingDetailWorkspace(
            key: _detailKey,
            controller: c,
            meeting: selected,
            capture: widget.capture,
            speech: widget.speech,
            recordings: widget.recordings,
            headsUp: widget.headsUp,
            onCalendarDraft: widget.onCalendarDraft,
            onScopeInChat: widget.onScopeInChat,
            onOpenConnections: widget.onOpenConnections,
            onDeleteMeeting: _handleDeleteMeeting,
            onAct: _act,
            recordingStatus: _recordingState(selected, captures),
            highlightedSourceId: _highlightedSourceId,
            highlightedRevision: _highlightedRevision,
            highlightNonce: _highlightNonce,
            uiPreferences: widget.uiPreferences,
            announceCaptions: widget.announceCaptions,
            onAnnounceCaptionsChanged: widget.onAnnounceCaptionsChanged,
            liveTranscriptOpen: widget.liveTranscriptOpen,
            onLiveTranscriptOpenChanged: widget.onLiveTranscriptOpenChanged,
            pageWidth: pageWidth,
          );
  }

  Widget _buildFilterChips(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(tokens.spaceMd, 6, tokens.spaceMd, 8),
        children: [
          for (final filter in MeetingFilter.values)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: Semantics(
                selected: _filter == filter,
                button: true,
                child: Material(
                  color: _filter == filter
                      ? tokens.surfaceSelected
                      : tokens.surface,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: _filter == filter
                          ? tokens.borderStrong
                          : tokens.borderSubtle,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => setState(() => _filter = filter),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      child: Center(
                        widthFactor: 1,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_filter == filter) ...[
                              Icon(
                                Icons.check,
                                size: 13,
                                color: tokens.textPrimary,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Text(
                              filter.label,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: _filter == filter
                                    ? tokens.textPrimary
                                    : tokens.textSecondary,
                                fontWeight: _filter == filter
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMeetingList(
    BuildContext context,
    List<Meeting> meetings,
    Map<String, NotesCapture> captures,
    Meeting? selected,
  ) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final now = DateTime.now();
    final weekStart = startOfWeek(now, localizations);
    final rows = <({Meeting meeting, MeetingRowStatus? status})>[];
    for (final meeting in meetings) {
      final status = MeetingRowStatus.fromRecordingStatus(
        _recordingState(meeting, captures),
      );
      if (!_matchesFilter(meeting, status, weekStart)) continue;
      if (_titleQuery.isNotEmpty &&
          !meetingDisplayTitle(
            context,
            meeting,
          ).toLowerCase().contains(_titleQuery)) {
        continue;
      }
      rows.add((meeting: meeting, status: status));
    }
    rows.sort((a, b) {
      final date = b.meeting.startedAt.compareTo(a.meeting.startedAt);
      return date == 0 ? a.meeting.id.compareTo(b.meeting.id) : date;
    });

    final items = <Widget>[];
    String? group;
    for (final row in rows) {
      final heading = meetingDateGroup(
        row.meeting.startedAt,
        now,
        localizations,
      );
      if (heading != group) {
        group = heading;
        items.add(
          Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.spaceSm + 2,
              items.isEmpty ? tokens.spaceXs : tokens.spaceSm + 2,
              tokens.spaceSm,
              tokens.spaceXs,
            ),
            child: Semantics(
              header: true,
              child: Text(
                heading.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.textMuted,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ),
        );
      }
      items.add(
        _MeetingRow(
          meeting: row.meeting,
          status: row.status,
          facts: _facts[row.meeting.id],
          today: heading == 'Today' || heading == 'Yesterday',
          active: row.meeting.id == selected?.id,
          onTap: () => _selectMeeting(row.meeting),
        ),
      );
    }

    return Material(
      color: tokens.sidebarSurface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.spaceSm,
              tokens.spaceSm,
              tokens.spaceSm,
              tokens.spaceXs,
            ),
            child: _CompactSearchField(
              controller: _titleController,
              hint: 'Search meeting titles',
              onChanged: (value) =>
                  setState(() => _titleQuery = value.trim().toLowerCase()),
              onClear: _titleQuery.isEmpty
                  ? null
                  : () {
                      _titleController.clear();
                      setState(() => _titleQuery = '');
                    },
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Padding(
                      padding: EdgeInsets.all(tokens.spaceMd),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _titleQuery.isNotEmpty
                                ? 'No matching meeting titles.'
                                : 'No meetings match this filter.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                          TextButton(
                            onPressed: _clearFilters,
                            child: const Text('Clear filters'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: EdgeInsets.fromLTRB(
                      tokens.spaceXs,
                      0,
                      tokens.spaceXs,
                      tokens.spaceMd,
                    ),
                    children: items,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkspaceHeader(BuildContext context, List<Meeting> meetings) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);

    final searchField = _CompactSearchField(
      controller: _searchController,
      hint: 'Find exact words across transcripts',
      onChanged: _onSearchChanged,
      onSubmitted: (_) => _runSearch(),
      onClear: _searchController.text.isNotEmpty || _searchHits != null
          ? _clearSearch
          : null,
      onGo: _runSearch,
    );

    final compactButton = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      foregroundColor: tokens.textSecondary,
      padding: const EdgeInsets.symmetric(horizontal: 8),
    );
    final menuActions = libraryMenuActions(context);
    final actions = <Widget>[
      if (widget.headsUp case final headsUp? when meetings.isEmpty)
        TextButton.icon(
          style: compactButton,
          onPressed: () => showHeadsUp(
            context,
            headsUp,
            onCalendarDraft: widget.onCalendarDraft,
            integrations: c.integrations,
          ),
          icon: const Icon(Icons.flag_outlined, size: 16),
          label: const Text('Heads Up'),
        ),
      // The empty library shows its own Import button.
      if (widget.showImportButton && meetings.isNotEmpty)
        TextButton.icon(
          style: compactButton,
          onPressed: c.busy ? null : _handleImport,
          icon: const Icon(Icons.upload_file_outlined, size: 16),
          label: const Text('Import a meeting'),
        ),
      if (menuActions.isNotEmpty)
        MeetingOverflowMenu(
          key: const ValueKey('library-overflow-menu'),
          tooltip: 'More meeting actions',
          actions: () => libraryMenuActions(context),
        ),
    ];

    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Meetings', style: theme.textTheme.titleLarge),
        SizedBox(width: tokens.spaceSm),
        Semantics(
          label: '${meetings.length} meetings',
          excludeSemantics: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surfaceSubtle,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
              child: Text(
                '${meetings.length}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < _compactHeaderBreakpoint;
        final padding = EdgeInsets.fromLTRB(
          tokens.spaceMd,
          tokens.spaceSm,
          tokens.spaceMd,
          compact ? tokens.spaceXs : tokens.spaceSm,
        );
        if (compact) {
          return Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    title,
                    SizedBox(width: tokens.spaceMd),
                    Expanded(child: searchField),
                  ],
                ),
                if (actions.isNotEmpty)
                  Wrap(
                    spacing: tokens.spaceXs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: actions,
                  ),
              ],
            ),
          );
        }
        return Padding(
          padding: padding,
          child: SizedBox(
            height: 36,
            child: Row(
              children: [
                title,
                const Spacer(),
                ...actions,
                SizedBox(width: tokens.spaceSm),
                Flexible(
                  flex: 3,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: searchField,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCrossMeetingResults(
    BuildContext context,
    List<Meeting> meetings,
  ) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final hits = _searchHits ?? const <SourceSnapshot>[];
    final byId = <String, Meeting>{for (final m in meetings) m.id: m};
    final query = _searchController.text.trim();

    return Padding(
      padding: EdgeInsets.fromLTRB(
        tokens.spaceLg,
        0,
        tokens.spaceLg,
        tokens.spaceMd,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 260),
        child: Material(
          color: tokens.surfaceElevated,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusLg),
            side: BorderSide(color: tokens.borderStrong),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  tokens.spaceMd,
                  tokens.spaceSm,
                  tokens.spaceSm,
                  tokens.spaceSm,
                ),
                child: Row(
                  children: [
                    Icon(Icons.search, size: 16, color: tokens.accent),
                    SizedBox(width: tokens.spaceSm),
                    Expanded(
                      child: Text(
                        _searching
                            ? 'Searching transcripts…'
                            : '${hits.length} transcript ${hits.length == 1 ? 'match' : 'matches'} across meetings (up to 100)',
                        style: theme.textTheme.labelLarge,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton(
                      onPressed: _clearSearch,
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: tokens.borderSubtle),
              if (_searching)
                Padding(
                  padding: EdgeInsets.all(tokens.spaceSm),
                  child: const DuoLoader.inline(
                    semanticLabel: 'Searching transcripts',
                  ),
                )
              else if (hits.isEmpty)
                Padding(
                  padding: EdgeInsets.all(tokens.spaceMd),
                  child: Row(
                    children: [
                      const DuoMark(size: 28, pose: DuoPose.notFound),
                      SizedBox(width: tokens.spaceSm),
                      Expanded(
                        child: Text(
                          'No transcript matches for “$query”.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: hits.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: tokens.borderSubtle),
                    itemBuilder: (context, index) {
                      final hit = hits[index];
                      final source = hit.input;
                      final meeting = byId[source.meetingId];
                      final meetingTitle = meeting == null
                          ? (source.meetingId ?? source.sourceId)
                          : meetingDisplayTitle(context, meeting);
                      final speech = speechSource(source);
                      final names =
                          _searchNames[source.meetingId] ??
                          const SpeakerNames.empty();
                      final snippet = _excerptSnippet(
                        names.transcript(source, source.content),
                        query,
                      );
                      final labels = names.forSource(source);
                      final label = source.speakerLabel;
                      final speaker = speech != null
                          ? '${labels.label(speech.speaker)} · ${speech.time}'
                          : label == null
                          ? null
                          : labels.label(label);

                      return ListTile(
                        dense: true,
                        onTap: () => _jumpToSearchHit(hit),
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                meetingTitle,
                                style: theme.textTheme.titleSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (speaker != null) ...[
                              SizedBox(width: tokens.spaceSm),
                              Text(
                                speaker,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: tokens.accent,
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          snippet,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                        trailing: Icon(
                          Icons.arrow_forward_ios,
                          size: 13,
                          color: tokens.textMuted,
                        ),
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

  String _excerptSnippet(String content, String query) =>
      findExcerpt(content, query);

  /// Library-wide actions kept out of the toolbar: Meeting records and
  /// Transcribe a saved recording.
  List<MeetingMenuAction> libraryMenuActions(BuildContext context) {
    final capture = widget.capture;
    if (capture == null) return const [];
    final speech = widget.speech;
    final recordings = widget.recordings;
    return [
      MeetingMenuAction(
        label: 'Manage recordings',
        icon: Icons.video_library_outlined,
        onSelected: () => openMeetingRecords(
          context,
          workspace: c.directory,
          inspectMedia: capture.inspectMedia,
        ),
      ),
      if (speech != null && recordings != null)
        MeetingMenuAction(
          label: 'Transcribe a saved recording',
          icon: Icons.subtitles_outlined,
          enabled: !c.busy && capture.canConfigure,
          onSelected: () => showSpeechBatch(
            context,
            speech,
            recordings,
            onSettings: widget.onOpenConnections,
          ),
        ),
    ];
  }

  Widget _buildEmptyLibrary(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final record = widget.onRecordMeeting;
    final importLabel = const Text('Import a meeting');
    const importIcon = Icon(Icons.upload_file_outlined, size: 17);
    return Center(
      child: SingleChildScrollView(
        padding: tokens.pagePadding,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const DuoMark(
                key: ValueKey('duo-meetings-empty'),
                size: 104,
                pose: DuoPose.waving,
              ),
              SizedBox(height: tokens.spaceMd),
              Text(
                'No meetings yet',
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              SizedBox(height: tokens.spaceXs),
              Text(
                'Record a meeting or import a transcript to start.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: tokens.spaceLg),
              Wrap(
                spacing: tokens.spaceSm,
                runSpacing: tokens.spaceSm,
                alignment: WrapAlignment.center,
                children: [
                  if (record != null) ...[
                    FilledButton.icon(
                      onPressed: record,
                      icon: const Icon(Icons.mic_none_rounded, size: 17),
                      label: const Text('Record'),
                    ),
                    OutlinedButton.icon(
                      onPressed: c.busy ? null : _handleImport,
                      icon: importIcon,
                      label: importLabel,
                    ),
                  ] else
                    FilledButton.icon(
                      onPressed: c.busy ? null : _handleImport,
                      icon: importIcon,
                      label: importLabel,
                    ),
                ],
              ),
              SizedBox(height: tokens.spaceXs),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: tokens.textSecondary,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: c.busy ? null : () => _act(c.seedSynthetic),
                child: const Text('Try an example meeting'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A 36 px search field with an optional clear and go button.
class _CompactSearchField extends StatelessWidget {
  const _CompactSearchField({
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.onGo,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final VoidCallback? onGo;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    const iconConstraints = BoxConstraints.tightFor(width: 30, height: 30);
    final radius = BorderRadius.circular(tokens.radiusMd);
    return SizedBox(
      height: 36,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        style: theme.textTheme.bodyMedium,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: tokens.surface,
          hintText: hint,
          hintStyle: theme.textTheme.bodySmall?.copyWith(
            color: tokens.textMuted,
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          border: OutlineInputBorder(
            borderRadius: radius,
            borderSide: BorderSide(color: tokens.borderSubtle),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: radius,
            borderSide: BorderSide(color: tokens.borderSubtle),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: radius,
            borderSide: BorderSide(color: tokens.accent, width: 1.5),
          ),
          prefixIcon: Icon(Icons.search, size: 17, color: tokens.textMuted),
          prefixIconConstraints: const BoxConstraints.tightFor(
            width: 34,
            height: 36,
          ),
          suffixIconConstraints: const BoxConstraints(maxHeight: 36),
          suffixIcon: onClear == null && onGo == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onClear != null)
                      IconButton(
                        tooltip: 'Clear search',
                        constraints: iconConstraints,
                        padding: EdgeInsets.zero,
                        iconSize: 16,
                        icon: const Icon(Icons.clear),
                        onPressed: onClear,
                      ),
                    if (onGo != null)
                      IconButton(
                        tooltip: 'Search transcripts',
                        constraints: iconConstraints,
                        padding: EdgeInsets.zero,
                        iconSize: 16,
                        icon: const Icon(Icons.arrow_forward),
                        onPressed: onGo,
                      ),
                    const SizedBox(width: 3),
                  ],
                ),
        ),
      ),
    );
  }
}

/// A dense library row: title, then date, facts, language badges and status.
class _MeetingRow extends StatelessWidget {
  const _MeetingRow({
    required this.meeting,
    required this.status,
    required this.facts,
    required this.today,
    required this.active,
    required this.onTap,
  });

  final Meeting meeting;
  final MeetingRowStatus? status;
  final MeetingFacts? facts;

  /// Today and Yesterday rows show the time instead of the date.
  final bool today;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final started = meeting.startedAt.toLocal();
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(started),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final meta = [
      today ? time : '${localizations.formatShortMonthDay(started)} · $time',
      ?facts?.durationLabel,
      if ((facts?.speakers ?? 0) > 0) ?facts?.peopleLabel,
    ].join(' · ');
    final muted = theme.textTheme.labelSmall?.copyWith(color: tokens.textMuted);
    final title = meetingDisplayTitle(context, meeting);

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: active,
        button: true,
        child: Material(
          color: active ? tokens.surfaceSelected : Colors.transparent,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            onTap: onTap,
            hoverColor: tokens.surfaceHover,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: 3,
                      margin: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: active ? tokens.accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(9, 8, 10, 8),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    meta,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: muted,
                                  ),
                                ),
                                for (final code
                                    in facts?.languages ?? const <String>[])
                                  Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                      start: 4,
                                    ),
                                    child: _TinyBadge(
                                      label: languageBadge(code),
                                      foreground: tokens.textSecondary,
                                      background: tokens.surfaceSubtle,
                                      semanticsLabel: languageName(code),
                                    ),
                                  ),
                                if (status case final status?)
                                  Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                      start: 4,
                                    ),
                                    child: _TinyBadge(
                                      label: status.label,
                                      foreground: status.colors(tokens).$1,
                                      background: status.colors(tokens).$2,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TinyBadge extends StatelessWidget {
  const _TinyBadge({
    required this.label,
    required this.foreground,
    required this.background,
    this.semanticsLabel,
  });

  final String label;
  final Color foreground;
  final Color background;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        child: Text(
          label,
          semanticsLabel: semanticsLabel,
          maxLines: 1,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: foreground,
            fontSize: 10,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
      ),
    );
  }
}

/// Recording status text for [meeting], as the Meetings list shows it.
///
/// Null means an imported meeting with no recording.
String? meetingRecordingStatus(
  DesktopController c,
  Meeting meeting,
  Map<String, NotesCapture> captures, {
  DesktopCaptureHost? capture,
  DesktopSpeechRun? speech,
}) {
  final id = recordingIdForMeeting(meeting);
  final saved = captures[id];
  if (saved == null && meeting.recordingId == null) return null;
  final host = capture;
  if (host != null && host.activeMeetingId == id) {
    final state = host.controls.state;
    if (state != DesktopCaptureState.idle) return state.label;
  }
  if (saved?.open == true) return DesktopCaptureState.recording.label;
  if (speech?.jobRecording == id) return 'Transcribing';
  return switch (c.notes.transcriptionState(id)) {
    RecordingTranscription.complete => 'Transcript ready',
    RecordingTranscription.completeWithGaps => 'Transcript ready with gaps',
    RecordingTranscription.damaged => 'Missing or damaged audio · Retry',
    RecordingTranscription.incomplete => 'Incomplete',
    RecordingTranscription.incompleteDamaged => 'Incomplete — audio damaged',
    RecordingTranscription.running ||
    RecordingTranscription.retry => 'Transcription needs retry',
    null => 'Recording saved',
  };
}

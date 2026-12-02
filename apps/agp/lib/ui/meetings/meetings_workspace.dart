import 'dart:async';

import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import '../../desktop_capture_host.dart';
import '../../desktop_controller.dart';
import '../../desktop_heads_up.dart';
import '../../desktop_heads_up_dialog.dart';
import '../../desktop_meeting_picker.dart';
import '../../desktop_meeting_records.dart';
import '../../desktop_notes.dart';
import '../../desktop_saved_recordings.dart';
import '../../desktop_speech_dialog.dart';
import '../../desktop_speech_run.dart';
import '../theme/agp_theme_tokens.dart';
import 'meeting_detail_workspace.dart';
import 'meeting_import_sheet.dart';

/// Unified Meetings library and workspace.
///
/// Combines the Meetings header, live cross-meeting transcript search,
/// responsive master-detail meeting picker (`< 850px` dialog picker vs
/// `>= 850px` inline master list), and [MeetingDetailWorkspace].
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
    this.onMeetingDeleted,
    this.onAct,
    this.showImportButton = true,
    this.highlightedSourceId,
    this.highlightedRevision,
    this.highlightNonce = 0,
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
  final ValueChanged<String>? onMeetingDeleted;
  final Future<void> Function(Future<void> Function() action)? onAct;

  /// Controls whether the header renders its own `'Import text'` button.
  /// Defaults to `true`; hosts that also render an always-visible `'Import text'`
  /// action in the shell chrome can pass `false` if needed to avoid duplicate
  /// buttons.
  final bool showImportButton;

  /// Optional externally requested transcript source highlight (e.g. when
  /// jumping from Chat's Evidence Inspector to a cited turn).
  final String? highlightedSourceId;
  final int? highlightedRevision;
  final int highlightNonce;

  @override
  State<MeetingsWorkspace> createState() => _MeetingsWorkspaceState();
}

class _MeetingsWorkspaceState extends State<MeetingsWorkspace> {
  static const double _splitBreakpoint = 850;
  static const double _compactHeaderBreakpoint = 640;

  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  List<SourceSnapshot>? _searchHits;
  bool _searching = false;
  int _searchGeneration = 0;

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
  }

  @override
  void didUpdateWidget(covariant MeetingsWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlightNonce != oldWidget.highlightNonce) {
      _highlightedSourceId = widget.highlightedSourceId;
      _highlightedRevision = widget.highlightedRevision;
      _highlightNonce++;
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  List<Meeting> get _libraryMeetings {
    final meetings = <String, Meeting>{
      for (final meeting in c.meetings) meeting.id: meeting,
    };
    for (final capture in c.notes.captures) {
      meetings.putIfAbsent(
        capture.id,
        () => recordingMeeting(capture.id, capture.startedAt),
      );
    }
    return meetings.values.toList();
  }

  String? _recordingState(String id) {
    final capture = c.notes.captures.where((item) => item.id == id).firstOrNull;
    if (capture == null) return null;
    if (capture.open) return 'Recording';
    if (widget.speech?.jobRecording == id) return 'Transcribing';
    return switch (c.notes.transcriptionState(id)) {
      RecordingTranscription.complete => 'Transcript ready',
      RecordingTranscription.running ||
      RecordingTranscription.retry => 'Transcription needs retry',
      null => 'Recording saved',
    };
  }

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
      final found = await c.memory.findSources(text, limit: 100);
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchHits = found;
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
    await c.selectMeeting(meeting);
    if (!mounted) return;
    setState(() {
      _highlightedSourceId = null;
      _highlightedRevision = null;
    });
  });

  Future<void> _jumpToSearchHit(SourceSnapshot hit) => _act(() async {
    final source = hit.input;
    final targetMeeting = _libraryMeetings
        .where((m) => m.id == source.meetingId)
        .firstOrNull;
    if (targetMeeting != null && c.selectedMeeting?.id != targetMeeting.id) {
      await c.selectMeeting(targetMeeting);
    }
    await c.inspectCitation(
      SourceRef(sourceId: source.sourceId, revision: source.revision),
    );
    if (!mounted) return;
    _clearSearch();
    setState(() {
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
    final imported = await showMeetingImportDialog(context, c);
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
    widget.speech?.stopMeeting(meeting.id);
    await _act(() async {
      await c.deleteMeeting(
        meeting.id,
        cleanUp: () async {
          widget.headsUp?.deleteMeeting(meeting.id);
          if (widget.speech?.jobRecording == meeting.id) {
            await widget.speech?.wait();
          }
          await capture?.deleteMeetingAudio(meeting.id);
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([c, widget.speech, widget.headsUp]),
      builder: (context, _) {
        final tokens = AgpThemeTokens.of(context);
        final meetings = _libraryMeetings;
        final selected = c.selectedMeeting;
        final isWindowsWithoutCapture =
            widget.capture == null &&
            Theme.of(context).platform == TargetPlatform.windows;

        return Material(
          color: tokens.canvas,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildWorkspaceHeader(context, meetings),
              if (isWindowsWithoutCapture) _buildWindowsNotice(context),
              if (_searchHits != null || _searching)
                _buildCrossMeetingResults(context, meetings),
              Divider(height: 1, color: tokens.borderSubtle),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (meetings.isEmpty) {
                      return _buildEmptyLibrary(context);
                    }
                    final split = constraints.maxWidth >= _splitBreakpoint;
                    final picker = _ThemedMeetingPicker(
                      meetings: meetings,
                      selected: selected,
                      status: _recordingState,
                      onSelected: _selectMeeting,
                      inline: split,
                    );
                    final detail = selected == null
                        ? Center(
                            child: Text(
                              'Select a meeting to inspect its transcript, summary, and notes.',
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(color: tokens.textSecondary),
                            ),
                          )
                        : MeetingDetailWorkspace(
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
                            recordingStatus: _recordingState(selected.id),
                            highlightedSourceId: _highlightedSourceId,
                            highlightedRevision: _highlightedRevision,
                            highlightNonce: _highlightNonce,
                          );

                    if (split) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: 268, child: picker),
                          VerticalDivider(
                            width: 1,
                            color: tokens.borderSubtle,
                          ),
                          Expanded(child: detail),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            tokens.spaceMd,
                            tokens.spaceSm,
                            tokens.spaceMd,
                            tokens.spaceSm,
                          ),
                          child: picker,
                        ),
                        Expanded(child: detail),
                      ],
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

  Widget _buildWorkspaceHeader(BuildContext context, List<Meeting> meetings) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);

    final searchField = TextField(
      controller: _searchController,
      onChanged: _onSearchChanged,
      onSubmitted: (_) => _runSearch(),
      decoration: InputDecoration(
        hintText: 'Search across all meeting transcripts…',
        labelText: 'Find exact words across transcripts',
        prefixIcon: const Icon(Icons.search, size: 18),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_searchController.text.isNotEmpty || _searchHits != null)
              IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.clear, size: 18),
                onPressed: _clearSearch,
              ),
            IconButton(
              tooltip: 'Search transcripts',
              icon: const Icon(Icons.arrow_forward, size: 18),
              onPressed: _runSearch,
            ),
          ],
        ),
      ),
    );

    final importButton = widget.showImportButton
        ? FilledButton.tonalIcon(
            onPressed: c.busy ? null : _handleImport,
            icon: const Icon(Icons.upload_file_outlined, size: 17),
            label: const Text('Import text'),
          )
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < _compactHeaderBreakpoint;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            tokens.spaceLg,
            tokens.spaceMd,
            tokens.spaceLg,
            tokens.spaceMd,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (compact) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Meetings library',
                        style: theme.textTheme.headlineSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (importButton != null) ...[
                      SizedBox(width: tokens.spaceSm),
                      importButton,
                    ],
                  ],
                ),
                SizedBox(height: tokens.spaceSm),
                searchField,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      'Meetings library',
                      style: theme.textTheme.headlineSmall,
                    ),
                    SizedBox(width: tokens.spaceSm),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.surfaceSubtle,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          '${meetings.length}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: tokens.spaceLg),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 380),
                          child: searchField,
                        ),
                      ),
                    ),
                    if (importButton != null) ...[
                      SizedBox(width: tokens.spaceSm),
                      importButton,
                    ],
                  ],
                ),
              if (widget.capture != null ||
                  (widget.headsUp != null && meetings.isEmpty)) ...[
                SizedBox(height: tokens.spaceSm),
                Wrap(
                  spacing: tokens.spaceSm,
                  runSpacing: tokens.spaceXs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.capture case final capture?) ...[
                      DesktopMeetingRecordsButton(
                        workspace: c.directory,
                        inspectMedia: capture.inspectMedia,
                      ),
                      if (widget.recordings != null && widget.speech != null)
                        ListenableBuilder(
                          listenable: Listenable.merge([
                            capture,
                            capture.controls,
                          ]),
                          builder: (context, _) => TextButton.icon(
                            onPressed: c.busy || !capture.canConfigure
                                ? null
                                : () => showSpeechBatch(
                                    context,
                                    widget.speech!,
                                    widget.recordings!,
                                    onSettings: widget.onOpenConnections,
                                  ),
                            icon: const Icon(
                              Icons.subtitles_outlined,
                              size: 17,
                            ),
                            label: const Text('Transcribe'),
                          ),
                        ),
                    ],
                    if (widget.headsUp case final headsUp?
                        when meetings.isEmpty)
                      TextButton.icon(
                        onPressed: () => showHeadsUp(
                          context,
                          headsUp,
                          onCalendarDraft: widget.onCalendarDraft,
                          integrations: c.integrations,
                        ),
                        icon: const Icon(Icons.flag_outlined, size: 17),
                        label: const Text('Meeting heads-up'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildWindowsNotice(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        tokens.spaceLg,
        0,
        tokens.spaceLg,
        tokens.spaceMd,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.infoSoft,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          border: Border.all(color: tokens.info.withValues(alpha: 0.25)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spaceMd,
            vertical: tokens.spaceSm,
          ),
          child: Row(
            children: [
              Icon(Icons.info_outline, size: 17, color: tokens.info),
              SizedBox(width: tokens.spaceSm),
              Expanded(
                child: Text(
                  'Recording is not available on Windows yet. Use Import text to add a transcript.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: tokens.textPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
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
            const LinearProgressIndicator()
          else if (hits.isEmpty)
            Padding(
              padding: EdgeInsets.all(tokens.spaceMd),
              child: Text(
                'No transcript matches for “$query”.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textMuted,
                ),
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
                  final snippet = _excerptSnippet(source.content, query);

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
                        if (speech != null) ...[
                          SizedBox(width: tokens.spaceSm),
                          Text(
                            '${speech.speaker} · ${speech.time}',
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

  String _excerptSnippet(String content, String query) {
    final cleaned = content.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (query.isEmpty) return cleaned;
    final idx = cleaned.toLowerCase().indexOf(query.toLowerCase());
    if (idx < 0 || cleaned.length <= 160) return cleaned;
    final start = (idx - 48).clamp(0, cleaned.length);
    final end = (idx + query.length + 96).clamp(0, cleaned.length);
    final prefix = start > 0 ? '…' : '';
    final suffix = end < cleaned.length ? '…' : '';
    return '$prefix${cleaned.substring(start, end)}$suffix';
  }

  Widget _buildEmptyLibrary(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: tokens.pagePadding,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.radiusXl),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Padding(
              padding: EdgeInsets.all(tokens.spaceXl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Icon(
                        Icons.library_books_outlined,
                        size: 28,
                        color: tokens.accent,
                      ),
                    ),
                  ),
                  SizedBox(height: tokens.spaceMd),
                  Text(
                    'Your meetings library is empty',
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  SizedBox(height: tokens.spaceSm),
                  Text(
                    'Import a transcript or add an example to explore the library.',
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
                      FilledButton.icon(
                        onPressed: c.busy ? null : _handleImport,
                        icon: const Icon(Icons.upload_file_outlined, size: 17),
                        label: const Text('Import transcript'),
                      ),
                      OutlinedButton(
                        onPressed: c.busy ? null : () => _act(c.seedSynthetic),
                        child: const Text('Add synthetic example'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Themed master-detail meeting picker preserving #5 contract:
/// - `TextField('Search meeting titles')`
/// - `'No matching meeting titles.'`
/// - Narrow (`!inline`): `ListTile` trigger opening an `AlertDialog` with `ListTile`s
/// - Wide (`inline`): inline master list with no `AlertDialog`
class _ThemedMeetingPicker extends StatelessWidget {
  const _ThemedMeetingPicker({
    required this.meetings,
    required this.selected,
    required this.onSelected,
    required this.inline,
    this.status,
  });

  final List<Meeting> meetings;
  final Meeting? selected;
  final ValueChanged<Meeting> onSelected;
  final bool inline;
  final String? Function(String)? status;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final count =
        '${meetings.length} ${meetings.length == 1 ? 'meeting' : 'meetings'} in library';

    if (inline) {
      return Material(
        color: tokens.sidebarSurface,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            tokens.spaceMd,
            tokens.spaceMd,
            tokens.spaceMd,
            0,
          ),
          child: _ThemedMeetingList(
            meetings: meetings,
            selected: selected,
            onSelected: onSelected,
            status: status,
            count: count,
          ),
        ),
      );
    }

    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: ListTile(
        dense: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
        ),
        leading: Icon(
          Icons.calendar_today_outlined,
          size: 18,
          color: tokens.accent,
        ),
        title: Text(
          selected == null
              ? 'Choose a meeting'
              : meetingDisplayTitle(context, selected!),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(count),
        trailing: const Icon(Icons.expand_more, size: 20),
        onTap: () async {
          final meeting = await showDialog<Meeting>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Choose a meeting'),
              content: SizedBox(
                width: 440,
                height: 360,
                child: _ThemedMeetingList(
                  meetings: meetings,
                  selected: selected,
                  status: status,
                  onSelected: (meeting) => Navigator.pop(context, meeting),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ],
            ),
          );
          if (context.mounted && meeting != null) onSelected(meeting);
        },
      ),
    );
  }
}

class _ThemedMeetingList extends StatefulWidget {
  const _ThemedMeetingList({
    required this.meetings,
    required this.selected,
    required this.onSelected,
    this.count,
    this.status,
  });

  final List<Meeting> meetings;
  final Meeting? selected;
  final ValueChanged<Meeting> onSelected;
  final String? count;
  final String? Function(String)? status;

  @override
  State<_ThemedMeetingList> createState() => _ThemedMeetingListState();
}

class _ThemedMeetingListState extends State<_ThemedMeetingList> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final rows =
        widget.meetings
            .where(
              (m) => meetingDisplayTitle(
                context,
                m,
              ).toLowerCase().contains(_query),
            )
            .toList()
          ..sort((a, b) {
            final date = b.startedAt.compareTo(a.startedAt);
            return date == 0 ? a.id.compareTo(b.id) : date;
          });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          autofocus: widget.count == null,
          decoration: const InputDecoration(
            labelText: 'Search meeting titles',
            prefixIcon: Icon(Icons.search, size: 18),
          ),
          onChanged: (value) =>
              setState(() => _query = value.trim().toLowerCase()),
        ),
        if (widget.count case final count?)
          Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.spaceXs,
              tokens.spaceSm,
              0,
              tokens.spaceXs,
            ),
            child: Text(
              count,
              style: theme.textTheme.labelSmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
          )
        else
          SizedBox(height: tokens.spaceSm),
        Expanded(
          child: rows.isEmpty
              ? Center(
                  child: Text(
                    'No matching meeting titles.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final meeting = rows[index];
                    final active = meeting.id == widget.selected?.id;
                    final subtitle =
                        widget.status?.call(meeting.id) ??
                        MaterialLocalizations.of(
                          context,
                        ).formatMediumDate(meeting.startedAt.toLocal());
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: ListTile(
                        dense: true,
                        selected: active,
                        selectedTileColor: tokens.surfaceSelected,
                        selectedColor: tokens.textPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(tokens.radiusMd),
                          side: active
                              ? BorderSide(
                                  color: tokens.accent.withValues(alpha: 0.35),
                                )
                              : BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 2,
                        ),
                        title: Text(
                          meetingDisplayTitle(context, meeting),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: active ? tokens.accent : tokens.textPrimary,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          subtitle,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: active
                            ? Icon(
                                Icons.chevron_right,
                                size: 17,
                                color: tokens.accent,
                              )
                            : null,
                        onTap: () => widget.onSelected(meeting),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

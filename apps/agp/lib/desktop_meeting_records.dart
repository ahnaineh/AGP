import 'dart:io';

import 'package:agp_meeting_records/agp_meeting_records.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'desktop_meeting_records_controller.dart';
import 'desktop_recording_media.dart';
import 'desktop_workspace.dart';
import 'ui/theme/agp_theme_tokens.dart';
import 'ui/duo/duo_loader.dart';

/// Opens the organizer using the host's reconciled media entries.
final class DesktopMeetingRecordsButton extends StatelessWidget {
  const DesktopMeetingRecordsButton({
    super.key,
    required this.workspace,
    required this.inspectMedia,
  });

  final Directory workspace;
  final InspectMeetingMedia inspectMedia;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () => openMeetingRecords(
      context,
      workspace: workspace,
      inspectMedia: inspectMedia,
    ),
    icon: const Icon(Icons.video_library_outlined),
    label: const Text('Manage recordings'),
  );
}

/// Opens the Meeting records organizer as a full page.
Future<void> openMeetingRecords(
  BuildContext context, {
  required Directory workspace,
  required InspectMeetingMedia inspectMedia,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => DesktopMeetingRecordsPage(
      controller: DesktopMeetingRecordsController(
        workspace: workspace,
        inspectMedia: inspectMedia,
      ),
    ),
  ),
);

final class DesktopMeetingRecordsPage extends StatefulWidget {
  const DesktopMeetingRecordsPage({super.key, required this.controller});

  final DesktopMeetingRecordsController controller;

  @override
  State<DesktopMeetingRecordsPage> createState() =>
      _DesktopMeetingRecordsPageState();
}

final class _DesktopMeetingRecordsPageState
    extends State<DesktopMeetingRecordsPage> {
  DesktopMeetingRecordsController get _controller => widget.controller;

  List<String> _meetings = const [];
  Map<String, FinalizedMeetingRecording> _media = const {};
  MeetingSnapshot? _meeting;
  String? _recordingId;
  String? _error;
  bool _mediaUnavailable = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(_refresh);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on RevisionConflict {
      if (mounted) {
        _error =
            'This record changed. Review the updated values and try again.';
        try {
          if (_meeting case final meeting?) await _select(meeting.meetingId);
        } catch (_) {
          _error = 'This record changed. Refresh before editing again.';
        }
      }
    } on ArgumentError catch (error) {
      _error = error.message?.toString() ?? 'Check the values and try again.';
    } catch (_) {
      _error = 'Meeting records could not be updated. Check the local workspace and try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final meetings = await _controller.meetingIds();
    final selected = _meeting?.meetingId ?? meetings.firstOrNull;
    if (!mounted) return;
    _meetings = meetings;
    if (selected != null) await _select(selected);
    try {
      final recordings = await _controller.recordings();
      if (!mounted) return;
      _media = {for (final recording in recordings) recording.id: recording};
      _mediaUnavailable = false;
    } catch (_) {
      if (!mounted) return;
      _media = const {};
      _mediaUnavailable = true;
    }
  }

  Future<void> _select(String id, {String? recordingId}) async {
    final snapshot = await _controller.meeting(id);
    if (!mounted) return;
    final preferred = recordingId ?? _recordingId;
    _meeting = snapshot;
    _recordingId = snapshot.recordings.any((r) => r.recordingId == preferred)
        ? preferred
        : snapshot.recordings.firstOrNull?.recordingId;
  }

  Future<void> _newMeeting() async {
    final name = await _askForName(
      context,
      title: 'New meeting',
      field: 'Meeting name',
      action: 'Create meeting',
    );
    if (name == null) return;
    await _run(() async {
      await _controller.createMeeting(name);
      final meetings = await _controller.meetingIds();
      if (!mounted) return;
      _meetings = meetings;
      await _select(name);
    });
  }

  Future<void> _chooseRecording(MeetingSnapshot meeting) async {
    final recordings = _media.values.where((item) => item.canChoose).toList();
    final chosen = await showDialog<FinalizedMeetingRecording>(
      context: context,
      builder: (context) {
        final tokens = AgpThemeTokens.of(context);
        final theme = Theme.of(context);
        return AlertDialog(
          title: const Text('Choose a finalized recording'),
          content: SizedBox(
            width: 540,
            height: 320,
            child: ListView.separated(
              itemCount: recordings.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, color: tokens.borderSubtle),
              itemBuilder: (context, index) {
                final recording = recordings[index];
                return ListTile(
                  hoverColor: tokens.surfaceHover,
                  leading: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(7),
                      child: Icon(
                        Icons.graphic_eq_outlined,
                        size: 17,
                        color: tokens.accent,
                      ),
                    ),
                  ),
                  title: Text(
                    recording.name,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    recording.isCapture
                        ? '${_seconds(recording.durationMs)} s of known audio · '
                              '${recording.tracks.length} track timelines'
                        : '${_seconds(recording.durationMs)} s',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  onTap: () => Navigator.pop(context, recording),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
    if (chosen != null && mounted) await _editIntervals(meeting, chosen);
  }

  Future<void> _editIntervals(
    MeetingSnapshot meeting,
    FinalizedMeetingRecording recording,
  ) => _run(() async {
    final membership = await _controller.membership(recording.id);
    if (!mounted) return;
    final intervals = await showDialog<List<RecordingInterval>>(
      context: context,
      builder: (_) => _IntervalsDialog(
        recording: recording,
        initial: membership.intervals
            .where((item) => item.meetingId == meeting.meetingId)
            .map((item) => item.interval)
            .toList(),
      ),
    );
    if (intervals == null) return;
    await _controller.saveIntervals(
      meetingId: meeting.meetingId,
      recording: recording,
      expectedRevision: membership.revision,
      intervals: intervals,
    );
    await _select(meeting.meetingId, recordingId: recording.id);
  });

  Future<void> _remove(MeetingSnapshot meeting, RecordingSlice slice) async {
    final confirmed = await _confirm(
      context,
      title: 'Remove recording from meeting?',
      body: 'This removes its intervals from this meeting. Audio, transcript, and other meetings are kept.',
      action: 'Remove from meeting',
    );
    if (!confirmed) return;
    await _run(() async {
      await _controller.removeRecording(
        meetingId: meeting.meetingId,
        recordingId: slice.recordingId,
        expectedRevision: slice.membershipRevision,
      );
      await _select(meeting.meetingId);
    });
  }

  Future<void> _correctSpan(
    MeetingSnapshot meeting,
    MeetingSegment segment,
  ) async {
    final tracks = <String, String>{
      for (final span in meeting.segments)
        if (span.source.recordingId == segment.source.recordingId)
          if (span.track case final track?) track.id: track.label,
    };
    final edit = await showDialog<({String? trackId})>(
      context: context,
      builder: (_) =>
          _SpanDialog(source: segment.source, suggestedTracks: tracks),
    );
    if (edit == null) return;
    await _run(() async {
      await _controller.reassignSpan(segment.source, edit.trackId);
      await _select(meeting.meetingId);
    });
  }

  Future<void> _confirmCluster(
    MeetingSnapshot meeting,
    SpeakerTrack track,
  ) async {
    final name = await _askForName(
      context,
      title: 'Confirm speaker for cluster',
      description:
          'Apply to all spans assigned to ${track.label} in this recording and this meeting.',
      field: 'Confirmed name or person ID',
      initial: track.personId,
      action: 'Confirm cluster',
    );
    if (name == null) return;
    await _updatePerson(meeting, track, name);
  }

  Future<void> _clearCluster(
    MeetingSnapshot meeting,
    SpeakerTrack track,
  ) async {
    final confirmed = await _confirm(
      context,
      title: 'Clear cluster confirmation?',
      body:
          'All spans assigned to ${track.label} in this recording and this meeting will show the local cluster label again.',
      action: 'Clear confirmation',
    );
    if (confirmed) await _updatePerson(meeting, track, null);
  }

  Future<void> _updatePerson(
    MeetingSnapshot meeting,
    SpeakerTrack track,
    String? name,
  ) => _run(() async {
    await _controller.setClusterPerson(meeting.meetingId, track, name);
    await _select(meeting.meetingId);
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final meeting = _meeting;
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
        title: Text(
          'Manage recordings',
          style: theme.textTheme.titleLarge?.copyWith(
            color: tokens.textPrimary,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: tokens.borderSubtle),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Padding(
            padding: tokens.pagePadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Material(
                  color: tokens.surfaceElevated,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(tokens.radiusLg),
                    side: BorderSide(color: tokens.borderSubtle),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spaceMd),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: tokens.spaceSm,
                          runSpacing: tokens.spaceSm,
                          children: [
                            FilledButton.icon(
                              onPressed: _busy ? null : _newMeeting,
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('New meeting'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _busy ? null : () => _run(_refresh),
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Refresh'),
                            ),
                          ],
                        ),
                        if (_busy) ...[
                          SizedBox(height: tokens.spaceSm),
                          const DuoLoader.inline(),
                        ],
                        if (_error case final error?) ...[
                          SizedBox(height: tokens.spaceSm),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: tokens.dangerSoft,
                              borderRadius: BorderRadius.circular(
                                tokens.radiusMd,
                              ),
                              border: Border.all(
                                color: tokens.danger.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: tokens.spaceMd,
                                vertical: tokens.spaceSm,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    Icons.error_outline,
                                    size: 16,
                                    color: tokens.danger,
                                  ),
                                  SizedBox(width: tokens.spaceSm),
                                  Expanded(
                                    child: Text(
                                      error,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(color: tokens.danger),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (_mediaUnavailable) ...[
                          SizedBox(height: tokens.spaceSm),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: tokens.warningSoft,
                              borderRadius: BorderRadius.circular(
                                tokens.radiusMd,
                              ),
                              border: Border.all(
                                color: tokens.warning.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: tokens.spaceMd,
                                vertical: tokens.spaceSm,
                              ),
                              child: Text(
                                'Saved media could not be inspected. Stop capture if it is active, then refresh.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.warning,
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (meeting != null) ...[
                          SizedBox(height: tokens.spaceMd),
                          _picker(
                            label: 'Meeting',
                            value: meeting.meetingId,
                            options: {for (final id in _meetings) id: id},
                            onChanged: (id) => _run(() => _select(id)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (meeting != null)
                  Expanded(child: _timeline(context, meeting))
                else if (!_busy && _error == null)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: tokens.spaceLg),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.surfaceSubtle,
                        borderRadius: BorderRadius.circular(tokens.radiusMd),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(tokens.spaceMd),
                        child: Text(
                          'Create a meeting to group finalized recordings and review their transcripts.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _picker({
    required String label,
    required String value,
    required Map<String, String> options,
    required ValueChanged<String> onChanged,
  }) => InputDecorator(
    decoration: InputDecoration(
      labelText: label,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: value,
        isExpanded: true,
        items: [
          for (final entry in options.entries)
            DropdownMenuItem(
              value: entry.key,
              child: Text(
                entry.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: _busy ? null : (id) => onChanged(id!),
      ),
    ),
  );

  Widget _timeline(BuildContext context, MeetingSnapshot meeting) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final recordings = {
      for (final slice in meeting.recordings)
        slice.recordingId: _media[slice.recordingId]?.name ?? slice.recordingId,
    };
    final recordingId = _recordingId;
    final recording = _media[recordingId];
    final intervals = meeting.recordings
        .where((slice) => slice.recordingId == recordingId)
        .toList(growable: false);
    final spans = meeting.segments
        .where((span) => span.source.recordingId == recordingId)
        .toList(growable: false);
    final rows = <Object>[...?recording?.tracks];
    var spanIndex = 0;
    for (final slice in intervals) {
      final firstSpan = spanIndex;
      while (spanIndex < spans.length &&
          spans[spanIndex].coverage.startMs < slice.interval.endMs) {
        spanIndex++;
      }
      rows
        ..add((slice: slice, hasSegments: firstSpan < spanIndex))
        ..addAll(spans.getRange(firstSpan, spanIndex));
    }
    final hasChoices = _media.values.any((item) => item.canChoose);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: tokens.spaceMd),
        Wrap(
          spacing: tokens.spaceSm,
          runSpacing: tokens.spaceSm,
          children: [
            OutlinedButton.icon(
              onPressed: _busy || !hasChoices
                  ? null
                  : () => _chooseRecording(meeting),
              icon: const Icon(Icons.add_link, size: 18),
              label: const Text('Choose recording'),
            ),
            if (recording != null)
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _editIntervals(meeting, recording),
                child: const Text('Edit intervals'),
              ),
            if (intervals.isNotEmpty)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: tokens.danger),
                onPressed: _busy
                    ? null
                    : () => _remove(meeting, intervals.first),
                child: const Text('Remove from meeting'),
              ),
          ],
        ),
        SizedBox(height: tokens.spaceSm),
        if (!_mediaUnavailable && !hasChoices)
          Padding(
            padding: EdgeInsets.only(bottom: tokens.spaceXs),
            child: Text(
              'No finalized recordings are available.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
          ),
        if (recordingId == null)
          Padding(
            padding: EdgeInsets.only(top: tokens.spaceXs),
            child: Text(
              'This meeting has no recordings yet.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          )
        else ...[
          _picker(
            label: 'Recording timeline',
            value: recordingId,
            options: recordings,
            onChanged: (id) => setState(() => _recordingId = id),
          ),
          if (recording == null && !_mediaUnavailable)
            Padding(
              padding: EdgeInsets.only(top: tokens.spaceSm),
              child: Text(
                'Audio is unavailable. Saved intervals and transcript are shown below.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.warning,
                ),
              ),
            ),
          SizedBox(height: tokens.spaceMd),
          Expanded(
            child: ListView.builder(
              key: ValueKey((meeting.meetingId, recordingId)),
              itemCount: rows.length,
              itemBuilder: (context, index) => switch (rows[index]) {
                final RecordingAudioTrack track => _audioTrackTile(
                  context,
                  track,
                ),
                (
                  slice: final RecordingSlice slice,
                  hasSegments: final bool hasSegments,
                ) =>
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: tokens.spaceXs + 2),
                    child: Material(
                      color: tokens.surfaceSubtle,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(tokens.radiusMd),
                        side: BorderSide(color: tokens.borderSubtle),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: tokens.spaceMd,
                          vertical: tokens.spaceXs,
                        ),
                        leading: DecoratedBox(
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            borderRadius: BorderRadius.circular(
                              tokens.radiusSm,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              Icons.av_timer_outlined,
                              size: 18,
                              color: tokens.accent,
                            ),
                          ),
                        ),
                        title: Text(
                          'Interval ${_range(slice.interval)}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                        subtitle: _intervalDetails(
                          context,
                          recording,
                          slice.interval,
                          hasSegments: hasSegments,
                        ),
                      ),
                    ),
                  ),
                final MeetingSegment segment => _segmentTile(
                  context,
                  meeting,
                  segment,
                ),
                _ => throw StateError('Unexpected timeline row'),
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _audioTrackTile(BuildContext context, RecordingAudioTrack track) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final end = track.endFrame;
    final gap = track.gap;
    final coverage = end == 0
        ? 'No known audio'
        : '${_frameRange(0, end)} across ${_wavs(track.ranges.length)}';
    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spaceXs + 2),
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          dense: true,
          contentPadding: EdgeInsets.symmetric(
            horizontal: tokens.spaceMd,
            vertical: 2,
          ),
          leading: Icon(
            Icons.audiotrack_outlined,
            size: 18,
            color: tokens.textSecondary,
          ),
          title: Text(
            _audioTrackName(track),
            style: theme.textTheme.titleSmall?.copyWith(
              color: tokens.textPrimary,
            ),
          ),
          subtitle: Text(
            [
              coverage,
              if (gap?.reason == 'epochUnmapped')
                'This epoch has no position on the recording timeline.'
              else if (gap != null)
                gap.durationMicroseconds == null
                    ? 'Unknown-length gap from frame ${gap.beforeFrame}.'
                    : 'Gap from frame ${gap.beforeFrame} (${gap.durationMicroseconds} µs).',
            ].join('\n'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: gap != null ? tokens.warning : tokens.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget? _intervalDetails(
    BuildContext context,
    FinalizedMeetingRecording? recording,
    RecordingInterval interval, {
    required bool hasSegments,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final lines = <String>[
      if (!hasSegments) 'No transcript segments in this interval.',
      if (recording != null && interval.endMs > recording.durationMs)
        'This saved interval extends beyond currently known audio.',
    ];
    for (final track in recording?.tracks ?? const <RecordingAudioTrack>[]) {
      final ranges = track.coverage(interval).toList();
      if (ranges.isEmpty) continue;
      lines.add(
        '${_audioTrackName(track)} · '
        '${_frameRange(ranges.first.startFrame, ranges.last.endFrame)} '
        'across ${_wavs(ranges.length)}',
      );
    }
    return lines.isEmpty
        ? null
        : Text(
            lines.join('\n'),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: tokens.textSecondary),
          );
  }

  Widget _segmentTile(
    BuildContext context,
    MeetingSnapshot meeting,
    MeetingSegment segment,
  ) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final track = segment.track;
    final speaker = switch (track) {
      (
        personId: final String name,
        :final label,
        recordingId: _,
        id: _,
        revision: _,
      ) =>
        '$name · $label',
      (personId: null, :final label, recordingId: _, id: _, revision: _) =>
        '$label · unconfirmed',
      null => 'Unassigned speaker',
    };
    return TimelineLane(
      label: _range(segment.coverage),
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: EdgeInsets.fromLTRB(
            tokens.spaceMd,
            tokens.spaceXs,
            tokens.spaceXs,
            tokens.spaceXs,
          ),
          title: Text(
            speaker,
            style: theme.textTheme.titleSmall?.copyWith(
              color: track?.personId != null
                  ? tokens.accent
                  : tokens.textPrimary,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (segment.coverage != segment.source.interval)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      'Full source span ${_range(segment.source.interval)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                    ),
                  ),
                SelectableText(
                  segment.source.text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          trailing: PopupMenuButton<_SpeakerAction>(
            tooltip: 'Speaker actions',
            enabled: !_busy,
            onSelected: (action) => switch (action) {
              _SpeakerAction.span => _correctSpan(meeting, segment),
              _SpeakerAction.confirm => _confirmCluster(meeting, track!),
              _SpeakerAction.clear => _clearCluster(meeting, track!),
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: _SpeakerAction.span,
                child: Text('Correct this span'),
              ),
              if (track != null)
                const PopupMenuItem(
                  value: _SpeakerAction.confirm,
                  child: Text('Confirm speaker for cluster'),
                ),
              if (track?.personId != null)
                const PopupMenuItem(
                  value: _SpeakerAction.clear,
                  child: Text('Clear cluster confirmation'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _audioTrackName(RecordingAudioTrack track) {
  final name = switch (track.run.trackId) {
    'microphone' => 'Microphone',
    'imported' => 'Imported file',
    'playbackStream' =>
      defaultTargetPlatform == TargetPlatform.windows
          ? 'System audio'
          : 'App playback',
    final id => id,
  };
  return track.run.epochId == 'initial' ? name : '$name (${track.run.epochId})';
}

String _frameRange(int start, int end) =>
    end == start + 1 ? 'frame $start' : 'frames $start–${end - 1}';

String _wavs(int count) => count == 1 ? '1 WAV' : '$count WAVs';

enum _SpeakerAction { span, confirm, clear }

final class _IntervalsDialog extends StatefulWidget {
  const _IntervalsDialog({required this.recording, required this.initial});

  final FinalizedMeetingRecording recording;
  final List<RecordingInterval> initial;

  @override
  State<_IntervalsDialog> createState() => _IntervalsDialogState();
}

final class _IntervalsDialogState extends State<_IntervalsDialog> {
  late List<_IntervalDraft> _drafts = widget.initial.isEmpty
      ? [_fullRecording()]
      : widget.initial
            .map(
              (range) => _IntervalDraft(
                _seconds(range.startMs),
                _seconds(range.endMs),
              ),
            )
            .toList();
  String? _error;

  _IntervalDraft _fullRecording() =>
      _IntervalDraft('0', _seconds(widget.recording.durationMs));

  void _save() {
    final intervals = <RecordingInterval>[];
    for (final draft in _drafts) {
      final start = _milliseconds(draft.start);
      final end = _milliseconds(draft.end);
      if (start == null ||
          end == null ||
          start >= end ||
          end > widget.recording.durationMs) {
        setState(() {
          _error = 'Enter a start before the end for each interval, within the recording duration.';
        });
        return;
      }
      intervals.add(RecordingInterval(start, end));
    }
    intervals.sort((a, b) => a.startMs.compareTo(b.startMs));
    for (var i = 1; i < intervals.length; i++) {
      if (intervals[i].startMs < intervals[i - 1].endMs) {
        setState(() => _error = 'Intervals in this meeting must not overlap.');
        return;
      }
    }
    Navigator.pop(context, intervals);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Recording intervals'),
      content: SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.recording.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                color: tokens.textPrimary,
              ),
            ),
            SizedBox(height: tokens.spaceXs),
            Text(
              widget.recording.isCapture
                  ? 'Use up to three decimal places, through '
                        '${_seconds(widget.recording.durationMs)} s of known audio. '
                        'Tracks start at their own frame 0 and may end at different times.'
                  : 'Times start at 0 s for this WAV. Duration '
                        '${_seconds(widget.recording.durationMs)} s. Use up to three decimal places.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _drafts.length,
                itemBuilder: (context, index) {
                  final draft = _drafts[index];
                  return Padding(
                    key: ObjectKey(draft),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            initialValue: draft.start,
                            decoration: const InputDecoration(
                              labelText: 'Start (s)',
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            onChanged: (value) => draft.start = value,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            initialValue: draft.end,
                            decoration: const InputDecoration(
                              labelText: 'End (s)',
                            ),
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            onChanged: (value) => draft.end = value,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove interval',
                          icon: Icon(
                            Icons.remove_circle_outline,
                            color: _drafts.length == 1
                                ? tokens.textMuted
                                : tokens.danger,
                          ),
                          onPressed: _drafts.length == 1
                              ? null
                              : () => setState(() => _drafts.remove(draft)),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            SizedBox(height: tokens.spaceXs),
            Wrap(
              spacing: tokens.spaceSm,
              children: [
                TextButton(
                  onPressed: () =>
                      setState(() => _drafts.add(_IntervalDraft('', ''))),
                  child: const Text('Add interval'),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _drafts = [_fullRecording()];
                    _error = null;
                  }),
                  child: const Text('Use full recording'),
                ),
              ],
            ),
            if (_error case final error?) ...[
              SizedBox(height: tokens.spaceSm),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.dangerSoft,
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  border: Border.all(
                    color: tokens.danger.withValues(alpha: 0.35),
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.all(tokens.spaceSm + 2),
                  child: Text(
                    error,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.danger,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save intervals')),
      ],
    );
  }
}

final class _IntervalDraft {
  _IntervalDraft(this.start, this.end);

  String start;
  String end;
}

String _seconds(int ms) {
  final remainder = ms % 1000;
  if (remainder == 0) return '${ms ~/ 1000}';
  final fraction = remainder.toString().padLeft(3, '0');
  var end = fraction.length;
  while (fraction[end - 1] == '0') {
    end--;
  }
  return '${ms ~/ 1000}.${fraction.substring(0, end)}';
}

int? _milliseconds(String text) {
  final value = text.trim();
  final dot = value.indexOf('.');
  final whole = dot == -1 ? value : value.substring(0, dot);
  if (!_isDurationDigits(whole, 9)) return null;
  final seconds = int.parse(whole) * 1000;
  if (dot == -1) return seconds;
  final fraction = value.substring(dot + 1);
  if (!_isDurationDigits(fraction, 3)) return null;
  return seconds + int.parse(fraction.padRight(3, '0'));
}

bool _isDurationDigits(String value, int maxLength) =>
    value.isNotEmpty &&
    value.length <= maxLength &&
    value.codeUnits.every((code) => code >= 0x30 && code <= 0x39);

String _range(RecordingInterval interval) =>
    '${_seconds(interval.startMs)}–${_seconds(interval.endMs)} s';

enum _SpanChoice { unassigned, exact }

final class _SpanDialog extends StatefulWidget {
  const _SpanDialog({required this.source, required this.suggestedTracks});

  final TranscriptSegment source;
  final Map<String, String> suggestedTracks;

  @override
  State<_SpanDialog> createState() => _SpanDialogState();
}

final class _SpanDialogState extends State<_SpanDialog> {
  late Object _choice = widget.source.trackId ?? _SpanChoice.unassigned;
  String _exactTrack = '';

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Correct this span'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Padding(
                padding: EdgeInsets.all(tokens.spaceMd),
                child: Text(
                  '${_range(widget.source.interval)} · ${widget.source.text}',
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ),
            SizedBox(height: tokens.spaceSm + 2),
            Text(
              'Change the speaker cluster for this source span. Any meeting that includes the same span will show the correction.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            DropdownButtonFormField<Object>(
              initialValue: _choice,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Recording-local cluster',
              ),
              items: [
                const DropdownMenuItem(
                  value: _SpanChoice.unassigned,
                  child: Text('Unassigned speaker'),
                ),
                for (final track in widget.suggestedTracks.entries)
                  DropdownMenuItem(
                    value: track.key,
                    child: Text(
                      '${track.value} (${track.key})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                const DropdownMenuItem(
                  value: _SpanChoice.exact,
                  child: Text('Enter existing cluster ID'),
                ),
              ],
              onChanged: (value) => setState(() => _choice = value!),
            ),
            if (_choice == _SpanChoice.exact) ...[
              SizedBox(height: tokens.spaceSm + 2),
              TextFormField(
                initialValue: _exactTrack,
                decoration: const InputDecoration(
                  labelText: 'Existing cluster ID in this recording',
                ),
                onChanged: (value) => setState(() => _exactTrack = value),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _choice == _SpanChoice.exact && _exactTrack.trim().isEmpty
              ? null
              : () => Navigator.pop(context, (
                  trackId: switch (_choice) {
                    _SpanChoice.unassigned => null,
                    _SpanChoice.exact => _exactTrack,
                    final String id => id,
                    _ => throw StateError('Unexpected speaker choice'),
                  },
                )),
          child: const Text('Save span correction'),
        ),
      ],
    );
  }
}

Future<String?> _askForName(
  BuildContext context, {
  required String title,
  required String field,
  required String action,
  String? description,
  String? initial,
}) {
  var name = initial?.trim() ?? '';
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final tokens = AgpThemeTokens.of(context);
        final theme = Theme.of(context);
        void submit() {
          if (name.isNotEmpty && name.length <= 100) {
            Navigator.pop(context, name);
          }
        }

        return AlertDialog(
          title: Text(title),
          scrollable: true,
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (description != null) ...[
                  Text(
                    description,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  SizedBox(height: tokens.spaceMd),
                ],
                TextFormField(
                  autofocus: true,
                  initialValue: initial,
                  maxLength: 100,
                  decoration: InputDecoration(labelText: field),
                  onChanged: (value) => setState(() => name = value.trim()),
                  onFieldSubmitted: (_) => submit(),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: name.isEmpty || name.length > 100 ? null : submit,
              child: Text(action),
            ),
          ],
        );
      },
    ),
  );
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) {
        final tokens = AgpThemeTokens.of(context);
        return AlertDialog(
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(
              body,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: tokens.textSecondary),
            ),
          ),
          scrollable: true,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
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
              child: Text(action),
            ),
          ],
        );
      },
    ) ??
    false;

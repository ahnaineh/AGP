import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'desktop_background_synthesis_dialog.dart';
import 'desktop_capture.dart';
import 'desktop_capture_host.dart';
import 'desktop_capture_panel.dart';
import 'desktop_controller.dart';
import 'desktop_embedding_dialog.dart';
import 'desktop_evidence.dart';
import 'desktop_meeting_records.dart';
import 'desktop_notes.dart';
import 'desktop_notes_actions.dart';
import 'desktop_notes_dialog.dart';

import 'desktop_personal_memory_dialog.dart';
import 'desktop_provider_dialog.dart';
import 'desktop_provider_profiles.dart' show providerName;
import 'desktop_transcription_controller.dart';
import 'desktop_transcription_dialog.dart';
import 'desktop_transcription_engines.dart';
import 'meeting_account_dialog.dart';
import 'transcript_limits.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final support = await getApplicationSupportDirectory();
    final controller = await DesktopController.open(
      Directory(p.join(support.path, 'workspace-v1')),
    );
    final DesktopCaptureHost? capture;
    try {
      capture = Platform.isLinux
          ? await DesktopCaptureHost.open(
              controller.directory,
              notes: controller.notes,
              onLifecycle: controller.captureTimelineChanged,
            )
          : null;
    } catch (_) {
      await controller.close();
      rethrow;
    }
    runApp(AgpApp(controller: controller, capture: capture));
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SelectableText(
              'AGP could not open its local workspace.\nClose another AGP instance, or check support-directory permissions and disk space.\nExisting data was not reset.',
            ),
          ),
        ),
      ),
    );
  }
}

class AgpApp extends StatelessWidget {
  const AgpApp({super.key, required this.controller, this.capture});
  final DesktopController controller;
  final DesktopCaptureHost? capture;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'AGP',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      fontFamily: 'DejaVu Sans',
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff00685e),
        surface: const Color(0xfff8faf9),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
      ),
    ),
    home: DesktopShell(controller: controller, capture: capture),
  );
}

class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key, required this.controller, this.capture});
  final DesktopController controller;
  final DesktopCaptureHost? capture;
  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell>
    with WidgetsBindingObserver {
  final question = TextEditingController();
  final search = TextEditingController();
  final _chatScroll = ScrollController();
  bool _showMeetings = false;
  List<SourceSnapshot>? hits;
  Future<AppExitResponse>? _exitAttempt;
  DesktopTranscriptionController? _transcription;
  DesktopController get c => widget.controller;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.capture case final capture?) {
      _transcription = DesktopTranscriptionController(
        memory: c.memory,
        mediaRoot: capture.mediaRoot,
        inspectMedia: capture.inspectMedia,
        engines: DesktopTranscriptionRegistry([whisperCppEngine()]),
        runSourceBatch: c.withFinalizedSourceBatch,
        onWindowSaved: c.recordSavedTranscriptWindow,
      );
      unawaited(capture.connect());
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() =>
      _exitAttempt ??= _prepareExit();

  Future<AppExitResponse> _prepareExit() async {
    if (widget.capture case final capture?) {
      final binding = WidgetsBinding.instance;
      final previous = binding.lifecycleState;
      // Suppress new Flutter frames while GTK is preparing to tear down the
      // renderer. Native capture updates and finalization can still finish.
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      if (!await capture.controls.prepareToExit()) {
        binding.handleAppLifecycleStateChanged(
          previous ?? AppLifecycleState.resumed,
        );
        _exitAttempt = null;
        return AppExitResponse.cancel;
      }
      await _transcription?.stopAndWait();
      await capture.close();
    }
    await c.close();
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _transcription?.dispose();
    question.dispose();
    search.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  Future<void> act(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      final message = e is ArgumentError
          ? e.message.toString()
          : e is MemoryException
          ? 'Import rejected (${e.code}). Check source revision and meeting metadata.'
          : 'Could not complete the action. Check local data and try again.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) => Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _toolbar(),
            Expanded(child: _showMeetings ? _meetings() : _chat()),
          ],
        ),
      ),
    ),
  );

  Widget _toolbar() => Material(
    color: Theme.of(context).colorScheme.surface,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 740;
        final navigation = Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text('AGP', style: Theme.of(context).textTheme.titleLarge),
            ),
            TextButton(
              onPressed: () => setState(() => _showMeetings = false),
              style: _navigationStyle(!_showMeetings),
              child: Semantics(
                selected: !_showMeetings,
                child: const Text('Chat'),
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _showMeetings = true),
              style: _navigationStyle(_showMeetings),
              child: Semantics(
                selected: _showMeetings,
                child: const Text('Meetings'),
              ),
            ),
            TextButton(onPressed: _showSettings, child: const Text('Settings')),
          ],
        );
        final actions = Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            if (widget.capture case final capture?) _recordButton(capture),
            OutlinedButton.icon(
              onPressed: c.busy ? null : _import,
              icon: const Icon(Icons.upload_file_outlined),
              label: const Text('Import text'),
            ),
          ],
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 28 : 12,
                8,
                wide ? 28 : 12,
                8,
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 16,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [navigation, if (wide) actions],
              ),
            ),
            if (!wide)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: actions,
              ),
            const Divider(height: 1),
          ],
        );
      },
    ),
  );

  ButtonStyle? _navigationStyle(bool selected) => selected
      ? TextButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,
          foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
        )
      : null;

  Widget _recordButton(DesktopCaptureHost capture) => ListenableBuilder(
    listenable: capture.controls,
    builder: (context, _) {
      final controls = capture.controls;
      final (label, icon, action) = switch (controls.state) {
        DesktopCaptureState.idle => (
          controls.offer != null
              ? 'Review recording offer'
              : controls.captureError != null
              ? 'Review recording issue'
              : 'Record',
          Icons.mic_none,
          () => _showCapture(capture),
        ),
        DesktopCaptureState.recording => (
          'Stop recording',
          Icons.stop_circle_outlined,
          controls.canStop ? controls.stop : null,
        ),
        DesktopCaptureState.starting => ('Starting…', Icons.mic_none, null),
        DesktopCaptureState.pausing => ('Pausing…', Icons.pause, null),
        DesktopCaptureState.paused => (
          'Recording paused',
          Icons.pause_circle_outline,
          () => _showCapture(capture),
        ),
        DesktopCaptureState.resuming => ('Resuming…', Icons.mic_none, null),
        DesktopCaptureState.stopping => ('Saving…', Icons.stop, null),
      };
      return FilledButton.icon(
        onPressed: action,
        icon: Icon(icon),
        label: Text(label),
      );
    },
  );

  Future<void> _import() async {
    final imported = await importDialog(context, c);
    if (imported == true && mounted) {
      setState(() {
        hits = null;
        _showMeetings = true;
      });
    }
  }

  Future<void> _showCapture(DesktopCaptureHost capture) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Record a meeting'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: DesktopCapturePanel(
            controller: capture.controls,
            host: capture,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  Future<void> _showSettings() => showDialog<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final configuration = c.configuration;
        final synthesisStatus = c.backgroundSynthesisError != null
            ? 'Needs attention'
            : c.backgroundSynthesisEnabled
            ? (c.backgroundSynthesisRunning ? 'Running' : 'On for this session')
            : (c.backgroundSynthesisRunning ? 'Pausing' : 'Off');
        return AlertDialog(
          scrollable: true,
          title: const Text('Settings'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  leading: const Icon(Icons.key_outlined),
                  title: const Text('Chat provider'),
                  subtitle: Text(
                    configuration == null
                        ? 'Manage saved profiles and connect'
                        : '${providerName(configuration.provider)} / ${configuration.modelId}',
                  ),
                  onTap: c.busy || c.changingProvider
                      ? null
                      : () => providerDialog(context, c),
                ),
                ListTile(
                  leading: const Icon(Icons.bookmark_outline),
                  title: const Text('Personal memory'),
                  subtitle: Text(
                    c.personalMemoryEnabled ? 'On for this session' : 'Off',
                  ),
                  onTap: () => showPersonalMemorySettings(context, c),
                ),
                ListTile(
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: const Text('Background synthesis'),
                  subtitle: Text(synthesisStatus),
                  onTap: () => showBackgroundSynthesisSettings(context, c),
                ),
                ListTile(
                  leading: const Icon(Icons.manage_search),
                  title: const Text('Local embeddings'),
                  subtitle: Text(c.embeddings.status),
                  onTap: c.providerBusy
                      ? null
                      : () => desktopEmbeddingDialog(context, c),
                ),
                if (widget.capture case final capture?)
                  ListTile(
                    leading: const Icon(Icons.mic_none),
                    title: const Text('Recording controls'),
                    subtitle: const Text('Audio routes and saved media'),
                    onTap: () => _showCapture(capture),
                  ),
                ExpansionTile(
                  title: const Text('Workspace details'),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [SelectableText(c.directory.path)],
                ),
              ],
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
    ),
  );

  Future<void> _findTranscripts() => act(() async {
    final text = search.text.trim();
    final found = text.isEmpty
        ? null
        : await c.memory.findSources(text, limit: 100);
    if (mounted) setState(() => hits = found);
  });

  Widget _meetings() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 900),
      child: ListView(
        key: const PageStorageKey('meetings-library'),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        children: [
          Text(
            'Meetings library',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          if (widget.capture case final capture?)
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () =>
                      showMeetingNotes(context, c.notes, memory: c.memory),
                  icon: const Icon(Icons.notes_outlined),
                  label: const Text('Recording notes'),
                ),
                DesktopMeetingRecordsButton(
                  workspace: c.directory,
                  inspectMedia: capture.inspectMedia,
                ),
                if (_transcription case final transcription?)
                  ListenableBuilder(
                    listenable: Listenable.merge([capture, capture.controls]),
                    builder: (context, _) => TextButton.icon(
                      onPressed: c.busy || !capture.canConfigure
                          ? null
                          : () => showDesktopTranscription(
                              context,
                              transcription,
                              onSaved: (id) async {
                                if (!mounted || _exitAttempt != null) return;
                                await c.refresh();
                                final meeting = c.meetings
                                    .where((meeting) => meeting.id == id)
                                    .firstOrNull;
                                if (meeting != null) {
                                  await c.selectMeeting(meeting);
                                }
                                if (mounted) setState(() => hits = null);
                              },
                            ),
                      icon: const Icon(Icons.subtitles_outlined),
                      label: const Text('Transcribe'),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 16),
          TextField(
            controller: search,
            decoration: InputDecoration(
              labelText: 'Find exact words across transcripts',
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hits != null)
                    IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        search.clear();
                        setState(() => hits = null);
                      },
                    ),
                  IconButton(
                    tooltip: 'Search transcripts',
                    icon: const Icon(Icons.search),
                    onPressed: _findTranscripts,
                  ),
                ],
              ),
            ),
            onSubmitted: (_) => _findTranscripts(),
          ),
          const SizedBox(height: 16),
          if (c.meetings.isEmpty) ...[
            const Text(
              'Import a transcript or add an example to explore the library.',
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: c.busy ? null : () => act(c.seedSynthetic),
                child: const Text('Add synthetic example'),
              ),
            ),
          ] else
            DropdownButtonFormField<String>(
              key: ValueKey(c.selectedMeeting?.id),
              initialValue: c.selectedMeeting?.id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Meeting'),
              items: [
                for (final meeting in c.meetings)
                  DropdownMenuItem(
                    value: meeting.id,
                    child: Text(meeting.title, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) => act(() async {
                await c.selectMeeting(c.meetings.firstWhere((m) => m.id == id));
                if (mounted) {
                  search.clear();
                  setState(() => hits = null);
                }
              }),
            ),
          if (c.selectedMeeting case final meeting?)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => showMeetingNotes(
                  context,
                  c.notes,
                  memory: c.memory,
                  meetingId: meeting.id,
                  title: meeting.title,
                ),
                icon: const Icon(Icons.notes_outlined),
                label: const Text('Meeting notes'),
              ),
            ),
          if (c.selectedMeeting case final meeting?)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: c.busy
                    ? null
                    : () => showMeetingAccount(context, c, meeting),
                child: const Text('Meeting account'),
              ),
            ),
          if (hits != null)
            Text('${hits!.length} transcript matches (up to 100)'),
          if ((hits ?? c.sources).isNotEmpty)
            SizedBox(
              height: (hits ?? c.sources).length > 2
                  ? 144
                  : (hits ?? c.sources).length * 64,
              child: ListView.builder(
                primary: false,
                itemCount: (hits ?? c.sources).length,
                itemBuilder: (context, index) {
                  final source = (hits ?? c.sources)[index].input;
                  return ListTile(
                    dense: true,
                    selected:
                        c.selectedSource?.input.sourceId == source.sourceId &&
                        c.selectedSource?.input.revision == source.revision,
                    title: Text(
                      '${source.sourceId} / revision ${source.revision}',
                    ),
                    subtitle: Text(
                      source.content.replaceAll('\n', ' '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => act(
                      () => c.inspectCitation(
                        SourceRef(
                          sourceId: source.sourceId,
                          revision: source.revision,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          if (c.selectedSource case final selected?) ...[
            const Divider(),
            SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Transcript',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    selected.input.content,
                    style: const TextStyle(height: 1.6),
                  ),
                ],
              ),
            ),
            ExpansionTile(
              title: const Text('Transcript details'),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              childrenPadding: const EdgeInsets.only(bottom: 12),
              children: [
                SelectableText(
                  '${selected.input.sourceId} / revision ${selected.input.revision}\n'
                  'Meeting: ${selected.input.meetingId}\n'
                  'Recorded: ${selected.input.recordedAt.toIso8601String()}\n'
                  'Speaker identity: unassigned',
                ),
                if (c.selectedMeeting?.id == selected.input.meetingId)
                  Text('Timezone: ${c.selectedMeeting!.timezone}'),
                if (selected.input case SourceInput(
                  :final startMs?,
                  :final endMs?,
                ))
                  Text(
                    '${startMs / 1000}–${endMs / 1000} s'
                    '${selected.input.sourceId.startsWith('asr/') ? ' on the saved track epoch' : ''}',
                  ),
                if (selected.input.reason case final reason?)
                  Text('Correction: $reason'),
              ],
            ),
          ],
        ],
      ),
    ),
  );

  void _send() {
    final text = question.text;
    if (!c.canSend(text)) return;
    question.clear();
    if (_chatScroll.hasClients) _chatScroll.jumpTo(0);
    unawaited(
      act(
        () => c.ask(text, activeRecordingId: widget.capture?.activeMeetingId),
      ),
    );
  }

  Widget _chat() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 780),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: c.timeline.isEmpty
                  ? SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 36),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Ask your meetings',
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            c.meetings.isEmpty
                                ? 'Import a transcript to ask about decisions and follow-ups.'
                                : 'Ask what was decided, who owns a follow-up, or what your meetings covered.',
                          ),
                        ],
                      ),
                    )
                  : Align(
                      alignment: Alignment.topCenter,
                      child: ListView.builder(
                        key: const PageStorageKey('conversation'),
                        controller: _chatScroll,
                        reverse: true,
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(top: 24, bottom: 8),
                        itemCount: c.timeline.length,
                        itemBuilder: (context, index) {
                          final item =
                              c.timeline[c.timeline.length - 1 - index];
                          return switch (item) {
                            SavedTurn() => _chatTurn(item),
                            MeetingActivity() => _recordingActivity(item),
                            _ => throw StateError('Unknown timeline item'),
                          };
                        },
                      ),
                    ),
            ),
            const Divider(height: 16),
            if (c.recordingTimelineError case final error?) Text(error),
            if (c.error case final error?)
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (c.busy) ...[
              const LinearProgressIndicator(),
              if (c.overviewProgress case final progress?)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    'Overview: visited ${progress.visited} of ${progress.total} eligible meetings',
                  ),
                ),
            ],
            if (c.backgroundSynthesisRunning && !c.busy)
              Semantics(
                liveRegion: true,
                child: const Text(
                  'Background synthesis is running. Manage it in Settings.',
                ),
              ),
            if (c.pendingOverview case final progress? when !c.busy)
              Text(
                'Saved overview: visited ${progress.visited} of ${progress.total} eligible meetings',
              ),
            const SizedBox(height: 8),
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter, control: true):
                    _send,
              },
              child: TextField(
                controller: question,
                minLines: 2,
                maxLines: 4,
                maxLength: 4000,
                buildCounter:
                    (
                      context, {
                      required currentLength,
                      required isFocused,
                      maxLength,
                    }) => currentLength >= 3600
                    ? Text('$currentLength/$maxLength')
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Ask a question or follow up',
                  hintText: 'What did we decide about…?',
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (c.busy)
                    TextButton.icon(
                      onPressed: c.cancel,
                      icon: const Icon(Icons.stop),
                      label: const Text('Cancel'),
                    ),
                  if (!c.busy && c.pendingOverview != null)
                    TextButton(
                      onPressed: c.providerBusy || c.configuration == null
                          ? null
                          : () => act(() => c.ask('Continue the overview')),
                      child: const Text('Continue overview'),
                    ),
                  if (c.configuration == null)
                    FilledButton.icon(
                      onPressed: c.busy
                          ? null
                          : () => providerDialog(context, c),
                      icon: const Icon(Icons.key_outlined),
                      label: const Text('Connect provider'),
                    ),
                  ListenableBuilder(
                    listenable: question,
                    builder: (context, _) {
                      final canSend = c.canSend(question.text);
                      if (c.configuration == null && !canSend) {
                        return const SizedBox.shrink();
                      }
                      return Tooltip(
                        message: 'Ctrl+Enter',
                        child: FilledButton.icon(
                          onPressed: canSend ? _send : null,
                          icon: const Icon(Icons.arrow_upward),
                          label: const Text('Send'),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _recordingActivity(MeetingActivity activity) {
    final capture = c.notes.captures
        .where((item) => item.id == activity.meetingId)
        .firstOrNull;
    final startedAt = capture?.startedAt ?? activity.occurredAt;
    return ListTile(
      dense: true,
      leading: Icon(switch (activity.kind) {
        MeetingActivityKind.recordingStarted => Icons.mic_none,
        MeetingActivityKind.recordingEnded => Icons.stop_circle_outlined,
        _ => Icons.notes_outlined,
      }),
      title: Text(activity.recordingText!),
      subtitle: Text(formatRecordingTime(context, activity.occurredAt)),
      trailing: TextButton(
        onPressed: () => showMeetingNotes(
          context,
          c.notes,
          memory: c.memory,
          meetingId: activity.meetingId,
          title: 'Recording · ${formatRecordingTime(context, startedAt)}',
        ),
        child: const Text('Notes'),
      ),
    );
  }

  Future<void> _saveCitedNote(SavedTurn turn, String answer, SourceRef ref) =>
      saveCitedAssistantNote(
        notes: c.notes,
        memory: c.memory,
        runId: turn.runId,
        answer: answer,
        ref: ref,
      );

  Widget _markAnswerNow(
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
      return TextButton.icon(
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
                content: Text('Assistant answer saved at the recording mark.'),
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
        icon: const Icon(Icons.bookmark_add_outlined),
        label: const Text('Save answer at this recording moment'),
      );
    },
  );

  Future<void> _deleteChatTurn(SavedTurn turn) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this chat turn?'),
        content: const Text(
          'This removes the question, its answer, and any personal memory '
          'evidence from this turn. Entries supported by other turns are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete turn'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await act(() => c.deleteTurn(turn.runId));
  }

  Widget _correctionLinks(List<NoteLink> links, {required bool showText}) {
    final items = links.map(c.notes.readNote).whereType<MeetingNote>().toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showText && items.isNotEmpty)
          const Text('Your meeting corrections'),
        for (final note in items) ...[
          if (showText) SelectableText(note.text),
          TextButton.icon(
            onPressed: () => showMeetingNotes(
              context,
              c.notes,
              memory: c.memory,
              meetingId: note.meetingId,
              noteId: note.id,
              title:
                  c.meetings
                      .where((item) => item.id == note.meetingId)
                      .firstOrNull
                      ?.title ??
                  'Recording notes',
            ),
            icon: const Icon(Icons.link),
            label: Text(
              note.correctedAt != null ? 'Open correction note' : 'Open note',
            ),
          ),
        ],
      ],
    );
  }

  Widget _chatTurn(SavedTurn turn) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: .9,
              alignment: Alignment.centerRight,
              child: Align(
                alignment: Alignment.centerRight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: SelectableText(
                      turn.question,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (turn.answer case final answer?) ...[
            SelectableText(
              answer['text'] as String,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.55),
            ),
            const SizedBox(height: 10),
            if (turn.noteLinks.isNotEmpty)
              _correctionLinks(
                turn.noteLinks,
                showText:
                    answer['localNoteAction'] != true ||
                    answer['showNoteText'] == true,
              ),
            if (answer['localNoteAction'] != true) ...[
              if ((answer['evidence'] as List).isEmpty)
                Text(
                  'No meeting sources cited.',
                  style: theme.textTheme.bodySmall,
                )
              else
                SavedEvidence(
                  controller: c,
                  evidence: [
                    for (final value in answer['evidence'] as List)
                      SourceRef.fromJson(value as Map<String, dynamic>),
                  ],
                  act: act,
                  onSaveNote: (ref) =>
                      _saveCitedNote(turn, answer['text'] as String, ref),
                ),
              if (widget.capture case final capture?)
                _markAnswerNow(capture, turn, answer['text'] as String),
              ExpansionTile(
                key: PageStorageKey('answer-details-${turn.runId}'),
                tilePadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Answer details'),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                childrenPadding: const EdgeInsets.only(bottom: 12),
                children: [
                  Text(
                    '${answer['provider']} / ${answer['model']}'
                    ' • ${answer['modelCalls']} model calls'
                    ' • ${answer['toolCalls']}'
                    '${answer['version'] == 1 ? ' total operations' : ' model tool calls • ${answer['internalOperations']} internal operations'}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Text(
                    'AGP checks citations when opened. The original evidence may have changed since this answer.',
                  ),
                ],
              ),
            ],
          ] else ...[
            if (c.notes.correctionFromTurn(turn.runId) case final recovered?)
              _correctionLinks([recovered], showText: false),
            Text(
              turn.status == RunStatus.failed
                  ? turn.failureDescription
                  : '${turn.status.name}${turn.reason.isEmpty ? '' : ': ${turn.reason}'}',
              style: TextStyle(color: theme.colorScheme.error),
            ),
            if (turn.partialEvidence case final passages
                when passages.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text('Partial investigation evidence'),
              const Text(
                'The investigation ended before an answer was ready. You can still open the passages it reviewed.',
              ),
              SavedEvidence(
                controller: c,
                evidence: passages,
                act: act,
                interruptedRunId: turn.runId,
              ),
            ],
          ],
          if (turn.status.isTerminal)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: c.providerBusy ? null : () => _deleteChatTurn(turn),
                icon: const Icon(Icons.delete_outline, size: 16),
                label: const Text('Delete turn'),
              ),
            ),
        ],
      ),
    );
  }
}

Future<bool?> importDialog(
  BuildContext context,
  DesktopController controller,
) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ImportDialog(controller: controller),
);

class _ImportDialog extends StatefulWidget {
  const _ImportDialog({required this.controller});
  final DesktopController controller;
  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  DesktopController get controller => widget.controller;
  late final Map<String, TextEditingController> fields;
  String? error;
  bool readingFile = false;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    final meeting = controller.selectedMeeting;
    fields = <String, TextEditingController>{
      'Meeting ID': TextEditingController(text: meeting?.id ?? newId()),
      'Meeting title': TextEditingController(text: meeting?.title ?? ''),
      'Started at (ISO 8601, with Z or offset)': TextEditingController(
        text:
            meeting?.startedAt.toIso8601String() ??
            DateTime.now().toUtc().toIso8601String(),
      ),
      'Timezone label': TextEditingController(text: meeting?.timezone ?? 'UTC'),
      'Source ID': TextEditingController(text: newId()),
      'Revision': TextEditingController(text: '1'),
      'Correction reason (required for revision > 1)': TextEditingController(),
      'Transcript text': TextEditingController(),
    };
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _readFile() async {
    setState(() {
      readingFile = true;
      error = null;
    });
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'UTF-8 transcript', extensions: ['txt']),
        ],
      );
      if (file == null || !mounted) return;
      final text = await readTranscript(file.openRead());
      if (mounted) fields['Transcript text']!.text = text;
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not read the transcript file.');
      }
    } finally {
      if (mounted) setState(() => readingFile = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      title: const Text('Import transcript text'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Supply explicit meeting and source identities. Corrections reuse the source ID and increment its revision; meeting metadata is immutable. No timestamps or speaker identities are inferred. Paste text or open a UTF-8 .txt file up to $transcriptSizeLabel.',
              ),
              const SizedBox(height: 12),
              for (final entry in fields.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: entry.value,
                    enabled: !saving && !readingFile,
                    minLines: entry.key == 'Transcript text' ? 6 : 1,
                    maxLines: entry.key == 'Transcript text' ? 10 : 1,
                    decoration: InputDecoration(labelText: entry.key),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: saving || readingFile ? null : _readFile,
                icon: const Icon(Icons.file_open),
                label: Text(readingFile ? 'Reading…' : 'Read .txt file'),
              ),
              if (error != null)
                Text(error!, style: const TextStyle(color: Colors.red)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving || readingFile
              ? null
              : () async {
                  setState(() {
                    saving = true;
                    error = null;
                  });
                  try {
                    String value(String name) => fields[name]!.text.trim();
                    final timestamp = value(
                      'Started at (ISO 8601, with Z or offset)',
                    );
                    if (!RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(timestamp)) {
                      throw ArgumentError('Include Z or a UTC offset.');
                    }
                    await controller.importTranscript(
                      meeting: Meeting(
                        id: value('Meeting ID'),
                        title: value('Meeting title'),
                        startedAt: DateTime.parse(timestamp).toUtc(),
                        timezone: value('Timezone label'),
                      ),
                      sourceId: value('Source ID'),
                      revision: int.parse(value('Revision')),
                      text: fields['Transcript text']!.text,
                      reason: value(
                        'Correction reason (required for revision > 1)',
                      ),
                    );
                    if (context.mounted) Navigator.pop(context, true);
                  } catch (e) {
                    if (!mounted) return;
                    setState(() {
                      saving = false;
                      error = e is ArgumentError
                          ? e.message.toString()
                          : e is MemoryException
                          ? 'Import rejected: ${e.code}. Check identities, revision and metadata.'
                          : 'Import failed. Check fields and local disk.';
                    });
                  }
                },
          child: Text(saving ? 'Saving…' : 'Import'),
        ),
      ],
    ),
  );
}

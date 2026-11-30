import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:agp_agent/agp_agent.dart'
    show AnswerPresentationRow, NoteCitation;
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'desktop_answer_surface.dart';
import 'desktop_settings_page.dart';
import 'desktop_capture.dart';
import 'desktop_capture_host.dart';
import 'desktop_capture_panel.dart';
import 'desktop_controller.dart';
import 'desktop_evidence.dart';
import 'desktop_heads_up.dart';
import 'desktop_heads_up_dialog.dart';
import 'desktop_meeting_records.dart';
import 'desktop_meeting_picker.dart';
import 'desktop_note_suggestion_dialog.dart';
import 'desktop_notes.dart';
import 'desktop_workspace.dart';
import 'desktop_notes_actions.dart';
import 'desktop_notes_dialog.dart';

import 'desktop_personal_memory_dialog.dart' show showPersonalReplyEvidence;
import 'desktop_provider_profiles.dart';
import 'desktop_transcription_controller.dart';
import 'desktop_speech_dialog.dart';
import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart' show SpeechCloud;
import 'desktop_speech_run.dart';
import 'desktop_transcription_engines.dart';
import 'meeting_account_dialog.dart';
import 'transcript_limits.dart';

Future<void> main() => launchDesktop();

Future<void> launchDesktop({SpeechCloud? speechCloud}) async {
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
    for (final id in controller.deletedMeetings) {
      try {
        await capture?.deleteMeetingAudio(id);
      } catch (_) {
        controller.reportMeetingCleanupPending();
      }
    }
    final speech = DesktopSpeechProfiles(
      controller.directory,
      cloud: speechCloud,
    );
    await speech.load();
    await speech.migrateCredentials(controller);
    runApp(AgpApp(controller: controller, capture: capture, speech: speech));
  } catch (_) {
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: workspaceTheme(Brightness.light),
        darkTheme: workspaceTheme(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Builder(
                  builder: (context) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.folder_off_outlined, size: 32),
                      const SizedBox(height: 16),
                      Text(
                        'Workspace unavailable',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      const SelectableText(
                        'Close any other AGP window and reopen the app. If this continues, check disk space and permissions for your local workspace. Existing data was not reset.',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AgpApp extends StatelessWidget {
  const AgpApp({
    super.key,
    required this.controller,
    this.capture,
    this.speech,
    this.headsUp,
    this.onCalendarDraft,
  });
  final DesktopController controller;
  final DesktopCaptureHost? capture;
  final DesktopSpeechProfiles? speech;
  final DesktopHeadsUp? headsUp;
  final CalendarDraftHandoff? onCalendarDraft;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'AGP',
    debugShowCheckedModeBanner: false,
    theme: workspaceTheme(Brightness.light),
    darkTheme: workspaceTheme(Brightness.dark),
    home: DesktopShell(
      controller: controller,
      capture: capture,
      speech: speech,
      headsUp: headsUp,
      onCalendarDraft: onCalendarDraft,
    ),
  );
}

class DesktopShell extends StatefulWidget {
  const DesktopShell({
    super.key,
    required this.controller,
    this.capture,
    this.speech,
    this.headsUp,
    this.onCalendarDraft,
  });
  final DesktopController controller;
  final DesktopCaptureHost? capture;
  final DesktopSpeechProfiles? speech;
  final DesktopHeadsUp? headsUp;
  final CalendarDraftHandoff? onCalendarDraft;
  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell>
    with WidgetsBindingObserver {
  final question = TextEditingController();
  final _questionFocus = FocusNode();
  var _bookmarksOnly = false;
  static const _conversationPage = 40;
  int _visibleTurnCount = _conversationPage;
  List<String>? _readingTimeline;
  final _bookmarksScroll = ScrollController();
  String? _activeCapture;
  Future<MediaCatalog?>? _recordedAudio;
  String? _recordedAudioFor;
  EvidencePreview? _evidence;
  final search = TextEditingController();
  final _chatScroll = ScrollController();
  bool _showMeetings = false;
  bool _settingsOpen = false;
  bool _settingsVisited = false;
  final _settingsKey = GlobalKey<DesktopSettingsPageState>();
  void _navigate(bool meetings) => setState(() {
    _settingsOpen = false;
    _showMeetings = meetings;
    if (meetings) _evidence = null;
  });
  void _openSettings() => setState(() {
    _settingsOpen = true;
    _settingsVisited = true;
    _evidence = null;
  });

  List<SourceSnapshot>? hits;
  Future<AppExitResponse>? _exitAttempt;
  DesktopTranscriptionController? _transcription;
  DesktopSpeechRun? _speech;
  late final DesktopHeadsUp _headsUp;
  bool _headsUpReviewOpen = false;
  DesktopController get c => widget.controller;
  final _seenNoteSuggestions = <String>{};
  Set<NoteLink> _overlaySuggestions = {};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _chatScroll.addListener(_pageConversation);
    c.noteSuggestions.addListener(_onNoteSuggestions);
    _headsUp =
        widget.headsUp ??
        DesktopHeadsUp(c.directory, connection: () => c.headsUpProvider);
    for (final id in c.deletedMeetings) {
      try {
        _headsUp.deleteMeeting(id);
      } catch (_) {
        c.reportMeetingCleanupPending();
      }
    }
    _headsUp.addListener(_refreshHeadsUpOverlay);
    c.addListener(_headsUp.providerChanged);
    if (widget.capture case final capture?) {
      capture.controls.onReviewHeadsUp = (meeting) {
        if (capture.activeMeetingId == meeting) {
          unawaited(_openHeadsUp(meeting));
        }
      };
      capture.onSubmitNote = c.noteSuggestions.submitted;
      capture.noteSuggestionStatus = c.noteSuggestions.status;
      capture.onReviewNote = (link) {
        if (mounted) {
          unawaited(showNoteSuggestion(context, c.noteSuggestions, link));
        }
      };
      _transcription = DesktopTranscriptionController(
        memory: c.memory,
        mediaRoot: capture.mediaRoot,
        inspectMedia: capture.inspectMedia,
        engines: DesktopTranscriptionRegistry([whisperCppEngine()]),
        runSourceBatch: c.withFinalizedSourceBatch,
        onWindowSaved: c.recordSavedTranscriptWindow,
      );
      final profiles = widget.speech ?? DesktopSpeechProfiles(c.directory);
      profiles.bindConnections(c);
      capture.speech = _speech = DesktopSpeechRun(
        profiles: profiles,
        memory: c.memory,
        mediaRoot: capture.mediaRoot,
        inspectMedia: capture.inspectMedia,
        save: c.withFinalizedSourceBatch,
        onFinalizedTurns: _headsUp.acceptFinalizedTurns,
        onRecordingState: c.notes.setTranscriptionState,
        onSaved: (id, firstSource, focus) async {
          if (firstSource != null) {
            await c.recordSavedTranscriptWindow(firstSource, 1);
          }
          await _openSavedTranscript(id, focus: focus);
        },
      );
      capture.addListener(_captureChanged);
      capture.controls.addListener(_captureChanged);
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
      await _speech?.wait();
      await _headsUp.drain();
      await capture.close();
    }
    await c.close();
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.noteSuggestions.removeListener(_onNoteSuggestions);
    c.removeListener(_headsUp.providerChanged);
    _headsUp.removeListener(_refreshHeadsUpOverlay);
    if (widget.headsUp == null) _headsUp.dispose();
    widget.capture?.removeListener(_captureChanged);
    widget.capture?.controls.removeListener(_captureChanged);
    widget.capture?.controls.onReviewHeadsUp = null;
    widget.capture?.onReviewNote = null;
    widget.capture?.onSubmitNote = null;
    widget.capture?.noteSuggestionStatus = null;
    widget.capture?.speech = null;
    _speech?.profiles.bindConnections(null);
    _speech?.dispose();
    _transcription?.dispose();
    question.dispose();
    _questionFocus.dispose();
    search.dispose();
    _chatScroll.dispose();
    _bookmarksScroll.dispose();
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
          ? 'Transcript action rejected (${e.code}). Reopen the current transcript.'
          : 'Could not complete the action. Check local data and try again.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _openNotes({String? meetingId, String? noteId, String? title}) {
    final source = c.selectedSource?.input;
    final passage =
        meetingId != null &&
            source != null &&
            source.meetingId == meetingId &&
            source.kind == SourceKind.transcript &&
            source.finalized &&
            source.content.length <= 720
        ? SourceRef(
            sourceId: source.sourceId,
            revision: source.revision,
            startUtf16: 0,
            endUtf16: source.content.length,
          )
        : null;
    return showMeetingNotes(
      context,
      c.notes,
      memory: c.memory,
      meetingId: meetingId,
      noteId: noteId,
      title: title,
      suggestions: c.noteSuggestions,
      markNow: widget.capture?.markNow,
      selectedPassage: passage,
    );
  }

  void _onNoteSuggestions() {
    if (!mounted) return;
    final links = c.noteSuggestions.readyLinks.toSet();
    if (links.length != _overlaySuggestions.length ||
        !links.containsAll(_overlaySuggestions)) {
      _overlaySuggestions = links;
      if (widget.capture case final capture?) {
        unawaited(capture.controls.refreshOverlayNotes());
      }
    }
    for (final link in links) {
      final proposal = c.noteSuggestions.ready(link);
      if (proposal == null ||
          !_seenNoteSuggestions.add(proposal.original.revision)) {
        continue;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || c.noteSuggestions.ready(link) == null) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Note suggestion ready'),
            action: SnackBarAction(
              label: 'Review',
              onPressed: () =>
                  showNoteSuggestion(context, c.noteSuggestions, link),
            ),
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([c, _speech, _transcription]),
    builder: (context, _) => Scaffold(
      body: SafeArea(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(
              LogicalKeyboardKey.digit1,
              control: true,
            ): () =>
                _navigate(false),
            const SingleActivator(
              LogicalKeyboardKey.digit2,
              control: true,
            ): () =>
                _navigate(true),
            const SingleActivator(LogicalKeyboardKey.comma, control: true):
                _openSettings,
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
              _navigate(false);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _questionFocus.requestFocus();
              });
            },
            if (_evidence != null && !_settingsOpen)
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  setState(() => _evidence = null),
            if (_settingsOpen) ...{
              for (final shortcut in [
                const SingleActivator(LogicalKeyboardKey.escape),
                const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true),
              ])
                shortcut: () => _settingsKey.currentState?.back(),
            },
          },
          child: Focus(
            autofocus: true,
            skipTraversal: true,
            child: WorkspaceFrame(
              library: _showMeetings,
              navigate: _navigate,
              settingsSelected: _settingsOpen,
              settings: _openSettings,
              importText: c.busy ? null : _import,
              record: widget.capture == null
                  ? null
                  : _recordButton(widget.capture!),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Visibility(
                    visible: !_settingsOpen && !_showMeetings,
                    maintainState: true,
                    child: _chat(),
                  ),
                  if (!_settingsOpen && _showMeetings) _meetings(),
                  if (_settingsVisited)
                    Visibility(
                      visible: _settingsOpen,
                      maintainState: true,
                      child: DesktopSettingsPage(
                        key: _settingsKey,
                        controller: c,
                        profiles: _speech?.profiles,
                        capture: widget.capture,
                        headsUpSetting: _headsUpSetting(),
                        leave: () => setState(() => _settingsOpen = false),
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

  void _refreshHeadsUpOverlay() {
    final capture = widget.capture;
    final meeting = capture?.activeMeetingId;
    if (capture == null || meeting == null || _exitAttempt != null) return;
    final count = _headsUp.count(meeting);
    unawaited(capture.controls.refreshOverlayHeadsUp(meeting, count));
  }

  Future<void> _openHeadsUp([String? meetingId]) async {
    if (!mounted || _exitAttempt != null || _headsUpReviewOpen) return;
    _headsUpReviewOpen = true;
    try {
      await showHeadsUp(
        context,
        _headsUp,
        meetingId: meetingId,
        onCalendarDraft: widget.onCalendarDraft,
        integrations: c.integrations,
      );
    } finally {
      _headsUpReviewOpen = false;
    }
  }

  Widget _recordButton(DesktopCaptureHost capture) => ListenableBuilder(
    listenable: Listenable.merge([capture.controls, _headsUp]),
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
          controls.canStart &&
                  controls.offer == null &&
                  controls.captureError == null
              ? controls.startManual
              : () => _showCapture(capture),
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
      final meeting = capture.activeMeetingId;
      final count = meeting == null ? 0 : _headsUp.count(meeting);
      final colors = Theme.of(context).colorScheme;
      final active = controls.state == DesktopCaptureState.recording;
      final style = FilledButton.styleFrom(
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        backgroundColor: active
            ? colors.errorContainer
            : colors.secondaryContainer,
        foregroundColor: active
            ? colors.onErrorContainer
            : colors.onSecondaryContainer,
      );
      if (count == 0) {
        return FilledButton.icon(
          onPressed: action,
          style: style,
          icon: Icon(icon, size: 19),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
      }
      final record = FilledButton(
        onPressed: action,
        style: style,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
      return Row(
        children: [
          Expanded(child: record),
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Review meeting heads-up ($count)',
            onPressed: () => _openHeadsUp(meeting),
            icon: Badge(
              label: Text('$count'),
              child: const Icon(Icons.flag_outlined),
            ),
          ),
        ],
      );
    },
  );

  void _captureChanged() {
    if (!mounted || _exitAttempt != null) return;
    final capture = widget.capture!;
    final current = capture.activeMeetingId;
    final ended = current == null ? _activeCapture : null;
    if (current == _activeCapture) return;
    setState(() {
      _activeCapture = current;
      _recordedAudioFor = null;
    });
    if (ended != null) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            capture.lastSaved == null
                ? 'Recording ended. Review the meeting for details.'
                : 'Recording saved in Meetings.',
          ),
          action: SnackBarAction(
            label: 'Open meeting',
            onPressed: () => act(() async {
              final meeting = _libraryMeetings.firstWhere((m) => m.id == ended);
              await c.selectMeeting(meeting);
              if (mounted) _navigate(true);
            }),
          ),
        ),
      );
    }
  }

  List<Meeting> get _libraryMeetings {
    final meetings = {for (final meeting in c.meetings) meeting.id: meeting};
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
    if (_speech?.jobRecording == id) return 'Transcribing';
    return switch (c.notes.transcriptionState(id)) {
      RecordingTranscription.complete => 'Transcript ready',
      RecordingTranscription.running ||
      RecordingTranscription.retry => 'Transcription needs retry',
      null => 'Recording saved',
    };
  }

  void _openTranscription([String? id]) {
    showSpeechBatch(
      context,
      _speech!,
      _transcription!,
      captureId: id,
      onSettings: _openConnections,
      onLegacySaved: _openSavedTranscript,
    );
  }

  Widget _meetingAudio(Meeting meeting) {
    final capture = widget.capture;
    final status = _recordingState(meeting.id);
    if (capture == null || status == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([capture.controls, _speech, _transcription]),
      builder: (context, _) {
        final active = capture.activeMeetingId != null;
        if (!active &&
            _recordedAudioFor != meeting.id &&
            capture.canConfigure) {
          _recordedAudioFor = meeting.id;
          _recordedAudio = Future<MediaCatalog?>.microtask(
            capture.inspectMedia,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Recording audio',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(_recordingState(meeting.id) ?? status),
            if (active)
              Text(
                meeting.id == capture.activeMeetingId
                    ? 'Audio will be available after the recording ends.'
                    : 'Finish the current recording to open saved audio.',
              )
            else if (_recordedAudioFor == meeting.id)
              FutureBuilder<MediaCatalog?>(
                future: _recordedAudio,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Text('Checking saved audio…');
                  }
                  if (snapshot.hasError) {
                    return TextButton(
                      onPressed: () => setState(() => _recordedAudioFor = null),
                      child: const Text('Retry audio lookup'),
                    );
                  }
                  final entries =
                      snapshot.data?.segments
                          .where(
                            (entry) =>
                                entry.spec.sessionId == meeting.id &&
                                entry.isPlayable &&
                                (entry.frames ?? 0) > 0,
                          )
                          .toList() ??
                      <RecoveryEntry>[];
                  if (entries.isEmpty) {
                    return const Text('No saved audio is available.');
                  }
                  final busy = _speech!.busy || _transcription!.isRunning;
                  return Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        onPressed: () => _showMeetingAudio(capture, entries),
                        icon: const Icon(Icons.headphones_outlined),
                        label: Text('Open audio (${entries.length})'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: busy
                            ? null
                            : () => _openTranscription(meeting.id),
                        icon: const Icon(Icons.subtitles_outlined),
                        label: Text(
                          c.notes.transcriptionState(meeting.id) ==
                                  RecordingTranscription.retry
                              ? 'Retry transcription'
                              : 'Transcribe',
                        ),
                      ),
                    ],
                  );
                },
              ),
            const SizedBox(height: 14),
          ],
        );
      },
    );
  }

  Future<void> _showMeetingAudio(
    DesktopCaptureHost capture,
    List<RecoveryEntry> entries,
  ) => showDialog<void>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Saved audio'),
      children: [
        for (final (index, entry) in entries.indexed)
          SimpleDialogOption(
            child: Text('${entry.spec.trackId} · WAV ${index + 1}'),
            onPressed: () => act(() async {
              final root = await capture.mediaRoot.resolveSymbolicLinks();
              final file = await File(p.join(root, entry.spec.relativePath))
                  .resolveSymbolicLinks();
              if (!p.isWithin(root, file)) {
                throw StateError('Audio unavailable');
              }
              final result = await Process.run('xdg-open', [
                Uri.file(file).toString(),
              ]);
              if (result.exitCode != 0) {
                throw ArgumentError(
                  'Could not open this WAV in your audio player.',
                );
              }
            }),
          ),
      ],
    ),
  );

  Future<void> _import() async {
    final imported = await importDialog(context, c);
    if (imported == true && mounted) {
      setState(() {
        hits = null;
        _settingsOpen = false;
        _showMeetings = true;
      });
    }
  }

  Future<void> _showCapture(DesktopCaptureHost capture) => showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      alignment: Alignment.topRight,
      insetPadding: const EdgeInsets.fromLTRB(12, 57, 12, 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 454),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 6, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Record a meeting',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 15),
                child: DesktopCapturePanel(
                  controller: capture.controls,
                  host: capture,
                  headsUpSetting: _headsUpSetting(),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _headsUpSetting() => ListenableBuilder(
    listenable: Listenable.merge([_headsUp, c]),
    builder: (_, _) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Live heads-up'),
      subtitle: Text(
        c.headsUpProvider == null
            ? 'Connect a chat model to check finalized speaker turns.'
            : 'Sends finalized speaker turns to ${c.headsUpProvider!.modelId} during live transcription.',
      ),
      value: _headsUp.enabled,
      onChanged: (value) => act(() async => _headsUp.setEnabled(value)),
    ),
  );

  Future<void> _findTranscripts() => act(() async {
    final text = search.text.trim();
    final found = text.isEmpty
        ? null
        : await c.memory.findSources(text, limit: 100);
    if (mounted) setState(() => hits = found);
  });

  Future<void> _openSavedTranscript(String id, {bool focus = true}) async {
    if (!mounted || _exitAttempt != null) return;
    await c.refresh();
    final meeting = c.meetings.where((meeting) => meeting.id == id).firstOrNull;
    if (meeting != null && (focus || c.selectedMeeting?.id == id)) {
      await c.selectMeeting(meeting);
    }
    if (mounted) setState(() => hits = null);
  }

  Widget _meetings() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final meeting = c.selectedMeeting;
    final meetings = _libraryMeetings;
    final rows = hits ?? (c.sources.toList()..sort(_compareTranscriptSources));
    final selected = c.selectedSource;
    bool isSelected(SourceSnapshot row) =>
        selected?.input.sourceId == row.input.sourceId &&
        selected?.input.revision == row.input.revision;

    final transcriptSearch = TextField(
      controller: search,
      decoration: InputDecoration(
        labelText: 'Find exact words across transcripts',
        prefixIcon: const Icon(Icons.search, size: 18),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hits != null)
              IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  search.clear();
                  setState(() => hits = null);
                },
              ),
            IconButton(
              tooltip: 'Search transcripts',
              icon: const Icon(Icons.arrow_forward, size: 18),
              onPressed: _findTranscripts,
            ),
          ],
        ),
      ),
      onSubmitted: (_) => _findTranscripts(),
    );
    Future<void> choose(Meeting value) => act(() async {
      await c.selectMeeting(value);
      if (mounted) {
        search.clear();
        setState(() => hits = null);
      }
    });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 17, 24, 6),
          child: Text('Meetings library', style: theme.textTheme.headlineSmall),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Wrap(
            spacing: 8,
            children: [
              if (widget.capture case final capture?) ...[
                TextButton.icon(
                  onPressed: _openNotes,
                  icon: const Icon(Icons.notes_outlined),
                  label: const Text('Recording notes'),
                ),
                DesktopMeetingRecordsButton(
                  workspace: c.directory,
                  inspectMedia: capture.inspectMedia,
                ),
                if (_transcription != null)
                  ListenableBuilder(
                    listenable: Listenable.merge([capture, capture.controls]),
                    builder: (context, _) => TextButton.icon(
                      onPressed: c.busy || !capture.canConfigure
                          ? null
                          : () => _openTranscription(),
                      icon: const Icon(Icons.subtitles_outlined),
                      label: const Text('Transcribe'),
                    ),
                  ),
              ],
              TextButton.icon(
                onPressed: _openHeadsUp,
                icon: const Icon(Icons.flag_outlined),
                label: const Text('Meeting heads-up'),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (context, size) {
              final split = size.maxWidth >= 850 && meetings.isNotEmpty;
              final picker = meetings.isEmpty
                  ? null
                  : MeetingPicker(
                      meetings: meetings,
                      status: _recordingState,
                      selected: meeting,
                      onSelected: choose,
                      inline: split,
                    );
              final detail = CustomScrollView(
                key: ValueKey(('meeting-transcript', meeting?.id)),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      split ? 28 : 16,
                      18,
                      split ? 28 : 16,
                      8,
                    ),
                    sliver: SliverList.list(
                      children: [
                        if (!split && picker != null) ...[
                          picker,
                          const SizedBox(height: 16),
                        ],
                        if (meeting != null) ...[
                          Text(
                            meetingDisplayTitle(context, meeting),
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${MaterialLocalizations.of(context).formatFullDate(meeting.startedAt.toLocal())}  /  ${meeting.timezone}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 4,
                            children: [
                              TextButton.icon(
                                onPressed: () => _openNotes(
                                  meetingId: meeting.id,
                                  title: meeting.title,
                                ),
                                icon: const Icon(
                                  Icons.notes_outlined,
                                  size: 17,
                                ),
                                label: const Text('Meeting notes'),
                              ),
                              TextButton.icon(
                                onPressed: c.busy
                                    ? null
                                    : () => showMeetingAccount(
                                        context,
                                        c,
                                        meeting,
                                      ),
                                icon: const Icon(
                                  Icons.fact_check_outlined,
                                  size: 17,
                                ),
                                label: const Text('Meeting account'),
                              ),
                              ListenableBuilder(
                                listenable: Listenable.merge([
                                  widget.capture?.controls,
                                  widget.capture,
                                ]),
                                builder: (context, _) => TextButton.icon(
                                  onPressed:
                                      c.deletingMeeting ||
                                          c.changingProvider ||
                                          widget.capture?.canConfigure == false
                                      ? null
                                      : () => _deleteMeeting(meeting),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 17,
                                  ),
                                  label: const Text('Delete meeting'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _meetingAudio(meeting),
                        ],
                        if (c.meetingDeletionError case final message?)
                          Semantics(liveRegion: true, child: Text(message)),
                        if (c.deletingMeeting) const LinearProgressIndicator(),
                        transcriptSearch,
                        const SizedBox(height: 18),
                        if (meetings.isEmpty) ...[
                          const Text(
                            'Import a transcript or add an example to explore the library.',
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: c.busy
                                  ? null
                                  : () => act(c.seedSynthetic),
                              child: const Text('Add synthetic example'),
                            ),
                          ),
                        ],
                        if (hits != null)
                          Text(
                            '${rows.length} transcript matches (up to 100)',
                            style: theme.textTheme.titleMedium,
                          )
                        else if (rows.isNotEmpty)
                          Text(
                            'Transcript',
                            style: theme.textTheme.titleMedium,
                          ),
                        if (hits == null &&
                            selected != null &&
                            !rows.any(isSelected))
                          _transcriptExcerpt(selected),
                      ],
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      split ? 28 : 16,
                      0,
                      split ? 28 : 16,
                      24,
                    ),
                    sliver: SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        final source = row.input;
                        final active = isSelected(row);
                        final speech = speechSource(source);
                        final label =
                            speech?.time ??
                            MaterialLocalizations.of(context)
                                .formatMediumDate(source.recordedAt.toLocal());
                        final title = speech == null
                            ? (isGeneratedTranscript(source)
                                  ? 'Generated transcript'
                                  : 'Imported transcript')
                            : '${speech.speaker} · ${speech.route}';
                        return TimelineLane(
                          label: label,
                          active: active,
                          first: index == 0,
                          last: index == rows.length - 1,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Semantics(
                                selected: active,
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    alignment: Alignment.centerLeft,
                                    foregroundColor: colors.onSurface,
                                  ),
                                  onPressed: () => act(
                                    () => c.inspectCitation(
                                      SourceRef(
                                        sourceId: source.sourceId,
                                        revision: source.revision,
                                      ),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        title,
                                        style: theme.textTheme.titleSmall,
                                      ),
                                      if (!active)
                                        Text(
                                          source.content.replaceAll('\n', ' '),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              if (active)
                                _transcriptExcerpt(row, editable: true)
                              else
                                _transcriptActions(source),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              );
              return split
                  ? Row(
                      children: [
                        SizedBox(width: 262, child: picker!),
                        const VerticalDivider(width: 1),
                        Expanded(child: detail),
                      ],
                    )
                  : detail;
            },
          ),
        ),
      ],
    );
  }

  int _compareTranscriptSources(SourceSnapshot a, SourceSnapshot b) {
    final left = a.input;
    final right = b.input;
    final date = left.recordedAt.compareTo(right.recordedAt);
    if (date != 0) return date;

    // Each track and epoch has its own clock. Compare offsets only after
    // grouping spans from the same clock together.
    String clock(SourceInput source) => speechSource(source) == null
        ? ''
        : source.sourceId.split('/').take(4).join('/');
    final clockOrder = clock(left).compareTo(clock(right));
    if (clockOrder != 0) return clockOrder;
    final position = (left.startMs ?? 0).compareTo(right.startMs ?? 0);
    return position == 0 ? left.sourceId.compareTo(right.sourceId) : position;
  }

  Widget _transcriptExcerpt(
    SourceSnapshot selected, {
    bool editable = false,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 4, 0, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SelectionArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(selected.input.content, style: const TextStyle(height: 1.6)),
            ],
          ),
        ),
        if (editable) _transcriptActions(selected.input),
        ExpansionTile(
          title: const Text('Transcript details'),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          childrenPadding: const EdgeInsets.only(bottom: 12),
          children: [
            SelectableText(
              '${selected.input.sourceId} / revision ${selected.input.revision}\n'
              'Meeting: ${selected.input.meetingId}\n'
              'Recorded: ${selected.input.recordedAt.toIso8601String()}\n'
              'Speaker identity: ${selected.input.speakerPersonId ?? 'unassigned'}',
            ),
            if (c.selectedMeeting?.id == selected.input.meetingId)
              Text('Timezone: ${c.selectedMeeting!.timezone}'),
            if (selected.input case SourceInput(:final startMs?, :final endMs?))
              Text(
                '${startMs / 1000}–${endMs / 1000} s'
                '${selected.input.sourceId.startsWith('asr/') ? ' on the saved track epoch' : ''}',
              ),
            if (selected.input.reason case final reason?)
              Text('Correction: $reason'),
          ],
        ),
      ],
    ),
  );

  Widget _transcriptActions(SourceInput source) => Wrap(
    spacing: 8,
    children: [
      TextButton.icon(
        onPressed: c.busy ? null : () => _editTranscript(source),
        icon: const Icon(Icons.edit_outlined, size: 16),
        label: const Text('Edit text'),
      ),
      TextButton.icon(
        onPressed: c.busy ? null : () => _deleteTranscript(source),
        icon: const Icon(Icons.delete_outline, size: 16),
        label: const Text('Delete text'),
      ),
    ],
  );

  Future<void> _deleteMeeting(Meeting meeting) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Permanently delete meeting?'),
        content: Text(
          'Delete “${meetingDisplayTitle(context, meeting)}” and its saved audio, transcript revisions, notes, and derived meeting summaries. '
          'Citations to these records will stop opening. Your chat and other meetings are kept. '
          'Audio assigned to another meeting in the recording organizer stays there.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete meeting'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final capture = widget.capture;
    if (capture != null && !capture.canConfigure) return;
    _speech?.stopMeeting(meeting.id);
    _transcription?.stopMeeting(meeting.id);
    await act(() async {
      await c.deleteMeeting(
        meeting.id,
        cleanUp: () async {
          _headsUp.deleteMeeting(meeting.id);
          if (_speech?.jobRecording == meeting.id) await _speech?.wait();
          await capture?.deleteMeetingAudio(meeting.id);
        },
      );
      if (!mounted) return;
      setState(() {
        hits = null;
        _evidence = null;
      });
    });
  }

  Future<void> _editTranscript(SourceInput source) async {
    final result = await showDialog<({String text, String reason})>(
      context: context,
      builder: (_) => _EditTranscript(source),
    );
    if (result == null || !mounted) return;
    await act(() async {
      await c.changeTranscript(
        source,
        text: result.text,
        reason: result.reason,
      );
      if (hits != null && mounted) await _findTranscripts();
    });
  }

  Future<void> _deleteTranscript(SourceInput source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete transcript text?'),
        content: const Text(
          'This removes this text and its earlier revisions from the archive. '
          'Citations to it will no longer open. Saved audio and notes stay available. '
          'The meeting account will need repair if it used this text.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete text'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await act(() async {
      await c.changeTranscript(source);
      if (hits != null && mounted) await _findTranscripts();
    });
  }

  void _send() {
    final text = question.text;
    if (!c.canSend(text)) return;
    question.clear();
    setState(() {
      _bookmarksOnly = false;
      _readingTimeline = null;
      _evidence = null;
    });
    if (_chatScroll.hasClients) _chatScroll.jumpTo(0);
    unawaited(
      act(
        () => c.ask(text, activeRecordingId: widget.capture?.activeMeetingId),
      ),
    );
  }

  static const _deskWidth = 1100;

  ValueChanged<EvidencePreview>? get _presentCitation =>
      MediaQuery.sizeOf(context).width < _deskWidth
      ? null
      : (preview) {
          if (!_settingsOpen && !_showMeetings) {
            setState(() => _evidence = preview);
          }
        };

  String _timelineId(Object item) => switch (item) {
    SavedTurn(:final runId) => 'turn/$runId',
    _RecordingEvents(:final id) => 'recording/$id',
    _ => throw StateError('Unknown conversation item'),
  };

  List<Object> _conversationItems() {
    final groups = <String, _RecordingEvents>{};
    final items = <Object>[];
    for (final item in c.timeline) {
      if (item is MeetingActivity) {
        final group = groups.putIfAbsent(item.meetingId, () {
          final group = _RecordingEvents(item.meetingId, []);
          items.add(group);
          return group;
        });
        group.events.add(item);
      } else {
        items.add(item);
      }
    }
    return items;
  }

  void _pageConversation() {
    if (!mounted || _bookmarksOnly || !_chatScroll.hasClients) return;
    final position = _chatScroll.position;
    if (!position.hasContentDimensions) return;
    final offset = position.pixels;
    if (offset > 64 && _readingTimeline == null) {
      setState(
        () => _readingTimeline = _conversationItems().map(_timelineId).toList(),
      );
    } else if (offset <= 16 && _readingTimeline != null) {
      setState(() => _readingTimeline = null);
    }
    if (position.maxScrollExtent - offset < 160 &&
        _visibleTurnCount < c.turns.length) {
      setState(() => _visibleTurnCount += _conversationPage);
    }
  }

  Widget _chat() {
    final bookmarks = c.turns.where((turn) => turn.bookmarked).toList();
    final all = _conversationItems();
    final identities = _readingTimeline?.toSet();
    final visible = identities == null
        ? all
        : all.where((item) => identities.contains(_timelineId(item))).toList();
    int past = 0;
    final items = _bookmarksOnly
        ? bookmarks.reversed.toList()
        : visible.reversed.takeWhile((item) {
            if (item is SavedTurn) past++;
            return past <= _visibleTurnCount;
          }).toList();
    return LayoutBuilder(
      builder: (context, size) {
        final desk = size.maxWidth >= _deskWidth;
        return Row(
          children: [
            Expanded(child: _chatContent(items, bookmarks.length, desk: desk)),
            if (desk && _evidence != null) ...[
              const VerticalDivider(width: 1),
              SizedBox(width: 310, child: _chatInspector()),
            ],
          ],
        );
      },
    );
  }

  Widget _chatInspector() {
    final theme = Theme.of(context);
    final preview = _evidence!;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            dense: true,
            title: Text(
              'Transcript evidence',
              style: theme.textTheme.titleMedium,
            ),
            trailing: IconButton(
              tooltip: 'Close evidence',
              onPressed: () => setState(() => _evidence = null),
              icon: const Icon(Icons.close, size: 18),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                EvidenceExcerptView(preview),
                if (preview.save != null) ...[
                  const SizedBox(height: 16),
                  const Text(assistantNoteExplanation),
                  TextButton.icon(
                    onPressed: () => saveEvidenceNote(context, preview, () {}),
                    icon: const Icon(Icons.note_add_outlined),
                    label: const Text(saveAssistantNoteLabel),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chatContent(
    List<Object> items,
    int bookmarkCount, {
    required bool desk,
  }) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 780),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _bookmarksOnly ? 'Saved answers' : 'Conversation',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (!_bookmarksOnly && _readingTimeline != null)
                    TextButton.icon(
                      onPressed: () {
                        _chatScroll.jumpTo(0);
                        setState(() => _readingTimeline = null);
                      },
                      icon: const Icon(Icons.arrow_downward, size: 16),
                      label: const Text('Latest'),
                    ),
                  if (_evidence case final preview? when !desk)
                    IconButton(
                      tooltip: 'Transcript evidence',
                      onPressed: () => showEvidenceDialog(context, preview),
                      icon: const Icon(Icons.source_outlined, size: 17),
                    ),
                  if (bookmarkCount > 0 || _bookmarksOnly)
                    Semantics(
                      selected: _bookmarksOnly,
                      child: TextButton.icon(
                        icon: Icon(
                          _bookmarksOnly
                              ? Icons.bookmark
                              : Icons.bookmark_border,
                          size: 17,
                        ),
                        label: Text('Bookmarks ($bookmarkCount)'),
                        onPressed: () {
                          setState(() {
                            _bookmarksOnly = !_bookmarksOnly;
                            _evidence = null;
                          });
                        },
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _bookmarksOnly && items.isEmpty
                  ? const Center(child: Text('No bookmarked answers'))
                  : items.isEmpty
                  ? Align(
                      alignment: const Alignment(0, -.25),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 16),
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
                                  : 'Find a decision, a follow-up, or what someone said.',
                            ),
                            const SizedBox(height: 24),
                            if (!desk && c.meetings.isNotEmpty)
                              MeetingShortcut(
                                title: (c.selectedMeeting ?? c.meetings.first)
                                    .title,
                                open: () =>
                                    setState(() => _showMeetings = true),
                              )
                            else if (!desk)
                              MeetingShortcut(
                                title: 'Add your first transcript',
                                subtitle: 'Paste meeting text or open a file',
                                open: c.busy ? null : _import,
                              ),
                          ],
                        ),
                      ),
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
                        padding: const EdgeInsets.only(top: 24, bottom: 8),
                        findChildIndexCallback: (key) {
                          final index = items.indexWhere(
                            (item) => ValueKey(_timelineId(item)) == key,
                          );
                          return index < 0 ? null : index;
                        },
                        itemCount:
                            items.length +
                            (!_bookmarksOnly &&
                                    c.turns.length > _visibleTurnCount
                                ? 1
                                : 0),
                        itemBuilder: (context, index) {
                          if (index == items.length) {
                            return Center(
                              child: TextButton(
                                onPressed: () => setState(
                                  () => _visibleTurnCount += _conversationPage,
                                ),
                                child: const Text('Load earlier messages'),
                              ),
                            );
                          }
                          final item = items[index];
                          return KeyedSubtree(
                            key: ValueKey(_timelineId(item)),
                            child: switch (item) {
                              SavedTurn() => _chatTurn(item),
                              _RecordingEvents() => _recordingActivity(item),
                              _ => throw StateError('Unknown timeline item'),
                            },
                          );
                        },
                      ),
                    ),
            ),

            if (c.recordingTimelineError case final error?) Text(error),
            if (c.error case final error?)
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (c.busy && c.turns.every((turn) => turn.status.isTerminal))
              const _TypingIndicator(),
            if (!c.busy && c.pendingOverview != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: c.providerBusy || c.configuration == null
                      ? null
                      : () => act(() => c.ask('Continue the overview')),
                  child: const Text('Continue overview'),
                ),
              ),
            _composer(),
          ],
        ),
      ),
    ),
  );

  Widget _composer() {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 18),
      child: Material(
        color: colors.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter, control: true):
                    c.canStopAnswer ? c.cancel : _send,
              },
              child: TextField(
                controller: question,
                focusNode: _questionFocus,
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
                decoration: InputDecoration(
                  enabledBorder: InputBorder.none,
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: colors.primary),
                  ),
                  filled: false,
                  contentPadding: const EdgeInsets.fromLTRB(18, 13, 18, 10),
                  hintText: 'Ask a question or follow up',
                ),
              ),
            ),
            const Divider(height: 1),
            ColoredBox(
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _modelMenu(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 104,
                      height: 44,
                      child: ListenableBuilder(
                        listenable: question,
                        builder: (context, _) {
                          final stopping = c.canStopAnswer;
                          return Tooltip(
                            message: stopping
                                ? 'Stop answer (Ctrl+Enter)'
                                : 'Send (Ctrl+Enter)',
                            child: FilledButton.icon(
                              key: const ValueKey('composer-send-stop'),
                              onPressed: stopping
                                  ? c.cancel
                                  : c.canSend(question.text)
                                  ? _send
                                  : null,
                              icon: Icon(
                                stopping ? Icons.stop : Icons.arrow_upward,
                                size: 18,
                              ),
                              label: Text(stopping ? 'Stop' : 'Send'),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _recordingActivity(_RecordingEvents group) {
    final newest = group.events.last;
    final meeting = _libraryMeetings
        .where((item) => item.id == group.id)
        .firstOrNull;
    return ExpansionTile(
      key: PageStorageKey('recording-events-${group.id}'),
      leading: const Icon(Icons.mic_none, size: 18),
      dense: true,
      title: Text(
        meeting == null
            ? 'Recording · ${formatRecordingTime(context, group.events.first.occurredAt)}'
            : meetingDisplayTitle(context, meeting),
      ),
      subtitle: Text(
        newest.kind == MeetingActivityKind.recordingStarted
            ? 'Recording started'
            : 'Recording activity',
      ),
      children: [
        for (final event in group.events)
          ListTile(
            dense: true,
            title: Text(event.recordingText!),
            subtitle: Text(formatRecordingTime(context, event.occurredAt)),
          ),
        if (meeting != null)
          TextButton(
            onPressed: () => act(() async {
              await c.selectMeeting(meeting);
              if (mounted) _navigate(true);
            }),
            child: const Text('Open meeting'),
          ),
      ],
    );
  }

  void _openConnections() {
    _openSettings();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _settingsKey.currentState?.openConnections();
    });
  }

  Widget _modelMenu() {
    final current = c.configuration;
    return PopupMenuButton<Object>(
      enabled: !c.busy && !c.changingProvider,
      position: PopupMenuPosition.under,
      tooltip: 'Choose chat model',
      onSelected: (route) {
        if (route == 'settings') {
          _openConnections();
        } else {
          final picked = route as ProviderRoute;
          if (c.connectionAuthorized(picked.connectionId)) {
            act(() => c.assignProviderRole(ProviderRole.chat, picked));
          }
        }
      },
      itemBuilder: (_) => [
        for (final route in c.readyRoutes(ProviderRole.chat))
          CheckedPopupMenuItem(
            value: route,
            checked: route == c.providerRoute(ProviderRole.chat),
            child: Text(c.routeLabel(route)),
          ),
        if (c.readyRoutes(ProviderRole.chat).isNotEmpty)
          const PopupMenuDivider(),
        PopupMenuItem(
          value: 'settings',
          child: const Text('Connection settings'),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.hub_outlined, size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                current?.modelId ?? 'Choose a model',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.expand_more, size: 16),
          ],
        ),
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
            onPressed: () => _openNotes(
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

  String _presentationSourceLabel(AnswerPresentationRow row) =>
      c.meetings
          .where((meeting) => meeting.id == row.meetingId)
          .firstOrNull
          ?.title ??
      row.source.sourceId;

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
    if (question.text.trim().isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Send or clear your draft first.')),
      );
      return;
    }
    question.text =
        'What does the meeting record say about this excerpt?\n\n“$quote”';
    question.selection = TextSelection.collapsed(offset: question.text.length);
    _questionFocus.requestFocus();
  }

  Widget? _meetingSources(SavedTurn turn, Map<String, dynamic>? answer) {
    final evidence = [
      for (final value in answer?['evidence'] as List? ?? const [])
        SourceRef.fromJson(value as Map<String, dynamic>),
    ];
    final notes = turn.noteCitations;
    final meetingText = turn.meetingNoteText;
    final count = evidence.length + notes.length;
    if (count == 0) return null;
    final colors = Theme.of(context).colorScheme;
    return TextButton.icon(
      onPressed: () => act(() async {
        final selected = await showReplySources(
          context,
          controller: c,
          evidence: evidence,
          notes: notes,
        );
        if (!mounted) return;
        switch (selected) {
          case SourceRef ref:
            await SavedEvidence(
              controller: c,
              evidence: evidence,
              act: act,
              present: _presentCitation,
              onSaveNote: meetingText == null
                  ? null
                  : (ref) => _saveCitedNote(turn, meetingText, ref),
            ).open(context, ref);
          case NoteCitation citation:
            await showSavedNoteEvidence(context, c.notes, citation);
        }
      }),
      icon: const Icon(Icons.source_outlined, size: 16),
      label: Text('Sources ($count)'),
      style: TextButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
    );
  }

  Widget? _personalSources(SavedTurn turn) {
    final preferences = turn.personalCitations;
    if (preferences.isEmpty) return null;
    return TextButton.icon(
      onPressed: () => act(
        () => showPersonalReplyEvidence(context, c.personalMemory, preferences),
      ),
      icon: const Icon(Icons.person_outline, size: 16),
      label: const Text('Preference evidence'),
    );
  }

  Widget _replyFooter(
    SavedTurn turn,
    Map<String, dynamic>? answer, {
    required bool showSources,
  }) {
    final text = answer?['text'] as String?;
    final busy = c.providerBusy;
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: text == null ? 'Copy question' : 'Copy answer',
          icon: const Icon(Icons.content_copy, size: 18),
          color: colors.onSurfaceVariant,
          onPressed: () => act(
            () => Clipboard.setData(ClipboardData(text: text ?? turn.question)),
          ),
        ),
        if (turn.status == RunStatus.succeeded)
          IconButton(
            tooltip: turn.bookmarked ? 'Remove bookmark' : 'Bookmark answer',
            isSelected: turn.bookmarked,
            icon: const Icon(Icons.bookmark_border, size: 19),
            selectedIcon: const Icon(Icons.bookmark, size: 19),
            color: turn.bookmarked ? colors.primary : colors.onSurfaceVariant,
            onPressed: busy
                ? null
                : () => act(
                    () => c.setTurnBookmarked(turn.runId, !turn.bookmarked),
                  ),
          ),
        if (showSources) ...[
          ?_meetingSources(turn, answer),
          ?_personalSources(turn),
        ],
        if (answer != null && answer['localNoteAction'] != true)
          _ReplyModel(answer: answer),
      ],
    );
  }

  Widget _chatTurn(SavedTurn turn) {
    final savedAnswer = turn.answer;
    final sections = savedAnswer?['mixedSections'];
    final mixed = switch (sections) {
      {
        'personalLabel': final String label,
        'personal': final String personal,
        'meeting': final String meeting,
      }
          when (label == 'Personal preference' ||
                  label == 'Previous personal preference') &&
              savedAnswer?['text'] ==
                  '$label — $personal\n\nMeeting records — $meeting' =>
        (label: label, personal: personal, meeting: meeting),
      _ => null,
    };
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: .86,
              child: Align(
                alignment: Alignment.centerRight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(18),
                      topRight: Radius.circular(18),
                      bottomLeft: Radius.circular(18),
                      bottomRight: Radius.circular(4),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('You', style: theme.textTheme.labelMedium),
                        const SizedBox(height: 4),
                        SelectableText(
                          turn.question,
                          style: theme.textTheme.bodyLarge,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Icon(
                Icons.notes_rounded,
                color: theme.colorScheme.primary,
                size: 19,
              ),
              const SizedBox(width: 8),
              Text('Assistant', style: theme.textTheme.titleSmall),
              const SizedBox(width: 12),
              const Expanded(child: Divider()),
            ],
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(left: 11),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(left: 15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (savedAnswer case final answer?) ...[
                      if (mixed != null) ...[
                        Text(mixed.label, style: theme.textTheme.titleSmall),
                        SelectableText(
                          mixed.personal,
                          style: theme.textTheme.bodyLarge,
                        ),
                        ?_personalSources(turn),
                        const SizedBox(height: 14),
                        Text(
                          'Meeting records',
                          style: theme.textTheme.titleSmall,
                        ),
                        SelectableText(
                          mixed.meeting,
                          style: theme.textTheme.bodyLarge,
                        ),
                        ?_meetingSources(turn, answer),
                      ] else
                        SelectableText(
                          answer['text'] as String,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            height: 1.55,
                          ),
                        ),
                      const SizedBox(height: 10),
                      if (turn.presentation case final presentation?)
                        DesktopAnswerSurface(
                          key: ValueKey(turn.runId),
                          presentation: presentation,
                          sourceLabel: _presentationSourceLabel,
                          onOpenSource: (row) => act(
                            () => SavedEvidence(
                              controller: c,
                              evidence: [row.source],
                              act: act,
                              present: _presentCitation,
                              onSaveNote: turn.meetingNoteText == null
                                  ? null
                                  : (ref) => _saveCitedNote(
                                      turn,
                                      turn.meetingNoteText!,
                                      ref,
                                    ),
                            ).open(context, row.source),
                          ),
                          onCopy: (row) => act(() async {
                            final quote = await _reopenPresentationQuote(row);
                            await Clipboard.setData(ClipboardData(text: quote));
                          }),
                          onFollowUp: (row) =>
                              act(() => _draftPresentationFollowUp(row)),
                        ),
                      if (turn.noteLinks.isNotEmpty)
                        _correctionLinks(
                          turn.noteLinks,
                          showText:
                              answer['localNoteAction'] != true ||
                              answer['showNoteText'] == true,
                        ),
                      if (answer['localNoteAction'] != true) ...[
                        if (widget.capture case final capture?)
                          if (turn.meetingNoteText case final meetingText?)
                            _markAnswerNow(capture, turn, meetingText),
                      ],
                    ] else ...[
                      if (c.notes.correctionFromTurn(turn.runId)
                          case final recovered?)
                        _correctionLinks([recovered], showText: false),
                      if (c.isInvestigationCheckIn(turn.runId)) ...[
                        const Text('Still investigating. Continue?'),
                        if (c.investigationCheckInUsage(turn.runId)
                            case final usage?)
                          Text(
                            '${usage.metered} reported tokens'
                            '${usage.estimated > 0 ? ' + ${usage.estimated} estimated tokens' : ''}',
                            style: theme.textTheme.bodySmall,
                          ),
                      ] else if (c.hasSavedWriterHandoff(turn.runId))
                        Text(
                          c.canContinueInvestigation(turn.runId)
                              ? 'The answer stopped after the investigation. '
                                    'Retrying sends one new answer request and may incur a charge.'
                              : 'The saved answer request uses a different provider route.',
                        )
                      else if (turn.status.isTerminal)
                        Text(
                          switch (turn.status) {
                            RunStatus.failed => turn.failureDescription,
                            RunStatus.cancelled => 'Answer cancelled.',
                            _ => 'The answer was interrupted.',
                          },
                          style: TextStyle(
                            color: turn.status == RunStatus.failed
                                ? theme.colorScheme.error
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        )
                      else
                        _TypingIndicator(
                          cancelling: turn.status == RunStatus.cancelRequested,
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
                          present: _presentCitation,
                          interruptedRunId: turn.runId,
                        ),
                      ],
                    ],
                    if (c.isInvestigationCheckIn(turn.runId))
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: () =>
                                act(() => c.continueInvestigation(turn.runId)),
                            child: const Text('Continue'),
                          ),
                          TextButton(
                            onPressed: () =>
                                act(() => c.discardInvestigation(turn.runId)),
                            child: const Text('Stop'),
                          ),
                        ],
                      )
                    else if (c.canContinueInvestigation(turn.runId))
                      Wrap(
                        spacing: 8,
                        children: [
                          TextButton(
                            onPressed: c.providerBusy || c.configuration == null
                                ? null
                                : () => act(
                                    () => c.continueInvestigation(turn.runId),
                                  ),
                            child: Text(
                              c.hasSavedWriterHandoff(turn.runId)
                                  ? 'Retry answer'
                                  : 'Continue investigation',
                            ),
                          ),
                          TextButton(
                            onPressed: c.providerBusy
                                ? null
                                : () => act(
                                    () => c.discardInvestigation(turn.runId),
                                  ),
                            child: const Text('Discard progress'),
                          ),
                        ],
                      ),
                    if (c.canRestartInvestigation(turn.runId))
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: c.providerBusy || c.configuration == null
                              ? null
                              : () => act(
                                  () => c.restartInvestigation(turn.runId),
                                ),
                          child: const Text('Restart investigation'),
                        ),
                      ),
                    if (turn.status.isTerminal)
                      _replyFooter(
                        turn,
                        savedAnswer,
                        showSources: mixed == null,
                      ),
                  ],
                ),
              ),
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

class _EditTranscript extends StatefulWidget {
  const _EditTranscript(this.source);
  final SourceInput source;

  @override
  State<_EditTranscript> createState() => _EditTranscriptState();
}

class _EditTranscriptState extends State<_EditTranscript> {
  late final _text = TextEditingController(text: widget.source.content);
  final _reason = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit transcript text'),
    scrollable: true,
    content: SizedBox(
      width: 640,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            autofocus: true,
            controller: _text,
            minLines: 5,
            maxLines: 12,
            decoration: const InputDecoration(labelText: 'Transcript text'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            maxLength: 500,
            decoration: const InputDecoration(labelText: 'Correction reason'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ListenableBuilder(
        listenable: Listenable.merge([_text, _reason]),
        builder: (context, _) => FilledButton(
          onPressed:
              _text.text.trim().isEmpty ||
                  _reason.text.trim().isEmpty ||
                  _text.text == widget.source.content ||
                  !transcriptFits(_text.text)
              ? null
              : () => Navigator.pop(context, (
                  text: _text.text,
                  reason: _reason.text,
                )),
          child: const Text('Save revision'),
        ),
      ),
    ],
  );
}

class _RecordingEvents {
  const _RecordingEvents(this.id, this.events);
  final String id;
  final List<MeetingActivity> events;
}

class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator({this.cancelling = false});
  final bool cancelling;

  @override
  State<_TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<_TypingIndicator> {
  Timer? _timer;
  int _dots = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (animate && _timer == null) {
      _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        setState(() => _dots = (_dots + 1) % 3);
      });
    } else if (!animate) {
      _timer?.cancel();
      _timer = null;
      _dots = 0;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.cancelling ? 'Cancelling' : 'Preparing an answer';
    return Semantics(
      label: label,
      liveRegion: true,
      excludeSemantics: true,
      child: Text(
        '$label${_timer == null ? "…" : "." * (_dots + 1)}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

class _ReplyModel extends StatefulWidget {
  const _ReplyModel({required this.answer});

  final Map<String, dynamic> answer;

  @override
  State<_ReplyModel> createState() => _ReplyModelState();
}

class _ReplyModelState extends State<_ReplyModel> {
  final _tooltip = GlobalKey<TooltipState>();

  @override
  Widget build(BuildContext context) {
    final answer = widget.answer;
    final model = answer['model'] as String;
    final legacy = answer['version'] == 1;
    String count(String key, String label) {
      final value = answer[key] as int;
      return '$value $label${value == 1 ? '' : 's'}';
    }

    return Tooltip(
      key: _tooltip,
      message: [
        "${answer['provider']} / $model",
        count('modelCalls', 'model call'),
        count('toolCalls', legacy ? 'total operation' : 'model tool call'),
        if (!legacy) count('internalOperations', 'internal operation'),
      ].join('\n'),
      constraints: const BoxConstraints(maxWidth: 320),
      child: TextButton(
        onPressed: () => _tooltip.currentState?.ensureTooltipVisible(),
        style: TextButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
          textStyle: Theme.of(context).textTheme.labelMedium,
        ),
        child: Text(model, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

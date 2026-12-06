import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;

import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'desktop_capture_host.dart';
import 'desktop_controller.dart';
import 'desktop_data_reset.dart';
import 'desktop_media_import.dart';
import 'desktop_find.dart';
import 'desktop_heads_up.dart';
import 'desktop_heads_up_dialog.dart';
import 'desktop_heads_up_platform.dart';
import 'desktop_live_caption.dart';
import 'desktop_meeting_records.dart' show openMeetingRecords;
import 'desktop_meeting_picker.dart' show meetingDisplayTitle;
import 'desktop_note_suggestion_dialog.dart';
import 'desktop_notes.dart';
import 'desktop_notes_dialog.dart';
import 'desktop_provider_dialog.dart' show showConnectSheet;
import 'desktop_retention.dart';
import 'desktop_screen_privacy.dart';
import 'desktop_saved_recordings.dart';
import 'desktop_call_detection.dart';
import 'desktop_call_detector.dart';
import 'desktop_settings_page.dart';
import 'desktop_speech_dialog.dart' show showSpeechBatch;
import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart' show SpeechCloud;
import 'desktop_speech_run.dart';
import 'desktop_transcription_vocabulary.dart' show TranscriptionVocabulary;
import 'export/export_staging.dart';
import 'ui/chat/chat_view.dart';
import 'ui/find/find_palette.dart';
import 'ui/heads_up/heads_up_popups.dart';
import 'ui/recording/call_prompt_card.dart';
import 'ui/settings/call_detection_settings.dart';
import 'ui/heads_up/heads_up_settings.dart';
import 'ui/heads_up/heads_up_style.dart';
import 'ui/meetings/meeting_facts.dart' show MeetingRowStatus;
import 'ui/meetings/meeting_import_sheet.dart';
import 'ui/meetings/meetings_workspace.dart';
import 'ui/preferences/ui_preferences.dart';
import 'ui/preferences/ui_preferences_store.dart';
import 'ui/recording/floating_recording_pill.dart';
import 'ui/settings/settings_overlay.dart';
import 'ui/motion/destination_fade.dart';
import 'ui/shell/agp_sidebar.dart';
import 'updater/desktop_updater.dart';
import 'updater/update_install.dart' show UpdateHelperCommand;
import 'updater/update_widgets.dart';
import 'workspace_store_paths.dart' show requireUnlinkedWorkspaceStores;

/// One updater for the process, kept across workspace resets.
DesktopUpdater? _desktopUpdater;

Future<void> main() => launchDesktop();

/// Opens the updater. It never stops Duo from starting: if anything fails,
/// Duo runs without it.
Future<DesktopUpdater?> _openUpdater(Directory support) async {
  try {
    // Update settings sit beside the workspace in app support, outside the
    // install folder that an update replaces. Downloads go to this user's
    // private cache folder (LocalAppData on Windows, ~/.cache on Linux),
    // never a shared temp path.
    Directory downloads;
    try {
      downloads = Directory(
        p.join((await getApplicationCacheDirectory()).path, 'updates'),
      );
    } on Object {
      downloads = Directory(p.join(support.path, 'updates', 'downloads'));
    }
    final updater = DesktopUpdater(
      settingsDirectory: Directory(p.join(support.path, 'updates')),
      workDirectory: downloads,
    );
    await updater.load();
    updater.scheduleAutomaticCheck();
    return updater;
  } on Object {
    return null;
  }
}

Future<void> launchDesktop({SpeechCloud? speechCloud}) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final support = await getApplicationSupportDirectory();
    final workspaceDir = Directory(p.join(support.path, 'workspace-v1'));
    final updater = _desktopUpdater ??= await _openUpdater(support);
    final controller = await DesktopController.open(workspaceDir);
    late final UiPreferencesStore uiPreferences;
    try {
      requireUnlinkedWorkspaceStores(workspaceDir, const [
        'ui-preferences.json',
      ]);
      uiPreferences = await UiPreferencesStore.open(workspaceDir);
    } catch (_) {
      await controller.close();
      rethrow;
    }
    // The runner hid every window before the first frame. Apply the saved
    // choice now, still before the first frame.
    final screenPrivacy = ScreenSharePrivacy();
    await screenPrivacy.follow(uiPreferences);
    await initializeExportCleanup(workspaceDir);
    final DesktopCaptureHost? capture;
    try {
      capture = Platform.isLinux || Platform.isWindows
          ? await DesktopCaptureHost.open(
              controller.directory,
              notes: controller.notes,
              uiPreferences: uiPreferences,
              onLifecycle: controller.captureTimelineChanged,
            )
          : null;
    } catch (_) {
      await controller.close();
      uiPreferences.dispose();
      rethrow;
    }
    final retainedAudio = await controller.memory.meetingsWithRetainedAudio();
    for (final id in controller.deletedMeetings.difference(retainedAudio)) {
      try {
        await capture?.deleteMeetingAudio(
          await controller.memory.deletedMeetingRecordingId(id),
        );
      } catch (_) {
        controller.reportMeetingCleanupPending();
      }
    }
    final speech = DesktopSpeechProfiles(
      controller.directory,
      cloud: speechCloud,
    );
    try {
      requireUnlinkedWorkspaceStores(workspaceDir, const [
        'transcription-profiles-v1.json',
        DesktopSpeechProfiles.dispatchFileName,
        TranscriptionVocabulary.fileName,
      ]);
      await speech.load();
    } catch (_) {
      await capture?.close();
      await controller.close();
      uiPreferences.dispose();
      rethrow;
    }
    runApp(
      AgpApp(
        controller: controller,
        capture: capture,
        speech: speech,
        uiPreferences: uiPreferences,
        screenPrivacy: screenPrivacy,
        updater: updater,
        reopenWorkspace: () => launchDesktop(speechCloud: speechCloud),
        watchCalls: switch (CallDetector.probeForPlatform()) {
          final probe? => CallDetector(probe).watch,
          null => null,
        },
      ),
    );
  } catch (error) {
    if (error is PendingErase || error is UnsafeWorkspacePath) {
      runApp(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: UiPreferences.defaults.themeDataFor(Brightness.light),
          darkTheme: UiPreferences.defaults.themeDataFor(Brightness.dark),
          home: EraseRecoveryPage(
            retry: () => launchDesktop(speechCloud: speechCloud),
            message: error is UnsafeWorkspacePath
                ? error.message
                : PendingErase.message,
          ),
        ),
      );
      return;
    }
    final newerNotebook =
        error is MemoryException && error.code == 'unsupported_archive_format';
    // A newer notebook needs a newer Duo: offer the update right here.
    final updater = newerNotebook ? _desktopUpdater : null;
    if (updater != null) {
      updater.restart = (helper) async {
        // No workspace is open, so Duo can close straight away.
        await updater.launchHelper(helper);
        await ServicesBinding.instance.exitApplication(AppExitType.required);
        return true;
      };
    }
    final message = switch (error) {
      MemoryException(code: 'unsupported_archive_format', :final message) =>
        message,
      _ => 'Close any other Duo window and reopen the app. If this continues, check disk space, workspace permissions and the system keyring. A confirmed reset resumes when the workspace opens.',
    };
    runApp(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: UiPreferences.defaults.themeDataFor(Brightness.light),
        darkTheme: UiPreferences.defaults.themeDataFor(Brightness.dark),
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
                      SelectableText(message),
                      if (updater != null) UpdateSettingsGroup(updater),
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

class EraseRecoveryPage extends StatefulWidget {
  const EraseRecoveryPage({
    super.key,
    required this.retry,
    this.message = PendingErase.message,
  });

  final Future<void> Function() retry;
  final String message;

  @override
  State<EraseRecoveryPage> createState() => _EraseRecoveryPageState();
}

class _EraseRecoveryPageState extends State<EraseRecoveryPage> {
  bool _retrying = false;

  Future<void> _retry() async {
    setState(() => _retrying = true);
    try {
      await widget.retry();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Align(
      alignment: Alignment.topCenter,
      child: MaterialBanner(
        content: Text(widget.message),
        actions: [
          TextButton(
            onPressed: _retrying ? null : _retry,
            child: const Text('Retry'),
          ),
        ],
      ),
    ),
  );
}

class AgpApp extends StatefulWidget {
  const AgpApp({
    super.key,
    required this.controller,
    this.capture,
    this.speech,
    this.headsUp,
    this.onCalendarDraft,
    this.uiPreferences,
    this.screenPrivacy,
    this.reopenWorkspace,
    this.watchCalls,
    this.updater,
  });

  final DesktopController controller;
  final DesktopCaptureHost? capture;
  final DesktopSpeechProfiles? speech;
  final DesktopHeadsUp? headsUp;
  final CalendarDraftHandoff? onCalendarDraft;
  final UiPreferencesStore? uiPreferences;
  final ScreenSharePrivacy? screenPrivacy;
  final Future<void> Function()? reopenWorkspace;
  final DesktopUpdater? updater;

  /// Call apps using the mic, polled. Null where Duo cannot detect calls.
  final Stream<List<CallApp>> Function()? watchCalls;

  @override
  State<AgpApp> createState() => _AgpAppState();
}

class _AgpAppState extends State<AgpApp> {
  UiPreferencesStore? _ownedPreferences;
  late UiPreferencesStore _store;

  @override
  void initState() {
    super.initState();
    _resolveStore(attach: true);
  }

  @override
  void didUpdateWidget(covariant AgpApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uiPreferences != widget.uiPreferences ||
        oldWidget.controller != widget.controller) {
      if (oldWidget.controller != widget.controller &&
          _ownedPreferences != null &&
          oldWidget.controller.uiPreferences == _ownedPreferences) {
        oldWidget.controller.attachUiPreferences(null);
      }
      _resolveStore(attach: true);
    }
  }

  void _resolveStore({required bool attach}) {
    final external = widget.uiPreferences ?? widget.controller.uiPreferences;
    if (external != null) {
      if (_ownedPreferences != null && _ownedPreferences != external) {
        _ownedPreferences!.dispose();
        _ownedPreferences = null;
      }
      _store = external;
    } else {
      _ownedPreferences ??= UiPreferencesStore.inMemory();
      _store = _ownedPreferences!;
    }
    if (attach && widget.controller.uiPreferences != _store) {
      widget.controller.attachUiPreferences(_store);
    }
  }

  @override
  void dispose() {
    if (_ownedPreferences != null) {
      if (widget.controller.uiPreferences == _ownedPreferences) {
        widget.controller.attachUiPreferences(null);
      }
      _ownedPreferences!.dispose();
      _ownedPreferences = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _store,
    builder: (context, _) {
      final prefs = _store.preferences;
      return MaterialApp(
        title: 'Duo',
        debugShowCheckedModeBanner: false,
        themeMode: prefs.themeMode,
        theme: prefs.themeDataFor(Brightness.light),
        darkTheme: prefs.themeDataFor(Brightness.dark),
        home: DesktopShell(
          controller: widget.controller,
          uiPreferences: _store,
          screenPrivacy: widget.screenPrivacy,
          capture: widget.capture,
          speech: widget.speech,
          headsUp: widget.headsUp,
          onCalendarDraft: widget.onCalendarDraft,
          reopenWorkspace: widget.reopenWorkspace,
          watchCalls: widget.watchCalls,
          updater: widget.updater,
        ),
      );
    },
  );
}

class DesktopShell extends StatefulWidget {
  const DesktopShell({
    super.key,
    required this.controller,
    required this.uiPreferences,
    this.screenPrivacy,
    this.capture,
    this.speech,
    this.headsUp,
    this.onCalendarDraft,
    this.reopenWorkspace,
    this.watchCalls,
    this.updater,
  });

  final DesktopController controller;
  final UiPreferencesStore uiPreferences;

  /// Hides Duo from screen sharing. Without one, the shell makes its own.
  final ScreenSharePrivacy? screenPrivacy;
  final DesktopCaptureHost? capture;
  final DesktopSpeechProfiles? speech;
  final DesktopHeadsUp? headsUp;
  final CalendarDraftHandoff? onCalendarDraft;
  final Future<void> Function()? reopenWorkspace;
  final Stream<List<CallApp>> Function()? watchCalls;
  final DesktopUpdater? updater;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell>
    with WidgetsBindingObserver {
  final _questionController = TextEditingController();
  final _questionFocus = FocusNode();
  final _chatKey = GlobalKey<ChatViewState>();
  final _settingsKey = GlobalKey<DesktopSettingsPageState>();

  /// Bumped to open the Record button's audio choice from elsewhere.
  final _recordOptions = ValueNotifier<int>(0);

  AgpDestination _destination = AgpDestination.chat;
  bool _settingsOpen = false;
  bool _settingsVisited = false;
  bool _evidenceOpen = false;

  String? _highlightedSourceId;
  int? _highlightedRevision;
  int _highlightNonce = 0;

  String? _activeCapture;
  Future<AppExitResponse>? _exitAttempt;
  DesktopSavedRecordings? _recordings;
  DesktopSpeechRun? _speech;
  // Off by default: on Windows, system-audio capture records screen-reader
  // announcements of the live transcript.
  bool _announceCaptions = false;
  bool _liveTranscriptOpen = true;
  late final DesktopHeadsUp _headsUp;
  DesktopRetention? _retention;
  CallDetection? _callDetection;
  bool _resetting = false;
  bool _headsUpReviewOpen = false;
  final _seenNoteSuggestions = <String>{};
  Set<NoteLink> _overlaySuggestions = {};
  Map<String, dynamic>? _lastSyncedTrayPalette;

  late ScreenSharePrivacy _screenPrivacy;

  DesktopController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.uiPreferences.addListener(_onPreferencesChanged);
    _screenPrivacy = widget.screenPrivacy ?? ScreenSharePrivacy();
    unawaited(_screenPrivacy.follow(widget.uiPreferences));
    widget.updater?.restart = _restartForUpdate;
    c.noteSuggestions.addListener(_onNoteSuggestions);
    _headsUp =
        widget.headsUp ??
        DesktopHeadsUp(
          c.directory,
          connection: () => c.headsUpProvider,
          speakerNamesForMeeting: c.memory.speakerNames,
          beginUsage: c.usage.begin,
          calendar: IntegrationsHeadsUpCalendar(c.integrations),
          notify: showDesktopNotification,
        );
    for (final id in c.deletedMeetings) {
      try {
        _headsUp.deleteMeeting(id);
      } catch (_) {
        c.reportMeetingCleanupPending();
      }
    }
    _headsUp.addListener(_refreshHeadsUpOverlay);
    // Deadline nudges, reminders and "Before your meeting" run whenever the
    // app is open, with or without a recording.
    // After the first frame, so the pop-up stack is mounted first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _headsUp.startReminders();
    });
    // Other apps read Heads Up through Duo's MCP server.
    c.meetingTools.connectHeadsUp(_headsUp);
    c.addListener(_headsUp.providerChanged);
    if (widget.reopenWorkspace != null) {
      _retention = DesktopRetention(
        controller: c,
        capture: widget.capture,
        headsUp: _headsUp,
        transcribing: () => (_speech?.busy ?? false) || _resetting,
      );
    }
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
      _recordings = DesktopSavedRecordings(
        memory: c.memory,
        inspectMedia: capture.inspectMedia,
        notes: c.notes,
      );
      final profiles = widget.speech ?? DesktopSpeechProfiles(c.directory);
      profiles.bindConnections(c);
      capture.speech = _speech = DesktopSpeechRun(
        profiles: profiles,
        beginUsage: c.usage.begin,
        memory: c.memory,
        mediaRoot: capture.mediaRoot,
        inspectMedia: capture.inspectMedia,
        save: c.withFinalizedSourceBatch,
        onFinalizedTurns: _headsUp.acceptFinalizedTurns,
        onRecordingState: c.notes.setTranscriptionState,
        recordingNotes: c.notes,
        canStartJob: () => !_resetting && !(_retention?.running ?? false),
        onSaved: (id, firstSource, focus) async {
          if (firstSource != null) {
            await c.recordSavedTranscriptWindow(firstSource, 1);
          }
          await _openSavedTranscript(id, focus: focus);
        },
      );
      _speech?.addListener(_transcriptionChanged);
      capture.addListener(_captureChanged);
      capture.controls.addListener(_captureChanged);
      _syncCompanionPalette();
    }
    unawaited(_startWorkspace());
  }

  Future<void> _startWorkspace() async {
    await _retention?.start();
    if (mounted) await widget.capture?.connect();
    if (widget.capture case final capture? when mounted) {
      await _startCallDetection(capture);
    }
  }

  Future<void> _startCallDetection(DesktopCaptureHost capture) async {
    final settings = await CallDetectionSettings.open(c.directory);
    if (!mounted || _exitAttempt != null || _resetting) {
      settings.dispose();
      return;
    }
    setState(() {
      _callDetection = CallDetection(
        settings: settings,
        capture: capture.controls,
        watch: widget.watchCalls,
        onNeedsAudioSetup: _askForAudioRoutes,
      );
    });
  }

  void _stopCallDetection() {
    final detection = _callDetection;
    _callDetection = null;
    detection?.dispose();
    detection?.settings.dispose();
  }

  bool _wasTranscribing = false;

  void _transcriptionChanged() {
    final busy = _speech?.busy ?? false;
    final finished = _wasTranscribing && !busy;
    _wasTranscribing = busy;
    final retention = _retention;
    if (finished &&
        retention?.policy.audio == AudioRetention.afterTranscription) {
      unawaited(retention!.sweep());
    }
  }

  Future<void> _resetWorkspace(DataReset action) async {
    final reopen = widget.reopenWorkspace!;
    final capture = widget.capture;
    final controller = c;
    final preferences = widget.uiPreferences;
    if (_retention?.available != true ||
        !controller.integrations.canClear ||
        controller.busy ||
        controller.providerBusy) {
      throw StateError('Finish the current workspace activity and try again.');
    }
    _resetting = true;
    try {
      final reset = DesktopDataReset(controller.directory);
      if (capture == null) {
        await reset.stage(action);
      } else {
        // Keep native capture starts fenced until the old workspace closes.
        await capture.prepareWorkspaceReset(() => reset.stage(action));
      }
    } catch (_) {
      _resetting = false;
      rethrow;
    }

    if (mounted) setState(() {});
    await _retention?.stop();
    if (action == DataReset.integrations || action == DataReset.everything) {
      await controller.integrations.disconnectAll();
    }
    await _headsUp.drain();
    await _callDetection?.settings.flush();
    _stopCallDetection();
    await preferences.flush();
    runApp(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('Resetting local workspace…'))),
      ),
    );
    await WidgetsBinding.instance.endOfFrame;
    await capture?.close();
    await controller.close();
    preferences.dispose();
    await reopen();
  }

  @override
  void didUpdateWidget(covariant DesktopShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uiPreferences != widget.uiPreferences) {
      oldWidget.uiPreferences.removeListener(_onPreferencesChanged);
      widget.uiPreferences.addListener(_onPreferencesChanged);
      _syncCompanionPalette();
    }
    if (oldWidget.screenPrivacy != widget.screenPrivacy) {
      _disposeScreenPrivacy(oldWidget);
      _screenPrivacy = widget.screenPrivacy ?? ScreenSharePrivacy();
    }
    unawaited(_screenPrivacy.follow(widget.uiPreferences));
  }

  /// Stops [_screenPrivacy] following the store, and disposes it when the
  /// shell made it.
  void _disposeScreenPrivacy(DesktopShell owner) {
    if (owner.screenPrivacy == null) {
      _screenPrivacy.dispose();
    } else {
      _screenPrivacy.unfollow();
    }
  }

  @override
  void didChangePlatformBrightness() {
    _syncCompanionPalette();
  }

  void _onPreferencesChanged() {
    _syncCompanionPalette();
  }

  void _syncCompanionPalette() {
    final capture = widget.capture;
    if (capture == null || _exitAttempt != null) return;
    final platformBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final prefs = widget.uiPreferences.preferences;
    final effectiveBrightness = prefs.resolveBrightness(platformBrightness);
    final palette = prefs.toTrayPaletteMap(effectiveBrightness);
    if (_mapsEqual(_lastSyncedTrayPalette, palette)) return;
    _lastSyncedTrayPalette = Map<String, dynamic>.from(palette);
    unawaited(capture.syncThemePalette(palette));
  }

  bool _mapsEqual(Map<String, dynamic>? a, Map<String, dynamic> b) {
    if (a == null || a.length != b.length) return false;
    for (final entry in b.entries) {
      if (a[entry.key] != entry.value) return false;
    }
    return true;
  }

  /// Starts the update helper, then closes Duo the normal way so recordings
  /// and the workspace shut down cleanly. If Duo stays open (the person kept
  /// a recording going), stops the helper so nothing changes.
  Future<bool> _restartForUpdate(UpdateHelperCommand helper) async {
    final updater = widget.updater;
    if (updater == null || !mounted) return false;
    final process = await updater.launchHelper(helper);
    final response = await ServicesBinding.instance.exitApplication(
      AppExitType.cancelable,
    );
    if (response == AppExitResponse.exit) return true;
    Process.killPid(process.pid);
    return false;
  }

  @override
  Future<AppExitResponse> didRequestAppExit() =>
      _exitAttempt ??= _prepareExit();

  Future<AppExitResponse> _prepareExit() async {
    if (_resetting) {
      // The new workspace owns its own exit handler once reset completes.
      _exitAttempt = null;
      return AppExitResponse.cancel;
    }
    if (!await c.confirmTranscriptNavigation()) {
      _exitAttempt = null;
      return AppExitResponse.cancel;
    }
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
      _stopCallDetection();
      await _retention?.stop();
      await _speech?.wait();
      await _headsUp.drain();
      await capture.close();
    } else {
      await _retention?.stop();
    }
    await c.close();
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.uiPreferences.removeListener(_onPreferencesChanged);
    _disposeScreenPrivacy(widget);
    if (widget.updater case final updater?
        when updater.restart == _restartForUpdate) {
      updater.restart = null;
    }
    c.noteSuggestions.removeListener(_onNoteSuggestions);
    c.removeListener(_headsUp.providerChanged);
    _headsUp.removeListener(_refreshHeadsUpOverlay);
    final retention = _retention;
    if (retention != null) {
      unawaited(retention.stop().whenComplete(retention.dispose));
    }
    c.meetingTools.disconnectHeadsUp(_headsUp);
    if (widget.headsUp == null) _headsUp.dispose();
    _stopCallDetection();
    _recordOptions.dispose();
    widget.capture?.removeListener(_captureChanged);
    widget.capture?.controls.removeListener(_captureChanged);
    widget.capture?.controls.onReviewHeadsUp = null;
    widget.capture?.onReviewNote = null;
    widget.capture?.onSubmitNote = null;
    widget.capture?.noteSuggestionStatus = null;
    widget.capture?.speech = null;
    _speech?.profiles.bindConnections(null);
    _speech?.removeListener(_transcriptionChanged);
    _speech?.dispose();
    _questionController.dispose();
    _questionFocus.dispose();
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

  Future<bool> _selectDestination(AgpDestination destination) async {
    if (destination == AgpDestination.settings) return _openSettings();
    // Memory lives in Settings; Ctrl+3, Find and the sidebar still open it.
    if (destination == AgpDestination.memory) return _openMemory();
    if (_destination == AgpDestination.meetings &&
        destination != AgpDestination.meetings &&
        !await c.confirmTranscriptNavigation()) {
      return false;
    }
    if (!mounted) return false;
    if (destination != AgpDestination.chat) {
      _chatKey.currentState?.closeEvidence();
    }
    setState(() {
      _settingsOpen = false;
      _destination = destination;
      if (destination != AgpDestination.chat) {
        _evidenceOpen = false;
      }
    });
    return true;
  }

  /// Opens Chat with [question] in the composer, ready to send.
  Future<void> _askInChat(String question) async {
    if (!await _selectDestination(AgpDestination.chat) || !mounted) return;
    _questionController.value = TextEditingValue(
      text: question,
      selection: TextSelection.collapsed(offset: question.length),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _chatKey.currentState?.showComposer();
      _questionFocus.requestFocus();
    });
  }

  Future<void> _newChat() async {
    if (!await _selectDestination(AgpDestination.chat) || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _chatKey.currentState?.startNewChat();
      _questionFocus.requestFocus();
    });
  }

  Future<void> _openChatTurn(String runId) async {
    if (!await _selectDestination(AgpDestination.chat) || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _chatKey.currentState?.revealTurn(runId);
    });
  }

  /// Starts recording from the empty Meetings page, the same way the
  /// sidebar Record button does.
  void _recordMeeting() => _startRecordingFromFind();

  void _startRecordingFromFind() {
    final controls = widget.capture?.controls;
    if (controls == null) return;
    if (controls.canStart) {
      unawaited(act(controls.startManual));
    } else {
      _askForAudioRoutes();
    }
  }

  /// Opens the Record button's audio choice, with the suggested sources
  /// ticked, so the next click starts recording.
  void _askForAudioRoutes() {
    if (!mounted) return;
    _recordOptions.value++;
  }

  /// Record shows the timer while live and takes you to the live meeting.
  void _openLiveMeeting() {
    if (widget.capture?.activeMeetingId case final id?) {
      unawaited(_openHeadsUpMeeting(id));
    }
  }

  List<SavedTurn> get _chatTurns {
    final timelineTurns = c.timeline.whereType<SavedTurn>().toList();
    return timelineTurns.length > c.turns.length ? timelineTurns : c.turns;
  }

  /// Ctrl+K (⌘K on macOS): searches meetings, transcripts, chats and actions.
  ///
  /// [scope] narrows it to meeting titles or transcript words, for the
  /// sidebar's "Find a meeting…" and "Search transcripts…".
  Future<void> _openFind({_FindScope scope = _FindScope.all}) async {
    if (_exitAttempt != null || _resetting) return;
    final capture = widget.capture;
    final controls = capture?.controls;
    final speech = _speech;
    final recordings = _recordings;
    final meetings = _libraryMeetings;
    final everything = scope == _FindScope.all;
    await showFindPalette(
      context,
      // "Search transcripts…" lists every match, like the old panel.
      transcriptLimit: scope == _FindScope.transcripts
          ? FindPalette.allTranscriptMatches
          : FindPalette.groupLimit,
      // "Find a meeting…" lists every title match, like the old filter.
      allMeetings: scope == _FindScope.meetings,
      // The old transcript search took any non-empty query, so one letter
      // or CJK character still searches.
      minTranscriptQuery: scope == _FindScope.transcripts
          ? 1
          : FindPalette.defaultMinTranscriptQuery,
      hintText: switch (scope) {
        _FindScope.all => FindPalette.defaultHint,
        _FindScope.meetings => 'Find a meeting by title',
        _FindScope.transcripts => 'Search words in transcripts',
      },
      FindSources(
        actions: !everything
            ? const []
            : findActionItems(
                platform: Theme.of(context).platform,
                newChat: _newChat,
                openChat: () => _selectDestination(AgpDestination.chat),
                openMeetings: () => _selectDestination(AgpDestination.meetings),
                openMemory: () => _selectDestination(AgpDestination.memory),
                openSettings: _openSettings,
                openConnections: _openConnections,
                showBookmarks: _showSavedAnswers,
                themeMode: widget.uiPreferences.preferences.themeMode,
                setThemeMode: (mode) =>
                    unawaited(widget.uiPreferences.setThemeMode(mode)),
                startRecording: controls == null || controls.canStop
                    ? null
                    : _startRecordingFromFind,
                stopRecording: controls != null && controls.canStop
                    ? () => act(controls.stop)
                    : null,
                importText: c.busy ? null : _import,
                meetingRecords: capture == null
                    ? null
                    : () => openMeetingRecords(
                        context,
                        workspace: c.directory,
                        inspectMedia: capture.inspectMedia,
                      ),
                transcribe:
                    capture == null || speech == null || recordings == null
                    ? null
                    : () => showSpeechBatch(
                        context,
                        speech,
                        recordings,
                        onSettings: _openConnections,
                      ),
                canTranscribe: !c.busy && (capture?.canConfigure ?? false),
                headsUp: () => _openHeadsUp(null),
              ),
        meetings: scope == _FindScope.transcripts
            ? const []
            : findMeetingItems(
                context,
                meetings,
                onOpen: _openMeetingFromSidebar,
              ),
        chats: !everything
            ? const []
            : findChatItems(_chatTurns, onOpen: _openChatTurn),
        transcripts: scope == _FindScope.meetings
            ? null
            : (query) async {
                final (hits, names) = (await c.memory.observeRun(() async {
                  final hits = await c.memory.findSources(
                    query,
                    limit: scope == _FindScope.transcripts
                        ? FindPalette.allTranscriptMatches
                        : 24,
                  );
                  return (
                    hits,
                    await c.memory.speakerNamesFor(
                      hits.map((hit) => hit.input.meetingId),
                    ),
                  );
                })).value;
                if (!mounted) return const [];
                return findTranscriptItems(
                  context,
                  hits,
                  _libraryMeetings,
                  query,
                  onOpen: _openMeetingFromChat,
                  speakerNames: names,
                );
              },
        ask: !everything
            ? null
            : (query) => FindItem(
                group: FindGroup.ask,
                title: 'Ask Duo “$query”',
                subtitle: 'Opens Ask with this question ready to send',
                icon: Icons.auto_awesome_outlined,
                onSelected: () => _askInChat(query),
              ),
      ),
    );
  }

  Future<bool> _openSettings() async {
    if (_destination == AgpDestination.meetings &&
        !await c.confirmTranscriptNavigation()) {
      return false;
    }
    if (!mounted) return false;
    _chatKey.currentState?.closeEvidence();
    setState(() {
      _settingsOpen = true;
      _settingsVisited = true;
      _evidenceOpen = false;
    });
    return true;
  }

  Future<void> _openConnections() async {
    if (!await _openSettings() || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _settingsKey.currentState?.openConnections();
    });
  }

  /// First-run Connect: the same choices as Settings › AI models, in place.
  Future<void> _connectModel() =>
      showConnectSheet(context, c, onOpenSettings: _openConnections);

  /// Opens Settings › Memory.
  Future<bool> _openMemory() async {
    if (!await _openSettings() || !mounted) return false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _settingsKey.currentState?.openMemory();
    });
    return true;
  }

  Future<void> _import() async {
    final capture = widget.capture;
    final speech = _speech;
    final imported = await showMeetingImportDialog(
      context,
      c,
      onImported: (id) => reviewImportedMeeting(
        _headsUp,
        c.memory,
        id,
        recording: capture?.activeMeetingId != null,
      ),
      headsUpRoute: () => headsUpReviewRoute(_headsUp),
      media: capture == null || speech == null
          ? null
          : MeetingMediaImport(
              saveAudio: capture.importAudio,
              speech: speech,
              onSettings: _openConnections,
            ),
    );
    if (imported == true && mounted) {
      setState(() {
        _settingsOpen = false;
        _destination = AgpDestination.meetings;
      });
    }
  }

  Future<void> _openMeetingFromChat(String meetingId, SourceRef? ref) async {
    await act(() async {
      final meeting = _libraryMeetings
          .where((item) => item.id == meetingId)
          .firstOrNull;
      if (meeting != null && !await c.selectMeeting(meeting)) return;
      if (ref != null) {
        await c.inspectCitation(ref);
      }
      if (!mounted) return;
      setState(() {
        _settingsOpen = false;
        _destination = AgpDestination.meetings;
        _highlightedSourceId = ref?.sourceId;
        _highlightedRevision = ref?.revision;
        _highlightNonce++;
      });
    });
  }

  Future<void> _openMeetingFromSidebar(String meetingId) async {
    await act(() async {
      final meeting = _libraryMeetings
          .where((item) => item.id == meetingId)
          .firstOrNull;
      if (meeting != null && !await c.selectMeeting(meeting)) return;
      if (!mounted) return;
      setState(() {
        _settingsOpen = false;
        _destination = AgpDestination.meetings;
      });
    });
  }

  Future<void> _scopeMeetingInChat(String meetingId) async {
    if (!await _selectDestination(AgpDestination.chat) || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _chatKey.currentState?.scopeMeeting(meetingId);
      }
    });
  }

  Future<void> _showSavedAnswers() async {
    if (!await _selectDestination(AgpDestination.chat) || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _chatKey.currentState?.showBookmarks();
      }
    });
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

  void _refreshHeadsUpOverlay() {
    final capture = widget.capture;
    final meeting = capture?.activeMeetingId;
    if (capture == null || meeting == null || _exitAttempt != null) return;
    final count = _headsUp.count(meeting);
    unawaited(capture.controls.refreshOverlayHeadsUp(meeting, count));
  }

  Future<void> _openHeadsUp(
    String? meetingId, {
    String? focusItemId,
    String? calendarItemId,
  }) async {
    if (!mounted || _exitAttempt != null || _headsUpReviewOpen) return;
    _headsUpReviewOpen = true;
    try {
      await showHeadsUp(
        context,
        _headsUp,
        meetingId: meetingId,
        onCalendarDraft: widget.onCalendarDraft,
        integrations: c.integrations,
        agentActions: c.agentActions,
        onOpenMeeting: (id) => unawaited(_openHeadsUpMeeting(id)),
        focusItemId: focusItemId,
        calendarItemId: calendarItemId,
      );
    } finally {
      _headsUpReviewOpen = false;
    }
  }

  /// Opens the meeting a Heads Up quote came from.
  Future<void> _openHeadsUpMeeting(String id) async {
    final known = _libraryMeetings.any(
      (meeting) => meeting.id == id || recordingIdForMeeting(meeting) == id,
    );
    if (!known) await c.refresh();
    final meeting = _libraryMeetings
        .where(
          (meeting) => meeting.id == id || recordingIdForMeeting(meeting) == id,
        )
        .firstOrNull;
    await _openMeetingFromSidebar(meeting?.id ?? id);
  }

  /// Live Heads Up pop-ups for the meeting being recorded, plus deadline
  /// nudges, reminders and "Before your meeting" at any time.
  Widget _headsUpPopups(DesktopCaptureHost capture) => HeadsUpPopupStack(
    listenable: Listenable.merge([_headsUp, capture]),
    meeting: () => _exitAttempt == null ? capture.activeMeetingId : null,
    items: _headsUp.items,
    speakerNames: _headsUp.evidenceSpeakerNames,
    onOpen: (item) =>
        unawaited(_openHeadsUp(item.meetingId, focusItemId: item.id)),
    onCalendarDraft: (item) =>
        unawaited(_openHeadsUp(item.meetingId, calendarItemId: item.id)),
    onDismiss: (item) => _changeHeadsUp(() => _headsUp.dismiss(item, true)),
    onHide: (item) => _changeHeadsUp(() => _headsUp.markSeen([item])),
    reminders: _headsUp.takeReminders,
    onDone: (item) => _changeHeadsUp(() => _headsUp.markDone(item, true)),
    onSnooze: (item) => _changeHeadsUp(
      () => _headsUp.snooze(item, DateTime.now().add(const Duration(hours: 1))),
    ),
    onReviewAll: () {
      if (capture.activeMeetingId case final meeting?) {
        unawaited(_openHeadsUp(meeting));
      }
    },
    onChange: (change) {
      final item = change.item;
      unawaited(
        capture.controls.refreshOverlayHeadsUp(
          item.meetingId,
          _headsUp.count(item.meetingId),
          latest: (
            kind: headsUpKindName(item.history.last.kind),
            title: headsUpTitle(item),
            updated: change.updated,
          ),
        ),
      );
    },
  );

  void _changeHeadsUp(VoidCallback change) {
    try {
      change();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the Heads Up change.')),
      );
    }
  }

  void _captureChanged() {
    if (!mounted || _exitAttempt != null) return;
    final capture = widget.capture!;
    final current = capture.activeMeetingId;
    final ended = current == null ? _activeCapture : null;
    if (current == _activeCapture) return;
    setState(() {
      _activeCapture = current;
      if (current != null) _liveTranscriptOpen = true;
    });
    if (ended != null) {
      // Deadlines and unanswered questions, once the last turns are in.
      // The capture host starts speech finalization right after this
      // notification; finishMeeting waits for it before wrapping up.
      unawaited(
        _headsUp.finishMeeting(
          ended,
          untilTranscribed: () async => _speech?.wait(),
        ),
      );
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
              final meeting = _libraryMeetings
                  .where((m) => m.id == ended)
                  .firstOrNull;
              if (meeting != null && !await c.selectMeeting(meeting)) return;
              if (mounted) _selectDestination(AgpDestination.meetings);
            }),
          ),
        ),
      );
    }
  }

  Future<void> _openSavedTranscript(String id, {bool focus = true}) async {
    if (!mounted || _exitAttempt != null) return;
    await c.refresh();
    final meeting = c.meetings.where((meeting) => meeting.id == id).firstOrNull;
    if (meeting != null && (focus || c.selectedMeeting?.id == id)) {
      await c.selectMeeting(meeting);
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

  /// Every meeting for the sidebar list, with its recording state.
  List<SidebarMeetingItem> _sidebarMeetings() {
    final captures = {
      for (final capture in c.notes.captures) capture.id: capture,
    };
    return [
      for (final meeting in _libraryMeetings)
        SidebarMeetingItem(
          meetingId: meeting.id,
          title: meeting.title.trim().isEmpty
              ? 'Untitled meeting'
              : meetingDisplayTitle(context, meeting).trim(),
          startedAt: meeting.startedAt,
          status: MeetingRowStatus.fromRecordingStatus(
            meetingRecordingStatus(
              c,
              meeting,
              captures,
              capture: widget.capture,
              speech: _speech,
            ),
          ),
        ),
    ];
  }

  SidebarMeetingActions _sidebarMeetingActions() {
    final capture = widget.capture;
    final speech = _speech;
    final recordings = _recordings;
    final hasExample = _libraryMeetings.any(
      (meeting) => meeting.id == syntheticMeetingId,
    );
    return SidebarMeetingActions(
      busy: c.busy,
      importMeeting: () => unawaited(_import()),
      transcribeRecording:
          capture == null || speech == null || recordings == null
          ? null
          : () => unawaited(
              showSpeechBatch(
                context,
                speech,
                recordings,
                onSettings: _openConnections,
              ),
            ),
      canTranscribe: capture?.canConfigure ?? false,
      tryExample: hasExample ? null : () => unawaited(_tryExample()),
      findMeeting: () => unawaited(_openFind(scope: _FindScope.meetings)),
      searchTranscripts: () =>
          unawaited(_openFind(scope: _FindScope.transcripts)),
      manageRecordings: capture == null
          ? null
          : () => unawaited(
              openMeetingRecords(
                context,
                workspace: c.directory,
                inspectMedia: capture.inspectMedia,
              ),
            ),
    );
  }

  /// Adds the example meeting and opens it.
  Future<void> _tryExample() async {
    await act(c.seedSynthetic);
    if (!mounted) return;
    if (_libraryMeetings.any((meeting) => meeting.id == syntheticMeetingId)) {
      await _openMeetingFromSidebar(syntheticMeetingId);
    }
  }

  Widget _headsUpSetting() => ListenableBuilder(
    listenable: Listenable.merge([_headsUp, c]),
    builder: (_, _) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Live Heads Up'),
      subtitle: Text(
        c.headsUpProvider == null
            ? 'Connect a chat model to check each turn while you record.'
            : 'Checks each turn with ${c.headsUpProvider!.modelId} while you record.',
      ),
      value: _headsUp.enabled,
      onChanged: (value) => act(() async => _headsUp.setEnabled(value)),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      c,
      _speech,
      widget.uiPreferences,
      widget.capture?.controls,
    ]),
    builder: (context, _) {
      final prefs = widget.uiPreferences.preferences;
      final chatEvidenceOpen =
          !_settingsOpen &&
          _destination == AgpDestination.chat &&
          (_evidenceOpen || (_chatKey.currentState?.hasOpenEvidence ?? false));

      if (_resetting) {
        return const Scaffold(
          body: Center(child: Text('Resetting local workspace…')),
        );
      }
      return Scaffold(
        body: SafeArea(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(
                LogicalKeyboardKey.digit1,
                control: true,
              ): () =>
                  _selectDestination(AgpDestination.chat),
              const SingleActivator(
                LogicalKeyboardKey.digit2,
                control: true,
              ): () =>
                  _selectDestination(AgpDestination.meetings),
              const SingleActivator(
                LogicalKeyboardKey.digit3,
                control: true,
              ): () =>
                  _selectDestination(AgpDestination.memory),
              // Ctrl+\ shrinks the sidebar to the rail and back.
              const SingleActivator(
                LogicalKeyboardKey.backslash,
                control: true,
              ): () =>
                  unawaited(widget.uiPreferences.toggleSidebar()),
              const SingleActivator(LogicalKeyboardKey.comma, control: true):
                  _openSettings,
              const SingleActivator(
                LogicalKeyboardKey.keyK,
                control: true,
              ): () =>
                  unawaited(_openFind()),
              if (Theme.of(context).platform == TargetPlatform.macOS)
                const SingleActivator(
                  LogicalKeyboardKey.keyK,
                  meta: true,
                ): () =>
                    unawaited(_openFind()),
              if (chatEvidenceOpen)
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    _chatKey.currentState?.closeEvidence(),
              if (_settingsOpen) ...{
                for (final shortcut in [
                  const SingleActivator(LogicalKeyboardKey.escape),
                  const SingleActivator(
                    LogicalKeyboardKey.arrowLeft,
                    alt: true,
                  ),
                ])
                  shortcut: () => _settingsKey.currentState?.back(),
              },
            },
            child: Focus(
              autofocus: true,
              skipTraversal: true,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AgpShellLayout(
                    sidebar: AgpSidebar(
                      selected: _settingsOpen
                          ? AgpDestination.settings
                          : _destination,
                      onSelectDestination: _selectDestination,
                      collapsed: prefs.sidebarCollapsed,
                      onToggleCollapsed: () =>
                          unawaited(widget.uiPreferences.toggleSidebar()),
                      meetings: _sidebarMeetings(),
                      selectedMeetingId: c.selectedMeeting?.id,
                      meetingActions: _sidebarMeetingActions(),
                      onOpenMeeting: (id) =>
                          unawaited(_openMeetingFromSidebar(id)),
                      onAskOrFind: () => unawaited(_openFind()),
                      capture: widget.capture,
                      onOpenLiveMeeting: _openLiveMeeting,
                      openRecordOptions: _recordOptions,
                    ),
                    bottomBar: widget.capture == null
                        ? null
                        : FloatingRecordingPill(
                            capture: widget.capture,
                            speech: _speech,
                          ),
                    child: Column(
                      children: [
                        if (_retention case final retention?)
                          ListenableBuilder(
                            listenable: retention,
                            builder: (context, _) {
                              final blocked = retention.blockedStore;
                              if (blocked == null) {
                                return const SizedBox.shrink();
                              }
                              return MaterialBanner(
                                content: Text(blocked.message),
                                actions: [
                                  TextButton(
                                    onPressed: retention.running
                                        ? null
                                        : () => unawaited(retention.start()),
                                    child: const Text('Retry'),
                                  ),
                                ],
                              );
                            },
                          ),
                        if (_speech case final speech?
                            when speech.liveCaptioning)
                          LiveCaptionAnnouncements(
                            key: ValueKey(speech.liveCaptionMeetingId),
                            captions: speech.liveCaptions,
                            speakerNames: c.memory.speakerNames,
                            enabled: _announceCaptions && _liveTranscriptOpen,
                          ),
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              DestinationFade(
                                destination: _settingsOpen
                                    ? AgpDestination.settings
                                    : _destination,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Visibility(
                                      visible:
                                          !_settingsOpen &&
                                          _destination == AgpDestination.chat,
                                      maintainState: true,
                                      child: ChatView(
                                        key: _chatKey,
                                        controller: c,
                                        questionController: _questionController,
                                        questionFocus: _questionFocus,
                                        onAct: act,
                                        onOpenConnections: _openConnections,
                                        onConnectModel: _connectModel,
                                        onChooseAudio: _askForAudioRoutes,
                                        capture: widget.capture,
                                        composerActive:
                                            !_settingsOpen &&
                                            !_resetting &&
                                            _exitAttempt == null &&
                                            _destination == AgpDestination.chat,
                                        uiPreferences: prefs,
                                        onOpenMeetings: () =>
                                            _selectDestination(
                                              AgpDestination.meetings,
                                            ),
                                        onOpenMeeting: _openMeetingFromChat,
                                        onOpenNotes: _openNotes,
                                        onImportTranscript: _import,
                                        onEvidenceOpenChanged: (open) {
                                          if (_evidenceOpen != open &&
                                              mounted) {
                                            setState(
                                              () => _evidenceOpen = open,
                                            );
                                          }
                                        },
                                      ),
                                    ),
                                    if (!_settingsOpen &&
                                        _destination == AgpDestination.meetings)
                                      MeetingsWorkspace(
                                        controller: c,
                                        // The expanded sidebar lists the
                                        // meetings; the rail and the compact
                                        // bar leave the list on this page.
                                        showList:
                                            prefs.sidebarCollapsed ||
                                            MediaQuery.sizeOf(context).width <
                                                AgpSidebar.desktopBreakpoint,
                                        capture: widget.capture,
                                        speech: _speech,
                                        recordings: _recordings,
                                        headsUp: _headsUp,
                                        onCalendarDraft: widget.onCalendarDraft,
                                        onScopeInChat: _scopeMeetingInChat,
                                        onOpenConnections: _openConnections,
                                        onImportTranscript: _import,
                                        onRecordMeeting: widget.capture == null
                                            ? null
                                            : _recordMeeting,
                                        onAct: act,
                                        highlightedSourceId:
                                            _highlightedSourceId,
                                        highlightedRevision:
                                            _highlightedRevision,
                                        highlightNonce: _highlightNonce,
                                        uiPreferences: widget.uiPreferences,
                                        announceCaptions: _announceCaptions,
                                        onAnnounceCaptionsChanged: (value) =>
                                            setState(
                                              () => _announceCaptions = value,
                                            ),
                                        liveTranscriptOpen: _liveTranscriptOpen,
                                        onLiveTranscriptOpenChanged: (value) =>
                                            setState(
                                              () => _liveTranscriptOpen = value,
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                              if (widget.updater case final updater?)
                                Positioned(
                                  top: 12,
                                  left: 16,
                                  right: 16,
                                  child: Align(
                                    alignment: Alignment.topCenter,
                                    child: UpdateBanner(updater),
                                  ),
                                ),
                              if (widget.capture case final capture?)
                                Positioned(
                                  top: 12,
                                  right: 16,
                                  left: 16,
                                  bottom: 12,
                                  child: Align(
                                    alignment: Alignment.topRight,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        if (_callDetection
                                            case final detection?)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              bottom: 8,
                                            ),
                                            child: CallPromptHost(
                                              detection: detection,
                                            ),
                                          ),
                                        Flexible(
                                          child: _headsUpPopups(capture),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_settingsVisited)
                    Visibility(
                      visible: _settingsOpen,
                      maintainState: true,
                      child: SettingsOverlayHost(
                        onClose: () => setState(() => _settingsOpen = false),
                        child: DesktopSettingsPage(
                          key: _settingsKey,
                          controller: c,
                          profiles: _speech?.profiles,
                          capture: widget.capture,
                          headsUpSetting: _headsUpSetting(),
                          callDetectionSetting: switch (_callDetection) {
                            final detection? => CallDetectionSettingsSection(
                              detection: detection,
                            ),
                            null => null,
                          },
                          headsUpReminders: HeadsUpReminderSettings(
                            detector: _headsUp,
                            calendarConnected: () =>
                                IntegrationsHeadsUpCalendar(c.integrations)
                                    .connected,
                          ),
                          uiPreferences: widget.uiPreferences,
                          screenPrivacy: _screenPrivacy,
                          retention: _retention,
                          resetWorkspace: widget.reopenWorkspace == null
                              ? null
                              : _resetWorkspace,
                          onOpenHeadsUpReview: () =>
                              unawaited(_openHeadsUp(null)),
                          updater: widget.updater,
                          leave: () => setState(() => _settingsOpen = false),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// What a find palette opened from the sidebar searches.
enum _FindScope { all, meetings, transcripts }

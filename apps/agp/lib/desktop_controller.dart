import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'desktop_embeddings.dart';
import 'desktop_integrations.dart';
import 'desktop_investigation_continuation.dart';
import 'desktop_note_corrections.dart';
import 'desktop_note_evidence.dart';
import 'desktop_note_suggestions.dart';
import 'desktop_notes.dart';
import 'desktop_notes_timeline.dart';
import 'desktop_personal_memory.dart';
import 'desktop_personal_memory_synthesis.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_synthesis.dart';
import 'memory_preflight.dart';
import 'transcript_limits.dart';

export 'desktop_provider_profiles.dart' show SessionProvider;

String newId() =>
    'd${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';

typedef _SynthesisAuthorization = ({
  ProviderRoute route,
  LiveProvider provider,
  bool inherited,
  String nonce,
  String proof,
});

class SavedTurn {
  SavedTurn(this.runId, this.question, {this.submissionSequence});
  final int? submissionSequence;
  SavedTurn atSequence(int? sequence) =>
      SavedTurn(runId, question, submissionSequence: sequence)
        ..encodedAnswer = encodedAnswer
        ..status = status
        ..reason = reason
        ..bookmarked = bookmarked
        .._partialEvidence = _partialEvidence;

  final String runId, question;
  AnswerPresentation? get presentation {
    final saved = answer;
    if (saved == null || !saved.containsKey('presentation')) return null;
    return AnswerPresentation.restore(
      saved['presentation'],
      (saved['evidence'] as List<Object?>).map(
        (ref) => SourceRef.fromJson(ref as Map<String, dynamic>),
      ),
    );
  }

  List<NoteLink> get noteLinks => decodeNoteLinks(answer?['noteLinks']);
  List<NoteCitation> get noteCitations =>
      _decodeNoteCitations(answer?['noteEvidence']);
  List<PersonalMemoryCitation> get personalCitations =>
      _decodePersonalCitations(answer?['personalEvidence']);
  String? get meetingNoteText {
    final saved = answer;
    if (saved == null) return null;
    if (saved['meetingText'] case final String text) {
      return text.isEmpty ? null : text;
    }
    // A mixed reply's local preference is never attributed to a meeting.
    if (saved.containsKey('personalEvidence')) return null;
    return saved['text'] as String;
  }

  String encodedAnswer = '';
  RunStatus status = RunStatus.queued;
  String reason = '';
  bool bookmarked = false;
  PartialInvestigationEvidence? _partialEvidence;
  List<SourceRef> get partialEvidence =>
      status == RunStatus.failed && reason == 'deadline'
      ? List.unmodifiable(
          _partialEvidence?.passages.map(_partialSourceRef) ?? [],
        )
      : const [];

  Map<String, dynamic>? get answer {
    if (status != RunStatus.succeeded || encodedAnswer.isEmpty) return null;
    final decoded = jsonDecode(encodedAnswer) as Map<String, dynamic>;
    final version = decoded['version'];
    if ((version != 1 && version != 2) ||
        (version == 2 && decoded['internalOperations'] is! int) ||
        decoded['text'] is! String ||
        decoded['provider'] is! String ||
        decoded['model'] is! String ||
        decoded['modelCalls'] is! int ||
        decoded['toolCalls'] is! int ||
        decoded['sourceSequence'] is! int ||
        decoded['evidence'] is! List<dynamic>) {
      throw const FormatException('Unsupported desktop answer envelope');
    }
    for (final value in decoded['evidence'] as List<dynamic>) {
      SourceRef.fromJson(value as Map<String, dynamic>);
    }
    _decodeNoteCitations(decoded['noteEvidence']);
    _decodePersonalCitations(decoded['personalEvidence']);
    if (decoded.containsKey('meetingText') &&
        decoded['meetingText'] is! String) {
      throw const FormatException('Unsupported meeting answer text');
    }
    return Map.unmodifiable(decoded);
  }

  static List<NoteCitation> _decodeNoteCitations(Object? value) => [
    for (final item in value as List<Object?>? ?? const [])
      NoteCitation.fromJson(item as Map<String, dynamic>),
  ];

  static List<PersonalMemoryCitation> _decodePersonalCitations(Object? value) =>
      [
        for (final item in value as List<Object?>? ?? const [])
          PersonalMemoryCitation.fromJson(item as Map<String, dynamic>),
      ];

  String get failureDescription {
    if (reason == 'child_result_budget') {
      return 'The archive investigation returned more evidence than the assistant can use in one answer. Ask a narrower question.';
    }
    final code = reason.startsWith('child_') ? reason.substring(6) : reason;
    return switch (code) {
      'provider_http' || 'provider_protocol_or_transport' => 'The provider request failed. Check network, model ID and account availability.',
      'provider_auth' => 'The provider rejected the key or its permissions. Reconnect with an authorized key.',
      'provider_billing_not_active' => 'Billing is inactive for this provider. Check the provider account before sending again.',
      'provider_rate_limit' => 'The provider rate limit was reached. Wait before explicitly sending again.',
      'stale_context_retry' => 'Chat history or archive evidence changed during this investigation. Send the question again to use the current context.',
      'deadline' || 'provider_timeout' =>
        'The request timed out. Provider charges may still apply.',
      'investigation_progress_unavailable' => 'Saved progress is no longer usable. Restart to search the current archive.',
      'encoding_budget' =>
        'The investigation reached its local semantic search limit.',
      'encoding_input_budget' =>
        'The semantic search query was too long. Try a shorter question.',
      'model_budget' || 'tool_budget' || 'provider_request_budget' => 'An earlier attempt stopped at its work limit. You can continue the investigation.',
      'context_budget' => 'The investigation exceeded the amount of text it can process at once. Ask a narrower question.',
      'tool_result_context_budget' => 'The retrieved evidence exceeded the investigation’s text limit. Ask about a specific meeting, topic, or time range.',
      'provider_input_budget' || 'provider_context_overflow' => 'The current question and working context could not fit the selected model.',
      'investigation_repeated_action' => 'The model repeated the same action without making progress. You can continue from the saved work.',
      'provider_status' ||
      'model_protocol' ||
      'malformed_input_or_output' ||
      'provider_unsupported_part' => 'The model response did not match the adapter protocol. Check model compatibility.',
      _ => 'Investigation stopped ($reason). No automatic retry was made.',
    };
  }
}

// New source-free replies can carry dialogue. Older uncited answers have no
// provenance marker, so keep the historical evidence requirements for them.
HistoricalAnswer? _decodeContextAnswer(String encoded) {
  final answer = jsonDecode(encoded);
  if (answer case {'version': 2, 'automaticContext': false}) return null;
  if (answer case {
    'version': 2,
    'automaticContext': true,
    'text': final String text,
    'evidence': [],
  }) {
    return HistoricalAnswer(text);
  }
  return HistoricalAnswer.decodeInvestigation(encoded);
}

SourceRef _partialSourceRef(InvestigationPassageRef ref) => SourceRef(
  sourceId: ref.sourceId,
  revision: ref.revision,
  startUtf16: ref.startUtf16,
  endUtf16: ref.endUtf16,
);

final class _ArchiveEvidenceReader implements ContextEvidenceReader {
  _ArchiveEvidenceReader(this.memory);

  final MemoryStore memory;

  @override
  Future<int> version() => memory.sequence;

  @override
  Future<bool> isEligible(ContextSourceRef ref) async {
    final head = await memory.readSource(ref.sourceId);
    if (head?.state != SourceState.active) return false;
    if (head!.input.revision == ref.revision) return true;
    return ref.historical &&
        (await memory.readSource(
              ref.sourceId,
              revision: ref.revision,
            ))?.state ==
            SourceState.active;
  }

  // Desktop investigations obtain fresh passages through the memory agent.
  @override
  Future<String?> readExcerpt(ContextSourceRef ref) async => null;
}

String? _askContextFailure(Object error) => switch (error) {
  ChatContextException(:final failure) => switch (failure) {
    ContextFailure.cancelled => 'cancelled',
    ContextFailure.requestTooLarge => 'context_budget',
    ContextFailure.staleChat ||
    ContextFailure.staleEvidence => 'stale_context_retry',
  },
  MemoryException(code: 'context_conflict' || 'policy_denied') =>
    'stale_context_retry',
  _ => null,
};

/// Owns all disk/provider activity. The UI never handles database queries or
/// transport execution. Investigations and synthesis serialize provider work.
class DesktopController extends ChangeNotifier {
  DesktopController._(
    this.directory,
    this.memory,
    this.chat,
    this._lock,
    this._openEmbeddingWorker,
    this._providerProfiles,
    this.personalMemory,
    this.integrations,
    this._archiveComponentAnswers,
  );
  final Directory directory;
  final DesktopIntegrations integrations;
  final bool _archiveComponentAnswers;
  final MemoryStore memory;
  final Future<DesktopEmbeddingWorker> Function(Directory)?
  _openEmbeddingWorker;
  late final embeddings = DesktopEmbeddings(
    directory,
    memory,
    newId,
    () => !_closing && !providerBusy && _sourceBatches == 0,
    () {
      if (!_closing) notifyListeners();
    },
    openWorker: _openEmbeddingWorker,
  );
  final ChatStore chat;
  final DesktopPersonalMemory personalMemory;
  bool _personalMemoryEnabled = false;
  bool get personalMemoryEnabled => _personalMemoryEnabled;
  Completer<void>? _turnChange;
  Completer<void>? _meetingDeletion;
  Set<String> _deletedMeetings = {};
  Set<String> get deletedMeetings => Set.unmodifiable(_deletedMeetings);
  bool get deletingMeeting => _meetingDeletion != null;
  String? meetingDeletionError;
  bool personalMemoryLearning = false;
  String? personalMemoryError;
  final RandomAccessFile _lock;
  late WriterToken _writer;
  final ProviderProfiles _providerProfiles;
  Completer<void>? _profileChange;
  bool get changingProvider => _profileChange != null;
  List<ProviderProfile> get providerProfiles => _providerProfiles.profiles;
  bool get providerKeyringCleanupPending => _providerProfiles.cleanupPending;
  String? providerKeyringCleanupError;
  String? get providerProfilesError => _providerProfiles.loadError;
  String? _connectedProfileId;
  String? get connectedProfileId => _connectedProfileId;
  SessionProvider? _configuration;
  SessionProvider? get configuration => _configuration;

  ProviderRoute? _headsUpRoute;
  ProviderCredential? _headsUpCredential;
  SessionProvider? _headsUpSession;

  /// A stable session lets capture fence results from a superseded route.
  SessionProvider? get headsUpProvider {
    if (_closing || changingProvider) return null;
    final route = providerRoute(ProviderRole.headsUp);
    if (route == null) {
      _headsUpRoute = null;
      _headsUpCredential = null;
      _headsUpSession = null;
      return configuration;
    }
    final credential = _connectionCredentials[route.connectionId];
    if (_headsUpRoute != route || !identical(_headsUpCredential, credential)) {
      _headsUpRoute = route;
      _headsUpCredential = credential;
      _headsUpSession = _resolveRoute(route);
    }
    return _headsUpSession;
  }

  final _connectionCredentials = <String, ProviderCredential>{};

  ProviderRoute? providerRoute(ProviderRole role) =>
      _providerProfiles.route(role);
  List<ProviderRoute> configuredRoutes(ProviderRole role) => {
    for (final profile in providerProfiles)
      if (role.supports(profile.provider))
        for (final model in profile.models)
          if (model.capability.supports(role))
            (
              connectionId: profile.id,
              model: model.id,
              upstream: model.upstream,
            ),
  }.toList();

  List<ProviderRoute> readyRoutes(ProviderRole role) =>
      configuredRoutes(role)
          .where((route) => connectionAuthorized(route.connectionId))
          .toList();

  String routeLabel(ProviderRoute route) =>
      '${_providerProfiles.find(route.connectionId).name} · ${route.model}'
      '${route.upstream == null ? "" : " via ${route.upstream}"}';

  Future<void> setConnectionModels(String id, List<ConnectionModel> models) =>
      _changeProviderProfile(() => _providerProfiles.setModels(id, models));

  Future<void> importLegacySpeechConnections(
    List<LegacySpeechConnection> profiles,
  ) => _changeProviderProfile(
    () => _providerProfiles.importLegacySpeech(profiles),
  );

  bool connectionAuthorized(String id) =>
      _connectionCredentials.containsKey(id);
  ProviderCredential? connectionCredential(String id) =>
      _connectionCredentials[id];

  /// Resolves only explicitly authorized sessions. An assigned but
  /// disconnected route stays unavailable until that connection is unlocked.
  SessionProvider? providerForRole(ProviderRole role) {
    if (role == ProviderRole.chat) return configuration;
    if (role == ProviderRole.headsUp) return headsUpProvider;
    final route = providerRoute(role);
    return route == null
        ? (role.inheritsChat ? configuration : null)
        : _resolveRoute(route);
  }

  final _resolvedRoutes = <ProviderRoute, SessionProvider>{};

  SessionProvider? _resolveRoute(ProviderRoute route) {
    final credential = _connectionCredentials[route.connectionId];
    if (credential == null) return null;
    final prior = _resolvedRoutes[route];
    if (prior != null && identical(prior.credential, credential)) return prior;
    return _resolvedRoutes[route] = SessionProvider.withCredential(
      route.model,
      credential,
      upstream: route.upstream,
    );
  }

  Future<void> authorizeConnection(String id, {String? sessionKey}) =>
      _changeProviderProfile(() async {
        final credential = await _providerProfiles.authorize(
          id,
          sessionKey: sessionKey,
        );
        if (!_closing) {
          _connectionCredentials[id] = credential;
          _connectionUpdated(id);
        }
      });

  Future<void> disconnectConnection(String id) =>
      _changeProviderProfile(() async {
        _connectionCredentials.remove(id);
        _connectionUpdated(id);
      });

  Future<void> assignProviderRole(ProviderRole role, ProviderRoute? route) =>
      _changeProviderProfile(() async {
        if (providerRoute(role) == route) return;
        _resolvedRoutes.removeWhere((key, _) => key == providerRoute(role));
        await _providerProfiles.assign(role, route);
        if (role == ProviderRole.chat) {
          _setConnection(
            route == null ? null : _resolveRoute(route),
            profileId: route?.connectionId,
          );
        } else if (role == ProviderRole.memory) {
          _resetMemoryConsent();
        }
      });

  void _connectionUpdated(String id) {
    _resolvedRoutes.removeWhere((route, _) => route.connectionId == id);
    final route = providerRoute(ProviderRole.chat);
    if (route?.connectionId == id) {
      _setConnection(_resolveRoute(route!), profileId: id);
    } else if (_connectedProfileId == id) {
      _setConnection(null);
    }
    if (providerRoute(ProviderRole.memory)?.connectionId == id) {
      _resetMemoryConsent();
    }
  }

  void _resetMemoryConsent() {
    _stopBackgroundSynthesis();
    _personalMemoryEnabled = false;
    personalMemoryError = null;
    _backgroundSynthesisError = null;
    _noteSuggestions?.connectionChanged();
  }

  ({SessionProvider provider, http.Client? client})? _backgroundConsent;
  _SynthesisAuthorization? _savedSynthesisAuthorization;
  http.Client? _backgroundClient;
  bool _backgroundFailurePaused = false;
  File get _synthesisPreference =>
      File(p.join(directory.path, 'background-synthesis.json'));
  Future<void>? _backgroundDrain;
  CancellationController? _backgroundCancellation;
  Timer? _backgroundLeaseWake;
  bool _backgroundWake = false;
  int _sourceBatches = 0;
  Completer<void>? _sourcesSaved;
  int _backgroundSynthesisRevision = 0;
  String? _backgroundSynthesisError;
  bool get backgroundSynthesisEnabled =>
      _savedSynthesisAuthorization != null || _backgroundConsent != null;
  bool get backgroundSynthesisWaiting =>
      _savedSynthesisAuthorization != null &&
      _backgroundConsent == null &&
      !_backgroundFailurePaused;
  bool get backgroundSynthesisPaused => _backgroundFailurePaused;
  bool get backgroundSynthesisRunning => _backgroundCancellation != null;
  bool get providerBusy =>
      busy ||
      changingProvider ||
      _noteSuggestions?.running == true ||
      backgroundSynthesisRunning ||
      _turnChange != null ||
      deletingMeeting;
  int get backgroundSynthesisRevision => _backgroundSynthesisRevision;
  String? get backgroundSynthesisError => _backgroundSynthesisError;
  List<Meeting> meetings = [];
  List<SourceSnapshot> sources = [];
  List<SavedTurn> turns = [];
  List<Object> timeline = [];
  DesktopNotes? _notes;
  DesktopNotes get notes => _notes!;
  DesktopNoteSuggestions? _noteSuggestions;
  DesktopNoteSuggestions get noteSuggestions => _noteSuggestions ??=
      DesktopNoteSuggestions(
        notes,
        memory,
        directory,
        connection: () => providerForRole(ProviderRole.memory),
        canStart: () => !_closing && !providerBusy,
        newId: newId,
      )..addListener(() {
        if (_closing) return;
        notifyListeners();
        if (_noteSuggestions?.running != true) {
          _scheduleBackgroundSynthesis();
          embeddings.wake();
        }
      });
  Future<void>? _recordingTimelineWrite;
  bool _recordingTimelinePending = false;
  String? recordingTimelineError;

  void captureTimelineChanged() {
    _recordingTimelinePending = true;
    if (_closing || busy || _recordingTimelineWrite != null) return;
    _recordingTimelineWrite = _syncRecordingTimeline().whenComplete(() {
      _recordingTimelineWrite = null;
      if (_recordingTimelinePending) captureTimelineChanged();
    });
  }

  Future<void> _syncRecordingTimeline({bool project = true}) async {
    _recordingTimelinePending = false;
    try {
      final newCaptures = project
          ? notes
                .pendingEvents()
                .where((event) => event.phase == 'started')
                .map((event) => event.meetingId)
                .toSet()
          : null;
      for (final capture in notes.captures) {
        if ((newCaptures == null || newCaptures.contains(capture.id)) &&
            RegExp(r'^capture-\d+-[a-f0-9]+$').hasMatch(capture.id)) {
          await memory.putMeetingIfAbsent(
            recordingMeeting(capture.id, capture.startedAt),
          );
        }
      }
      await flushRecordingTimeline(notes, chat, _writer, branch);
      recordingTimelineError = null;
      if (project && !_closing && !busy) await refresh();
    } catch (_) {
      recordingTimelineError =
          'Recording activity is saved locally and waiting to sync to chat.';
      if (!_closing) notifyListeners();
    }
  }

  Meeting? selectedMeeting;
  SourceSnapshot? selectedSource;
  bool busy = false;
  String? error;
  CancellationController? _cancellation;
  Completer<void>? _active;
  bool _closing = false;
  Future<void>? _closeFuture;
  String? _activeRunId;
  Future<void>? _cancelWrite;
  @visibleForTesting
  Future<void> Function()? beforeProviderDispatch;
  @visibleForTesting
  Future<void> Function()? beforeAnswerCommit;
  @visibleForTesting
  Future<void> Function()? beforePartialEvidenceCommit;
  @visibleForTesting
  Duration? investigationTimeout;
  static const investigationTokenInterval = 100000;
  @visibleForTesting
  int investigationTokenStep = investigationTokenInterval;
  InvestigationTokens? _checkInTokens;

  InvestigationTokens? investigationCheckInUsage(String runId) =>
      _activeRunId == runId && _checkInDecision != null
      ? _checkInTokens
      : _pendingInvestigations[runId]?.tokens;
  Completer<void>? _checkInDecision;

  bool isInvestigationCheckIn(String runId) =>
      (_activeRunId == runId && _checkInDecision != null) ||
      _pendingInvestigations[runId]?.awaitingCheckIn == true;
  late final _investigations = DesktopInvestigationContinuations(directory);
  Map<String, DesktopInvestigationContinuation> _pendingInvestigations = {};
  Timer? _investigationExpiry;
  Map<String, List<String>> _investigationGroups = {};
  @visibleForTesting
  DateTime Function() investigationClock = DateTime.now;

  String _writerRoute(SessionProvider provider) =>
      jsonEncode([provider.provider.name, provider.modelId, provider.upstream]);

  bool hasSavedWriterHandoff(String runId) {
    final saved = _pendingInvestigations[runId];
    return saved != null && hasSavedInvestigationWriter(saved.work);
  }

  bool canContinueInvestigation(String runId) {
    final pending = _pendingInvestigations[runId];
    final config = configuration;
    return pending != null &&
        (!hasSavedWriterHandoff(runId) ||
            config == null ||
            pending.writerRoute == _writerRoute(config)) &&
        !pending.expired(investigationClock()) &&
        (pending.awaitingCheckIn || pending.work.isNotEmpty);
  }

  Future<void> continueInvestigation(
    String runId, {
    http.Client? client,
  }) async {
    if (_closing) return;
    final decision = _checkInDecision;
    if (_activeRunId == runId && decision != null) {
      if (!decision.isCompleted) decision.complete();
      return;
    }
    if (providerBusy || configuration == null) return;
    final saved = _pendingInvestigations[runId];
    if (saved == null || !canContinueInvestigation(runId)) return;
    final origin = turns.firstWhere((turn) => turn.runId == runId);
    await _ask(
      origin.question,
      client: client,
      continuation: saved,
      retryRunId: runId,
      originSequence: origin.submissionSequence,
    );
  }

  bool canRestartInvestigation(String runId) {
    final turn = turns.where((turn) => turn.runId == runId).firstOrNull;
    return turn != null &&
        !canContinueInvestigation(runId) &&
        investigationMayRetry((status: turn.status, reason: turn.reason));
  }

  Future<void> restartInvestigation(String runId, {http.Client? client}) async {
    if (_closing ||
        providerBusy ||
        configuration == null ||
        !canRestartInvestigation(runId)) {
      return;
    }
    final turn = turns.firstWhere((turn) => turn.runId == runId);
    await _ask(
      turn.question,
      client: client,
      continuation: _pendingInvestigations[runId]?.withoutWork(),
      retryRunId: runId,
      originSequence: turn.submissionSequence,
    );
  }

  Future<void> discardInvestigation(String runId) async {
    if (_closing) return;
    if (_activeRunId == runId && _checkInDecision != null) {
      cancel();
      final active = _active;
      await active?.future;
    } else if (providerBusy) {
      return;
    }
    final saved = _pendingInvestigations.remove(runId);
    if (saved != null) {
      if (hasSavedInvestigationWriter(saved.work) && saved.tokens != null) {
        // Discard the answer handoff while retaining an unknown dispatch charge.
        final accounting = saved.withoutWork(keepCheckIn: false);
        await _investigations.save(accounting);
        _pendingInvestigations[runId] = accounting;
      } else {
        await _investigations.remove(saved.origin);
      }
    }
    if (!_closing) notifyListeners();
  }

  String? _savedOverview;
  ({int visited, int total})? _overviewProgress;
  ({int visited, int total})? get overviewProgress => _overviewProgress;
  ({int visited, int total})? get pendingOverview {
    final saved = _savedOverview;
    if (saved == null) return null;
    final decoded = jsonDecode(saved);
    if (decoded case {
      'version': 1,
      'complete': false,
      'offset': final int visited,
      'total': final int total,
    }) {
      return (visited: visited, total: total);
    }
    return null;
  }

  File get _overviewFile =>
      File(p.join(directory.path, 'meeting-overview.json'));

  Future<String?> _readOverviewCheckpoint(Map<String, SavedTurn> byRun) async {
    if (!await _overviewFile.exists() || await _overviewFile.length() > 9000) {
      return null;
    }
    try {
      final entry = jsonDecode(await _overviewFile.readAsString());
      if (entry is! Map) return null;
      final turn = byRun[entry['runId']];
      if (turn == null) return null;
      // Publication supersedes the in-flight checkpoint for the same run.
      final checkpoint =
          turn.answer?['meetingOverviewCheckpoint'] ?? entry['checkpoint'];
      if (checkpoint is! String || jsonDecode(checkpoint) is! Map) return null;
      return checkpoint;
    } on FormatException {
      return null;
    }
  }

  static const branch = 'desktop-main';

  static Future<DesktopController> open(
    Directory directory, {
    Future<DesktopEmbeddingWorker> Function(Directory)? openEmbeddingWorker,
    ProviderKeyring providerKeyring = const LinuxProviderKeyring(),
    DesktopIntegrations? integrations,
    bool archiveComponentAnswers = false,
  }) async {
    await directory.create(recursive: true);
    // Protect private transcripts and request metadata from other OS accounts.
    if (Platform.isLinux) {
      final result = await Process.run('chmod', ['700', directory.path]);
      if (result.exitCode != 0) {
        throw StateError('Cannot protect support directory');
      }
    }
    final lock = await File(p.join(directory.path, 'desktop.lock'))
        .open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive);
    } catch (_) {
      await lock.close();
      throw StateError('AGP is already open for this support directory.');
    }
    late final DesktopPersonalMemory personalMemory;
    try {
      validateMemoryOwnership(File(p.join(directory.path, 'memory.sqlite')));
      personalMemory = DesktopPersonalMemory.open(
        p.join(directory.path, 'personal-memory.sqlite'),
      );
    } catch (_) {
      await lock.unlock();
      await lock.close();
      rethrow;
    }
    final controller = DesktopController._(
      directory,
      MemoryStore.open(File(p.join(directory.path, 'memory.sqlite'))),
      ChatStore.open(File(p.join(directory.path, 'chat.sqlite'))),
      lock,
      openEmbeddingWorker,
      ProviderProfiles(directory, providerKeyring),
      personalMemory,
      integrations ?? DesktopIntegrations(directory),
      archiveComponentAnswers,
    );
    try {
      controller._writer = await controller.chat.acquireWriter(newId());
      await controller.chat.recoverInterrupted(controller._writer);
      final events = await controller._events();
      if (events.isEmpty) {
        await controller.chat.createConversation(
          controller._writer,
          conversationId: 'desktop',
          branchId: branch,
          title: 'Meeting investigations',
        );
      }
      // Queued work is never retried on startup, including crash-before-start.
      for (final event in events) {
        if (event.data case UserSubmitted(:final runId)) {
          if ((await controller.chat.run(runId)).status == RunStatus.queued) {
            await controller.chat.cancel(controller._writer, runId);
          }
        }
      }
      controller._notes = DesktopNotes.open(directory);
      controller._deletedMeetings = await controller.memory.deletedMeetingIds();
      for (final id in controller._deletedMeetings) {
        controller.notes.deleteMeeting(id);
        await controller.chat.retireMeetingActivity(controller._writer, id);
      }
      controller.notes.recoverInterruptedCaptures();
      await controller._syncRecordingTimeline(project: false);
      await controller._protectPersonalSources();
      await controller.refresh();
      await controller._providerProfiles.load();
      await controller._restoreBackgroundSynthesis();
      await controller.embeddings.restore();
      return controller;
    } catch (_) {
      await controller.close();
      rethrow;
    }
  }

  bool _privateSubmission(String text) =>
      permitsPersonalMemoryLearning(text) ||
      personalForgetSelector(text) != null ||
      personalMemory.isForgottenSubmission(text);

  int? _firstPrivateSequence;

  Future<void> _protectPersonalSources() async {
    final submissions = {...personalMemory.protectedSubmissions};
    // Older desktop versions could journal a teaching turn as ordinary
    // conversation even when learning was disabled or returned no proposal.
    _firstPrivateSequence = null;
    for (final event in await _events()) {
      if (event.data case UserSubmitted(:final submissionId, :final text)
          when submissions.contains(submissionId) || _privateSubmission(text)) {
        submissions.add(submissionId);
        _firstPrivateSequence ??= event.sequence;
      }
    }
    if (submissions.isEmpty) return;
    await chat.withholdPriorSubmissions(
      _writer,
      branchId: branch,
      submissionIds: submissions,
    );
  }

  Future<List<ChatEvent>> _events() async {
    final events = <ChatEvent>[];
    var cursor = 0;
    while (true) {
      final page = await chat.replay(
        afterSequence: cursor,
        limit: 1000,
        branchId: branch,
      );
      events.addAll(page);
      if (page.length < 1000) break;
      cursor = page.last.sequence;
    }
    return events;
  }

  Future<void> refresh({bool notify = true}) async {
    final all = <Meeting>[];
    while (true) {
      final page = await memory.listMeetings(offset: all.length);
      all.addAll(page);
      if (page.length < 100) break;
    }
    meetings = all;
    final byRun = <String, SavedTurn>{};
    final liveSubmissions = <String, String>{};
    final items = <Object>[];
    final lineage = <String, String>{};
    for (final event in await _events()) {
      switch (event.data) {
        case UserSubmitted(:final runId, :final submissionId, :final text):
          liveSubmissions[submissionId] = text;
          final turn = SavedTurn(
            runId,
            text,
            submissionSequence: event.sequence,
          );
          byRun[runId] = turn;
          items.add(turn);
        case LegacyInvestigationLinked(:final originRunId, :final attemptRunId):
          lineage[attemptRunId] = originRunId;
        case final MeetingActivity activity
            when activity.kind.isRecording &&
                !_deletedMeetings.contains(activity.meetingId):
          items.add(activity);
        case TextAppended(:final runId, :final text):
          byRun[runId]?.encodedAnswer += text;
        case RunChanged(:final runId, :final status, :final reason):
          if (status == RunStatus.running) {
            byRun[runId]?._partialEvidence = null;
          }
          byRun[runId]?.status = status;
          byRun[runId]?.reason = reason;
        case final PartialInvestigationEvidence evidence:
          byRun[evidence.runId]?._partialEvidence = evidence;
        case TurnBookmarkChanged(:final runId, :final bookmarked):
          byRun[runId]?.bookmarked = bookmarked;
        case TurnDeleted(:final runId):
          items.remove(byRun.remove(runId));
        default:
          break;
      }
    }
    personalMemory.reconcileSubmissions(liveSubmissions);
    // Keep all canonical events, including the older separately submitted
    // attempts. Only an explicit checkpoint or journal link joins turns.

    // Fail closed at load, before UI rendering, on unsupported completed payloads.
    for (final turn in byRun.values) {
      if (turn.status == RunStatus.succeeded && turn.answer == null) {
        throw const FormatException('Completed run has no answer envelope');
      }
    }
    _savedOverview =
        await _readOverviewCheckpoint(byRun) ??
        byRun.values
            .toList()
            .reversed
            .map((turn) => turn.answer?['meetingOverviewCheckpoint'])
            .whereType<String>()
            .firstOrNull;
    _pendingInvestigations = await _investigations.refresh(
      {
        for (final turn in byRun.values)
          turn.runId: (status: turn.status, reason: turn.reason),
      },
      now: investigationClock(),
      hasProgress: (work) => hasUsableInvestigationWork(memory, work),
      linkLegacy: (origin, attempt) async {
        final first = byRun[origin]!;
        final next = byRun[attempt]!;
        if (lineage.containsKey(attempt) ||
            first.submissionSequence! >= next.submissionSequence! ||
            first.question != next.question) {
          return;
        }
        await chat.linkLegacyInvestigation(
          _writer,
          branchId: branch,
          originRunId: origin,
          attemptRunId: attempt,
        );
        lineage[attempt] = origin;
      },
    );
    String root(String id) {
      var current = id;
      while (lineage.containsKey(current)) {
        current = lineage[current]!;
      }
      return current;
    }

    final groups = <String, List<String>>{};
    for (final id in byRun.keys) {
      groups.putIfAbsent(root(id), () => []).add(id);
    }
    _investigationGroups = {
      for (final group in groups.values) group.last: group,
    };
    timeline = [];
    for (final item in items) {
      if (item is! SavedTurn) {
        timeline.add(item);
        continue;
      }
      final group = groups[item.runId];
      if (group == null) continue;
      timeline.add(
        group.length == 1
            ? item
            : byRun[group.last]!.atSequence(item.submissionSequence),
      );
    }
    turns = timeline.whereType<SavedTurn>().toList();
    _investigationExpiry?.cancel();
    void expireInvestigations() {
      if (_closing) return;
      if (providerBusy) {
        _investigationExpiry = Timer(
          const Duration(seconds: 1),
          expireInvestigations,
        );
      } else {
        unawaited(refresh());
      }
    }

    final expirations = _pendingInvestigations.values
        .where((entry) => !entry.awaitingCheckIn)
        .map((entry) => entry.expiresAt)
        .toList();
    if (!_closing && expirations.isNotEmpty) {
      final next = expirations.reduce((a, b) => a.isBefore(b) ? a : b);
      _investigationExpiry = Timer(
        next.difference(investigationClock()),
        expireInvestigations,
      );
    }
    if (notify) notifyListeners();
  }

  void configure(SessionProvider? value) {
    if (_closing || busy || changingProvider) return;
    if (value?.provider.speechOnly == true) {
      throw const ProviderProfileException('Choose a chat model.');
    }
    _setConnection(value);
    _syncBackgroundSynthesis();
    notifyListeners();
  }

  void _setConnection(SessionProvider? value, {String? profileId}) {
    if (providerRoute(ProviderRole.memory) == null) _stopBackgroundSynthesis();
    _configuration = value;
    _noteSuggestions?.connectionChanged();
    _personalMemoryEnabled = false;
    personalMemoryError = null;
    _connectedProfileId = profileId;
    _backgroundSynthesisError = null;
  }

  Future<void> connectProviderProfile(String id, {String? sessionKey}) =>
      _changeProviderProfile(() async {
        final credential = await _providerProfiles.authorize(
          id,
          sessionKey: sessionKey,
        );
        final profile = _providerProfiles.find(id);
        if (profile.provider.speechOnly) {
          throw const ProviderProfileException('Choose a chat connection.');
        }
        final saved = providerRoute(ProviderRole.chat);
        final connection = saved?.connectionId == id
            ? SessionProvider.withCredential(
                saved!.model,
                credential,
                upstream: saved.upstream,
              )
            : SessionProvider.withCredential(profile.modelId, credential);
        if (!_closing) {
          _connectionCredentials[id] = credential;
          _setConnection(connection, profileId: id);
        }
      });

  Future<void> saveProviderProfile({
    String? id,
    required String name,
    required LiveProvider provider,
    required String model,
    required ProfileKeyChange keyChange,
    required String key,
    bool authorizeForSession = false,
  }) => _changeProviderProfile(() async {
    final credential = authorizeForSession
        ? ProviderCredential(provider, key)
        : null;
    final saved = await _providerProfiles.save(
      id: id,
      name: name,
      provider: provider,
      model: model,
      keyChange: keyChange,
      key: key,
    );
    if (credential != null && !_closing) {
      _connectionCredentials[saved.id] = credential;
    } else if (id != null) {
      _connectionCredentials.remove(id);
    }
    if (id != null || credential != null) _connectionUpdated(saved.id);
    if (saved.retiredKey) await _cleanProviderKeyring();
  });

  Future<void> deleteProviderProfile(String id) =>
      _changeProviderProfile(() async {
        if (ProviderRole.values.any(
          (role) => providerRoute(role)?.connectionId == id,
        )) {
          throw const ProviderProfileException(
            'Remove this connection from its roles before deleting it.',
          );
        }
        final retiredKey = await _providerProfiles.delete(id);
        _connectionCredentials.remove(id);
        _connectionUpdated(id);
        if (retiredKey) await _cleanProviderKeyring();
      });

  Future<void> retryProviderKeyringCleanup() =>
      _changeProviderProfile(_cleanProviderKeyring);

  Future<void> _cleanProviderKeyring() async {
    try {
      await _providerProfiles.cleanUp();
      providerKeyringCleanupError = null;
    } on ProviderProfileException catch (error) {
      providerKeyringCleanupError = error.message;
    }
  }

  Future<void> _changeProviderProfile(Future<void> Function() operation) async {
    if (_closing || busy || changingProvider) {
      throw const ProviderProfileException(
        'Wait for current AGP work to finish.',
      );
    }
    final change = _profileChange = Completer<void>();
    notifyListeners();
    try {
      await operation();
    } finally {
      _profileChange = null;
      change.complete();
      _syncBackgroundSynthesis();
      _scheduleBackgroundSynthesis();
      embeddings.wake();
      if (!_closing) notifyListeners();
    }
  }

  ProviderRoute? get _synthesisRoute =>
      providerRoute(ProviderRole.memory) ?? providerRoute(ProviderRole.chat);

  bool _matchesSynthesisRoute(_SynthesisAuthorization saved) =>
      saved.route == _synthesisRoute &&
      saved.inherited == (providerRoute(ProviderRole.memory) == null) &&
      providerProfiles.any(
        (profile) =>
            profile.id == saved.route.connectionId &&
            profile.provider == saved.provider,
      );

  Future<void> _restoreBackgroundSynthesis() async {
    try {
      if (!await _synthesisPreference.exists() ||
          await _synthesisPreference.length() > 4096) {
        return;
      }
      final data = jsonDecode(await _synthesisPreference.readAsString());
      if (data case {
        'version': 1,
        'connection': final String connection,
        'model': final String model,
        'upstream': final String? upstream,
        'provider': final String provider,
        'inherited': final bool inherited,
        'nonce': final String nonce,
        'proof': final String proof,
      }) {
        final saved = _savedSynthesisAuthorization = (
          route: (connectionId: connection, model: model, upstream: upstream),
          provider: LiveProvider.values.byName(provider),
          inherited: inherited,
          nonce: nonce,
          proof: proof,
        );
        if (!_matchesSynthesisRoute(saved)) {
          _clearBackgroundSynthesisAuthorization();
          return;
        }
        final id = saved.route.connectionId;
        try {
          final credential = await _providerProfiles.authorize(id);
          if (credential.backgroundSynthesisProof(nonce) == proof) {
            _connectionCredentials[id] = credential;
            if (providerRoute(ProviderRole.chat)?.connectionId == id) {
              _setConnection(
                _resolveRoute(providerRoute(ProviderRole.chat)!),
                profileId: id,
              );
            }
          }
        } on Exception {
          // A locked or unavailable key leaves this exact route waiting.
        }
        _syncBackgroundSynthesis();
        _scheduleBackgroundSynthesis();
      }
    } on FormatException {
      _backgroundSynthesisError =
          'Saved background permission could not be read.';
    } on ArgumentError {
      _backgroundSynthesisError = 'Saved background permission is invalid.';
    }
  }

  void _syncBackgroundSynthesis() {
    final saved = _savedSynthesisAuthorization;
    if (saved == null || _closing) return;
    if (!_matchesSynthesisRoute(saved)) {
      _clearBackgroundSynthesisAuthorization();
      return;
    }
    if (_backgroundFailurePaused) return;
    final config = _resolveRoute(saved.route);
    if (config == null ||
        (saved.inherited && !identical(config, configuration)) ||
        config.credential.backgroundSynthesisProof(saved.nonce) !=
            saved.proof) {
      _stopBackgroundSynthesis();
      return;
    }
    _backgroundConsent = (provider: config, client: _backgroundClient);
  }

  void _clearBackgroundSynthesisAuthorization() {
    _stopBackgroundSynthesis();
    _savedSynthesisAuthorization = null;
    _backgroundClient = null;
    _backgroundFailurePaused = false;
    if (_synthesisPreference.existsSync()) _synthesisPreference.deleteSync();
  }

  /// Persist consent only for a named, assigned route. Direct test or legacy
  /// sessions still support explicit in-session authorization.
  void enableBackgroundSynthesis({http.Client? client}) {
    final config = providerForRole(ProviderRole.memory);
    if (_closing || changingProvider || config == null) {
      throw StateError('Connect a provider first.');
    }
    if (backgroundSynthesisEnabled) return;
    final route = _synthesisRoute;
    if (route != null && identical(_resolveRoute(route), config)) {
      final random = Random.secure();
      final nonce = base64Url.encode(
        List.generate(32, (_) => random.nextInt(256)),
      );
      final inherited = providerRoute(ProviderRole.memory) == null;
      final proof = config.credential.backgroundSynthesisProof(nonce);
      final temporary = File('${_synthesisPreference.path}.tmp');
      temporary.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'connection': route.connectionId,
          'model': route.model,
          'upstream': route.upstream,
          'provider': config.provider.name,
          'inherited': inherited,
          'nonce': nonce,
          'proof': proof,
        }),
        flush: true,
      );
      temporary.renameSync(_synthesisPreference.path);
      _savedSynthesisAuthorization = (
        route: route,
        provider: config.provider,
        inherited: inherited,
        nonce: nonce,
        proof: proof,
      );
    }
    _backgroundClient = client;
    _backgroundConsent = (provider: config, client: client);
    _backgroundSynthesisError = null;
    _scheduleBackgroundSynthesis();
    notifyListeners();
  }

  void pauseBackgroundSynthesis() {
    _clearBackgroundSynthesisAuthorization();
    if (!_closing) notifyListeners();
  }

  void retryBackgroundSynthesis() {
    if (!_backgroundFailurePaused || _closing || changingProvider) return;
    _backgroundFailurePaused = false;
    _backgroundSynthesisError = null;
    _syncBackgroundSynthesis();
    _scheduleBackgroundSynthesis();
    notifyListeners();
  }

  void _pauseAfterSynthesisFailure(String message) {
    if (_savedSynthesisAuthorization == null) {
      _clearBackgroundSynthesisAuthorization();
    } else {
      _backgroundFailurePaused = true;
      _stopBackgroundSynthesis();
    }
    _backgroundSynthesisError = message;
  }

  void _stopBackgroundSynthesis() {
    _backgroundConsent = null;
    _backgroundWake = false;
    _backgroundLeaseWake?.cancel();
    _backgroundLeaseWake = null;
    _backgroundCancellation?.cancel();
  }

  /// Wait for the currently scheduled drain. A later source save can wake it
  /// again while the user still has background synthesis enabled.
  Future<void> waitForBackgroundSynthesis() async {
    await _backgroundDrain;
  }

  void _scheduleBackgroundSynthesis() {
    if (_closing || deletingMeeting || _backgroundConsent == null) return;
    _backgroundWake = true;
    if (_backgroundDrain != null ||
        busy ||
        changingProvider ||
        _sourceBatches != 0) {
      return;
    }
    _backgroundLeaseWake?.cancel();
    _backgroundLeaseWake = null;
    // Coalesce successive saves and give foreground actions a turn first.
    _backgroundDrain = Future<void>(_drainBackgroundSynthesis).whenComplete(() {
      _backgroundDrain = null;
      if (_backgroundWake) _scheduleBackgroundSynthesis();
    });
  }

  Future<void> _drainBackgroundSynthesis() async {
    while (_backgroundWake &&
        !_closing &&
        !busy &&
        !changingProvider &&
        !deletingMeeting &&
        _sourceBatches == 0) {
      final consent = _backgroundConsent;
      if (consent == null) return;
      _backgroundWake = false;
      final cancellation = _backgroundCancellation = CancellationController();
      notifyListeners();
      try {
        final outcome = await _runSynthesis(
          consent.provider,
          cancellation.token,
          client: consent.client,
          background: true,
        );
        if (outcome.jobId != null) _backgroundSynthesisRevision++;
        if (cancellation.token.isCancelled) continue;
        final reason = outcome.reason ?? '';
        if (reason == 'executor_failed' ||
            reason == 'execution_timeout' ||
            reason.startsWith('provider_') ||
            reason.startsWith('journal_')) {
          _pauseAfterSynthesisFailure(
            'A synthesis request failed. Check the meeting’s job history and provider settings before retrying.',
          );
        } else if (outcome.status == 'idle') {
          final delay = await memory.timeUntilSynthesisLeaseExpiry();
          if (delay != null && !cancellation.token.isCancelled) {
            _backgroundLeaseWake = Timer(delay, _scheduleBackgroundSynthesis);
          }
        } else {
          _backgroundWake = true;
        }
      } catch (_) {
        if (!cancellation.token.isCancelled) {
          _pauseAfterSynthesisFailure(
            'Background synthesis paused. Check local storage and provider settings.',
          );
        }
      } finally {
        _backgroundCancellation = null;
        embeddings.wake();
        if (!_closing) notifyListeners();
      }
      // Yield between jobs so a foreground action or another save can start.
      if (_backgroundWake) await Future<void>.delayed(Duration.zero);
    }
  }

  /// A capture writes several finalized windows. Wait for any in-flight
  /// synthesis before saving, then wake it once for the whole batch.
  Future<void> withFinalizedSourceBatch(Future<void> Function() save) async {
    if (_closing) throw StateError('AGP is closing.');
    _sourceBatches++;
    try {
      // The drain exits after its current step while a source batch is waiting.
      await _backgroundDrain;
      if (_closing) throw StateError('AGP is closing.');
      await save();
    } finally {
      if (--_sourceBatches == 0) {
        _sourcesSaved?.complete();
        _scheduleBackgroundSynthesis();
        embeddings.wake();
      }
    }
  }

  Future<void> deleteMeeting(
    String id, {
    Future<void> Function()? cleanUp,
  }) async {
    if (_closing ||
        deletingMeeting ||
        changingProvider ||
        notes.captures.any((capture) => capture.id == id && capture.open)) {
      throw StateError('Stop recording and wait for workspace changes first.');
    }
    final operation = _meetingDeletion = Completer<void>();
    final drain = _backgroundDrain;
    _backgroundWake = false;
    _backgroundCancellation?.cancel();
    cancel();
    meetingDeletionError = null;
    notifyListeners();
    try {
      // This is the publication fence. Late transcription, synthesis, and
      // answer publication cannot put the retired archive evidence back.
      await memory.deleteMeeting(id);
      _deletedMeetings.add(id);
      notes.deleteMeeting(id);
      _noteSuggestions?.removeMeeting(id);
      if (selectedMeeting?.id == id) {
        selectedMeeting = null;
        sources = [];
      }
      if (selectedSource?.input.meetingId == id) selectedSource = null;
      _backgroundSynthesisRevision++;
      await _active?.future;
      await drain;
      await _recordingTimelineWrite;
      await chat.retireMeetingActivity(_writer, id);
      await refresh();
      await cleanUp?.call();
    } catch (_) {
      if (!_deletedMeetings.contains(id)) rethrow;
      meetingDeletionError = 'The meeting is hidden. Some local files still need cleanup. AGP retries on restart.';
    } finally {
      _meetingDeletion = null;
      operation.complete();
      if (!_closing) {
        _scheduleBackgroundSynthesis();
        embeddings.wake();
        notifyListeners();
      }
    }
  }

  void reportMeetingCleanupPending() {
    meetingDeletionError = 'A deleted meeting still has local files pending cleanup. AGP retries on restart.';
    if (!_closing) notifyListeners();
  }

  Future<void> selectMeeting(Meeting meeting) async {
    if (_deletedMeetings.contains(meeting.id)) return;
    selectedMeeting = meeting;
    selectedSource = null;
    sources = [];
    final all = <SourceSnapshot>[];
    while (true) {
      final page = await memory.listSources(
        meetingId: meeting.id,
        offset: all.length,
      );
      all.addAll(page);
      if (page.length < 100) break;
    }
    if (selectedMeeting?.id != meeting.id) return;
    sources = all;
    selectedSource = sources.firstOrNull;
    notifyListeners();
  }

  Future<void> inspectCitation(SourceRef ref) async {
    final head = await memory.readSource(ref.sourceId);
    final exact = await memory.readSource(ref.sourceId, revision: ref.revision);
    if (head?.state != SourceState.active ||
        exact?.state != SourceState.active) {
      throw StateError('Citation source is unavailable.');
    }
    selectedSource = exact;
    notifyListeners();
  }

  /// Reopen a saved interrupted span only while its original and policy remain
  /// current. Recheck the durable turn so stale UI callbacks cannot open it.
  Future<SourcePassage> openPartialEvidence(String runId, SourceRef ref) async {
    StateError unavailable() =>
        StateError('This investigation passage is unavailable.');
    final saved = await chat.readPartialEvidence(
      branchId: branch,
      runId: runId,
    );
    if (saved == null || ref.historical) throw unavailable();
    final match = saved.passages
        .where(
          (candidate) =>
              candidate.sourceId == ref.sourceId &&
              candidate.revision == ref.revision &&
              candidate.startUtf16 == ref.startUtf16 &&
              candidate.endUtf16 == ref.endUtf16,
        )
        .firstOrNull;
    if (match == null) throw unavailable();
    try {
      final observation = await memory.observeRun(() async {
        final passage = await memory.readCitedPassage(ref);
        if (passage == null || passage.generation != match.generation) {
          throw unavailable();
        }
        return passage;
      }, expectedPolicy: saved.policyVersion);
      if (await chat.readPartialEvidence(branchId: branch, runId: runId) ==
          null) {
        throw unavailable();
      }
      await memory.observeRun(
        () async => null,
        expectedSequence: observation.sequence,
        expectedPolicy: saved.policyVersion,
      );
      return observation.value;
    } on MemoryException {
      throw unavailable();
    }
  }

  Future<void> changeTranscript(
    SourceInput source, {
    String? text,
    String? reason,
  }) => withFinalizedSourceBatch(() async {
    if (busy || deletingMeeting) {
      throw ArgumentError('Wait for current workspace work to finish.');
    }
    final head = await memory.readSource(source.sourceId);
    if (head?.state != SourceState.active ||
        head?.input.revision != source.revision) {
      throw ArgumentError(
        'This transcript changed. Reopen the current revision.',
      );
    }
    if (text == null) {
      await memory.deleteSource(
        source.sourceId,
        operationId: newId(),
        expectedRevision: source.revision,
      );
    } else {
      if (!transcriptFits(text) || text.trim().isEmpty) {
        throw ArgumentError('Enter transcript text within the size limit.');
      }
      if (reason == null || reason.trim().isEmpty) {
        throw ArgumentError('Enter a correction reason.');
      }
      final current = head!.input;
      final revised = SourceInput(
        eventId: newId(),
        sourceId: current.sourceId,
        revision: current.revision + 1,
        kind: current.kind,
        content: text,
        recordedAt: current.recordedAt,
        ingestedAt: DateTime.now().toUtc(),
        finalized: current.finalized,
        meetingId: current.meetingId,
        speakerLabel: current.speakerLabel,
        speakerPersonId: current.speakerPersonId,
        attribution: current.attribution,
        startMs: current.startMs,
        endMs: current.endMs,
        reason: reason.trim(),
        replaces: [
          SourceRef(sourceId: current.sourceId, revision: current.revision),
        ],
      );
      await memory.ingest(revised);
      await _recordTranscriptActivity(
        revised,
        MeetingActivityKind.transcriptRevised,
      );
    }
    _backgroundSynthesisRevision++;
    if (selectedMeeting case final meeting?) {
      await selectMeeting(meeting);
    } else {
      selectedSource = null;
      notifyListeners();
    }
    if (text != null && selectedMeeting?.id == source.meetingId) {
      await inspectCitation(
        SourceRef(sourceId: source.sourceId, revision: source.revision + 1),
      );
    }
  });

  Future<void> importTranscript({
    required Meeting meeting,
    required String sourceId,
    required int revision,
    required String text,
    String? reason,
  }) => withFinalizedSourceBatch(() async {
    if (busy || deletingMeeting) {
      throw StateError('Wait for current workspace work to finish.');
    }
    if (!transcriptFits(text)) throw ArgumentError(transcriptAdmissionMessage);
    final head = await memory.readSource(sourceId);
    if (head != null && head.input.meetingId != meeting.id) {
      throw ArgumentError('Source ID belongs to a different meeting.');
    }
    if (revision != (head?.input.revision ?? 0) + 1) {
      throw ArgumentError('Use the next contiguous source revision.');
    }
    if (revision > 1 && (reason == null || reason.trim().isEmpty)) {
      throw ArgumentError('A correction reason is required.');
    }
    final input = SourceInput(
      eventId: newId(),
      sourceId: sourceId,
      revision: revision,
      kind: SourceKind.transcript,
      content: text,
      recordedAt: head?.input.recordedAt ?? meeting.startedAt,
      ingestedAt: DateTime.now().toUtc(),
      finalized: true,
      meetingId: meeting.id,
      speakerLabel: head?.input.speakerLabel,
      speakerPersonId: head?.input.speakerPersonId,
      attribution: head?.input.attribution ?? 'unknown',
      startMs: head?.input.startMs,
      endMs: head?.input.endMs,
      reason: reason,
    );
    await memory.ingestMeetingSource(meeting, input);
    await _recordTranscriptActivity(
      input,
      revision == 1
          ? MeetingActivityKind.transcriptImported
          : MeetingActivityKind.transcriptRevised,
    );
    await refresh();
    await selectMeeting(meeting);
  });

  /// Called after a transcription window has a committed archive receipt.
  /// Replaying a window uses the same source event identity and timestamp.
  Future<void> recordSavedTranscriptWindow(
    String sourceId,
    int revision,
  ) async {
    final source = await memory.readSource(sourceId, revision: revision);
    if (source?.state != SourceState.active ||
        _deletedMeetings.contains(source?.input.meetingId)) {
      return;
    }
    await _recordTranscriptActivity(
      source!.input,
      MeetingActivityKind.transcriptSaved,
    );
    _noteSuggestions?.wake();
  }

  Future<void> _recordTranscriptActivity(
    SourceInput input,
    MeetingActivityKind kind,
  ) {
    if (_deletedMeetings.contains(input.meetingId)) return Future.value();
    final eventId = sha256.convert(utf8.encode(input.eventId));
    return chat.recordMeetingActivity(
      _writer,
      branchId: branch,
      activity: MeetingActivity(
        eventId: 'transcript-$eventId',
        meetingId: input.meetingId!,
        kind: kind,
        occurredAt: input.ingestedAt,
        sourceId: input.sourceId,
        revision: input.revision,
      ),
    );
  }

  Future<void> seedSynthetic() => importTranscript(
    meeting: Meeting(
      id: 'synthetic-planning',
      title: 'Synthetic • Observatory planning',
      startedAt: DateTime.utc(2026, 11, 1, 10),
      timezone: 'UTC',
    ),
    sourceId: 'synthetic-planning-transcript',
    revision: 1,
    text:
        'SYNTHETIC EXPLORATION FIXTURE. No real people or meeting.\n\n'
        'Mira: The observatory open evening is Friday, November 20.\n'
        'Jon: I will book the telescope room by Tuesday.\n'
        'Mira: We still need to decide whether to invite the school group. '
        'The invitation is not approved yet.\n'
        'Jon: Keep the budget at 300 dollars. We did not approve buying a new telescope.',
  );

  Future<void> enableEmbeddings({
    Directory? cache,
    Directory? installedModels,
  }) => _changeEmbeddings(
    () => embeddings.enable(cache: cache, installedModels: installedModels),
  );

  Future<void> disableEmbeddings() => _changeEmbeddings(embeddings.disable);

  Future<void> _changeEmbeddings(Future<void> Function() operation) async {
    if (_closing || providerBusy) {
      throw StateError('Wait for current AGP work to finish.');
    }
    busy = true;
    _active = Completer<void>();
    notifyListeners();
    try {
      await operation();
    } finally {
      busy = false;
      _active!.complete();
      _active = null;
      if (_recordingTimelinePending) captureTimelineChanged();
      _scheduleBackgroundSynthesis();
      embeddings.wake();
      if (!_closing) notifyListeners();
    }
  }

  Future<SynthesisOutcome> synthesizeMeeting(
    String meetingId, {
    http.Client? client,
    bool windowed = false,
  }) async {
    final config = providerForRole(ProviderRole.memory);
    if (_closing ||
        providerBusy ||
        config == null ||
        selectedMeeting?.id != meetingId) {
      throw StateError('Select a meeting and connect a provider first.');
    }
    final cancellation = _cancellation = CancellationController();
    busy = true;
    _active = Completer<void>();
    notifyListeners();
    try {
      return await _runSynthesis(
        config,
        cancellation.token,
        meetingId: meetingId,
        client: client,
        windowed: windowed,
      );
    } finally {
      _cancellation = null;
      busy = false;
      _active?.complete();
      _active = null;
      if (_recordingTimelinePending) captureTimelineChanged();
      _scheduleBackgroundSynthesis();
      embeddings.wake();
      if (!_closing) notifyListeners();
    }
  }

  Future<SynthesisOutcome> _runSynthesis(
    SessionProvider config,
    CancellationToken cancellation, {
    String? meetingId,
    http.Client? client,
    bool windowed = false,
    bool background = false,
  }) async {
    await embeddings.quiesce();
    return runDesktopSynthesis(
      store: memory,
      meetingId: meetingId,
      provider: config.provider,
      modelId: config.modelId,
      credential: config.credential,
      upstream: config.upstream,
      journalPath: (promptVersion) =>
          p.join(directory.path, 'synthesis-$promptVersion-${newId()}.jsonl'),
      cancel: cancellation,
      client: client,
      windowed: windowed,
      background: background,
    );
  }

  void setPersonalMemoryEnabled(bool enabled) {
    if (_closing ||
        busy ||
        changingProvider ||
        (enabled &&
            (configuration == null ||
                providerForRole(ProviderRole.memory) == null))) {
      throw StateError('Connect chat and memory providers first.');
    }
    _personalMemoryEnabled = enabled;
    personalMemoryError = null;
    notifyListeners();
  }

  void editPersonalMemory(int id, String title, String statement) {
    personalMemory.edit(id, title: title, statement: statement);
    notifyListeners();
  }

  void resolvePersonalMemory(int id) {
    personalMemory.resolve(id);
    notifyListeners();
  }

  void forgetPersonalMemory(int id) {
    personalMemory.forget(id);
    notifyListeners();
  }

  Future<void> setTurnBookmarked(String runId, bool bookmarked) => _editTurn(
    () => chat.setTurnBookmarked(
      _writer,
      branchId: branch,
      runId: runId,
      bookmarked: bookmarked,
    ),
  );

  Future<void> retireTurnForMaintenance(String runId) => _editTurn(
    () => chat.deleteTurns(
      _writer,
      branchId: branch,
      runIds: _investigationGroups[runId] ?? [runId],
    ),
  );

  Future<void> _editTurn(Future<void> Function() edit) async {
    if (_closing || providerBusy) {
      throw StateError('Wait for the current work to finish.');
    }
    final change = _turnChange = Completer<void>();
    notifyListeners();
    try {
      await edit();
      await refresh(notify: false);
    } finally {
      change.complete();
      _turnChange = null;
      if (!_closing) notifyListeners();
    }
  }

  Future<List<PersonalMemoryEntry>> _learnPersonalMemory({
    required Genkit ai,
    required SessionProvider config,
    required ContextRequest source,
    required PersonalMemoryAuthorization authorization,
    required DateTime recordedAt,
    required CancellationToken cancel,
    http.Client? client,
    void Function(int)? onApplied,
  }) async {
    if (!personalMemoryEnabled ||
        cancel.isCancelled ||
        !permitsPersonalMemoryLearning(source.text)) {
      return const [];
    }
    personalMemoryLearning = true;
    personalMemoryError = null;
    RequestJournal? journal;
    try {
      await refresh();
      journal = RequestJournal.create(
        p.join(directory.path, 'personal-memory-${source.runId}.jsonl'),
      );
      final registration = LiveModelRegistration(
        ai: ai,
        provider: config.provider,
        credential: config.credential,
        modelName: config.modelId,
        upstream: config.upstream,
        journal: journal,
        client: client,
        limits: const ProviderLimits(
          maxRequests: 1,
          maxOutputTokens: 1600,
          maxBodyBytes: 30000,
          timeout: Duration(seconds: 20),
        ),
      );
      return await synthesizePersonalMemory(
        store: personalMemory,
        source: source,
        authorization: authorization,
        recordedAt: recordedAt,
        generate: registration.generate,
        sourceIsLive: () async =>
            !(await chat.run(source.runId)).isDeleted && personalMemoryEnabled,
        onApplied: onApplied,
        cancel: cancel,
      );
    } catch (_) {
      if (!cancel.isCancelled) {
        personalMemoryError =
            'This turn could not be saved to personal memory.';
      }
      return const [];
    } finally {
      personalMemoryLearning = false;
      journal?.close();
    }
  }

  NoteChatRequest? _noteRequest(String question) =>
      explicitlyAssertsPersonalPreference(question)
      ? null
      : NoteChatRequest.parse(question);

  bool canSend(String question) =>
      !_closing &&
      !providerBusy &&
      question.trim().isNotEmpty &&
      (configuration != null || _noteRequest(question) != null);

  Future<void> _sendNoteAction(
    String question,
    NoteChatRequest request, {
    String? activeRecordingId,
  }) async {
    if (_closing || providerBusy) {
      throw StateError('Wait for the current turn to finish.');
    }
    final router = DesktopNoteCorrections(notes, memory, meetings);
    final recent = turns.lastOrNull;
    final previousNote = recent?.noteLinks.singleOrNull;
    final evidence = recent?.answer?['evidence'] as List<dynamic>? ?? const [];
    final previousCitation = previousNote == null
        ? null
        : notes.readNote(previousNote)?.citation;
    final previousEvidence = [
      for (final value in evidence)
        SourceRef.fromJson(value as Map<String, dynamic>),
      if (evidence.isEmpty) ?previousCitation,
    ];
    final selected = selectedMeeting?.id;
    final retryNote = request.kind == NoteChatKind.reviseNote
        ? turns.reversed
              .where((turn) => turn.question == question)
              .map((turn) => notes.correctionFromTurn(turn.runId))
              .whereType<NoteLink>()
              .firstOrNull
        : null;
    final runId = newId();
    final cancellation = _cancellation = CancellationController();
    bool isCancelled() => _closing || cancellation.token.isCancelled;
    var started = false;
    busy = true;
    error = null;
    _active = Completer<void>();
    notifyListeners();
    try {
      await _recordingTimelineWrite;
      await chat.submit(
        _writer,
        branchId: branch,
        expectedVersion: (await chat.branchHead(branch)).version,
        submissionId: 'submission-$runId',
        runId: runId,
        text: question,
        withholdFromContext: true,
      );
      await chat.startRun(_writer, runId);
      started = true;
      final response = await router.respond(
        request,
        runId: runId,
        selectedMeetingId: selected,
        activeRecordingId: activeRecordingId,
        previousNote: previousNote,
        retryNote: retryNote,
        previousEvidence: previousEvidence,
        isCancelled: isCancelled,
      );
      // After the note transaction commits, publish the receipt even when
      // the app was asked to quit. A replay can recover it from the note store.
      final encoded = jsonEncode({
        'version': 2,
        'text': response.text,
        'evidence': const <Object>[],
        'provider': 'local',
        'model': 'note action',
        'modelCalls': 0,
        'toolCalls': 0,
        'internalOperations': 0,
        'sourceSequence': 0,
        'localNoteAction': true,
        'showNoteText': request.kind == NoteChatKind.showCorrections,
        'noteLinks': response.links.map(encodeNoteLink).toList(),
      });
      await chat.completeText(
        _writer,
        runId,
        _answerChunks(encoded),
        isCancelled: () => false,
      );
    } catch (_) {
      if (started && !(await chat.run(runId)).status.isTerminal) {
        await chat.finish(
          _writer,
          runId,
          isCancelled() ? RunStatus.cancelled : RunStatus.failed,
          reason: 'note_action_failed',
        );
      }
      if (!isCancelled()) error = 'Could not complete the note action. Check your note and try again.';
    } finally {
      _cancellation = null;
      try {
        await refresh(notify: false);
      } finally {
        busy = false;
        _active?.complete();
        _active = null;
        if (_recordingTimelinePending) captureTimelineChanged();
        _scheduleBackgroundSynthesis();
        if (!_closing) notifyListeners();
      }
    }
  }

  static List<String> _answerChunks(String encoded) {
    final scalars = encoded.runes.toList();
    return [
      for (var i = 0; i < scalars.length; i += 4000)
        String.fromCharCodes(scalars.sublist(i, min(i + 4000, scalars.length))),
    ];
  }

  Future<void> ask(
    String question, {
    http.Client? client,
    bool primeDecisionSearch = true,
    String? activeRecordingId,
  }) => _ask(
    question,
    client: client,
    primeDecisionSearch: primeDecisionSearch,
    activeRecordingId: activeRecordingId,
  );

  Future<void> _ask(
    String question, {
    http.Client? client,
    bool primeDecisionSearch = true,
    String? activeRecordingId,
    DesktopInvestigationContinuation? continuation,
    String? retryRunId,
    int? originSequence,
  }) async {
    if (question.trim().isEmpty || question.length > 4000) {
      throw ArgumentError('Enter a question of 1–4,000 characters.');
    }
    if (_noteRequest(question) case final request?) {
      return _sendNoteAction(
        question,
        request,
        activeRecordingId: activeRecordingId,
      );
    }
    final config = configuration;
    if (_closing || providerBusy || config == null) {
      throw StateError('Configure a provider first.');
    }
    busy = true;
    _overviewProgress = null;
    _active = Completer<void>();
    error = null;
    final cancellation = _cancellation = CancellationController();
    bool isCancelled() => _closing || cancellation.token.isCancelled;
    notifyListeners();
    final attemptId = newId();
    final id = retryRunId ?? attemptId;
    final submittedAt = DateTime.now();
    final recordAsOf = continuation?.recordAsOf ?? investigationClock();
    // Edits and referent clarifications are dialogue or note actions.
    final usePersonalMemory =
        personalMemoryEnabled && isPersonalMemorySource(question);
    final canLearn =
        usePersonalMemory &&
        permitsPersonalMemoryLearning(question) &&
        retryRunId == null;
    final ai = Genkit(isDevEnv: false, promptDir: null);
    RequestJournal? journal, compactionJournal;
    var started = false;
    var published = false;
    DesktopInvestigationContinuation? progress;
    var tokens =
        continuation?.tokens ??
        InvestigationTokens(threshold: investigationTokenStep);
    Future<void> saveProgress(String work, {bool checkIn = false}) async {
      final entry = DesktopInvestigationContinuation(
        origin: continuation?.origin ?? _investigationGroups[id]?.first ?? id,
        attempt: id,
        writtenAt: investigationClock(),
        firstInterruption: checkIn || continuation?.awaitingCheckIn == true
            ? null
            : continuation?.firstInterruption,
        work: work,
        recordAsOf: recordAsOf,
        writerRoute: _writerRoute(config),
        awaitingCheckIn: checkIn,
        tokens: tokens,
      );
      await _investigations.save(entry);
      progress = entry;
    }

    Future<void> checkInIfDue() async {
      if (isCancelled() || tokens.total < tokens.threshold) return;
      await saveProgress(progress?.work ?? '', checkIn: true);
      if (isCancelled()) return;
      _checkInTokens = tokens;
      final decision = _checkInDecision = Completer<void>();
      notifyListeners();
      try {
        await decision.future;
        if (!isCancelled()) {
          tokens = tokens.grant(investigationTokenStep);
          await saveProgress(progress!.work);
        }
      } finally {
        _checkInDecision = null;
        _checkInTokens = null;
        if (!_closing) notifyListeners();
      }
    }

    Future<void> account(
      String route,
      int number,
      int count, {
      required bool estimated,
    }) async {
      final admission = '$attemptId/$route/$number';
      tokens = estimated
          ? tokens.reserve(admission, count)
          : tokens.settle(admission, count);
      await saveProgress(progress?.work ?? '');
    }

    try {
      await _recordingTimelineWrite;
      // Learning and chat have separate stores. Apply durable source
      // protection before assembling any new provider request.
      await _protectPersonalSources();
      if (retryRunId == null) {
        await chat.submit(
          _writer,
          branchId: branch,
          expectedVersion: (await chat.branchHead(branch)).version,
          submissionId: 'submission-$id',
          runId: id,
          text: question,
          withholdFromContext: _privateSubmission(question),
        );
        await chat.startRun(_writer, id);
      } else {
        final attempt = (await chat.attempts(id)).lastOrNull;
        if (attempt == null ||
            !await chat.resumeReadOnlyRun(
              _writer,
              id,
              expectedAttempt: attempt.number,
            )) {
          return;
        }
      }
      started = true;
      _activeRunId = id;
      if (isCancelled()) cancel();
      final forgetSelector = usePersonalMemory && retryRunId == null
          ? personalForgetSelector(question)
          : null;
      if (forgetSelector != null && !isCancelled()) {
        final selection = personalMemory.forgetSelection(forgetSelector);
        final target = selection.target;
        final revision = personalMemory.revision;
        final encoded = jsonEncode({
          'version': 2,
          'text': target == null
              ? selection.choices.isEmpty
                    ? 'I couldn’t identify one saved preference. Specify its name and project or topic.'
                    : 'Which saved preference should I forget?\n\n'
                          '${selection.choices.map((choice) => '• $choice').join('\n')}'
              : 'Forgot the saved preference.',
          'evidence': const <Object?>[],
          'automaticContext': false,
          'provider': config.provider.name,
          'model': config.modelId,
          'modelCalls': 0,
          'toolCalls': 0,
          'internalOperations': 0,
          'sourceSequence': await memory.sequence,
        });
        await chat.completeText(
          _writer,
          id,
          _answerChunks(encoded),
          isCancelled: isCancelled,
          beforeCommit: () async {
            await beforeAnswerCommit?.call();
            if (!personalMemoryEnabled || revision != personalMemory.revision) {
              throw const ChatContextException(ContextFailure.staleChat);
            }
            if (isCancelled()) {
              throw const ChatContextException(ContextFailure.cancelled);
            }
            if (target != null) personalMemory.forget(target);
          },
        );
        published = true;
        _activeRunId = null;
        return;
      }
      final usableWork = continuation?.work.isNotEmpty == true;
      if (continuation?.awaitingCheckIn == true && !isCancelled()) {
        tokens = tokens.grant(investigationTokenStep);
      }
      if (continuation != null) {
        await saveProgress(usableWork ? continuation.work : '');
      }
      await refresh();
      await embeddings.quiesce();
      // Use one archive frontier from pre-assembly through durable publication.
      final archive = await memory.observeRun(() async => null);
      ChatContext? answerContext;
      Future<void> Function()? checkCompactionDispatch;
      journal = RequestJournal.create(
        p.join(directory.path, 'request-$attemptId.jsonl'),
      );
      final hybridRetrieval = await embeddings.capability();
      final mixedQuestion = splitPersonalAndArchiveQuestion(question);
      final personalQuestion = mixedQuestion?.$1 ?? question;
      var personalRevision = usePersonalMemory ? personalMemory.revision : null;
      final meetingPreferenceFollowUp =
          usePersonalMemory && isMeetingPreferenceFollowUp(question);
      final personalAuthorization = usePersonalMemory
          ? personalMemory.resolveScope(personalQuestion)
          : null;
      final recallChoices = personalAuthorization != null
          ? personalMemory.ambiguousRecallChoices(
              personalQuestion,
              personalAuthorization,
            )
          : const <String>[];
      final recallSelection = recallChoices.isEmpty
          ? null
          : 'Which saved preference did you mean?\n\n'
                '${recallChoices.map((choice) => '• $choice').join('\n')}';
      final clarifyRecall = mixedQuestion == null && recallSelection != null;
      final noteEvidence = DesktopNoteEvidence(notes, memory);
      void checkPersonalMemory() {
        if (personalRevision != null &&
            personalMemory.revision != personalRevision) {
          throw const ChatContextException(ContextFailure.staleChat);
        }
      }

      final timeout = investigationTimeout;
      final deadline = timeout == null ? null : DateTime.now().add(timeout);
      Future<void> checkDispatch() async {
        await beforeProviderDispatch?.call();
        await checkInIfDue();
        try {
          await memory.observeRun(
            () async => null,
            expectedSequence: archive.sequence,
            expectedPolicy: archive.policyVersion,
          );
          if (answerContext case final context?) {
            await context.ensureCurrent(isCancelled: isCancelled);
          } else {
            await checkCompactionDispatch!();
          }
          checkPersonalMemory();
          noteEvidence.checkCurrent();
        } catch (e) {
          final code = _askContextFailure(e);
          if (code != null) throw AgentFailure(code);
          rethrow;
        }
      }

      final hasCompactionOverride =
          providerRoute(ProviderRole.compaction) != null;
      final compactionProvider = hasCompactionOverride
          ? providerForRole(ProviderRole.compaction)
          : null;
      final registration = LiveModelRegistration(
        ai: ai,
        provider: config.provider,
        credential: config.credential,
        modelName: config.modelId,
        upstream: config.upstream,
        journal: journal,
        client: client,
        limits: const ProviderLimits(maxRequests: null),
        deadline: deadline,
        beforeDispatch: checkDispatch,
        reserveUsage: (n, count) => account('chat', n, count, estimated: true),
        settleUsage: (n, count) => account('chat', n, count, estimated: false),
      );
      final compactionRegistration = retryRunId != null
          ? null
          : !hasCompactionOverride
          ? registration
          : compactionProvider == null
          ? null
          : LiveModelRegistration(
              ai: ai,
              provider: compactionProvider.provider,
              credential: compactionProvider.credential,
              modelName: compactionProvider.modelId,
              upstream: compactionProvider.upstream,
              registrationSuffix: 'compaction',
              journal: compactionJournal = RequestJournal.create(
                p.join(directory.path, 'compaction-$attemptId.jsonl'),
              ),
              client: client,
              limits: const ProviderLimits(maxRequests: 1),
              deadline: deadline,
              beforeDispatch: checkDispatch,
              reserveUsage: (n, count) =>
                  account('compaction', n, count, estimated: true),
              settleUsage: (n, count) =>
                  account('compaction', n, count, estimated: false),
            );
      final prior = turns.where((turn) => turn.runId != id).lastOrNull;
      final priorSubject = prior?.answer?['personalRecallSubject'];
      final mayNeedScope =
          personalRevision != null &&
          priorSubject is int &&
          personalMemory.needsPreferenceScope(question, priorSubject);
      final replaySafe = {
        for (final turn in turns)
          if (turn.answer?['scopedReplay'] == true) turn.runId,
      };
      final privateSequence = _firstPrivateSequence;
      final context = answerContext =
          await ChatContextAssembler(
            chat,
            decodeAnswer: _decodeContextAnswer,
            historyPolicy: 'desktop-scoped-replay-v1',
            allowHistoryMetadata: (request) =>
                privateSequence == null ||
                request.sequence < privateSequence ||
                replaySafe.contains(request.runId),
            projectHistory: (request) {
              final text = request.text;
              if (splitPersonalAndArchiveQuestion(text) case (
                _,
                final archive,
              )) {
                return archive;
              }
              if (isMeetingPreferenceFollowUp(text) ||
                  asksOwnPersonalPreference(text) ||
                  asksPersonalPreferenceHistory(text)) {
                return 'Previous personal preference question.';
              }
              return text;
            },
            evidenceReader: _ArchiveEvidenceReader(memory),
          ).assemble(
            writer: _writer,
            branchId: branch,
            runId: id,
            isCancelled: isCancelled,
            limits: ContextLimits(
              // A long Unicode request can use space otherwise reserved for history.
              maxBytes: max(
                registration.chatContextBytes,
                utf8.encode(jsonEncode(question)).length + 512,
              ),
              maxHistoryTurns: 16,
              maxEvidenceChecks: 64,
            ),
            loadContinuation: retryRunId != null,
            compaction:
                compactionRegistration == null ||
                    mayNeedScope ||
                    meetingPreferenceFollowUp ||
                    recallChoices.isNotEmpty
                ? null
                : ChatCompaction(
                    maxInputBytes: registration.continuationInputBytes,
                    maxSummaryBytes: min(
                      2800,
                      registration.chatContextBytes ~/ 3,
                    ),
                    withPublicationFence: (commit) =>
                        memory.withRunPublicationFence(
                          commit,
                          expectedSequence: archive.sequence,
                          expectedPolicy: archive.policyVersion,
                        ),
                    summarize: (input, ensureCurrent) async {
                      checkCompactionDispatch = ensureCurrent;
                      try {
                        return await compactionRegistration
                            .summarizeChatContinuation(
                              input,
                              cancel: cancellation.token,
                            );
                      } on AgentFailure catch (error) {
                        if ({
                          'provider_status',
                          'provider_unsupported_part',
                          'provider_missing_continuation',
                          'provider_protocol_or_transport',
                          'provider_http',
                          'provider_timeout',
                          'provider_input_budget',
                        }.contains(error.code)) {
                          return null;
                        }
                        rethrow;
                      } finally {
                        checkCompactionDispatch = null;
                      }
                    },
                  ),
          );
      final previousPreference = asksPersonalPreferenceHistory(
        personalQuestion,
      );
      final implicitCurrent = isImplicitCurrentPreference(question);
      final implicitPreference =
          implicitCurrent || isImplicitPreferenceHistory(question);

      int? priorRecallSubject() {
        if (personalRevision == null) return null;
        final sequence = context.current.sequence;
        final prior = turns
            .where((turn) => (turn.submissionSequence ?? sequence) < sequence)
            .lastOrNull;
        if (prior == null ||
            prior.status != RunStatus.succeeded ||
            prior.runId != context.history.lastOrNull?.request.runId) {
          return null;
        }
        // The journal stores only a local entry ID. Private answer prose never
        // enters context, and the slot is revalidated on each recall.
        final saved = prior.answer;
        if (saved?['personalRecallSubject'] case final int subject) {
          return subject;
        }
        return null;
      }

      PersonalMemoryEntry? meetingPreference;
      final antecedent = context.history.lastOrNull;
      if (meetingPreferenceFollowUp &&
          antecedent != null &&
          !antecedent.requestExcerpt &&
          antecedent.status == RunStatus.succeeded &&
          antecedent.assistantText != null &&
          prior?.runId == antecedent.request.runId) {
        final originals = <String>[];
        for (final wire
            in (prior?.answer?['evidence'] as List? ?? const [])
                .whereType<Map<String, dynamic>>()) {
          final ref = SourceRef.fromJson(wire);
          final head = await memory.readSource(ref.sourceId);
          if (head?.state != SourceState.active ||
              head!.input.revision != ref.revision ||
              ref.historical) {
            continue;
          }
          final original = EvidenceExcerpt.fromSource(ref, head);
          if (original != null) originals.add(original.text);
        }
        meetingPreference = personalMemory.preferFromMeeting(
          question,
          antecedent.request.text,
          originals,
        );
      }

      final conversationSubject = priorRecallSubject();
      final authorizedAdjacent =
          personalRevision != null &&
          personalMemory.canResolveAdjacentPreference(
            context.current.text,
            conversationSubject,
            authorization: personalAuthorization,
          );
      final clarifyPreference =
          (meetingPreferenceFollowUp && meetingPreference == null) ||
          mixedQuestion == null &&
              personalRevision != null &&
              personalMemory.needsPreferenceScope(
                context.current.text,
                conversationSubject,
                authorization: personalAuthorization,
              );
      final resolveAdjacent =
          !implicitPreference && !previousPreference && authorizedAdjacent;
      final recalledSubject =
          meetingPreference?.id ??
          (implicitPreference || resolveAdjacent
              ? conversationSubject
              : previousPreference || personalRevision == null
              ? null
              : personalMemory.recallSubject(
                  personalQuestion,
                  authorization: personalAuthorization,
                ));
      var recalledPersonalMemory = false;
      var anchorRecalled = false;
      var relationUnresolved = false;
      List<Map<String, Object?>> searchPersonalMemory(String query) {
        checkPersonalMemory();
        final matches = previousPreference
            ? personalMemory.previousPreference(
                context.current.text,
                conversationSubject: conversationSubject,
                authorization: personalAuthorization,
              )
            : implicitCurrent
            ? personalMemory.currentPreference(
                authorizedAdjacent ? conversationSubject : null,
              )
            : personalMemory.searchForProvider(
                query,
                userTurn: personalQuestion,
                authorization: personalAuthorization!,
              );
        recalledPersonalMemory |= matches.isNotEmpty;
        // Only the original question or a validated implicit follow-up can
        // establish a scope. A child tool query cannot create a recall anchor.
        anchorRecalled |=
            matches.isNotEmpty &&
            recalledSubject != null &&
            query == context.current.text;
        return matches;
      }

      List<Map<String, Object?>> resolvePersonalRecall(
        PersonalRecallRelation relation,
      ) {
        checkPersonalMemory();
        relationUnresolved = relation == PersonalRecallRelation.unresolved;
        final matches = personalMemory.resolveAdjacentPreference(
          context.current.text,
          conversationSubject!,
          relation,
          authorization: personalAuthorization,
        );
        recalledPersonalMemory |= matches.isNotEmpty;
        anchorRecalled |= matches.isNotEmpty;
        return matches;
      }

      final unresolvedCorrection =
          personalAuthorization != null &&
          (asksOwnPersonalPreference(personalQuestion) || previousPreference) &&
          personalMemory.hasUnresolvedCorrection(
            personalQuestion,
            personalAuthorization,
          );
      const correctionGap =
          'An earlier correction left conflicting saved preferences. '
          'Review their evidence in Personal memory.';
      final localPersonal = {
        if (meetingPreference != null)
          ?personalMemory.cite(meetingPreference): meetingPreference
        else if (!meetingPreferenceFollowUp &&
            personalAuthorization != null &&
            recallSelection == null)
          for (final entry
              in mixedQuestion != null
                  ? personalMemory.mixedRecall(
                      personalQuestion,
                      authorization: personalAuthorization,
                      previous: previousPreference,
                    )
                  : personalMemory.localParaphrasedRecall(
                      personalQuestion,
                      personalAuthorization,
                    ))
            ?personalMemory.cite(entry): entry,
      };
      final mixedChoices =
          mixedQuestion != null &&
              personalAuthorization != null &&
              localPersonal.isEmpty &&
              recallSelection == null &&
              !previousPreference &&
              !unresolvedCorrection
          ? personalMemory.mixedScopeChoices(
              personalQuestion,
              personalAuthorization,
            )
          : const <String>[];
      final localRecall = mixedQuestion == null && localPersonal.isNotEmpty;
      anchorRecalled |= localPersonal.values.any(
        (entry) => entry.id == recalledSubject,
      );
      recalledPersonalMemory |=
          localPersonal.isNotEmpty ||
          unresolvedCorrection ||
          recallSelection != null;
      final memoryAgent = MemoryAgent(
        boundedPassages: true,
        primeDecisionSearch: primeDecisionSearch,
        readMeetingNotes: noteEvidence.read,
        onMeetingNoteDelivered: noteEvidence.recordDelivery,
        personalMemorySearch:
            personalRevision == null || resolveAdjacent || mixedQuestion != null
            ? null
            : searchPersonalMemory,
        hybridRetrieval: hybridRetrieval,
        ai: ai,
        model: registration.model,
        capabilities: registration.capabilities,
      );
      final noMeetingEvidence = mixedQuestion != null && meetings.isEmpty;
      final recallConflict = mixedQuestion == null && unresolvedCorrection;
      final result =
          clarifyPreference ||
              clarifyRecall ||
              noMeetingEvidence ||
              recallConflict ||
              localRecall
          ? AssistantOutcome(
              answer: AssistantAnswer(
                clarifyRecall
                    ? recallSelection
                    : clarifyPreference
                    ? 'Which project or topic is this preference for?'
                    : recallConflict
                    ? correctionGap
                    : localRecall
                    ? localPersonal.values
                          .map((entry) => entry.statement)
                          .join('\n\n')
                    : 'I couldn’t verify a team decision from the meeting records.',
                const [],
              ),
              receipts: const [],
              usage: const [],
              modelCalls: 0,
              toolCalls: 0,
              peakContextCharacters: 0,
            )
          : await AssistantAgent(
              ai: ai,
              model: registration.model,
              capabilities: registration.capabilities,
              memory: memoryAgent,
              structuredArchiveQueries: true,
              archiveComponentAnswers: _archiveComponentAnswers,
            ).run(
              query: question,
              archiveFacetOnly: mixedQuestion != null,
              recordAsOf: recordAsOf,
              store: memory,
              identities: (i) => DelegationIds(
                runId: '$attemptId-child-$i',
                operationId: '$attemptId-op-$i',
              ),
              allowUpdates: false,
              allowedLocalities: {
                ModelLocality.remote,
                if (hybridRetrieval != null ||
                    config.provider == LiveProvider.local)
                  ModelLocality.sameMachine,
              },
              budget: RequestBudget.modelLed(),
              chatContext: context,
              personalContext:
                  personalRevision == null ||
                      resolveAdjacent ||
                      mixedQuestion != null
                  ? const []
                  : searchPersonalMemory(context.current.text),
              adjacentPersonalRecall: resolveAdjacent
                  ? resolvePersonalRecall
                  : null,
              cancel: cancellation.token,
              deadline: deadline,
              savedMeetingOverview: _savedOverview,
              savedInvestigationWork: usableWork ? continuation!.work : null,
              investigationWriterRoute: _writerRoute(config),
              investigationOriginSequence: originSequence,
              onInvestigationProgress: saveProgress,
              onMeetingOverviewProgress: (checkpoint, visited, total) async {
                final temporary = File('${_overviewFile.path}.tmp');
                await temporary.writeAsString(
                  jsonEncode({'runId': id, 'checkpoint': checkpoint}),
                  flush: true,
                );
                await temporary.rename(_overviewFile.path);
                _overviewProgress = (visited: visited, total: total);
                if (!_closing) notifyListeners();
              },
              retainInterruptedEvidence: true,
              compactTemporalEvidence: true,
              offerPresentation: mixedQuestion == null,
            );
      if (isCancelled()) {
        cancel();
        await _cancelWrite;
        await chat.finish(
          _writer,
          id,
          RunStatus.cancelled,
          reason: 'cancelled',
        );
      } else if (result.succeeded ||
          (localPersonal.isNotEmpty &&
              const {
                'context_budget',
                'tool_result_context_budget',
                'provider_input_budget',
                'malformed_input_or_output',
                'child_malformed_input_or_output',
              }.contains(result.failure))) {
        final answer = result.answer ?? AssistantAnswer('', const []);
        final explicitLearning =
            explicitlyAssertsPersonalPreference(question) && retryRunId == null;
        var answerText = answer.text;
        if (mixedQuestion != null) {
          final personal = [
            for (final entry in localPersonal.values) entry.statement,
            ?recallSelection,
            if (unresolvedCorrection) correctionGap,
            if (personalAuthorization != null &&
                localPersonal.isEmpty &&
                !unresolvedCorrection &&
                recallSelection == null)
              if (mixedChoices.isEmpty)
                'I couldn’t verify a saved personal preference for that question.'
              else
                'I couldn’t verify a saved personal preference for that question. '
                    'Which saved preference did you mean?\n\n'
                    '${mixedChoices.map((choice) => '• $choice').join('\n')}',
          ];
          if (!answer.validatedArchiveComponents &&
              answer.evidence.isEmpty &&
              answer.noteCitations.isEmpty) {
            answerText =
                'I couldn’t verify an answer to “${mixedQuestion.$2}” '
                'from the meeting records.';
          }
          answerText = [
            if (personal.isNotEmpty)
              '${previousPreference ? 'Previous personal preference' : 'Personal preference'} — ${personal.join('\n\n')}',
            'Meeting records — $answerText',
          ].join('\n\n');
        }
        if (mixedQuestion == null &&
            personalAuthorization?.hasScope == true &&
            asksOwnPersonalPreference(personalQuestion) &&
            !recalledPersonalMemory &&
            !clarifyPreference &&
            result.toolCalls > 0 &&
            answer.evidence.isEmpty &&
            answer.noteCitations.isEmpty) {
          answerText =
              'I couldn’t verify a saved personal preference for '
              '“$personalQuestion”.';
        }
        if (explicitLearning) {
          checkPersonalMemory();
          final saved = usePersonalMemory
              ? await _learnPersonalMemory(
                  ai: ai,
                  config: providerForRole(ProviderRole.memory)!,
                  source: context.current,
                  authorization: personalAuthorization!,
                  recordedAt: submittedAt,
                  cancel: cancellation.token,
                  client: client,
                  onApplied: (revision) => personalRevision = revision,
                )
              : const <PersonalMemoryEntry>[];
          answerText = saved.isEmpty
              ? 'No personal preference was saved.'
              : saved
                    .map(
                      (entry) => entry.status == PersonalMemoryStatus.conflict
                          ? 'Saved as a conflicting preference: ${entry.statement}'
                          : 'Saved to personal memory: ${entry.statement}',
                    )
                    .join('\n');
        }
        final noteCitations = explicitLearning
            ? const <NoteCitation>[]
            : answer.noteCitations;
        final citedNotes = {
          for (final citation in noteCitations)
            (meetingId: citation.meetingId, noteId: citation.noteId),
        };
        final corrections = await DesktopNoteCorrections(
          notes,
          memory,
          meetings,
        ).matchingAnswer(mixedQuestion?.$2 ?? question, answer.evidence);
        final correctionLinks = corrections.where(
          (link) => !citedNotes.contains(link),
        );
        final encoded = jsonEncode({
          'version': 2,
          'scopedReplay': true,
          'text': relationUnresolved
              ? 'Which project or topic is this preference for?'
              : answerText,
          if (!explicitLearning) 'presentation': ?answer.presentation?.toJson(),
          'evidence': explicitLearning
              ? const <Object?>[]
              : answer.evidence.map((e) => e.toJson()).toList(),
          if (mixedQuestion != null)
            'meetingText':
                answer.evidence.isNotEmpty || noteCitations.isNotEmpty
                ? answer.text
                : '',
          if (localPersonal.isNotEmpty)
            'personalEvidence': localPersonal.keys
                .map((ref) => ref.toJson())
                .toList(),
          if (noteCitations.isNotEmpty)
            'noteEvidence': noteCitations.map((note) => note.toJson()).toList(),
          'provider': config.provider.name,
          'model': config.modelId,
          if (!result.succeeded) 'meetingFailure': result.failure,
          'modelCalls': result.modelCalls,
          'toolCalls': result.toolCalls,
          'internalOperations': result.internalOperations,
          'contextCompactions': result.contextCompactions,
          'encodingCalls': result.encodingCalls,
          'investigationTokens': tokens.toJson(),
          // Recall can be paraphrased, including when it came from a child
          // tool call. Keep the reply visible but out of replay and compaction.
          if (anchorRecalled) 'personalRecallSubject': recalledSubject,
          if (recalledPersonalMemory || noteEvidence.wasDelivered)
            'automaticContext': false
          else if (result.toolCalls == 0)
            'automaticContext': true,
          if (!recalledPersonalMemory &&
              result.investigationCheckpoints.isNotEmpty)
            'investigationCheckpoints': result.investigationCheckpoints,
          if (!recalledPersonalMemory)
            'meetingOverviewCheckpoint': ?result.meetingOverviewCheckpoint,
          'sourceSequence': archive.sequence,
          if (correctionLinks.isNotEmpty)
            'noteLinks': correctionLinks.map(encodeNoteLink).toList(),
        });
        await memory.withRunPublicationFence(
          () => chat.completeText(
            _writer,
            id,
            _answerChunks(encoded),
            isCancelled: isCancelled,
            basedOn: context,
            beforeCommit: () async {
              await beforeAnswerCommit?.call();
              checkPersonalMemory();
              noteEvidence.checkCurrent();
            },
          ),
          expectedSequence: archive.sequence,
          expectedPolicy: archive.policyVersion,
        );
        published = true;
        _activeRunId = null;
        if (canLearn &&
            !explicitLearning &&
            mixedQuestion == null &&
            !clarifyPreference &&
            !recallConflict &&
            !previousPreference &&
            !implicitCurrent &&
            !resolveAdjacent) {
          await _learnPersonalMemory(
            ai: ai,
            config: providerForRole(ProviderRole.memory)!,
            source: context.current,
            authorization: personalAuthorization!,
            recordedAt: submittedAt,
            cancel: cancellation.token,
            client: client,
          );
        }
      } else if (result.interruptedPassages.isNotEmpty) {
        await memory.withRunPublicationFence(
          () async {
            final confirmed = <InvestigationPassageRef>[];
            for (final opened in result.interruptedPassages) {
              final ref = (
                sourceId: opened.source.sourceId,
                revision: opened.source.revision,
                generation: opened.generation,
                startUtf16: opened.start,
                endUtf16: opened.end,
              );
              final current = await memory.readCitedPassage(
                _partialSourceRef(ref),
              );
              if (current?.generation != opened.generation ||
                  current?.text != opened.text) {
                throw const ChatContextException(ContextFailure.staleEvidence);
              }
              confirmed.add(ref);
            }
            await chat.failWithPartialEvidence(
              _writer,
              PartialInvestigationEvidence(
                id,
                archive.policyVersion,
                confirmed,
              ),
              basedOn: context,
              isCancelled: isCancelled,
              beforeCommit: beforePartialEvidenceCommit,
            );
          },
          expectedSequence: archive.sequence,
          expectedPolicy: archive.policyVersion,
        );
      } else {
        await chat.finish(
          _writer,
          id,
          RunStatus.failed,
          reason: result.failure ?? 'execution_failed',
        );
      }
    } catch (e) {
      // Never expose provider bodies, headers, credentials or raw exceptions.
      final cancelled = isCancelled();
      final failure =
          _askContextFailure(e) ?? (e is AgentFailure ? e.code : null);
      if (!cancelled && failure == null) {
        error = 'Investigation failed. Check provider settings, network and local disk. No automatic retry was made.';
      }
      if (!started && retryRunId == null) {
        // Submission can commit before startup fails. Close that queued turn.
        try {
          await chat.cancel(_writer, id);
        } on ChatConflict {
          // No submission was committed.
        }
      }
      if (started && !published) {
        if (cancelled) {
          cancel();
          await _cancelWrite;
        }
        await chat.finish(
          _writer,
          id,
          cancelled ? RunStatus.cancelled : RunStatus.failed,
          reason: cancelled ? 'cancelled' : failure ?? 'host_execution_failed',
        );
      }
    } finally {
      final interruptedAt = investigationClock();
      try {
        compactionJournal?.close();
        journal?.close();
        await ai.shutdown();
        await _cancelWrite;
        if (progress case final entry?) {
          if (published) {
            await _investigations.remove(entry.origin);
          } else if (entry.firstInterruption == null) {
            await _investigations.save(entry.interrupted(interruptedAt));
          }
        }
      } finally {
        _cancelWrite = null;
        _activeRunId = null;
        _cancellation = null;
        try {
          await refresh(notify: false);
        } finally {
          busy = false;
          _overviewProgress = null;
          _active?.complete();
          _active = null;
          if (_recordingTimelinePending || recordingTimelineError != null) {
            captureTimelineChanged();
          }
          _scheduleBackgroundSynthesis();
          embeddings.wake();
          if (!_closing) notifyListeners();
        }
      }
    }
  }

  bool get canStopAnswer => busy && _cancellation != null;

  void cancel() {
    _cancellation?.cancel();
    final decision = _checkInDecision;
    if (decision != null && !decision.isCompleted) decision.complete();
    final id = _activeRunId;
    if (id != null && _cancelWrite == null) {
      // Record the request as soon as the store is writable. If publication
      // holds the transaction, its SQLite commit filter sees the token first.
      final write = _cancelWrite = chat.cancel(_writer, id);
      unawaited(write.catchError((Object _) {}));
    }
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closing = true;
    integrations.dispose();
    _investigationExpiry?.cancel();
    _stopBackgroundSynthesis();
    cancel();
    await _noteSuggestions?.close();
    final saving = _sourceBatches == 0
        ? null
        : (_sourcesSaved = Completer<void>()).future;
    await _active?.future;
    await _recordingTimelineWrite;
    if (_notes != null &&
        (_recordingTimelinePending || recordingTimelineError != null)) {
      await _syncRecordingTimeline();
    }
    await _profileChange?.future;
    await _turnChange?.future;
    await _meetingDeletion?.future;
    await _backgroundDrain;
    await saving;
    _configuration = null;
    _connectionCredentials.clear();
    _resolvedRoutes.clear();
    try {
      await embeddings.close();
    } finally {
      _notes?.close();
      personalMemory.close();
      await memory.close();
      await chat.close();
      await _lock.unlock();
      await _lock.close();
      dispose();
    }
  }
}

Meeting recordingMeeting(String id, DateTime startedAt) => Meeting(
  id: id,
  title: 'Recording • ${startedAt.toUtc().toIso8601String()}',
  startedAt: startedAt.toUtc(),
  timezone: 'UTC',
);

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'desktop_embeddings.dart';
import 'desktop_synthesis.dart';
import 'memory_preflight.dart';
import 'transcript_limits.dart';

String newId() =>
    'd${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';

/// Session-only credential owner. Never serialized or discovered from the host.
class SessionProvider {
  SessionProvider(this.provider, this.modelId, String key)
    : credential = ProviderCredential(provider, key) {
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(modelId)) {
      throw ArgumentError('Enter a valid provider model ID.');
    }
  }
  final LiveProvider provider;
  final String modelId;
  final ProviderCredential credential;
  @override
  String toString() => 'SessionProvider(redacted)';
}

class SavedTurn {
  SavedTurn(this.runId, this.question);
  final String runId, question;
  String encodedAnswer = '';
  RunStatus status = RunStatus.queued;
  String reason = '';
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
    return Map.unmodifiable(decoded);
  }

  String get failureDescription {
    if (reason == 'child_result_budget') {
      return 'The archive investigation returned more evidence than the assistant can use in one answer. Ask a narrower question.';
    }
    final code = reason.startsWith('child_') ? reason.substring(6) : reason;
    return switch (code) {
      'provider_http' || 'provider_protocol_or_transport' => 'The provider request failed. Check network, model ID and account availability.',
      'provider_auth' => 'The provider rejected the key or its permissions. Reconnect with an authorized key.',
      'provider_rate_limit' => 'The provider rate limit was reached. Wait before explicitly sending again.',
      'stale_context_retry' => 'Chat history or archive evidence changed during this investigation. Send the question again to use the current context.',
      'deadline' || 'provider_timeout' =>
        'The request timed out. Provider charges may still apply.',
      'encoding_budget' =>
        'The investigation reached its local semantic search limit.',
      'encoding_input_budget' =>
        'The semantic search query was too long. Try a shorter question.',
      'model_budget' || 'tool_budget' || 'provider_request_budget' =>
        'The investigation reached its work limit. Ask a narrower question.',
      'context_budget' => 'The investigation exceeded the amount of text it can process at once. Ask a narrower question.',
      'tool_result_context_budget' => 'The retrieved evidence exceeded the investigation’s text limit. Ask about a specific meeting, topic, or time range.',
      'provider_input_budget' => 'The request was too large to send to the selected provider. Ask a narrower question.',
      'provider_status' ||
      'model_protocol' ||
      'malformed_input_or_output' ||
      'provider_unsupported_part' => 'The model response did not match the adapter protocol. Check model compatibility.',
      _ => 'Investigation stopped ($reason). No automatic retry was made.',
    };
  }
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
  );
  final Directory directory;
  final MemoryStore memory;
  final Future<DesktopEmbeddingWorker> Function(Directory)? _openEmbeddingWorker;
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
  final RandomAccessFile _lock;
  late WriterToken _writer;
  SessionProvider? _configuration;
  SessionProvider? get configuration => _configuration;

  ({SessionProvider provider, http.Client? client})? _backgroundConsent;
  Future<void>? _backgroundDrain;
  CancellationController? _backgroundCancellation;
  Timer? _backgroundLeaseWake;
  bool _backgroundWake = false;
  int _sourceBatches = 0;
  Completer<void>? _sourcesSaved;
  int _backgroundSynthesisRevision = 0;
  String? _backgroundSynthesisError;
  bool get backgroundSynthesisEnabled => _backgroundConsent != null;
  bool get backgroundSynthesisRunning => _backgroundCancellation != null;
  bool get providerBusy => busy || backgroundSynthesisRunning;
  int get backgroundSynthesisRevision => _backgroundSynthesisRevision;
  String? get backgroundSynthesisError => _backgroundSynthesisError;
  List<Meeting> meetings = [];
  List<SourceSnapshot> sources = [];
  List<SavedTurn> turns = [];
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
  Duration investigationTimeout = const Duration(seconds: 90);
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
    try {
      validateMemoryOwnership(File(p.join(directory.path, 'memory.sqlite')));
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
      await controller.refresh();
      await controller.embeddings.restore();
      return controller;
    } catch (_) {
      await controller.close();
      rethrow;
    }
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
    for (final event in await _events()) {
      switch (event.data) {
        case UserSubmitted(:final runId, :final text):
          byRun[runId] = SavedTurn(runId, text);
        case TextAppended(:final runId, :final text):
          byRun[runId]?.encodedAnswer += text;
        case RunChanged(:final runId, :final status, :final reason):
          byRun[runId]?.status = status;
          byRun[runId]?.reason = reason;
        case final PartialInvestigationEvidence evidence:
          byRun[evidence.runId]?._partialEvidence = evidence;
        case TurnDeleted(:final runId):
          byRun.remove(runId);
        default:
          break;
      }
    }
    turns = byRun.values.toList();
    // Fail closed at load, before UI rendering, on unsupported completed payloads.
    for (final turn in turns) {
      if (turn.status == RunStatus.succeeded && turn.answer == null) {
        throw const FormatException('Completed run has no answer envelope');
      }
    }
    _savedOverview =
        await _readOverviewCheckpoint(byRun) ??
        turns.reversed
            .map((turn) => turn.answer?['meetingOverviewCheckpoint'])
            .whereType<String>()
            .firstOrNull;
    if (notify) notifyListeners();
  }

  void configure(SessionProvider? value) {
    if (_closing || busy) return;
    _stopBackgroundSynthesis();
    _configuration = value;
    _backgroundSynthesisError = null;
    notifyListeners();
  }

  /// Consent is tied to this connected session, including its provider/model.
  /// Enabling it also makes existing eligible queue entries available.
  void enableBackgroundSynthesis({http.Client? client}) {
    final config = configuration;
    if (_closing || config == null) {
      throw StateError('Connect a provider first.');
    }
    if (backgroundSynthesisEnabled) return;
    _backgroundConsent = (provider: config, client: client);
    _backgroundSynthesisError = null;
    _scheduleBackgroundSynthesis();
    notifyListeners();
  }

  void pauseBackgroundSynthesis() {
    _stopBackgroundSynthesis();
    if (!_closing) notifyListeners();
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
    if (_closing || !backgroundSynthesisEnabled) return;
    _backgroundWake = true;
    if (_backgroundDrain != null || busy || _sourceBatches != 0) return;
    _backgroundLeaseWake?.cancel();
    _backgroundLeaseWake = null;
    // Coalesce successive saves and give foreground actions a turn first.
    _backgroundDrain = Future<void>(_drainBackgroundSynthesis).whenComplete(() {
      _backgroundDrain = null;
      if (_backgroundWake) _scheduleBackgroundSynthesis();
    });
  }

  Future<void> _drainBackgroundSynthesis() async {
    while (_backgroundWake && !_closing && !busy && _sourceBatches == 0) {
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
          _stopBackgroundSynthesis();
          _backgroundSynthesisError = 'A synthesis request failed. Check the meeting’s job history and provider settings before enabling again.';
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
          _stopBackgroundSynthesis();
          _backgroundSynthesisError = 'Background synthesis paused. Check local storage and provider settings.';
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

  Future<void> selectMeeting(Meeting meeting) async {
    selectedMeeting = meeting;
    selectedSource = null;
    final all = <SourceSnapshot>[];
    while (true) {
      final page = await memory.listSources(
        meetingId: meeting.id,
        offset: all.length,
      );
      all.addAll(page);
      if (page.length < 100) break;
    }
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

  Future<void> importTranscript({
    required Meeting meeting,
    required String sourceId,
    required int revision,
    required String text,
    String? reason,
  }) => withFinalizedSourceBatch(() async {
    if (busy) throw StateError('Wait for the investigation to finish.');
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
    await memory.ingestMeetingSource(
      meeting,
      SourceInput(
        eventId: newId(),
        sourceId: sourceId,
        revision: revision,
        kind: SourceKind.transcript,
        content: text,
        recordedAt: meeting.startedAt,
        ingestedAt: DateTime.now().toUtc(),
        finalized: true,
        meetingId: meeting.id,
        startMs: head?.input.startMs,
        endMs: head?.input.endMs,
        reason: reason,
      ),
    );
    await refresh();
    await selectMeeting(meeting);
  });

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

  Future<void> enableEmbeddings({Directory? cache, Directory? installedModels}) =>
      _changeEmbeddings(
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
    final config = configuration;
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
      journalPath: (promptVersion) =>
          p.join(directory.path, 'synthesis-$promptVersion-${newId()}.jsonl'),
      cancel: cancellation,
      client: client,
      windowed: windowed,
      background: background,
    );
  }

  Future<void> ask(
    String question, {
    http.Client? client,
    bool primeDecisionSearch = true,
  }) async {
    final config = configuration;
    if (_closing || providerBusy || config == null) {
      throw StateError('Configure a provider first.');
    }
    if (question.trim().isEmpty || question.length > 4000) {
      throw ArgumentError('Enter a question of 1–4,000 characters.');
    }
    busy = true;
    _overviewProgress = null;
    _active = Completer<void>();
    error = null;
    final cancellation = _cancellation = CancellationController();
    bool isCancelled() => _closing || cancellation.token.isCancelled;
    notifyListeners();
    final id = newId();
    final ai = Genkit(isDevEnv: false, promptDir: null);
    RequestJournal? journal;
    var started = false;
    try {
      await chat.submit(
        _writer,
        branchId: branch,
        expectedVersion: (await chat.branchHead(branch)).version,
        submissionId: 'submission-$id',
        runId: id,
        text: question,
      );
      await chat.startRun(_writer, id);
      started = true;
      _activeRunId = id;
      if (isCancelled()) cancel();
      await refresh();
      await embeddings.quiesce();
      // Use one archive frontier from pre-assembly through durable publication.
      final archive = await memory.observeRun(() async => null);
      final context =
          await ChatContextAssembler(
            chat,
            decodeAnswer: HistoricalAnswer.decodeInvestigation,
            evidenceReader: _ArchiveEvidenceReader(memory),
          ).assemble(
            writer: _writer,
            branchId: branch,
            runId: id,
            isCancelled: isCancelled,
          );
      journal = RequestJournal.create(
        p.join(directory.path, 'request-$id.jsonl'),
      );
      final hybridRetrieval = await embeddings.capability();
      final deadline = DateTime.now().add(investigationTimeout);
      final registration = LiveModelRegistration(
        ai: ai,
        provider: config.provider,
        credential: config.credential,
        modelName: config.modelId,
        journal: journal,
        client: client,
        limits: const ProviderLimits(maxRequests: 8),
        deadline: deadline,
        beforeDispatch: () async {
          await beforeProviderDispatch?.call();
          try {
            await memory.observeRun(
              () async => null,
              expectedSequence: archive.sequence,
              expectedPolicy: archive.policyVersion,
            );
            await context.ensureCurrent(isCancelled: isCancelled);
          } catch (e) {
            final code = _askContextFailure(e);
            if (code != null) throw AgentFailure(code);
            rethrow;
          }
        },
      );
      final memoryAgent = MemoryAgent(
        boundedPassages: true,
        primeDecisionSearch: primeDecisionSearch,
        hybridRetrieval: hybridRetrieval,
        ai: ai,
        model: registration.model,
        capabilities: registration.capabilities,
      );
      final result =
          await AssistantAgent(
            ai: ai,
            model: registration.model,
            capabilities: registration.capabilities,
            memory: memoryAgent,
          ).run(
            query: question,
            store: memory,
            identities: (i) =>
                DelegationIds(runId: '$id-child-$i', operationId: '$id-op-$i'),
            allowUpdates: false,
            allowedLocalities: {
              ModelLocality.remote,
              if (hybridRetrieval != null) ModelLocality.sameMachine,
            },
            budget: RequestBudget(
              maxModelCalls: 8,
              maxToolCalls: 100,
              maxEncodingCalls: hybridRetrieval == null ? 0 : 4,
            ),
            chatContext: context,
            cancel: cancellation.token,
            deadline: deadline,
            savedMeetingOverview: _savedOverview,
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
      } else if (result.succeeded) {
        final encoded = jsonEncode({
          'version': 2,
          'text': result.answer!.text,
          'evidence': result.answer!.evidence.map((e) => e.toJson()).toList(),
          'provider': config.provider.name,
          'model': config.modelId,
          'modelCalls': result.modelCalls,
          'toolCalls': result.toolCalls,
          'internalOperations': result.internalOperations,
          if (result.investigationCheckpoints.isNotEmpty)
            'investigationCheckpoints': result.investigationCheckpoints,
          'meetingOverviewCheckpoint': ?result.meetingOverviewCheckpoint,
          'sourceSequence': archive.sequence,
        });
        // Preserve complete Unicode scalar boundaries within bounded events.
        final scalars = encoded.runes.toList();
        final chunks = <String>[];
        for (var i = 0; i < scalars.length; i += 4000) {
          chunks.add(
            String.fromCharCodes(
              scalars.sublist(i, min(i + 4000, scalars.length)),
            ),
          );
        }
        await memory.withRunPublicationFence(
          () => chat.completeText(
            _writer,
            id,
            chunks,
            isCancelled: isCancelled,
            basedOn: context,
            beforeCommit: beforeAnswerCommit,
          ),
          expectedSequence: archive.sequence,
          expectedPolicy: archive.policyVersion,
        );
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
      final failure = _askContextFailure(e);
      if (!cancelled && failure == null) {
        error = 'Investigation failed. Check provider settings, network and local disk. No automatic retry was made.';
      }
      if (started) {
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
      try {
        journal?.close();
        await ai.shutdown();
        await _cancelWrite;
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
          _scheduleBackgroundSynthesis();
          embeddings.wake();
          if (!_closing) notifyListeners();
        }
      }
    }
  }

  void cancel() {
    _cancellation?.cancel();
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
    _stopBackgroundSynthesis();
    cancel();
    final saving = _sourceBatches == 0
        ? null
        : (_sourcesSaved = Completer<void>()).future;
    await _active?.future;
    await _backgroundDrain;
    await saving;
    _configuration = null;
    try {
      await embeddings.close();
    } finally {
      await memory.close();
      await chat.close();
      await _lock.unlock();
      await _lock.close();
      dispose();
    }
  }
}

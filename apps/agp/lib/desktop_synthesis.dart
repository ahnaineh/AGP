import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;

const _providerTimeout = Duration(seconds: 60);

/// Called only by an explicit desktop action. One selected meeting, one
/// claimed job and at most one provider request. Inspection is a separate read.
Future<SynthesisOutcome> runDesktopSynthesis({
  required MemoryStore store,
  required String meetingId,
  required LiveProvider provider,
  required String modelId,
  required ProviderCredential credential,
  required String journalPath,
  required CancellationToken cancel,
  http.Client? client,
  bool windowed = false,
}) async {
  final ai = Genkit(isDevEnv: false, promptDir: null);
  final cancellation = SynthesisCancellation();
  final transport = CancellationController();
  final unlink = cancel.onCancel(() {
    cancellation.cancel();
    transport.cancel();
  });
  RequestJournal? journal;
  Future<void>? pending;
  try {
    Future<T> execute<T>(
      Future<T> Function(MeetingSynthesisExecutor executor) run,
    ) {
      final ledger = journal = RequestJournal.create(journalPath);
      final registration = LiveModelRegistration(
        ai: ai,
        provider: provider,
        credential: credential,
        modelName: modelId,
        journal: ledger,
        client: client,
        limits: const ProviderLimits(maxRequests: 1, timeout: _providerTimeout),
      );
      final executor = MeetingSynthesisExecutor(
        generate: registration.generate,
        maxContextCharacters: registration.capabilities.maxContextCharacters,
        cancel: transport.token,
      );
      final result = run(executor);
      pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
      return result;
    }

    final worker = SynthesisWorker(
      store,
      (input) => execute((executor) => executor(input)),
      maxInputBytes: 32000,
      executionTimeout: const Duration(seconds: 65),
      leaseDuration: const Duration(minutes: 2),
    );
    return await worker.runOne(
      meetingId: meetingId,
      cancellation: cancellation,
      longSynthesis: windowed
          ? LongSynthesis(
              executorId:
                  '${MeetingSynthesisExecutor.windowPromptVersion}:${provider.name}:$modelId',
              maxRequests: 1,
              executeWindow: (window) =>
                  execute((executor) => executor.executeWindow(window)),
              reconcile: (meeting, evidence) => execute(
                (executor) => executor.reconcileWindows(meeting, evidence),
              ),
            )
          : null,
    );
  } finally {
    unlink();
    transport.cancel();
    // Let the adapter finish writing admission/outcome metadata before closing
    // the journal, even if cancellation already returned a worker outcome.
    try {
      await pending;
      journal?.close();
    } finally {
      await ai.shutdown();
    }
  }
}

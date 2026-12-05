import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;

/// The template for one meeting's account, and whether its current account
/// may be kept as a starting point (false when it used another template).
typedef SummaryTemplateChoice = ({
  SummaryTemplate template,
  bool reusePrevious,
});

const desktopSynthesisLimits = ProviderLimits(
  maxRequests: 1,
  timeout: Duration(seconds: 60),
);

/// One worker step and at most one provider request. The caller either
/// authorizes one selected meeting or holds explicit session consent.
Future<SynthesisOutcome> runDesktopSynthesis({
  required MemoryStore store,
  String? meetingId,
  required LiveProvider provider,
  required String modelId,
  required ProviderCredential credential,
  String? upstream,
  required String Function(String promptVersion) journalPath,
  required CancellationToken cancel,
  http.Client? client,
  BeginProviderUsage? beginUsage,
  bool windowed = false,
  bool background = false,
  SummaryTemplateChoice Function(String meetingId)? templateFor,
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
      String promptVersion,
      Future<T> Function(MeetingSynthesisExecutor executor) run, {
      String? meetingId,
      bool window = false,
    }) async {
      final names = await store.speakerNames(meetingId);
      final choice = meetingId == null || window
          ? null
          : templateFor?.call(meetingId);
      final ledger = journal = RequestJournal.create(
        journalPath(promptVersion),
      );
      final registration = LiveModelRegistration(
        ai: ai,
        provider: provider,
        credential: credential,
        modelName: modelId,
        upstream: upstream,
        journal: ledger,
        client: client,
        limits: desktopSynthesisLimits,
        beginUsage: beginUsage,
        usageFeature: UsageFeature.summaries,
      );
      final executor = MeetingSynthesisExecutor(
        generate: registration.generate,
        maxContextCharacters: registration.capabilities.maxContextCharacters,
        cancel: transport.token,
        template: choice?.template ?? SummaryTemplate.general,
        reusePrevious: choice?.reusePrevious ?? true,
        speakerNames: names,
      );
      final result = run(executor);
      pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
      return result;
    }

    final worker = SynthesisWorker(
      store,
      (input) => execute(
        MeetingSynthesisExecutor.promptVersion,
        (executor) => executor(input),
        meetingId: input.manifest.meetingId,
      ),
      maxInputBytes: 32000,
      executionTimeout: const Duration(seconds: 65),
      leaseDuration: const Duration(minutes: 2),
    );
    return await worker.runOne(
      meetingId: meetingId,
      background: background,
      recordAdmission: !windowed,
      cancellation: cancellation,
      longSynthesis: windowed || background
          ? LongSynthesis(
              executorId:
                  '${MeetingSynthesisExecutor.windowCheckpointVersion}:${provider.name}:$modelId${upstream == null ? "" : ":$upstream"}',
              maxRequests: 1,
              executeWindow: (window) => execute(
                MeetingSynthesisExecutor.windowPromptVersion,
                (executor) => executor.executeWindow(window),
                meetingId: window.spans.first.source.meetingId,
                window: true,
              ),
              reconcile: (meeting, evidence) => execute(
                MeetingSynthesisExecutor.windowPromptVersion,
                (executor) => executor.reconcileWindows(meeting, evidence),
                meetingId: meeting,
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

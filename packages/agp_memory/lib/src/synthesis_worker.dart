import 'dart:async';
import 'dart:convert';

import 'memory_run.dart';
import 'memory_store.dart';
import 'models.dart';
import 'synthesis_windows.dart';

/// Only proposal data is exposed. No lease, run, operation ID, coverage
/// selection, SQL, or separate writer is supplied to an executor.
class SynthesisInput {
  SynthesisInput(
    this.manifest,
    this.currentPage, {
    this.currentPageSupported = false,
  });
  final MeetingManifest manifest;
  final PageDraft? currentPage;
  final bool currentPageSupported;
  Map<String, dynamic> toJson() => {
    'manifest': manifest.toJson(),
    'sources': [for (final s in manifest.sources) s.input.toJson()],
    'current_page': currentPage?.toJson(),
  };
}

typedef SynthesisExecutor = Future<PageDraft> Function(SynthesisInput input);

class SynthesisCancellation {
  final _signal = Completer<void>();
  bool get isCancelled => _signal.isCompleted;
  void cancel() {
    if (!isCancelled) _signal.complete();
  }
}

class SynthesisOutcome {
  SynthesisOutcome(this.status, {this.jobId, this.receipt, this.reason});
  final String status;
  final String? jobId;
  final CommitReceipt? receipt;
  final String? reason;
}

/// One meeting account with an injected executor. With background consent,
/// windows are used for oversized short inputs and existing checkpoints.
class SynthesisWorker {
  SynthesisWorker(
    this.store,
    this.execute, {
    this.maxSources = 100,
    this.maxInputBytes = 64000,
    this.maxOutputBytes = 32000,
    this.maxAttempts = 3,
    this.executionTimeout = const Duration(seconds: 15),
    this.leaseDuration = const Duration(minutes: 1),
    this.retryDelay = const Duration(seconds: 30),
    this.afterCommit,
  }) {
    if (maxSources < 1 ||
        maxInputBytes < 1 ||
        maxOutputBytes < 1 ||
        maxAttempts < 1 ||
        executionTimeout.inMicroseconds <= 0 ||
        leaseDuration <= executionTimeout ||
        retryDelay.isNegative) {
      throw ArgumentError(
        'Positive budgets and lease > execution timeout required',
      );
    }
  }
  final MemoryStore store;
  final SynthesisExecutor execute;
  final int maxSources, maxInputBytes, maxOutputBytes, maxAttempts;
  final Duration executionTimeout, leaseDuration, retryDelay;

  /// Publication already committed. Failure here preserves its durable receipt.
  final Future<void> Function(CommitReceipt receipt)? afterCommit;
  static String accountId(String meetingId) => 'meeting-account:$meetingId';

  Future<SynthesisOutcome?> recover(String jobId) async {
    final state = await store.inspectSynthesis(jobId);
    final json = state?['receipt'];
    if (json == null) return null;
    return SynthesisOutcome(
      'committed',
      jobId: jobId,
      receipt: CommitReceipt.fromJson(json as Map<String, dynamic>),
      reason: 'recovered_receipt',
    );
  }

  Future<SynthesisOutcome> runOne({
    String? meetingId,
    SynthesisCancellation? cancellation,
    LongSynthesis? longSynthesis,
    bool background = false,
    bool recordAdmission = false,
  }) async {
    void checkCancellation() {
      if (cancellation?.isCancelled ?? false) {
        throw MemoryException(
          code: 'cancelled',
          message: 'Synthesis cancelled',
        );
      }
    }

    if (cancellation?.isCancelled ?? false) {
      return SynthesisOutcome('cancelled');
    }
    final lease = await store.claimJob(
      supportedKinds: {'synthesize_source'},
      synthesisMeetingId: meetingId,
      leaseDuration: leaseDuration,
      longSynthesis: longSynthesis != null,
      backgroundSynthesis: background,
      backgroundWindowExecutor: background ? longSynthesis?.executorId : null,
    );
    if (lease == null) return SynthesisOutcome('idle');
    MemoryRun? run;
    LongSynthesis? activeWindows;
    try {
      final windows = activeWindows =
          longSynthesis != null &&
              (!background || await store.shouldUseSynthesisWindows(lease))
          ? longSynthesis
          : null;
      if (windows == null && await store.jobAttempts(lease) > maxAttempts) {
        await store.deferJob(
          lease,
          reason: 'attempts_exhausted',
          blocked: true,
        );
        return SynthesisOutcome(
          'blocked',
          jobId: lease.id,
          reason: 'attempts_exhausted',
        );
      }
      run = await MemoryRun.start(
        store,
        runId: 'synthesis:${lease.id}:${lease.token}',
        lease: lease,
        maxCalls: windows == null ? 12 : 10 + windows.maxRequests * 2,
      );
      final manifest = await run.readMeetingManifest(
        maxSources: windows == null
            ? maxSources
            : SynthesisWindowPlan.maxSources,
        maxBytes: windows == null
            ? maxInputBytes
            : SynthesisWindowPlan.maxSourceBytes,
      );
      final id = accountId(manifest.meetingId);
      final current = await run.readPage(id);
      if (current != null && current.page == null) {
        throw MemoryException(
          code: 'unavailable_account',
          message: 'Account repair requires a separate supported workflow',
        );
      }
      final activeRun = run;
      Future<T> dispatch<T>(Future<T> Function() generate) async {
        await store.renewJob(lease, leaseDuration);
        await activeRun.checkpoint();
        checkCancellation();
        final result = await Future.any([
          generate(),
          if (cancellation != null)
            cancellation._signal.future.then<T>((_) {
              throw MemoryException(
                code: 'cancelled',
                message: 'Synthesis cancelled',
              );
            }),
        ]).timeout(executionTimeout);
        await activeRun.checkpoint();
        checkCancellation();
        return result;
      }

      final PageDraft proposed;
      if (windows == null) {
        final input = SynthesisInput(
          manifest,
          current?.page,
          currentPageSupported: current?.health == EvidenceHealth.supported,
        );
        if (utf8.encode(jsonEncode(input.toJson())).length > maxInputBytes) {
          throw MemoryException(
            code: 'oversized_scope',
            message: 'Context exceeds budget',
          );
        }
        proposed = await dispatch(() async {
          if (background || recordAdmission) {
            await store.admitShortSynthesis(
              lease,
              manifest,
              background: background,
            );
            checkCancellation();
          }
          return execute(input);
        });
      } else {
        final plan = SynthesisWindowPlan(manifest);
        Future<SynthesisCheckpoint> progress({bool start = false}) =>
            store.prepareSynthesisProgress(
              lease,
              manifest,
              plan,
              windows.executorId,
              background: start && background,
            );
        checkCancellation();
        var checkpoint = await progress(start: true);
        Future<T> dispatchStage<T>(Future<T> Function() generate) =>
            dispatch(() async {
              await store.admitSynthesisStage(
                lease,
                manifest,
                maxAttempts: maxAttempts,
                background: background,
              );
              checkCancellation();
              return generate();
            });
        for (
          var i = 0;
          i < windows.maxRequests && checkpoint.proposal == null;
          i++
        ) {
          checkCancellation();
          final windowIndex = checkpoint.results.length;
          if (windowIndex < plan.windows.length) {
            final notes = await dispatchStage(
              () => windows.executeWindow(plan.windows[windowIndex]),
            );
            await store.saveSynthesisStage(
              lease,
              manifest,
              plan,
              notes: notes,
              checkCancellation: checkCancellation,
            );
          } else {
            final evidence = plan.reopen(checkpoint.results);
            final reconciled = await dispatchStage(
              () => windows.reconcile(manifest.meetingId, evidence),
            );
            _validateProposal(reconciled, id);
            await store.saveSynthesisStage(
              lease,
              manifest,
              plan,
              proposal: reconciled,
              checkCancellation: checkCancellation,
            );
          }
          checkpoint = await progress();
        }
        final saved = checkpoint.proposal;
        if (saved == null) {
          await store.pauseSynthesisProgress(lease, manifest);
          return SynthesisOutcome('in_progress', jobId: lease.id);
        }
        proposed = saved;
      }
      _validateProposal(proposed, id);
      Map<String, dynamic> content(PageDraft page) =>
          page.toJson()..remove('reason');
      final unchanged =
          current?.page != null &&
          current!.health == EvidenceHealth.supported &&
          jsonEncode(content(current.page!)) == jsonEncode(content(proposed));
      await store.renewJob(lease, leaseDuration);
      checkCancellation();
      final receipt = await run.commit(
        operationId: 'synthesis:${lease.id}',
        pages: unchanged ? [] : [proposed],
        checkPublication: checkCancellation,
      );
      await afterCommit?.call(receipt).timeout(executionTimeout);
      await run.finish();
      return SynthesisOutcome('committed', jobId: lease.id, receipt: receipt);
    } catch (error) {
      run?.cancel();
      final recovered = await recover(lease.id);
      if (recovered != null) return recovered;
      final code = error is MemoryException
          ? error.code
          : error is TimeoutException
          ? 'execution_timeout'
          : 'executor_failed';
      final reason = activeWindows != null && code == 'oversized_scope'
          ? 'long_scope_limit'
          : code;
      try {
        await store.deferJob(
          lease,
          reason: reason,
          maxAttempts: maxAttempts,
          delay: background ? Duration.zero : retryDelay,
          windowed: activeWindows != null,
          backgroundWindowExecutor: background
              ? activeWindows?.executorId
              : null,
          blocked:
              const {
                'long_scope_limit',
                'unsupported_scope',
                'unfinished_scope',
                'unavailable_account',
                'attempts_exhausted',
              }.contains(reason) ||
              (activeWindows == null &&
                  const {
                    'oversized_scope',
                    'invalid_proposal',
                  }.contains(reason)),
        );
      } on MemoryException catch (e) {
        if (e.code != 'lease_conflict') rethrow;
        return SynthesisOutcome('fenced', jobId: lease.id, reason: reason);
      }
      final state = await store.inspectSynthesis(lease.id);
      return SynthesisOutcome(
        (state?['outcome'] as String?) ?? 'fenced',
        jobId: lease.id,
        reason: reason,
      );
    }
  }

  void _validateProposal(PageDraft proposed, String id) {
    if (proposed.id != id ||
        proposed.parentId != null ||
        proposed.links.isNotEmpty ||
        utf8.encode(jsonEncode(proposed.toJson())).length > maxOutputBytes) {
      throw MemoryException(
        code: 'invalid_proposal',
        message: 'Invalid meeting account',
      );
    }
  }
}

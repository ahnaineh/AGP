// Opt-in live acceptance target. Sends one question about a synthetic meeting
// per invocation. Builds with the same native bridge and assets as the app.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

class _EphemeralKeyring implements ProviderKeyring {
  final keys = <String, String>{};
  @override
  Future<String> read(String id) async => keys[id]!;
  @override
  Future<void> write(String id, String key) async {
    keys[id] = key;
  }

  @override
  Future<void> remove(String id) async {
    keys.remove(id);
  }
}

bool interactiveMode() => Platform.environment['DUO_TEST_INTERACTIVE'] == '1';

Future<void> _seedHistory(
  DesktopController c, {
  required bool localSummary,
}) async {
  const selected = 'synthetic-planning-transcript',
      other = 'fixture-other-source';
  const branch = DesktopController.branch;
  final writer = await c.chat.acquireWriter('fixture-history');
  final rows = [
    ('Summary input marker', localSummary ? selected : other, false),
    ('Selected history marker', selected, false),
    ('Other history marker', other, false),
    ('Mixed history marker', selected, true),
  ];
  for (final (i, (answer, source, inherited)) in rows.indexed) {
    final run = 'fixture-history-$i';
    await c.chat.submit(
      writer,
      branchId: branch,
      expectedVersion: (await c.chat.branchHead(branch)).version,
      submissionId: 'submit-$run',
      runId: run,
      text: 'Previous question $i',
    );
    await c.chat.startRun(writer, run);
    if (i == 2) {
      final context =
          await ChatContextAssembler(
            c.chat,
            evidenceReader: ArchiveEvidenceReader(c.memory),
            decodeAnswer: HistoricalAnswer.decodeInvestigation,
          ).assemble(
            writer: writer,
            branchId: branch,
            runId: run,
            limits: ContextLimits(maxHistoryTurns: 1),
            compaction: ChatCompaction(
              maxInputBytes: 8000,
              maxSummaryBytes: 1000,
              summarize: (input, ensureCurrent) async {
                await ensureCurrent();
                if (!jsonEncode(input.toJson())
                    .contains('Summary input marker')) {
                  throw StateError(
                    'The fixture summary missed its source turn.',
                  );
                }
                return localSummary
                    ? 'Selected summary marker'
                    : 'Other summary marker';
              },
            ),
          );
      if (context.continuation == null) {
        throw StateError('Missing fixture continuation.');
      }
    }
    await c.chat.completeText(writer, run, [
      jsonEncode({
        'version': 2,
        'automaticContext': true,
        'text': answer,
        'provider': 'codex',
        'model': 'default',
        'modelCalls': 1,
        'toolCalls': 1,
        'sourceSequence': await c.memory.sequence,
        'evidence': [SourceRef(sourceId: source, revision: 1).toJson()],
        if (inherited)
          'contextEvidence': [SourceRef(sourceId: other, revision: 1).toJson()],
      }),
    ], isCancelled: () => false);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final code = Platform.environment['DUO_TEST_CONNECTION'];
  final provider = LiveProvider.values
      .where((p) => p.foregroundChat && p.name == code)
      .firstOrNull;
  if (provider == null) {
    throw ArgumentError(
      'Set DUO_TEST_CONNECTION to chatgpt, codex, claudeCode, antigravity or pi.',
    );
  }
  final dir = await Directory.systemTemp.createTemp('duo-subscription-test-');
  final keyring = _EphemeralKeyring();
  final closed = Completer<void>();
  final lifecycle = interactiveMode()
      ? AppLifecycleListener(
          onExitRequested: () async {
            if (!closed.isCompleted) closed.complete();
            return AppExitResponse.cancel;
          },
        )
      : null;
  final interactive = interactiveMode();
  final control = Platform.environment['DUO_TEST_CONTROL'];
  var c = await DesktopController.open(dir, providerKeyring: keyring);
  try {
    await c.seedSynthetic();
    final scriptedHistory =
        Platform.environment['DUO_TEST_HISTORY_CONTROL'] == '1';
    final scopeControl =
        scriptedHistory ||
        Platform.environment['DUO_TEST_SCOPE_CONTROL'] == '1';
    if (scopeControl) {
      await c.importTranscript(
        meeting: Meeting(
          id: 'fixture-other',
          title: 'Other meeting',
          startedAt: DateTime.utc(2026, 10, 1),
          timezone: 'UTC',
        ),
        sourceId: 'fixture-other-source',
        revision: 1,
        text: '[00:00:01] UnrelatedSpeaker: This belongs to another meeting.',
      );
    }
    if (scriptedHistory) {
      await _seedHistory(c, localSummary: provider == LiveProvider.pi);
      await c.close();
      c = await DesktopController.open(dir, providerKeyring: keyring);
    }
    runApp(AgpApp(controller: c));
    if (interactive) {
      String? previous;
      c.addListener(() {
        if (c.signingInToChatGpt && previous != c.chatGptSignInStatus) {
          previous = c.chatGptSignInStatus;
          stdout.writeln('DUO_TEST_PHASE $previous');
        }
      });
      stdout.writeln(
        'DUO_TEST_READY Open Settings > AI models in the synthetic workspace.',
      );
      while (!closed.isCompleted &&
          (c.configuration?.provider != provider || c.changingProvider)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (closed.isCompleted) return;
      stdout.writeln(
        'DUO_TEST_CONNECTED ${c.providerProfiles.firstWhere((p) => p.provider == provider).models.length} eligible models',
      );
      // Exploratory greetings and other questions leave the window open.
      // The evaluator grades only the announced room-booking question.
      while (!closed.isCompleted &&
          (c.busy ||
              c.turns.isEmpty ||
              !c.turns.last.question.toLowerCase().contains('book') ||
              !c.turns.last.question.toLowerCase().contains('room') ||
              c.turns.last.answer == null && c.turns.last.reason.isEmpty)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (closed.isCompleted) return;
    } else {
      if (provider == LiveProvider.chatgpt) {
        await c.connectChatGpt();
      } else {
        await c.useInstalledAgent(provider);
        if (Platform.environment['DUO_TEST_RECONNECT_MODEL']
            case final model?) {
          final id = c.providerRoute(ProviderRole.chat)!.connectionId;
          await c.assignProviderRole(ProviderRole.chat, (
            connectionId: id,
            model: model,
            upstream: null,
          ));
          await c.disconnectConnection(id);
          await c.authorizeConnection(id);
          if (c.configuration?.modelId != model) {
            throw StateError('Reconnect replaced the selected model.');
          }
          await c.useInstalledAgent(provider);
        }
      }
      final pending = c.ask(
        'For the observatory open evening, who agreed to book the room and by when? Cite the original meeting.',
        activeRecordingId: scopeControl ? 'fixture-other' : null,
        scopedMeetingId: 'synthetic-planning',
        useExplicitScope: true,
      );
      if (control == 'cancel') {
        final started = File(Platform.environment['DUO_TEST_STARTED']!);
        final limit = DateTime.now().add(const Duration(seconds: 15));
        while (!await started.exists() && DateTime.now().isBefore(limit)) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        if (!await started.exists()) {
          throw StateError('The scripted agent did not start.');
        }
        c.cancel();
      }
      await pending;
    }
    final turn = c.turns.last;
    final answer = turn.meetingNoteText ?? '';
    stdout.writeln(
      'DUO_TEST ${jsonEncode({'provider': provider.name, 'status': turn.status.name, 'reason': turn.reason, 'answer': answer, 'citations': turn.citationView.sources.length})}',
    );
    if (control == 'forged' || control == 'cancel') {
      final withheld =
          turn.answer == null &&
          (control == 'cancel'
              ? turn.status.name == 'cancelled'
              : turn.reason == 'model_protocol');
      if (!withheld) throw StateError('An unverified answer was released.');
    } else {
      if (!answer.toLowerCase().contains('jon') ||
          !answer.toLowerCase().contains('tuesday')) {
        throw StateError('The synthetic question was not answered correctly.');
      }
      await c.close();
      c = await DesktopController.open(dir, providerKeyring: keyring);
      final restored = c.turns.last;
      var reopened = false;
      for (final ref in restored.citationView.sources.whereType<SourceRef>()) {
        final source = await c.memory.readSource(
          ref.sourceId,
          revision: ref.revision,
        );
        if (source == null || ref.startUtf16 == null || ref.endUtf16 == null) {
          continue;
        }
        final span = source.input.content
            .substring(ref.startUtf16!, ref.endUtf16!)
            .toLowerCase();
        if (span.contains('jon') && span.contains('tuesday')) reopened = true;
      }
      stdout.writeln(
        'DUO_TEST ${jsonEncode({'provider': provider.name, 'reopenedSupportingSpan': reopened})}',
      );
      if (!reopened) {
        throw StateError(
          'The supporting citation did not reopen after restart.',
        );
      }
      if (interactive) {
        if (provider == LiveProvider.chatgpt) {
          await c.disconnectConnection(
            c.providerProfiles.firstWhere((p) => p.provider == provider).id,
          );
        }
        runApp(AgpApp(key: UniqueKey(), controller: c));
        stdout.writeln(
          'DUO_TEST_REVIEW The answer and its citation are ready.',
        );
        await closed.future;
      }
    }
  } catch (e) {
    stderr.writeln(
      'DUO_TEST failure ${e is StateError || e is AgentFailure || e is ProviderProfileException ? e : e.runtimeType}',
    );
    exitCode = 1;
  } finally {
    if (provider == LiveProvider.chatgpt) {
      for (final profile in c.providerProfiles.where(
        (p) => p.provider == provider,
      )) {
        await c.disconnectConnection(profile.id);
      }
    }
    await c.close();
    await dir.delete(recursive: true);
    lifecycle?.dispose();
    exit(exitCode);
  }
}

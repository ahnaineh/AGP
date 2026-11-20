import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'desktop_background_synthesis_dialog.dart';
import 'desktop_capture_host.dart';
import 'desktop_capture_panel.dart';
import 'desktop_controller.dart';
import 'desktop_embedding_dialog.dart';
import 'desktop_evidence.dart';
import 'desktop_meeting_records.dart';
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
          ? await DesktopCaptureHost.open(controller.directory)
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
    title: 'AGP • Meeting notebook',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      fontFamily: 'DejaVu Sans',
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff285dad),
        surface: const Color(0xfff7f9fc),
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
      appBar: AppBar(
        title: const Text('AGP / Meeting notebook'),
        actions: [
          if (widget.capture case final capture?)
            DesktopMeetingRecordsButton(
              workspace: c.directory,
              inspectMedia: capture.inspectMedia,
            ),
          IconButton(
            onPressed: c.providerBusy
                ? null
                : () => desktopEmbeddingDialog(context, c),
            tooltip: 'Local embeddings',
            icon: const Icon(Icons.manage_search),
          ),
          IconButton(
            onPressed: () => showBackgroundSynthesisSettings(context, c),
            tooltip: c.backgroundSynthesisRunning
                ? 'Background synthesis running'
                : c.backgroundSynthesisError != null
                ? 'Background synthesis needs attention'
                : c.backgroundSynthesisEnabled
                ? 'Background synthesis on'
                : 'Background synthesis off',
            icon: Icon(
              c.backgroundSynthesisError != null
                  ? Icons.error_outline
                  : c.backgroundSynthesisEnabled
                  ? Icons.auto_awesome
                  : Icons.auto_awesome_outlined,
            ),
          ),
          TextButton.icon(
            onPressed: c.busy ? null : () => providerDialog(context, c),
            icon: const Icon(Icons.tune),
            label: Text(
              c.configuration == null
                  ? 'Connect provider'
                  : '${c.configuration!.provider.name} / ${c.configuration!.modelId}',
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: SelectableText(
          'Local workspace: ${c.directory.path}\nLexical search ready • ${c.embeddings.status}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final notebook = _notebook();
          final chat = _chat();
          if (constraints.maxWidth < 950) {
            return DefaultTabController(
              length: 2,
              child: Column(
                children: [
                  const TabBar(
                    tabs: [
                      Tab(text: 'Meetings & evidence'),
                      Tab(text: 'Ask AGP'),
                    ],
                  ),
                  Expanded(child: TabBarView(children: [notebook, chat])),
                ],
              ),
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 5, child: notebook),
              const VerticalDivider(width: 1),
              Expanded(flex: 6, child: chat),
            ],
          );
        },
      ),
    ),
  );

  Widget _notebook() => Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Meetings & evidence',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            FilledButton.icon(
              onPressed: c.busy ? null : () => importDialog(context, c),
              icon: const Icon(Icons.add),
              label: const Text('Import text'),
            ),
          ],
        ),
        if (widget.capture case final capture?)
          Row(
            children: [
              Expanded(
                child: DesktopCapturePanel(
                  controller: capture.controls,
                  host: capture,
                ),
              ),
              if (_transcription case final transcription?)
                ListenableBuilder(
                  listenable: Listenable.merge([capture, capture.controls]),
                  builder: (context, _) => TextButton(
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
                    child: const Text('Transcribe'),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 12),
        TextField(
          controller: search,
          decoration: InputDecoration(
            labelText: 'Find exact words across transcripts',
            suffixIcon: IconButton(
              icon: const Icon(Icons.search),
              onPressed: () => act(() async {
                final found = search.text.trim().isEmpty
                    ? null
                    : await c.memory.findSources(
                        search.text.trim(),
                        limit: 100,
                      );
                if (mounted) setState(() => hits = found);
              }),
            ),
          ),
          onSubmitted: (_) => act(() async {
            final found = search.text.trim().isEmpty
                ? null
                : await c.memory.findSources(search.text.trim(), limit: 100);
            if (mounted) setState(() => hits = found);
          }),
        ),
        const SizedBox(height: 12),
        if (c.meetings.isEmpty) ...[
          const Text(
            'Bring a meeting into your notebook. Import a UTF-8 transcript or paste text with its meeting details.',
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: c.busy ? null : () => act(c.seedSynthetic),
            child: const Text('Add optional synthetic example'),
          ),
        ],
        if (c.meetings.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey(c.selectedMeeting?.id),
            initialValue: c.selectedMeeting?.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Meeting'),
            items: c.meetings
                .map(
                  (m) => DropdownMenuItem(
                    value: m.id,
                    child: Text(m.title, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: (id) => act(() async {
              await c.selectMeeting(c.meetings.firstWhere((m) => m.id == id));
              setState(() => hits = null);
            }),
          ),
        if (c.selectedMeeting case final meeting?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: SelectableText(
                    '${meeting.id}\n${meeting.startedAt.toIso8601String()} • ${meeting.timezone}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: c.busy
                      ? null
                      : () => showMeetingAccount(context, c, meeting),
                  child: const Text('Meeting account'),
                ),
              ],
            ),
          ),
        if (hits != null)
          Text(
            '${hits!.length} lexical matches (up to 100). Clear search to browse.',
          ),
        SizedBox(
          height: 100,
          child: ListView(
            children: [
              for (final source in hits ?? c.sources)
                ListTile(
                  dense: true,
                  selected:
                      c.selectedSource?.input.sourceId == source.input.sourceId,
                  title: Text(
                    '${source.input.sourceId} / revision ${source.input.revision}',
                  ),
                  subtitle: Text(
                    source.input.content.replaceAll('\n', ' '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => act(
                    () => c.inspectCitation(
                      SourceRef(
                        sourceId: source.input.sourceId,
                        revision: source.input.revision,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: c.selectedSource == null
              ? const Center(
                  child: Text(
                    'Select a transcript or open an answer citation.',
                  ),
                )
              : SingleChildScrollView(
                  child: SelectionArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${c.selectedSource!.input.sourceId} / revision ${c.selectedSource!.input.revision}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Meeting: ${c.selectedSource!.input.meetingId}\nRecorded: ${c.selectedSource!.input.recordedAt.toIso8601String()}\nSpeaker identity: unassigned',
                        ),
                        if (c.selectedSource!.input case SourceInput(
                          :final startMs?,
                          :final endMs?,
                        ))
                          Text(
                            '${startMs / 1000}–${endMs / 1000} s'
                            '${c.selectedSource!.input.sourceId.startsWith('asr/') ? ' on the saved track epoch' : ''}',
                          ),
                        if (c.selectedSource!.input.reason != null)
                          Text('Correction: ${c.selectedSource!.input.reason}'),
                        const SizedBox(height: 16),
                        Text(
                          c.selectedSource!.input.content,
                          style: const TextStyle(height: 1.6),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    ),
  );

  Widget _chat() => Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Ask your meeting archive',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text(
          'Ask a new question or follow up on a recent turn. Each investigation checks the archive for current evidence.',
        ),
        const SizedBox(height: 8),
        const Text(
          'Sending may share recent chat history and relevant transcript evidence with the selected provider and incur charges. Each investigation allows 8 model requests, 100 tool calls and internal operations combined, and 90 seconds. The app makes no automatic retries.',
        ),
        const Divider(height: 24),
        Expanded(
          child: ListView(
            children: [
              if (c.turns.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    'Import a transcript, connect a provider, then ask for an overview or a specific answer. For the synthetic example: “What was approved, and what is still undecided?”',
                  ),
                ),
              for (final turn in c.turns)
                Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        turn.question,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (turn.answer case final answer?) ...[
                        SelectableText(
                          answer['text'] as String,
                          style: const TextStyle(height: 1.5),
                        ),
                        const SizedBox(height: 6),
                        SavedEvidence(
                          controller: c,
                          evidence: [
                            for (final value in answer['evidence'] as List)
                              SourceRef.fromJson(value as Map<String, dynamic>),
                          ],
                          act: act,
                        ),
                        Text(
                          '${answer['provider']} / ${answer['model']}'
                          ' • ${answer['modelCalls']} model calls'
                          ' • ${answer['toolCalls']}'
                          '${answer['version'] == 1 ? ' total operations' : ' model tool calls • ${answer['internalOperations']} internal operations'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if ((answer['evidence'] as List<dynamic>).isEmpty)
                          const Text(
                            'No evidence citations returned. This reply is not verified meeting evidence.',
                          ),
                        const Text(
                          'Saved answer: citation validity is checked when opened. Re-imported evidence may have changed.',
                        ),
                      ] else ...[
                        Text(
                          turn.status == RunStatus.failed
                              ? turn.failureDescription
                              : '${turn.status.name}${turn.reason.isEmpty ? '' : ': ${turn.reason}'}',
                          style: const TextStyle(color: Color(0xff7c3a29)),
                        ),
                        if (turn.partialEvidence case final passages
                            when passages.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          const Text('Partial investigation evidence'),
                          const Text(
                            'The investigation ended before an answer was ready. Review the original passages opened before the deadline.',
                          ),
                          SavedEvidence(
                            controller: c,
                            evidence: passages,
                            act: act,
                            interruptedRunId: turn.runId,
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (c.error != null)
          Text(c.error!, style: const TextStyle(color: Colors.red)),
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
        if (c.pendingOverview case final progress? when !c.busy)
          Text(
            'Saved overview: visited ${progress.visited} of ${progress.total} eligible meetings',
          ),
        const SizedBox(height: 8),
        TextField(
          controller: question,
          minLines: 2,
          maxLines: 5,
          maxLength: 4000,
          decoration: const InputDecoration(
            labelText: 'Ask a question or follow up',
            hintText: 'What did we decide about…?',
            helperText: 'Try “What were these meetings about?” for an archive overview.',
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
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
            FilledButton.icon(
              onPressed: c.providerBusy || c.configuration == null
                  ? null
                  : () => act(() async {
                      final text = question.text;
                      question.clear();
                      await c.ask(text);
                    }),
              icon: const Icon(Icons.send),
              label: const Text('Send'),
            ),
          ],
        ),
      ],
    ),
  );
}

Future<void> providerDialog(
  BuildContext context,
  DesktopController controller,
) => showDialog<void>(
  context: context,
  builder: (_) => _ProviderDialog(controller: controller),
);

class _ProviderDialog extends StatefulWidget {
  const _ProviderDialog({required this.controller});
  final DesktopController controller;
  @override
  State<_ProviderDialog> createState() => _ProviderDialogState();
}

class _ProviderDialogState extends State<_ProviderDialog> {
  late final model = TextEditingController(
    text: widget.controller.configuration?.modelId ?? '',
  );
  final keyController = TextEditingController();
  late var provider =
      widget.controller.configuration?.provider ?? LiveProvider.openai;
  DesktopController get controller => widget.controller;
  String? error;
  @override
  void dispose() {
    keyController.clear();
    keyController.dispose();
    model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Connect a provider'),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Remote API only. The key stays in this app session and is cleared on disconnect or exit. Nothing is read from environment variables or existing credentials. Connecting makes no model request and turns off background synthesis.',
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<LiveProvider>(
            initialValue: provider,
            items: LiveProvider.values
                .map((p) => DropdownMenuItem(value: p, child: Text(p.name)))
                .toList(),
            onChanged: (value) => provider = value!,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: model,
            decoration: const InputDecoration(
              labelText: 'Exact model ID from your provider',
              helperText: 'Must support this adapter’s tool-calling protocol.',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: keyController,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'API key (session only)',
            ),
          ),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          controller.configure(null);
          Navigator.pop(context);
        },
        child: const Text('Disconnect'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          try {
            controller.configure(
              SessionProvider(provider, model.text.trim(), keyController.text),
            );
            Navigator.pop(context);
          } catch (_) {
            setState(
              () => error = 'Enter a valid model ID and nonempty API key.',
            );
          }
        },
        child: const Text('Connect for this session'),
      ),
    ],
  );
}

Future<void> importDialog(BuildContext context, DesktopController controller) =>
    showDialog<void>(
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
                    if (context.mounted) Navigator.pop(context);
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

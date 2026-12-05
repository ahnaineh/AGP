import 'dart:async';
import 'dart:convert';

import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:schemantic/schemantic.dart';

import 'core.dart';
import 'live_provider.dart' show ProviderHttpFailure, messageForContextBudget;
import 'presentation.dart';
import 'prompts.dart';
import 'query_translation.dart';
import 'report.dart';
import 'web_search.dart';

part 'tools.dart';

/// Something the user told the assistant about themselves.
class PersonalMemoryItem {
  const PersonalMemoryItem({
    required this.id,
    required this.statement,
    required this.recordedAt,
    this.topic,
    this.current = true,
    this.endUtf16,
  });
  final int id;
  final String statement;
  final String? topic;
  final DateTime recordedAt;

  /// False when a later entry replaced this one.
  final bool current;

  /// End of the delivered prefix when cited. The statement stays whole so
  /// the host can verify the identity of the saved entry.
  final int? endUtf16;
}

/// Host-owned personal memory. The model decides when to use it.
abstract interface class PersonalMemoryStore {
  /// Whether the user allowed saving new entries.
  bool get canSave;
  Future<List<PersonalMemoryItem>> search(String query);
  Future<PersonalMemoryItem> save({
    required String statement,
    String? topic,
    int? replaces,
  });

  /// Returns false when no such entry exists.
  Future<bool> forget(int id);
}

/// A host-provided tool that the assistant can invoke (for example, local UI
/// customization). Host tools cannot issue evidence citations or bypass archive
/// policy; tools with [mutatesHostState] set to `true` are disabled when
/// [AssistantAgent.readOnly] is `true`.
class HostTool {
  const HostTool({
    required this.name,
    required this.description,
    required this.inputSchema,
    required this.call,
    this.mutatesHostState = false,
    this.promptGuidance,
    this.describeAction,
  });

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;
  final Future<Object?> Function(Map<String, dynamic> input) call;
  final bool mutatesHostState;
  final String? promptGuidance;

  /// Set for a tool that writes or sends on the user's behalf: describes the
  /// call for [AssistantAgent.approveAction] before it runs. It may throw
  /// [ArgumentError] for invalid input, which the model can correct.
  final AgentAction Function(Map<String, dynamic> input)? describeAction;
}

/// A host tool failure the model can see and recover from, such as a
/// provider refusing a request. Its message becomes the tool result.
class HostToolException implements Exception {
  const HostToolException(this.code, this.message);
  final String code, message;
  @override
  String toString() => message;
}

/// A write or send the assistant is about to make, as the user reviews it.
class AgentAction {
  const AgentAction({
    required this.tool,
    required this.title,
    this.details = const [],
    this.meetingId,
    this.ask,
  });

  /// The tool that makes it, for example `agp_note_add`.
  final String tool;

  /// What will happen, in a short sentence: "Add a note to a meeting".
  final String title;

  /// Labelled values the user reviews, in order.
  final List<(String, String)> details;

  /// The meeting it changes, when there is one; the host shows its title.
  final String? meetingId;

  /// Overrides the host's Agent actions setting for this action: true always
  /// waits for the user, false runs at once with a receipt. Null follows the
  /// setting. Web search uses its own setting this way.
  final bool? ask;
}

/// The chat's web search: the service, and whether each search waits for the
/// user to approve its exact query. Leave it null on [AssistantAgent] when
/// web search is disabled; the tool is then not offered at all.
class WebSearchAccess {
  const WebSearchAccess({required this.provider, this.askFirst = true});
  final WebSearchProvider provider;
  final bool askFirst;
}

/// What a host write tool returns when the provider did not confirm it.
/// The model sees [result]; [AssistantAgent.onActionFinished] gets this
/// object as its error argument, so the host can show "not confirmed"
/// instead of "done".
class UncertainActionResult {
  const UncertainActionResult(this.result, this.message);
  final Object? result;
  final String message;
}

/// Built-in tools that go through [AssistantAgent.approveAction].
const _gatedBuiltIns = {
  'agp_note_add',
  'agp_note_revise',
  'agp_personal_save',
  'agp_personal_forget',
};

/// Decides whether an [AgentAction] runs: after the user approves it, or at
/// once when the user lets the assistant act without asking.
typedef AgentActionGate = Future<bool> Function(AgentAction action);

/// One earlier message of the conversation.
class ChatTurn {
  const ChatTurn.user(this.text) : fromUser = true;
  const ChatTurn.assistant(this.text) : fromUser = false;
  final bool fromUser;
  final String text;
}

enum AnswerStatus { answered, partial, notFound }

String answerStatusName(AnswerStatus s) => switch (s) {
  AnswerStatus.answered => 'answered',
  AnswerStatus.partial => 'partial',
  AnswerStatus.notFound => 'not_found',
};

/// An issued citation occurrence and its verified numbers in the answer text.
typedef AnswerCitationSpan = ({int start, int end, List<int> numbers});

class AssistantAnswer {
  AssistantAnswer(
    this.text, {
    this.status = AnswerStatus.answered,
    List<SourceRef> sources = const [],
    List<NoteCitation> notes = const [],
    List<PersonalMemoryItem> personal = const [],
    List<String> limitations = const [],
    this.citationOrder = const [],
    this.citationSpans = const [],
    this.presentation,
    this.reports = const [],
    List<WebSource> web = const [],
  }) : sources = List.unmodifiable(sources),
       web = List.unmodifiable(web),
       notes = List.unmodifiable(notes),
       personal = List.unmodifiable(personal),
       limitations = List.unmodifiable(limitations);
  final String text;
  final AnswerStatus status;

  /// Exact transcript spans the answer relies on.
  final List<SourceRef> sources;
  final List<NoteCitation> notes;
  final List<PersonalMemoryItem> personal;
  final List<AssistantReport> reports;

  /// Web pages the answer cites (W… handles). Never meeting evidence: they
  /// are not released through the archive and cannot anchor notes, reports
  /// or presentations.
  final List<WebSource> web;

  /// Tool handles in the order of the host-numbered inline citations.
  final List<String> citationOrder;
  final List<AnswerCitationSpan> citationSpans;

  List<SourceRef> get publicationSources => [
    ...sources,
    for (final report in reports) ...report.sources,
  ];

  /// Host-observed caveats: cut-off investigations, corrected sources.
  final List<String> limitations;

  /// Apply the classification from the latest archive fence.
  AssistantAnswer withCheckedSources(ReleaseReport report) {
    final checked = _checkedRefs(report);
    SourceRef? recheck(SourceRef original) =>
        checked.where((ref) => sameReportPassage(ref, original)).firstOrNull;

    final byOriginalSource = sources.map(recheck).toList();
    final order = <String>[];
    final numbers = <int, int>{};
    var nextSource = 0;
    for (final (index, handle) in citationOrder.indexed) {
      if (handle.startsWith('S') && byOriginalSource[nextSource++] == null) {
        continue;
      }
      order.add(handle);
      numbers[index + 1] = order.length;
    }
    final (projected, spans) = _writeAnswerCitations(text, [
      for (final span in citationSpans)
        (
          start: span.start,
          end: span.end,
          numbers: [for (final number in span.numbers) ?numbers[number]],
        ),
    ]);
    return AssistantAnswer(
      projected,
      status: status,
      sources: byOriginalSource.whereType<SourceRef>().toList(),
      citationOrder: List.unmodifiable(order),
      citationSpans: spans,
      reports: [
        for (final report in reports) report.withCheckedSources(checked),
      ],
      notes: notes,
      personal: personal,
      web: web,
      limitations: [
        ...limitations,
        if (report.superseded.isNotEmpty)
          '${report.superseded.length} cited source(s) were corrected after being read; those citations are historical.',
      ],
      // Every row quotes a cited span; a row whose span is no longer current
      // (corrected, removed or unreadable) must not keep showing its quote.
      presentation:
          presentation != null &&
              presentation!.rows.every(
                (row) => report.current.any(
                  (ref) =>
                      ref.sourceId == row.source.sourceId &&
                      ref.revision == row.source.revision,
                ),
              )
          ? presentation
          : null,
    );
  }

  /// Optional table, timeline or chart of cited evidence.
  final AnswerPresentation? presentation;
}

// At the archive fence the offsets come from the issued mapping.
(String, List<AnswerCitationSpan>) _writeAnswerCitations(
  String text,
  List<AnswerCitationSpan> changes,
) {
  final output = StringBuffer();
  final spans = <AnswerCitationSpan>[];
  var offset = 0;
  for (final change in changes) {
    output.write(text.substring(offset, change.start));
    if (change.numbers.isNotEmpty) {
      final start = output.length;
      output
        ..write(citationLeadingSpace(text.substring(change.start, change.end)))
        ..write('[${change.numbers.join(', ')}]');
      spans.add((start: start, end: output.length, numbers: change.numbers));
    }
    offset = change.end;
  }
  output.write(text.substring(offset));
  return (output.toString(), List.unmodifiable(spans));
}

List<SourceRef> _checkedRefs(ReleaseReport report) => [
  ...report.current,
  ...report.retained,
  for (final ref in report.superseded)
    SourceRef(
      sourceId: ref.sourceId,
      revision: ref.revision,
      historical: true,
      startUtf16: ref.startUtf16,
      endUtf16: ref.endUtf16,
    ),
];

class AssistantOutcome {
  AssistantOutcome({
    this.answer,
    this.failure,
    this.providerRefusalMessage,
    required List<TurnUsage> usage,
    required this.modelCalls,
    required this.toolCalls,
    required this.encodingCalls,
    this.translationCalls = 0,
    required this.recoveredErrors,
    required this.peakContextCharacters,
    this.usedPrivateEvidence = false,
    this.usedWeb = false,
    this.webSearches = 0,
    List<PersonalMemoryItem> saved = const [],
    List<int> forgotten = const [],
    List<UserNote> notesWritten = const [],
  }) : notesWritten = List.unmodifiable(notesWritten),
       usage = List.unmodifiable(usage),
       saved = List.unmodifiable(saved),
       forgotten = List.unmodifiable(forgotten);
  final AssistantAnswer? answer;
  final bool usedPrivateEvidence;

  /// Whether web search results were shown to the model in this answer.
  final bool usedWeb;

  /// Web searches that ran (approved or allowed).
  final int webSearches;
  final String? failure;
  final String? providerRefusalMessage;
  final List<TurnUsage> usage;
  final int modelCalls, toolCalls, encodingCalls, recoveredErrors;

  /// Search-query translation calls, successful or not.
  final int translationCalls;
  final int peakContextCharacters;

  /// Personal memory changes made during this answer (already applied).
  final List<PersonalMemoryItem> saved;
  final List<int> forgotten;

  /// Notes the assistant added or revised during this answer.
  final List<UserNote> notesWritten;
  bool get succeeded => failure == null;

  /// Metadata only: no question, answer or source text.
  Map<String, Object?> toMetadata() => {
    'status': succeeded ? 'ok' : 'failed',
    'failure': failure,
    'answer_status': answer == null ? null : answerStatusName(answer!.status),
    'sources': answer?.sources.length,
    'notes': answer?.notes.length,
    'personal': answer?.personal.length,
    'model_calls': modelCalls,
    'tool_calls': toolCalls,
    'web_searches': webSearches,
    'encoding_calls': encodingCalls,
    'translation_calls': translationCalls,
    'recovered_errors': recoveredErrors,
    'peak_context_characters': peakContextCharacters,
    'usage': usage.map((u) => u.toJson()).toList(),
    'limitations': answer?.limitations,
  };
}

/// Scores of `(source id, revision, chunk index)` for a query from a semantic
/// index.
typedef SemanticScores =
    Future<Map<(String, int, int), double>?> Function(String query);
typedef UserNotesReader = Future<List<UserNote>> Function(String meetingId);

/// Runs one complete task in a user-selected agent runtime. The runtime owns
/// its model loop. Only the host can issue evidence handles and publish them.
typedef AssistantTaskRunner =
    Future<String> Function({
      required String instructions,
      required List<ChatTurn> conversation,
      required List<HostTool> tools,
      required CancellationToken cancel,
    });

/// The meeting assistant: one tool-using loop over the user's meetings,
/// notes and personal memory. The host dispatches and validates tool calls;
/// citations are handles the host issued, mapped back to exact spans.
class AssistantAgent<C> {
  AssistantAgent({
    required this.ai,
    required this.model,
    required this.capabilities,
    this.semanticScores,
    this.semanticLocality = ModelLocality.sameMachine,
    this.queryTranslator,
    this.userNotes,
    this.onUserNotesShown,
    this.notesWriter,
    this.personalMemory,
    this.learnsPersonalMemory = false,
    this.hostTools = const [],
    this.webSearch,
    this.approveAction,
    this.onActionFinished,
    this.asksBeforeActions = true,
    this.approvalUnavailable,
    this.readOnly = false,
    this.enableReports = false,
    DateTime Function()? clock,
    this.maxToolResultCharacters = 7000,
    this.maxRecoverableErrors = 6,
    this.singleRetrieval = false,
    this.taskRunner,
  }) : _clock = clock ?? DateTime.now {
    final seen = <String>{};
    for (final tool in hostTools) {
      if (_descriptions.containsKey(tool.name) || !seen.add(tool.name)) {
        throw ArgumentError('Duplicate or reserved host tool ${tool.name}.');
      }
    }
  }
  final Genkit ai;
  final ModelRef<C> model;
  final ModelCapabilities capabilities;
  final SemanticScores? semanticScores;
  final ModelLocality semanticLocality;

  /// Translates each search query into the languages of the archive, so a
  /// question finds meetings held in another language. Null searches the
  /// query as written. A recoverable translation failure uses that query too.
  final QueryTranslator? queryTranslator;
  final UserNotesReader? userNotes;
  final void Function(List<UserNote> notes)? onUserNotesShown;
  final MeetingNotesWriter? notesWriter;
  final PersonalMemoryStore? personalMemory;

  /// Whether a background step learns lasting facts from this chat, so the
  /// model saves only on explicit request.
  final bool learnsPersonalMemory;
  final List<HostTool> hostTools;

  /// Web search, when the user allows it. Null leaves the tool out.
  final WebSearchAccess? webSearch;

  /// Asked before every write or send: notes, explicit personal-memory saves
  /// and forgets, and host tools with [HostTool.describeAction]. Null runs
  /// them without asking. A declined action returns a tool result saying so.
  final AgentActionGate? approveAction;

  /// Called after an approved action ran, with the error when it failed, or
  /// an [UncertainActionResult] when the provider did not confirm it.
  final void Function(AgentAction action, Object? error)? onActionFinished;

  /// Whether [approveAction] waits for the user. False (Auto-accept) leaves
  /// the approval guidance out of the prompt.
  final bool asksBeforeActions;

  /// Set when no one can approve an action during this turn, such as a
  /// question from another app. Every action that would wait for approval
  /// (any write or send, and an action whose [AgentAction.ask] is true) is
  /// declined at once with this message instead of waiting. An action whose
  /// [AgentAction.ask] is false, such as web search set to Allowed, still
  /// runs.
  final String? approvalUnavailable;
  final bool readOnly;
  final bool enableReports;
  final DateTime Function() _clock;
  final int maxToolResultCharacters, maxRecoverableErrors;

  /// Retrieve once, answer without tools: the host runs one search with the
  /// question and the model answers from those passages. Same search, prompt,
  /// answer format and citation checks as the agent loop; only the model's own
  /// search decisions are removed. Used as the simpler-design baseline, and for
  /// models that cannot call tools.
  ///
  /// If a reply is malformed, truncated, or cites an unknown handle, the host
  /// asks the model to repair it (up to [maxRecoverableErrors] and the
  /// remaining model-call budget) without performing any new retrieval.
  final bool singleRetrieval;
  final AssistantTaskRunner? taskRunner;

  Future<AssistantOutcome> answer({
    required AnswerRun run,
    required String question,
    List<ChatTurn> history = const [],
    Meeting? activeRecording,
    Meeting? selectedMeeting,
    required RequestBudget budget,
    required Set<ModelLocality> allowedLocalities,
    CancellationToken? cancel,
    DateTime? deadline,
    int maxContextCharacters = 80000,
  }) async {
    final permitted = Set<ModelLocality>.of(allowedLocalities);
    final usage = <TurnUsage>[];
    final messages = <Message>[];
    var models = 0, tools = 0, errors = 0, peak = 0;
    final limit = maxContextCharacters < capabilities.maxContextCharacters
        ? maxContextCharacters
        : capabilities.maxContextCharacters;
    final controller = CancellationController();
    final unlink = cancel?.link(controller);
    Timer? timer;
    if (deadline != null) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        controller.cancel();
      } else {
        timer = Timer(remaining, controller.cancel);
      }
    }
    final toolbox = _Tools(
      run: run,
      agent: this,
      budget: budget,
      cancel: controller.token,
      limitedMeeting: taskRunner == null ? null : selectedMeeting,
      encodingAllowed: permitted.contains(semanticLocality),
      translationAllowed:
          queryTranslator == null ||
          permitted.contains(queryTranslator!.locality),
    )..maxResultCharacters = maxToolResultCharacters;
    final names = toolbox.names;
    final activeHostTools = toolbox.activeHostTools;
    if (!singleRetrieval && taskRunner == null) {
      _register(ai, names, hostTools: activeHostTools);
    }
    final toolSize = singleRetrieval
        ? 0
        : jsonEncode([
            for (final n in names)
              {
                'n': n,
                'd': _descriptions[n] ?? activeHostTools[n]!.description,
                's': _descriptions.containsKey(n)
                    ? _schema(n)
                    : activeHostTools[n]!.inputSchema,
              },
          ]).length;

    void check() {
      if (deadline != null && !DateTime.now().isBefore(deadline)) {
        throw const AgentFailure('deadline');
      }
      if (controller.token.isCancelled || run.isCancelled) {
        throw const AgentFailure('cancelled');
      }
    }

    int size({bool withTools = true}) =>
        jsonEncode(messages.expand(messageForContextBudget).toList()).length +
        (withTools ? toolSize : 0);

    AssistantOutcome outcome({
      AssistantAnswer? answer,
      String? failure,
      String? providerRefusalMessage,
    }) => AssistantOutcome(
      answer: answer,
      usedPrivateEvidence: toolbox.usedPrivateEvidence,
      usedWeb: toolbox.usedWeb,
      webSearches: toolbox.webSearches,
      failure: failure,
      providerRefusalMessage: providerRefusalMessage,
      usage: usage,
      modelCalls: models,
      toolCalls: tools,
      encodingCalls: toolbox.encodings,
      translationCalls: toolbox.translations,
      recoveredErrors: errors,
      peakContextCharacters: peak,
      saved: toolbox.saved,
      forgotten: toolbox.forgotten,
      notesWritten: toolbox.notesWritten,
    );

    try {
      check();
      if ((!capabilities.toolCalling && !singleRetrieval) ||
          capabilities.modelName != model.name ||
          !permitted.contains(capabilities.locality)) {
        throw const AgentFailure('provider_policy');
      }
      if (question.trim().isEmpty || limit < 4000) {
        throw const AgentFailure('invalid_request');
      }
      budget.reserveTool();
      tools++;
      final scopedMeeting = toolbox.limitedMeeting;
      final meetings = await run.meetings(
        meetingId: scopedMeeting?.id,
        limit: 30,
      );
      messages.add(
        Message(
          role: Role.system,
          content: [
            TextPart(
              text: assistantInstructions(
                now: _clock(),
                meetings: meetings,
                personalMemory: names.contains('agp_personal_search'),
                canSavePersonalMemory: names.contains('agp_personal_save'),
                canForgetPersonalMemory: names.contains('agp_personal_forget'),
                learnsPersonalMemory: learnsPersonalMemory,
                userNotes: userNotes != null,
                writeNotes: names.contains('agp_note_add'),
                activeRecording:
                    scopedMeeting == null ||
                        scopedMeeting.id == activeRecording?.id
                    ? activeRecording
                    : null,
                selectedMeeting: selectedMeeting,
                createReports:
                    names.contains('create_report') && !singleRetrieval,
                webSearch: singleRetrieval || webSearch == null
                    ? null
                    : (askFirst: webSearch!.askFirst),
                extraGuidance: singleRetrieval
                    ? const []
                    : [
                        if (approveAction != null &&
                            approvalUnavailable == null &&
                            asksBeforeActions &&
                            (names.any(_gatedBuiltIns.contains) ||
                                activeHostTools.values.any(
                                  (t) => t.describeAction != null,
                                )))
                          actionApprovalGuidance,
                        for (final tool in activeHostTools.values)
                          if (tool.promptGuidance case final guidance?
                              when guidance.trim().isNotEmpty)
                            guidance.trim(),
                      ],
              ),
            ),
          ],
        ),
      );
      // Earlier conversation; oldest turns drop first if it would not fit.
      final earlier = <Message>[
        for (final turn in history)
          Message(
            role: turn.fromUser ? Role.user : Role.model,
            content: [TextPart(text: turn.text)],
          ),
      ];
      while (earlier.isNotEmpty &&
          jsonEncode(earlier.map((m) => m.toJson()).toList()).length >
              limit * 0.3) {
        earlier.removeAt(0);
      }
      messages
        ..addAll(earlier)
        ..add(
          Message(
            role: Role.user,
            content: [TextPart(text: question)],
          ),
        );

      if (taskRunner case final execute?) {
        await run.checkpoint(requireCurrent: true);
        check();
        budget.reserveModel();
        models++;
        peak = size();
        if (peak > limit) throw const AgentFailure('context_budget');
        // Generations may issue parallel tool calls. Evidence handle allocation,
        // delivered revisions and the per-turn budget are owned by this run.
        var tail = Future<void>.value();
        var accepting = true;
        Future<Object?> dispatch(String name, Map<String, dynamic> args) async {
          if (!accepting) throw const AgentFailure('cancelled');
          final previous = tail;
          final next = Completer<void>();
          tail = next.future;
          try {
            await previous;
            check();
            if (!accepting) throw const AgentFailure('cancelled');
            budget.reserveTool();
            tools++;
            await run.checkpoint(requireCurrent: true);
            final value = await toolbox.dispatch(name, args);
            toolbox.takeDelivery()?.call(value);
            await run.checkpoint(requireCurrent: true);
            check();
            return value;
          } on _ToolError catch (error) {
            toolbox.takeDelivery();
            return {'error': error.code, 'message': error.message};
          } finally {
            next.complete();
          }
        }

        late final String reply;
        try {
          reply = await execute(
            instructions: messages.first.text,
            conversation: [
              for (final m in messages.skip(1))
                if (m.role == Role.user)
                  ChatTurn.user(m.text)
                else
                  ChatTurn.assistant(m.text),
            ],
            tools: [
              for (final name in names)
                HostTool(
                  name: name,
                  description:
                      _descriptions[name] ?? activeHostTools[name]!.description,
                  inputSchema: _descriptions.containsKey(name)
                      ? _schema(name)
                      : activeHostTools[name]!.inputSchema,
                  call: (args) => dispatch(name, args),
                ),
            ],
            cancel: controller.token,
          );
        } finally {
          accepting = false;
          await tail;
        }
        check();
        final parsed = parseFinalAnswer(reply);
        if (parsed == null ||
            parsed.citations.any((h) => !toolbox.shownHandles.contains(h))) {
          throw const AgentFailure('model_protocol');
        }
        return outcome(
          answer: await _release(
            run,
            parsed.answer,
            parsed.status,
            parsed.citations,
            toolbox,
            [],
            presentation: parsed.presentation,
          ),
        );
      }

      final initialLength = messages.length;
      void Function()? recordDelivery;
      var forced = false, wantFinal = false;
      if (singleRetrieval) {
        // Plain text, not tool messages, so models without tool support can
        // use this mode too. Size the retrieved passages against the remaining
        // context (no tools are sent on the request).
        forced = true;
        budget.reserveTool();
        tools++;
        Message batch(String results) => Message(
          role: Role.user,
          content: [
            TextPart(
              text:
                  'Search results for the question:\n$results\n\n'
                  '$singleRetrievalNotice',
            ),
          ],
        );
        int sent(String results) => jsonEncode(batch(results).toJson()).length;
        final wrapper = sent('');
        final room = limit - size(withTools: false) - wrapper - 32;
        final fit = room <= 0 ? 0 : (room * 0.8).floor();
        toolbox
          ..maxResultCharacters = fit.clamp(0, maxToolResultCharacters)
          // Measured as sent: escaping a JSON-heavy result into the message
          // text can make it much longer than the result itself.
          ..fitsContext = (result) => sent(jsonEncode(result)) - wrapper <= fit;
        final output = await toolbox.dispatch('agp_search', {
          'query': question.trim(),
          'limit': 15,
        });
        final delivery = toolbox.takeDelivery();
        recordDelivery = () => delivery?.call(output);
        messages.add(batch(jsonEncode(output)));
      }
      final softLimit = (limit * 0.85).floor();
      final finalPrompt = Message(
        role: Role.user,
        content: [TextPart(text: finalTurnNotice)],
      );
      final finalPromptSize = jsonEncode(finalPrompt.toJson()).length + 1;
      while (true) {
        check();
        bool overSoftLimit() => size(withTools: !forced) > softLimit;
        var compactedToFinal = false;
        if (overSoftLimit()) {
          _compact(messages, shorten: true);
          if (overSoftLimit()) {
            _compact(messages, shorten: true, keepLatest: false);
          }
          if (overSoftLimit()) _compact(messages);
          if (overSoftLimit()) {
            final index = messages.lastIndexWhere((m) => m.role == Role.tool);
            if (index >= 0) {
              final latest = messages[index];
              final soft = _fitToolBatch(
                latest,
                softLimit - size(withTools: !forced),
              );
              final omitted = _elidedResultCount(soft);
              if (omitted == 0) {
                messages[index] = soft;
              } else {
                // A list prefix may fit when the next call needs no tools.
                final hard = _fitToolBatch(
                  latest,
                  limit -
                      size(withTools: false) -
                      (forced ? 0 : finalPromptSize),
                );
                compactedToFinal = _elidedResultCount(hard) < omitted;
                messages[index] = compactedToFinal ? hard : soft;
              }
            }
          }
        }
        final finalTurn =
            wantFinal ||
            compactedToFinal ||
            budget.remainingModelCalls <= 1 ||
            budget.remainingToolCalls <= 2 ||
            overSoftLimit();
        if (finalTurn && !forced) {
          forced = true;
          messages.add(finalPrompt);
        }
        final current = size(withTools: !forced);
        if (current > peak) peak = current;
        if (current > limit) throw const AgentFailure('context_budget');

        recordDelivery?.call();
        recordDelivery = null;
        await run.checkpoint(requireCurrent: true);
        check();
        budget.reserveModel();
        models++;
        final response = await _withCancellation(
          ai.generate<Object?, C>(
            model: model,
            messages: messages,
            toolNames: forced ? const [] : names,
            returnToolRequests: true,
            maxTurns: 1,
            cancel: controller.token,
          ),
          controller.token,
        );
        usage.add(TurnUsage(models, response.usage));
        // Genkit reports a failed model call on the response, not by throwing.
        switch (response.cause) {
          case RecoverableReplyFailure()
              when (!forced ||
                      (singleRetrieval && budget.remainingModelCalls > 0)) &&
                  errors < maxRecoverableErrors:
            // Like a malformed answer: the model is asked to reply again.
            errors++;
            messages.add(
              Message(
                role: Role.user,
                content: [TextPart(text: unusableReplyNotice)],
              ),
            );
            continue;
          case final AgentFailure failure:
            throw failure;
          case final Object _:
            throw const AgentFailure('provider_failed');
        }
        check();
        final message = response.message;
        if (message == null ||
            message.role != Role.model ||
            message.content.isEmpty) {
          throw const AgentFailure('model_protocol');
        }
        messages.add(message);
        final requests = message.toolRequests;
        if (requests.isEmpty || forced) {
          final text = message.text;
          final parsed = parseFinalAnswer(text);
          final truncated = response.finishReason == FinishReason.length;
          if (parsed == null || truncated) {
            if ((!forced ||
                    (singleRetrieval && budget.remainingModelCalls > 0)) &&
                errors < maxRecoverableErrors) {
              errors++;
              messages.add(
                Message(
                  role: Role.user,
                  content: [
                    TextPart(
                      text: truncated
                          ? 'Your reply was cut off. Reply again, shorter, with only the JSON object.'
                          : malformedAnswerNotice,
                    ),
                  ],
                ),
              );
              continue;
            }
            // A cut-off JSON reply keeps only the readable part of its answer.
            final readable = readablePartialAnswer(text);
            if (readable == null) {
              throw const AgentFailure('model_protocol');
            }
            return outcome(
              answer: await _release(
                run,
                readable,
                AnswerStatus.partial,
                const [],
                toolbox,
                ['The reply had no verified structure or citations.'],
              ),
            );
          }
          final unknown = parsed.citations
              .where((h) => !toolbox.shownHandles.contains(h))
              .toList();
          if (unknown.isNotEmpty &&
              (!forced ||
                  (singleRetrieval && budget.remainingModelCalls > 0)) &&
              errors < maxRecoverableErrors) {
            errors++;
            messages.add(
              Message(
                role: Role.user,
                content: [
                  TextPart(
                    text:
                        'Your reply included citation handles you were not given. '
                        'Cite only handles shown next to evidence (S…, N…, P…, W…), or remove them. '
                        'Reply again with only the JSON object.',
                  ),
                ],
              ),
            );
            continue;
          }
          return outcome(
            answer: await _release(
              run,
              parsed.answer,
              // A claim whose citation was stripped is no longer supported.
              unknown.isNotEmpty && parsed.status == AnswerStatus.answered
                  ? AnswerStatus.partial
                  : parsed.status,
              parsed.citations.where((h) => !unknown.contains(h)).toList(),
              toolbox,
              presentation: parsed.presentation,
              [
                if (unknown.isNotEmpty)
                  'Removed ${unknown.length} citation(s) to evidence the assistant was not shown.',
                if (forced && !singleRetrieval)
                  'The investigation was cut short by budget or context limits.',
              ],
            ),
          );
        }

        // Parallel calls share the turn's remaining room in the context.
        final room = (limit * 0.85 - size()).floor();
        toolbox.maxResultCharacters = (room ~/ (requests.length + 1)).clamp(
          1500,
          maxToolResultCharacters,
        );
        final forgottenBefore = toolbox.forgotten.length;
        final results = <Part>[];
        final deliveries = <int, void Function(Object?)>{};
        for (final request in requests) {
          check();
          Object? output;
          if (budget.remainingToolCalls <= 0) {
            // A batch larger than the remaining allowance: answer the excess
            // with an error and force the final turn instead of failing.
            wantFinal = true;
            results.add(
              ToolResponsePart(
                toolResponse: ToolResponse(
                  name: request.name,
                  ref: request.ref,
                  output: const {
                    'error': 'budget_exhausted',
                    'message': 'No tool calls remain for this request.',
                  },
                ),
              ),
            );
            continue;
          }
          budget.reserveTool();
          tools++;
          try {
            if (!names.contains(request.name)) {
              throw _ToolError(
                'unknown_tool',
                'Unknown tool ${request.name}. Available: ${names.join(', ')}.',
              );
            }
            output = await toolbox.dispatch(request.name, request.input);
          } on _ToolError catch (e) {
            errors++;
            output = {'error': e.code, 'message': e.message};
          } on MemoryException catch (e) {
            if (e.code == 'policy_denied' ||
                e.code == 'cancelled' ||
                e.code == 'evidence_withdrawn' ||
                e.code == 'evidence_unavailable') {
              rethrow;
            }
            errors++;
            output = {'error': e.code, 'message': e.message};
          } on FormatException catch (e) {
            errors++;
            output = {'error': 'invalid_arguments', 'message': e.message};
          } on TypeError {
            errors++;
            output = {
              'error': 'invalid_arguments',
              'message': 'Arguments do not match the tool schema.',
            };
          }
          if (toolbox.takeDelivery() case final delivery?) {
            deliveries[results.length] = delivery;
          }
          results.add(
            ToolResponsePart(
              toolResponse: ToolResponse(
                name: request.name,
                ref: request.ref,
                output: output,
              ),
            ),
          );
        }
        if (toolbox.forgotten.length != forgottenBefore) {
          // Tool arguments, model text and opaque provider continuations may
          // echo a forgotten statement. Start the next call from the question.
          messages.removeRange(initialLength, messages.length);
          toolbox.reports.clear();
          messages.add(
            Message(
              role: Role.user,
              content: [
                TextPart(
                  text:
                      'Personal memory entries ${toolbox.forgotten.skip(forgottenBefore).join(', ')} were forgotten. Continue without them.',
                ),
              ],
            ),
          );
        } else {
          final batchIndex = messages.length;
          messages.add(Message(role: Role.tool, content: results));
          recordDelivery = () {
            final sent = messages[batchIndex].content;
            for (final entry in deliveries.entries) {
              final output = sent[entry.key].toolResponse!.output;
              if (!identical(output, _elidedToolResult)) entry.value(output);
            }
          };
        }
        if (errors > maxRecoverableErrors) wantFinal = true;
      }
    } catch (error) {
      if (usage.length < models) usage.add(TurnUsage(models, null));
      run.cancel();
      final failure = deadline != null && !DateTime.now().isBefore(deadline)
          ? 'deadline'
          : controller.token.isCancelled
          ? 'cancelled'
          : error is AgentFailure
          ? error.code
          : error is MemoryException
          ? error.code
          : error is CancelledException
          ? 'cancelled'
          : 'execution_failed';
      return outcome(
        failure: failure,
        providerRefusalMessage:
            failure == 'provider_forbidden' && error is ProviderHttpFailure
            ? error.refusalMessage
            : null,
      );
    } finally {
      timer?.cancel();
      unlink?.call();
    }
  }

  /// Release gate: deleted or excluded cited sources withhold the answer;
  /// corrected ones become historical citations with a limitation.
  Future<AssistantAnswer> _release(
    AnswerRun run,
    String text,
    AnswerStatus status,
    List<String> handles,
    _Tools tools,
    List<String> limitations, {
    Object? presentation,
  }) async {
    final declared = handles.where(tools.shownHandles.contains).toSet();
    final eligible = declared
        .where(
          (handle) =>
              tools.sources.containsKey(handle) ||
              tools.shownNotes.containsKey(handle) ||
              tools.personal.containsKey(handle) ||
              tools.web.containsKey(handle),
        )
        .toSet();
    final labels = <String, int>{};
    int label(String handle) =>
        labels.putIfAbsent(handle, () => labels.length + 1);
    final (rewritten, spans) = _writeAnswerCitations(text, [
      for (final match in proseCitationMarkers(text))
        (
          start: match.start,
          end: match.end,
          numbers: citationHandles(
            match.group,
            eligible,
          ).map(label).toSet().toList(),
        ),
    ]);
    eligible.forEach(label);
    final ordered = labels.keys.toList();
    final refs = [for (final h in ordered) ?tools.sources[h]];
    final report = await run.release([
      ...refs,
      for (final (draft, _) in tools.reports)
        for (final handle in draft.handlesFrom(tools.shownHandles).toSet())
          ?tools.sources[handle],
    ]);
    if (report.withdrawn.isNotEmpty) {
      throw const AgentFailure('evidence_withdrawn');
    }
    // Unreadable revisions are left out of the sources, never released.
    if (report.unavailable.isNotEmpty) {
      limitations = [
        ...limitations,
        'A cited passage could not be read from the archive and was left out.',
      ];
    }
    return AssistantAnswer(
      rewritten,
      status: status,
      sources: refs,
      citationOrder: List.unmodifiable(ordered),
      citationSpans: spans,
      reports: [
        for (final (draft, date) in tools.reports)
          _checkReport(draft, date, tools, _checkedRefs(report)),
      ],
      notes: [for (final h in ordered) ?tools.shownNotes[h]],
      personal: [for (final h in ordered) ?tools.shownPersonal(h)],
      web: [for (final h in ordered) ?tools.web[h]],
      limitations: limitations,
      presentation: _presentation(presentation, tools, handles.toSet()),
    ).withCheckedSources(report);
  }

  AssistantReport _checkReport(
    ReportDraft draft,
    DateTime date,
    _Tools tools,
    List<SourceRef> checked,
  ) {
    const unverified = '(unverified)';
    final labels = <String, String>{};
    final evidence =
        <
          ({
            SourceRef? transcript,
            NoteCitation? note,
            PersonalMemoryItem? personal,
          })
        >[];
    String cite(String handle) {
      if (!tools.shownHandles.contains(handle)) return unverified;
      final transcript = tools.sources[handle];
      final source = transcript == null
          ? null
          : checked
                .where((candidate) => sameReportPassage(candidate, transcript))
                .firstOrNull;
      final note = tools.shownNotes[handle];
      final personal = tools.shownPersonal(handle);
      if (source == null && note == null && personal == null) return unverified;
      return labels.putIfAbsent(handle, () {
        evidence.add((transcript: source, note: note, personal: personal));
        return '[${evidence.length}]';
      });
    }

    final content = draft.mapText(
      (value) {
        final eligible = tools.shownHandles;
        final clean = mapProseCitationMarkers(value, (group) {
          final resolved = citationHandles(group, eligible).map(cite).toSet()
            ..remove(unverified);
          if (resolved.isEmpty) {
            return RegExp(r'[SNPW][0-9]').hasMatch(group) ? unverified : null;
          }
          return '[${resolved.map((label) => label.substring(1, label.length - 1)).join(', ')}]';
        });
        return clean.trim().isEmpty ? unverified : clean;
      },
      (quote) => tools.shownQuote(quote.source)?.contains(quote.value) == true
          ? cite(quote.source)
          : unverified,
    );
    return AssistantReport(content, date, List.unmodifiable(evidence));
  }

  /// Builds the optional presentation only when every row cites a handle the
  /// answer also cites (so it passed the release check) and quotes that
  /// evidence verbatim.
  AnswerPresentation? _presentation(
    Object? raw,
    _Tools tools,
    Set<String> cited,
  ) {
    if (raw is! Map) return null;
    final kind = AnswerPresentationKind.values
        .where((k) => k.name == raw['kind'])
        .firstOrNull;
    final rows = raw['rows'];
    if (kind == null || rows is! List || rows.length < 2 || rows.length > 6) {
      return null;
    }
    final metric = raw['metric'];
    if ((kind == AnswerPresentationKind.chart) !=
        (metric is String && metric.trim().isNotEmpty)) {
      return null;
    }
    final built = <AnswerPresentationRow>[];
    for (final row in rows) {
      if (row is! Map) return null;
      final handle = row['cite'];
      final quote = row['quote'];
      final value = row['value'];
      final ref = handle is String ? tools.sources[handle] : null;
      final shown = handle is String ? tools.shownQuote(handle) : null;
      if (ref == null ||
          shown == null ||
          !cited.contains(handle) ||
          quote is! String ||
          quote.trim().length < 3 ||
          !shown.contains(quote.trim()) ||
          (kind != AnswerPresentationKind.table &&
              (value is! String || value.trim().isEmpty)) ||
          (kind == AnswerPresentationKind.chart &&
              (!chartQuoteHasNumber(
                    quote.trim(),
                    value as String,
                    passage: shown,
                  ) ||
                  !_quoteHasWords(quote, metric as String))) ||
          (kind == AnswerPresentationKind.timeline &&
              !_quoteHasWords(quote, value as String))) {
        // The visual value must come from its quoted evidence.
        return null;
      }
      built.add(
        AnswerPresentationRow(
          ref,
          quote.trim(),
          tools.sourceMeetings[handle],
          value is String ? value.trim() : null,
        ),
      );
    }
    return AnswerPresentation(
      kind,
      kind == AnswerPresentationKind.chart ? (metric as String).trim() : null,
      built,
    );
  }
}

const _compactedExtractCharacters = 300;
const _compactedDisplayCharacters = 120;
const _elidedToolResult = {
  'elided':
      'Earlier result removed to save space. Previously shown citation handles still work. Re-run the tool to see the text.',
};

/// Shortens tool results while preserving their structure and identifiers,
/// or replaces them with a placeholder if the extracts still take too much room.
void _compact(
  List<Message> messages, {
  bool keepLatest = true,
  bool shorten = false,
}) {
  final indexes = [
    for (final (i, m) in messages.indexed)
      if (m.role == Role.tool) i,
  ];
  // No tool results yet (a long prompt or history): nothing to compact.
  final count = keepLatest ? indexes.length - 1 : indexes.length;
  for (final i in indexes.take(count < 0 ? 0 : count)) {
    messages[i] = Message(
      role: Role.tool,
      content: [
        for (final p in messages[i].content)
          if (p.toolResponse case final response?)
            _withToolOutput(response, _compactOutput(response.output, shorten))
          else
            p,
      ],
    );
  }
}

final _camelCaseBoundary = RegExp(r'([a-z0-9])([A-Z])');
// Match built-in and host fields such as meeting_id and nextPageToken.
final _opaqueToolField = RegExp(
  r'^next[_-]page$|(?:^|[_-])(?:ids?|identifiers?|uuids?|guids?|cites?|'
  r'citations?|handles?|tokens?|cursors?|dates?|urls?|links?|at|when|time|start|end)$',
);
final _displayToolField = RegExp(
  r'(?:^|[_-])(?:meetings?|titles?|names?|speakers?)$',
);

String _clipAtScalar(String text, int cap) {
  if (text.length <= cap) return text;
  final end = isScalarBoundary(text, cap) ? cap : cap - 1;
  return '${text.substring(0, end)}…';
}

Object? _compactOutput(Object? output, bool shorten) {
  if (!shorten && output is Map && output['declined'] == true) return output;
  final candidate = shorten ? _shortened(output) : _elidedToolResult;
  return !identical(candidate, output) &&
          jsonEncode(candidate).length < jsonEncode(output).length
      ? candidate
      : output;
}

int _elidedResultCount(Message batch) => batch.content
    .where((part) => identical(part.toolResponse?.output, _elidedToolResult))
    .length;

// Reserve the response envelopes and action decisions first, then fill the
// remaining space from the newest result to the oldest in the batch.
Message _fitToolBatch(Message batch, int room) {
  final content = List<Part>.of(batch.content);
  for (final (i, part) in batch.content.indexed) {
    final response = part.toolResponse;
    if (response == null) continue;
    final elided = _compactOutput(response.output, false);
    if (identical(elided, response.output)) continue;
    room += jsonEncode(response.output).length - jsonEncode(elided).length;
    content[i] = _withToolOutput(response, elided);
  }
  for (var i = content.length - 1; i >= 0; i--) {
    final response = batch.content[i].toolResponse;
    if (response == null || identical(content[i], batch.content[i])) continue;
    final placeholderSize = jsonEncode(content[i].toolResponse!.output).length;
    final output = _fitToolListPrefix(response.output, room + placeholderSize);
    if (output == null) continue;
    content[i] = _withToolOutput(response, output);
    room -= jsonEncode(output).length - placeholderSize;
  }
  return Message(role: Role.tool, content: content);
}

ToolResponsePart _withToolOutput(ToolResponse response, Object? output) =>
    ToolResponsePart(
      toolResponse: ToolResponse(
        name: response.name,
        ref: response.ref,
        output: output,
      ),
    );

// Keep complete list items in order and leave their enclosing metadata intact.
// This also reaches structured MCP results inside the host's result wrapper.
Object? _fitToolListPrefix(Object? output, int limit) {
  if (jsonEncode(output).length <= limit) return output;
  if (output is! Map && output is! List) return null;

  (Object, int) prefix(int items) {
    var left = items, omitted = 0;
    Object? visit(Object? value) {
      if (value is Map) {
        return _withTranscriptResume(value, {
          for (final entry in value.entries) entry.key: visit(entry.value),
        });
      }
      if (value is List) {
        final count = left.clamp(0, value.length);
        left -= count;
        omitted += value.length - count;
        return value.take(count).toList();
      }
      return value;
    }

    final kept = visit(output);
    final result = kept is Map ? kept : {'items': kept};
    return (
      {
        ...result,
        'truncated': true,
        'omitted_count':
            omitted +
            (result['omitted_count'] is int
                ? result['omitted_count'] as int
                : 0),
      },
      omitted,
    );
  }

  var low = 1, high = prefix(0).$2 - 1;
  Object? best;
  while (low <= high) {
    final mid = (low + high) ~/ 2;
    final (candidate, _) = prefix(mid);
    if (jsonEncode(candidate).length <= limit) {
      best = candidate;
      low = mid + 1;
    } else {
      high = mid - 1;
    }
  }
  return best;
}

String _normalizedToolField(String field) => field
    .replaceAllMapped(_camelCaseBoundary, (m) => '${m[1]}_${m[2]}')
    .toLowerCase();

final _transcriptCursor = RegExp(r'^(\d+):(\d+)$');

// Duo transcript pages carry their starting position, even on the last page.
// If compaction drops text or rows, resume from the first undelivered unit.
Map<Object?, Object?> _withTranscriptResume(
  Map<Object?, Object?> original,
  Map<Object?, Object?> kept,
) {
  if ((original, kept) case (
    {
      'transcript_start_cursor': final String start,
      'turns': final List<Object?> turns,
    },
    {'turns': final List<Object?> visible},
  )) {
    final position = _transcriptCursor.firstMatch(start);
    if (position == null) return kept;
    final index = int.tryParse(position[1]!);
    final offset = int.tryParse(position[2]!);
    if (index == null || offset == null) return kept;
    for (final (i, turn) in visible.indexed) {
      if ((turn, turns[i]) case (
        {'text': final String excerpt},
        {'text': final String full},
      ) when excerpt != full && excerpt.endsWith('…')) {
        final end = (i == 0 ? offset : 0) + excerpt.length - 1;
        kept['turns'] = visible.take(i + 1).toList();
        kept['next_cursor'] = '${index + i}:$end';
        return kept;
      }
    }
    if (visible.length < turns.length) {
      kept['next_cursor'] =
          '${index + visible.length}:${visible.isEmpty ? offset : 0}';
    }
  }
  return kept;
}

Object? _shortened(Object? output) {
  const notice =
      'Long text was shortened to save space. Read the source again for the full text.';
  if (output is Map && output['shortened'] == notice) return output;

  var changed = false;
  List<String> displayList(List<Object?> values) {
    final result = <String>[];
    var room = _compactedDisplayCharacters;
    for (final value in values.cast<String>()) {
      if (room <= 0) {
        changed = true;
        break;
      }
      final text = _clipAtScalar(value, room - 1);
      result.add(text);
      room -= text.length + 1;
      changed |= text != value;
    }
    return result;
  }

  Object? shorten(Object? value, [String field = '']) {
    final key = _normalizedToolField(field);
    final display = _displayToolField.hasMatch(key);
    switch (value) {
      case final String text:
        if (_opaqueToolField.hasMatch(key)) return text;
        final prefix = _clipAtScalar(
          text,
          display ? _compactedDisplayCharacters : _compactedExtractCharacters,
        );
        changed |= prefix != text;
        return prefix;
      case final Map<Object?, Object?> map:
        return _withTranscriptResume(map, {
          for (final entry in map.entries)
            entry.key: shorten(entry.value, entry.key.toString()),
        });
      case final List<Object?> list:
        if (display && list.every((item) => item is String)) {
          return displayList(list);
        }
        return [for (final item in list) shorten(item, field)];
      default:
        return value;
    }
  }

  final extract = shorten(output);
  if (!changed) return output;
  return extract is Map<Object?, Object?> && !extract.containsKey('shortened')
      ? {...extract, 'shortened': notice}
      : extract;
}

class ParsedAnswer {
  ParsedAnswer(this.answer, this.status, this.citations, [this.presentation]);
  final String answer;
  final AnswerStatus status;
  final List<String> citations;

  /// The model's optional presentation request, unvalidated.
  final Object? presentation;
}

/// Tolerant final-answer parser: accepts code fences and surrounding prose,
/// "text" for "answer", and citations as handles or {"cite": handle}.
ParsedAnswer? parseFinalAnswer(String raw) {
  final start = raw.indexOf('{'), end = raw.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(raw.substring(start, end + 1));
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final answer = decoded['answer'] ?? decoded['text'];
  if (answer is! String) return null;
  final status = switch (decoded['status']) {
    'partial' => AnswerStatus.partial,
    'not_found' || 'notFound' || 'not found' => AnswerStatus.notFound,
    _ => AnswerStatus.answered,
  };
  final citations = <String>[];
  final list = decoded['citations'] ?? decoded['evidence'];
  for (final c in list is List ? list : const <Object?>[]) {
    final handle = c is String ? c : (c is Map ? c['cite'] : null);
    if (handle is String &&
        handle.trim().isNotEmpty &&
        !citations.contains(handle.trim())) {
      citations.add(handle.trim());
    }
  }
  return ParsedAnswer(answer, status, citations, decoded['presentation']);
}

/// The readable text of a reply that could not be parsed, or null if it has
/// none. Plain text is kept as it is. A JSON object, even one cut off
/// mid-string, gives the decoded prefix of its top-level `answer` string, or
/// of its `text` alias.
String? readablePartialAnswer(String raw) {
  var body = raw.trim();
  final fence = RegExp(r'^```[A-Za-z]*\s*').firstMatch(body);
  if (fence != null) body = body.substring(fence.end);
  if (!body.startsWith('{')) {
    return raw.trim().isEmpty ? null : raw.trim();
  }
  final fields = _topLevelStrings(body);
  final answer = (fields['answer'] ?? fields['text'])?.trim();
  return answer == null || answer.isEmpty ? null : answer;
}

/// Top-level string fields of a JSON object that may be cut off. A string
/// cut off mid-way gives its decoded prefix. Scanning stops at the cut.
Map<String, String> _topLevelStrings(String json) {
  final fields = <String, String>{};
  var i = 1; // After the opening brace.
  var depth = 1;
  String? key;
  var expectKey = true;

  // Decodes the string starting after the quote at [i]. Returns the text and
  // the index after the closing quote, or the input length if it was cut.
  (String, int) readString(int start) {
    final out = StringBuffer();
    var j = start;
    while (j < json.length) {
      final ch = json[j];
      if (ch == '"') return (out.toString(), j + 1);
      if (ch != r'\') {
        out.write(ch);
        j++;
        continue;
      }
      if (j + 1 >= json.length) break;
      final esc = json[j + 1];
      switch (esc) {
        case 'n':
          out.write('\n');
        case 't':
          out.write('\t');
        case 'r':
          out.write('\r');
        case 'b':
          out.write('\b');
        case 'f':
          out.write('\f');
        case 'u':
          if (j + 6 > json.length) return (out.toString(), json.length);
          final code = int.tryParse(json.substring(j + 2, j + 6), radix: 16);
          if (code == null) return (out.toString(), json.length);
          out.writeCharCode(code);
          j += 6;
          continue;
        default:
          out.write(esc); // `"`, `\` and `/`.
      }
      j += 2;
    }
    return (out.toString(), json.length);
  }

  while (i < json.length && depth > 0) {
    final ch = json[i];
    if (ch == '"') {
      final (text, next) = readString(i + 1);
      if (depth == 1) {
        if (expectKey) {
          key = text;
        } else if (key != null) {
          fields.putIfAbsent(key, () => text);
          key = null;
        }
      }
      i = next;
      continue;
    }
    if (ch == '{' || ch == '[') {
      depth++;
    } else if (ch == '}' || ch == ']') {
      depth--;
    } else if (depth == 1 && ch == ':') {
      expectKey = false;
    } else if (depth == 1 && ch == ',') {
      expectKey = true;
      key = null;
    }
    i++;
  }
  // A cut-off surrogate pair leaves a lone high surrogate; drop it.
  return {
    for (final MapEntry(:key, :value) in fields.entries)
      key:
          value.isNotEmpty &&
              _isHighSurrogate(value.codeUnitAt(value.length - 1))
          ? value.substring(0, value.length - 1)
          : value,
  };
}

bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

// Model generation and query encoding stop waiting on cancellation.
Future<T> _withCancellation<T>(
  Future<T> pending,
  CancellationToken token, {
  Duration? timeout,
}) async {
  final stopped = Completer<T>();
  final timer = timeout == null
      ? null
      : Timer(timeout, () {
          if (!stopped.isCompleted) {
            stopped.completeError(const AgentFailure('encoding_deadline'));
          }
        });
  final dispose = token.onCancel(() {
    if (!stopped.isCompleted) {
      stopped.completeError(const AgentFailure('cancelled'));
    }
  });
  try {
    return await Future.any([pending, stopped.future]);
  } finally {
    timer?.cancel();
    dispose();
  }
}

/// Every word of [phrase] occurs in [quote] (case-insensitive), e.g. the
/// timeline date "14 May 2031" in "on May 14, 2031".
bool _quoteHasWords(String quote, String phrase) {
  final have = words(quote).toSet();
  final need = words(phrase);
  return need.isNotEmpty && need.every(have.contains);
}

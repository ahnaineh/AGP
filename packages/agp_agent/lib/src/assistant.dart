import 'dart:async';
import 'dart:convert';

import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:schemantic/schemantic.dart';

import 'core.dart';
import 'presentation.dart';
import 'prompts.dart';

part 'tools.dart';

/// Something the user told the assistant about themselves.
class PersonalMemoryItem {
  const PersonalMemoryItem({
    required this.id,
    required this.statement,
    required this.recordedAt,
    this.topic,
    this.current = true,
  });
  final int id;
  final String statement;
  final String? topic;
  final DateTime recordedAt;

  /// False when a later entry replaced this one.
  final bool current;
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

class AssistantAnswer {
  AssistantAnswer(
    this.text, {
    this.status = AnswerStatus.answered,
    List<SourceRef> sources = const [],
    List<NoteCitation> notes = const [],
    List<PersonalMemoryItem> personal = const [],
    List<String> limitations = const [],
    this.presentation,
  }) : sources = List.unmodifiable(sources),
       notes = List.unmodifiable(notes),
       personal = List.unmodifiable(personal),
       limitations = List.unmodifiable(limitations);
  final String text;
  final AnswerStatus status;

  /// Exact transcript spans the answer relies on.
  final List<SourceRef> sources;
  final List<NoteCitation> notes;
  final List<PersonalMemoryItem> personal;

  /// Host-observed caveats: cut-off investigations, corrected sources.
  final List<String> limitations;

  /// Apply the classification from the latest archive fence.
  AssistantAnswer withCheckedSources(ReleaseReport report) => AssistantAnswer(
    text,
    status: status,
    sources: [
      ...report.current,
      for (final r in report.superseded)
        SourceRef(
          sourceId: r.sourceId,
          revision: r.revision,
          historical: true,
          startUtf16: r.startUtf16,
          endUtf16: r.endUtf16,
        ),
    ],
    notes: notes,
    personal: personal,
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

  /// Optional table, timeline or chart of cited evidence.
  final AnswerPresentation? presentation;
}

class AssistantOutcome {
  AssistantOutcome({
    this.answer,
    this.failure,
    required List<TurnUsage> usage,
    required this.modelCalls,
    required this.toolCalls,
    required this.encodingCalls,
    required this.recoveredErrors,
    required this.peakContextCharacters,
    this.usedPrivateEvidence = false,
    List<PersonalMemoryItem> saved = const [],
    List<int> forgotten = const [],
    List<UserNote> notesWritten = const [],
  }) : notesWritten = List.unmodifiable(notesWritten),
       usage = List.unmodifiable(usage),
       saved = List.unmodifiable(saved),
       forgotten = List.unmodifiable(forgotten);
  final AssistantAnswer? answer;
  final bool usedPrivateEvidence;
  final String? failure;
  final List<TurnUsage> usage;
  final int modelCalls, toolCalls, encodingCalls, recoveredErrors;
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
    'encoding_calls': encodingCalls,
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
    this.userNotes,
    this.onUserNotesShown,
    this.notesWriter,
    this.personalMemory,
    this.readOnly = false,
    DateTime Function()? clock,
    this.maxToolResultCharacters = 7000,
    this.maxRecoverableErrors = 6,
    this.singleRetrieval = false,
  }) : _clock = clock ?? DateTime.now;
  final Genkit ai;
  final ModelRef<C> model;
  final ModelCapabilities capabilities;
  final SemanticScores? semanticScores;
  final ModelLocality semanticLocality;
  final UserNotesReader? userNotes;
  final void Function(List<UserNote> notes)? onUserNotesShown;
  final MeetingNotesWriter? notesWriter;
  final PersonalMemoryStore? personalMemory;
  final bool readOnly;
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
      encodingAllowed: permitted.contains(semanticLocality),
    )..maxResultCharacters = maxToolResultCharacters;
    final names = toolbox.names;
    if (!singleRetrieval) _register(ai, names);
    final toolSize = singleRetrieval
        ? 0
        : jsonEncode([
            for (final n in names)
              {'n': n, 'd': _descriptions[n], 's': _schema(n)},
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
        jsonEncode(messages.map((m) => m.toJson()).toList()).length +
        (withTools ? toolSize : 0);

    // Null means there is no batch pending dispatch. Shortened batches still
    // expose their evidence, so only full elision makes the batch invisible.
    bool? pendingBatchShown;
    void compactForTurn({required bool withTools, required num ceiling}) {
      // Keep the extracts and their citation handles when they fit.
      if (size(withTools: withTools) > ceiling) {
        _compact(messages, shorten: true);
      }
      if (size(withTools: withTools) > ceiling) {
        _compact(messages, shorten: true, keepLatest: false);
      }
      if (size(withTools: withTools) > ceiling) _compact(messages);
      if (size(withTools: withTools) > ceiling) {
        _compact(messages, keepLatest: false);
        if (!singleRetrieval && pendingBatchShown != null) {
          pendingBatchShown = false;
        }
      }
    }

    AssistantOutcome outcome({AssistantAnswer? answer, String? failure}) =>
        AssistantOutcome(
          answer: answer,
          usedPrivateEvidence: toolbox.usedPrivateEvidence,
          failure: failure,
          usage: usage,
          modelCalls: models,
          toolCalls: tools,
          encodingCalls: toolbox.encodings,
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
      final meetings = await run.meetings(limit: 30);
      messages.add(
        Message(
          role: Role.system,
          content: [
            TextPart(
              text: assistantInstructions(
                now: _clock(),
                meetings: meetings,
                personalMemory: personalMemory != null,
                canSavePersonalMemory: names.contains('agp_personal_save'),
                canForgetPersonalMemory: names.contains('agp_personal_forget'),
                userNotes: userNotes != null,
                writeNotes: names.contains('agp_note_add'),
                coverageCheck: !singleRetrieval,
                activeRecording: activeRecording,
                selectedMeeting: selectedMeeting,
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

      final initialLength = messages.length;
      var forced = false, wantFinal = false;
      var coverageRequired = false, coverageRequested = false;
      var coverageSearchInBatch = false, coverageSearchShown = false;
      void forceFinal() {
        forced = true;
        messages.add(
          Message(
            role: Role.user,
            content: [TextPart(text: finalTurnNotice)],
          ),
        );
      }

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
        messages.add(batch(jsonEncode(output)));
        pendingBatchShown = true;
      }
      while (true) {
        check();
        final budgetFinal =
            wantFinal ||
            budget.remainingModelCalls <= 1 ||
            budget.remainingToolCalls <= 2;
        // Keep the draft's evidence through the coverage search and answer
        // whenever the outgoing request fits, including a tool-free final turn.
        final ceiling = coverageRequested ? limit : limit * 0.85;
        if (coverageRequested && budgetFinal && !forced) forceFinal();
        compactForTurn(withTools: !forced, ceiling: ceiling);
        if (!forced && (budgetFinal || size() > ceiling)) {
          forceFinal();
        }
        final current = size(withTools: !forced);
        if (current > peak) peak = current;
        if (current > limit) throw const AgentFailure('context_budget');

        if (pendingBatchShown case final shown?) {
          toolbox.finishBatch(shown: shown);
          coverageSearchShown |= shown && coverageSearchInBatch;
          coverageSearchInBatch = false;
          pendingBatchShown = null;
        }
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
            if (text.trim().isEmpty) {
              throw const AgentFailure('model_protocol');
            }
            return outcome(
              answer: await _release(
                run,
                text.trim(),
                AnswerStatus.partial,
                const [],
                toolbox,
                ['The reply had no verified structure or citations.'],
              ),
            );
          }
          coverageRequired |= !singleRetrieval && parsed._requiresCoverage;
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
                        'You cited ${unknown.join(', ')}, which you were not given. '
                        'Cite only handles shown next to evidence (S…, N…, P…), or remove them. '
                        'Reply again with only the JSON object.',
                  ),
                ],
              ),
            );
            continue;
          }
          final needsCoverage =
              coverageRequired && parsed.status != AnswerStatus.notFound;
          // Leave one model call for the answer after the targeted search.
          if (needsCoverage &&
              !coverageRequested &&
              !forced &&
              budget.remainingModelCalls >= 2 &&
              budget.remainingToolCalls > 2) {
            messages.add(
              Message(
                role: Role.user,
                content: [TextPart(text: coverageCheckNotice)],
              ),
            );
            if (size() > limit) {
              compactForTurn(withTools: true, ceiling: limit);
            }
            if (size() <= limit) {
              coverageRequested = true;
              continue;
            }
            messages.removeLast();
          }
          final incompleteCoverage = needsCoverage && !coverageSearchShown;
          return outcome(
            answer: await _release(
              run,
              parsed.answer,
              incompleteCoverage ? AnswerStatus.partial : parsed.status,
              parsed.citations.where((h) => !unknown.contains(h)).toList(),
              toolbox,
              presentation: parsed.presentation,
              [
                if (incompleteCoverage)
                  'The answer may be incomplete because the coverage check did not receive a new search result.',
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
        final searchesBefore = toolbox.searchedScopes.length;
        final results = <Part>[];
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
          toolbox.finishBatch(shown: false);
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
          messages.add(Message(role: Role.tool, content: results));
          pendingBatchShown = true;
          coverageSearchInBatch =
              coverageRequested &&
              toolbox.searchedScopes.length > searchesBefore;
        }
        if (errors > maxRecoverableErrors) wantFinal = true;
      }
    } catch (error) {
      if (usage.length < models) usage.add(TurnUsage(models, null));
      run.cancel();
      return outcome(
        failure: deadline != null && !DateTime.now().isBefore(deadline)
            ? 'deadline'
            : controller.token.isCancelled
            ? 'cancelled'
            : error is AgentFailure
            ? error.code
            : error is MemoryException
            ? error.code
            : error is CancelledException
            ? 'cancelled'
            : 'execution_failed',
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
    final refs = [for (final h in handles) ?tools.sources[h]];
    final report = await run.release(refs);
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
      text,
      status: status,
      notes: [for (final h in handles) ?tools.notes[h]],
      personal: [for (final h in handles) ?tools.personal[h]],
      limitations: limitations,
      presentation: _presentation(presentation, tools, handles.toSet()),
    ).withCheckedSources(report);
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
      final shown = handle is String ? tools.sourceTexts[handle] : null;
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

/// Replace earlier tool results with a short placeholder. Their citation
/// handles stay valid.
/// Characters of each text kept when an old tool result is shortened.
const compactedExtractCharacters = 300;

/// Frees context by rewriting earlier tool results. With [shorten], each
/// result keeps its structure (citation handles, ids, meetings, dates,
/// speakers) and every long text becomes a short extract; otherwise the
/// result is replaced by a placeholder. Handles stay valid either way.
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
          if (p.isToolResponse)
            ToolResponsePart(
              toolResponse: ToolResponse(
                name: p.toolResponse!.name,
                ref: p.toolResponse!.ref,
                output: shorten
                    ? _shortened(p.toolResponse!.output)
                    : const {
                        'elided':
                            'Earlier result removed to save space. Its citation handles still work; re-run the tool to see the text.',
                      },
              ),
            )
          else
            p,
      ],
    );
  }
}

Object? _shortened(Object? output) {
  if (output is Map && output.containsKey('shortened')) return output;
  Object? shorten(Object? v) => switch (v) {
    final String s when s.length > compactedExtractCharacters =>
      '${s.substring(0, compactedExtractCharacters)}…',
    final Map<Object?, Object?> m => {
      for (final e in m.entries) e.key: shorten(e.value),
    },
    final List<Object?> l => [for (final x in l) shorten(x)],
    _ => v,
  };
  return switch (output) {
    final Map<Object?, Object?> m => {
      ...(shorten(m)! as Map),
      'shortened':
          'Earlier result shortened to save space: texts are cut to their first $compactedExtractCharacters characters. Handles still work; read the source again for the full text.',
    },
    _ => shorten(output),
  };
}

class ParsedAnswer {
  ParsedAnswer(
    this.answer,
    this.status,
    this.citations, [
    this.presentation,
    this._requiresCoverage = false,
  ]);
  final String answer;
  final AnswerStatus status;
  final List<String> citations;

  /// The model's optional presentation request, unvalidated.
  final Object? presentation;
  final bool _requiresCoverage;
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
  return ParsedAnswer(
    answer,
    status,
    citations,
    decoded['presentation'],
    decoded['coverage_required'] == true,
  );
}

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

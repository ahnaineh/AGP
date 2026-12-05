import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';

/// A one-utterance source used by offline fixtures.
SourceInput syntheticSource() => SourceInput(
  eventId: 'event-1',
  sourceId: 'source-1',
  revision: 1,
  kind: SourceKind.transcript,
  content: 'The launch is Friday.',
  recordedAt: DateTime.utc(2026, 11, 10),
  ingestedAt: DateTime.utc(2026, 11, 10),
  finalized: true,
);

ModelResponse toolCall(String name, Object? input, [String ref = 'call']) =>
    ModelResponse(
      finishReason: FinishReason.stop,
      usage: GenerationUsage(inputTokens: 10, outputTokens: 5),
      message: Message(
        role: Role.model,
        content: [
          ToolRequestPart(
            toolRequest: ToolRequest(name: name, ref: ref, input: input),
          ),
        ],
      ),
    );

ModelResponse text(String value) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(
    role: Role.model,
    content: [TextPart(text: value)],
  ),
);

ModelResponse answer(
  String body, {
  List<String> citations = const [],
  String status = 'answered',
}) => text(
  jsonEncode({'answer': body, 'status': status, 'citations': citations}),
);

/// Tool outputs the model has seen so far, oldest first.
List<Object?> toolOutputs(ModelRequest request) => [
  for (final m in request.messages)
    if (m.role == Role.tool)
      for (final p in m.content)
        if (p.isToolResponse) p.toolResponse!.output,
];

AssistantAgent<dynamic> scriptedAgent(
  Genkit ai,
  ModelResponse Function(ModelRequest request) fn, {
  String name = 'scripted',
  int maxContextCharacters = 60000,
  DateTime Function()? clock,
  PersonalMemoryStore? personalMemory,
  bool learnsPersonalMemory = false,
  UserNotesReader? userNotes,
  MeetingNotesWriter? notesWriter,
  SemanticScores? semanticScores,
  int maxToolResultCharacters = 7000,
  bool singleRetrieval = false,
  List<HostTool> hostTools = const [],
  AgentActionGate? approveAction,
  void Function(AgentAction action, Object? error)? onActionFinished,
  bool asksBeforeActions = true,
  WebSearchAccess? webSearch,
  bool enableReports = false,
}) {
  final model = ai.defineModel(
    name: name,
    fn: (request, _) async => fn(request),
  );
  return AssistantAgent(
    ai: ai,
    model: model,
    clock: clock,
    personalMemory: personalMemory,
    learnsPersonalMemory: learnsPersonalMemory,
    userNotes: userNotes,
    notesWriter: notesWriter,
    semanticScores: semanticScores,
    maxToolResultCharacters: maxToolResultCharacters,
    singleRetrieval: singleRetrieval,
    hostTools: hostTools,
    approveAction: approveAction,
    onActionFinished: onActionFinished,
    asksBeforeActions: asksBeforeActions,
    webSearch: webSearch,
    enableReports: enableReports,
    semanticLocality: ModelLocality.synthetic,
    capabilities: ModelCapabilities(
      modelName: model.name,
      locality: ModelLocality.synthetic,
      toolCalling: true,
      maxContextCharacters: maxContextCharacters,
    ),
  );
}

/// Demo: a scripted model searches and answers with a verified citation.
Future<void> main() async {
  final store = MemoryStore.inMemory();
  final ai = Genkit(isDevEnv: false, promptDir: null);
  await store.ingest(syntheticSource());
  final agent = scriptedAgent(ai, (request) {
    final outputs = toolOutputs(request);
    if (outputs.isEmpty) return toolCall('agp_search', {'query': 'launch'});
    final cite = ((outputs.last! as Map)['passages'] as List).first['cite'];
    return answer('The launch is Friday.', citations: [cite as String]);
  });
  final outcome = await agent.answer(
    run: await AnswerRun.start(store, runId: 'demo'),
    question: 'When is the launch?',
    budget: RequestBudget(maxModelCalls: 6),
    allowedLocalities: {ModelLocality.synthetic},
  );
  print(const JsonEncoder.withIndent('  ').convert(outcome.toMetadata()));
  await store.close();
}

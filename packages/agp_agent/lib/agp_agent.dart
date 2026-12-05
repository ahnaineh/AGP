/// The AGP meeting assistant: a tool-using agent over meeting memory, plus
/// provider adapters and meeting-notes synthesis.
library;

export 'src/assistant.dart'
    show
        AgentAction,
        AgentActionGate,
        AnswerCitationSpan,
        AnswerStatus,
        answerStatusName,
        AssistantAgent,
        AssistantAnswer,
        AssistantOutcome,
        AssistantTaskRunner,
        ChatTurn,
        HostTool,
        HostToolException,
        ParsedAnswer,
        parseFinalAnswer,
        readablePartialAnswer,
        PersonalMemoryItem,
        PersonalMemoryStore,
        SemanticScores,
        UncertainActionResult,
        UserNotesReader,
        WebSearchAccess;

export 'src/prompts.dart' show webContentNotice, webSearchGuidance;
export 'src/web_search.dart';

export 'src/core.dart';
export 'src/presentation.dart';
export 'src/query_translation.dart';
export 'src/live_provider.dart';
export 'src/meeting_synthesis.dart';
export 'src/report.dart';
export 'src/summary_template.dart';

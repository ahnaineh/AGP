import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:args/args.dart';
import 'package:genkit/genkit.dart';

import 'cassette.dart';
import 'chatgpt_login.dart';
import 'chatgpt_model.dart';
import 'claude_code_model.dart';
import 'eval_credentials.dart';
import 'openrouter_model.dart';

const openRouterEvalModel = 'anthropic/claude-haiku-5.5';
const openRouterJudgeModel = 'anthropic/claude-sonnet-5.5';
const claudeCodeJudgeModel = 'claude-sonnet-5-5';

void addEvalProviderOptions(ArgParser parser, {bool judge = false}) {
  parser
    ..addOption(
      'provider',
      allowed: ['openrouter', 'chatgpt'],
      defaultsTo: 'openrouter',
    )
    ..addOption('chatgpt-session', help: 'Path to the saved ChatGPT session')
    ..addOption(
      'list-price-per-mtok',
      help: 'ChatGPT estimate in USD per million input,output tokens',
    );
  if (judge) {
    parser
      ..addOption(
        'judge-provider',
        allowed: EvalProvider.values.map((p) => p.flag),
      )
      ..addOption(
        'judge-concurrency',
        defaultsTo: '2',
        help: 'Maximum concurrent Claude Code judges',
      );
  }
}

class EvalProviders {
  EvalProviders(
    ArgResults options, {
    required Map<String, String> environment,
    required List<String> args,
    bool judging = false,
    ChatTransport? liveOverride,
    ChatTransport? judgeOverride,
  }) : this.configured(
         provider: EvalProvider.values.byName(options.option('provider')!),
         sessionPath: options.option('chatgpt-session'),
         listPrice: _listPrice(options.option('list-price-per-mtok')),
         requestedJudge: judging ? options.option('judge-provider') : null,
         concurrencyOption: judging
             ? options.option('judge-concurrency')
             : null,
         environment: environment,
         args: args,
         judging: judging,
         liveOverride: liveOverride,
         judgeOverride: judgeOverride,
       );

  EvalProviders.configured({
    required this.provider,
    required this.environment,
    required this.args,
    this.sessionPath,
    this.listPrice,
    this.judging = false,
    this.liveOverride,
    this.judgeOverride,
    String? requestedJudge,
    String? concurrencyOption,
  }) {
    judge = judging
        ? EvalProvider.values.firstWhere(
            (p) => p.flag == (requestedJudge ?? provider.flag),
          )
        : provider;
    final concurrency = concurrencyOption == null
        ? 1
        : int.tryParse(concurrencyOption);
    if (concurrency == null || concurrency < 1) {
      throw const FormatException(
        '--judge-concurrency must be a positive integer.',
      );
    }
    judgeConcurrency = judge == EvalProvider.claudeCode ? concurrency : 1;
  }

  final Map<String, String> environment;
  final List<String> args;
  final bool judging;
  final ChatTransport? liveOverride, judgeOverride;
  final EvalProvider provider;
  late final EvalProvider judge;
  late final int judgeConcurrency;
  final String? sessionPath;
  final ListPrice? listPrice;
  final credentials = EvalCredentials();
  ChatGptSession? _session;

  bool get tokenReporting => !provider.metered || !judge.metered;

  List<String> replayProblems(CassetteHeader? header) =>
      (header ?? CassetteHeader()).providerProblems(
        provider,
        judging ? judge : null,
      );

  // Set up only the live routes that this entry point will actually call.
  Future<void> prepare({bool answers = true, bool offline = false}) async {
    final routes = {if (answers) provider, if (judging) judge};
    final key = environment['OPENROUTER_API_KEY'];
    var invalidKey = false;
    if (key != null && key.trim().isNotEmpty) {
      try {
        credentials.openRouter = ProviderCredential(
          LiveProvider.openrouter,
          key,
        );
      } on AgentFailure {
        invalidKey = true;
      }
    }
    if (credentials.contains(args)) {
      throw OpenRouterFailure(credentialInRequest);
    }
    final realRoutes = {
      if (answers && liveOverride == null) provider,
      if (judging &&
          judgeOverride == null &&
          !(liveOverride != null && (!answers || judge == provider)))
        judge,
    };
    final needsSession = !offline && realRoutes.contains(EvalProvider.chatgpt);
    // Check the saved credentials even when this run will never use ChatGPT.
    if (sessionPath != null ||
        needsSession ||
        (!Platform.isWindows &&
            (environment['HOME']?.startsWith('/') == true ||
                environment['XDG_CONFIG_HOME']?.startsWith('/') == true))) {
      final path = sessionPath ?? defaultChatGptSessionPath(environment);
      if (needsSession || await File(path).exists()) {
        _session = ChatGptSession(
          path,
          onTokens: credentials.rememberChatGptTokens,
        );
        await _session!.validate();
      }
    }
    if (credentials.contains(args)) {
      throw OpenRouterFailure(credentialInRequest);
    }
    if (invalidKey && !offline && routes.contains(EvalProvider.openrouter)) {
      throw const FormatException('Invalid OpenRouter API key configuration.');
    }
    if (!offline &&
        realRoutes.contains(EvalProvider.openrouter) &&
        credentials.openRouter == null) {
      throw const FormatException(
        'Set OPENROUTER_API_KEY, or pass --replay CASSETTE.',
      );
    }
  }

  ChatTransport transport(
    EvalProvider route, {
    bool grading = false,
    bool answers = true,
  }) {
    final override = grading
        ? judgeOverride ?? (route == provider || !answers ? liveOverride : null)
        : liveOverride;
    return override ??
        switch (route) {
          EvalProvider.openrouter => openRouterTransport(
            credentials.openRouter!,
          ),
          EvalProvider.chatgpt => chatGptTransport(
            _session!.access,
            containsCredential: credentials.contains,
          ),
          EvalProvider.claudeCode => claudeCodeTransport(),
        };
  }
}

ListPrice? _listPrice(String? raw) {
  if (raw == null) return null;
  final rates = raw.split(',').map(double.tryParse).toList();
  if (rates.length != 2 ||
      rates.any((n) => n == null || !n.isFinite || n < 0)) {
    throw const FormatException(
      '--list-price-per-mtok requires nonnegative input,output rates.',
    );
  }
  return (input: rates[0]!, output: rates[1]!);
}

String modelFor(EvalProvider provider, String? model) {
  if (provider == EvalProvider.chatgpt &&
      (model == null || !validProviderModel(LiveProvider.chatgpt, model))) {
    throw const FormatException(
      'Pass a ChatGPT model slug from chatgpt_login.dart --list-models.',
    );
  }
  if (provider == EvalProvider.claudeCode &&
      (model == null || !validProviderModel(LiveProvider.claudeCode, model))) {
    throw const FormatException(
      'Pass a Claude Code model name with --judge-model.',
    );
  }
  return model ?? openRouterEvalModel;
}

ModelRef<dynamic> defineEvalModel(
  Genkit ai,
  String id,
  String role,
  EvalProvider provider,
  QuestionTape tape,
  SpendLedger ledger, {
  required bool replay,
  bool legacyRequest = false,
}) => defineOpenRouterModel(
  ai,
  modelId: id,
  transport: tape.transportFor(role),
  ledger: ledger,
  provider: provider,
  questionLimits: tape.limits,
  legacyRequest: legacyRequest,
  exchangeLatencyMs: () => tape.lastLatencyMs,
  backoff: replay ? (_) => Duration.zero : null,
);

// ArgParser and option validation can fail before a route is selected. Inspect
// the explicit or default session without refreshing it before reporting an
// invalid invocation.
Future<bool> malformedEvalArgsContainCredential(
  List<String> args,
  Map<String, String> environment,
) async {
  String? sessionPath;
  for (final (i, arg) in args.indexed) {
    if (arg.startsWith('--chatgpt-session=')) {
      sessionPath = arg.substring('--chatgpt-session='.length);
    } else if (arg == '--chatgpt-session' && i + 1 < args.length) {
      sessionPath = args[i + 1];
    }
  }
  final providers = EvalProviders.configured(
    provider: EvalProvider.chatgpt,
    environment: environment,
    args: args,
    sessionPath: sessionPath,
  );
  try {
    await providers.prepare(offline: true);
  } on OpenRouterFailure {
    return true;
  } on FormatException {
    // A missing or invalid session cannot identify a credential.
  } on FileSystemException {
    // No session was readable for this malformed invocation.
  }
  return false;
}

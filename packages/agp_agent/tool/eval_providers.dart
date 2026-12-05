import 'package:agp_agent/agp_agent.dart';
import 'package:args/args.dart';
import 'package:genkit/genkit.dart';

import 'cassette.dart';
import 'chatgpt_login.dart';
import 'chatgpt_model.dart';
import 'claude_code_model.dart';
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
    required this.environment,
    required this.args,
    this.judging = false,
    this.liveOverride,
    this.judgeOverride,
  }) : provider = EvalProvider.values.byName(options.option('provider')!),
       sessionPath = options.option('chatgpt-session'),
       listPrice = _listPrice(options.option('list-price-per-mtok')) {
    judge = judging
        ? EvalProvider.values.firstWhere(
            (p) =>
                p.flag == (options.option('judge-provider') ?? provider.flag),
          )
        : provider;
    final concurrency = judging
        ? int.tryParse(options.option('judge-concurrency')!)
        : 1;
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
  ProviderCredential? credential;
  ChatGptSession? _session;

  bool get tokenReporting => !provider.metered || !judge.metered;

  List<String> replayProblems(CassetteHeader? header) =>
      (header ?? CassetteHeader()).providerProblems(
        provider,
        judging ? judge : null,
      );

  // Set up only the live routes that this entry point will actually call.
  Future<void> prepare({bool answers = true}) async {
    final routes = {if (answers) provider, if (judging) judge};
    final needsOpenRouter = routes.contains(EvalProvider.openrouter);
    final key = environment['OPENROUTER_API_KEY'];
    if (needsOpenRouter && key != null && key.trim().isNotEmpty) {
      try {
        credential = ProviderCredential(LiveProvider.openrouter, key);
      } on AgentFailure {
        throw const FormatException(
          'Invalid OpenRouter API key configuration.',
        );
      }
      if (credential!.containsOpenRouterCredential(args)) {
        throw OpenRouterFailure(credentialInRequest);
      }
    }
    final realRoutes = {
      if (answers && liveOverride == null) provider,
      if (judging &&
          judgeOverride == null &&
          !(liveOverride != null && (!answers || judge == provider)))
        judge,
    };
    if (realRoutes.contains(EvalProvider.openrouter) && credential == null) {
      throw const FormatException(
        'Set OPENROUTER_API_KEY, or pass --replay CASSETTE.',
      );
    }
    if (realRoutes.contains(EvalProvider.chatgpt)) {
      _session = ChatGptSession(
        sessionPath ?? defaultChatGptSessionPath(environment),
      );
      await _session!.validate();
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
          EvalProvider.openrouter => openRouterTransport(credential!),
          EvalProvider.chatgpt => chatGptTransport(_session!.access),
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
}) => defineOpenRouterModel(
  ai,
  modelId: id,
  transport: tape.transportFor(role),
  ledger: ledger,
  provider: provider,
  questionLimits: tape.limits,
  backoff: replay ? (_) => Duration.zero : null,
);

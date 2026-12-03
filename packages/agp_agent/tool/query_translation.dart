import 'package:agp_agent/agp_agent.dart';
import 'package:genkit/genkit.dart';

import 'openrouter_model.dart';

/// The app's translator, waiting longer than every OpenRouter attempt and
/// backoff together, so it never stops waiting while a request is in flight:
/// each request that goes out ends in the cassette, and a replay takes the
/// same path as its recording.
QueryTranslator evalQueryTranslator(Genkit ai, ModelRef<dynamic> model) =>
    QueryTranslator(
      ai: ai,
      model: model,
      locality: ModelLocality.remote,
      timeout: openRouterRetryBudget() + const Duration(minutes: 1),
    );

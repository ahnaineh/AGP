import 'package:agp_agent/agp_agent.dart';
import 'package:genkit/genkit.dart';

/// The app's translator with a long timeout: a replay answers at once, so
/// only transport timeouts, which the cassette records, may end a call, and a
/// replay takes the same path as its recording.
QueryTranslator evalQueryTranslator(Genkit ai, ModelRef<dynamic> model) =>
    QueryTranslator(ai: ai, model: model, timeout: const Duration(minutes: 5));

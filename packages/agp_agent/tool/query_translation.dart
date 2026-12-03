import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:genkit/genkit.dart';

/// Meeting id to the single language its recording was configured for, from
/// a JSON object file. Meetings left out are tagged by script, as in the app.
Map<String, String> meetingLanguagesOption(String? path) => path == null
    ? const {}
    : (jsonDecode(File(path).readAsStringSync()) as Map).cast<String, String>();

/// The app's translator with a long timeout: a replay answers at once, so
/// only transport timeouts, which the cassette records, may end a call, and a
/// replay takes the same path as its recording.
QueryTranslator evalQueryTranslator(Genkit ai, ModelRef<dynamic> model) =>
    QueryTranslator(ai: ai, model: model, timeout: const Duration(minutes: 5));

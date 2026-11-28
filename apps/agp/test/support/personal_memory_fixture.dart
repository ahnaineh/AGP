import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const projectQuote = 'For Lumen, I prefer amber accents.';
const projectStatement = 'User prefers amber accents for Lumen.';
const model = 'synthetic-selected-model';
const secret = 'SYNTHETIC-TEST-ONLY';
const noAnswerEvidence = '{"text":"Acknowledged.","evidence":[]}';

Map<String, Object?> claim(
  String quote, {
  String statement = projectStatement,
  String title = 'Accent color',
  String key = 'accent-color',
  String label = 'Lumen',
  String scope = 'project',
  String? replaces,
  String? retracts,
}) => {
  'scope': scope,
  'label': label,
  'key': key,
  'title': title,
  'statement': statement,
  'quote': quote,
  'replaces': replaces,
  'retracts': ?retracts,
};

String proposals([List<Map<String, Object?>> items = const []]) =>
    jsonEncode({'proposals': items});

typedef Script = Object Function(String lastInput, String wire);
typedef Tool = ({String name, String id, Map<String, Object?> args});

MockClient scripted(LiveProvider provider, List<Script> steps) {
  var index = 0;
  return MockClient((request) async {
    if (index >= steps.length) throw StateError('Unexpected model dispatch');
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final openai = provider == LiveProvider.openai;
    if (openai
        ? request.url.host != 'api.openai.com' ||
              request.headers['authorization'] != 'Bearer $secret' ||
              body['model'] != model
        : request.url.host != 'generativelanguage.googleapis.com' ||
              !request.url.path.endsWith('/$model:generateContent') ||
              request.headers['x-goog-api-key'] != secret) {
      throw StateError('Wrong selected provider registration');
    }
    final messages = (body[openai ? 'input' : 'contents'] as List)
        .cast<Map<String, dynamic>>();
    final last = messages.last;
    final String? text = openai
        ? last['content'] as String?
        : last['parts'][0]['text'] as String?;
    final dynamic payload =
        text?.startsWith('Assess the material already available') == true
        ? messages.lastWhere(
            (message) => openai
                ? message['type'] == 'function_call_output'
                : message['parts'][0]['functionResponse'] != null,
          )
        : last;
    final Object input = openai
        ? (payload['content'] ?? payload['output']) as String
        : (payload['parts'][0]['text'] ??
                  payload['parts'][0]['functionResponse']['response']['output'])
              as Object;
    final result = steps[index++](
      input is String ? input : jsonEncode(input),
      request.body,
    );
    if (result is http.Response) return result;
    if (openai) {
      return http.Response(
        jsonEncode({
          'model': model,
          'status': 'completed',
          'output': [
            if (result is Tool)
              {
                'type': 'function_call',
                'status': 'completed',
                'name': result.name,
                'call_id': result.id,
                'arguments': jsonEncode(result.args),
              }
            else
              {
                'type': 'message',
                'role': 'assistant',
                'status': 'completed',
                'content': [
                  {'type': 'output_text', 'text': result as String},
                ],
              },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    return http.Response(
      jsonEncode({
        'candidates': [
          {
            'content': {
              'role': 'model',
              'parts': [
                if (result is Tool)
                  {
                    'functionCall': {'name': result.name, 'args': result.args},
                  }
                else
                  {'text': result as String},
              ],
            },
            'finishReason': 'STOP',
          },
        ],
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

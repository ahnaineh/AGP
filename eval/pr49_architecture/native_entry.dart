import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:agp/main.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart' show LiveProvider;
import 'package:agp_memory/agp_memory.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

typedef Json = Map<String, dynamic>;
final base = Platform.environment['REVIEW_DIR']!;
final variant = Platform.environment['REVIEW_CASE']!;
final receiptDir = Platform.environment['REVIEW_RECEIPTS']!;
void save(String path, Object value) {
  File('$path.tmp').writeAsStringSync(jsonEncode(value), flush: true);
  File('$path.tmp').renameSync(path);
}

class RealHttp extends HttpOverrides {}

class TraceClient extends http.BaseClient {
  TraceClient(this.directory, this.counter, this.question);
  final String directory, question;
  final List<int> counter;
  final http.Client delegate = IOClient(RealHttp().createHttpClient(null));
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request is! http.Request ||
        request.method != 'POST' ||
        request.url.toString() !=
            'https://openrouter.ai/api/v1/chat/completions' ||
        request.followRedirects ||
        stopped)
      throw StateError('guard: route or stopped');
    final b = jsonDecode(request.body) as Json;
    final p = b['provider'] as Json;
    if (b['model'] != 'openai/gpt-6.1-terra' ||
        jsonEncode(p['only']) != '["openai"]' ||
        p['allow_fallbacks'] != false ||
        p['require_parameters'] != true ||
        b.keys.any(
          (k) => ![
            'messages',
            'provider',
            'model',
            'max_tokens',
            'tools',
            'tool_choice',
            'response_format',
          ].contains(k),
        ) ||
        (b['tools'] as List? ?? []).any((t) => t['type'] != 'function'))
      throw StateError('guard: invalid route or paid extra');
    final expected = 0.37338085 + (booked - 0.43334835);
    late http.Response check;
    try {
      check = await delegate
          .get(
            Uri.parse('https://openrouter.ai/api/v1/key'),
            headers: {'Authorization': request.headers['authorization']!},
          )
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      save('$directory/preflight-error.json', {
        'type': e.runtimeType.toString(),
        'paid_post_dispatched': false,
      });
      rethrow;
    }
    final usageNow = jsonDecode(check.body)['data']['usage'] as num;
    if (usageNow > expected + 0.00000011) {
      save('$directory/preflight-error.json', {
        'expected': expected,
        'observed': usageNow,
        'paid_post_dispatched': false,
      });
      throw StateError('competing usage or unsettled ledger');
    }

    p['max_price'] = {'prompt': 1, 'completion': 5};
    request.body = jsonEncode(b);
    final bytes = request.bodyBytes.length;
    final out = b['max_tokens'] as int;
    final reserve = (bytes + 4096) * 0.00000125 + out * 0.000005 + 0.001;
    if (bytes + 4096 >= 272000 ||
        out <= 0 ||
        booked + reserve > 0.96 ||
        pending) {
      save('$directory/refused.json', {
        'calls': counter[0],
        'booked': booked,
        'reserve': reserve,
        'available': 0.96 - booked,
      });
      stopped = true;
      throw StateError('guard: reservation refused');
    }
    booked += reserve;
    pending = true;
    File('$base/booked').writeAsStringSync(booked.toString(), flush: true);
    final i = ++seq;
    final path = '$directory/call-$i';
    save('$path-reserve.json', {
      'booked': booked,
      'reserve': reserve,
      'bytes': bytes,
      'max_tokens': out,
      'route': p,
      'request': b,
    });
    final watch = Stopwatch()..start();
    late http.StreamedResponse res;
    late List<int> body;
    try {
      res = await delegate.send(request);
      body = await res.stream.toBytes();
    } catch (e) {
      stopped = true;
      pending = false;
      save('$path-unknown.json', {
        'error_type': e.runtimeType.toString(),
        'retained': reserve,
        'ms': watch.elapsedMilliseconds,
      });
      rethrow;
    }
    final data = jsonDecode(utf8.decode(body)) as Json;
    final usage = data['usage'] as Map?;
    final cost = usage?['cost'];
    final ok =
        res.statusCode == 200 &&
        data['error'] == null &&
        data['provider'] == 'OpenAI' &&
        data['model'] == 'openai/gpt-6.1-terra' &&
        cost is num &&
        cost.isFinite &&
        cost >= 0 &&
        cost <= reserve;
    if (ok) {
      booked += cost - reserve;
    } else {
      stopped = true;
    }
    pending = false;
    File('$base/booked').writeAsStringSync(booked.toString(), flush: true);
    save('$path-receipt.json', {
      'status': res.statusCode,
      'provider': data['provider'],
      'model': data['model'],
      'id': data['id'],
      'usage': usage,
      'ms': watch.elapsedMilliseconds,
      'error_code': data['error']?['code'],
      'choices': (data['choices'] as List?)?.map((x) {
        final m = (x as Map)['message'] as Map?;
        m?.remove('reasoning');
        m?.remove('reasoning_details');
        return x;
      }).toList(),
      'booked': booked,
    });
    return http.StreamedResponse(
      Stream.value(body),
      res.statusCode,
      headers: res.headers,
    );
  }

  static int seq = 0;
  static double booked = double.parse(File('$base/booked').readAsStringSync());
  static bool stopped = false, pending = false;
  @override
  void close() => delegate.close();
}

Future<void> main() async {
  await http.runWithClient(() async {
    WidgetsFlutterBinding.ensureInitialized();
    final c = await DesktopController.open(
      Directory('$base/ws-$variant')..createSync(recursive: true),
    );
    if (c.meetings.isEmpty) {
      final fixtures =
          jsonDecode(File('$base/corpus.json').readAsStringSync()) as Json;
      var i = 0;
      for (final row in fixtures['meetings']) {
        i++;
        final meeting = Meeting(
          id: 'pq-$i',
          title: row[0],
          startedAt: DateTime.utc(2026, 11, 10 + i),
          timezone: 'UTC',
        );
        await c.importTranscript(
          meeting: meeting,
          sourceId: 'minutes-$i',
          revision: 1,
          text: row[1],
        );
      }
    }
    c.configure(
      SessionProvider(
        LiveProvider.openrouter,
        'openai/gpt-6.1-terra',
        File(Platform.environment['REVIEW_KEY_FILE']!)
            .readAsStringSync()
            .trim(),
        upstream: 'openai',
      ),
    );
    if (Platform.environment['REVIEW_CONSENT'] == 'on')
      c.setPersonalMemoryEnabled(true);
    runApp(AgpApp(controller: c));
  }, () => TraceClient(receiptDir, [0], ''));
}

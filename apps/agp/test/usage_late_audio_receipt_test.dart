import 'dart:async';
import 'dart:io';

import 'package:agp/desktop_openrouter.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('a batch provider receipt arriving just after the five-minute deadline still settles billing', () async {
    final dir = Directory.systemTemp.createTempSync('r4-late-audio-');
    final ledger = DesktopUsage(dir);
    final audio = File('${dir.path}/fixture.wav')
      ..writeAsBytesSync(List.filled(44, 0));
    addTearDown(() {
      ledger.dispose();
      dir.deleteSync(recursive: true);
    });
    final receipt = Completer<http.Response>();
    int posts = 0;
    final session = SessionProvider(
      LiveProvider.openrouter,
      'openai/whisper-large-v3',
      'local-only-audio-accounting-fixture',
      upstream: 'openai',
    );
    await http.runWithClient(
      () async {
        await runZoned(
          () async {
            await expectLater(
              transcribeOpenRouter(
                session,
                audio,
                beginUsage: ledger.begin,
                audioSeconds: 5,
              ),
              throwsA(isA<SpeechFailure>()),
            );
            final pending = ledger
                .report(from: DateTime(2020), through: DateTime(2040))
                .total
                .pendingCosts;
            receipt.complete(
              http.Response(
                '{"id":"gen-late-audio","usage":{"cost":0.047},"text":"","words":[]}',
                200,
              ),
            );
            await Future<void>.delayed(const Duration(milliseconds: 60));
            final total = ledger
                .report(from: DateTime(2020), through: DateTime(2040))
                .total;
            expect(posts, 1);
            expect(pending, 1);
            expect(total.cost, .047);
          },
          zoneSpecification: ZoneSpecification(
            createTimer: (zone, parent, self, duration, callback) {
              // Shorten just the fixed 5-minute app deadline; preserve all retry/grace timers.
              return parent.createTimer(
                self,
                duration == const Duration(minutes: 5)
                    ? const Duration(milliseconds: 30)
                    : duration,
                callback,
              );
            },
          ),
        );
      },
      () => MockClient((r) async {
        if (r.method == 'POST') {
          posts++;
          return receipt.future;
        }
        return http.Response('{"data":{"total_cost":0.047}}', 200);
      }),
    );
  });
}

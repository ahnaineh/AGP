import 'dart:async';

import 'package:agp/desktop_call_detector.dart';
import 'package:flutter_test/flutter_test.dart';

MicrophoneUsage _usage(
  String key, {
  bool packaged = false,
  int start = 133800000000000000,
  int stop = 0,
}) => (key: key, packaged: packaged, lastStart: start, lastStop: stop);

class _Probe implements MicrophoneProbe {
  final reads = <Future<List<CallApp>> Function()>[];
  var calls = 0;

  @override
  Future<List<CallApp>> read() {
    calls++;
    return reads.isEmpty ? Future.value(const []) : reads.removeAt(0)();
  }
}

void main() {
  group('Windows consent store', () {
    // Shaped like HKCU\…\ConsentStore\microphone on a Windows 11 machine.
    final fixture = [
      _usage('MSTeams_8wekyb3d8bbwe', packaged: true),
      _usage('Microsoft.WindowsSoundRecorder_8wekyb3d8bbwe', packaged: true),
      _usage(r'C:#Users#ali#AppData#Roaming#Zoom#bin#Zoom.exe'),
      _usage(
        r'C:#Program Files#Google#Chrome#Application#chrome.exe',
        stop: 133800000000500000,
      ),
      _usage(r'C:#Program Files (x86)#Microsoft#Edge#Application#msedge.exe'),
      _usage(r'C:#Program Files#Duo#agp.exe'),
      _usage(r'C:#Tools#discord.exe', start: 0),
    ];

    test('lists call apps whose mic is open now, without Duo', () {
      final apps = activeCallApps(
        fixture,
        selfPath: r'C:\Program Files\Duo\agp.exe',
      );
      expect(apps.map((a) => a.id), ['teams', 'zoom', 'edge']);
      expect(apps.last.browser, isTrue);
    });

    test('a stopped or never-started mic is not a call', () {
      expect(
        activeCallApps([
          _usage(r'C:#x#chrome.exe', stop: 1),
          _usage(r'C:#x#Zoom.exe', start: 0),
        ]),
        isEmpty,
      );
    });

    test('matches programs and Store packages', () {
      expect(callAppForProgram(r'C:\Apps\Teams.exe')?.id, 'teams');
      expect(callAppForProgram('ms-teams.exe')?.id, 'teams');
      expect(callAppForProgram('CiscoCollabHost.exe')?.id, 'webex');
      expect(callAppForProgram('Slack.exe')?.id, 'slack');
      expect(callAppForProgram('brave.exe')?.browser, isTrue);
      expect(callAppForProgram('opera.exe')?.id, 'opera');
      expect(callAppForProgram('firefox')?.name, 'Firefox');
      expect(callAppForProgram('notepad.exe'), isNull);
      expect(
        callAppForPackage('Microsoft.SkypeApp_kzf8qxf38zg5c')?.id,
        'skype',
      );
      expect(
        callAppForPackage('Microsoft.WindowsCamera_8wekyb3d8bbwe'),
        isNull,
      );
    });
  });

  test('parses pactl source outputs and skips Duo', () {
    const output = '''
Source Output #42
	Driver: protocol-native.c
	Properties:
		application.name = "Firefox"
		application.process.id = "3100"
		application.process.binary = "firefox"
Source Output #43
	Properties:
		application.name = "agp"
		application.process.id = "777"
		application.process.binary = "zoom"
Source Output #44
	Properties:
		application.name = "ZOOM VoiceEngine"
		application.process.binary = "zoom"
''';
    final apps = parsePactlSourceOutputs(output, selfPid: 777);
    expect(apps.map((a) => a.id), ['firefox', 'zoom']);
    expect(parsePactlSourceOutputs(''), isEmpty);
  });

  testWidgets('polls every interval and skips failed reads', (tester) async {
    final probe = _Probe()
      ..reads.addAll([
        () async => const [CallApp('zoom', 'Zoom')],
        () async => throw StateError('registry unavailable'),
        () async => const [],
      ]);
    final seen = <List<String>>[];
    final sub = CallDetector(probe)
        .watch()
        .listen((apps) => seen.add([for (final a in apps) a.id]));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(probe.calls, 3);
    expect(seen, [
      ['zoom'],
      <String>[],
    ]);
    unawaited(sub.cancel());
    await tester.pump(const Duration(seconds: 9));
    expect(probe.calls, 3);
  });
}

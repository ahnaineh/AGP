import 'dart:convert';

enum CaptureTargetKind { microphone, playbackStream }

/// A selection is valid only for this PipeWire server and node lifetime.
final class CaptureTarget {
  const CaptureTarget({
    required this.serverCookie,
    required this.nodeSerial,
    required this.kind,
    required this.label,
    required this.channels,
    this.application,
  });

  final int serverCookie;
  final int nodeSerial;
  final CaptureTargetKind kind;
  final String label;
  final int channels;
  final String? application;
}

typedef Port = ({int id, int serial, String channel});
typedef Edge = ({int source, int destination});

final class PipeWireGraph {
  PipeWireGraph(String json)
    : _objects = (jsonDecode(json) as List<Object?>)
          .cast<Map<String, Object?>>();

  final List<Map<String, Object?>> _objects;

  Iterable<Map<String, Object?>> _ofType(String type) =>
      _objects.where((object) => object['type'] == 'PipeWire:Interface:$type');

  static Map<String, Object?> _info(Map<String, Object?> object) =>
      object['info'] as Map<String, Object?>;

  static Map<String, Object?> _props(Map<String, Object?> object) =>
      _info(object)['props'] as Map<String, Object?>;

  int get cookie => _info(_ofType('Core').single)['cookie'] as int;

  Iterable<CaptureTarget> get targets sync* {
    for (final node in _ofType('Node')) {
      final props = _props(node);
      final kind = switch (props['media.class']) {
        'Audio/Source' ||
        'Audio/Source/Virtual' => CaptureTargetKind.microphone,
        'Stream/Output/Audio' => CaptureTargetKind.playbackStream,
        _ => null,
      };
      if (kind == null) continue;
      final outputs = _ports(node['id'] as int, 'out');
      if (outputs == null || props['object.serial'] is! int) continue;
      yield CaptureTarget(
        serverCookie: cookie,
        nodeSerial: props['object.serial'] as int,
        kind: kind,
        label: (props['node.description'] ?? props['node.name'] ?? 'Audio')
            .toString(),
        channels: outputs.length,
        application: props['application.name']?.toString(),
      );
    }
  }

  Iterable<String> get audioApplications sync* {
    final clients = {
      for (final client in _ofType('Client')) client['id']: _props(client),
    };
    for (final node in _ofType('Node')) {
      final props = _props(node);
      if (props['media.class'] != 'Stream/Output/Audio') continue;
      final client = clients[props['client.id']];
      for (final key in [
        'application.id',
        'application.name',
        'application.process.binary',
      ]) {
        if ((props[key] ?? client?[key]) case final String application) {
          yield application;
        }
      }
    }
  }

  List<Port>? sources(CaptureTarget target) {
    if (target.serverCookie != cookie) return null;
    final mediaClasses = switch (target.kind) {
      CaptureTargetKind.microphone => {'Audio/Source', 'Audio/Source/Virtual'},
      CaptureTargetKind.playbackStream => {'Stream/Output/Audio'},
    };
    for (final node in _ofType('Node')) {
      final props = _props(node);
      if (props['object.serial'] == target.nodeSerial &&
          mediaClasses.contains(props['media.class'])) {
        final ports = _ports(node['id'] as int, 'out');
        return ports?.length == target.channels ? ports : null;
      }
    }
    return null;
  }

  List<Port>? recorderInputs(String name, int pid) {
    for (final node in _ofType('Node')) {
      final props = _props(node);
      if (props['node.name'] != name ||
          props['media.class'] != 'Stream/Input/Audio') {
        continue;
      }
      final owner = _ofType('Client').any(
        (client) =>
            client['id'] == props['client.id'] &&
            _props(client)['application.process.id']?.toString() == '$pid',
      );
      if (owner) return _ports(node['id'] as int, 'in');
    }
    return null;
  }

  List<Port>? _ports(int nodeId, String direction) {
    final ports = <Port>[];
    for (final port in _ofType('Port')) {
      final props = _props(port);
      if (props['node.id'] != nodeId || props['port.direction'] != direction) {
        continue;
      }
      if (props case {
        'object.serial': final int serial,
        'audio.channel': final String channel,
      }) {
        ports.add((id: port['id'] as int, serial: serial, channel: channel));
      } else {
        return null;
      }
    }
    ports.sort((a, b) => a.channel.compareTo(b.channel));
    return switch (ports) {
      [(channel: 'MONO', id: _, serial: _)] => ports,
      [(channel: 'FL', id: _, serial: _), (channel: 'FR', id: _, serial: _)] =>
        ports,
      _ => null,
    };
  }

  /// Return the identity of each expected link, or null for a changed route.
  Map<Edge, int>? verifyLinks(List<Port> sources, List<Port> inputs) {
    if (sources.length != inputs.length) return null;
    final expected = {
      for (var i = 0; i < sources.length; i++)
        (source: sources[i].id, destination: inputs[i].id),
    };
    final found = <Edge, int>{};
    for (final link in _ofType('Link')) {
      final info = _info(link);
      if (!inputs.any((port) => port.id == info['input-port-id'])) continue;
      final edge = (
        source: info['output-port-id'] as int,
        destination: info['input-port-id'] as int,
      );
      final serial = _props(link)['object.serial'];
      if (!expected.contains(edge) ||
          found.containsKey(edge) ||
          (info['state'] != 'active' && info['state'] != 'paused') ||
          serial is! int) {
        return null;
      }
      found[edge] = serial;
    }
    return found.length == expected.length ? found : null;
  }
}

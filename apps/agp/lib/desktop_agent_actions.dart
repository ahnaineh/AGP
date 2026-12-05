import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Whether the assistant asks before it writes or sends.
enum AgentActionMode {
  /// The chat shows each action and waits for Approve or Deny.
  ask('Ask me'),

  /// Actions run at once; the chat shows a receipt.
  auto('Auto-accept');

  const AgentActionMode(this.label);
  final String label;
}

enum AgentActionState {
  waiting,
  running,
  done,

  /// Sent, but the provider did not confirm it; the user should check.
  uncertain,
  denied,
  failed,
}

/// One write or send the assistant asked to make during a chat turn.
class AgentActionEntry {
  AgentActionEntry._(this.runId, this.action, this.state, {this.attempt});
  final String runId;

  /// The attempt of [runId] that asked for it, when the caller named one. A
  /// retry reuses the run ID, so this tells the attempts apart.
  final String? attempt;
  final AgentAction action;
  AgentActionState state;

  /// Why it failed, when it did.
  String? error;
  Completer<bool>? _decision;
}

/// A short name for [action] that says where it was going, without the
/// message or event body: "Post a Slack message to #general".
String agentActionLabel(AgentAction action) {
  String? detail(String label) {
    for (final (name, value) in action.details) {
      if (name == label && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  return switch ((detail('Channel'), detail('Event'))) {
    (final channel?, _) => '${action.title} to $channel',
    (_, final event?) => '${action.title} "$event"',
    _ => action.title,
  };
}

/// The "Agent actions" setting and the actions of current chat turns.
///
/// The setting is remembered in `agent-actions.json` in the workspace. The
/// actions themselves last until Duo closes; the chat shows them next to the
/// turn that made them.
class DesktopAgentActions extends ChangeNotifier {
  DesktopAgentActions(Directory workspace)
    : _file = File(p.join(workspace.path, fileName)) {
    _load();
  }

  static const fileName = 'agent-actions.json';
  final File _file;
  var _mode = AgentActionMode.ask;
  final _entries = <AgentActionEntry>[];
  bool _closed = false;

  AgentActionMode get mode => _mode;

  void _load() {
    try {
      if (!_file.existsSync()) return;
      final decoded = jsonDecode(_file.readAsStringSync());
      if (decoded case {'mode': final String name}) {
        _mode = AgentActionMode.values.firstWhere(
          (m) => m.name == name,
          orElse: () => AgentActionMode.ask,
        );
      }
    } on Object {
      // An unreadable file falls back to asking, the safe default.
      _mode = AgentActionMode.ask;
    }
  }

  /// Saves run one at a time in the order chosen, so the last choice is
  /// the one remembered.
  Future<void> _saving = Future.value();

  Future<void> setMode(AgentActionMode mode) {
    if (_closed || mode == _mode) return _saving;
    _mode = mode;
    notifyListeners();
    return _saving = _saving.catchError((Object _) {}).then((_) async {
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(jsonEncode({'version': 1, 'mode': mode.name}));
      await tmp.rename(_file.path);
    });
  }

  /// The actions of [runId], from every attempt, or only from [attempt]
  /// when it is given.
  List<AgentActionEntry> forRun(String runId, {String? attempt}) => [
    for (final e in _entries)
      if (e.runId == runId && (attempt == null || e.attempt == attempt)) e,
  ];

  /// The gate for one chat turn's agent, for its [attempt] when given.
  AgentActionGate gateFor(String runId, {String? attempt}) =>
      (action) => _request(runId, action, attempt);

  /// Records how an approved action of [runId] ended.
  void Function(AgentAction, Object?) finishedFor(
    String runId, {
    String? attempt,
  }) => (action, error) {
    final entry = _entries.lastWhere(
      (e) => e.runId == runId && identical(e.action, action),
      orElse: () => AgentActionEntry._(
        runId,
        action,
        AgentActionState.done,
        attempt: attempt,
      ),
    );
    entry
      ..state = switch (error) {
        null => AgentActionState.done,
        UncertainActionResult() => AgentActionState.uncertain,
        _ => AgentActionState.failed,
      }
      ..error = switch (error) {
        null => null,
        UncertainActionResult(:final message) => message,
        _ => _message(error),
      };
    if (!_closed) notifyListeners();
  };

  static String _message(Object error) {
    final text = '$error';
    return text.startsWith('Exception: ') ? text.substring(11) : text;
  }

  Future<bool> _request(String runId, AgentAction action, String? attempt) {
    if (_closed) return Future.value(false);
    // Web search follows its own setting (Ask first or Allowed).
    final ask = action.ask ?? _mode == AgentActionMode.ask;
    final entry = AgentActionEntry._(
      runId,
      action,
      ask ? AgentActionState.waiting : AgentActionState.running,
      attempt: attempt,
    );
    _entries.add(entry);
    notifyListeners();
    if (!ask) return Future.value(true);
    return (entry._decision = Completer<bool>()).future;
  }

  void approve(AgentActionEntry entry) => _decide(entry, true);
  void deny(AgentActionEntry entry) => _decide(entry, false);

  void _decide(AgentActionEntry entry, bool allowed) {
    final decision = entry._decision;
    if (decision == null || decision.isCompleted) return;
    entry
      ..state = allowed ? AgentActionState.running : AgentActionState.denied
      .._decision = null;
    decision.complete(allowed);
    if (!_closed) notifyListeners();
  }

  /// Denies whatever [runId] is still waiting on, for a stopped turn.
  void cancelRun(String runId) {
    for (final e in _entries) {
      if (e.runId == runId) _decide(e, false);
    }
  }

  @override
  void dispose() {
    _closed = true;
    for (final e in _entries) {
      _decide(e, false);
    }
    super.dispose();
  }
}

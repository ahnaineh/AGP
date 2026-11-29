import 'dart:convert';
import 'dart:io';

import 'package:agp_chat/agp_chat.dart';
import 'package:path/path.dart' as p;

const _retention = Duration(days: 7);
const _maxFileBytes = 128 * 1024;
final _runId = RegExp(r'^d[0-9]+-[0-9]+$');

/// One serial request can be in flight on a Desktop Send. Its estimate is
/// included before dispatch and replaced only by usage for the same admission.
class InvestigationTokens {
  const InvestigationTokens({
    required this.threshold,
    this.metered = 0,
    this.estimated = 0,
    this.admission,
    this.reservation = 0,
  });

  final int threshold, metered, estimated, reservation;
  final String? admission;
  int get total => metered + estimated;

  InvestigationTokens grant(int interval) => InvestigationTokens(
    threshold: total + interval,
    metered: metered,
    estimated: estimated,
    admission: admission,
    reservation: reservation,
  );

  InvestigationTokens reserve(String id, int tokens) => admission == id
      ? this
      : InvestigationTokens(
          threshold: threshold,
          metered: metered,
          estimated: estimated + tokens,
          admission: id,
          reservation: tokens,
        );

  InvestigationTokens settle(String id, int tokens) =>
      admission != id || reservation == 0
      ? this
      : InvestigationTokens(
          threshold: threshold,
          metered: metered + tokens,
          estimated: estimated - reservation,
          admission: id,
        );

  Map<String, Object?> toJson() => {
    'threshold': threshold,
    'metered': metered,
    'estimated': estimated,
    'admission': ?admission,
    'reservation': reservation,
  };

  static InvestigationTokens decode(Object? value) {
    if (value
        case {
          'threshold': final int threshold,
          'metered': final int metered,
          'estimated': final int estimated,
          'reservation': final int reservation,
        }
        when threshold > 0 &&
            metered >= 0 &&
            estimated >= reservation &&
            reservation >= 0) {
      final admission = value['admission'];
      if (admission is String || (reservation == 0 && admission == null)) {
        return InvestigationTokens(
          threshold: threshold,
          metered: metered,
          estimated: estimated,
          admission: admission as String?,
          reservation: reservation,
        );
      }
    }
    throw const FormatException('Invalid investigation token accounting');
  }
}

class DesktopInvestigationContinuation {
  const DesktopInvestigationContinuation({
    required this.origin,
    required this.attempt,
    required this.writtenAt,
    required this.work,
    this.firstInterruption,
    this.awaitingCheckIn = false,
    this.tokens,
    this.recordAsOf,
    this.writerRoute,
  });

  final String origin, attempt, work;
  final DateTime writtenAt;
  final DateTime? firstInterruption, recordAsOf;
  final String? writerRoute;
  final bool awaitingCheckIn;
  final InvestigationTokens? tokens;

  DateTime get expiresAt => (firstInterruption ?? writtenAt).add(_retention);
  bool expired(DateTime now) => !awaitingCheckIn && !now.isBefore(expiresAt);

  DesktopInvestigationContinuation interrupted(DateTime when) =>
      DesktopInvestigationContinuation(
        origin: origin,
        attempt: attempt,
        writtenAt: writtenAt,
        work: work,
        firstInterruption: firstInterruption ?? when,
        awaitingCheckIn: awaitingCheckIn,
        tokens: tokens,
        recordAsOf: recordAsOf,
        writerRoute: writerRoute,
      );

  DesktopInvestigationContinuation withoutWork({bool keepCheckIn = true}) =>
      DesktopInvestigationContinuation(
        origin: origin,
        attempt: attempt,
        writtenAt: writtenAt,
        work: '',
        firstInterruption: firstInterruption,
        awaitingCheckIn: keepCheckIn && awaitingCheckIn,
        tokens: tokens,
        recordAsOf: recordAsOf,
        writerRoute: writerRoute,
      );

  Map<String, Object?> toJson() => {
    'version': 1,
    'origin': origin,
    'attempt': attempt,
    'writtenAt': writtenAt.toUtc().toIso8601String(),
    if (firstInterruption != null)
      'firstInterruption': firstInterruption!.toUtc().toIso8601String(),
    'work': work,
    'recordAsOf': ?recordAsOf?.toUtc().toIso8601String(),
    'writerRoute': ?writerRoute,
    if (awaitingCheckIn) 'awaitingCheckIn': true,
    if (tokens != null) 'tokens': tokens!.toJson(),
  };

  static DesktopInvestigationContinuation? decode(String contents) {
    final value = jsonDecode(contents);
    if (value
        case {
          'version': 1,
          'origin': final String origin,
          'attempt': final String attempt,
          'writtenAt': final String written,
          'work': final String work,
        }
        when _runId.hasMatch(origin) && _runId.hasMatch(attempt)) {
      final interrupted = value['firstInterruption'];
      final asOf = value['recordAsOf'];
      final route = value['writerRoute'];
      if ((asOf != null && asOf is! String) ||
          (route != null && route is! String)) {
        return null;
      }
      if (interrupted != null && interrupted is! String) return null;
      return DesktopInvestigationContinuation(
        origin: origin,
        attempt: attempt,
        writtenAt: DateTime.parse(written),
        awaitingCheckIn: value['awaitingCheckIn'] == true,
        tokens: value.containsKey('tokens')
            ? InvestigationTokens.decode(value['tokens'])
            : null,
        work: work,
        recordAsOf: asOf == null ? null : DateTime.parse(asOf as String),
        writerRoute: route as String?,
        firstInterruption: interrupted == null
            ? null
            : DateTime.parse(interrupted as String),
      );
    }
    return null;
  }
}

typedef InvestigationTurnStatus = ({RunStatus status, String reason});

bool investigationMayRetry(InvestigationTurnStatus turn) {
  if (turn.status == RunStatus.interrupted ||
      turn.status == RunStatus.cancelled) {
    return true;
  }
  if (turn.status != RunStatus.failed) return false;
  final reason = turn.reason.replaceFirst(RegExp(r'^child_'), '');
  return const {
    'deadline',
    'model_budget',
    'tool_budget',
    'context_budget',
    'tool_result_context_budget',
    'child_result_budget',
    'provider_request_budget',
    'provider_http',
    'investigation_progress_unavailable',
    'host_execution_failed',
    'provider_input_budget',
    'provider_context_overflow',
    'investigation_repeated_action',
    'provider_rate_limit',
    'provider_billing_not_active',
    'encoding_budget',
    'provider_timeout',
    'provider_protocol_or_transport',
    'stale_context_retry',
  }.contains(reason);
}

/// Local metadata beside the chat journal. The journal remains authoritative
/// for the question, lifecycle and deletion. Writes replace one origin atomically.
class DesktopInvestigationContinuations {
  DesktopInvestigationContinuations(Directory workspace)
    : _directory = Directory(p.join(workspace.path, 'investigation-progress'));

  final Directory _directory;
  Future<void> _tail = Future.value();

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final next = _tail.then((_) => operation());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  File _file(String origin) => File(p.join(_directory.path, '$origin.json'));

  Future<void> save(DesktopInvestigationContinuation entry) =>
      _serialize(() => _save(entry));

  Future<void> _save(DesktopInvestigationContinuation entry) async {
    await _directory.create(recursive: true);
    final file = _file(entry.origin);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(entry.toJson()), flush: true);
    await temporary.rename(file.path);
  }

  Future<void> remove(String origin) => _serialize(() async {
    final file = _file(origin);
    if (await file.exists()) await file.delete();
  });

  Future<Map<String, DesktopInvestigationContinuation>> refresh(
    Map<String, InvestigationTurnStatus> turns, {
    required DateTime now,
    required Future<bool> Function(String work) hasProgress,
    Future<void> Function(String origin, String attempt)? linkLegacy,
  }) => _serialize(() async {
    final pending = <String, DesktopInvestigationContinuation>{};
    if (!await _directory.exists()) return pending;
    await for (final file in _directory.list(followLinks: false)) {
      if (file is! File) continue;
      final name = p.basename(file.path);
      if (name.endsWith('.json.tmp')) {
        await file.delete();
        continue;
      }
      if (!name.endsWith('.json')) continue;
      DesktopInvestigationContinuation? entry;
      if (await file.length() <= _maxFileBytes) {
        try {
          entry = DesktopInvestigationContinuation.decode(
            await file.readAsString(),
          );
        } on FormatException {
          // Discard malformed local checkpoints.
        }
      }
      final attempt = turns[entry?.attempt];
      if (entry != null &&
          name == '${entry.origin}.json' &&
          turns.containsKey(entry.origin) &&
          attempt != null &&
          entry.origin != entry.attempt) {
        await linkLegacy?.call(entry.origin, entry.attempt);
      }
      if (entry == null ||
          name != '${entry.origin}.json' ||
          !turns.containsKey(entry.origin) ||
          attempt == null ||
          entry.expired(now) ||
          (attempt.status.isTerminal &&
              (!investigationMayRetry(attempt) ||
                  (!entry.awaitingCheckIn &&
                      entry.tokens == null &&
                      !await hasProgress(entry.work))))) {
        await file.delete();
      } else if (investigationMayRetry(attempt)) {
        // A process crash has no reliable wall-clock timestamp. Use its most
        // recent durable activity as a conservative start of retention.
        final interrupted = entry.interrupted(entry.writtenAt);
        if (entry.firstInterruption == null) await _save(interrupted);
        pending[entry.attempt] =
            entry.work.isNotEmpty && await hasProgress(entry.work)
            ? interrupted
            : interrupted.withoutWork();
      }
    }
    return pending;
  });
}

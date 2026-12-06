// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The alerts on unusual use in the app (protocol.md 7.8): computed here,
/// on an approver, from the audit the paired hosts ship to this device's
/// service (7.7), polled while the service is unlocked, told as a system
/// notification and listed on Clients › Alerts with their records and the
/// answers "Revoke this grant", "This device was compromised…" and
/// "Expected". `tsm alerts --watch` computes the same alerts with the same
/// state file (`tom_secrets_client`'s `TomSecretsUsageWatch`).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_secrets_client/admin.dart';

import '../ports/desktop_ports.dart';
import 'service_connection.dart';

/// The alerts of this device's hosts over [connection], told through
/// [notifier].
final class TomSecretsUsageAlerts extends ChangeNotifier {
  /// The alerts; [state] is the file shared with `tsm` (`alerts.json`
  /// beside the pin file by default); [interval] between polls (30
  /// seconds).
  TomSecretsUsageAlerts({
    required this.connection,
    this.notifier,
    this.window,
    TomSecretsAlertState? state,
    this.interval = const Duration(seconds: 30),
    DateTime Function()? now,
  }) : _state = state ?? TomSecretsAlertState.forUser(),
       _now = now;

  /// The connection to this device's service.
  final TomSecretsServiceConnection connection;

  /// System notifications, or null.
  final TomSecretsNotifier? notifier;

  /// The window a notification's click shows, or null.
  final TomSecretsWindowHost? window;

  /// The time between polls.
  final Duration interval;

  final TomSecretsAlertState _state;
  final DateTime Function()? _now;
  TomSecretsUsageWatch? _watch;
  Timer? _timer;
  bool _started = false;
  bool _polling = false;
  bool _disposed = false;
  final Set<String> _unseen = {};
  Map<String, String> _grantLabels = const {};
  String? _error;

  /// Follows the connection: polls while the service is unlocked.
  void start() {
    if (_started) return;
    _started = true;
    connection.addListener(_follow);
    _follow();
  }

  bool get _active =>
      connection.phase == TomSecretsConnectionPhase.attached &&
      !connection.locked;

  void _follow() {
    if (_disposed || !_started) return;
    if (_active && _timer == null) {
      _timer = Timer.periodic(interval, (_) => unawaited(poll()));
      unawaited(poll());
    } else if (!_active && _timer != null) {
      _timer?.cancel();
      _timer = null;
      // Read again from the records at the next unlock (they are the
      // service's, held under its keys).
      _watch = null;
      _unseen.clear();
      notifyListeners();
    }
  }

  /// Every alert since watching began, newest first.
  List<TomSecretsUsageAlert> get alerts => _watch?.alerts ?? const [];

  /// The alerts no answer was given to, newest first.
  List<TomSecretsUsageAlert> get open => _watch?.open ?? const [];

  /// How many alerts came since the list was last looked at.
  int get unseen => _unseen.length;

  /// What the last poll could not do, or null.
  String? get error => _error;

  /// The answer given to [alert], or null.
  TomSecretsAlertDecision? decisionOf(TomSecretsUsageAlert alert) =>
      _watch?.decisionOf(alert);

  /// What a grant is (`store grant`, ...), when this device reads it.
  String? grantLabel(String grantId) => _grantLabels[grantId];

  /// The user looked at the list.
  void markSeen() {
    if (_unseen.isEmpty) return;
    _unseen.clear();
    notifyListeners();
  }

  /// Reads the new records once and tells the new alerts.
  Future<void> poll() async {
    if (_polling || !_active) return;
    _polling = true;
    try {
      final watch = _watch ??= TomSecretsUsageWatch(
        (op, [args = const {}]) => connection.request(op, args),
        state: _state,
        now: _now,
      );
      final told = await watch.poll();
      if (_disposed) return;
      await _readGrantLabels(watch.alerts);
      _error = null;
      _unseen.addAll([for (final a in told) a.id]);
      notifyListeners();
      // Oldest first, as they came.
      for (final a in told) {
        await _notify(a);
      }
    } on TomSecretsAdminException catch (e) {
      _error = '${e.kind}: ${e.message}';
      notifyListeners();
    } on Object catch (e) {
      // The service locked meanwhile, or the state file could not be
      // written: tried again at the next poll.
      _error = '$e';
      notifyListeners();
    } finally {
      _polling = false;
    }
  }

  Future<void> _readGrantLabels(List<TomSecretsUsageAlert> alerts) async {
    final labels = Map.of(_grantLabels);
    for (final host in {for (final a in alerts) a.host}) {
      try {
        final answer = await connection.request('grants.list', {'host': host});
        for (final g in (answer['grants'] as List? ?? const []).cast<Map>()) {
          final id = g['id'];
          if (id is! String) continue;
          final secret = '${g['secret'] ?? ''}';
          labels[id] = secret == 'all'
              ? 'grant for every secret'
              : secret.startsWith('store ')
              ? 'store grant'
              : 'reference grant';
        }
      } on TomSecretsAdminException {
        // A host whose grants this device does not hold: ids are named.
      }
    }
    _grantLabels = labels;
  }

  Future<void> _notify(TomSecretsUsageAlert alert) async {
    final n = notifier;
    if (n == null) return;
    final w = window;
    await n.notify(
      title: switch (alert.kind) {
        TomSecretsUsageAlertKind.firstUse =>
          'A secret served for the first time',
        TomSecretsUsageAlertKind.volume => 'Unusually many secrets read',
        TomSecretsUsageAlertKind.refusals =>
          'A program refused again and again',
      },
      body: '${alert.message(grantLabel: grantLabel)} Clients › Alerts.',
      onClick: w == null ? null : () => unawaited(w.show()),
    );
  }

  /// "Expected": [alert]'s first use is not alerted again, and its
  /// program's volume or refusal limits rise to what it did for 7 days.
  void expected(TomSecretsUsageAlert alert) {
    _watch?.decide(alert, TomSecretsAlertDecision.expected);
    _unseen.remove(alert.id);
    notifyListeners();
  }

  /// "Revoke this grant": the grants behind [alert] revoked on its host
  /// (`grants.revokeMany`). Throws `TomSecretsAdminException`.
  Future<void> revoke(TomSecretsUsageAlert alert) async {
    await connection.request('grants.revokeMany', {
      'grants': [
        for (final id in alert.grantIds) {'host': alert.host, 'grantId': id},
      ],
    });
    _watch?.decide(alert, TomSecretsAlertDecision.revoked);
    _unseen.remove(alert.id);
    notifyListeners();
  }

  /// "This device was compromised…" was carried out for [alert]'s host.
  void compromised(TomSecretsUsageAlert alert) {
    _watch?.decide(alert, TomSecretsAlertDecision.compromised);
    _unseen.remove(alert.id);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (_started) connection.removeListener(_follow);
    super.dispose();
  }
}

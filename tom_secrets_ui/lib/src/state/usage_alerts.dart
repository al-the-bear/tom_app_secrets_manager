// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The alerts on unusual use in the app (protocol.md 7.8): computed here,
/// on an approver, from the audit the paired hosts ship to this device's
/// service (7.7), polled while the service is unlocked, told as a system
/// notification and listed on Clients › Alerts with their records and the
/// answers "Revoke this grant", "This device was compromised…" and
/// "Expected". `tsm alerts --watch` computes the same alerts with the same
/// state file (`tom_secrets_client`'s `TomSecretsUsageWatch`).
///
/// **[D] Every unlocked realm** (protocol.md 6.15): one watch per unlocked
/// realm, its requests naming the realm; the default realm keeps the state
/// file `tsm` shares, a further realm `alerts.<realm>.json` beside it.
/// Every alert names its realm ([realmOf]); its answers go to that realm.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_secrets_client/admin.dart';

import '../ports/desktop_ports.dart';
import 'service_connection.dart';
import 'text_ref.dart';

/// The alerts of this device's hosts over [connection], told through
/// [notifier]. Its notifications read their texts (the section `alerts`)
/// with [texts] (i18n.md § 5).
final class TomSecretsUsageAlerts extends ChangeNotifier {
  /// The alerts; [state] is the file shared with `tsm` (`alerts.json`
  /// beside the pin file by default); [interval] between polls (30
  /// seconds); [texts] reads the notifications' texts, by default a
  /// [TomTexts] of the scope it is constructed in (the app's).
  TomSecretsUsageAlerts({
    required this.connection,
    this.notifier,
    this.window,
    TomSecretsAlertState? state,
    this.interval = const Duration(seconds: 30),
    this._now,
    TomTexts? texts,
  }) : _state = state ?? TomSecretsAlertState.forUser(),
       texts = texts ?? TomTexts();

  /// The connection to this device's service.
  final TomSecretsServiceConnection connection;

  /// System notifications, or null.
  final TomSecretsNotifier? notifier;

  /// The window a notification's click shows, or null.
  final TomSecretsWindowHost? window;

  /// The time between polls.
  final Duration interval;

  /// The texts of its notifications.
  final TomTexts texts;

  final TomSecretsAlertState _state;
  final DateTime Function()? _now;

  /// **[D]** The watch of each unlocked realm, by realm.
  final Map<String, TomSecretsUsageWatch> _watches = {};
  Timer? _timer;
  bool _started = false;
  bool _polling = false;
  bool _disposed = false;
  final Set<String> _unseen = {};
  // Per grant id, what it covers: `all`, `store` or `reference`.
  Map<String, String> _grantKinds = const {};
  String? _error;

  /// Follows the connection: polls while the service is unlocked.
  void start() {
    if (_started) return;
    _started = true;
    connection.addListener(_follow);
    _follow();
  }

  /// **[D]** The unlocked realms (the default realm alone on a service
  /// without realms).
  List<String> get _unlocked {
    if (connection.phase != TomSecretsConnectionPhase.attached) return const [];
    if (connection.realms.isEmpty) {
      return connection.locked ? const [] : [connection.defaultRealmName];
    }
    return [
      for (final r in connection.realms)
        if (!r.locked) r.name,
    ];
  }

  bool get _active => _unlocked.isNotEmpty;

  void _follow() {
    if (_disposed || !_started) return;
    // A realm locked: its alerts go, read again at its next unlock (they
    // are the service's, held under its keys).
    final unlocked = _unlocked.toSet();
    final gone = [
      for (final r in _watches.keys)
        if (!unlocked.contains(r)) r,
    ];
    if (gone.isNotEmpty) {
      for (final r in gone) {
        final watch = _watches.remove(r)!;
        _unseen.removeAll([for (final a in watch.alerts) a.id]);
      }
      notifyListeners();
    }
    if (_active && _timer == null) {
      _timer = Timer.periodic(interval, (_) => unawaited(poll()));
      unawaited(poll());
    } else if (_active && unlocked.any((r) => !_watches.containsKey(r))) {
      // Another realm unlocked: watched at once.
      unawaited(poll());
    } else if (!_active && _timer != null) {
      _timer?.cancel();
      _timer = null;
      _watches.clear();
      _unseen.clear();
      notifyListeners();
    }
  }

  /// The watch [alert] is of, or null.
  TomSecretsUsageWatch? _watchOf(TomSecretsUsageAlert alert) {
    for (final w in _watches.values) {
      if (w.alerts.any((a) => identical(a, alert) || a.id == alert.id)) {
        return w;
      }
    }
    return null;
  }

  /// **[D]** The realm [alert] is of, or null.
  String? realmOf(TomSecretsUsageAlert alert) {
    for (final MapEntry(key: realm, value: w) in _watches.entries) {
      if (w.alerts.any((a) => identical(a, alert) || a.id == alert.id)) {
        return realm;
      }
    }
    return null;
  }

  /// Every alert of every unlocked realm since watching began, newest
  /// first.
  List<TomSecretsUsageAlert> get alerts =>
      [for (final w in _watches.values) ...w.alerts]
        ..sort((a, b) => b.time.compareTo(a.time));

  /// The alerts no answer was given to, newest first.
  List<TomSecretsUsageAlert> get open =>
      [for (final w in _watches.values) ...w.open]
        ..sort((a, b) => b.time.compareTo(a.time));

  /// How many alerts came since the list was last looked at.
  int get unseen => _unseen.length;

  /// What the last poll could not do, or null: the service's message or the
  /// failure as it came (data, i18n.md § 9).
  String? get error => _error;

  /// The answer given to [alert], or null.
  TomSecretsAlertDecision? decisionOf(TomSecretsUsageAlert alert) =>
      _watchOf(alert)?.decisionOf(alert);

  /// What a grant is (`alerts.grant.<kind>Message`: `store grant`, ...),
  /// when this device reads it.
  TomSecretsTextRef? grantLabel(String grantId) =>
      switch (_grantKinds[grantId]) {
        'all' => tomSecretsRef('alerts.grant.allMessage'),
        'store' => tomSecretsRef('alerts.grant.storeMessage'),
        'reference' => tomSecretsRef('alerts.grant.referenceMessage'),
        _ => null,
      };

  /// [alert] in one sentence (`alerts.alert.<kind>Message`): each grant
  /// named by what it covers when this device reads it, else by its id.
  TomSecretsTextRef messageOf(TomSecretsUsageAlert alert) =>
      tomSecretsRef(switch (alert.kind) {
        TomSecretsUsageAlertKind.firstUse => tomSecretsId(
          'alerts.alert.firstUseMessage',
        ),
        // [D] A tsm server realm's alerts (protocol.md 6.17): the realm
        // serves vaults to devices.
        TomSecretsUsageAlertKind.volume when alert.store => tomSecretsId(
          'alerts.alert.storeVolumeMessage',
        ),
        TomSecretsUsageAlertKind.refusals when alert.store => tomSecretsId(
          'alerts.alert.storeRefusalsMessage',
        ),
        TomSecretsUsageAlertKind.revokedDevice => tomSecretsId(
          'alerts.alert.revokedDeviceMessage',
        ),
        TomSecretsUsageAlertKind.newVault => tomSecretsId(
          'alerts.alert.newVaultMessage',
        ),
        TomSecretsUsageAlertKind.volume => tomSecretsId(
          'alerts.alert.volumeMessage',
        ),
        TomSecretsUsageAlertKind.refusals => tomSecretsId(
          'alerts.alert.refusalsMessage',
        ),
      }, params: _messageParams(alert));

  /// The parameters of [alert]'s sentence; a grant's words are
  /// `alerts.grant.<kind>Message` (`none`, `all`, `store`, `reference`, or
  /// `id`: named by its id).
  Map<String, Object?> _messageParams(TomSecretsUsageAlert alert) {
    final minutes = switch (alert.kind) {
      TomSecretsUsageAlertKind.volume => alert.window?.inMinutes ?? 10,
      _ => (alert.window ?? TomSecretsAlertRules.window).inMinutes,
    };
    return {
      'host': alert.host,
      'program': alert.program,
      'count':
          alert.kind == TomSecretsUsageAlertKind.firstUse ||
              alert.kind == TomSecretsUsageAlertKind.newVault
          ? alert.items.length
          : alert.count,
      'outcome': alert.items.isEmpty ? null : alert.items.first.outcome,
      'threshold': alert.threshold,
      'minutes': minutes,
      'hour': minutes >= 60,
      'development': alert.development,
      'items': [
        for (final i in alert.items.take(5))
          {
            'ref': i.ref,
            'program': i.program,
            'grant': switch (i.grantId) {
              null => tomSecretsRef('alerts.grant.noneMessage'),
              final id =>
                grantLabel(id) ??
                    tomSecretsRef(
                      'alerts.grant.idMessage',
                      params: {'grantId': id},
                    ),
            },
          },
      ],
      'more': alert.items.length > 5 ? alert.items.length - 5 : null,
    };
  }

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
      final told = <TomSecretsUsageAlert>[];
      for (final realm in _unlocked) {
        final watch = _watches[realm] ??= TomSecretsUsageWatch(
          (op, [args = const {}]) =>
              connection.request(op, {...args, 'realm': realm}),
          state: _stateOf(realm),
          now: _now,
        );
        told.addAll(await watch.poll());
        if (_disposed) return;
        await _readGrantLabels(realm, watch.alerts);
      }
      _error = null;
      _unseen.addAll([for (final a in told) a.id]);
      notifyListeners();
      // Oldest first, as they came.
      told.sort((a, b) => a.time.compareTo(b.time));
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

  /// **[D]** The state of [realm]'s watch: the shared file for the default
  /// realm, `alerts.<realm>.json` beside it for a further realm.
  TomSecretsAlertState _stateOf(String realm) =>
      realm == connection.defaultRealmName
      ? _state
      : TomSecretsAlertState(
          File('${_state.file.parent.path}/alerts.$realm.json'),
        );

  Future<void> _readGrantLabels(
    String realm,
    List<TomSecretsUsageAlert> alerts,
  ) async {
    final kinds = Map.of(_grantKinds);
    for (final host in {for (final a in alerts) a.host}) {
      try {
        final answer = await connection.request('grants.list', {
          'host': host,
          'realm': realm,
        });
        for (final g in (answer['grants'] as List? ?? const []).cast<Map>()) {
          final id = g['id'];
          if (id is! String) continue;
          final secret = '${g['secret'] ?? ''}';
          kinds[id] = secret == 'all'
              ? 'all'
              : secret.startsWith('store ')
              ? 'store'
              : 'reference';
        }
      } on TomSecretsAdminException {
        // A host whose grants this device does not hold: ids are named.
      }
    }
    _grantKinds = kinds;
  }

  Future<void> _notify(TomSecretsUsageAlert alert) async {
    final n = notifier;
    if (n == null) return;
    final w = window;
    await n.notify(
      title: tomSecretsText(
        tomSecretsRef(switch (alert.kind) {
          TomSecretsUsageAlertKind.firstUse => tomSecretsId(
            'alerts.notification.firstUseMessage',
          ),
          TomSecretsUsageAlertKind.volume => tomSecretsId(
            'alerts.notification.volumeMessage',
          ),
          TomSecretsUsageAlertKind.refusals => tomSecretsId(
            'alerts.notification.refusalsMessage',
          ),
          TomSecretsUsageAlertKind.revokedDevice => tomSecretsId(
            'alerts.notification.revokedDeviceMessage',
          ),
          TomSecretsUsageAlertKind.newVault => tomSecretsId(
            'alerts.notification.newVaultMessage',
          ),
        }),
        texts,
      ),
      body: tomSecretsText(
        tomSecretsRef(
          'alerts.notification.bodyMessage',
          params: {'sentence': messageOf(alert)},
        ),
        texts,
      ),
      onClick: w == null ? null : () => unawaited(w.show()),
    );
  }

  /// "Expected": [alert]'s first use is not alerted again, and its
  /// program's volume or refusal limits rise to what it did for 7 days.
  void expected(TomSecretsUsageAlert alert) {
    _watchOf(alert)?.decide(alert, TomSecretsAlertDecision.expected);
    _unseen.remove(alert.id);
    notifyListeners();
  }

  /// "Revoke this grant": the grants behind [alert] revoked on its host
  /// (`grants.revokeMany`), in its realm. Throws
  /// `TomSecretsAdminException`.
  Future<void> revoke(TomSecretsUsageAlert alert) async {
    await connection.request('grants.revokeMany', {
      'grants': [
        for (final id in alert.grantIds) {'host': alert.host, 'grantId': id},
      ],
      'realm': ?realmOf(alert),
    });
    _watchOf(alert)?.decide(alert, TomSecretsAlertDecision.revoked);
    _unseen.remove(alert.id);
    notifyListeners();
  }

  /// "This device was compromised…" was carried out for [alert]'s host.
  void compromised(TomSecretsUsageAlert alert) {
    _watchOf(alert)?.decide(alert, TomSecretsAlertDecision.compromised);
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

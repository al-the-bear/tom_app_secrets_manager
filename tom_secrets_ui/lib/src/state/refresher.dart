// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Fetching the vaults again (part-app, Refresh; part-mobile, Refresh): the
/// Refresh action (the service's `reload`) and, while the app is open (a
/// desktop window also when hidden or covered, a phone's app only in front,
/// `tomSecretsChecksWhileOpen`), a check every few seconds (the interval a setting of this device,
/// 30 s unless changed). A vault that did not change costs one conditional
/// request to GitHub, which its rate limit does not count, so the check is
/// cheap; a changed one is read and shown.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../ports/desktop_ports.dart' show TomSecretsPreferences;
import 'service_connection.dart';

/// The intervals the setting offers, in seconds (0: no check while open).
const List<int> tomSecretsRefreshWhileOpenChoices = [0, 15, 30, 60, 120, 300];

/// The interval of a device that did not choose one, in seconds.
const int tomSecretsDefaultRefreshWhileOpenSeconds = 30;

/// Fetches the vaults on request and, while the app is open, every
/// [interval].
class TomSecretsRefresher extends ChangeNotifier {
  /// The refresher over [connection], its interval kept in [preferences];
  /// [clock] for tests.
  TomSecretsRefresher({
    required this.connection,
    required this.preferences,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    connection.addListener(_onConnection);
    _schedule();
  }

  /// The preference key of the interval while the app is open, in seconds.
  static const intervalKey = 'refresh.whileOpenSeconds';

  /// The admin connection.
  final TomSecretsServiceConnection connection;

  /// The device's preferences.
  final TomSecretsPreferences preferences;

  final DateTime Function() _clock;
  Timer? _timer;
  bool _foreground = true;
  bool _refreshing = false;
  DateTime? _refreshedAt;
  String? _problem;
  String? _problemKind;

  /// The check while the app is open: every this long; null when off.
  Duration? get interval {
    final seconds =
        int.tryParse(preferences.read(intervalKey) ?? '') ??
        tomSecretsDefaultRefreshWhileOpenSeconds;
    return seconds <= 0 ? null : Duration(seconds: seconds);
  }

  /// Sets the check while the app is open to every [seconds] (0: off).
  Future<void> setIntervalSeconds(int seconds) async {
    await preferences.write(intervalKey, '$seconds');
    _schedule();
    notifyListeners();
  }

  /// Whether a fetch runs now.
  bool get refreshing => _refreshing;

  /// Why the last fetch failed, or null.
  String? get problem => _problem;

  /// The service's error kind of the last failed fetch (`offline`: GitHub
  /// cannot be reached; `token_expired`: GitHub refused the token), or null.
  String? get problemKind => _problemKind;

  /// When the vaults were fetched last: the later of the last fetch this
  /// refresher made and the stores' own (the service's timer), or null.
  DateTime? get lastFetch {
    DateTime? latest = _refreshedAt;
    for (final s in connection.stores.values) {
      final at = s.fetchedAt;
      if (at != null && (latest == null || at.isAfter(latest))) latest = at;
    }
    return latest;
  }

  /// Whether the app counts as open (`tomSecretsChecksWhileOpen`): the
  /// check runs only then.
  set foreground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    _schedule();
  }

  bool get _attached =>
      connection.phase == TomSecretsConnectionPhase.attached &&
      !connection.locked;

  /// Fetches every vault now (the service's `reload`); a fetch running
  /// already is not started twice. Failures are kept in [problem], never
  /// thrown.
  Future<void> refresh() async {
    if (_refreshing || !_attached) return;
    _refreshing = true;
    notifyListeners();
    try {
      await connection.reload();
      _problem = null;
      _problemKind = null;
      _refreshedAt = _clock();
    } on TomSecretsAdminException catch (e) {
      _problem = e.message;
      _problemKind = e.kind;
    } on Object catch (e) {
      _problem = '$e';
      _problemKind = null;
    } finally {
      _refreshing = false;
      notifyListeners();
    }
  }

  void _onConnection() => _schedule();

  void _schedule() {
    final every = interval;
    final run = every != null && _foreground && _attached;
    if (!run) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_timer != null && _timerEvery == every) return;
    _timer?.cancel();
    _timerEvery = every;
    _timer = Timer.periodic(every, (_) => unawaited(refresh()));
  }

  Duration? _timerEvery;

  @override
  void dispose() {
    _timer?.cancel();
    connection.removeListener(_onConnection);
    super.dispose();
  }
}

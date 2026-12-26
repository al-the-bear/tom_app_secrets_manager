// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The sessions of every unlocked realm (protocol.md 6.15).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import 'service_connection.dart';
import 'session_state.dart';

/// **[D]** The sessions of every unlocked realm, each pinned to its realm:
/// for the All realms view (opened when the view shows, closed with it),
/// and, without the realm worked in ([skip]), for the fills across realms
/// (the macOS AutoFill snapshot, Windows' passkey list).
class TomSecretsAllRealms extends ChangeNotifier {
  /// Over [connection], the sessions' view switches read from
  /// [preferences]; [skip] names a realm left out (read at every change of
  /// the connection).
  TomSecretsAllRealms(this.connection, this.preferences, {this.skip}) {
    connection.addListener(_follow);
    _follow();
  }

  /// The connection.
  final TomSecretsServiceConnection connection;

  /// The device's preferences.
  final TomSecretsPreferences preferences;

  /// The realm left out, or null for none.
  final String? Function()? skip;

  final Map<String, TomSecretsSession> _sessions = {};

  /// The sessions of the unlocked realms, by realm, in the realms' order.
  Map<String, TomSecretsSession> get sessions => {
    for (final r in connection.realms) r.name: ?_sessions[r.name],
  };

  /// The realms that are locked (their entries not shown).
  List<String> get locked => [
    for (final r in connection.realms)
      if (r.locked) r.name,
  ];

  void _follow() {
    final skipped = skip?.call();
    final unlocked = {
      for (final r in connection.realms)
        if (!r.locked && r.name != skipped) r.name,
    };
    var changed = false;
    for (final name in _sessions.keys.toList()) {
      if (!unlocked.contains(name)) {
        _sessions.remove(name)!
          ..removeListener(notifyListeners)
          ..dispose();
        changed = true;
      }
    }
    for (final name in unlocked) {
      if (_sessions.containsKey(name)) continue;
      final session = TomSecretsSession(
        connection,
        preferences,
        pinnedRealm: name,
      )..addListener(notifyListeners);
      _sessions[name] = session;
      unawaited(session.load().catchError((Object _) {}));
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Every entry of the unlocked realms matching [query] (its words all in
  /// the title, user name, URL, key, tags, notes or group path), with its
  /// realm, by title.
  List<({String realm, TomSecretsEntryView view})> entries(String query) {
    final words = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final rows = [
      for (final MapEntry(key: realm, value: session) in sessions.entries)
        for (final view in session.index)
          if (words.every(view.searchText.contains)) (realm: realm, view: view),
    ];
    rows.sort(
      (a, b) =>
          a.view.title.toLowerCase().compareTo(b.view.title.toLowerCase()),
    );
    return rows;
  }

  /// The health findings of every unlocked realm (no breach counts: the
  /// breach check runs in the realm worked in), with their realm.
  List<({String realm, TomSecretsHealthFinding finding})> health({
    DateTime? now,
  }) => [
    for (final MapEntry(key: realm, value: session) in sessions.entries)
      for (final f in tomSecretsHealthReport(
        [
          for (final v in session.index)
            TomSecretsHealthEntry(v.ref.store, v.entry),
        ],
        now: now ?? DateTime.now(),
        ages: session.secretAges,
      ).findings)
        (realm: realm, finding: f),
  ];

  @override
  void dispose() {
    connection.removeListener(_follow);
    for (final s in _sessions.values) {
      s
        ..removeListener(notifyListeners)
        ..dispose();
    }
    _sessions.clear();
    super.dispose();
  }
}

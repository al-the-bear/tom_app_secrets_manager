// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Which service the desktop app uses (part-app, "Which service"): asked at
/// start-up unless remembered, with the services used before listed first;
/// changed in Settings › This machine; asked again when the remembered one
/// fails, or when the user holds Shift (Alt on Windows) at the start.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../ports/desktop_ports.dart' show TomSecretsPreferences;
import '../ports/service_host.dart';
import 'service_connection.dart';
import 'text_ref.dart';

/// A service the app used before: its [kind], when it was last used, and
/// the [words] of its identity when known.
@immutable
final class TomSecretsUsedService {
  /// A service used before.
  const TomSecretsUsedService({
    required this.kind,
    required this.lastUsed,
    this.words,
  });

  /// From its preferences entry, or null when it cannot be read.
  static TomSecretsUsedService? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = TomSecretsServiceKind.parse(json['kind']);
    final at = DateTime.tryParse('${json['lastUsed']}');
    if (kind == null || at == null) return null;
    final words = json['words'];
    return TomSecretsUsedService(
      kind: kind,
      lastUsed: at,
      words: words is String ? words : null,
    );
  }

  /// Which service.
  final TomSecretsServiceKind kind;

  /// When it was last used.
  final DateTime lastUsed;

  /// The words of its identity key, when the app knew them.
  final String? words;

  /// Its preferences entry.
  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'lastUsed': lastUsed.toUtc().toIso8601String(),
    'words': ?words,
  };
}

/// Which service the app uses, and whether it asks.
class TomSecretsServiceChoice extends ChangeNotifier {
  /// The choice over [hosts], connecting [connection] through [switching],
  /// kept in [preferences]; [askAtStart]: the user asked for the choice at
  /// this start (Shift, Alt on Windows).
  TomSecretsServiceChoice({
    required this.hosts,
    required this.switching,
    required this.connection,
    required this.preferences,
    this.askAtStart = false,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    connection.addListener(_followConnection);
  }

  /// The preferences key of the remembered kind.
  static const String rememberedKey = 'service.remembered';

  /// The preferences key of the services used before (a JSON list).
  static const String historyKey = 'service.history';

  /// The hosts of the kinds.
  final TomSecretsServiceHosts hosts;

  /// The host the connection uses.
  final TomSecretsSwitchingServiceHost switching;

  /// The connection.
  final TomSecretsServiceConnection connection;

  /// Where the choice is kept.
  final TomSecretsPreferences preferences;

  /// Whether this start asks whatever is remembered.
  final bool askAtStart;

  final DateTime Function() _clock;

  bool _asking = false;
  TomSecretsTextRef? _reason;
  bool _usingRemembered = false;

  /// Whether the start-up choice is shown.
  bool get asking => _asking;

  /// Why it is shown again (a remembered service that failed): the
  /// service's own message, or that it did not answer; null otherwise.
  TomSecretsTextRef? get reason => _reason;

  /// The kind in use.
  TomSecretsServiceKind get current => switching.kind;

  /// The kinds offered, the app's own first.
  List<TomSecretsServiceKind> get kinds => hosts.kinds;

  /// The remembered kind, or null when the app asks at every start.
  TomSecretsServiceKind? get remembered {
    final name = preferences.read(rememberedKey);
    return kinds.where((k) => k.name == name).firstOrNull;
  }

  /// The services used before, last used first.
  List<TomSecretsUsedService> get history {
    final raw = preferences.read(historyKey);
    if (raw == null) return const [];
    Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    if (json is! List) return const [];
    return [
      for (final e in json)
        if (TomSecretsUsedService.fromJson(e) case final s?)
          if (kinds.contains(s.kind)) s,
    ]..sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
  }

  /// The kind the start-up choice preselects: the remembered one, else the
  /// last used, else the app's own.
  TomSecretsServiceKind get preselected =>
      remembered ?? history.firstOrNull?.kind ?? kinds.first;

  /// Starts: a machine not set up goes to the First run with the app's own
  /// service; a remembered kind connects unless this start asks; else the
  /// choice is shown.
  Future<void> start() async {
    if (!await hosts.isSetUp()) {
      switching.select(kinds.first);
      await connection.connect();
      return;
    }
    final kind = remembered;
    if (kind != null && !askAtStart) {
      _usingRemembered = true;
      await _use(kind);
      return;
    }
    _ask(null);
  }

  /// Uses [kind] from now on and connects; [remember] keeps it for the next
  /// starts (else the app asks at every start).
  Future<void> choose(
    TomSecretsServiceKind kind, {
    required bool remember,
  }) async {
    await preferences.write(rememberedKey, remember ? kind.name : null);
    _usingRemembered = false;
    _asking = false;
    _reason = null;
    notifyListeners();
    await _use(kind);
  }

  /// The remote services paired (protocol.md 6.9), or null where the app
  /// offers none.
  TomSecretsRemoteServices? get remotes => hosts.remotes;

  /// The remote service of [kind], or null.
  TomSecretsRemoteService? remoteOf(TomSecretsServiceKind kind) =>
      remotes?.services.where((s) => s.kind == kind).firstOrNull;

  /// Pairs with the remote service at [address] by its one-time [code]
  /// (`tsm remote pair`): it is offered from now on. Throws
  /// [TomSecretsRemotePairingException].
  Future<TomSecretsRemoteService> pairRemote(
    String address,
    String code,
  ) async {
    final remotes = this.remotes;
    if (remotes == null) {
      throw const TomSecretsRemotePairingException(
        'This app does not pair with remote services.',
      );
    }
    final service = await remotes.pair(address, code);
    notifyListeners();
    return service;
  }

  /// Forgets the remote service of [kind] ("Forget"): this device is
  /// revoked there when it can be reached, and it is no longer offered.
  /// The service in use is let go and the choice asked again.
  Future<void> forgetRemote(TomSecretsServiceKind kind) async {
    final id = kind.remoteId;
    final remotes = this.remotes;
    if (id == null || remotes == null) return;
    final inUse = current == kind;
    if (inUse) await connection.disconnect();
    await remotes.forget(id);
    if (preferences.read(rememberedKey) == kind.name) {
      await preferences.write(rememberedKey, null);
    }
    await preferences.write(
      historyKey,
      jsonEncode([
        for (final s in history)
          if (s.kind != kind) s.toJson(),
      ]),
    );
    if (inUse) {
      switching.select(kinds.first);
      _ask(null);
      return;
    }
    notifyListeners();
  }

  /// Asks the user for the service again (Settings › This machine,
  /// "Change…"); the connection stays until a choice is made.
  void ask() => _ask(null);

  /// The way back from a start-up gate ("Use another service…", tsm_ux4):
  /// the connection to the service found is closed, with nothing more sent
  /// to it (no claim, no unlock), and the choice is shown.
  Future<void> back() async {
    _usingRemembered = false;
    await connection.disconnect();
    _ask(null);
  }

  /// The app's own service, when this app offers it.
  TomSecretsServiceKind? get ownKind =>
      kinds.contains(TomSecretsServiceKind.inApp)
      ? TomSecretsServiceKind.inApp
      : null;

  /// Whether the service in use is the one remembered for every start.
  bool get usingRemembered => remembered != null && remembered == current;

  /// "Use the app's own service" from a start-up gate (tsm_ux4): the
  /// service found is let go with nothing more sent to it, and the app's own
  /// starts; [forgetRemembered] stops remembering the choice that led here,
  /// else it stays as it was.
  Future<void> useOwn({required bool forgetRemembered}) async {
    final own = ownKind;
    if (own == null) return;
    if (forgetRemembered) await preferences.write(rememberedKey, null);
    _usingRemembered = false;
    _asking = false;
    _reason = null;
    notifyListeners();
    await _use(own);
  }

  /// [kind] in words: the app's own service, this machine's running
  /// service, the remote service by its name and address.
  TomSecretsTextRef nameOf(TomSecretsServiceKind kind) {
    if (kind == TomSecretsServiceKind.inApp) {
      return (id: 'serviceChoice.names.ownMessage', params: const {});
    }
    if (kind == TomSecretsServiceKind.local) {
      return (id: 'serviceChoice.names.localMessage', params: const {});
    }
    final remote = remoteOf(kind);
    return remote == null
        ? (id: 'serviceChoice.names.remoteMessage', params: const {})
        : (
            id: 'serviceChoice.names.remoteNamedMessage',
            params: {'service': remote.service, 'address': remote.address},
          );
  }

  /// Keeps the choice from being remembered: the app asks at the next
  /// start.
  Future<void> forgetRemembered() async {
    await preferences.write(rememberedKey, null);
    notifyListeners();
  }

  /// Closes the choice without changing the service (Settings' "Change…"
  /// cancelled); only while a service is attached.
  void cancel() {
    if (connection.phase != TomSecretsConnectionPhase.attached) return;
    _asking = false;
    _reason = null;
    notifyListeners();
  }

  void _ask(TomSecretsTextRef? reason) {
    _asking = true;
    _reason = reason;
    notifyListeners();
  }

  Future<void> _use(TomSecretsServiceKind kind) async {
    final changed = kind != switching.kind;
    switching.select(kind);
    await _record(kind);
    if (changed) await connection.disconnect();
    await connection.connect();
  }

  Future<void> _record(TomSecretsServiceKind kind, {String? words}) async {
    final known = history;
    final before = known.where((s) => s.kind == kind).firstOrNull;
    final entry = TomSecretsUsedService(
      kind: kind,
      lastUsed: _clock(),
      words: words ?? before?.words,
    );
    await preferences.write(
      historyKey,
      jsonEncode([
        entry.toJson(),
        for (final s in known)
          if (s.kind != kind) s.toJson(),
      ]),
    );
  }

  // A remembered service that does not come up brings the choice back,
  // with the reason; the words of an attached service go into the
  // history.
  void _followConnection() {
    final phase = connection.phase;
    if (phase == TomSecretsConnectionPhase.attached) {
      final words = connection.identityWords;
      if (words != null) {
        final known = history.where((s) => s.kind == current).firstOrNull;
        if (known?.words != words) {
          unawaited(_record(current, words: words));
        }
      }
      return;
    }
    if (!_usingRemembered || _asking) return;
    const failed = {
      TomSecretsConnectionPhase.cannotStart,
      TomSecretsConnectionPhase.startFailed,
      TomSecretsConnectionPhase.untrusted,
      TomSecretsConnectionPhase.keyChanged,
    };
    if (!failed.contains(phase)) return;
    _usingRemembered = false;
    final message = connection.message;
    _ask(
      message != null
          ? tomSecretsLiteral(message)
          : (id: 'serviceChoice.choice.noAnswerMessage', params: const {}),
    );
  }

  @override
  void dispose() {
    connection.removeListener(_followConnection);
    super.dispose();
  }
}

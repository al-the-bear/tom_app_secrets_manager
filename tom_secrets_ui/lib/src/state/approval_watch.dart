// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The approval watch in the app (protocol.md 7.5): the requests the paired
/// servers this device approves for publish beside the primary vault while
/// they wait with an approval code, polled while the watch is on and the
/// service is unlocked, and answered here. A server's answer arrives at its
/// next fetch of the primary; nothing is typed on the server.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../ports/desktop_ports.dart';
import 'service_connection.dart';
import 'text_ref.dart';

/// The device preference keys of the watch.
abstract final class TomSecretsApprovalWatchKeys {
  /// Whether the watch is on (`true`), kept across starts.
  static const on = 'approvalWatch.on';
}

/// A request a server published, as the watch shows it.
final class TomSecretsWatchedRequest {
  const TomSecretsWatchedRequest._(this.host, this.wire, this.group);

  /// From an item of `watchedApprovals.requests`, or null when malformed;
  /// [group] the server group [host] is a member of.
  static TomSecretsWatchedRequest? of(
    String host,
    Map<String, Object?> wire, {
    String? group,
  }) {
    if (wire['approvalId'] is! String || wire['identity'] is! Map) return null;
    return TomSecretsWatchedRequest._(host, wire, group);
  }

  /// The server it waits on.
  final String host;

  /// The server group [host] is a member of (protocol.md 6.28), or null:
  /// a lasting answer may then hold for every member.
  final String? group;

  /// The request as published (protocol.md 7.5).
  final Map<String, Object?> wire;

  /// Its approval id on [host].
  String get approvalId => wire['approvalId']! as String;

  /// Its approval code.
  String get code => '${wire['approvalCode'] ?? ''}';

  Map<String, Object?> get _identity =>
      (wire['identity']! as Map).cast<String, Object?>();

  /// The program asking: the script with its interpreter, else the
  /// executable (data, also the key the Clients screen groups by).
  String get executable {
    final i = _identity;
    return i['script'] != null
        ? '${i['interpreter'] ?? i['exe']} ${i['script']}'
        : '${i['exe']}';
  }

  /// The command a `tsm run` starts, or null.
  String? get command => _identity['command'] as String?;

  /// The program asking as the screens say it: [executable], with the
  /// [command] a `tsm run` starts (the section `approvalWatch`, shown by
  /// the Clients screen and the notification). A reference compares by
  /// identity: group by [executable] and [command].
  TomSecretsTextRef get programText => tomSecretsRef(
    'approvalWatch.programMessage',
    params: {'program': executable, 'command': command},
  );

  /// The first 12 hex digits of the program's SHA-256 (its script's for
  /// an interpreter), or null.
  String? get hash {
    final h = '${_identity['scriptHash'] ?? _identity['exeHash'] ?? ''}';
    return h.length < 12 ? null : h.substring(0, 12);
  }

  /// Who started the program, or null.
  String? get parent {
    final p = (_identity['parent'] as Map?)?.cast<String, Object?>();
    return (p?['script'] ?? p?['exe']) as String?;
  }

  /// The systemd system unit the program runs in (Linux), or null.
  String? get unit => _identity['unit'] as String?;

  /// The references asked for.
  List<String> get refs => [
    for (final r in (wire['refs'] as List?) ?? const []) '$r',
  ];

  /// Since and until when it waits.
  DateTime? get since => DateTime.tryParse('${wire['since']}')?.toLocal();

  /// When its code expires.
  DateTime? get expires => DateTime.tryParse('${wire['expires']}')?.toLocal();
}

/// The watch over [connection], its switch kept in [preferences]; a new
/// request is notified through [notifier] while [window] is hidden.
final class TomSecretsApprovalWatch extends ChangeNotifier {
  /// The watch; [interval] between polls (15 seconds). Its notifications
  /// read the section `notifications` with [texts], by default a
  /// [TomTexts] of the scope it is constructed in (the app's).
  TomSecretsApprovalWatch({
    required this.connection,
    required this.preferences,
    this.notifier,
    this.window,
    this.interval = const Duration(seconds: 15),
    TomTexts? texts,
  }) : texts = texts ?? TomTexts();

  /// The texts of its notifications.
  final TomTexts texts;

  /// The connection to this device's service.
  final TomSecretsServiceConnection connection;

  /// Where the switch is kept.
  final TomSecretsPreferences preferences;

  /// System notifications, or null.
  final TomSecretsNotifier? notifier;

  /// The window, or null.
  final TomSecretsWindowHost? window;

  /// The time between polls.
  final Duration interval;

  Timer? _timer;
  bool _started = false;
  bool _polling = false;
  bool _disposed = false;
  final Map<String, List<TomSecretsWatchedRequest>> _requests = {};
  final Set<String> _seen = {};
  final Set<String> _unseen = {};
  Map<String, String> _errors = const {};

  /// Follows the connection: polls while the watch is on and the service
  /// is unlocked.
  void start() {
    if (_started) return;
    _started = true;
    connection.addListener(_follow);
    _follow();
  }

  /// Whether the watch is on.
  bool get watching =>
      preferences.read(TomSecretsApprovalWatchKeys.on) == 'true';

  /// Turns the watch on or off.
  Future<void> setWatching(bool on) async {
    await preferences.write(TomSecretsApprovalWatchKeys.on, on ? 'true' : null);
    if (!on) _clear();
    _follow();
    notifyListeners();
  }

  /// The requests waiting on the servers, by server.
  Map<String, List<TomSecretsWatchedRequest>> get requests =>
      Map.unmodifiable(_requests);

  /// How many requests appeared since the list was last looked at.
  int get unseen => _unseen.length;

  /// What could not be read, by server (a file it did not sign, ...).
  Map<String, String> get errors => _errors;

  /// The user looked at the list.
  void markSeen() {
    if (_unseen.isEmpty) return;
    _unseen.clear();
    notifyListeners();
  }

  bool get _active =>
      watching &&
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
      _clear();
      notifyListeners();
    }
  }

  void _clear() {
    _requests.clear();
    _unseen.clear();
    _errors = const {};
  }

  /// Reads every paired server's published requests once.
  Future<void> poll() async {
    if (_polling || !_active) return;
    _polling = true;
    try {
      final hosts = await _hosts();
      final found = <String, List<TomSecretsWatchedRequest>>{};
      final errors = <String, String>{};
      for (final MapEntry(key: host, value: group) in hosts.entries) {
        try {
          final answer = await connection.request('approvals.watch', {
            'host': host,
          });
          final list = [
            for (final r in (answer['requests'] as List?) ?? const [])
              ?TomSecretsWatchedRequest.of(
                host,
                (r as Map).cast<String, Object?>(),
                group: group,
              ),
          ];
          if (list.isNotEmpty) found[host] = list;
        } on TomSecretsAdminException catch (e) {
          // A device this one does not approve for is no server to watch.
          if (e.kind == 'not_found') continue;
          errors[host] =
              '${e.kind}'
              '${e.details['reason'] == null ? '' : ' (${e.details['reason']})'}';
        }
      }
      if (_disposed || !_active) return;
      final fresh = [
        for (final list in found.values)
          for (final r in list)
            if (_seen.add('${r.host}/${r.approvalId}')) r,
      ];
      final current = {
        for (final list in found.values)
          for (final r in list) '${r.host}/${r.approvalId}',
      };
      _unseen
        ..addAll([for (final r in fresh) '${r.host}/${r.approvalId}'])
        ..retainWhere(current.contains);
      _requests
        ..clear()
        ..addAll(found);
      _errors = errors;
      notifyListeners();
      if (fresh.isNotEmpty) await _notify(fresh);
    } on Object {
      // A poll that fails (the service locked meanwhile) is tried again at
      // the next one.
    } finally {
      _polling = false;
    }
  }

  /// The paired devices to watch, each with its server group or null.
  Future<Map<String, String?>> _hosts() async {
    final answer = await connection.request('pair.list');
    final own = connection.deviceKey;
    return {
      for (final d in (answer['devices'] as List? ?? const []).cast<Map>())
        if (d['revoked'] == null &&
            d['device'] is String &&
            (own == null || d['outerKey'] != own))
          d['device']! as String: d['group'] as String?,
    };
  }

  Future<void> _notify(List<TomSecretsWatchedRequest> fresh) async {
    final n = notifier;
    if (n == null) return;
    final w = window;
    if (w != null && await w.isVisible()) return;
    final hosts = {for (final r in fresh) r.host};
    await n.notify(
      title: texts.count('notifications.serverWaitsTitleMessage', fresh.length),
      body: fresh.length == 1
          ? texts.count(
              'notifications.serverAsksMessage',
              fresh.single.refs.length,
              params: {
                'program': tomSecretsText(fresh.single.programText, texts),
                'host': fresh.single.host,
              },
            )
          : texts.text(
              'notifications.serversWaitMessage.text',
              params: {'hosts': hosts.toList()},
            ),
      onClick: w == null ? null : () => unawaited(w.show()),
    );
  }

  /// Answers [request]: [decision] (`once`, `always`, `confirm`, `folder`,
  /// `never`), [secret] (`ref`, `store`, `all`), [folder] for a folder
  /// decision, [pinned] (the program's file as it is now), [forGroup] a
  /// lasting grant for every member of the request's server group (pinned
  /// by hash, protocol.md 6.28). The server takes it at its next fetch.
  Future<void> answer(
    TomSecretsWatchedRequest request, {
    required String decision,
    String secret = 'ref',
    String? folder,
    bool pinned = true,
    bool unitPinned = true,
    bool forGroup = false,
  }) async {
    final lasting = decision != 'once' && decision != 'never';
    await connection.request('approvals.watch.answer', {
      'host': request.host,
      'approvalId': request.approvalId,
      'decision': decision,
      'secret': secret,
      'folder': ?folder,
      if (lasting) 'pin': pinned ? 'hash' : 'off',
      // Only inside the systemd unit the program was measured in
      // (protocol.md 7.3); the service ignores it where it names none.
      if (lasting && unitPinned) 'unit': true,
      if (lasting && forGroup && request.group != null) 'forGroup': true,
    });
    final list = _requests[request.host];
    list?.removeWhere((r) => r.approvalId == request.approvalId);
    if (list != null && list.isEmpty) _requests.remove(request.host);
    _unseen.remove('${request.host}/${request.approvalId}');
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

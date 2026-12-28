// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The giving side of a pairing in the app (part-sharing, part-app Pairing
/// screen): the pairing window on this machine's LAN and VPN addresses with
/// its code, the bundle the user chooses once the other device proved the
/// code (the vaults with their keys, the shared configuration, tokens pasted
/// for that device), and what the service keeps afterwards (`pair.record`);
/// the device records (`pair.list`, `pair.revoke`). With a relay chosen
/// (part-relay), the window also waits there under the code's number — the
/// LAN and the VPN first, the relay for a machine that reaches neither —
/// and the QR code names it; a relay that fails is said, never replaced by
/// another silently.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/pairing_discovery.dart';
import 'control_location.dart';
import 'pairing_invitation.dart';
import 'relay_settings.dart';
import 'server_token.dart';
import 'service_connection.dart';
import 'relay_failure_text.dart';
import 'text_ref.dart';

/// Where a pairing stands.
enum TomSecretsPairingStage {
  /// No window is open.
  idle,

  /// The window is open and shows the code.
  waiting,

  /// The other device proved the code: the user chooses what it gets.
  choosing,

  /// The bundle is on its way.
  sending,

  /// The pairing ended with the device paired.
  paired,

  /// The pairing ended without it (wrong code, closed, declined, failed).
  failed,
}

/// A vault the bundle may carry, with its keys (from `vaultKeys`).
final class TomSecretsPairingChoice {
  TomSecretsPairingChoice._(this.vault);

  /// The vault and its keys.
  final TomSecretsPairingVault vault;

  /// Whether it goes into the bundle.
  bool chosen = true;

  /// The ids of its keys: the key file's hash, the repository key's id.
  List<String> get keyIds => [
    if (vault.keyFile != null) TomSecretsKeyFile.parse(vault.keyFile!).hash,
    if (vault.repositoryKey != null)
      TomSecretsRepositoryKey.fromBase64(vault.repositoryKey!).keyIdHex,
  ];

  /// Its `github:` repository (`owner/name`), or null.
  String? get repository {
    final parsed = TomSecretsVaultLocator.parse(vault.locator);
    return parsed is TomSecretsGitHubLocator ? parsed.repositorySlug : null;
  }
}

/// The giving side of a pairing, over [connection].
class TomSecretsPairingModel extends ChangeNotifier {
  /// A model over [connection]; [addresses] gives the addresses the window
  /// listens on (default this machine's LAN and VPN addresses), and
  /// [allowLoopback] lets it listen on loopback (tests only).
  TomSecretsPairingModel(
    this.connection, {
    Future<List<InternetAddress>> Function()? addresses,
    this.allowLoopback = false,
    this.window = tomSecretsPairingWindow,
    this.discovery,
    TomSecretsRelay Function(
      TomSecretsRelayId id,
      List<(String, String)> stores,
      String device,
    )?
    relayFor,
  }) : _addresses = addresses ?? tomSecretsPairingAddresses,
       _relayFor =
           relayFor ??
           ((id, stores, device) => tomSecretsAppRelay(
             id,
             connection,
             stores: stores,
             device: device,
           )) {
    // A host's audit alert came or cleared (protocol.md 7.7): the lines
    // follow.
    _alerts = connection.events.listen((e) {
      if (e['op'] == 'audit_alert' && !_disposed) unawaited(_reloadAlerts());
      // A host sent a new key file or store state (protocol.md 9.7).
      if (e['op'] == 'host_state' && !_disposed) {
        unawaited(_reloadHostStates());
      }
      // The device records live in the primary (protocol.md 9.8): the
      // service answers none while it does not hold its copy yet (an unlock
      // still fetching it, a refresh that has not reached it). Once the
      // list was read, it follows the unlock and every change of a store
      // of this realm, so it fills when the primary arrives.
      if (const {
            'unlocked',
            'store_changed',
            'store_state',
          }.contains(e['op']) &&
          (e['realm'] as String? ?? connection.defaultRealmName) ==
              (realm ?? connection.defaultRealmName)) {
        _followDevices();
      }
    });
  }

  /// Whether [loadDevices] ran once: only then are the records followed.
  bool _devicesRead = false;
  Timer? _devicesFollow;

  /// Reads the records again shortly (a burst of events reads them once).
  void _followDevices() {
    if (_disposed || !_devicesRead) return;
    _devicesFollow?.cancel();
    _devicesFollow = Timer(const Duration(milliseconds: 200), () async {
      if (_disposed) return;
      try {
        await loadDevices();
      } on TomSecretsAdminException {
        // Locked meanwhile: the next unlock reads them.
      }
    });
  }

  /// The Pairing screen's reload: the service refreshes its stores first
  /// (`reload`, the primary included: the records come from its copy),
  /// then the records are read again. A store that cannot be reached or
  /// refuses its credentials still lets the list be read from the copy
  /// held.
  Future<void> reloadDevices() async {
    try {
      await _request('reload');
    } on TomSecretsAdminException catch (e) {
      if (e.kind != 'offline' && e.kind != 'token_expired') rethrow;
    }
    await loadDevices();
  }

  StreamSubscription<Map<String, Object?>>? _alerts;

  Future<void> _reloadAlerts() async {
    try {
      final audit = await _request('audit.hosts');
      final hosts = (audit['hosts'] as List? ?? const []).cast<Map>();
      _auditAlerts = {
        for (final h in hosts)
          if (h['alert'] case final Map<dynamic, dynamic> alert)
            '${h['host']}': '${alert['message']}',
      };
      // A member of a server group replaced as cattle (protocol.md 6.28):
      // which member took its place, and which one a new member replaced.
      _replacement = {
        for (final h in hosts)
          if (h['replacedBy'] != null || h['replaces'] != null)
            '${h['host']}': (
              replacedBy: h['replacedBy'] as String?,
              replaces: h['replaces'] as String?,
            ),
      };
      _hardening = {
        for (final h in hosts)
          if (h['hardening'] case final List<dynamic> warnings
              when warnings.isNotEmpty)
            '${h['host']}': [for (final w in warnings) '$w'],
      };
      if (!_disposed) notifyListeners();
    } on TomSecretsAdminException {
      // Locked meanwhile: the next load reads them.
    }
  }

  final TomSecretsRelay Function(
    TomSecretsRelayId id,
    List<(String, String)> stores,
    String device,
  )
  _relayFor;

  /// The relay the next window also waits on (the default relay for
  /// pairing, or the one chosen on the Pairing screen); null: the LAN and
  /// the VPN only.
  TomSecretsRelayId? pairingRelay;

  TomSecretsRelayId? _relay;
  TomSecretsTextRef? _relayFailure;

  /// The relay the open window also waits on, or null.
  TomSecretsRelayId? get relay => _relay;

  /// Why the relay is not used (it could not host, or failed before anyone
  /// came; the window stays open on the LAN), or null.
  TomSecretsTextRef? get relayProblem {
    if (_relayFailure != null) return _relayFailure;
    final error = _window?.relayError;
    if (error == null) return null;
    return error is TomSecretsRelayException
        ? tomSecretsRef(
            'pairing.window.relayFailedMessage',
            params: {
              'relay': error.relay,
              'message': tomSecretsRelayFailureText(error),
            },
          )
        : tomSecretsRef(
            'pairing.window.relayErrorMessage',
            params: {'error': '$error'},
          );
  }

  /// mDNS for announcing the window on the LAN, or null.
  final TomSecretsPairingDiscovery? discovery;

  TomSecretsPairingAdvertising? _advertising;

  /// Whether the open window is announced on the LAN (`_tsm-pair._tcp`), so
  /// the other machine finds it by the code's number.
  bool get announced => _advertising != null;

  /// The admin connection.
  final TomSecretsServiceConnection connection;

  /// **[D]** The realm the pairing window gives and the devices are listed
  /// of (protocol.md 6.15): its local name, null for the device's default
  /// realm. Every request of the model names it, so a bundle carries that
  /// realm's vaults and keys only.
  String? realm;

  /// **[D]** Whether a device paired into a realm on a tsm server becomes a
  /// client admin too (protocol.md 9.8): it may then create realms within
  /// the client's policy. Off by default; the giver chooses it.
  bool storeAdmin = false;

  Future<Map<String, Object?>> _request(
    String op, [
    Map<String, Object?> args = const {},
  ]) => connection.request(op, {...args, 'realm': ?realm});

  final Future<List<InternetAddress>> Function() _addresses;

  /// Whether the window may listen on loopback (tests only).
  final bool allowLoopback;

  /// How long the window stays open.
  final Duration window;

  TomSecretsPairingStage _stage = TomSecretsPairingStage.idle;
  TomSecretsPairingWindow? _window;
  TomSecretsPairingCode? _code;
  DateTime? _closesAt;
  Timer? _tick;
  String? _receiver;
  TomSecretsTextRef? _message;
  List<TomSecretsPairingChoice> _choices = const [];
  String? _configYaml;
  bool includeConfig = true;
  final Map<String, String> tokens = {};
  Completer<TomSecretsPairingBundle?>? _decision;
  TomSecretsPairingPeerKeys? _identity;
  Map<String, int> _vaultVersions = const {};
  List<TomSecretsDeviceRecord> _devices = const [];

  /// Where the pairing stands.
  TomSecretsPairingStage get stage => _stage;

  /// The code the window shows.
  TomSecretsPairingCode? get code => _code;

  /// The addresses and port the window listens on (`address:port`).
  List<String> get listening => [
    if (_window != null)
      for (final a in _window!.addresses)
        a.type == InternetAddressType.IPv6
            ? '[${a.address}]:${_window!.port}'
            : '${a.address}:${_window!.port}',
  ];

  /// The port the window listens on, or null.
  int? get port => _window?.port;

  /// The open window as its QR code tells it (DP-56, part-relay), or null.
  TomSecretsPairingInvitation? get invitation {
    final window = _window;
    final code = _code;
    final relay = window?.relayError == null ? _relay : null;
    if (window == null ||
        code == null ||
        (window.addresses.isEmpty && relay == null)) {
      return null;
    }
    return TomSecretsPairingInvitation(
      addresses: [for (final a in window.addresses) a.address],
      port: window.port,
      code: code,
      relay: relay,
      // [D] The realm it gives (protocol.md 9.8), and its tsm server.
      realm: _identity?.realmName,
      server: _identity?.serverRealm?.address,
      client: _identity?.serverRealm?.client,
    );
  }

  /// The time left before the window closes.
  Duration get remaining {
    final at = _closesAt;
    if (at == null) return Duration.zero;
    final left = at.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// The receiving device's name, once it proved the code.
  String? get receiver => _receiver;

  bool _receiverServer = false;
  List<String> _serverGroups = const [];
  String? _serverGroup;
  String? _groupKeyFile;

  /// Whether the device that proved the code pairs as a server in server
  /// mode (protocol.md 9.8): it gets its key file with the vaults ticked,
  /// never the primary vault.
  bool get receiverIsServer => _receiverServer;

  TomSecretsControlChoice? _serverControl;

  ({String token, bool allowWrite})? _serverToken;

  /// The server's own token chosen and checked while it pairs (protocol.md
  /// 6.14), or null.
  ({String token, bool allowWrite})? get serverToken => _serverToken;

  /// Keeps the checked [token] for the server being paired.
  void chooseServerToken(String token, {required bool allowWrite}) {
    _serverToken = (token: token, allowWrite: allowWrite);
    notifyListeners();
  }

  /// The server groups this device keeps (`groups.list`), for a server
  /// being paired to join (E1, protocol.md 6.28).
  List<String> get serverGroups => _serverGroups;

  /// The group the server being paired joins, or null.
  String? get serverGroup => _serverGroup;

  /// Chooses the group [group] (null: none) for the server being paired:
  /// its key file is then the group's (`group.bundle`'s `keyFile`), its
  /// vaults the group's, and it reads with the tokens pasted here.
  Future<void> chooseServerGroup(String? group) async {
    if (group == null) {
      _serverGroup = null;
      _groupKeyFile = null;
      notifyListeners();
      return;
    }
    final answer = await _request('group.bundle', {'group': group});
    _serverGroup = group;
    _groupKeyFile = '${(answer['bundle']! as Map)['keyFile']}';
    for (final c in _choices) {
      c.chosen = false;
    }
    notifyListeners();
  }

  /// Reads the groups a server being paired may join.
  Future<void> _loadServerGroups() async {
    try {
      final answer = await _request('groups.list');
      _serverGroups = [
        for (final g in (answer['groups'] as List? ?? const []).cast<Map>())
          '${g['group']}',
      ];
    } on TomSecretsAdminException {
      _serverGroups = const [];
    }
  }

  /// The repositories the server being paired reads (its ticked vaults'
  /// and its control location's): what its own token must reach. A group
  /// member has none of its own: it reads with the tokens pasted.
  List<String> get serverTokenRepositories => _serverGroup != null
      ? const []
      : tomSecretsServerTokenRepositories([
          for (final c in _choices)
            if (c.chosen && !c.vault.primary) c.vault.locator,
        ], control: _serverControl?.control);

  /// The control location chosen for a server being paired (protocol.md
  /// 6.14), or null before the user chose one: a server is paired only
  /// with one, never beside the primary (L0).
  TomSecretsControlChoice? get serverControl => _serverControl;

  /// Chooses the control location [choice] for the server being paired.
  void chooseServerControl(TomSecretsControlChoice choice) {
    _serverControl = choice;
    notifyListeners();
  }

  /// The `github:` repositories of the primary's listed vaults (its own
  /// excluded): where a server's control location may go.
  List<String> get vaultRepositories => tomSecretsVaultRepositories([
    for (final c in _choices)
      if (!c.vault.primary) c.vault.locator,
  ]);

  /// The server's key file in its control location:
  /// `<control>/hosts/<receiver>.tsmx`; null before a server proved the
  /// code or before its control location was chosen.
  String? get serverKeyFile {
    if (_receiverServer && _serverGroup != null) return _groupKeyFile;
    final receiver = _receiver;
    final control = _serverControl?.control;
    if (!_receiverServer || receiver == null || control == null) return null;
    return tomSecretsControlKeyFileLocator(control, receiver);
  }

  /// The last result or failure, for the user.
  TomSecretsTextRef? get message => _message;

  /// The vaults the bundle may carry, the primary first.
  List<TomSecretsPairingChoice> get choices => _choices;

  /// The shared configuration, or null when the primary has none.
  String? get configYaml => _configYaml;

  /// The `github:` repositories of the vaults chosen (a token may be pasted
  /// for each).
  List<String> get repositories => {
    for (final c in _choices)
      if (c.chosen) ?c.repository,
    // A server reads its key file from the primary's repository.
    if (serverKeyFile case final keyFile?)
      if (TomSecretsVaultLocator.parse(keyFile) case TomSecretsGitHubLocator(
        :final repositorySlug,
      ))
        repositorySlug,
  }.toList()..sort();

  /// The device records.
  List<TomSecretsDeviceRecord> get devices => _devices;

  /// Reads the device records (`pair.list`), and for each server in server
  /// mode the vaults its key file gives it (`host.keys.get`).
  Future<void> loadDevices() async {
    _devicesRead = true;
    final answer = await _request('pair.list');
    final listed = (answer['devices'] as List? ?? const []).cast<Map>();
    _devices = [
      for (final d in listed) _deviceRecord(d.cast<String, Object?>()),
    ];
    _profiles = {
      for (final d in listed)
        '${d['device']}': '${d['profile'] ?? 'production'}',
    };
    final servers = <String, TomSecretsServerVaults>{};
    for (final d in _devices) {
      if (!d.serverMode || d.isRevoked) continue;
      try {
        servers[d.device] = await serverVaults(d.device);
      } on TomSecretsAdminException {
        // Not one of its approvers, or its key file not readable here.
      }
    }
    _serverVaults = servers;
    // The hosts' audit chains this device holds (protocol.md 7.7): their
    // alerts mark the lines red.
    await _reloadAlerts();
    await _reloadHostStates();
    notifyListeners();
  }

  /// Reads the key file and store states the hosts sent over their approval
  /// links (`hosts.state`, protocol.md 9.7).
  Future<void> _reloadHostStates() async {
    try {
      final answer = await _request('hosts.state');
      _hostStates = {
        for (final h in (answer['hosts'] as List? ?? const []).cast<Map>())
          '${h['host']}': TomSecretsHostState.fromJson(
            h.cast<String, Object?>(),
          ),
      };
      if (!_disposed) notifyListeners();
    } on TomSecretsAdminException {
      // Locked meanwhile, or a service before hosts.state: no lines.
    }
  }

  Map<String, String> _auditAlerts = const {};

  Map<String, TomSecretsHostState> _hostStates = const {};

  /// The key file and store states each host this device approves for last
  /// sent over its approval link (protocol.md 9.7), by device.
  Map<String, TomSecretsHostState> get hostStates => _hostStates;

  /// The audit alert of each host this device approves for (protocol.md
  /// 7.7), by device: "the audit of `<host>` is … behind", "… was changed
  /// or cut".
  Map<String, String> get auditAlerts => _auditAlerts;

  Map<String, ({String? replacedBy, String? replaces})> _replacement = const {};

  /// **[D]** The server group members replaced as cattle (protocol.md
  /// 6.28), by device: the member that took a gone member's place
  /// (`replacedBy`, in place of an audit lag alert), and the member a new
  /// one replaced (`replaces`).
  Map<String, ({String? replacedBy, String? replaces})> get replacements =>
      _replacement;

  Map<String, List<String>> _hardening = const {};

  /// What each server lacked at its last unlock (tsm_vuln28, its audit's
  /// `hardening` record), by device: `memory_lock`, `swap`, and on a
  /// development profile `core_dumps`, `attach`.
  Map<String, List<String>> get hardeningWarnings => _hardening;

  Map<String, TomSecretsServerVaults> _serverVaults = const {};

  Map<String, String> _profiles = const {};

  /// Each paired device's security profile as its signed statement verifies
  /// (protocol.md 6.12): `production`, `dev-server`, `dev-workstation`.
  String profileOf(String device) => _profiles[device] ?? 'production';

  /// Sets [device]'s security profile (`device.profile`): a development
  /// profile with the master [password] typed again, `production` without.
  /// Throws `TomSecretsAdminException` (reason `password_needed`,
  /// `bad_password`, `device`).
  Future<void> setProfile(
    String device,
    String profile, {
    String? password,
  }) async {
    final fields = {'device': device, 'profile': profile};
    if (password == null) {
      await _request('device.profile', fields);
    } else {
      await connection.requestSealed(
        'device.profile',
        fields: {...fields, 'realm': ?realm},
        sealed: {'password': utf8.encode(password)},
      );
    }
    await loadDevices();
  }

  /// The vaults of each server in server mode this device approves for, by
  /// device, as its key file holds them (protocol.md 6.10).
  Map<String, TomSecretsServerVaults> get serversVaults => _serverVaults;

  /// The vaults the key file of the server [host] gives it, and the ones
  /// of the primary's list it may be given (`host.keys.get`).
  Future<TomSecretsServerVaults> serverVaults(String host) async {
    final answer = await _request('host.keys.get', {'host': host});
    List<String> names(Object? list) => [
      for (final v in (list as List? ?? const []).cast<Map>()) '${v['name']}',
    ];
    final server = (answer['server'] as Map?) ?? const {};
    final token = server['token'] as Map?;
    return TomSecretsServerVaults(
      tokenRepositories: token == null
          ? null
          : [
              for (final r in (token['repositories'] as List? ?? const []))
                '$r',
            ],
      tokenExpires: DateTime.tryParse('${token?['expires']}'),
      served: names(answer['vaults']),
      available: names(answer['available']),
      version: answer['version'] as int?,
      readOnly: server['readOnly'] == true,
      relays: [for (final r in (server['relays'] as List? ?? const [])) '$r'],
    );
  }

  /// The paired device [host], paired before server mode, becomes a server
  /// in server mode serving the vaults [names] (`host.serverMode`): its key
  /// file written by this device, its grants moved into it. Answers the key
  /// file's locator; the server then switches itself (`tsm server switch`).
  Future<String> makeServer(
    String host,
    List<String> names, {
    TomSecretsControlChoice? control,
  }) async {
    await _keepControlToken(control);
    final answer = await _request('host.serverMode', {
      'host': host,
      'vaults': names,
      if (control != null) ...{
        'control': control.control,
        'layout': control.layout.wireName,
      },
    });
    await loadDevices();
    return '${answer['hostKeys']}';
  }

  /// Records the acknowledgement [ack] of the server [host]'s admin-breach
  /// warning in its device record (`host.adminRisk`, protocol.md 6.11).
  Future<void> acknowledgeAdminRisk(
    String host,
    Map<String, Object?> ack,
  ) async {
    await _request('host.adminRisk', {'host': host, 'adminRisk': ack});
    await loadDevices();
  }

  /// The acknowledgement of the admin-breach warning given for the server
  /// being paired ("This is a server"), recorded once it paired.
  Map<String, Object?>? serverAdminRisk;

  /// Moves the server [host]'s control files to [choice]
  /// (`host.control.move`, protocol.md 6.14): the key file written there,
  /// the old one left as a pointer the server follows, deleted once it
  /// reported the new place. Answers the key file's new version.
  Future<int> moveControl(String host, TomSecretsControlChoice choice) async {
    await _keepControlToken(choice);
    final answer = await _request('host.control.move', {
      'host': host,
      'control': choice.control,
      'layout': choice.layout.wireName,
    });
    await loadDevices();
    return answer['version'] as int? ?? 0;
  }

  Future<void> _keepControlToken(TomSecretsControlChoice? choice) =>
      tomSecretsKeepControlToken(connection, choice);

  /// Cuts the history of the primary's repository [repository] (`compact`
  /// with a retention of 0), so the files a moved server left there are no
  /// longer in it (protocol.md 6.14).
  Future<void> compactPrimary(String repository) async {
    await _request('compact', {'repository': repository, 'retentionDays': 0});
  }

  /// The device record of [host], or null.
  TomSecretsDeviceRecord? deviceRecord(String host) =>
      _devices.where((d) => d.device == host).firstOrNull;

  /// The server [host] writes to no repository when [readOnly], sending its
  /// waiting requests and audit through [relays] (protocol.md 6.14,
  /// `host.keys.set`).
  Future<void> setServerReadOnly(
    String host, {
    required bool readOnly,
    required List<String> relays,
  }) async {
    await _request('host.keys.set', {
      'host': host,
      'readOnly': readOnly,
      'relays': relays,
    });
    await loadDevices();
  }

  /// The server [host] serves the vaults [names] from now on: its key file
  /// written by this device (`host.keys.set`).
  Future<void> setServerVaults(String host, List<String> names) async {
    await _request('host.keys.set', {'host': host, 'vaults': names});
    await loadDevices();
  }

  // The record as `pair.list` carries it, its addresses and labels too.
  static TomSecretsDeviceRecord _deviceRecord(Map<String, Object?> m) =>
      TomSecretsDeviceRecord.fromJson(m);

  /// **[C]** Prepares the device change [action] of [device]
  /// (`device.change`): `revoke`, `slot` (its slot public key [outerKey],
  /// set by hand), or `forget` a revoked device.
  /// Another trusted device approves it over the approval link, or, where
  /// there is none, [password] (the master password) does. Answers `done`,
  /// or `pending` with the devices that may approve it (the outcome comes
  /// as a `device_change` event,
  /// [TomSecretsServiceConnection.deviceChangeOutcomes]). Throws
  /// `TomSecretsAdminException`: reason `password_needed` when no other
  /// device approves and no password was given, `bad_password`.
  Future<({String state, List<String> approvers})> changeDevice(
    String action,
    String device, {
    String? password,
    String? outerKey,
  }) async {
    final fields = {'action': action, 'device': device, 'outerKey': ?outerKey};
    final answer = password == null
        ? await _request('device.change', fields)
        : await connection.requestSealed(
            'device.change',
            fields: {...fields, 'realm': ?realm},
            sealed: {'password': utf8.encode(password)},
          );
    final state = answer['state'] as String? ?? 'pending';
    if (state == 'done') await loadDevices();
    return (
      state: state,
      approvers: [
        for (final a in (answer['approvers'] as List? ?? const [])) '$a',
      ],
    );
  }

  /// **[C]** "This device was compromised" (`device.compromised`,
  /// protocol.md 6.13): [device] revoked at once with its grants, approval
  /// links and waiting requests, the report of what it served and could
  /// reach, and, with [rotate] and [mark], the guided rotation of those
  /// vaults and the served secrets tagged `rotate`. [password] is the
  /// master password, typed again. Answers the report and its Markdown;
  /// `pending` while another device's approval waits (the rest as
  /// [TomSecretsServiceConnection.compromiseOutcomes]). Throws
  /// `TomSecretsAdminException` (reason `bad_password`, ...).
  Future<({TomSecretsCompromiseReport report, String markdown})>
  declareCompromised(
    String device, {
    required String password,
    bool rotate = true,
    bool mark = true,
  }) async {
    final answer = await connection.requestSealed(
      'device.compromised',
      fields: {
        'device': device,
        'rotate': rotate,
        'mark': mark,
        'realm': ?realm,
      },
      sealed: {'password': utf8.encode(password)},
    );
    await loadDevices();
    return (
      report: TomSecretsCompromiseReport.fromJson(
        (answer['report']! as Map).cast(),
      ),
      markdown: '${answer['markdown'] ?? ''}',
    );
  }

  /// Opens the pairing window: the vaults and their keys read
  /// (`vaultKeys`), this device's keys (`pair.identity`), a fresh code, the
  /// window on the addresses for [window]. Throws when no address can be
  /// listened on.
  Future<void> open() async {
    await close();
    _message = null;
    _receiver = null;
    tokens.clear();
    // A relay server chosen for the pairing is offered for the approval
    // link too (part-relay): the identity names it with a fresh link id.
    final linkRelay = pairingRelay?.kind == TomSecretsRelayKind.server
        ? pairingRelay!.text
        : null;
    final identity = await _request('pair.identity', {'relay': ?linkRelay});
    _identity = TomSecretsPairingPeerKeys.fromJson(identity);
    _vaultVersions = TomSecretsKnownVersions.fromJson(identity['vaultVersions'])
        .all;
    final device = identity['device']! as String;
    await _readChoices();
    final addresses = await _addresses();
    _relay = null;
    _relayFailure = null;
    TomSecretsPairingChannel? channel;
    final chosen = pairingRelay;
    if (chosen != null) {
      try {
        channel = await _relayFor(chosen, [
          for (final c in _choices) (c.vault.name, c.vault.locator),
        ], device).host();
        _relay = chosen;
      } on TomSecretsRelayException catch (e) {
        _relayFailure = tomSecretsRef(
          'pairing.window.relayCannotHostMessage',
          params: {'relay': e.relay, 'message': tomSecretsRelayFailureText(e)},
        );
      }
    }
    if (addresses.isEmpty && channel == null) {
      _fail(
        _relayFailure == null
            ? tomSecretsRef('pairing.window.noAddressMessage')
            : tomSecretsRef(
                'pairing.window.relayCannotHostNoAddressMessage',
                params: {'failure': _relayFailure},
              ),
      );
      return;
    }
    // Through a relay: three words, and a relay server's join ticket after
    // the number (the channel's nameplate), so a stranger who reaches the
    // relay neither gets onto the window nor guesses the code.
    final code = _code = channel == null
        ? TomSecretsPairingCode.generate()
        : TomSecretsPairingCode.relayed(channel.nameplate);
    final TomSecretsPairingWindow opened;
    try {
      opened = _window = await TomSecretsPairingWindow.open(
        addresses: addresses,
        allowLoopback: allowLoopback,
        code: code,
        device: device,
        bundleFor: _bundleFor,
        serverBundleFor: _serverBundleFor,
        window: window,
        relayChannel: channel,
      );
    } on Object {
      await channel?.close();
      rethrow;
    }
    _closesAt = DateTime.now().add(window);
    _stage = TomSecretsPairingStage.waiting;
    await _announce(opened, device, code);
    _tick = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
    notifyListeners();
    unawaited(_await(opened));
  }

  Future<void> _announce(
    TomSecretsPairingWindow opened,
    String device,
    TomSecretsPairingCode code,
  ) async {
    final d = discovery;
    if (d == null || opened.addresses.isEmpty) return;
    try {
      final advertising = await d.advertise(
        TomSecretsPairingAdvert(
          device: device,
          number: code.number,
          port: opened.port,
          addresses: [for (final a in opened.addresses) a.address],
        ),
      );
      if (_window == opened) {
        _advertising = advertising;
      } else {
        await advertising.stop();
      }
    } on Object {
      // Not announced: the other machine types the address shown.
    }
  }

  Future<void> _readChoices() async {
    final set = await _request('vaultKeys');
    final unserved = [
      for (final u in (set['unserved'] as List? ?? const []).cast<Map>())
        u['store'] as String,
    ];
    final all = unserved.isEmpty
        ? set
        : await _request('vaultKeys', {
            'stores': [
              for (final s in (set['stores'] as List).cast<Map>())
                s['store'] as String,
              ...unserved,
            ],
          });
    final stores = (all['stores'] as List? ?? const []).cast<Map>();
    final choices = <TomSecretsPairingChoice>[];
    for (final (i, s) in stores.indexed) {
      final keys = (s['keys'] as Map? ?? const {}).cast<String, Object?>();
      final keyFile = keys['keyFile'] as String?;
      choices.add(
        TomSecretsPairingChoice._(
          TomSecretsPairingVault(
            name: s['store'] as String,
            locator: s['location'] as String,
            primary: i == 0,
            keyFile: keyFile == null ? null : base64.decode(keyFile),
            repositoryKey: keys['outerKey'] as String?,
          ),
        ),
      );
    }
    _choices = choices;
  }

  /// The shared configuration the bundle may carry; set by the screen from
  /// the session (the primary's `tsm.config`, BP-43).
  set configYaml(String? yaml) {
    _configYaml = yaml;
    notifyListeners();
  }

  Future<TomSecretsPairingBundle?> _bundleFor(String receiver) {
    _receiverServer = false;
    _receiver = receiver;
    _stage = TomSecretsPairingStage.choosing;
    final decision = _decision = Completer();
    notifyListeners();
    return decision.future;
  }

  /// A server proved the code (protocol.md 9.8): the user chooses the
  /// vaults its key file gives it; the primary is never one of them.
  Future<TomSecretsPairingBundle?> _serverBundleFor(String receiver) {
    _receiverServer = true;
    _receiver = receiver;
    _serverGroup = null;
    _groupKeyFile = null;
    unawaited(_loadServerGroups().then((_) => notifyListeners()));
    for (final c in _choices) {
      if (c.vault.primary) c.chosen = false;
    }
    _stage = TomSecretsPairingStage.choosing;
    final decision = _decision = Completer();
    notifyListeners();
    return decision.future;
  }

  /// Ticks or unticks [choice]; a server never gets the primary.
  void toggle(TomSecretsPairingChoice choice, bool chosen) {
    if (_receiverServer && (choice.vault.primary || _serverGroup != null)) {
      return;
    }
    choice.chosen = chosen;
    notifyListeners();
  }

  /// Sends the bundle the user chose.
  void confirm() {
    final decision = _decision;
    final identity = _identity;
    if (decision == null || decision.isCompleted || identity == null) return;
    _stage = TomSecretsPairingStage.sending;
    notifyListeners();
    // A server gets its own token for every repository it reads (protocol
    // .md 6.14); another device the tokens pasted per repository.
    final own = _receiverServer ? _serverToken?.token : null;
    final tokensGiven = [
      for (final r in repositories)
        if (own != null)
          TomSecretsPairingToken(repository: r, token: own)
        else if ((tokens[r] ?? '').trim().isNotEmpty)
          TomSecretsPairingToken(repository: r, token: tokens[r]!.trim()),
    ];
    // A server's bundle: no vault, no key; its key file is written once it
    // paired, with the vaults ticked.
    if (_receiverServer) {
      // A server is paired with its control location chosen.
      if (serverKeyFile == null) {
        _stage = TomSecretsPairingStage.choosing;
        notifyListeners();
        return;
      }
      decision.complete(
        TomSecretsPairingBundle(
          vaults: const [],
          giverKeys: identity,
          hostKeys: serverKeyFile,
          tokens: tokensGiven,
        ),
      );
      return;
    }
    decision.complete(
      TomSecretsPairingBundle(
        vaults: [
          for (final c in _choices)
            if (c.chosen) c.vault,
        ],
        giverKeys: identity,
        configYaml: includeConfig ? _configYaml : null,
        // The versions this device has seen (protocol.md 6.8): of the
        // vaults sent only.
        vaultVersions: {
          for (final c in _choices)
            if (_vaultVersions[c.vault.locator] case final v? when c.chosen)
              c.vault.locator: v,
        },
        tokens: [
          for (final r in repositories)
            if ((tokens[r] ?? '').trim().isNotEmpty)
              TomSecretsPairingToken(repository: r, token: tokens[r]!.trim()),
        ],
      ),
    );
  }

  /// Declines the device: nothing is sent.
  void decline() {
    final decision = _decision;
    if (decision == null || decision.isCompleted) return;
    decision.complete(null);
  }

  Future<void> _await(TomSecretsPairingWindow opened) async {
    try {
      final given = await opened.result;
      if (_window != opened) return;
      try {
        await _record(given);
      } on Object catch (e) {
        _fail(
          tomSecretsRef(
            'pairing.outcome.notKeptMessage',
            params: {'error': '$e'},
          ),
        );
      }
    } on TomSecretsPairingException catch (e) {
      if (_window != opened) return;
      _fail(switch (e.failure) {
        TomSecretsPairingFailure.wrongCode => tomSecretsRef(
          'pairing.outcome.wrongCodeMessage',
        ),
        TomSecretsPairingFailure.declined => tomSecretsRef(
          'pairing.outcome.declinedMessage',
        ),
        TomSecretsPairingFailure.closed => tomSecretsRef(
          'pairing.outcome.closedMessage',
        ),
        TomSecretsPairingFailure.refused => tomSecretsRef(
          'pairing.outcome.refusedMessage',
          params: {'message': e.message},
        ),
        _ => tomSecretsRef(
          'pairing.outcome.failedMessage',
          params: {'message': e.message},
        ),
      });
    } on TomSecretsRelayException catch (e) {
      if (_window != opened) return;
      _fail(
        tomSecretsRef(
          'pairing.outcome.relayFailedMessage',
          params: {'relay': e.relay, 'message': tomSecretsRelayFailureText(e)},
        ),
      );
    } finally {
      if (_window == opened) await _stop();
    }
  }

  Future<void> _record(TomSecretsPairingGiven given) async {
    final keys = given.receiverKeys;
    final keyIds = [
      for (final c in _choices)
        if (c.chosen) ...c.keyIds,
    ];
    await _request('pair.record', {
      'device': given.receiver,
      'tokenKey': base64.encode(given.tokenKey),
      'host': {'linkKey': keys.linkKey.toJson(), 'address': ?keys.linkAddress},
      if (keys.approverKey != null)
        'approver': {
          'approverKey': keys.approverKey!.toJson(),
          'linkKey': keys.linkKey.toJson(),
        },
      // The receiving device's platform, as its done answer names it.
      'record': {
        // A server holds no vault's keys from the pairing: its key file.
        'keyIds': given.receiverServer ? const <String>[] : keyIds,
        if (given.receiverServer) 'serverMode': true,
        // A member of a server group (E1, protocol.md 6.28): the group's
        // key file and control location are its own.
        if (given.receiverServer && _serverGroup != null)
          'group': _serverGroup
        // Its control location (protocol.md 6.14).
        else if (given.receiverServer && _serverControl != null) ...{
          'control': _serverControl!.control,
          'layout': _serverControl!.layout.wireName,
        },
        'platform': ?given.receiverPlatform,
        // The identity key of the service that device will run.
        'serviceKey': ?keys.serviceKey,
        // [C] Its slot key: format-2 vaults get a slot for it.
        'slotKey': ?keys.slotKey,
      },
      // [D] A realm on a tsm server (protocol.md 9.8): its own store keys go
      // into the realm's device lists, the admin list when chosen.
      if (keys.storeKeys case final store?)
        'store': {...store.toJson(), 'admin': storeAdmin},
      // The relay link both sides agreed on (part-relay).
      if (_identity != null)
        if (tomSecretsPairingLink(_identity!, keys) case final link?)
          'link': {'relay': link.relay, 'linkId': link.linkId},
    });
    // A server: the admin-breach warning acknowledged before the pairing
    // goes into its record (protocol.md 6.11).
    if (given.receiverServer) {
      if (serverAdminRisk case final ack?) {
        await _request('host.adminRisk', {
          'host': given.receiver,
          'adminRisk': ack,
        });
      }
      serverAdminRisk = null;
    }
    if (given.receiverServer && _serverGroup != null) {
      // The service added it to the group key file with pair.record.
      _stage = TomSecretsPairingStage.paired;
      _message = tomSecretsRef(
        'pairing.outcome.groupMemberPairedMessage',
        params: {'receiver': given.receiver, 'group': _serverGroup},
      );
      notifyListeners();
      await loadDevices();
      return;
    }
    if (given.receiverServer) {
      // The approvers' token for a control repository without a vault.
      await _keepControlToken(_serverControl);
      // Its key file, with the vaults ticked (protocol.md 6.10).
      final names = [
        for (final c in _choices)
          if (c.chosen && !c.vault.primary) c.vault.name,
      ];
      await _request('host.keys.set', {
        'host': given.receiver,
        'vaults': names,
      });
      // Its own token, checked before it was sent, kept in its key file.
      TomSecretsTextRef? tokenProblem;
      final own = _serverToken;
      if (own != null) {
        try {
          await tomSecretsKeepServerToken(
            connection,
            given.receiver,
            own.token,
            allowWrite: own.allowWrite,
          );
        } on TomSecretsAdminException catch (e) {
          tokenProblem =
              tomSecretsServerTokenProblem(e) ?? tomSecretsLiteral(e.message);
        }
      }
      _stage = TomSecretsPairingStage.paired;
      _message = tomSecretsRef(
        'pairing.outcome.serverPairedMessage',
        params: {
          'receiver': given.receiver,
          'count': names.length,
          'tokenProblem': tokenProblem,
        },
      );
      notifyListeners();
      await loadDevices();
      return;
    }
    _stage = TomSecretsPairingStage.paired;
    _message = tomSecretsRef(
      'pairing.outcome.pairedMessage',
      params: {
        'receiver': given.receiver,
        'count': _choices.where((c) => c.chosen).length,
        'approves': keys.approverKey != null,
      },
    );
    notifyListeners();
    await loadDevices();
  }

  void _fail(TomSecretsTextRef message) {
    _stage = TomSecretsPairingStage.failed;
    _message = message;
    notifyListeners();
  }

  Future<void> _stop() async {
    final advertising = _advertising;
    _advertising = null;
    try {
      await advertising?.stop();
    } on Object {
      // The announcement ends with the window anyway.
    }
    _tick?.cancel();
    _tick = null;
    _closesAt = null;
    final w = _window;
    _window = null;
    await w?.close();
    notifyListeners();
  }

  /// Closes the window; a pairing waiting for the user's choice is declined
  /// (the app locked, or the user left).
  Future<void> close() async {
    decline();
    if (_stage == TomSecretsPairingStage.waiting ||
        _stage == TomSecretsPairingStage.choosing) {
      _stage = TomSecretsPairingStage.idle;
    }
    await _stop();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    unawaited(close());
    unawaited(_alerts?.cancel());
    _devicesFollow?.cancel();
    _disposed = true;
    super.dispose();
  }
}

/// The vaults a server in server mode is given in its key file
/// (protocol.md 6.10): [served], out of the primary's list [available].
final class TomSecretsServerVaults {
  /// The vaults [served] out of [available], the key file at [version]
  /// (null: none written yet).
  const TomSecretsServerVaults({
    required this.served,
    required this.available,
    this.version,
    this.readOnly = false,
    this.relays = const [],
    this.tokenRepositories,
    this.tokenExpires,
  });

  /// The vaults the server serves.
  final List<String> served;

  /// The vaults of the primary's list it may be given.
  final List<String> available;

  /// The key file's version, or null when there is none yet.
  final int? version;

  /// Whether its key file says it writes to no repository (protocol.md
  /// 6.14).
  final bool readOnly;

  /// The relay servers it sends its waiting requests and audit through.
  final List<String> relays;

  /// The repositories its own GitHub token reached when it was checked, or
  /// null when it has none (protocol.md 6.14).
  final List<String>? tokenRepositories;

  /// When its own token expires, or null.
  final DateTime? tokenExpires;

  /// Whether it has a token of its own.
  bool get hasToken => tokenRepositories != null;
}

/// The state a host this device approves for sent over its approval link
/// (`hosts.state`, protocol.md 9.7): its key file (server mode) and its
/// stores, as of [received].
@immutable
final class TomSecretsHostState {
  /// The state as `hosts.state` answers it.
  TomSecretsHostState.fromJson(Map<String, Object?> json)
    : received =
          DateTime.tryParse('${json['received']}')?.toLocal() ?? DateTime.now(),
      connected = json['connected'] == true,
      hostKeys = (json['hostKeys'] as Map?)?.cast<String, Object?>(),
      stores = [
        for (final s in (json['stores'] as List? ?? const []).cast<Map>())
          s.cast<String, Object?>(),
      ];

  /// When the host last sent it.
  final DateTime received;

  /// Whether its approval link is open now; else this is as of [received].
  final bool connected;

  /// Its key file's state (server mode): `state`, `reason?`, `fetchedAt?`.
  final Map<String, Object?>? hostKeys;

  /// Its stores' states, as its `status.stores`.
  final List<Map<String, Object?>> stores;

  /// Whether anything is not `current`.
  bool get degraded =>
      (hostKeys != null && hostKeys!['state'] != 'current') ||
      stores.any((s) => s['state'] != 'current');
}

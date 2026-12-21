// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The owner of tsm servers in the app (protocol.md 6.18, 6.26):
/// this device's owner key, kept in the app's own keychain item and made
/// or imported here (the file `tom_secrets_relay owner keygen` writes);
/// the servers it owns, each pinned by its identity key once the user
/// compared its words; per server the clients, realms and invitations
/// (read with one signature), the waiting proposals (signed here, or
/// declined: kept unsigned and no longer told); changes made here, kept as
/// proposals while the threshold needs other owners. Proposals waiting for
/// this owner are polled and notified while the window is hidden.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_core_storage/settings.dart' show TomSecretStore;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';

/// The keychain handle of this device's owner key (a key file, secret
/// included).
const String tomSecretsOwnerKeyHandle = 'tsm.owner-key';

/// The preferences keys of the owner console.
abstract final class TomSecretsOwnerKeys {
  /// The servers owned (a JSON list of `{id, label, address, identity}`).
  static const servers = 'owner.servers';

  /// The proposals this owner declined (`<server id>/<proposal id>`).
  static const declined = 'owner.declined';
}

/// A server this device owns, pinned by its identity key.
final class TomSecretsOwnedServer {
  /// The server [id], named [label], at [address] with [identity].
  const TomSecretsOwnedServer({
    required this.id,
    required this.label,
    required this.address,
    required this.identity,
  });

  /// From its preferences entry, or null when it does not read.
  static TomSecretsOwnedServer? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return TomSecretsOwnedServer(
        id: json['id']! as String,
        label: json['label']! as String,
        address: Uri.parse(json['address']! as String),
        identity: base64.decode(json['identity']! as String),
      );
    } on Object {
      return null;
    }
  }

  /// Its id in this app.
  final String id;

  /// The name the user gave it.
  final String label;

  /// Where it is reached.
  final Uri address;

  /// Its pinned identity key.
  final Uint8List identity;

  /// Its identity words.
  String get words => TomSecretsOwnerServerInfo(
    address: address,
    identity: identity,
    owners: const TomSecretsServerOwners([], 1),
  ).words;

  /// Its preferences entry.
  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'address': '$address',
    'identity': base64.encode(identity),
  };
}

/// What a server answered when last read.
final class TomSecretsOwnerServerView {
  /// The view.
  const TomSecretsOwnerServerView({
    this.owners = const TomSecretsServerOwners([], 1),
    this.clients = const [],
    this.realms = const [],
    this.invitations = const [],
    this.proposals = const [],
    this.lastBackup,
    this.backupsRead = false,
    this.error,
  });

  /// The owner set.
  final TomSecretsServerOwners owners;

  /// The clients (`owner.clientList`).
  final List<Map<String, Object?>> clients;

  /// The realms (`owner.realmList`).
  final List<Map<String, Object?>> realms;

  /// The invitations (`owner.invitationList`).
  final List<Map<String, Object?>> invitations;

  /// The waiting proposals.
  final List<TomSecretsWaitingOwnerRequest> proposals;

  /// **[D]** The newest backup export the server keeps (`{file, size,
  /// created}`, protocol.md 6.25), or null without one.
  final Map<String, Object?>? lastBackup;

  /// Whether the server answered `owner.backups` (an older server does
  /// not).
  final bool backupsRead;

  /// Why it could not be read, or null.
  final TomSecretsStoreClientException? error;
}

/// How the console reaches a server: tests give fakes.
typedef TomSecretsOwnerServerLookUp =
    Future<TomSecretsOwnerServerInfo> Function(Uri address);

/// What the console asks of one server, signing with the owner key: the
/// core's [TomSecretsOwnerClient], or a fake in a test.
abstract interface class TomSecretsOwnerApi {
  /// The waiting proposals and the owner set.
  Future<
    ({
      TomSecretsServerOwners owners,
      List<TomSecretsWaitingOwnerRequest> proposals,
    })
  >
  proposals();

  /// The clients.
  Future<List<Map<String, Object?>>> clients();

  /// The realms.
  Future<List<Map<String, Object?>>> realms();

  /// The invitations.
  Future<List<Map<String, Object?>>> invitations();

  /// **[D]** The backup exports, newest first.
  Future<List<Map<String, Object?>>> backups();

  /// Sends a change: applied, or a proposal.
  Future<TomSecretsOwnerResult> send(Map<String, Object?> request);

  /// Signs a proposal.
  Future<TomSecretsOwnerResult> cosign(TomSecretsWaitingOwnerRequest proposal);
}

/// The client of a server, signing with an owner key.
typedef TomSecretsOwnerClientFactory =
    TomSecretsOwnerApi Function(
      TomSecretsOwnerServerInfo server,
      TomSecretsOwnerSigningKey key,
    );

/// The core's client as the console's [TomSecretsOwnerApi].
final class _CoreOwnerApi implements TomSecretsOwnerApi {
  _CoreOwnerApi(TomSecretsOwnerServerInfo server, TomSecretsOwnerSigningKey key)
    : _client = TomSecretsOwnerClient(server, key);

  final TomSecretsOwnerClient _client;

  @override
  Future<
    ({
      TomSecretsServerOwners owners,
      List<TomSecretsWaitingOwnerRequest> proposals,
    })
  >
  proposals() => _client.proposals();

  @override
  Future<List<Map<String, Object?>>> clients() => _client.clients();

  @override
  Future<List<Map<String, Object?>>> realms() => _client.realms();

  @override
  Future<List<Map<String, Object?>>> invitations() => _client.invitations();

  @override
  Future<List<Map<String, Object?>>> backups() => _client.backups();

  @override
  Future<TomSecretsOwnerResult> send(Map<String, Object?> request) =>
      _client.send(request);

  @override
  Future<TomSecretsOwnerResult> cosign(
    TomSecretsWaitingOwnerRequest proposal,
  ) => _client.cosign(proposal);
}

/// The owner console: this device's owner key and the servers it owns.
final class TomSecretsOwnerConsole extends ChangeNotifier {
  /// The console over [keychain] (the app's own item) and [preferences];
  /// proposals waiting for this owner are polled every [interval] and told
  /// through [notifier] while [window] is hidden.
  TomSecretsOwnerConsole({
    required this.keychain,
    required this.preferences,
    this.notifier,
    this.window,
    this.interval = const Duration(minutes: 1),
    TomSecretsOwnerServerLookUp? lookUp,
    TomSecretsOwnerClientFactory? client,
    TomTexts? texts,
  }) : texts = texts ?? TomTexts(),
       _lookUp = lookUp ?? TomSecretsOwnerClient.lookUp,
       _client = client ?? _CoreOwnerApi.new;

  /// Where the owner key is kept.
  final Future<TomSecretStore?> Function() keychain;

  /// Where the servers and the declined proposals are kept.
  final TomSecretsPreferences preferences;

  /// System notifications, or null.
  final TomSecretsNotifier? notifier;

  /// The window, or null.
  final TomSecretsWindowHost? window;

  /// The time between polls of the proposals.
  final Duration interval;

  /// The texts of its notifications.
  final TomTexts texts;

  final TomSecretsOwnerServerLookUp _lookUp;
  final TomSecretsOwnerClientFactory _client;
  TomSecretsOwnerSigningKey? _key;
  bool _loaded = false;
  bool _disposed = false;
  bool _polling = false;
  Timer? _timer;
  final Map<String, TomSecretsOwnerServerView> _views = {};
  final Map<String, TomSecretsOwnerApi> _clients = {};
  final Set<String> _told = {};

  /// Reads the owner key and starts polling.
  Future<void> start() async {
    await _loadKey();
    _timer ??= Timer.periodic(interval, (_) => unawaited(poll()));
    unawaited(poll());
  }

  // --- the owner key --------------------------------------------------------

  /// This device's owner key, or null.
  TomSecretsOwnerSigningKey? get key => _key;

  /// Whether the key was read (a missing one included).
  bool get loaded => _loaded;

  Future<void> _loadKey() async {
    if (_loaded) return;
    try {
      final store = await keychain();
      final text = await store?.read(tomSecretsOwnerKeyHandle);
      if (text != null) {
        _key = await TomSecretsOwnerSigningKey.fromKeyFile(text);
      }
    } on Object {
      // No keychain, or a key that does not read: none is shown.
    }
    _loaded = true;
    _notify();
  }

  /// Makes a new owner key and keeps it.
  Future<void> makeKey() async =>
      _keep(await TomSecretsOwnerSigningKey.generate());

  /// Keeps the owner key of the key file [text] (`owner keygen`'s). Throws
  /// [FormatException] when it is none.
  Future<void> importKey(String text) async =>
      _keep(await TomSecretsOwnerSigningKey.fromKeyFile(text));

  Future<void> _keep(TomSecretsOwnerSigningKey key) async {
    final store = await keychain();
    if (store == null) {
      key.dispose();
      throw StateError('no keychain');
    }
    await store.write(tomSecretsOwnerKeyHandle, key.toKeyFile());
    _key?.dispose();
    _key = key;
    _clients.clear();
    _views.clear();
    _notify();
    unawaited(poll());
  }

  /// Forgets the owner key on this device.
  Future<void> forgetKey() async {
    final store = await keychain();
    await store?.delete(tomSecretsOwnerKeyHandle);
    _key?.dispose();
    _key = null;
    _clients.clear();
    _views.clear();
    _notify();
  }

  // --- the servers ----------------------------------------------------------

  /// The servers owned.
  List<TomSecretsOwnedServer> get servers {
    final raw = preferences.read(TomSecretsOwnerKeys.servers);
    if (raw == null) return const [];
    try {
      final json = jsonDecode(raw);
      return json is List
          ? [for (final e in json) ?TomSecretsOwnedServer.fromJson(e)]
          : const [];
    } on FormatException {
      return const [];
    }
  }

  /// Reads the server at [address]: its words, to compare with those its
  /// operator shows, before [pin]. Throws
  /// [TomSecretsStoreClientException].
  Future<TomSecretsOwnerServerInfo> lookUp(Uri address) => _lookUp(address);

  /// Pins [server] as [label] (the user compared its words).
  Future<TomSecretsOwnedServer> pin(
    TomSecretsOwnerServerInfo server,
    String label,
  ) async {
    final kept = servers;
    final same = kept.where((s) => s.address == server.address).firstOrNull;
    final owned = TomSecretsOwnedServer(
      id:
          same?.id ??
          's${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      label: label.trim().isEmpty ? server.address.host : label.trim(),
      address: server.address,
      identity: server.identity,
    );
    await _writeServers([
      for (final s in kept)
        if (s.id != owned.id) s,
      owned,
    ]);
    _clients.remove(owned.id);
    _notify();
    unawaited(refresh(owned.id));
    return owned;
  }

  /// Forgets the server [id] here (nothing changes on it).
  Future<void> forget(String id) async {
    await _writeServers([
      for (final s in servers)
        if (s.id != id) s,
    ]);
    _views.remove(id);
    _clients.remove(id);
    _notify();
  }

  Future<void> _writeServers(List<TomSecretsOwnedServer> list) =>
      preferences.write(
        TomSecretsOwnerKeys.servers,
        jsonEncode([for (final s in list) s.toJson()]),
      );

  // --- per server -----------------------------------------------------------

  /// What [id] answered when last read, or null before.
  TomSecretsOwnerServerView? view(String id) => _views[id];

  TomSecretsOwnerApi? _clientOf(String id) {
    final key = _key;
    final server = servers.where((s) => s.id == id).firstOrNull;
    if (key == null || server == null) return null;
    return _clients[id] ??= _client(
      TomSecretsOwnerServerInfo(
        address: server.address,
        identity: server.identity,
        owners: const TomSecretsServerOwners([], 1),
      ),
      key,
    );
  }

  /// Reads the server [id]'s clients, realms, invitations and proposals.
  Future<void> refresh(String id) async {
    final client = _clientOf(id);
    if (client == null) return;
    try {
      final waiting = await client.proposals();
      // An older server answers no owner.backups: the rest is still read.
      List<Map<String, Object?>>? backups;
      try {
        backups = await client.backups();
      } on TomSecretsStoreClientException {
        backups = null;
      }
      _views[id] = TomSecretsOwnerServerView(
        owners: waiting.owners,
        proposals: waiting.proposals,
        clients: await client.clients(),
        realms: await client.realms(),
        invitations: await client.invitations(),
        lastBackup: backups?.firstOrNull,
        backupsRead: backups != null,
      );
    } on TomSecretsStoreClientException catch (e) {
      _views[id] = TomSecretsOwnerServerView(error: e);
    }
    _notify();
  }

  /// Sends the change [request] to [id]: applied, or kept as a proposal
  /// waiting for other owners. Throws [TomSecretsStoreClientException].
  Future<TomSecretsOwnerResult> propose(
    String id,
    Map<String, Object?> request,
  ) async {
    final client = _clientOf(id);
    if (client == null) throw StateError('no owner key or no such server');
    final result = await client.send(request);
    unawaited(refresh(id));
    return result;
  }

  /// Signs [proposal] of [id]: still waiting, or applied. Throws
  /// [TomSecretsStoreClientException].
  Future<TomSecretsOwnerResult> sign(
    String id,
    TomSecretsWaitingOwnerRequest proposal,
  ) async {
    final client = _clientOf(id);
    if (client == null) throw StateError('no owner key or no such server');
    final result = await client.cosign(proposal);
    unawaited(refresh(id));
    return result;
  }

  Set<String> get _declined {
    final raw = preferences.read(TomSecretsOwnerKeys.declined);
    if (raw == null) return {};
    try {
      return {for (final e in jsonDecode(raw) as List) '$e'};
    } on Object {
      return {};
    }
  }

  /// Whether this owner declined [proposal] of [id].
  bool declined(String id, TomSecretsWaitingOwnerRequest proposal) =>
      _declined.contains('$id/${proposal.id}');

  /// Declines [proposal] of [id]: it is not signed here and no longer
  /// told; it expires on the server unless the other owners reach the
  /// threshold without this key.
  Future<void> decline(
    String id,
    TomSecretsWaitingOwnerRequest proposal,
  ) async {
    final declined = _declined..add('$id/${proposal.id}');
    // Only the proposals still waiting are kept.
    final open = {
      for (final s in servers)
        for (final p in _views[s.id]?.proposals ?? const []) '${s.id}/${p.id}',
    };
    await preferences.write(
      TomSecretsOwnerKeys.declined,
      jsonEncode([
        for (final d in declined)
          if (open.contains(d)) d,
      ]),
    );
    _notify();
  }

  /// The proposals waiting for this owner's signature on [id]: not signed
  /// by its key, not declined.
  List<TomSecretsWaitingOwnerRequest> waitingFor(String id) {
    final key = _key;
    if (key == null) return const [];
    return [
      for (final p in _views[id]?.proposals ?? const [])
        if (!p.signedBy(key.fingerprint) && !declined(id, p)) p,
    ];
  }

  /// How many proposals wait for this owner on every server (the rail's
  /// badge).
  int get waiting => [for (final s in servers) ...waitingFor(s.id)].length;

  /// Reads every server once and tells the proposals newly waiting for
  /// this owner.
  Future<void> poll() async {
    if (_polling || _disposed || _key == null) return;
    _polling = true;
    try {
      final fresh = <(TomSecretsOwnedServer, TomSecretsWaitingOwnerRequest)>[];
      for (final s in servers) {
        await refresh(s.id);
        for (final p in waitingFor(s.id)) {
          if (_told.add('${s.id}/${p.id}')) fresh.add((s, p));
        }
      }
      if (fresh.isNotEmpty) await _tell(fresh);
    } on Object {
      // A server that cannot be read now is read again at the next poll.
    } finally {
      _polling = false;
    }
  }

  Future<void> _tell(
    List<(TomSecretsOwnedServer, TomSecretsWaitingOwnerRequest)> fresh,
  ) async {
    final n = notifier;
    if (n == null) return;
    final w = window;
    if (w != null && await w.isVisible()) return;
    await n.notify(
      title: texts.count('notifications.ownerWaitsTitleMessage', fresh.length),
      body: texts.text(
        'notifications.ownerWaitsMessage.text',
        params: {
          'servers': {for (final (s, _) in fresh) s.label}.toList(),
        },
      ),
      onClick: w == null ? null : () => unawaited(w.show()),
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _key?.dispose();
    super.dispose();
  }
}

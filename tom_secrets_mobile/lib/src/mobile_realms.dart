// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The phone's realms (protocol.md 6.15): several primaries side by
/// side, each answered by an engine of its own ([TomSecretsMobileEngine]
/// over its own preferences and keychain names), behind one admin channel
/// the app's screens talk to as the desktop's talk to the service.
///
/// - the default realm is the phone's own set-up engine; each further realm
///   is added by pairing (`realm.pair`), its preferences under
///   `mobile.realm.<name>.` and its keychain items under
///   `tsm.realm.<name>.`, listed in `mobile.realms`;
/// - a request naming a further realm (`realm`) goes to its engine, every
///   other to the default realm's; `realm.list`, `realm.pair`,
///   `realm.remove`, `realm.leave` and `lock` are the phone's own (a lock
///   locks every realm);
/// - each engine's events reach the app naming their realm;
///   `realms_changed` follows every change of the list.
///
/// A phone approves nothing and keeps no approver key: leaving a realm
/// forgets it here, and an approver of the realm revokes the phone there
/// (the answer says so, `approverRevokes`).
library;

import 'dart:async';
import 'dart:convert';

import 'package:tom_core_storage/settings.dart' show TomSecretStore;
import 'package:tom_secrets_client/admin.dart'
    show TomSecretsAdminException, TomSecretsUnlockBundle;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsAdminChannel, TomSecretsPreferences;

import 'package:tom_secrets_service/tom_secrets_service.dart'
    show
        tomSecretsIdentityWords,
        tomSecretsInvitationRefusal,
        tomSecretsInvitedRealmRecord;

import 'mobile_engine.dart';
import 'mobile_setup.dart';
import 'setup_screen.dart' show TomSecretsMobileReceive;

/// **[D]** The device preference keys of the phone's realms.
abstract final class TomSecretsMobileRealmKeys {
  /// The further realms, JSON (`[{name}]`), in the order they were added.
  static const realms = 'mobile.realms';

  /// The prefix of a further realm's preferences.
  static String preferencesPrefix(String realm) => 'mobile.realm.$realm.';

  /// The prefix of a further realm's keychain items.
  static String keychainPrefix(String realm) => 'tsm.realm.$realm.';
}

/// **[D]** [inner]'s preferences under [prefix]: a further realm's own.
final class TomSecretsPrefixedPreferences implements TomSecretsPreferences {
  /// The preferences of [inner] whose keys start with [prefix].
  TomSecretsPrefixedPreferences(this.inner, this.prefix);

  /// The device's preferences.
  final TomSecretsPreferences inner;

  /// The prefix of every key.
  final String prefix;

  @override
  String? read(String key) => inner.read('$prefix$key');

  @override
  Future<void> write(String key, String? value) =>
      inner.write('$prefix$key', value);
}

/// **[D]** [inner]'s keychain items under [prefix]: a further realm's own,
/// listed in [handlesKey] of [index] so the realm's removal deletes them.
final class TomSecretsPrefixedKeychain implements TomSecretStore {
  /// The items of [inner] whose handles start with [prefix].
  TomSecretsPrefixedKeychain(this.inner, this.prefix, this.index);

  /// The device's keychain.
  final TomSecretStore inner;

  /// The prefix of every handle.
  final String prefix;

  /// Where the handles written are listed (the realm's preferences).
  final TomSecretsPreferences index;

  static const handlesKey = 'keychainHandles';

  /// The handles written under this prefix.
  List<String> get handles {
    try {
      return (jsonDecode(index.read(handlesKey) ?? '[]') as List)
          .cast<String>();
    } on Object {
      return const [];
    }
  }

  @override
  Future<String?> read(String handle) => inner.read('$prefix$handle');

  @override
  Future<void> write(String handle, String secret) async {
    await inner.write('$prefix$handle', secret);
    final known = handles;
    if (!known.contains(handle)) {
      await index.write(handlesKey, jsonEncode([...known, handle]));
    }
  }

  @override
  Future<void> delete(String handle) async {
    await inner.delete('$prefix$handle');
    await index.write(
      handlesKey,
      jsonEncode([
        for (final h in handles)
          if (h != handle) h,
      ]),
    );
  }

  /// Deletes every item written under this prefix.
  Future<void> deleteAll() async {
    for (final h in handles) {
      await inner.delete('$prefix$h');
    }
    await index.write(handlesKey, null);
  }
}

/// **[D]** Builds a further realm's engine over its [preferences] and
/// [keychain], its primary at [primaryLocator].
typedef TomSecretsMobileEngineBuilder = TomSecretsMobileEngine Function({
  required String primaryLocator,
  required String device,
  required TomSecretsPreferences preferences,
  required TomSecretStore keychain,
});

/// **[D]** The phone's realms behind one admin channel.
final class TomSecretsMobileRealms implements TomSecretsAdminChannel {
  /// The realms of [primary] (the default realm's engine), the further
  /// realms listed in [preferences] built by [build] over [keychain];
  /// [receive] takes a pairing into a further realm.
  TomSecretsMobileRealms({
    required this.primary,
    required this.preferences,
    required this.keychain,
    required this.build,
    required this.receive,
    this.platform,
  }) {
    _listen(null, primary);
    for (final name in _listed) {
      final engine = _open(name);
      if (engine != null) _further[name] = engine;
    }
  }

  /// The default realm's engine (the phone's own set-up).
  final TomSecretsMobileEngine primary;

  /// The device's preferences.
  final TomSecretsPreferences preferences;

  /// The device's keychain.
  final TomSecretStore keychain;

  /// Builds a further realm's engine.
  final TomSecretsMobileEngineBuilder build;

  /// Receives a pairing into a further realm.
  final TomSecretsMobileReceive receive;

  /// `ios` or `android`.
  final String? platform;

  /// The default realm's name.
  static const defaultRealm = 'default';

  final Map<String, TomSecretsMobileEngine> _further = {};
  final List<StreamSubscription<Map<String, Object?>>> _subscriptions = [];
  final StreamController<Map<String, Object?>> _events =
      StreamController.broadcast();

  /// The further realms' engines, by name.
  Map<String, TomSecretsMobileEngine> get realms => Map.unmodifiable(_further);

  /// The engine of [realm] (null or the default realm's name: [primary]).
  TomSecretsMobileEngine? engineOf(String? realm) =>
      realm == null || realm == defaultRealm ? primary : _further[realm];

  List<String> get _listed {
    try {
      return [
        for (final r in jsonDecode(
          preferences.read(TomSecretsMobileRealmKeys.realms) ?? '[]',
        ) as List)
          if (r is Map && r['name'] is String) r['name'] as String,
      ];
    } on Object {
      return const [];
    }
  }

  Future<void> _writeListed(List<String> names) => preferences.write(
    TomSecretsMobileRealmKeys.realms,
    names.isEmpty
        ? null
        : jsonEncode([
            for (final n in names) {'name': n},
          ]),
  );

  TomSecretsPrefixedPreferences _preferencesOf(String realm) =>
      TomSecretsPrefixedPreferences(
        preferences,
        TomSecretsMobileRealmKeys.preferencesPrefix(realm),
      );

  TomSecretsPrefixedKeychain _keychainOf(String realm) =>
      TomSecretsPrefixedKeychain(
        keychain,
        TomSecretsMobileRealmKeys.keychainPrefix(realm),
        _preferencesOf(realm),
      );

  /// The engine of the listed realm [name], or null when it is not set up.
  TomSecretsMobileEngine? _open(String name) {
    final prefs = _preferencesOf(name);
    final locator = prefs.read(TomSecretsMobileKeys.primary);
    final device = prefs.read(TomSecretsMobileKeys.device);
    if (locator == null || device == null) return null;
    final engine = build(
      primaryLocator: locator,
      device: device,
      preferences: prefs,
      keychain: _keychainOf(name),
    );
    _listen(name, engine);
    return engine;
  }

  void _listen(String? realm, TomSecretsMobileEngine engine) {
    _subscriptions.add(
      engine.events.listen((e) {
        if (_events.isClosed) return;
        _events.add(realm == null ? e : {...e, 'realm': realm});
      }),
    );
  }

  void _emit(Map<String, Object?> event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// The realm list (`realm.list`, `realms_changed`).
  List<Map<String, Object?>> realmList() => [
    {
      'name': defaultRealm,
      'kind': _kindOf(primary.primaryLocator),
      'locator': primary.primaryLocator,
      'default': true,
      'locked': primary.isLocked,
    },
    for (final MapEntry(key: name, value: e) in _further.entries)
      {
        'name': name,
        'kind': _kindOf(e.primaryLocator),
        'locator': e.primaryLocator,
        'default': false,
        'locked': e.isLocked,
      },
  ];

  static String _kindOf(String locator) {
    final colon = locator.indexOf(':');
    return colon < 0 ? 'file' : locator.substring(0, colon);
  }

  void _realmsChanged() =>
      _emit({'op': 'realms_changed', 'realms': realmList()});

  static Never _refuse(
    String kind,
    String message, [
    Map<String, Object?> details = const {},
  ]) => throw TomSecretsAdminException(kind, message, details: details);

  /// The further realm a request names, or null: the default realm's.
  TomSecretsMobileEngine? _routed(String op, Map<String, Object?> args) {
    final realm = args['realm'];
    if (realm == null || realm == defaultRealm) return null;
    if (realm is! String) {
      _refuse('malformed', 'realm is a realm\'s name', {'reason': 'realm'});
    }
    return _further[realm] ??
        _refuse('not_found', 'no realm $realm', {'reason': 'realm'});
  }

  @override
  Stream<Map<String, Object?>> get events => _events.stream;

  @override
  Future<Map<String, Object?>> request(
    String op, [
    Map<String, Object?> args = const {},
    void Function(int sent, int total)? onProgress,
  ]) async {
    switch (op) {
      case 'realm.list':
        return {'op': 'realms', 'realms': realmList()};
      case 'lock':
        // A lock locks every realm.
        for (final e in _further.values) {
          if (!e.isLocked) await e.request('lock', args);
        }
        return primary.request('lock', {...args}..remove('realm'));
      case 'subscribe':
        return primary.request('subscribe');
      case 'serverRealm.list':
        return _serverRealmList(args);
      case 'invite.server' || 'invite.redeem':
        // Their secrets come sealed (requestSealed); in plain only from
        // tests in the same process.
        return requestSealed(
          op,
          fields: args,
          sealed: {
            for (final k in const ['link', 'code', 'password', 'token'])
              if (args[k] is String) k: utf8.encode(args[k]! as String),
          },
        );
      case 'realm.create' when args['server'] != null:
        return requestSealed(
          op,
          fields: args,
          sealed: {
            for (final k in const ['password', 'token'])
              if (args[k] is String) k: utf8.encode(args[k]! as String),
          },
        );
      case 'realm.rename' || 'realm.default' || 'realm.add' || 'realm.create':
        _refuse(
          'unsupported',
          'a phone adds a realm by pairing, and keeps its names',
          {'reason': 'phone'},
        );
      case 'realm.pair' || 'realm.remove' || 'realm.leave':
        // Their secrets come sealed (requestSealed); in plain only from
        // tests in the same process.
        return requestSealed(
          op,
          fields: args,
          sealed: {
            for (final k in const ['code', 'password', 'relayToken'])
              if (args[k] is String) k: utf8.encode(args[k]! as String),
          },
        );
    }
    final routed = _routed(op, args);
    if (routed != null) {
      return routed.request(op, {...args}..remove('realm'), onProgress);
    }
    final answer = await primary.request(
      op,
      {...args}..remove('realm'),
      onProgress,
    );
    if (op == 'status') {
      return {...answer, 'realm': defaultRealm, 'realms': realmList()};
    }
    return answer;
  }

  @override
  Future<Map<String, Object?>> requestSealed(
    String op, {
    Map<String, Object?> fields = const {},
    Map<String, List<int>> sealed = const {},
    List<String> open = const [],
  }) async {
    String? secret(String name) =>
        sealed[name] == null ? null : utf8.decode(sealed[name]!);
    switch (op) {
      case 'realm.pair':
        return _pair(
          fields,
          code: secret('code'),
          password: secret('password'),
          relayToken: secret('relayToken'),
        );
      case 'invite.server':
        return _invitationServer(fields, link: secret('link'));
      case 'invite.redeem':
        return _redeem(
          fields,
          link: secret('link'),
          code: secret('code'),
          password: secret('password'),
          token: secret('token'),
        );
      case 'realm.create' when fields['server'] != null:
        return _createOnServer(
          fields,
          password: secret('password'),
          token: secret('token'),
        );
      case 'realm.remove' || 'realm.leave':
        return _forget(
          fields['realm'],
          password: secret('password'),
          leave: op == 'realm.leave',
        );
    }
    final routed = _routed(op, fields);
    final target = routed ?? primary;
    return target.requestSealed(
      op,
      fields: {...fields}..remove('realm'),
      sealed: sealed,
      open: open,
    );
  }

  @override
  Future<void> unlockWithBundle(
    String vault,
    TomSecretsUnlockBundle bundle, {
    String? realm,
  }) {
    final engine =
        engineOf(realm) ??
        _refuse('not_found', 'no realm $realm', {'reason': 'realm'});
    return engine.unlockWithBundle(vault, bundle);
  }

  /// `realm.pair`: a pairing received into a further realm, set up under
  /// its own preferences and keychain names as the phone's set-up does,
  /// then unlocked with the realm's [password].
  Future<Map<String, Object?>> _pair(
    Map<String, Object?> fields, {
    required String? code,
    required String? password,
    String? relayToken,
  }) async {
    final named = fields['name'];
    if (named != null && (named is! String || !_isName(named))) {
      _refuse('malformed', 'a realm name is a-z, then a-z, 0-9, _ and -', {
        'reason': 'name',
      });
    }
    if (named is String && _taken(named)) {
      _refuse('denied', 'the realm $named exists', {'reason': 'exists'});
    }
    if (code == null || password == null || password.isEmpty) {
      _refuse('malformed', 'realm.pair needs the code and the password', {
        'reason': 'pair',
      });
    }
    final TomSecretsPairingCode parsed;
    try {
      parsed = TomSecretsPairingCode.parse(code);
    } on FormatException {
      _refuse('malformed', 'not a pairing code', {'reason': 'code'});
    }
    final relayText = fields['relay'];
    final received = await receive(
      address: fields['address'] as String?,
      port: fields['port'] as int?,
      relay: relayText is String ? TomSecretsRelayId.parse(relayText) : null,
      relayToken: relayToken,
      code: parsed,
      device: primary.device,
    );
    final proposed = received.bundle.giverKeys.realmName;
    final name = named as String? ?? proposed;
    if (name == null || !_isName(name)) {
      _refuse(
        'malformed',
        'the giver names no realm: give the realm a name on this phone',
        {'reason': 'name'},
      );
    }
    if (_taken(name)) {
      _refuse('denied', 'the realm $name exists', {'reason': 'exists'});
    }
    final prefs = _preferencesOf(name);
    final chain = _keychainOf(name);
    final setup = TomSecretsMobileSetup(
      preferences: prefs,
      keychain: chain,
      platform: platform,
    );
    try {
      await setup.applyPairing(
        received.bundle,
        device: primary.device,
        ownTokens: received.ownTokens,
        slotSecret: received.slotSecret,
        serverRealm: received.serverRealm,
      );
      final engine = _open(name)!;
      try {
        await engine.request('unlock', {'password': password});
      } on Object {
        await engine.close();
        rethrow;
      }
      _further[name] = engine;
      await _writeListed([..._listed, name]);
    } on Object {
      await chain.deleteAll();
      await _clearPreferences(name);
      rethrow;
    }
    _realmsChanged();
    final server = received.bundle.giverKeys.serverRealm;
    return {
      'op': 'ok',
      'realm': name,
      'giver': received.giver,
      'vaults': [for (final v in received.bundle.vaults) v.name],
      if (server != null)
        'serverRealm': {
          'address': server.address,
          'client': server.client,
          'realm': server.realm,
        },
    };
  }

  static TomSecretsInvitationLink _linkOf(String? text) {
    if (text == null || text.isEmpty) {
      _refuse('malformed', 'the invitation link', {'reason': 'link'});
    }
    try {
      return TomSecretsInvitationLink.parse(text.trim());
    } on TomSecretsInvitationFormatException catch (e) {
      _refuse('malformed', 'not an invitation link (${e.part})', {
        'reason': 'link',
      });
    }
  }

  /// The address the server is reached at instead of its public URL
  /// (`address`), or null.
  static String? _addressOf(Map<String, Object?> fields) {
    final address = fields['address'];
    if (address == null) return null;
    if (address is! String || Uri.tryParse(address)?.host.isEmpty != false) {
      _refuse('malformed', 'address is the server\'s URL', {
        'reason': 'address',
      });
    }
    return address.replaceFirst(RegExp(r'/$'), '');
  }

  /// [run], an invitation failure answered as the service answers it.
  static Future<T> _asInvitation<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on TomSecretsInvitationException catch (e) {
      final refusal = tomSecretsInvitationRefusal(e);
      _refuse(refusal.kind, e.message, {
        'reason': refusal.reason,
        'left': ?refusal.left,
      });
    } on TomSecretsStoreClientException catch (e) {
      _refuse('unavailable', e.message, {'reason': e.reason ?? 'store'});
    }
  }

  /// `invite.server` (protocol.md 6.19): the server [link] names, its key
  /// checked against the link, its words answered to compare before the
  /// code is typed; nothing is redeemed.
  Future<Map<String, Object?>> _invitationServer(
    Map<String, Object?> fields, {
    required String? link,
  }) async {
    final parsed = _linkOf(link);
    final address = _addressOf(fields);
    return _asInvitation(() async {
      final server = await tomSecretsInvitationServer(parsed, address: address);
      try {
        return {
          'op': 'ok',
          'server': server.publicAddress.toString(),
          'words': tomSecretsIdentityWords(server.identity),
        };
      } finally {
        await server.close();
      }
    });
  }

  /// `invite.redeem` (protocol.md 6.19): the invitation [link] redeemed
  /// with the [code] the user typed, the first realm created within the
  /// client's policy (`create`: on the server, or in GitHub with its
  /// [token]), its primary written under [password], this phone's record of
  /// the server realm kept in the new realm's keychain, the realm set up
  /// under its own names and unlocked.
  Future<Map<String, Object?>> _redeem(
    Map<String, Object?> fields, {
    required String? link,
    required String? code,
    required String? password,
    required String? token,
  }) async {
    final name = fields['name'];
    if (name is! String || !_isName(name)) {
      _refuse('malformed', 'a realm name is a-z, then a-z, 0-9, _ and -', {
        'reason': 'name',
      });
    }
    if (_taken(name)) {
      _refuse('denied', 'the realm $name exists', {'reason': 'exists'});
    }
    final address = _addressOf(fields);
    final parsed = _linkOf(link);
    if (code == null || code.isEmpty) {
      _refuse('malformed', 'the code the server\'s owner gave you', {
        'reason': 'code',
      });
    }
    if (password == null || password.isEmpty) {
      _refuse('malformed', 'the new realm\'s master password', {
        'reason': 'password',
      });
    }
    final c = fields['create'];
    final TomSecretsInvitationCreate? create = switch (c) {
      null => null,
      {'storage': final String storage} when storage == 'github' =>
        TomSecretsInvitationCreate(
          storage: storage,
          repository: c['repository'] as String?,
          realm: c['realm'] as String?,
          token: token,
        ),
      Map() => TomSecretsInvitationCreate(
        storage: c['storage'] as String? ?? 'local',
        realm: c['realm'] as String?,
      ),
      _ => _refuse('malformed', 'create is {storage, repository?, realm?}', {
        'reason': 'create',
      }),
    };
    final made = await _asInvitation(() async {
      final server = await tomSecretsInvitationServer(parsed, address: address);
      try {
        final admission = await tomSecretsAdmitByInvitation(
          link: parsed,
          code: code,
          device: primary.device,
          platform: platform ?? 'mobile',
          create: create,
          address: address,
          server: server,
        );
        final realm = await tomSecretsWriteInvitedPrimary(
          admission,
          password: password,
        );
        return (admission: admission, realm: realm);
      } finally {
        await server.close();
      }
    });
    final prefs = _preferencesOf(name);
    final chain = _keychainOf(name);
    try {
      await prefs.write(TomSecretsMobileKeys.device, primary.device);
      await prefs.write(TomSecretsMobileKeys.primary, made.realm.locator);
      final record = tomSecretsInvitedRealmRecord(made.admission, made.realm);
      await tomSecretsMobileKeepOwnServerRealm(chain, record);
      // Reached at the address the redemption named (protocol.md 6.22 R2).
      if (address != null && !made.realm.locator.startsWith('tsm:tunnel+')) {
        await prefs.write(
          TomSecretsMobileKeys.serverReach,
          jsonEncode({record.address: address}),
        );
      }
      final opened = _open(name)!;
      try {
        await opened.request('unlock', {'password': password});
      } on Object {
        await opened.close();
        rethrow;
      }
      _further[name] = opened;
      await _writeListed([..._listed, name]);
    } on Object {
      await chain.deleteAll();
      await _clearPreferences(name);
      rethrow;
    }
    _realmsChanged();
    return {
      'op': 'ok',
      'realm': name,
      'client': made.admission.client,
      'server': made.admission.server.publicAddress.toString(),
      'words': tomSecretsIdentityWords(made.admission.server.identity),
    };
  }

  /// The engine holding a client-admin key of [client] on [address] (the
  /// phone's own record of one of its realms there, or a record of an
  /// unlocked realm's primary), or a refusal.
  Future<TomSecretsMobileEngine> _clientAdminOf(
    String address,
    String client,
  ) async {
    for (final e in [primary, ..._further.values]) {
      if (await e.heldServerIdentity(address, client) != null) return e;
    }
    _refuse('denied', 'this phone holds no realm of $client on $address', {
      'reason': 'not_client',
    });
  }

  static (String, String) _serverOf(Object? server) {
    if (server
        case {'address': final String address, 'client': final String client}
        when address.isNotEmpty && client.isNotEmpty) {
      return (address.replaceFirst(RegExp(r'/$'), ''), client);
    }
    _refuse('malformed', 'server names its address and client', {
      'reason': 'server',
    });
  }

  /// `serverRealm.list` (protocol.md 6.18): the realms and policy of a
  /// client this phone is an admin of.
  Future<Map<String, Object?>> _serverRealmList(
    Map<String, Object?> args,
  ) async {
    final address = args['server'];
    final client = args['client'];
    final (a, c) = _serverOf({'address': address, 'client': client});
    final engine = await _clientAdminOf(a, c);
    final listed = await engine.serverRealmListing(a, c);
    return {
      'op': 'serverRealms',
      'realms': listed['realms'] ?? const <Object?>[],
      'policy': ?listed['policy'],
    };
  }

  /// `realm.create` on a server (protocol.md 6.15): a further realm made on
  /// the tsm server as the client's admin with a key this phone holds, then
  /// set up under its own preferences and keychain names, its own record of
  /// the new realm kept there, and unlocked with [password].
  Future<Map<String, Object?>> _createOnServer(
    Map<String, Object?> fields, {
    required String? password,
    required String? token,
  }) async {
    final name = fields['name'];
    if (name is! String || !_isName(name)) {
      _refuse('malformed', 'a realm name is a-z, then a-z, 0-9, _ and -', {
        'reason': 'name',
      });
    }
    if (_taken(name)) {
      _refuse('denied', 'the realm $name exists', {'reason': 'exists'});
    }
    final (address, client) = _serverOf(fields['server']);
    final realm = fields['realm'] ?? name;
    if (realm is! String ||
        !RegExp(r'^[a-z0-9][a-z0-9-]{2,31}$').hasMatch(realm)) {
      _refuse('malformed', 'a server realm is a-z and 0-9, then -, 3 to 32', {
        'reason': 'realm',
      });
    }
    final storage = fields['storage'] ?? 'local';
    final repository = fields['repository'];
    if (storage != 'local' && storage != 'github') {
      _refuse('malformed', 'storage is local or github', {'reason': 'storage'});
    }
    if (storage == 'github' &&
        (repository is! String ||
            !RegExp(r'^[^/\s]+/[^/\s]+$').hasMatch(repository) ||
            token == null ||
            token.isEmpty)) {
      _refuse('malformed', 'a GitHub realm names its repository and token', {
        'reason': 'repository',
      });
    }
    if (password == null || password.isEmpty) {
      _refuse('malformed', 'the new realm\'s master password', {
        'reason': 'password',
      });
    }
    final engine = await _clientAdminOf(address, client);
    final made = await engine.makeServerRealm(
      address: address,
      client: client,
      realm: realm,
      password: password,
      storage: storage as String,
      repository: storage == 'github' ? repository as String : null,
      token: storage == 'github' ? token : null,
    );
    final prefs = _preferencesOf(name);
    final chain = _keychainOf(name);
    try {
      await prefs.write(TomSecretsMobileKeys.device, primary.device);
      await prefs.write(TomSecretsMobileKeys.primary, made.primary);
      await tomSecretsMobileKeepOwnServerRealm(chain, made.record);
      final opened = _open(name)!;
      try {
        await opened.request('unlock', {'password': password});
      } on Object {
        await opened.close();
        rethrow;
      }
      _further[name] = opened;
      await _writeListed([..._listed, name]);
    } on Object {
      // The realm stays on the server, empty but for its primary: a second
      // try names another realm, or the desktop adds it.
      await chain.deleteAll();
      await _clearPreferences(name);
      rethrow;
    }
    _realmsChanged();
    return {'op': 'ok', 'realm': name, 'uid': made.uid};
  }

  /// `realm.remove` / `realm.leave`: after the realm's master password
  /// (an unlock with it, from a locked state), the realm is forgotten on
  /// this phone; leaving answers that an approver of the realm revokes the
  /// phone there.
  Future<Map<String, Object?>> _forget(
    Object? realm, {
    required String? password,
    required bool leave,
  }) async {
    if (realm is! String || realm == defaultRealm) {
      _refuse('denied', 'the default realm stays', {'reason': 'default'});
    }
    final engine =
        _further[realm] ??
        _refuse('not_found', 'no realm $realm', {'reason': 'realm'});
    if (password == null || password.isEmpty) {
      _refuse('malformed', 'the realm\'s master password', {
        'reason': 'password',
      });
    }
    // Proved with an unlock from a locked state: the master password opens
    // its primary, or the refusal is the engine's (bad_password).
    if (!engine.isLocked) await engine.request('lock');
    await engine.request('unlock', {'password': password});
    _further.remove(realm);
    await engine.close();
    await _keychainOf(realm).deleteAll();
    await _clearPreferences(realm);
    await _writeListed([
      for (final n in _listed)
        if (n != realm) n,
    ]);
    _realmsChanged();
    return {'op': 'ok', if (leave) 'approverRevokes': true};
  }

  Future<void> _clearPreferences(String realm) async {
    final prefs = _preferencesOf(realm);
    for (final key in const [
      TomSecretsMobileKeys.primary,
      TomSecretsMobileKeys.device,
      TomSecretsMobileKeys.refreshMinutes,
      TomSecretsMobileKeys.lockSeconds,
      TomSecretsMobileKeys.clipboardSeconds,
      TomSecretsMobileKeys.biometric,
      TomSecretsMobileKeys.quickUnlockPin,
      TomSecretsMobileKeys.tokenExpires,
      TomSecretsMobileKeys.vaultVersions,
      TomSecretsMobileKeys.headBook,
      TomSecretsMobileKeys.serverReach,
      TomSecretsPrefixedKeychain.handlesKey,
    ]) {
      await prefs.write(key, null);
    }
  }

  static bool _isName(String name) =>
      RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(name);

  bool _taken(String name) =>
      name == defaultRealm || _further.containsKey(name);

  /// Closes every engine.
  @override
  Future<void> close() async {
    for (final s in _subscriptions) {
      await s.cancel();
    }
    for (final e in _further.values) {
      await e.close();
    }
    await primary.close();
    await _events.close();
  }
}

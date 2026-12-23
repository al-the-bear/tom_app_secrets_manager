// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tenant key service of a tsm server client this device is an
/// admin of (protocol.md 6.33): the clients it manages (the ones its server
/// vaults name, and those added by address with the server's words
/// compared), and per client its keys, trusts and grants, read and changed
/// through the service's `serverRealm.keys`, signed as this device.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tom_secrets_client/admin.dart' show tomSecretsIdentityWords;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsLocatorException, TomSecretsTsmLocator;

import '../ports/desktop_ports.dart';
import 'service_connection.dart';

/// The preference keys of the tenant key service.
abstract final class TomSecretsTenantKeysKeys {
  /// The clients added by hand (a JSON list of `{address, client,
  /// identity, words}`).
  static const clients = 'tenantKeys.clients';
}

/// The operations a grant names (protocol.md 6.33), in the order shown.
const List<String> tomSecretsTenantKeyOps = [
  'encrypt',
  'decrypt',
  'read',
  'rotate',
  'import',
];

/// A segment of a key path (`<realm>/<vault>/<key>`), as the server checks it.
final RegExp tomSecretsTenantKeySegment = RegExp(
  r'^[a-z0-9][a-z0-9._-]{0,63}$',
);

/// A trust's id, as the server checks it.
final RegExp tomSecretsTenantTrustId = RegExp(r'^[a-z0-9][a-z0-9._-]{0,63}$');

/// Whether [path] is a key path `<realm>/<vault>/<key>`.
bool tomSecretsIsTenantKeyPath(String path) {
  final parts = path.split('/');
  return parts.length == 3 && parts.every(tomSecretsTenantKeySegment.hasMatch);
}

/// A client on a tsm server this device manages the keys of: at [address]
/// (`https://<host>[:<port>]`, as a `tsm:` locator writes it), [client],
/// the server's identity key [identity] (base64) whose [words] the user
/// compared.
@immutable
final class TomSecretsTenantClient {
  /// The client.
  const TomSecretsTenantClient({
    required this.address,
    required this.client,
    required this.identity,
    required this.words,
    this.fromVaults = false,
  });

  /// From its stored JSON.
  factory TomSecretsTenantClient.fromJson(Map<String, Object?> json) =>
      TomSecretsTenantClient(
        address: '${json['address']}',
        client: '${json['client']}',
        identity: '${json['identity']}',
        words: '${json['words'] ?? ''}',
      );

  /// The server's address.
  final String address;

  /// The client's id on the server.
  final String client;

  /// The server's identity key, base64.
  final String identity;

  /// The words of [identity].
  final String words;

  /// Whether it comes from the primary's server vaults (not removable).
  final bool fromVaults;

  /// Its id: `<address>/<client>`.
  String get id => '$address/$client';

  /// Its stored JSON.
  Map<String, Object?> toJson() => {
    'address': address,
    'client': client,
    'identity': identity,
    'words': words,
  };
}

/// A version of a tenant key.
@immutable
final class TomSecretsTenantKeyVersion {
  /// Version [version], made at [created], `enabled` or `destroyed`.
  const TomSecretsTenantKeyVersion(this.version, this.created, this.state);

  /// The version.
  final int version;

  /// When it was made.
  final DateTime? created;

  /// `enabled` or `destroyed`.
  final String state;
}

/// A tenant key as `key.list` answers it.
@immutable
final class TomSecretsTenantKey {
  /// The key at [path].
  const TomSecretsTenantKey({
    required this.path,
    required this.state,
    required this.current,
    required this.versions,
    required this.grants,
  });

  /// From an entry of `key.listed`.
  factory TomSecretsTenantKey.of(Map<String, Object?> json) =>
      TomSecretsTenantKey(
        path: '${json['key']}',
        state: '${json['state']}',
        current: json['current'] is int ? json['current']! as int : null,
        versions: [
          for (final v in (json['versions'] as List? ?? const []).cast<Map>())
            TomSecretsTenantKeyVersion(
              v['version'] is int ? v['version'] as int : 0,
              DateTime.tryParse('${v['created']}'),
              '${v['state']}',
            ),
        ],
        grants: {
          for (final MapEntry(:key, :value)
              in ((json['grants'] as Map?) ?? const {}).entries)
            '$key': [for (final o in (value as List? ?? const [])) '$o'],
        },
      );

  /// `<realm>/<vault>/<key>`.
  final String path;

  /// `enabled`, `disabled`, `deleted` or `pending`.
  final String state;

  /// The current version, or null (a key never used).
  final int? current;

  /// Its versions, oldest first.
  final List<TomSecretsTenantKeyVersion> versions;

  /// The operations granted, by principal (a trust's id).
  final Map<String, List<String>> grants;
}

/// A trust of the tenant: an OIDC issuer, subject and audience, or an AWS
/// account and role (protocol.md 6.33).
@immutable
final class TomSecretsTenantTrust {
  /// The trust [id] of [kind] `oidc` or `aws`.
  const TomSecretsTenantTrust({
    required this.id,
    required this.kind,
    this.issuer,
    this.subject,
    this.audience,
    this.account,
    this.role,
  });

  /// From the server's JSON.
  factory TomSecretsTenantTrust.of(Map<String, Object?> json) =>
      TomSecretsTenantTrust(
        id: '${json['id']}',
        kind: '${json['kind']}',
        issuer: json['issuer'] as String?,
        subject: json['subject'] as String?,
        audience: json['audience'] as String?,
        account: json['account'] as String?,
        role: json['role'] as String?,
      );

  /// Its id, the principal grants name.
  final String id;

  /// `oidc` or `aws`.
  final String kind;

  /// `oidc`: the issuer, subject and audience.
  final String? issuer;

  /// See [issuer].
  final String? subject;

  /// See [issuer].
  final String? audience;

  /// `aws`: the account and the role.
  final String? account;

  /// See [account].
  final String? role;

  /// Its JSON, as `key.trust.set` takes it.
  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'issuer': ?issuer,
    'subject': ?subject,
    'audience': ?audience,
    'account': ?account,
    'role': ?role,
  };
}

/// The keys and trusts of a client, as read last.
@immutable
final class TomSecretsTenantKeyList {
  /// [keys] and [trusts].
  const TomSecretsTenantKeyList(this.keys, this.trusts);

  /// The keys, by path.
  final List<TomSecretsTenantKey> keys;

  /// The trusts.
  final List<TomSecretsTenantTrust> trusts;
}

/// Why an OIDC issuer was not taken: [code] `address`, `unreachable`,
/// `notOidc` or `otherIssuer`, [detail] for the log.
final class TomSecretsOidcIssuerRefused implements Exception {
  /// The refusal.
  const TomSecretsOidcIssuerRefused(this.code, this.detail);

  /// `address`, `unreachable`, `notOidc`, `otherIssuer`.
  final String code;

  /// What was found.
  final String detail;

  @override
  String toString() => 'TomSecretsOidcIssuerRefused($code): $detail';
}

/// Checks [issuer]'s OpenID discovery once
/// (`<issuer>/.well-known/openid-configuration`): it must answer, name the same issuer and a key
/// set. Throws [TomSecretsOidcIssuerRefused]. The server checks the tokens
/// later; this only gives a friendly error for a mistyped issuer.
typedef TomSecretsOidcIssuerCheck = Future<void> Function(String issuer);

/// The check of [TomSecretsOidcIssuerCheck] over HTTP.
Future<void> tomSecretsCheckOidcIssuer(
  String issuer, {
  HttpClient Function()? http,
}) async {
  final uri = Uri.tryParse(issuer);
  final loopback =
      uri != null && (uri.host == '127.0.0.1' || uri.host == 'localhost');
  if (uri == null ||
      !uri.hasAuthority ||
      !(uri.scheme == 'https' || (uri.scheme == 'http' && loopback))) {
    throw TomSecretsOidcIssuerRefused('address', issuer);
  }
  final base = issuer.endsWith('/')
      ? issuer.substring(0, issuer.length - 1)
      : issuer;
  final client = (http ?? HttpClient.new)()
    ..connectionTimeout = const Duration(seconds: 10);
  Object? json;
  try {
    final request = await client.getUrl(
      Uri.parse('$base/.well-known/openid-configuration'),
    );
    final response = await request.close().timeout(const Duration(seconds: 20));
    final text = await utf8.decodeStream(response);
    if (response.statusCode != 200) {
      throw TomSecretsOidcIssuerRefused(
        'notOidc',
        'HTTP ${response.statusCode}',
      );
    }
    json = jsonDecode(text);
  } on TomSecretsOidcIssuerRefused {
    rethrow;
  } on FormatException catch (e) {
    throw TomSecretsOidcIssuerRefused('notOidc', '$e');
  } on Object catch (e) {
    throw TomSecretsOidcIssuerRefused('unreachable', '$e');
  } finally {
    client.close(force: true);
  }
  if (json is! Map || json['jwks_uri'] is! String) {
    throw const TomSecretsOidcIssuerRefused('notOidc', 'no jwks_uri');
  }
  final named = '${json['issuer']}';
  String trim(String s) => s.endsWith('/') ? s.substring(0, s.length - 1) : s;
  if (trim(named) != trim(issuer)) {
    throw TomSecretsOidcIssuerRefused('otherIssuer', named);
  }
}

/// The tenant key service of the clients this device manages.
final class TomSecretsTenantKeys extends ChangeNotifier {
  /// Over [connection], the added clients kept in [preferences]; the
  /// primary's server vaults ([vaultLocators] with their server keys) name
  /// the others; OIDC issuers are checked with [checkIssuer].
  TomSecretsTenantKeys({
    required this.connection,
    required this.preferences,
    required this.vaultLocators,
    TomSecretsOidcIssuerCheck? checkIssuer,
  }) : checkIssuer = checkIssuer ?? tomSecretsCheckOidcIssuer;

  /// The connection to this device's service.
  final TomSecretsServiceConnection connection;

  /// Where the added clients are kept.
  final TomSecretsPreferences preferences;

  /// The locators of the primary's vaults with their server keys (base64,
  /// null for a vault not on a tsm server).
  final List<({String locator, String? serverIdentity})> Function()
  vaultLocators;

  /// Checks an OIDC issuer before a trust is added.
  final TomSecretsOidcIssuerCheck checkIssuer;

  final Map<String, TomSecretsTenantKeyList> _lists = {};
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// The clients: those the server vaults name, then those added by hand.
  List<TomSecretsTenantClient> get clients {
    final seen = <String>{};
    final out = <TomSecretsTenantClient>[];
    for (final v in vaultLocators()) {
      final identity = v.serverIdentity;
      if (identity == null || !v.locator.startsWith('tsm:')) continue;
      try {
        final l = TomSecretsTsmLocator.parse(v.locator);
        final c = TomSecretsTenantClient(
          address: l.serverAddress,
          client: l.client,
          identity: identity,
          words: tomSecretsIdentityWordsOf(identity),
          fromVaults: true,
        );
        if (seen.add(c.id)) out.add(c);
      } on TomSecretsLocatorException {
        continue;
      }
    }
    for (final c in _added) {
      if (seen.add(c.id)) out.add(c);
    }
    return out;
  }

  List<TomSecretsTenantClient> get _added {
    final raw = preferences.read(TomSecretsTenantKeysKeys.clients);
    if (raw == null) return const [];
    try {
      return [
        for (final c in (jsonDecode(raw) as List).cast<Map>())
          TomSecretsTenantClient.fromJson(c.cast()),
      ];
    } on Object {
      return const [];
    }
  }

  /// Adds [client] (its server's words compared).
  Future<void> add(TomSecretsTenantClient client) async {
    final kept = [
      for (final c in _added)
        if (c.id != client.id) c,
      client,
    ];
    await preferences.write(
      TomSecretsTenantKeysKeys.clients,
      jsonEncode([for (final c in kept) c.toJson()]),
    );
    _notify();
  }

  /// Forgets the added [client] on this device (nothing on the server).
  Future<void> forget(TomSecretsTenantClient client) async {
    final kept = [
      for (final c in _added)
        if (c.id != client.id) c,
    ];
    await preferences.write(
      TomSecretsTenantKeysKeys.clients,
      kept.isEmpty ? null : jsonEncode([for (final c in kept) c.toJson()]),
    );
    _lists.remove(client.id);
    _notify();
  }

  /// [client]'s keys and trusts as read last, or null.
  TomSecretsTenantKeyList? listOf(TomSecretsTenantClient client) =>
      _lists[client.id];

  /// Sends the client-admin [request] (`{op: key.*, ...}`) for [client]
  /// (`serverRealm.keys`). Throws `TomSecretsAdminException`.
  Future<Map<String, Object?>> _send(
    TomSecretsTenantClient client,
    Map<String, Object?> request,
  ) async {
    final answer = await connection.request('serverRealm.keys', {
      'server': client.address,
      'client': client.client,
      'serverIdentity': client.identity,
      'request': request,
    });
    return ((answer['keyService'] as Map?) ?? const {}).cast();
  }

  /// Reads [client]'s keys and trusts (`key.list`).
  Future<TomSecretsTenantKeyList> load(TomSecretsTenantClient client) async {
    final answer = await _send(client, {'op': 'key.list'});
    final list = TomSecretsTenantKeyList(
      [
        for (final k in (answer['keys'] as List? ?? const []).cast<Map>())
          TomSecretsTenantKey.of(k.cast()),
      ]..sort((a, b) => a.path.compareTo(b.path)),
      [
        for (final t in (answer['trusts'] as List? ?? const []).cast<Map>())
          TomSecretsTenantTrust.of(t.cast()),
      ]..sort((a, b) => a.id.compareTo(b.id)),
    );
    _lists[client.id] = list;
    _notify();
    return list;
  }

  Future<void> _change(
    TomSecretsTenantClient client,
    Map<String, Object?> request,
  ) async {
    await _send(client, request);
    await load(client);
  }

  /// Creates the key at [path] (`key.create`).
  Future<void> create(TomSecretsTenantClient client, String path) =>
      _change(client, {'op': 'key.create', 'key': path});

  /// Disables ("revokes") the key at [path]: every use refused until it is
  /// enabled again (`key.disable`).
  Future<void> disable(TomSecretsTenantClient client, String path) =>
      _change(client, {'op': 'key.disable', 'key': path});

  /// Enables the key at [path] again (`key.enable`).
  Future<void> enable(TomSecretsTenantClient client, String path) =>
      _change(client, {'op': 'key.enable', 'key': path});

  /// Makes a new version of the key at [path] current (`key.rotate`).
  Future<void> rotate(TomSecretsTenantClient client, String path) =>
      _change(client, {'op': 'key.rotate', 'key': path});

  /// Deletes the key at [path] for good, [confirm] naming it again; a
  /// tombstone stays (`key.delete`).
  Future<void> delete(
    TomSecretsTenantClient client,
    String path,
    String confirm,
  ) => _change(client, {'op': 'key.delete', 'key': path, 'confirm': confirm});

  /// Adds or replaces [trust] (`key.trust.set`); an OIDC issuer is checked
  /// first ([TomSecretsOidcIssuerRefused]).
  Future<void> setTrust(
    TomSecretsTenantClient client,
    TomSecretsTenantTrust trust,
  ) async {
    if (trust.kind == 'oidc') await checkIssuer(trust.issuer ?? '');
    await _change(client, {'op': 'key.trust.set', 'trust': trust.toJson()});
  }

  /// Removes the trust [id]; its grants go with it (`key.trust.remove`).
  Future<void> removeTrust(TomSecretsTenantClient client, String id) =>
      _change(client, {'op': 'key.trust.remove', 'id': id});

  /// Sets the grants on the key at [path] to [wanted] (principal → the
  /// operations): each principal whose operations changed is granted
  /// them (`key.grant.set`), or revoked when none is left
  /// (`key.grant.revoke`). Answers how many principals changed.
  Future<int> setGrants(
    TomSecretsTenantClient client,
    String path,
    Map<String, Set<String>> wanted,
  ) async {
    final now = {
      for (final k in _lists[client.id]?.keys ?? const <TomSecretsTenantKey>[])
        if (k.path == path) ...k.grants,
    };
    var changed = 0;
    for (final MapEntry(key: principal, value: ops) in wanted.entries) {
      final had = (now[principal] ?? const []).toSet();
      if (setEquals(had, ops)) continue;
      changed++;
      if (ops.isEmpty) {
        await _send(client, {
          'op': 'key.grant.revoke',
          'key': path,
          'principal': principal,
        });
      } else {
        await _send(client, {
          'op': 'key.grant.set',
          'key': path,
          'principal': principal,
          'ops': [
            for (final o in tomSecretsTenantKeyOps)
              if (ops.contains(o)) o,
          ],
        });
      }
    }
    await load(client);
    return changed;
  }

  /// Revokes every grant of [principal] on the key at [path]
  /// (`key.grant.revoke`).
  Future<void> revokeGrant(
    TomSecretsTenantClient client,
    String path,
    String principal,
  ) => _change(client, {
    'op': 'key.grant.revoke',
    'key': path,
    'principal': principal,
  });
}

/// The words of a server key given in base64 (empty when it does not read).
String tomSecretsIdentityWordsOf(String identity) {
  try {
    return tomSecretsIdentityWords(base64.decode(identity));
  } on FormatException {
    return '';
  }
}

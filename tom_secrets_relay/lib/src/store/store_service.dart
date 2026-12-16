// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tsm server's store and its administration (protocol.md
/// 6.16 to 6.18), without HTTP: the challenge and the sessions, the store
/// operations checked against the device lists, the client-admin requests
/// and the owner requests. Every request is checked to its client before
/// anything is read; storage paths are made from ids that were checked,
/// never from a request's text.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:tom_core_storage/tom_core_storage.dart' show TomStorage;
import 'package:tom_secrets_age/tom_secrets_age.dart';

import 'realm_storage.dart';
import 'secret_store.dart';
import 'server_keys.dart';
import 'store_config.dart';
import 'tenancy.dart';

/// A refused store or owner request: an `error` message of section 10.
final class TomSecretsStoreError implements Exception {
  /// [kind] (an error kind) with HTTP [status], told by [message].
  const TomSecretsStoreError(
    this.status,
    this.kind,
    this.message, {
    this.reason,
    this.details = const {},
  });

  /// The HTTP status.
  final int status;

  /// The error kind.
  final String kind;

  /// For people; never a value, a token or a key.
  final String message;

  /// `details.reason`.
  final String? reason;

  /// Further details.
  final Map<String, Object?> details;

  /// The `error` message.
  Map<String, Object?> toJson() => {
    'op': 'error',
    'kind': kind,
    'message': message,
    if (reason != null || details.isNotEmpty)
      'details': {'reason': ?reason, ...details},
  };

  @override
  String toString() =>
      'store $kind${reason == null ? '' : ' ($reason)'}: '
      '$message';
}

TomSecretsStoreError _denied(String reason, String message) =>
    TomSecretsStoreError(
      reason == 'stale_base' || reason == 'rolled_back' ? 409 : 403,
      'denied',
      message,
      reason: reason,
    );

TomSecretsStoreError _malformed(String reason, String message) =>
    TomSecretsStoreError(400, 'malformed', message, reason: reason);

/// The answer to every request naming a realm that does not exist or is
/// another client's: the same for both.
const TomSecretsStoreError _noRealm = TomSecretsStoreError(
  404,
  'not_found',
  'no such realm',
  reason: 'realm',
);

/// A store session (protocol.md 6.17).
final class TomSecretsStoreSession {
  TomSecretsStoreSession._({
    required this.token,
    required this.client,
    required this.realm,
    required this.device,
    required this.keyId,
    required this.admin,
    required this.expires,
  });

  /// The bearer token.
  final String token;

  /// The client and realm it is bound to.
  final String client;

  /// See [client].
  final String realm;

  /// The device and the key it signed with.
  final String device;

  /// See [device].
  final String keyId;

  /// Whether the device is a client admin.
  final bool admin;

  /// When it ends.
  final DateTime expires;
}

/// Builds the GitHub backend of a realm from its token.
typedef TomSecretsGitHubStorageFactory = TomStorage Function(String token);

/// Checks a realm's GitHub token: answers null when it reaches [repository]
/// and may write there, else the problem (`token_refused`,
/// `token_no_access`, `token_read_only`).
typedef TomSecretsGitHubTokenCheck =
    Future<String?> Function(String token, String repository);

/// The store.
final class TomSecretsStoreService {
  TomSecretsStoreService._(
    this.config,
    this.keys,
    this.tenancy,
    this.secrets,
    this.directory,
    this._github,
    this._checkToken,
    this._clock,
  );

  /// Opens the store in [config]'s directory (or [defaultDirectory]): its
  /// keys made at the first start, its tenancy and secret store read.
  static Future<TomSecretsStoreService> open(
    TomSecretsStoreConfig config, {
    required String defaultDirectory,
    required TomSecretsGitHubStorageFactory github,
    required TomSecretsGitHubTokenCheck checkToken,
    DateTime Function()? clock,
  }) async {
    final directory = config.directory ?? defaultDirectory;
    Directory(directory).createSync(recursive: true);
    await tomSecretsOwnerOnly(directory, directory: true);
    final keys = await TomSecretsServerKeys.load(
      p.join(directory, 'keys'),
      ownerPublicKey: config.ownerPublicKey,
    );
    return TomSecretsStoreService._(
      config,
      keys,
      TomSecretsTenancy.load(File(p.join(directory, 'tenancy.json'))),
      TomSecretsServerSecretStore.of(
        keys,
        File(p.join(directory, 'secrets.json')),
      ),
      directory,
      github,
      checkToken,
      clock ?? DateTime.now,
    );
  }

  /// The settings.
  final TomSecretsStoreConfig config;

  /// The identity and owner keys.
  final TomSecretsServerKeys keys;

  /// The clients and realms.
  final TomSecretsTenancy tenancy;

  /// The realms' GitHub tokens.
  final TomSecretsServerSecretStore secrets;

  /// The store's directory.
  final String directory;

  final TomSecretsGitHubStorageFactory _github;
  final TomSecretsGitHubTokenCheck _checkToken;
  final DateTime Function() _clock;
  final _random = Random.secure();

  final Map<String, ({String clientNonce, DateTime expires})> _nonces = {};
  final Map<String, TomSecretsStoreSession> _sessions = {};
  final Map<String, DateTime> _requestNonces = {};
  final Map<String, Future<void>> _locks = {};

  /// The server identity key's fingerprint, the `server` of every store
  /// object.
  String get server => keys.identity.fingerprint;

  DateTime get _now => _clock().toUtc();

  String _randomBase64(int n) =>
      base64.encode([for (var i = 0; i < n; i++) _random.nextInt(256)]);

  String _randomToken() => base64Url
      .encode([for (var i = 0; i < 32; i++) _random.nextInt(256)])
      .replaceAll('=', '');

  // --- the identity, the challenge and the session --------------------------

  /// `GET /v1/identity`: the server's public identity key, fingerprint and
  /// words, and the owner key's.
  Map<String, Object?> identity() => {
    'identity': base64.encode(keys.identity.publicKey),
    'fingerprint': keys.identity.fingerprint,
    'words': keys.identity.words,
    'owner': {
      'publicKey': base64.encode(keys.owner.publicKey),
      'fingerprint': keys.owner.fingerprint,
      'words': keys.owner.words,
    },
  };

  /// `GET /v1/store/challenge`: a single-use nonce signed with the identity
  /// key together with the device's [clientNonce] (base64url, 32 bytes) and
  /// the server's [address].
  Future<Map<String, Object?>> challenge(
    String clientNonce,
    String address,
  ) async {
    final Uint8List client;
    try {
      client = base64Url.decode(base64Url.normalize(clientNonce));
    } on FormatException {
      throw _malformed('clientNonce', 'clientNonce: 32 bytes, base64url');
    }
    if (client.length != 32) {
      throw _malformed('clientNonce', 'clientNonce: 32 bytes, base64url');
    }
    final nonce = _randomBase64(32);
    final time = _now.toIso8601String().replaceFirst(RegExp(r'\.\d+'), '');
    final clientB64 = base64.encode(client);
    _nonces[nonce] = (
      clientNonce: clientB64,
      expires: _now.add(config.challengeLifetime),
    );
    final message = BytesBuilder()
      ..add(client)
      ..add(base64.decode(nonce))
      ..add(tomSecretsLps(time))
      ..add(tomSecretsLps(address));
    return {
      'op': 'store.challenged',
      'nonce': nonce,
      'clientNonce': clientB64,
      'time': time,
      'identity': base64.encode(keys.identity.publicKey),
      'signature': base64.encode(
        await keys.identity.sign(message.toBytes(), 'tsm-store-challenge-v1'),
      ),
    };
  }

  /// `POST /v1/store/session`: a `store.auth` answered with a session.
  Future<Map<String, Object?>> auth(Map<String, Object?> body) async {
    if (body['op'] != 'store.auth') {
      throw _malformed('op', 'a store.auth is expected');
    }
    final nonce = body['nonce'];
    final held = nonce is String ? _nonces.remove(nonce) : null;
    if (held == null || held.expires.isBefore(_now)) {
      throw _denied('nonce', 'the challenge is unknown, used or expired');
    }
    if (body['clientNonce'] != held.clientNonce) {
      throw _denied('nonce', 'the challenge was for another clientNonce');
    }
    final client = _activeClient(body['client']);
    final realm = _realmOf(client, body['realm']);
    final device = '${body['device']}';
    final keyId = '${body['keyId']}';
    final listed = _listedKey(realm, device, keyId);
    final admin = _adminKey(client, device, keyId);
    final key = listed ?? admin;
    if (key == null) {
      throw _denied('not_listed', 'this device is not listed in this realm');
    }
    final object = {...body, 'server': server};
    if (!await tomSecretsStoreSignedBy(
      TomSecretsStoreLabels.auth,
      object,
      key,
    )) {
      throw _denied('bad_signature', 'the signatures do not verify');
    }
    final session = TomSecretsStoreSession._(
      token: _randomToken(),
      client: client.id,
      realm: realm.id,
      device: device,
      keyId: keyId,
      admin: admin != null,
      expires: _now.add(config.sessionLifetime),
    );
    _sessions[session.token] = session;
    return {
      'op': 'store.session',
      'token': session.token,
      'expires': session.expires.toIso8601String(),
      'access': await _access(realm, session),
    };
  }

  /// The session [token] names, checked to be alive and its client served.
  TomSecretsStoreSession session(String? token) {
    final s = token == null ? null : _sessions[token];
    if (s == null || s.expires.isBefore(_now)) {
      if (token != null) _sessions.remove(token);
      throw const TomSecretsStoreError(
        401,
        'denied',
        'no session: ask for a challenge and authenticate',
        reason: 'session',
      );
    }
    _activeClient(s.client);
    final realm = tenancy.realm(s.client, s.realm);
    if (realm == null) throw _noRealm;
    // A device the lists no longer name has its sessions end at once.
    if (!s.admin && !_listedAnywhere(realm, s.device, s.keyId)) {
      _sessions.remove(token);
      throw _denied('not_listed', 'this device is no longer listed');
    }
    if (s.admin &&
        _adminKey(tenancy.clients[s.client]!, s.device, s.keyId) == null) {
      _sessions.remove(token);
      throw _denied('not_listed', 'this device is no longer a client admin');
    }
    return s;
  }

  // --- checks ----------------------------------------------------------------

  TomSecretsClientRecord _activeClient(Object? id) {
    final client = id is String ? tenancy.clients[id] : null;
    if (client == null) throw _noRealm;
    if (client.state == TomSecretsClientState.suspended) {
      throw _denied('suspended', 'this client is suspended');
    }
    return client;
  }

  TomSecretsRealmRecord _realmOf(TomSecretsClientRecord client, Object? id) {
    final realm = id is String ? tenancy.realm(client.id, id) : null;
    if (realm == null) throw _noRealm;
    return realm;
  }

  static TomSecretsApproverPublicKey? _keyOf(Object? json, String keyId) {
    if (json is! Map) return null;
    try {
      final key = TomSecretsApproverPublicKey.fromJson(
        json.cast<String, Object?>(),
      );
      return key.keyId == keyId ? key : null;
    } on Object {
      return null;
    }
  }

  Map<String, Object?>? _entry(
    TomSecretsRealmRecord realm,
    String vault,
    String device,
    String keyId,
  ) {
    final list = realm.deviceLists[vault];
    if (list == null) return null;
    for (final e in (list['devices'] as List? ?? const [])) {
      if (e is Map && e['device'] == device && e['approverKeyId'] == keyId) {
        return e.cast<String, Object?>();
      }
    }
    return null;
  }

  TomSecretsApproverPublicKey? _listedKey(
    TomSecretsRealmRecord realm,
    String device,
    String keyId,
  ) {
    for (final vault in realm.deviceLists.keys) {
      final e = _entry(realm, vault, device, keyId);
      if (e != null) return _keyOf(e['approverKey'], keyId);
    }
    return null;
  }

  bool _listedAnywhere(
    TomSecretsRealmRecord realm,
    String device,
    String keyId,
  ) => _listedKey(realm, device, keyId) != null;

  TomSecretsApproverPublicKey? _adminKey(
    TomSecretsClientRecord client,
    String device,
    String keyId,
  ) {
    for (final a in (client.admins?['admins'] as List? ?? const [])) {
      if (a is Map && a['device'] == device && a['approverKeyId'] == keyId) {
        return _keyOf(a['approverKey'], keyId);
      }
    }
    return null;
  }

  /// What [s] may do with [vault]: null (nothing), `read` or `write`.
  String? _accessTo(
    TomSecretsRealmRecord realm,
    TomSecretsStoreSession s,
    String vault,
  ) {
    final e = _entry(realm, vault, s.device, s.keyId);
    if (e != null) return e['access'] == 'write' ? 'write' : 'read';
    if (s.admin) return realm.deviceLists.containsKey(vault) ? 'read' : 'write';
    return null;
  }

  Future<Map<String, Object?>> _access(
    TomSecretsRealmRecord realm,
    TomSecretsStoreSession s,
  ) async {
    final read = <String>[];
    final write = <String>[];
    for (final vault in await _storage(realm).vaults()) {
      final a = _accessTo(realm, s, vault);
      if (a != null) read.add(vault);
      if (a == 'write') write.add(vault);
    }
    return {'read': read, 'write': write};
  }

  String _realmDirectory(String client, String realm) =>
      p.join(directory, 'clients', client, 'realms', realm);

  String _uploadPath(TomSecretsStoreSession s, String blob) =>
      p.join(directory, 'uploads', s.client, s.realm, blob);

  TomSecretsRealmStorage _storage(TomSecretsRealmRecord realm) =>
      switch (realm.storage) {
        TomSecretsStorageKind.local => TomSecretsDirectoryRealmStorage(
          Directory(_realmDirectory(realm.client, realm.id)),
        ),
        TomSecretsStorageKind.path => TomSecretsDirectoryRealmStorage(
          Directory(realm.path!),
        ),
        TomSecretsStorageKind.github => _GitHubRealm(this, realm),
      };

  Future<T> _locked<T>(String key, Future<T> Function() body) {
    final before = _locks[key] ?? Future<void>.value();
    final result = before.then((_) => body());
    _locks[key] = result.then((_) {}, onError: (_) {});
    return result;
  }

  int _keep(TomSecretsClientRecord client) {
    final policy = client.policy.keepVersions;
    return policy == null || policy > config.keepVersions
        ? config.keepVersions
        : policy;
  }

  int _maxBlob(TomSecretsClientRecord client) {
    final policy = client.policy.maxBlobBytes;
    return policy == null || policy > config.maxBlobBytes
        ? config.maxBlobBytes
        : policy;
  }

  Future<int> _clientBytes(TomSecretsClientRecord client) async {
    var total = 0;
    for (final r in tenancy.realmsOf(client.id)) {
      total += await _storage(r).bytes();
    }
    return total;
  }

  static int _version(Object? v) =>
      v is int ? v : (v is String ? int.tryParse(v) ?? -1 : -1);

  // --- blobs -----------------------------------------------------------------

  /// `PUT /v1/store/blobs/<client>/<realm>/<blob>`.
  Future<void> putBlob(
    TomSecretsStoreSession s,
    String client,
    String realm,
    String blob,
    Uint8List bytes,
  ) async {
    _sameRealm(s, client, realm);
    final record = tenancy.realm(s.client, s.realm)!;
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(blob)) {
      throw _malformed('blob', 'a blob is named by its SHA-256 in hex');
    }
    final c = tenancy.clients[s.client]!;
    if (bytes.length > _maxBlob(c)) {
      throw TomSecretsStoreError(
        413,
        'unsupported',
        'a blob has at most ${_maxBlob(c)} bytes',
        reason: 'too_large',
        details: {'size': bytes.length},
      );
    }
    if (tomSecretsBlobId(bytes) != blob) {
      throw _malformed('blob', 'the bytes are not the blob named');
    }
    if (!s.admin &&
        !record.deviceLists.keys.any(
          (v) => _accessTo(record, s, v) == 'write',
        )) {
      throw _denied('not_listed', 'this device writes no vault of this realm');
    }
    final file = File(_uploadPath(s, blob));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes, flush: true);
  }

  /// `GET /v1/store/blobs/<client>/<realm>/<blob>`.
  Future<Uint8List> getBlob(
    TomSecretsStoreSession s,
    String client,
    String realm,
    String blob,
  ) async {
    _sameRealm(s, client, realm);
    final record = tenancy.realm(s.client, s.realm)!;
    final storage = _storage(record);
    for (final vault in await storage.vaults()) {
      if (_accessTo(record, s, vault) == null) continue;
      final index = await storage.index(vault);
      if (index == null || !index.versions.any((v) => v['blob'] == blob)) {
        continue;
      }
      final bytes = await storage.blob(vault, blob);
      if (bytes != null) return bytes;
    }
    throw const TomSecretsStoreError(
      404,
      'not_found',
      'no such blob',
      reason: 'blob',
    );
  }

  void _sameRealm(TomSecretsStoreSession s, Object? client, Object? realm) {
    if (client != s.client || realm != s.realm) throw _noRealm;
  }

  // --- the operations --------------------------------------------------------

  /// `POST /v1/store/ops`: one store operation in session [s] (null: only a
  /// `store.signed` request).
  Future<Map<String, Object?>> op(
    TomSecretsStoreSession? s,
    Map<String, Object?> body,
  ) async {
    final op = body['op'];
    if (op == 'store.signed') return _signedRequest(body);
    if (s == null) {
      throw const TomSecretsStoreError(
        401,
        'denied',
        'no session: ask for a challenge and authenticate',
        reason: 'session',
      );
    }
    if (op == 'store.admins.set') {
      if (body['client'] != s.client) throw _noRealm;
    } else {
      _sameRealm(s, body['client'], body['realm']);
    }
    final realm = tenancy.realm(s.client, s.realm)!;
    return switch (op) {
      'store.head' => _head(s, realm, body),
      'store.write' => _locked(
        '${s.client}/${s.realm}',
        () => _write(s, realm, body),
      ),
      'store.delete' => _locked(
        '${s.client}/${s.realm}',
        () => _delete(s, realm, body),
      ),
      'store.history' => _history(s, realm, body),
      'store.devices' => _devices(s, realm, body),
      'store.devices.set' => _setDevices(s, realm, body),
      'store.admins.set' => _setAdmins(s, body),
      _ => throw TomSecretsStoreError(
        400,
        'unsupported',
        'no store operation $op',
        details: {'op': '$op'},
      ),
    };
  }

  Map<String, Object?> _headJson(TomSecretsWriteRecord record, String vault) =>
      {
        'vault': vault,
        for (final k in const [
          'version',
          'blob',
          'size',
          'written',
          'writer',
          'previousBlob',
          'outside',
          'signatures',
        ])
          if (record[k] != null) k: record[k],
      };

  Future<Map<String, Object?>> _head(
    TomSecretsStoreSession s,
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async {
    final storage = _storage(realm);
    final asked = body['vaults'];
    final vaults = asked is List
        ? [for (final v in asked) '$v']
        : await storage.vaults();
    final heads = <Map<String, Object?>>[];
    for (final vault in vaults) {
      if (_accessTo(realm, s, vault) == null) continue;
      final head = (await storage.index(vault))?.head;
      if (head != null) heads.add(_headJson(head, vault));
    }
    return {'op': 'store.heads', 'heads': heads};
  }

  Future<Map<String, Object?>> _history(
    TomSecretsStoreSession s,
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async {
    final vault = '${body['vault']}';
    if (_accessTo(realm, s, vault) == null) {
      throw _denied('not_listed', 'this device does not read $vault');
    }
    final index = await _storage(realm).index(vault);
    return {
      'op': 'store.versions',
      'vault': vault,
      'versions': [
        for (final v in index?.versions ?? const []) _headJson(v, vault),
      ],
    };
  }

  Future<Map<String, Object?>> _write(
    TomSecretsStoreSession s,
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async {
    final vault = body['vault'];
    if (vault is! String || !tomSecretsIsVaultPath(vault)) {
      throw _malformed('vault', 'a vault path');
    }
    if (_accessTo(realm, s, vault) != 'write') {
      throw _denied('not_listed', 'this device does not write $vault');
    }
    if (body['writer'] != s.device) {
      throw _denied(
        'bad_signature',
        'the writer is not this session\'s device',
      );
    }
    final key =
        _listedKey(realm, s.device, s.keyId) ??
        _adminKey(tenancy.clients[s.client]!, s.device, s.keyId);
    if (key == null ||
        !await tomSecretsStoreSignedBy(TomSecretsStoreLabels.write, {
          ...body,
          'server': server,
        }, key)) {
      throw _denied('bad_signature', 'the write record does not verify');
    }
    final storage = _storage(realm);
    final index = await storage.index(vault);
    final head = index?.head;
    if ((body['previousBlob'] ?? '') != (head?['blob'] ?? '')) {
      throw _denied('stale_base', 'the vault moved on: fetch and merge');
    }
    final version = _version(body['version']);
    if (version < 0) throw _malformed('version', 'a decimal version');
    if (head != null &&
        head['outside'] != true &&
        version <= _version(head['version'])) {
      throw _denied('rolled_back', 'the version is not above the head\'s');
    }
    final client = tenancy.clients[s.client]!;
    if (index == null &&
        (await storage.vaults()).length >= client.policy.maxVaults) {
      throw _denied('quota', 'at most ${client.policy.maxVaults} vaults');
    }
    final blob = '${body['blob']}';
    final upload = File(_uploadPath(s, blob));
    final Uint8List bytes;
    if (upload.existsSync()) {
      bytes = upload.readAsBytesSync();
    } else if (await storage.hasBlob(vault, blob)) {
      bytes = (await storage.blob(vault, blob))!;
    } else {
      throw _malformed('blob', 'upload the blob before the write');
    }
    if (bytes.length != body['size']) {
      throw _malformed('size', 'the size is not the blob\'s');
    }
    final quota = client.policy.quotaBytes;
    if (quota != null && await _clientBytes(client) + bytes.length > quota) {
      throw _denied('quota', 'the client\'s quota of $quota bytes is reached');
    }
    final record = <String, Object?>{
      for (final k in const [
        'version',
        'previousBlob',
        'blob',
        'size',
        'writer',
        'written',
        'signatures',
      ])
        k: body[k],
    };
    await storage.write(
      TomSecretsVaultIndex(vault, [
        record,
        ...?index?.versions.where((v) => v['outside'] != true),
      ]),
      bytes,
      realm.storage == TomSecretsStorageKind.github ? 1 << 30 : _keep(client),
    );
    if (upload.existsSync()) upload.deleteSync();
    return {
      'op': 'store.written',
      'vault': vault,
      'version': '${body['version']}',
      'blob': blob,
    };
  }

  Future<Map<String, Object?>> _delete(
    TomSecretsStoreSession s,
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async {
    final vault = '${body['vault']}';
    final entry = _entry(realm, vault, s.device, s.keyId);
    final approver = entry != null
        ? entry['role'] == 'approver' && entry['access'] == 'write'
        : s.admin && !realm.deviceLists.containsKey(vault);
    if (!approver) {
      throw _denied('not_listed', 'only an approver of $vault removes it');
    }
    final key =
        _listedKey(realm, s.device, s.keyId) ??
        _adminKey(tenancy.clients[s.client]!, s.device, s.keyId);
    if (body['deleter'] != s.device ||
        key == null ||
        !await tomSecretsStoreSignedBy(TomSecretsStoreLabels.delete, {
          ...body,
          'server': server,
        }, key)) {
      throw _denied('bad_signature', 'the removal does not verify');
    }
    final storage = _storage(realm);
    final head = (await storage.index(vault))?.head;
    if (head == null) {
      throw const TomSecretsStoreError(
        404,
        'not_found',
        'no such vault',
        reason: 'vault',
      );
    }
    if ((body['previousBlob'] ?? '') != head['blob']) {
      throw _denied('stale_base', 'the vault moved on');
    }
    if (_version(body['version']) <= _version(head['version'])) {
      throw _denied('rolled_back', 'the version is not above the head\'s');
    }
    await storage.delete(vault);
    await tenancy.change(() => realm.deviceLists.remove(vault));
    return {'op': 'store.deleted', 'vault': vault};
  }

  Map<String, Object?> _deviceLists(
    TomSecretsRealmRecord realm, {
    String? vault,
  }) => {
    'op': 'store.deviceLists',
    'admins': tenancy.clients[realm.client]!.admins,
    'lists': [
      for (final e in realm.deviceLists.entries)
        if (vault == null || e.key == vault) e.value,
    ],
  };

  Future<Map<String, Object?>> _devices(
    TomSecretsStoreSession s,
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async => _deviceLists(realm, vault: body['vault'] as String?);

  /// Checks [list] (a device list for [realm]) is signed by a current
  /// client admin and newer than the one held.
  Future<void> _checkDeviceList(
    TomSecretsClientRecord client,
    TomSecretsRealmRecord realm,
    Object? list,
  ) async {
    if (list is! Map) throw _malformed('list', 'a device list');
    final l = list.cast<String, Object?>();
    if (l['server'] != server ||
        l['client'] != client.id ||
        l['realm'] != realm.id) {
      throw _malformed('list', 'the list is for another server or realm');
    }
    final vault = l['vault'];
    if (vault is! String || !tomSecretsIsVaultPath(vault)) {
      throw _malformed('vault', 'a vault path');
    }
    if (l['devices'] is! List) throw _malformed('list', 'devices: a list');
    final held = realm.deviceLists[vault];
    if (held != null && _version(l['version']) <= _version(held['version'])) {
      throw _denied('rolled_back', 'the list is not newer than the one held');
    }
    if (!await _signedByAdmin(
      client,
      TomSecretsStoreLabels.devices,
      l,
      '${l['admin']}',
    )) {
      throw _denied(
        'bad_signature',
        'the list is not signed by a client admin',
      );
    }
  }

  Future<bool> _signedByAdmin(
    TomSecretsClientRecord client,
    String label,
    Map<String, Object?> object,
    String device,
  ) async {
    for (final a in (client.admins?['admins'] as List? ?? const [])) {
      if (a is! Map || a['device'] != device) continue;
      final key = _keyOf(a['approverKey'], '${a['approverKeyId']}');
      if (key != null && await tomSecretsStoreSignedBy(label, object, key)) {
        return true;
      }
    }
    return false;
  }

  Future<Map<String, Object?>> _setDevices(
    TomSecretsStoreSession s,
    TomSecretsRealmRecord realm,
    Map<String, Object?> body,
  ) async {
    final client = tenancy.clients[s.client]!;
    await _checkDeviceList(client, realm, body['list']);
    final list = (body['list']! as Map).cast<String, Object?>();
    await tenancy.change(
      () => realm.deviceLists[list['vault']! as String] = list,
    );
    return _deviceLists(realm);
  }

  Future<Map<String, Object?>> _setAdmins(
    TomSecretsStoreSession s,
    Map<String, Object?> body,
  ) async {
    final client = tenancy.clients[s.client]!;
    final list = body['admins'];
    if (list is! Map) throw _malformed('admins', 'an admin list');
    final l = list.cast<String, Object?>();
    if (l['server'] != server || l['client'] != client.id) {
      throw _malformed('admins', 'the list is for another server or client');
    }
    final admins = l['admins'];
    if (admins is! List || admins.isEmpty) {
      throw _malformed('admins', 'an admin list never becomes empty');
    }
    if (_version(l['version']) <= _version(client.admins?['version'])) {
      throw _denied('rolled_back', 'the list is not newer than the one held');
    }
    if (!await _signedByAdmin(
      client,
      TomSecretsStoreLabels.admins,
      l,
      '${l['writer']}',
    )) {
      throw _denied('bad_signature', 'not signed by a current client admin');
    }
    await tenancy.change(() => client.admins = l);
    return _deviceLists(tenancy.realm(s.client, s.realm)!);
  }

  // --- client-admin requests -------------------------------------------------

  void _checkRequestTime(Object? nonce, Object? time) {
    final at = time is String ? DateTime.tryParse(time) : null;
    if (nonce is! String || nonce.isEmpty || at == null) {
      throw _malformed('request', 'nonce and time are expected');
    }
    if (at.difference(_now).abs() > config.requestClockSkew) {
      throw _denied('time', 'the request\'s time is not the server\'s');
    }
    _requestNonces.removeWhere((_, until) => until.isBefore(_now));
    if (_requestNonces.containsKey(nonce)) {
      throw _denied('nonce', 'the request\'s nonce was used');
    }
    _requestNonces[nonce] = _now.add(config.requestClockSkew * 2);
  }

  Future<Map<String, Object?>> _signedRequest(
    Map<String, Object?> envelope,
  ) async {
    final client = _activeClient(envelope['client']);
    final key = _adminKey(
      client,
      '${envelope['device']}',
      '${envelope['keyId']}',
    );
    if (key == null) {
      throw _denied('not_listed', 'this device is not a client admin');
    }
    _checkRequestTime(envelope['nonce'], envelope['time']);
    if (!await tomSecretsStoreSignedBy(TomSecretsStoreLabels.request, {
      ...envelope,
      'server': server,
    }, key)) {
      throw _denied('bad_signature', 'the request does not verify');
    }
    final Map<String, Object?> body;
    try {
      body = (jsonDecode('${envelope['body']}') as Map).cast<String, Object?>();
    } on Object {
      throw _malformed('body', 'the body is no JSON object');
    }
    if (body['client'] != client.id) throw _noRealm;
    return switch (body['op']) {
      'store.realms' => _realmList(client),
      'store.realm.create' => _createRealm(client, body),
      'store.realm.remove' => _removeRealm(client, body),
      _ => throw TomSecretsStoreError(
        400,
        'unsupported',
        'no client-admin request ${body['op']}',
        details: {'op': '${body['op']}'},
      ),
    };
  }

  Future<Map<String, Object?>> _realmList(
    TomSecretsClientRecord client,
  ) async => {
    'op': 'store.realmList',
    'realms': [
      for (final r in tenancy.realmsOf(client.id))
        {
          'realm': r.id,
          'storage': r.storage.name,
          'mode': 'direct',
          'vaults': (await _storage(r).vaults()).length,
          'bytes': await _storage(r).bytes(),
          'repository': ?r.repository,
        },
    ],
  };

  Future<Map<String, Object?>> _createRealm(
    TomSecretsClientRecord client,
    Map<String, Object?> body,
  ) async {
    final id = body['realm'];
    if (id is! String || !tomSecretsStoreIdPattern.hasMatch(id)) {
      throw _malformed('realm', 'a realm id: [a-z0-9][a-z0-9-]{2,31}');
    }
    final kind = TomSecretsStorageKind.values
        .where(
          (k) => k.name == body['storage'] && k != TomSecretsStorageKind.path,
        )
        .firstOrNull;
    if (kind == null) throw _malformed('storage', 'local or github');
    if (!client.policy.storageKinds.contains(kind)) {
      throw _denied('policy', 'the policy does not allow ${kind.name} storage');
    }
    if (tenancy.realm(client.id, id) != null) {
      throw _denied('exists', 'the realm $id exists');
    }
    if (tenancy.realmsOf(client.id).length >= client.policy.maxRealms) {
      throw _denied('policy', 'at most ${client.policy.maxRealms} realms');
    }
    String? repository;
    if (kind == TomSecretsStorageKind.github) {
      repository = body['repository'] as String?;
      final token = body['token'] as String?;
      if (repository == null ||
          !RegExp(
            r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*$',
          ).hasMatch(repository) ||
          repository.split('/').any((s) => s == '.' || s == '..') ||
          token == null ||
          token.isEmpty) {
        throw _malformed('repository', 'a repository owner/name and its token');
      }
      final problem = await _checkToken(
        token,
        repository.split('/').take(2).join('/'),
      );
      if (problem != null) {
        throw TomSecretsStoreError(
          400,
          'malformed',
          'the token does not fit the repository ($problem)',
          reason: 'token',
          details: {'problem': problem},
        );
      }
    }
    final realm = TomSecretsRealmRecord(
      client: client.id,
      id: id,
      storage: kind,
      repository: repository,
      created: _now,
    );
    if (body['devices'] != null) {
      await _checkDeviceList(client, realm, body['devices']);
      final list = (body['devices']! as Map).cast<String, Object?>();
      realm.deviceLists[list['vault']! as String] = list;
    }
    if (kind == TomSecretsStorageKind.github) {
      await secrets.write(realm.tokenHandle, body['token']! as String);
    } else {
      final dir = Directory(_realmDirectory(client.id, id))
        ..createSync(recursive: true);
      await tomSecretsOwnerOnly(dir.path, directory: true);
    }
    await tenancy.change(() => tenancy.realms['${client.id}/$id'] = realm);
    return _realmList(client);
  }

  Future<Map<String, Object?>> _removeRealm(
    TomSecretsClientRecord client,
    Map<String, Object?> body,
  ) async {
    final realm = _realmOf(client, body['realm']);
    if (realm.storage == TomSecretsStorageKind.local) {
      final dir = Directory(_realmDirectory(client.id, realm.id));
      if (body['purge'] == true) {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } else if (dir.existsSync()) {
        final to = Directory(
          p.join(
            directory,
            'removed',
            client.id,
            '${realm.id}-'
                '${_now.millisecondsSinceEpoch}',
          ),
        );
        to.parent.createSync(recursive: true);
        dir.renameSync(to.path);
      }
    }
    if (realm.storage == TomSecretsStorageKind.github) {
      await secrets.delete(realm.tokenHandle);
    }
    await tenancy.change(
      () => tenancy.realms.remove('${client.id}/${realm.id}'),
    );
    _sessions.removeWhere(
      (_, s) => s.client == client.id && s.realm == realm.id,
    );
    return _realmList(client);
  }

  // --- owner requests --------------------------------------------------------

  /// `POST /v1/owner`: an `owner.request` signed with the owner key.
  /// [loopback]: it came from the loopback address.
  Future<Map<String, Object?>> owner(
    Map<String, Object?> envelope, {
    required bool loopback,
  }) async {
    if (config.ownerLoopbackOnly && !loopback) {
      throw _denied('owner', 'owner requests only on the loopback address');
    }
    if (envelope['op'] != 'owner.request') {
      throw _malformed('op', 'an owner.request is expected');
    }
    final body = envelope['body'];
    final nonce = envelope['nonce'];
    final time = envelope['time'];
    final signature = envelope['signature'];
    if (body is! String || signature is! String) {
      throw _malformed('owner', 'body and signature are expected');
    }
    _checkRequestTime(nonce, time);
    final message = BytesBuilder()
      ..add(tomSecretsLps(server))
      ..add(tomSecretsLps(body))
      ..add(tomSecretsLps('$nonce'))
      ..add(tomSecretsLps('$time'));
    final Uint8List sig;
    try {
      sig = base64.decode(signature);
    } on FormatException {
      throw _denied('bad_signature', 'the owner signature does not verify');
    }
    if (!await tomSecretsCompositeVerify(
      message.toBytes(),
      sig,
      keys.owner.publicKey,
      'tsm-owner-request-v1',
    )) {
      throw _denied('bad_signature', 'the owner signature does not verify');
    }
    final Map<String, Object?> request;
    try {
      request = (jsonDecode(body) as Map).cast<String, Object?>();
    } on Object {
      throw _malformed('body', 'the body is no JSON object');
    }
    return switch (request['op']) {
      'owner.client.create' => _ownerCreate(request),
      'owner.client.update' => _ownerUpdate(request),
      'owner.client.suspend' => _ownerSuspend(request),
      'owner.client.remove' => _ownerRemove(request),
      'owner.clients' => _ownerClients(),
      'owner.realms' => _ownerRealms(request),
      'owner.realm.map' => _ownerMap(request),
      _ => throw TomSecretsStoreError(
        400,
        'unsupported',
        'no owner request ${request['op']}',
        details: {'op': '${request['op']}'},
      ),
    };
  }

  /// Signs [request] with the owner key (the owner tool on this host).
  static Future<Map<String, Object?>> signOwnerRequest(
    TomSecretsCompositeKey owner,
    String server,
    Map<String, Object?> request, {
    DateTime? now,
  }) async {
    final body = jsonEncode(request);
    final rnd = Random.secure();
    final nonce = base64.encode([
      for (var i = 0; i < 16; i++) rnd.nextInt(256),
    ]);
    final time = (now ?? DateTime.now()).toUtc().toIso8601String().replaceFirst(
      RegExp(r'\.\d+'),
      '',
    );
    final message = BytesBuilder()
      ..add(tomSecretsLps(server))
      ..add(tomSecretsLps(body))
      ..add(tomSecretsLps(nonce))
      ..add(tomSecretsLps(time));
    return {
      'op': 'owner.request',
      'body': body,
      'nonce': nonce,
      'time': time,
      'signature': base64.encode(
        await owner.sign(message.toBytes(), 'tsm-owner-request-v1'),
      ),
    };
  }

  TomSecretsClientRecord _ownedClient(Object? id) {
    final c = id is String ? tenancy.clients[id] : null;
    if (c == null) {
      throw const TomSecretsStoreError(
        404,
        'not_found',
        'no such client',
        reason: 'client',
      );
    }
    return c;
  }

  Future<Map<String, Object?>> _clientInfo(TomSecretsClientRecord c) async => {
    'op': 'owner.clientInfo',
    'client': c.id,
    'name': c.name,
    'policy': c.policy.toJson(),
    'state': c.state.name,
    'realms': [for (final r in tenancy.realmsOf(c.id)) r.id],
    'usage': {
      'bytes': await _clientBytes(c),
      'realms': tenancy.realmsOf(c.id).length,
    },
  };

  TomSecretsClientPolicy _policy(Object? json) {
    try {
      return TomSecretsClientPolicy.fromJson(json);
    } on FormatException catch (e) {
      throw _malformed('policy', e.message);
    }
  }

  Future<Map<String, Object?>> _ownerCreate(Map<String, Object?> r) async {
    final id = r['client'];
    if (id is! String || !tomSecretsStoreIdPattern.hasMatch(id)) {
      throw _malformed('client', 'a client id: [a-z0-9][a-z0-9-]{2,31}');
    }
    if (tenancy.clients.containsKey(id)) {
      throw _denied('exists', 'the client $id exists');
    }
    final policy = _policy(r['policy']);
    Map<String, Object?>? admins;
    final admin = r['admin'];
    if (admin != null) {
      if (admin is! Map || admin['device'] is! String) {
        throw _malformed('admin', '{device, approverKey}');
      }
      final TomSecretsApproverPublicKey key;
      try {
        key = TomSecretsApproverPublicKey.fromJson(
          (admin['approverKey']! as Map).cast<String, Object?>(),
        );
      } on Object {
        throw _malformed('admin', 'approverKey: {ed25519, mlDsa65}');
      }
      // The first admin list is the server's, the one list no admin signs
      // (protocol.md 6.19 step 7): every later one is an admin's.
      admins = {
        'server': server,
        'client': id,
        'version': '1',
        'admins': [
          {
            'device': admin['device'],
            'approverKey': key.toJson(),
            'approverKeyId': key.keyId,
          },
        ],
        'writer': 'server',
        'issued': _now.toIso8601String(),
        'signatures': <Object?>[],
      };
    }
    final record = TomSecretsClientRecord(
      id: id,
      name: '${r['name'] ?? id}',
      policy: policy,
      admins: admins,
      created: _now,
    );
    await tenancy.change(() => tenancy.clients[id] = record);
    return _clientInfo(record);
  }

  Future<Map<String, Object?>> _ownerUpdate(Map<String, Object?> r) async {
    final c = _ownedClient(r['client']);
    final policy = r['policy'] == null ? null : _policy(r['policy']);
    await tenancy.change(() {
      if (r['name'] is String) c.name = r['name']! as String;
      if (policy != null) c.policy = policy;
    });
    return _clientInfo(c);
  }

  Future<Map<String, Object?>> _ownerSuspend(Map<String, Object?> r) async {
    final c = _ownedClient(r['client']);
    final suspended = r['suspended'] == true;
    await tenancy.change(
      () => c.state = suspended
          ? TomSecretsClientState.suspended
          : TomSecretsClientState.active,
    );
    return _clientInfo(c);
  }

  Future<Map<String, Object?>> _ownerRemove(Map<String, Object?> r) async {
    final c = _ownedClient(r['client']);
    for (final realm in tenancy.realmsOf(c.id)) {
      await _removeRealm(c, {'realm': realm.id, 'purge': r['purge'] == true});
    }
    await tenancy.change(() => tenancy.clients.remove(c.id));
    _sessions.removeWhere((_, s) => s.client == c.id);
    return {'op': 'ok'};
  }

  Future<Map<String, Object?>> _ownerClients() async => {
    'op': 'owner.clientList',
    'clients': [
      for (final c in tenancy.clients.values)
        await _clientInfo(c)
          ..remove('op'),
    ],
  };

  Future<Map<String, Object?>> _ownerRealms(Map<String, Object?> r) async => {
    'op': 'owner.realmList',
    'realms': [
      for (final realm in tenancy.realms.values)
        if (r['client'] == null || r['client'] == realm.client)
          {
            'client': realm.client,
            'realm': realm.id,
            'storage': realm.storage.name,
            'vaults': (await _storage(realm).vaults()).length,
            'bytes': await _storage(realm).bytes(),
            'mode': 'direct',
          },
    ],
  };

  Future<Map<String, Object?>> _ownerMap(Map<String, Object?> r) async {
    final c = _ownedClient(r['client']);
    final id = r['realm'];
    if (id is! String || !tomSecretsStoreIdPattern.hasMatch(id)) {
      throw _malformed('realm', 'a realm id: [a-z0-9][a-z0-9-]{2,31}');
    }
    if (tenancy.realm(c.id, id) != null) {
      throw _denied('exists', 'the realm $id exists');
    }
    final path = r['path'];
    if (path is! String ||
        !p.isAbsolute(path) ||
        !Directory(path).existsSync()) {
      throw _malformed('path', 'an absolute directory that exists');
    }
    final realm = TomSecretsRealmRecord(
      client: c.id,
      id: id,
      storage: TomSecretsStorageKind.path,
      path: p.normalize(path),
      created: _now,
    );
    await tenancy.change(() => tenancy.realms['${c.id}/$id'] = realm);
    return {'op': 'ok'};
  }

  // --- housekeeping ----------------------------------------------------------

  /// Drops expired nonces, sessions and uploads.
  Future<void> expire() async {
    final now = _now;
    _nonces.removeWhere((_, n) => n.expires.isBefore(now));
    _sessions.removeWhere((_, s) => s.expires.isBefore(now));
    _requestNonces.removeWhere((_, until) => until.isBefore(now));
    final uploads = Directory(p.join(directory, 'uploads'));
    if (!uploads.existsSync()) return;
    for (final f in uploads.listSync(recursive: true).whereType<File>()) {
      if (now.difference(f.lastModifiedSync().toUtc()) >
          config.uploadLifetime) {
        f.deleteSync();
      }
    }
  }

  /// What `tom_secrets_relay health` reports.
  Map<String, Object?> health() => {
    'clients': tenancy.clients.length,
    'realms': tenancy.realms.length,
  };
}

/// A `github` realm, its backend built from its token when it is used.
final class _GitHubRealm extends TomSecretsRealmStorage {
  _GitHubRealm(this.service, this.realm);

  final TomSecretsStoreService service;
  final TomSecretsRealmRecord realm;
  TomSecretsGitHubRealmStorage? _inner;

  Future<TomSecretsGitHubRealmStorage> _storage() async {
    final existing = _inner;
    if (existing != null) return existing;
    final token = await service.secrets.read(realm.tokenHandle);
    if (token == null) {
      throw const TomSecretsStoreError(
        503,
        'unavailable',
        'the realm\'s repository token is missing',
        reason: 'token',
      );
    }
    return _inner = TomSecretsGitHubRealmStorage(
      service._github(token),
      realm.repository!,
    );
  }

  @override
  Future<TomSecretsVaultIndex?> index(String vault) async =>
      (await _storage()).index(vault);

  @override
  Future<List<String>> vaults() async => (await _storage()).vaults();

  @override
  Future<Uint8List?> blob(String vault, String blob) async =>
      (await _storage()).blob(vault, blob);

  @override
  Future<bool> hasBlob(String vault, String blob) async =>
      (await _storage()).hasBlob(vault, blob);

  @override
  Future<void> write(
    TomSecretsVaultIndex index,
    Uint8List bytes,
    int keep,
  ) async => (await _storage()).write(index, bytes, keep);

  @override
  Future<void> delete(String vault) async => (await _storage()).delete(vault);

  @override
  Future<int> bytes() async => (await _storage()).bytes();

  @override
  Future<void> removeAll() async {}
}
